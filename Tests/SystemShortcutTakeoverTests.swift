// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

enum SystemShortcutTakeoverTests {
    static func run(_ suite: TestSuite) {
        // UserDefaults posts didChangeNotification synchronously on the thread
        // that wrote. The take-over writes while it holds its lock, so an
        // observer that claims a key re-enters on that same thread. The write
        // must return instead of waiting on the lock its own caller holds.
        let key = "test.takeover.reentrant"
        let shortcut = GlobalShortcut(keyCode: 0x7F, modifiers: [.control, .option, .shift, .command])
        let observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { _ in
                SystemShortcutTakeover.claim(key, shortcut: shortcut)
            }
        let finished = DispatchSemaphore(value: 0)
        let writer = Thread {
            SystemShortcutTakeover.setTakeOver(key, true)
            finished.signal()
        }
        writer.start()
        let returned = finished.wait(timeout: .now() + 5) == .success
        NotificationCenter.default.removeObserver(observer)
        suite.expect(returned, "setTakeOver returns when a defaults observer re-enters claim on the same thread")
        // A deadlocked writer still holds the lock, so nothing else can run here.
        if returned {
            suite.expect(SystemShortcutTakeover.isTakenOver(key),
                         "the take-over is recorded once the re-entrant write returns")
            SystemShortcutTakeover.setTakeOver(key, false)
            SystemShortcutTakeover.release(key)
            suite.expect(!SystemShortcutTakeover.isTakenOver(key), "turning the take-over off clears it")
        }

        // The recorder's path: giving a key back writes the preference, and an
        // observer answers by calling release() on the same thread.
        let releaseKey = "test.takeover.reentrant.release"
        let releaseObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { _ in
                SystemShortcutTakeover.release(releaseKey)
            }
        let releaseFinished = DispatchSemaphore(value: 0)
        let releaser = Thread {
            SystemShortcutTakeover.setTakeOver(releaseKey, false)
            releaseFinished.signal()
        }
        releaser.start()
        let releaseReturned = releaseFinished.wait(timeout: .now() + 5) == .success
        NotificationCenter.default.removeObserver(releaseObserver)
        suite.expect(releaseReturned, "setTakeOver(false) returns when a defaults observer re-enters release on the same thread")
        if releaseReturned {
            suite.expect(!SystemShortcutTakeover.isTakenOver(releaseKey),
                         "the re-entrant release leaves the key not taken over")
        }
    }
}
