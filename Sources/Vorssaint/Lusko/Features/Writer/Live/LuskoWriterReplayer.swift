// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-5 (docs/lusko/WPW-WRITER.md §5.2, §5.6). APP-ONLY. The two system calls the Return hold needs besides the
// tap itself: posting a replayed key, and asking the window server whether a pop-up is on screen.

import AppKit
import CoreGraphics

/// Posts replayed keys (the held Return, the keys typed during the hold) stamped with the snippet marker, so neither
/// Strike's own tap nor upstream's snippet tap mistakes them for a person typing. Key code plus modifier flags is
/// enough to reproduce what was typed on the same layout, which the text of a hold always is.
final class LuskoWriterKeyReplayer: LuskoWriterKeyReplaying {
    /// This launch's marker: the shared constant mixed with a nonce, so another copy of the app never mistakes these keys for its own.
    static let instanceNonce = LuskoWriterOwnKey.makeNonce()
    static let ownMarker = LuskoWriterOwnKey.marker(nonce: instanceNonce)

    /// Modifier bits worth carrying across. Everything else (non-coalesced, source flags) belongs to the original event.
    private static let carried: UInt64 = CGEventFlags.maskShift.rawValue | CGEventFlags.maskControl.rawValue
        | CGEventFlags.maskAlternate.rawValue | CGEventFlags.maskCommand.rawValue | CGEventFlags.maskAlphaShift.rawValue
        | CGEventFlags.maskSecondaryFn.rawValue | CGEventFlags.maskNumericPad.rawValue

    static func replayableFlags(_ raw: UInt64) -> UInt64 { raw & carried }

    /// `characters`: the text the original event carried. A key code alone only reproduces the character that code makes on the
    /// current layout; an event from a keystroke injector, a remote or KVM HID, a text expander or dictation carries its text
    /// separately from its code (code 0 for every letter, say), and replaying only the code typed `a` for each of them
    /// (2026-10-26: `is` became `as` when the `i` was queued behind a fix). The text rides along on a plain key; a shortcut
    /// (Command or Control held) is replayed by its code alone, as before.
    func post(keyCode: Int, flags: UInt64, characters: String? = nil) {
        let source = CGEventSource(stateID: .hidSystemState)
        source?.userData = Self.ownMarker
        let shortcut = flags & (CGEventFlags.maskCommand.rawValue | CGEventFlags.maskControl.rawValue) != 0
        let text = shortcut ? [] : Array((characters ?? "").utf16)
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(keyCode), keyDown: down) else { continue }
            event.flags = CGEventFlags(rawValue: flags)
            if !text.isEmpty { event.keyboardSetUnicodeString(stringLength: text.count, unicodeString: text) }
            event.post(tap: .cghidEventTap)
        }
    }
}

enum LuskoWriterSystemPopupProbe {
    /// `CGWindowListCopyWindowInfo` for on-screen windows: no Accessibility, no role query (§4.1, §5.6). A few ms.
    static func windows() -> [LuskoWriterWindowInfo] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return [] }
        var bundleIDs = [Int32: String]()
        return list.compactMap { entry in
            guard let pid = (entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let layer = (entry[kCGWindowLayer as String] as? NSNumber)?.intValue, layer > 0 else { return nil }
            let bounds = entry[kCGWindowBounds as String] as? [String: Any]
            let bundle: String
            if let cached = bundleIDs[pid] {
                bundle = cached
            } else {
                bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? ""
                bundleIDs[pid] = bundle
            }
            return LuskoWriterWindowInfo(
                ownerPID: pid, ownerBundleID: bundle, layer: layer,
                alpha: (entry[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1,
                width: (bounds?["Width"] as? NSNumber)?.doubleValue ?? 0,
                height: (bounds?["Height"] as? NSNumber)?.doubleValue ?? 0)
        }
    }

    static func popupOpen(frontPID: pid_t) -> Bool {
        LuskoWriterPopupSignal.popupOpen(windows: windows(), frontPID: frontPID,
                                         ownPID: ProcessInfo.processInfo.processIdentifier)
    }
}
