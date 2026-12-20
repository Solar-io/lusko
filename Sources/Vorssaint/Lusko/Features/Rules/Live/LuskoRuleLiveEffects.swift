// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-M, slice M7. The AppKit half of "open / reveal / notify" actions. APP-ONLY.
// Called from the engine's queue; everything UI-ish hops to the main thread.

import AppKit
import UserNotifications

final class LuskoRuleLiveEffects: LuskoRuleEffects {
    func open(_ path: String) {
        DispatchQueue.main.async { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
    }

    func open(_ path: String, withApp app: String) {
        DispatchQueue.main.async {
            let workspace = NSWorkspace.shared
            // A bundle identifier ("com.apple.Preview"), a path, or an app name ("Preview").
            let appURL: URL? = {
                if app.hasPrefix("/") { return URL(fileURLWithPath: app) }
                if app.contains("."), !app.contains(" "), let byID = workspace.urlForApplication(withBundleIdentifier: app) { return byID }
                if let full = workspace.fullPath(forApplication: app) { return URL(fileURLWithPath: full) }
                return nil
            }()
            guard let appURL else { NSSound.beep(); return }
            workspace.open([URL(fileURLWithPath: path)], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    func reveal(_ path: String) {
        DispatchQueue.main.async { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
    }

    func notify(title: String, message: String) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = message
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }
}
