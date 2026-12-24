// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The live half of `LuskoFrontAppLog`, shared by the clipboard readers. Read from any thread.
//
// A non-activating panel never comes to the front, so the focused element's owner is looked at too: on every key and click, and twice a second.
// The look is taken then because a quick window closes as soon as it has copied, often before the clipboard is next read. Still unseen: a panel
// that copies without taking the keyboard focus, or that opens, copies and closes between two looks with no key or click Lusko can catch.

import AppKit

final class LuskoFrontAppWatch {
    static let shared = LuskoFrontAppWatch()

    private let lock = NSLock()
    private var log = LuskoFrontAppLog()
    private var observer: NSObjectProtocol?
    /// Focused-element owners seen lately. Kept apart from the front apps: these expire, the last app to come forward does not.
    private var focused: [(at: TimeInterval, app: String)] = []
    private var looking = false
    private var monitor: Any?
    private var timer: Timer?
    private let queue = DispatchQueue(label: "Lusko focused owner", qos: .userInitiated)
    var focusedOwner: () -> String? = { LuskoFocusedOwner.bundleID() }

    /// Main thread. Idempotent, and it stays on: the observer costs nothing and a reader that stopped and started again must not begin blind.
    func start() {
        guard observer == nil else { return }
        if let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier { note(id) }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            if let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier { self?.note(id) }
        }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] _ in self?.look() }
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.look() }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Looks at the focused element off the main thread. One look waiting is enough.
    func look() {
        lock.lock()
        let waiting = looking
        looking = true
        lock.unlock()
        guard !waiting else { return }
        queue.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.looking = false
            self.lock.unlock()
            if let id = self.focusedOwner() { self.noteFocused(id) }
        }
    }

    func noteFocused(_ app: String, at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        lock.lock(); defer { lock.unlock() }
        focused.removeAll { $0.at <= now - LuskoFrontAppLog.span || $0.app == app }
        focused.append((now, app))
    }

    /// The owners of the focused element over the last few seconds.
    func recentFocused(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Set<String> {
        lock.lock(); defer { lock.unlock() }
        return Set(focused.filter { $0.at > now - LuskoFrontAppLog.span }.map(\.app))
    }

    func note(_ app: String, at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        lock.lock(); defer { lock.unlock() }
        log.note(app, at: now)
    }

    func recent(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Set<String> {
        let panels = recentFocused(at: now)
        lock.lock(); defer { lock.unlock() }
        return log.apps(at: now).union(panels)
    }
}
