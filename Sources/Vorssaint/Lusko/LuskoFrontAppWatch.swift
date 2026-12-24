// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The live half of `LuskoFrontAppLog`, shared by the Downloader's clipboard watch and the URL cleaner. Read from any thread.

import AppKit

final class LuskoFrontAppWatch {
    static let shared = LuskoFrontAppWatch()

    private let lock = NSLock()
    private var log = LuskoFrontAppLog()
    private var observer: NSObjectProtocol?

    /// Main thread. Idempotent, and it stays on: the observer costs nothing and a reader that stopped and started again must not begin blind.
    func start() {
        guard observer == nil else { return }
        if let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier { note(id) }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            if let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier { self?.note(id) }
        }
    }

    func note(_ app: String, at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        lock.lock(); defer { lock.unlock() }
        log.note(app, at: now)
    }

    func recent(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Set<String> {
        lock.lock(); defer { lock.unlock() }
        return log.apps(at: now)
    }
}
