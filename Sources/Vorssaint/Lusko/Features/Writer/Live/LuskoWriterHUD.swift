// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-5 (docs/lusko/WPW-WRITER.md §5.2 ask-first, §8). APP-ONLY. The note Strike shows after it fixes a
// line: "Fixed: ...  Return to send · ⌘Z to revert" while a Return is waiting for its second press, and a short
// "Fixed" flash when a fix was sent at once. It draws Strike's own HUD (LuskoWriterStrikeHUD: the design's dark pill with a
// glyph per state, a speech bubble over the fixed line), a non-activating panel that is never key, so showing it cannot move the caret
// or steal the Return.
//
// The ask-state note is shown even when the "show a note" setting is off: that note is the only way to know the
// message is waiting for a second Return. The setting governs the at-once flash.

import AppKit

@MainActor
final class LuskoWriterHUD {
    private let panel = LuskoWriterStrikeHUD()
    private var hideTask: DispatchWorkItem?
    private(set) var isShowing = false

    /// Seconds an ask-state note stays up without a key: long enough to read, short enough not to linger.
    nonisolated static let askSeconds: TimeInterval = 8
    /// Design section 3.2: Fixed stays 1.8 s.
    nonisolated static let flashSeconds: TimeInterval = LuskoWriterHUDSpec.fixedSeconds

    private var anchorObserver: NSObjectProtocol?

    init() {
        anchorObserver = NotificationCenter.default.addObserver(forName: LuskoWriterHUDAnchor.updated, object: nil, queue: .main) {
            [weak self] note in
            guard let rect = (note.object as? NSValue)?.rectValue else { return }
            MainActor.assumeIsolated { self?.panel.reanchor(rect) }
        }
    }

    /// `glyph` nil: chosen from the strings (LuskoWriterHUDContent.glyph). The bubble sits over the last fixed line when its rect was
    /// read within the last second, then the caret's line, then the last rect known, and bottom-centre only when there is none.
    func show(title: String, detail: String, seconds: TimeInterval, glyph: LuskoWriterHUDGlyph? = nil, progress: Bool = false) {
        let content = LuskoWriterHUDContent(glyph: glyph ?? LuskoWriterHUDContent.glyph(title: title, detail: detail), title: title,
                                            detail: detail, progress: progress || title == LuskoWriterStrings.hudManualWorking,
                                            seconds: seconds)
        show(content)
    }

    /// Over the last fixed line when its rect is fresh; otherwise the caret's line, the last rect known, the bottom of the screen.
    func show(_ content: LuskoWriterHUDContent) { show(content, anchorAX: LuskoWriterHUDAnchor.recent()) }

    func show(_ content: LuskoWriterHUDContent, anchorAX: CGRect?) {
        hideTask?.cancel()
        panel.show(content, anchorAX: anchorAX)
        isShowing = true
        let task = DispatchWorkItem { [weak self] in self?.hide() }
        hideTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + content.seconds, execute: task)
    }

    func hide() {
        hideTask?.cancel()
        hideTask = nil
        guard isShowing else { return }
        isShowing = false
        panel.hide()
    }
}

/// The caret's line in the app in front, as Accessibility reports it now: the bubble's second choice when a note has no rect of its own.
/// A short budget, because it runs on the main thread, and it answers nil for Strike's own windows.
@MainActor
enum LuskoWriterHUDCaret {
    private static let ax = LuskoWriterAX(backend: LuskoWriterSystemAXBackend())
    static let budget: TimeInterval = 0.12

    static func rect() -> CGRect? {
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        if let line = ax.caretLineRect(pid: app.processIdentifier, budget: budget) { return line }
        return fieldTopRect(pid: app.processIdentifier)
    }

    /// Chromium and Electron fields (Brave, chat composers) do not report where a character is, but the focused field's frame is always
    /// there: a short strip along its top edge stands in for the line, so the bubble sits above the field and not at the screen's bottom.
    private static func fieldTopRect(pid: Int32) -> CGRect? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, Float(budget))
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused) == .success, let focused,
              CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, Float(budget))
        var pos: CFTypeRef?, size: CFTypeRef?
        var origin = CGPoint.zero, extent = CGSize.zero
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &pos) == .success, let pos,
              AXValueGetValue(pos as! AXValue, .cgPoint, &origin),
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size) == .success, let size,
              AXValueGetValue(size as! AXValue, .cgSize, &extent),
              extent.width > 0, extent.height > 0, origin.x.isFinite, origin.y.isFinite else { return nil }
        return CGRect(x: origin.x, y: origin.y, width: min(extent.width, 240), height: min(extent.height, 22))
    }
}
