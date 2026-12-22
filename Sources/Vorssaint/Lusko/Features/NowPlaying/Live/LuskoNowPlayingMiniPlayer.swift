// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The floating mini player's window: above other windows and on every Space, dragged by hand, never taking the keyboard
// from the app in front. APP-ONLY. Where it may sit is decided by `LuskoNowPlayingMiniPlacement`.

import AppKit
import SwiftUI

@MainActor
final class LuskoNowPlayingMiniPlayer: NSObject, NSWindowDelegate {
    static let shared = LuskoNowPlayingMiniPlayer()

    private var panel: LuskoNowPlayingPanel?
    private var size: LuskoNowPlayingMiniSize?
    private var placing = false

    /// Idempotent.
    func reconcile() {
        let service = LuskoNowPlayingService.shared
        guard service.isRunning, service.options.miniPlayer else { close(); return }
        if let panel {
            if size != service.options.miniSize { resize(panel, to: service.options.miniSize) }
        } else {
            open(service.options.miniSize)
        }
    }

    private static var screens: [CGRect] {
        // The first screen is the one with the menu bar.
        NSScreen.screens.map(\.visibleFrame)
    }

    private func open(_ size: LuskoNowPlayingMiniSize) {
        let frame = LuskoNowPlayingMiniPlacement.frame(size: size.size, saved: LuskoNowPlayingDefaults.miniOrigin(), screens: Self.screens)
        let panel = LuskoNowPlayingPanel(frame: frame)
        self.panel = panel
        self.size = size
        panel.contentView = LuskoNowPlayingPanelHost(rootView: LuskoNowPlayingMini())
        panel.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        LuskoNowPlayingService.shared.beginWatching()
        panel.orderFrontRegardless()
        panel.startWithoutFocus()
    }

    private func close() {
        guard let panel else { return }
        NotificationCenter.default.removeObserver(self, name: NSApplication.didChangeScreenParametersNotification, object: nil)
        panel.delegate = nil
        panel.close()
        self.panel = nil
        size = nil
        LuskoNowPlayingService.shared.endWatching()
    }

    private func resize(_ panel: NSPanel, to size: LuskoNowPlayingMiniSize) {
        self.size = size
        let screen = panel.screen?.visibleFrame ?? Self.screens.first ?? panel.frame
        place(panel, at: LuskoNowPlayingMiniPlacement.resized(panel.frame, to: size.size, in: screen))
        LuskoNowPlayingDefaults.setMiniOrigin(panel.frame.origin)
    }

    /// A screen came or went. The remembered place stays what the person chose, so it is back when the screen is.
    @objc private func screensChanged() {
        guard let panel, let size else { return }
        place(panel, at: LuskoNowPlayingMiniPlacement.frame(size: size.size, saved: LuskoNowPlayingDefaults.miniOrigin() ?? panel.frame.origin,
                                                           screens: Self.screens))
    }

    private func place(_ panel: NSPanel, at frame: CGRect) {
        placing = true
        panel.setFrame(frame, display: true)
        placing = false
    }

    func windowDidMove(_ notification: Notification) {
        guard !placing, let panel else { return }
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(remember), object: nil)
        // Once, when the drag has come to rest.
        if panel.isVisible { perform(#selector(remember), with: nil, afterDelay: 0.4, inModes: [.common]) }
    }

    @objc private func remember() {
        guard let panel else { return }
        LuskoNowPlayingDefaults.setMiniOrigin(panel.frame.origin)
    }
}

final class LuskoNowPlayingPanel: OverlayPanel {
    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isMovableByWindowBackground = true
        animationBehavior = .utilityWindow
        title = LuskoNowPlayingStrings.current.title
    }

    override var canBecomeKey: Bool { true }
}

extension NSWindow {
    /// With keyboard navigation on, macOS would open a window with a ring around its first button. Tab still reaches it.
    func startWithoutFocus() {
        DispatchQueue.main.async { [weak self] in self?.makeFirstResponder(nil) }
    }
}

/// The panel is never in front when it is clicked, so the first click has to count.
final class LuskoNowPlayingPanelHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }
}
