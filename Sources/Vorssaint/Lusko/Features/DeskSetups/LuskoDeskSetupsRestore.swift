// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Bringing a setup back, as decisions: which window is which, what to move, what to wait for and why something
// stayed. The live service feeds it the windows it sees and carries the moves out. Pure. TEST-LINKED.
//
// A window is matched by the first rule that fits: (1) the same window, while its app has not restarted;
// (2) the same app and title; (3) the app's remaining windows, in saved order. Windows that are not in the
// setup are never touched.

import Foundation

enum LuskoDeskMissReason: CaseIterable, Equatable {
    case missingMonitor, otherDesktop, fullScreen, appClosed, couldNotOpen, noWindow, refused
}

enum LuskoDeskOutcome: Equatable {
    case placed
    case missed(LuskoDeskMissReason)
}

struct LuskoDeskRestoreSession {
    /// How long opened apps have to show their windows.
    static let openingLimit: TimeInterval = 20
    /// An opened app's window count has to hold this long before the order rule guesses with fewer windows.
    static let settleTime: TimeInterval = 2

    struct Move: Equatable {
        let index: Int
        let window: LuskoDeskLiveWindow
        let frame: LuskoDeskRect
    }

    struct Seen {
        var windows: [LuskoDeskLiveWindow]
        var monitors: [LuskoDeskMonitor]
        /// Apps with a window on another desktop.
        var appsElsewhere: Set<String> = []
    }

    let setup: LuskoDeskSetup
    private(set) var outcomes: [LuskoDeskOutcome?]
    /// Closed apps the caller has to open, in saved order.
    let appsToOpen: [String]
    private let openClosedApps: Bool
    private let running: Set<String>
    /// Apps whose windows are still to come.
    private var waiting: Set<String>
    private var failed: Set<String> = []
    private var claimed: Set<WindowLayoutWindowKey> = []
    private var counts: [String: (count: Int, since: TimeInterval)] = [:]
    private let deadline: TimeInterval

    init(setup: LuskoDeskSetup, monitors: [LuskoDeskMonitor], running: Set<String>, launching: Set<String>,
         openClosedApps: Bool, now: TimeInterval) {
        self.setup = setup
        self.openClosedApps = openClosedApps
        self.running = running
        outcomes = Array(repeating: nil, count: setup.windows.count)
        deadline = now + Self.openingLimit
        // An app is not opened for windows whose monitor is not connected: they would not move.
        let map = LuskoDeskPlacement.MonitorMap(setup: setup, current: monitors)
        var seen = Set<String>()
        let closed = setup.windows
            .filter { !running.contains($0.app) && map.connected(for: $0.monitor) != nil }
            .map(\.app)
            .filter { seen.insert($0).inserted }
        appsToOpen = openClosedApps ? closed : []
        waiting = launching.union(appsToOpen)
    }

    var isFinished: Bool { !outcomes.contains(nil) }

    mutating func couldNotOpen(_ app: String) {
        failed.insert(app)
        waiting.remove(app)
    }

    /// A move the window did not take.
    mutating func refused(_ index: Int) {
        outcomes[index] = .missed(.refused)
    }

    private var pending: [Int] { outcomes.indices.filter { outcomes[$0] == nil } }

    mutating func step(_ seen: Seen, now: TimeInterval) -> [Move] {
        let map = LuskoDeskPlacement.MonitorMap(setup: setup, current: seen.monitors)
        let expired = now >= deadline
        var moves: [Move] = []

        func claim(_ index: Int, _ window: LuskoDeskLiveWindow) {
            claimed.insert(window.key)
            // A window on a missing monitor still claims its live window, so the order rule cannot hand that
            // window to another entry.
            if let monitor = map.connected(for: setup.windows[index].monitor) {
                if window.isFullScreen {
                    outcomes[index] = .missed(.fullScreen)
                } else {
                    outcomes[index] = .placed
                    moves.append(Move(index: index, window: window,
                                      frame: LuskoDeskPlacement.frame(of: setup.windows[index], on: monitor)))
                }
            } else {
                outcomes[index] = .missed(.missingMonitor)
            }
        }
        func free(_ app: String) -> [LuskoDeskLiveWindow] {
            seen.windows.filter { $0.app == app && !claimed.contains($0.key) }
                .sorted { $0.key.windowID < $1.key.windowID }
        }

        for index in pending {
            let saved = setup.windows[index]
            if let window = free(saved.app).first(where: { $0.key == saved.key }) { claim(index, window) }
        }
        for index in pending {
            let saved = setup.windows[index]
            guard !saved.title.isEmpty else { continue }
            if let window = free(saved.app).first(where: { $0.title == saved.title }) { claim(index, window) }
        }
        var apps = Set<String>()
        for app in pending.map({ setup.windows[$0].app }) where apps.insert(app).inserted {
            let slots = pending.filter { setup.windows[$0].app == app }
            let windows = free(app)
            if waiting.contains(app), !expired, windows.count < slots.count {
                if counts[app]?.count != windows.count { counts[app] = (windows.count, now) }
                if windows.isEmpty || now - (counts[app]?.since ?? now) < Self.settleTime { continue }
            }
            for (index, window) in zip(slots, windows) { claim(index, window) }
            // What was opened has shown what it has.
            if !windows.isEmpty { waiting.remove(app) }
        }

        for index in pending {
            let saved = setup.windows[index]
            let connected = map.connected(for: saved.monitor) != nil
            if connected, !expired, waiting.contains(saved.app) { continue }
            let reason: LuskoDeskMissReason
            if !connected {
                reason = .missingMonitor
            } else if failed.contains(saved.app) {
                reason = .couldNotOpen
            } else if seen.appsElsewhere.contains(saved.app) {
                reason = .otherDesktop
            } else if !openClosedApps, !running.contains(saved.app) {
                reason = .appClosed
            } else {
                reason = .noWindow
            }
            outcomes[index] = .missed(reason)
        }
        return moves
    }
}
