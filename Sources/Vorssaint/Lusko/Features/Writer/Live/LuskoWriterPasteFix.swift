// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-6 (docs/lusko/WPW-WRITER.md §4.1 layer 3). APP-ONLY. The clipboard layer of Manual mode, for fields that
// give Accessibility no text (Chromium, Electron, web views): copy the selection (or select-all first where the app
// allows it), let the controller fix it, then paste the fix over the selection and put the user's clipboard back.
//
// What makes this safe, in order:
//   * the clipboard is snapshotted whole before anything is touched (`LuskoWriterClipboard`, tested against a private
//     pasteboard); if it cannot be saved whole, nothing happens;
//   * "did the copy produce anything" is decided by planting a sentinel and watching the change count, so an empty
//     selection is never mistaken for the previous clipboard text;
//   * the user's clipboard is restored BEFORE the paste, so `TransientPaste` (which saves and restores around the
//     paste with its own change-count guard) takes its snapshot from the user's real content, and it is restored once
//     more on every exit path, unless somebody else has copied since;
//   * a select-all that is not followed by a paste is undone by collapsing the selection, so a later keystroke cannot
//     replace the whole field.
//
// Runs on the Manual worker queue, never on the main thread: it blocks on the pasteboard lane and on key delivery.

import AppKit
import Carbon.HIToolbox

final class LuskoWriterSystemPaste: LuskoWriterManualPaste {
    /// Called right before keys are posted, on whatever thread, so the tap treats them as Strike's own.
    var willPost: (() -> Void)?

    private let replayer = LuskoWriterKeyReplayer()
    private var snapshot: LuskoWriterClipboardSnapshot?
    /// The pasteboard change count we last caused. A different count at restore time means somebody else copied.
    private var ourCount = 0
    private var restored = true
    /// A select-all is in effect and no paste has replaced it yet.
    private var selectionHeld = false

    private static let laneTimeout: TimeInterval = 1.0
    private static let sentinelPrefix = "\u{200B}strike-sentinel-"

    // MARK: lane

    /// Runs `work` on upstream's pasteboard lane and waits for it, with a deadline: promised data can block the lane.
    private func onLane<T>(_ work: @escaping () -> T) -> T? {
        let box = LaneBox<T>()
        GeneralPasteboardAccess.shared.async {
            box.value = work()
            box.done.signal()
        }
        return box.done.wait(timeout: .now() + Self.laneTimeout) == .success ? box.value : nil
    }

    private final class LaneBox<T> {
        var value: T?
        let done = DispatchSemaphore(value: 0)
    }

    private func ignoreInHistory(_ count: Int) {
        let tell = { ClipboardHistoryService.shared.ignoreNextChange(upTo: count) }
        if Thread.isMainThread { tell() } else { DispatchQueue.main.sync(execute: tell) }
    }

    // MARK: LuskoWriterManualPaste

    func begin() -> Bool {
        guard let taken = onLane({ () -> (LuskoWriterClipboardSnapshot, Int)? in
            guard let snap = LuskoWriterClipboard.snapshot(of: .general) else { return nil }
            return (snap, NSPasteboard.general.changeCount)
        }) ?? nil else { return false }
        snapshot = taken.0
        ourCount = taken.1
        restored = false
        selectionHeld = false
        return true
    }

    func copy(selectAll: Bool) -> LuskoWriterManualCopy {
        Self.waitForModifiersReleased(timeout: 1.5)
        // Right before Command-C and Command-A: a covered app's floating panel takes them while another app stays in front.
        guard !LuskoFocusedOwner.isCovered() else { return .failed }
        guard let planted = plantSentinel() else { return .failed }
        if let text = copyAndRead(sentinelCount: planted.count, sentinel: planted.text) { return .text(text, selectedAll: false) }
        guard selectAll else { return .nothingSelected }
        post(kVK_ANSI_A, flags: .maskCommand)
        selectionHeld = true
        Thread.sleep(forTimeInterval: 0.06)
        if let text = copyAndRead(sentinelCount: ourCount, sentinel: planted.text) { return .text(text, selectedAll: true) }
        // Select-all copied nothing: an empty field. Leave no selection behind.
        collapseSelectionIfHeld()
        return .nothingSelected
    }

    func changeCount() -> Int {
        onLane { NSPasteboard.general.changeCount } ?? -1
    }

    func restore() {
        collapseSelectionIfHeld()
        guard !restored, let snapshot else { return }
        restored = true
        let expected = ourCount
        let result = onLane { () -> Int? in
            let pasteboard = NSPasteboard.general
            // Somebody copied since: that clipboard is theirs now and is left alone.
            guard pasteboard.changeCount == expected else { return nil }
            LuskoWriterClipboard.restore(snapshot, to: pasteboard)
            return pasteboard.changeCount
        }
        if let count = result ?? nil {
            ourCount = count
            ignoreInHistory(count)
        }
    }

    func paste(_ text: String) -> Bool {
        let outcome = PasteOutcome()
        DispatchQueue.main.async { [self] in
            let started = TransientPaste.shared.paste(text, willPostShortcut: { [weak self] in self?.willPost?() },
                                                      didPostShortcut: { outcome.finish(true) },
                                                      didFail: { outcome.finish(false) })
            if !started { outcome.finish(false) }
        }
        let ok = outcome.wait(timeout: 3)
        if ok { selectionHeld = false }   // the paste replaced the selection
        return ok
    }

    // MARK: steps

    private final class PasteOutcome {
        private let done = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var result: Bool?
        func finish(_ ok: Bool) {
            lock.lock(); defer { lock.unlock() }
            guard result == nil else { return }
            result = ok
            done.signal()
        }
        func wait(timeout: TimeInterval) -> Bool {
            guard done.wait(timeout: .now() + timeout) == .success else { return false }
            lock.lock(); defer { lock.unlock() }
            return result ?? false
        }
    }

    /// Replaces the clipboard with a unique marker so a following copy is recognisable by the change count alone.
    private func plantSentinel() -> (text: String, count: Int)? {
        let text = Self.sentinelPrefix + UUID().uuidString
        guard let count = onLane({ () -> Int? in
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            return pasteboard.setString(text, forType: .string) ? pasteboard.changeCount : nil
        }) ?? nil else { return nil }
        ourCount = count
        ignoreInHistory(count)
        return (text, count)
    }

    /// Posts Command-C and waits for the pasteboard to move past `sentinelCount`. Nil when it did not (nothing was
    /// selected), or when what arrived is not text.
    private func copyAndRead(sentinelCount: Int, sentinel: String) -> String? {
        post(kVK_ANSI_C, flags: .maskCommand)
        let deadline = ProcessInfo.processInfo.systemUptime + 0.35
        while ProcessInfo.processInfo.systemUptime < deadline {
            let read = onLane { () -> (Int, String?) in
                let pasteboard = NSPasteboard.general
                return (pasteboard.changeCount, pasteboard.string(forType: .string))
            } ?? (sentinelCount, nil)
            if read.0 != sentinelCount {
                ourCount = read.0
                ignoreInHistory(read.0)
                guard let text = read.1, text != sentinel else { return nil }
                return text
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        return nil
    }

    private func collapseSelectionIfHeld() {
        guard selectionHeld else { return }
        selectionHeld = false
        post(kVK_RightArrow, flags: [])
    }

    private func post(_ keyCode: Int, flags: CGEventFlags) {
        willPost?()
        replayer.post(keyCode: keyCode, flags: flags.rawValue)
    }

    /// The hotkey is still down when it fires. A Command-C posted with Control and Option physically held would be
    /// something else, so wait for the modifiers to come up (as `TransientPaste` does before its own paste).
    static func waitForModifiersReleased(timeout: TimeInterval) {
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        let watched: CGEventFlags = [.maskCommand, .maskAlternate, .maskShift, .maskControl]
        while ProcessInfo.processInfo.systemUptime < deadline {
            if CGEventSource.flagsState(.combinedSessionState).intersection(watched).isEmpty { return }
            Thread.sleep(forTimeInterval: 0.015)
        }
    }
}
