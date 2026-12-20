// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-J, slice M5. The marks kept on screen after B (docs/lusko/MEASURE.md §2 row 17).
// APP-ONLY and thin: it draws what a `LuskoMeasureSession` (seeded with the marks) says,
// on one click-through panel per display. It owns no input; the shortcut, handled by
// `LuskoMeasureService`, brings the marks back to the interactive overlay.

import AppKit

@MainActor
final class LuskoMeasureBackgroundController {
    let marks: [LuskoMeasureMark]
    let displays: [LuskoMeasureDisplay]
    private var panels: [LuskoMeasureBackgroundPanel] = []
    private var observer: NSObjectProtocol?
    private let onEnd: (LuskoMeasureBackgroundController) -> Void
    private var ended = false

    init(displays: [LuskoMeasureDisplay], marks: [LuskoMeasureMark], units: LuskoRulerUnits,
         sensitivity: Int, appearance: LuskoMeasureAppearance,
         onEnd: @escaping (LuskoMeasureBackgroundController) -> Void) {
        self.displays = displays
        self.marks = marks
        self.onEnd = onEnd
        var session = LuskoMeasureSession(displays: displays, units: units, sensitivity: sensitivity,
                                          showUnits: appearance.showUnits)
        session.seed(marks)
        for screen in NSScreen.screens {
            guard let display = session.display(id: screen.displayID) else { continue }
            let panel = LuskoMeasureBackgroundPanel(screen: screen, display: display)
            let held = session.held.items.filter { $0.mark.displayID == display.id }.map { item in
                LuskoMeasureHeldRender(id: item.id,
                                       shape: LuskoMeasureShapeRender(mark: item.mark,
                                                                      labels: session.labels(for: item.mark)),
                                       hovered: false, badgeHot: false)
            }
            panel.measureView.render = LuskoMeasureRender(
                held: held,
                dimensions: session.dimensions(on: display.id) { _ in nil },
                appearance: appearance, showBadges: false)
            panels.append(panel)
        }
        // A changed display layout makes the saved pixels meaningless: stop drawing them.
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.end() }
            }
    }

    func present() {
        guard !panels.isEmpty else { end(); return }
        panels.forEach { $0.orderFrontRegardless() }
    }

    func end() {
        guard !ended else { return }
        ended = true
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        panels.forEach { $0.orderOut(nil) }
        panels = []
        onEnd(self)
    }
}
