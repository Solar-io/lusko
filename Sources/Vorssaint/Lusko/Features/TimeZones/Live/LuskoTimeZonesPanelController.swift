// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Time Zones: the panel under the menu bar clock. APP-ONLY. Opened by a click on the clock or by the shortcut, closed by
// a second one, Escape or a click anywhere else. It is as tall as what it shows, up to the screen, and it never activates
// Lusko: the app you were in keeps its place, and gets the keyboard back when the panel closes.

import AppKit
import SwiftUI

@MainActor
final class LuskoTimeZonesPanelController: NSObject, NSWindowDelegate {
    static let shared = LuskoTimeZonesPanelController()

    private var panel: LuskoWebMenuBarPanel?
    private var closedByClickAway: Date?
    /// Where the clock was when the panel opened. Adding a city can move the clock; the panel stays under the pointer.
    private var anchor: CGRect?
    private var keyMonitor: Any?

    private var service: LuskoTimeZonesService { .shared }

    func toggle() {
        if panel != nil { return close() }
        // A click on the clock while the panel is open first takes the keyboard from it, which closes it, and then
        // arrives here. That click meant close.
        if let closed = closedByClickAway, Date().timeIntervalSince(closed) < 0.3 { return }
        open()
    }

    private func open() {
        anchor = service.statusItem?.isVisible == true ? service.statusItem?.button?.window?.frame : nil
        service.panelChanged(isOpen: true)
        service.model.reset()
        let root = LuskoTimeZonesPanel(
            model: service.model,
            maxHeight: maxHeight,
            minHeight: LuskoWebPanelPlacement.minHeight,
            copy: { [weak self] done in self?.service.copyTimes(then: done) },
            openSettings: { [weak self] in
                self?.close()
                _ = LuskoNavRoute.openPage(forItemID: LuskoTimeZonesFeature.id)
            },
            heightChanged: { [weak self] in self?.fit(height: $0) })
        let hosting = NSHostingView(rootView: root)
        // The panel takes its size from `heightChanged`; the hosting view must not hold it to another one.
        hosting.sizingOptions = []
        let panel = LuskoWebMenuBarPanel(content: hosting, frame: frame(height: 420))
        panel.delegate = self
        panel.onEscape = { [weak self] in self?.escape() }
        self.panel = panel
        hosting.layoutSubtreeIfNeeded()
        panel.makeKeyAndOrderFront(nil)
        watchKeys()
    }

    func close() {
        guard let panel else { return }
        self.panel = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        panel.delegate = nil
        panel.orderOut(nil)
        panel.contentView = nil
        service.panelChanged(isOpen: false)
    }

    func windowDidResignKey(_ notification: Notification) {
        guard notification.object as? NSPanel === panel else { return }
        closedByClickAway = Date()
        close()
    }

    // MARK: Size and place

    private var maxHeight: CGFloat {
        let screen = service.statusItem?.button?.window?.screen ?? NSScreen.main
        return min(760, (screen?.visibleFrame.height ?? 700) - 24)
    }

    /// Under the clock, or at the top right of the screen when there is no clock in the menu bar to hang it on.
    private func frame(height: CGFloat) -> CGRect {
        let screens = NSScreen.screens.map {
            LuskoWebPanelPlacement.Screen(frame: $0.frame, visibleFrame: $0.visibleFrame)
        }
        return LuskoWebPanelPlacement.frame(icon: anchor, screens: screens,
                                            size: CGSize(width: LuskoTimeZonesPanel.width, height: height))
    }

    /// The top edge stays where it is; only the bottom moves as cities come and go.
    private func fit(height: CGFloat) {
        guard let panel, height > 0 else { return }
        let wanted = frame(height: ceil(height))
        if panel.frame != wanted { panel.setFrame(wanted, display: true) }
    }

    // MARK: Keys

    /// Left and right move the time whatever has the keyboard, except while there is text to move the caret through.
    private func watchKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return event }
                return self.takes(event) ? nil : event
            }
        }
    }

    private func takes(_ event: NSEvent) -> Bool {
        guard let panel, event.window === panel else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let left = 123, right = 124, escapeKey = 53
        if Int(event.keyCode) == escapeKey, modifiers.isEmpty {
            escape()
            return true
        }
        guard [left, right].contains(Int(event.keyCode)), modifiers.isEmpty || modifiers == .shift else { return false }
        if let text = panel.firstResponder as? NSTextView {
            guard text.string.isEmpty else { return false }
        } else if panel.firstResponder is NSControl {
            // The date field moves between day and month with these.
            return false
        }
        // One step, or an hour with Shift.
        let model = service.model
        let direction = Int(event.keyCode) == right ? 1 : -1
        switch model.page {
        case .clocks: model.scrub(bySteps: direction * (modifiers == .shift ? 60 / LuskoTimeZonesModel.scrubStep : 1))
        case .meeting: model.moveMeetingStart(bySteps: direction * (modifiers == .shift ? 60 / model.settings.step : 1))
        }
        return true
    }

    /// Escape empties the field first, then closes.
    private func escape() {
        if service.model.page == .clocks, !service.model.text.isEmpty { service.model.text = "" } else { close() }
    }
}
