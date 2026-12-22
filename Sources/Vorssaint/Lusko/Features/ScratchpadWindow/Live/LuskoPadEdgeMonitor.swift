// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Watches the pointer for the docked scratchpad. It only looks: the events go
// on to whatever is under the pointer, so a scroll bar at the edge of the
// screen keeps working. It runs only while the pad is docked and an edge
// opening is chosen, and mouse moves need no permission. The rules are in
// `../LuskoPadDock.swift`. Not compiled by the test runner (`Live/`).

import AppKit

final class LuskoPadEdgeMonitor {
    /// The display whose edge was reached, and whether Command opened it.
    var onReach: ((_ screen: CGRect, _ byCommand: Bool) -> Void)?

    private var watch = LuskoPadEdgeWatch()
    private var monitors: [Any] = []
    private var pendingCheck: DispatchWorkItem?
    private var side = LuskoPadDock.off
    private var opening = LuskoPadEdgeOpening.off

    func sync(side: LuskoPadDock, opening: LuskoPadEdgeOpening) {
        guard side != .off, opening != .off else { return stop() }
        if side != self.side || opening != self.opening { stop() }
        self.side = side
        self.opening = opening
        guard monitors.isEmpty else { return }
        // Drags are watched only to be refused: one that ends at the edge must
        // not open the pad with the next small move.
        let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let token = NSEvent.addGlobalMonitorForEvents(matching: moves, handler: { [weak self] event in
            self?.pointerMoved(event)
        }) { monitors.append(token) }
        if let token = NSEvent.addLocalMonitorForEvents(matching: moves, handler: { [weak self] event in
            self?.pointerMoved(event)
            return event
        }) { monitors.append(token) }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        pendingCheck?.cancel()
        pendingCheck = nil
        watch = LuskoPadEdgeWatch()
    }

    private func pointerMoved(_ event: NSEvent) {
        check(flags: event.modifierFlags, isDragging: event.type != .mouseMoved)
    }

    private func check(flags: NSEvent.ModifierFlags, isDragging: Bool) {
        let held = flags.intersection([.command, .option, .control, .shift])
        let step = watch.pointer(at: NSEvent.mouseLocation,
                                 keys: held.isEmpty ? .none : (held == .command ? .command : .other),
                                 isDragging: isDragging || NSEvent.pressedMouseButtons != 0,
                                 now: ProcessInfo.processInfo.systemUptime,
                                 side: side, opening: opening,
                                 screens: NSScreen.screens.map(\.frame))
        switch step {
        case .none:
            break
        case .wait(let seconds):
            pendingCheck?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.check(flags: NSEvent.modifierFlags, isDragging: false)
            }
            pendingCheck = work
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        case .fire(let screen, let byCommand):
            pendingCheck?.cancel()
            pendingCheck = nil
            onReach?(screen, byCommand)
        }
    }
}
