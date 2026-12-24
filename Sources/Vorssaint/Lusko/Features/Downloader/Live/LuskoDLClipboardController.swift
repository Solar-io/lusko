// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, D6 (F11). The NSPasteboard polling adapter and the small non-modal prompt. APP-ONLY.
// All decisions live in `LuskoDLClipboardWatch.swift` (pure, tested). Off by default: nothing is
// polled until `LuskoDLClipboardStore` says enabled, and the timer is gone when it is switched
// off or the Downloader is uninstalled.
//
// The prompt is a floating panel that does not take focus, dismisses itself after 12 seconds, and
// offers Download / Dismiss. The pasteboard text is only read when its change count moves.

import AppKit
import Foundation

/// UserDefaults-backed storage for the settings struct. Settings UI hookup: bind a toggle to
/// `LuskoDLClipboardStore.settings.enabled`, then call `LuskoDLClipboardController.shared.sync()`.
enum LuskoDLClipboardStore {
    static let key = "mixer.downloader.clipboardWatch"

    static var settings: LuskoDLClipboardSettings {
        get { LuskoDLClipboardSettings.decode(UserDefaults.standard.data(forKey: key)) }
        set { UserDefaults.standard.set(newValue.encoded(), forKey: key) }
    }
}

@MainActor
final class LuskoDLClipboardController {
    static let shared = LuskoDLClipboardController()

    private var timer: Timer?
    private var tracker = LuskoDLClipboardTracker(startingChangeCount: 0)
    private var lastCount = 0
    private var panel: NSPanel?
    private var dismissWork: DispatchWorkItem?

    /// Idempotent. Starts or stops polling to match settings and installation.
    func sync() {
        let wanted = LuskoDLService.shared.isInstalled && LuskoDLClipboardStore.settings.enabled
        if wanted, timer == nil {
            LuskoFrontAppWatch.shared.start()
            lastCount = NSPasteboard.general.changeCount
            tracker = LuskoDLClipboardTracker(startingChangeCount: lastCount)
            let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.poll() }
            }
            t.tolerance = 0.5
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else if !wanted {
            timer?.invalidate()
            timer = nil
            hidePrompt()
        }
    }

    private func poll() {
        let board = NSPasteboard.general
        let count = board.changeCount
        guard count != lastCount else { return }   // read the text only when something changed
        lastCount = count
        let mayRead = LuskoDLClipboardPolicy.mayRead(types: board.types?.map(\.rawValue) ?? [], declaredSource: board.string(forType: .source),
                                                     frontApps: LuskoFrontAppWatch.shared.recent(),
                                                     sourceURL: board.string(forType: .luskoSourceURL))
        let text = mayRead ? board.string(forType: .string) : nil
        if let url = tracker.consider(changeCount: count, text: text, settings: LuskoDLClipboardStore.settings) {
            showPrompt(for: url)
        }
    }

    private func showPrompt(for url: URL) {
        hidePrompt()
        let width: CGFloat = 360, height: CGFloat = 86
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                            styleMask: [.titled, .nonactivatingPanel, .utilityWindow],
                            backing: .buffered, defer: false)
        panel.title = LuskoDLIntakeStrings.clipboardPrompt
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false

        let label = NSTextField(labelWithString: url.host ?? url.absoluteString)
        label.lineBreakMode = .byTruncatingMiddle
        label.frame = NSRect(x: 16, y: 46, width: width - 32, height: 20)
        let download = NSButton(title: LuskoDLStrings.addButton, target: nil, action: nil)
        let dismiss = NSButton(title: LuskoDLIntakeStrings.clipboardDismiss, target: nil, action: nil)
        download.frame = NSRect(x: width - 16 - 90, y: 10, width: 90, height: 28)
        dismiss.frame = NSRect(x: width - 16 - 90 - 8 - 90, y: 10, width: 90, height: 28)
        download.keyEquivalent = "\r"
        let handler = ClipboardPromptTarget { [weak self] accepted in
            if accepted { LuskoDLService.shared.add(urlText: url.absoluteString) }
            self?.hidePrompt()
        }
        download.target = handler; download.action = #selector(ClipboardPromptTarget.accept)
        dismiss.target = handler; dismiss.action = #selector(ClipboardPromptTarget.dismiss)
        objc_setAssociatedObject(panel, &Self.handlerKey, handler, .OBJC_ASSOCIATION_RETAIN)
        panel.contentView?.addSubview(label)
        panel.contentView?.addSubview(dismiss)
        panel.contentView?.addSubview(download)

        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: f.maxX - width - 16, y: f.maxY - height - 16))
        }
        panel.orderFrontRegardless()
        self.panel = panel
        let work = DispatchWorkItem { [weak self] in self?.hidePrompt() }
        dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: work)
    }

    private func hidePrompt() {
        dismissWork?.cancel()
        dismissWork = nil
        panel?.orderOut(nil)
        panel = nil
    }

    private static var handlerKey: UInt8 = 0
}

private final class ClipboardPromptTarget: NSObject {
    let done: (Bool) -> Void
    init(_ done: @escaping (Bool) -> Void) { self.done = done }
    @objc func accept() { done(true) }
    @objc func dismiss() { done(false) }
}
