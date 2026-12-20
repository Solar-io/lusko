// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Tooltips for the screenshot editor and its popovers on macOS 27. APP-ONLY.
//
// SwiftUI's own tooltip bridge (`.help`) crashed the editor on the first macOS 27
// betas while it routed hover events, so upstream switched every editor tooltip off
// there (`screenshotSafeHelp`) and the icons said nothing. This draws them again
// without that bridge: a view behind each control watches the pointer with a plain
// tracking area, and one small panel of ours shows the name under the control. The
// panel never takes a click or the keyboard, and it closes on a press, a key, a
// scroll, or when the pointer leaves. Where it goes is decided in
// `LuskoHoverTipLayout` (tested).

import AppKit
import SwiftUI

/// Sits behind a control and reports the pointer entering and leaving it.
struct LuskoHoverTipAnchor: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> LuskoHoverTipAnchorView {
        let view = LuskoHoverTipAnchorView()
        view.text = text
        return view
    }

    func updateNSView(_ view: LuskoHoverTipAnchorView, context: Context) {
        view.text = text
    }

    static func dismantleNSView(_ view: LuskoHoverTipAnchorView, coordinator: ()) {
        LuskoHoverTipController.shared.leave(view)
    }
}

final class LuskoHoverTipAnchorView: NSView {
    var text = "" {
        didSet {
            if text != oldValue { LuskoHoverTipController.shared.textChanged(self) }
        }
    }

    private var trackingArea: NSTrackingArea?

    /// Presses go to the control in front; this only watches.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        LuskoHoverTipController.shared.enter(self)
    }

    override func mouseExited(with event: NSEvent) {
        LuskoHoverTipController.shared.leave(self)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { LuskoHoverTipController.shared.leave(self) }
        super.viewWillMove(toWindow: newWindow)
    }
}

/// One tip at a time, for the whole app.
final class LuskoHoverTipController {
    static let shared = LuskoHoverTipController()

    private var panel: NSPanel?
    private weak var owner: LuskoHoverTipAnchorView?
    /// A control that was pressed keeps quiet until the pointer leaves it, as system tips do.
    private weak var silenced: LuskoHoverTipAnchorView?
    private var pending: DispatchWorkItem?
    private var lastClosed = Date.distantPast
    private var eventMonitor: Any?
    private var resignObserver: NSObjectProtocol?

    private init() {}

    func enter(_ view: LuskoHoverTipAnchorView) {
        guard view !== silenced else { return }
        pending?.cancel()
        let showing = panel?.isVisible == true
        owner = view
        watchForDismissal()
        if showing || Date().timeIntervalSince(lastClosed) < LuskoHoverTipLayout.warmWindow {
            show()
            return
        }
        let work = DispatchWorkItem { [weak self] in self?.show() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + LuskoHoverTipLayout.delay, execute: work)
    }

    func leave(_ view: LuskoHoverTipAnchorView) {
        if silenced === view { silenced = nil }
        guard owner === view else { return }
        close()
    }

    func textChanged(_ view: LuskoHoverTipAnchorView) {
        if owner === view, panel?.isVisible == true { show() }
    }

    private func show() {
        pending = nil
        guard let view = owner, let window = view.window, window.isVisible,
              !view.text.isEmpty, NSEvent.pressedMouseButtons == 0
        else { return }
        let anchor = window.convertToScreen(view.convert(view.bounds, to: nil))
        // A control can move away under a still pointer (a bar that reflows) without an exit.
        guard anchor.insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation) else {
            close()
            return
        }
        let host = NSHostingController(rootView: LuskoHoverTipLabel(text: view.text))
        host.view.layoutSubtreeIfNeeded()
        let size = host.view.fittingSize
        guard size.width > 0, size.height > 0 else { return }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.appearance = window.effectiveAppearance
        panel.contentViewController = host
        let visible = (window.screen ?? NSScreen.main)?.visibleFrame ?? anchor.insetBy(dx: -4000, dy: -4000)
        panel.setFrame(LuskoHoverTipLayout.frame(size: size, anchor: anchor, visible: visible), display: true)
        panel.orderFrontRegardless()
    }

    private func close() {
        pending?.cancel()
        pending = nil
        if let panel, panel.isVisible {
            panel.orderOut(nil)
            panel.contentViewController = nil
            lastClosed = Date()
        }
        owner = nil
        stopWatching()
    }

    /// A press, a key or a scroll ends the tip; a pressed control stays quiet until left.
    private func watchForDismissal() {
        if eventMonitor == nil {
            eventMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel]
            ) { [weak self] event in
                guard let self else { return event }
                if event.type != .scrollWheel { self.silenced = self.owner }
                self.close()
                return event
            }
        }
        if resignObserver == nil {
            resignObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in self?.close() }
        }
    }

    private func stopWatching() {
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
        eventMonitor = nil
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
    }

    private func makePanel() -> NSPanel {
        let panel = OverlayPanel(contentRect: .zero,
                                 styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered,
                                 defer: true)
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.fullScreenAuxiliary, .transient, .ignoresCycle]
        return panel
    }
}

/// The tip itself: the name in ink, any keys after it quieter, on the editor's surface.
struct LuskoHoverTipLabel: View {
    let text: String

    var body: some View {
        let parts = LuskoHoverTipLayout.split(text)
        HStack(spacing: 6) {
            Text(parts.title)
                .foregroundStyle(LuskoTheme.ink)
            if let shortcut = parts.shortcut {
                Text(shortcut)
                    .foregroundStyle(LuskoTheme.muted)
            }
        }
        .font(.system(size: 11.5, weight: .medium))
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(LuskoTheme.surface))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(LuskoTheme.line, lineWidth: 1))
    }
}

extension View {
    /// The editor's own tooltip, for systems where SwiftUI's is switched off.
    func luskoHoverTip(_ text: String) -> some View {
        background(LuskoHoverTipAnchor(text: text))
    }
}
