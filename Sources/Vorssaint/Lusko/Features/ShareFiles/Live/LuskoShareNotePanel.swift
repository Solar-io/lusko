// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The short note under the menu bar icon: uploading, link copied, or what went wrong. It takes no clicks and no focus,
// so sharing from Finder never pulls anyone out of Finder. APP-ONLY.

import AppKit
import SwiftUI

@MainActor
final class LuskoShareNotePanel {
    private var panel: NSPanel?
    private var generation = 0

    func show(_ content: LuskoShareNoteContent, under button: NSStatusBarButton?, for seconds: TimeInterval) {
        generation += 1
        let shown = generation
        let host = NSHostingView(rootView: LuskoShareNoteView(content: content))
        let size = host.fittingSize
        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.contentView = host
        panel.setFrame(frame(size, under: button), display: true)
        if !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            panel.animator().alphaValue = 1
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            if self?.generation == shown { self?.hide() }
        }
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        generation += 1
        let hidden = generation
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated { if self?.generation == hidden { panel.orderOut(nil) } }
        })
    }

    /// Centred under the icon and inside its screen; top right where there is no icon.
    private func frame(_ size: NSSize, under button: NSStatusBarButton?) -> NSRect {
        let icon = button?.window?.frame
        let screen = icon.flatMap { frame in NSScreen.screens.first { $0.frame.intersects(frame) } } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1024, height: 768)
        let left = icon.map { $0.midX - size.width / 2 } ?? visible.maxX - size.width - 10
        return NSRect(x: min(max(left, visible.minX + 10), visible.maxX - size.width - 10),
                      y: min(icon?.minY ?? visible.maxY, visible.maxY) - size.height - 6, width: size.width, height: size.height)
    }

    private func makePanel() -> NSPanel {
        let made = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        made.isOpaque = false
        made.backgroundColor = .clear
        made.hasShadow = true
        made.level = .statusBar
        made.ignoresMouseEvents = true
        made.isReleasedWhenClosed = false
        made.hidesOnDeactivate = false
        made.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        return made
    }
}
