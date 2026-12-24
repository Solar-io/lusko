// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// "Never learn from these apps" for pictures (docs/plans/app-exclusions.md, slice 2): which windows belong to a covered app. A screen capture
// asks by the window's OWNER, never the app in front. The rule itself is `LuskoNeverLearn`. TEST-LINKED.

import AppKit
import CoreGraphics
import CoreMedia

enum LuskoCoveredWindows {
    /// One on-screen window, in the window server's global top-left points.
    struct Window: Equatable {
        let id: CGWindowID
        let bundleID: String?
        let frame: CGRect
        /// Its owner could not be asked, so it is taken to be covered.
        var unidentified = false
    }

    /// The app that owns a window. A tool without a bundle id is still an app; no `App` at all means the owner is unknown.
    struct App { let bundleID: String? }

    /// The window server owns the menu bar and a layer the size of each screen, and is not an app.
    private static let windowServer = "Window Server"

    /// Said wherever a picture of one window, or a recording of it, is refused.
    static var refusal: String {
        LuskoLocale.language == .de
            ? "Lusko nimmt nie Passwort-Manager oder Apps auf, von denen es nie lernt."
            : "Lusko never captures password managers or apps it never learns from."
    }

    /// Said when a running recording is ended because a covered app could not be left out of it.
    static var recordingStopped: String {
        LuskoLocale.language == .de
            ? "Aufnahme beendet: Eine App, von der Lusko nie lernt, ließ sich nicht ausblenden."
            : "Recording stopped: an app Lusko never learns from could not be left out."
    }

    /// True when a covered window is over any part of `area`. `except` are windows the picture's filter already leaves out.
    static func overlaps(_ area: CGRect, windows: [Window], except: Set<CGWindowID> = [],
                         defaults: UserDefaults = .standard) -> Bool {
        windows.contains {
            !except.contains($0.id) && $0.frame.intersects(area)
                && ($0.unidentified || LuskoNeverLearn.covers($0.bundleID, in: defaults))
        }
    }

    // Every refusal below fails closed: a window list or an owner that cannot be read counts as covered.

    /// Whether the one window `entries` describes is refused. `entries` is nil when the window server gave no list.
    static func refuses(entries: [[String: Any]]?, app: (pid_t) -> App?, defaults: UserDefaults = .standard) -> Bool {
        guard let entry = entries?.first else { return true }
        if entry[kCGWindowOwnerName as String] as? String == windowServer { return false }
        guard let pid = entry[kCGWindowOwnerPID as String] as? pid_t, let owner = app(pid) else { return true }
        return LuskoNeverLearn.covers(owner.bundleID, in: defaults)
    }

    /// Whether a picture of `area` must not be taken, given the on-screen list.
    static func blocks(_ area: CGRect, entries: [[String: Any]]?, app: (pid_t) -> App?,
                       except: Set<CGWindowID> = [], defaults: UserDefaults = .standard) -> Bool {
        guard let entries else { return true }
        return overlaps(area, windows: windows(from: entries, app: app), except: except, defaults: defaults)
    }

    /// The apps among `running` that a recording must leave out.
    static func processes(among running: [(pid: pid_t, bundleID: String?)], defaults: UserDefaults = .standard) -> Set<pid_t> {
        Set(running.filter { LuskoNeverLearn.covers($0.bundleID, in: defaults) }.map(\.pid))
    }

    /// The window server's list as `Window`s. Invisible windows cannot show anything, so they cover nothing.
    static func windows(from info: [[String: Any]], app: (pid_t) -> App?) -> [Window] {
        info.compactMap { entry in
            if let alpha = entry[kCGWindowAlpha as String] as? Double, alpha <= 0.01 { return nil }
            let id = (entry[kCGWindowNumber as String] as? NSNumber)?.uint32Value ?? 0
            let frame = (entry[kCGWindowBounds as String] as? [String: CGFloat]).map {
                CGRect(x: $0["X"] ?? 0, y: $0["Y"] ?? 0, width: $0["Width"] ?? 0, height: $0["Height"] ?? 0)
            } ?? .infinite
            if entry[kCGWindowOwnerName as String] as? String == windowServer {
                return Window(id: id, bundleID: nil, frame: frame)
            }
            guard let pid = entry[kCGWindowOwnerPID as String] as? pid_t, let owner = app(pid) else {
                return Window(id: id, bundleID: nil, frame: frame, unidentified: true)
            }
            return Window(id: id, bundleID: owner.bundleID, frame: frame)
        }
    }

    // MARK: Live

    fileprivate static func app(_ pid: pid_t) -> App? {
        NSRunningApplication(processIdentifier: pid).map { App(bundleID: $0.bundleIdentifier) }
    }

    /// Whether this window's owner is covered, or cannot be told.
    static func covers(_ windowID: CGWindowID) -> Bool {
        refuses(entries: CGWindowListCopyWindowInfo([.optionIncludingWindow], windowID) as? [[String: Any]], app: app)
    }

    /// Whether a covered window is on screen over `area`, whatever its layer: a quick-access panel floats above ordinary windows.
    static func onScreen(over area: CGRect, except: Set<CGWindowID> = []) -> Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        return blocks(area, entries: list as? [[String: Any]], app: app, except: except)
    }

    fileprivate static func onScreenEntries() -> [[String: Any]]? {
        CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
    }

    static func runningProcesses() -> Set<pid_t> {
        processes(among: NSWorkspace.shared.runningApplications.map { ($0.processIdentifier, $0.bundleIdentifier) })
    }
}

/// Which frames of a running recording may not be written. The stream's filter is only replaced every second or so, so
/// each frame is checked against the window list until the filter leaves the new window out.
final class LuskoRecordingGate: @unchecked Sendable {
    private let lock = NSLock()
    /// The recorded part of the screen in global top-left points; nil when one window is recorded.
    private let area: CGRect?
    private let windowOwner: String?
    private let entries: () -> [[String: Any]]?
    private let app: (pid_t) -> LuskoCoveredWindows.App?
    /// Processes the filter leaves out.
    private var leftOut: Set<pid_t> = []
    /// Owners nobody could name when the recording started. A listed app can always be named, and holding every frame
    /// back for some helper tool's window would leave an empty video. One that turns up later still counts as covered.
    private var strangers: Set<pid_t> = []
    private var names: [pid_t: LuskoCoveredWindows.App] = [:]
    /// Frames taken before the last filter replacement may still show what it now leaves out.
    private var cleanFrom = CMTime.invalid

    init(area: CGRect, leftOut: Set<pid_t>,
         entries: @escaping () -> [[String: Any]]? = { LuskoCoveredWindows.onScreenEntries() },
         app: @escaping (pid_t) -> LuskoCoveredWindows.App? = { LuskoCoveredWindows.app($0) }) {
        self.area = area
        self.windowOwner = nil
        self.leftOut = leftOut
        self.entries = entries
        self.app = app
        strangers = Set((entries() ?? []).compactMap { $0[kCGWindowOwnerPID as String] as? pid_t }
            .filter { app($0) == nil })
    }

    /// One window's recording: its owner is fixed, and only the list can change.
    init(windowOwner: String) {
        self.area = nil
        self.windowOwner = windowOwner
        self.entries = { nil }
        self.app = { _ in nil }
    }

    func filterReplaced(leftOut: Set<pid_t>, at time: CMTime) {
        lock.withLock {
            self.leftOut = leftOut
            cleanFrom = time
        }
    }

    /// `time` is the frame's, on the host clock.
    func withholds(frameAt time: CMTime, defaults: UserDefaults = .standard) -> Bool {
        guard let area else { return LuskoNeverLearn.covers(windowOwner, in: defaults) }
        return lock.withLock {
            if cleanFrom.isValid, time < cleanFrom { return true }
            guard let list = entries() else { return true }
            let unfiltered = list.filter {
                guard let pid = $0[kCGWindowOwnerPID as String] as? pid_t else { return true }
                return !leftOut.contains(pid) && !strangers.contains(pid)
            }
            let windows = LuskoCoveredWindows.windows(from: unfiltered, app: { pid in
                if let known = names[pid] { return known }
                let found = app(pid)
                names[pid] = found
                return found
            })
            return LuskoCoveredWindows.overlaps(area, windows: windows, defaults: defaults)
        }
    }
}
