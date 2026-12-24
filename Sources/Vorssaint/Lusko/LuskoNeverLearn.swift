// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// "Never learn from these apps" (docs/plans/app-exclusions.md): the one rule every feature that keeps, learns from, sends or photographs another
// app's content asks. Password managers are built in; the person adds any other app. A feature's own exclusion list stays and only adds to this.
// PURE and TEST-LINKED: Foundation only.
//
// The defaults are read on each call. There is no cache to go stale, so it is safe from the pasteboard lane and the Strike tap thread.

import Foundation

enum LuskoNeverLearn {
    /// The person's apps, `[String]`.
    static let appsKey = "mixer.neverLearn.apps"
    static let registered: [String: Any] = [appsKey: [String]()]
    /// Posted on the main queue's notification center after `add` or `remove` changed the list.
    static let didChangeNotification = Notification.Name("cloud.noet.lusko.neverLearnDidChange")

    // MARK: Built in

    /// Password managers, lower-cased. An id also covers its helpers (`id.*`). Public ids, not secrets; this is the one list.
    static let builtInIDs: Set<String> = [
        "com.apple.passwords", "com.apple.keychainaccess", "com.bitwarden.desktop", "com.lastpass.lastpass", "com.lastpass.lastpassmacdesktop",
        "org.keepassxc.keepassxc", "org.keepassx.keepassxc", "com.keepassium.keepassium", "com.hicknhacksoftware.macpass",
        "com.dashlane.dashlane", "com.dashlane.dashlanephonefinal", "in.sinew.enpass-desktop", "com.enpass.enpass", "com.nordsec.nordpass",
        "com.nordpass.macos", "me.proton.pass.electron", "com.proton.pass.desktop", "com.roboform.roboform", "com.markmcguill.strongbox",
        "com.markmcguill.strongbox.mac", "com.callpod.keepermac", "com.stickypassword.stickypassword", "com.mseven.msecuremac",
        "com.zoho.vault", "com.kaspersky.password-manager", "com.devolutions.remotedesktopmanager",
    ]

    /// Vendors whose every id is a password manager or one of its helpers.
    static let builtInPrefixes = ["com.1password.", "com.agilebits.", "com.sibersystems.roboform"]

    static func isPasswordManager(_ bundleID: String?) -> Bool {
        guard var id = bundleID?.lowercased(), !id.isEmpty else { return false }
        // A helper can carry its developer's team in front: "2BUA8C4S2C.com.agilebits.onepassword4-helper".
        if let team = id.range(of: "^[a-z0-9]{10}\\.", options: .regularExpression) { id.removeSubrange(team) }
        return builtInPrefixes.contains { id.hasPrefix($0) } || builtInIDs.contains { id == $0 || id.hasPrefix($0 + ".") }
    }

    /// The installed password managers, for the settings page: everything among `scanned` (the apps found on this Mac) that is one, plus any
    /// built-in id the system says is installed (some live where no scan looks, such as Keychain Access).
    static func installedPasswordManagers(scanned: [String], isInstalled: (String) -> Bool) -> [String] {
        var seen = Set<String>()
        let found = scanned.filter { isPasswordManager($0) } + builtInIDs.sorted().filter(isInstalled)
        return found.filter { seen.insert($0.lowercased()).inserted }
    }

    // MARK: The person's list

    /// Missing or malformed reads as empty, and bad entries are ignored; the built-ins still apply.
    static func apps(in defaults: UserDefaults = .standard) -> [String] {
        var seen = Set<String>()
        return (defaults.array(forKey: appsKey) ?? []).compactMap { entry in
            guard let id = (entry as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty,
                  seen.insert(id.lowercased()).inserted else { return nil }
            return id
        }
    }

    /// Does nothing for a built-in (it is already covered, and has no remove control) or an app already listed.
    static func add(_ bundleID: String, in defaults: UserDefaults = .standard) {
        let id = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, !covers(id, in: defaults) else { return }
        store(apps(in: defaults) + [id], in: defaults)
    }

    static func remove(_ bundleID: String, in defaults: UserDefaults = .standard) {
        let list = apps(in: defaults)
        let next = list.filter { $0.lowercased() != bundleID.lowercased() }
        if next.count != list.count { store(next, in: defaults) }
    }

    private static func store(_ list: [String], in defaults: UserDefaults) {
        defaults.set(list, forKey: appsKey)
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }

    // MARK: The questions

    /// Built in, or on the person's list (exactly, ignoring case, so listing a browser does not cover every web app of it).
    static func covers(_ bundleID: String?, in defaults: UserDefaults = .standard) -> Bool {
        guard let id = bundleID?.lowercased(), !id.isEmpty else { return false }
        return isPasswordManager(id) || apps(in: defaults).contains { $0.lowercased() == id }
    }

    /// `covers`, or the app cannot be named. For paths that send text or write into the app.
    static func refusesSending(_ bundleID: String?, in defaults: UserDefaults = .standard) -> Bool {
        (bundleID ?? "").isEmpty || covers(bundleID, in: defaults)
    }

    /// One answer for every clipboard reader: the app the copy names, every app in front since the last look, and the page a browser says
    /// it came from.
    static func refusesCopy(declaredSource: String?, frontApps: Set<String>, sourceURL: String?,
                            in defaults: UserDefaults = .standard) -> Bool {
        if covers(declaredSource?.trimmingCharacters(in: .whitespacesAndNewlines), in: defaults) { return true }
        if frontApps.contains(where: { covers($0, in: defaults) }) { return true }
        return refusesSource(url: sourceURL)
    }

    /// A browser extension (Chromium writes its address on a copy) or a password manager's web vault.
    static let webVaultHosts = [
        "vault.bitwarden.com", "vault.bitwarden.eu", "1password.com", "1password.eu", "1password.ca", "lastpass.com", "lastpass.eu",
        "app.dashlane.com", "pass.proton.me", "app.nordpass.com", "keepersecurity.com", "keepersecurity.eu", "keepersecurity.com.au",
        "keepersecurity.ca", "keepersecurity.jp", "govcloud.keepersecurity.us",
    ]

    private static func refusesSource(url: String?) -> Bool {
        guard let raw = url?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !raw.isEmpty else { return false }
        if raw.hasPrefix("chrome-extension://") { return true }
        guard var host = URLComponents(string: raw)?.host else { return false }
        while host.hasSuffix(".") { host.removeLast() }
        return webVaultHosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    // MARK: Saved items

    /// How many saved items the covered apps have. A clip the history and the Organizer both hold is one item.
    static func savedItemCount(history: [(id: String, source: String?)], organizer: [String], captures: [String?],
                               in defaults: UserDefaults = .standard) -> Int {
        let clips = Set(history.filter { covers($0.source, in: defaults) }.map(\.id)).union(organizer)
        return clips.count + captures.filter { covers($0, in: defaults) }.count
    }
}

/// The apps that were in front over the last few seconds, for the clipboard readers that look once a second and keep no list of their own.
struct LuskoFrontAppLog {
    static let span: TimeInterval = 3
    private var entries: [(at: TimeInterval, app: String)] = []

    mutating func note(_ app: String, at now: TimeInterval) {
        entries.append((now, app))
        trim(now)
    }

    mutating func apps(at now: TimeInterval) -> Set<String> {
        trim(now)
        return Set(entries.map(\.app))
    }

    /// The last one that came forward before the window stays: it was in front when the window opened.
    private mutating func trim(_ now: TimeInterval) {
        while entries.count > 1, entries[1].at <= now - Self.span { entries.removeFirst() }
    }
}
