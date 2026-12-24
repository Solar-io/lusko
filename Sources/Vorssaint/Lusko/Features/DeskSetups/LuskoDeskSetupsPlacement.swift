// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Saving: what a setup remembers about the windows on screen. Restoring: which connected monitor stands for a
// saved one, and where a window goes on it. Pure. TEST-LINKED.

import Foundation

/// A window as it is now.
struct LuskoDeskLiveWindow: Equatable {
    var key: WindowLayoutWindowKey
    var app: String
    var appName: String
    var title: String
    var frame: LuskoDeskRect
    var isFullScreen = false
}

enum LuskoDeskPlacement {
    /// The monitor most of the window is on, or the nearest one when it is on none.
    static func monitor(for frame: LuskoDeskRect, in monitors: [LuskoDeskMonitor]) -> LuskoDeskMonitor? {
        if let best = monitors.max(by: { frame.overlap($0.frame) < frame.overlap($1.frame) }),
           frame.overlap(best.frame) > 0 {
            return best
        }
        func distance(_ monitor: LuskoDeskMonitor) -> Double {
            hypot(monitor.frame.midX - frame.midX, monitor.frame.midY - frame.midY)
        }
        return monitors.min { distance($0) < distance($1) }
    }

    /// The saved form of the visible windows. Full screen windows are left out.
    static func capture(_ live: [LuskoDeskLiveWindow], monitors: [LuskoDeskMonitor],
                        neverLearn: UserDefaults = .standard) -> [LuskoDeskWindow] {
        live.filter { !$0.isFullScreen }
            .sorted { $0.key.windowID < $1.key.windowID }
            .compactMap { window in
                guard let monitor = monitor(for: window.frame, in: monitors) else { return nil }
                return LuskoDeskWindow(app: window.app, appName: window.appName,
                                       title: LuskoNeverLearn.covers(window.app, in: neverLearn) ? "" : window.title,
                                       monitor: monitor,
                                       x: window.frame.x - monitor.usable.x, y: window.frame.y - monitor.usable.y,
                                       width: window.frame.width, height: window.frame.height,
                                       processID: window.key.processID, launchTime: window.key.processLaunchTime,
                                       windowID: window.key.windowID)
            }
    }

    private static func identity(_ monitor: LuskoDeskMonitor) -> String {
        "\(monitor.id)|\(monitor.name)|\(monitor.frame.width)x\(monitor.frame.height)"
    }

    private static func model(_ monitor: LuskoDeskMonitor) -> String {
        "\(monitor.name)|\(monitor.frame.width)x\(monitor.frame.height)"
    }

    private static func leftToRight(_ a: LuskoDeskMonitor, _ b: LuskoDeskMonitor) -> Bool {
        (a.frame.x, a.frame.y) < (b.frame.x, b.frame.y)
    }

    /// Saved monitor to connected monitor. A saved monitor that is not in the result is not connected.
    ///
    /// 1. Identical monitors (same name and size), all of them connected: left to right, because their ids can
    ///    swap after replugging.
    /// 2. The same id.
    /// 3. The same name and size, left to right.
    struct MonitorMap {
        private var byIdentity: [String: LuskoDeskMonitor] = [:]

        init(setup: LuskoDeskSetup, current: [LuskoDeskMonitor]) {
            var saved: [LuskoDeskMonitor] = []
            var seen = Set<String>()
            // The setup's list first; a window's own monitor entry only adds what that list does not have.
            for monitor in setup.monitors + setup.windows.map(\.monitor)
            where seen.insert(LuskoDeskPlacement.identity(monitor)).inserted {
                saved.append(monitor)
            }
            var found: [String: LuskoDeskMonitor] = [:]
            var taken = Set<Int>()
            func assign(_ monitor: LuskoDeskMonitor, _ index: Int) {
                found[LuskoDeskPlacement.identity(monitor)] = current[index]
                taken.insert(index)
            }
            func free(_ monitor: LuskoDeskMonitor) -> Bool { found[LuskoDeskPlacement.identity(monitor)] == nil }

            for (model, group) in Dictionary(grouping: saved, by: LuskoDeskPlacement.model) where group.count > 1 {
                let indices = current.indices.filter { LuskoDeskPlacement.model(current[$0]) == model }
                    .sorted { LuskoDeskPlacement.leftToRight(current[$0], current[$1]) }
                guard indices.count == group.count else { continue }
                for (monitor, index) in zip(group.sorted(by: LuskoDeskPlacement.leftToRight), indices) {
                    assign(monitor, index)
                }
            }
            for monitor in saved where free(monitor) {
                if let index = current.indices.first(where: { !taken.contains($0) && current[$0].id == monitor.id }) {
                    assign(monitor, index)
                }
            }
            for monitor in saved.sorted(by: LuskoDeskPlacement.leftToRight) where free(monitor) {
                let same = current.indices.filter {
                    !taken.contains($0) && LuskoDeskPlacement.model(current[$0]) == LuskoDeskPlacement.model(monitor)
                }
                if let index = same.min(by: { LuskoDeskPlacement.leftToRight(current[$0], current[$1]) }) {
                    assign(monitor, index)
                }
            }
            byIdentity = found
        }

        func connected(for saved: LuskoDeskMonitor) -> LuskoDeskMonitor? {
            byIdentity[LuskoDeskPlacement.identity(saved)]
        }
    }

    /// Where `window` goes on `monitor`. With the usable area's size unchanged it goes exactly where it was.
    /// Otherwise position and size scale with the usable area and the result is kept inside it. A frame no real
    /// window has (the file can come from an imported backup) is kept inside it too.
    static func frame(of window: LuskoDeskWindow, on monitor: LuskoDeskMonitor) -> LuskoDeskRect {
        let old = window.monitor.usable, new = monitor.usable
        let exact = LuskoDeskRect(x: new.x + window.x, y: new.y + window.y, width: window.width, height: window.height)
        if abs(old.width - new.width) < 0.5, abs(old.height - new.height) < 0.5,
           exact.width > 0, exact.width <= new.width * 4, exact.height > 0, exact.height <= new.height * 4,
           exact.overlap(new) >= min(40, exact.width) * min(40, exact.height) {
            return exact
        }
        func finite(_ value: Double, or fallback: Double) -> Double { value.isFinite ? value : fallback }
        let scaleX = old.width > 0 ? finite(new.width / old.width, or: 1) : 1
        let scaleY = old.height > 0 ? finite(new.height / old.height, or: 1) : 1
        let width = min(max(finite((window.width * scaleX).rounded(), or: new.width), min(80, new.width)), new.width)
        let height = min(max(finite((window.height * scaleY).rounded(), or: new.height), min(80, new.height)),
                         new.height)
        let x = min(max(finite((new.x + window.x * scaleX).rounded(), or: new.x), new.x), new.maxX - width)
        let y = min(max(finite((new.y + window.y * scaleY).rounded(), or: new.y), new.y), new.maxY - height)
        return LuskoDeskRect(x: x, y: y, width: width, height: height)
    }
}
