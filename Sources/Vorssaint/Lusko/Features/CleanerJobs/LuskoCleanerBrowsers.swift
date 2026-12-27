// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner, browser data: per browser and profile, its history, and the cookies of a short list of tracking domains.
// Removal is for good. A running browser is never touched, the database is locked before each write, and a layout this
// code does not know is not offered. Passwords, bookmarks, autofill, open tabs, extensions and every other cookie are
// never touched; Firefox keeps bookmarks beside its history, so only its visits are deleted. TEST-LINKED.

import AppKit
import Darwin
import Foundation
import SQLite3

struct LuskoCleanerBrowsers: LuskoCleanerSource {
    enum Engine: String, Sendable { case chromium, firefox, safari }
    enum Part: String, Sendable { case history, cookies }

    struct Browser: Sendable {
        var bundle: String
        var name: String
        var engine: Engine
        /// Where its profiles are, under home.
        var folder: String
    }

    static let browsers: [Browser] = [
        Browser(bundle: "com.google.Chrome", name: "Chrome", engine: .chromium, folder: "Library/Application Support/Google/Chrome"),
        Browser(bundle: "com.brave.Browser", name: "Brave", engine: .chromium, folder: "Library/Application Support/BraveSoftware/Brave-Browser"),
        Browser(bundle: "com.microsoft.edgemac", name: "Edge", engine: .chromium, folder: "Library/Application Support/Microsoft Edge"),
        Browser(bundle: "org.chromium.Chromium", name: "Chromium", engine: .chromium, folder: "Library/Application Support/Chromium"),
        Browser(bundle: "com.vivaldi.Vivaldi", name: "Vivaldi", engine: .chromium, folder: "Library/Application Support/Vivaldi"),
        Browser(bundle: "org.mozilla.firefox", name: "Firefox", engine: .firefox, folder: "Library/Application Support/Firefox/Profiles"),
        Browser(bundle: "com.apple.Safari", name: "Safari", engine: .safari, folder: "Library/Safari"),
    ]

    /// Advertising and measurement only: none of these is a place anyone signs in.
    static let trackers = ["doubleclick.net", "google-analytics.com", "googleadservices.com", "adnxs.com", "adsrvr.org",
                           "criteo.com", "criteo.net", "scorecardresearch.com", "quantserve.com", "taboola.com",
                           "outbrain.com", "rubiconproject.com", "pubmatic.com", "openx.net", "casalemedia.com",
                           "demdex.net", "bluekai.com", "mathtag.com", "rlcdn.com", "amazon-adsystem.com"]

    static func isTracker(_ host: String) -> Bool {
        var name = host.lowercased()
        while name.hasPrefix(".") { name.removeFirst() }
        return trackers.contains { name == $0 || name.hasSuffix("." + $0) }
    }

    struct Profile: Sendable {
        var browser: Browser
        /// Its folder's name; empty for Safari.
        var name: String
        var path: String

        func id(_ data: Part) -> String { "browser:\(browser.bundle)/\(name)/\(data.rawValue)" }

        func database(_ data: Part) -> String? {
            switch (browser.engine, data) {
            case (.chromium, .history): return path + "/History"
            case (.chromium, .cookies):
                return FilerDiscovery.exists(path + "/Network/Cookies") ? path + "/Network/Cookies" : path + "/Cookies"
            case (.firefox, .history): return path + "/places.sqlite"
            case (.firefox, .cookies): return path + "/cookies.sqlite"
            case (.safari, .history): return path + "/History.db"
            // Safari's cookie file has no supported way to remove only some.
            case (.safari, .cookies): return nil
            }
        }
    }

    let job = LuskoCleanerJob.browsers
    var home: String
    var language: AppLanguage
    var running: @Sendable (String) -> Bool

    init(home: String = NSHomeDirectory(), language: AppLanguage = .enUS,
         running: @escaping @Sendable (String) -> Bool = {
             !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty
         }) {
        self.home = FilerDiscovery.realPath(home)
        self.language = language
        self.running = running
    }

    /// Running, or (Chromium) holding its profile folder's lock.
    func isOpen(_ profile: Profile) -> Bool {
        running(profile.browser.bundle)
            || profile.browser.engine == .chromium && FilerDiscovery.exists(home + "/" + profile.browser.folder + "/SingletonLock")
    }

    func profiles() -> [Profile] {
        Self.browsers.flatMap { browser -> [Profile] in
            let folder = home + "/" + browser.folder
            guard FilerDiscovery.isDirectory(folder), FilerDiscovery.realPath(folder) == folder else { return [] }
            if browser.engine == .safari { return [Profile(browser: browser, name: "", path: folder)] }
            return (LuskoCleanerProjects.names(folder) ?? []).sorted().compactMap { name in
                let path = folder + "/" + name
                return FilerDiscovery.isDirectory(path) ? Profile(browser: browser, name: name, path: path) : nil
            }
        }
    }

    /// A plain file of this account, reached without any link.
    private func isOwnFile(_ path: String) -> Bool {
        guard let stat = LuskoCleanupStat.read(path), stat.isRegularFile, !stat.isPlaceholder, stat.owner == getuid(),
              stat.links == 1, path.hasPrefix(home + "/") else { return false }
        let folder = (path as NSString).deletingLastPathComponent
        return FilerDiscovery.realPath(folder) == folder
    }

    // MARK: The database

    private final class Database {
        private var handle: OpaquePointer?

        init?(_ path: String) {
            let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW
            guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK else {
                sqlite3_close(handle)
                return nil
            }
            sqlite3_busy_timeout(handle, 200)
        }

        deinit { sqlite3_close(handle) }

        @discardableResult
        func run(_ sql: String, _ value: String? = nil) -> Bool { rows(sql, value) != nil }

        /// Each row's columns as text, or nil when the statement did not finish.
        func rows(_ sql: String, _ value: String? = nil) -> [[String]]? {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
            defer { sqlite3_finalize(statement) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            if let value { sqlite3_bind_text(statement, 1, value, -1, transient) }
            var out: [[String]] = []
            while true {
                let step = sqlite3_step(statement)
                if step == SQLITE_DONE { return out }
                guard step == SQLITE_ROW else { return nil }
                out.append((0..<sqlite3_column_count(statement)).map { column in
                    sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
                })
            }
        }

        /// Holds the database alone until it is closed, or false when something else has it.
        func lock() -> Bool { run("PRAGMA locking_mode=EXCLUSIVE") && run("BEGIN EXCLUSIVE") }
    }

    /// The tables and columns this code reads and deletes from, by engine.
    private static func needed(_ engine: Engine, _ data: Part) -> [String] {
        switch (engine, data) {
        case (.chromium, .history): return ["SELECT id, url FROM urls LIMIT 0", "SELECT id, url FROM visits LIMIT 0"]
        case (.chromium, .cookies): return ["SELECT host_key, name FROM cookies LIMIT 0"]
        case (.firefox, .history):
            return ["SELECT id, url FROM moz_places LIMIT 0", "SELECT id, place_id FROM moz_historyvisits LIMIT 0",
                    "SELECT id, fk FROM moz_bookmarks LIMIT 0"]
        case (.firefox, .cookies): return ["SELECT host, name FROM moz_cookies LIMIT 0"]
        case (.safari, .history):
            return ["SELECT id, url FROM history_items LIMIT 0", "SELECT id, history_item FROM history_visits LIMIT 0"]
        case (.safari, .cookies): return []
        }
    }

    private static func knows(_ database: Database, _ engine: Engine, _ data: Part) -> Bool {
        let checks = needed(engine, data)
        return !checks.isEmpty && checks.allSatisfy { database.run($0) }
    }

    private static func visitsTable(_ engine: Engine) -> String {
        switch engine {
        case .chromium: return "visits"
        case .firefox: return "moz_historyvisits"
        case .safari: return "history_visits"
        }
    }

    private static func cookieColumns(_ engine: Engine) -> (table: String, host: String) {
        engine == .firefox ? ("moz_cookies", "host") : ("cookies", "host_key")
    }

    private static func trackerHosts(_ database: Database, _ engine: Engine) -> [(host: String, count: Int)] {
        let (table, host) = cookieColumns(engine)
        return (database.rows("SELECT \(host), count(*) FROM \(table) GROUP BY \(host)") ?? [])
            .filter { isTracker($0[0]) }.map { ($0[0], Int($0[1]) ?? 0) }
    }

    /// The history files that go together. Bookmarks, logins, cookies and open tabs are other files.
    private static func historyFiles(_ profile: Profile) -> [String] {
        let names = profile.browser.engine == .safari
            ? ["History.db", "History.db-wal", "History.db-shm", "History.db-journal"]
            : ["History", "History-journal", "History-wal", "History-shm", "Visited Links", "Top Sites", "Top Sites-journal"]
        return names.map { profile.path + "/" + $0 }
    }

    private func historyBytes(_ profile: Profile) -> Int64 {
        // Firefox's database stays, with the bookmarks in it.
        guard profile.browser.engine != .firefox else { return 0 }
        return Self.historyFiles(profile).reduce(0) { $0 + (LuskoCleanupStat.read($1)?.allocated ?? 0) }
    }

    // MARK: Scan

    func scan(rules: LuskoCleanerRules, cancel: LuskoDUCancel,
              found: ([LuskoCleanerItem]) -> Void) -> LuskoCleanerJobState.Phase {
        let words = LuskoCleanerJobsStrings.localized(language)
        var any = false
        /// Browsers macOS would not let Lusko read.
        var refused: [Browser] = []
        func refuse(_ browser: Browser) { if !refused.contains(where: { $0.bundle == browser.bundle }) { refused.append(browser) } }
        let all = profiles()
        // One profile needs no name: Firefox calls its own something like "x7k2.default-release".
        let used = all.filter { profile in
            [Part.history, .cookies].contains { profile.database($0).map(FileManager.default.fileExists(atPath:)) ?? false }
        }
        for profile in all {
            if cancel.isCancelled { break }
            let alone = used.filter { $0.browser.bundle == profile.browser.bundle }.count < 2
            let section = alone || profile.name.isEmpty ? profile.browser.name : profile.browser.name + " (" + profile.name + ")"
            let open = isOpen(profile)
            var items: [LuskoCleanerItem] = []
            // Without Full Disk Access Safari's folder cannot be listed, and its files may not even show.
            if profile.browser.engine == .safari, Self.isForbidden(profile.path, O_RDONLY | O_DIRECTORY) {
                refuse(profile.browser)
                continue
            }
            for data in [Part.history, .cookies] {
                guard let path = profile.database(data) else { continue }
                var info = Darwin.stat()
                if lstat(path, &info) != 0 {
                    if errno == EPERM || errno == EACCES { refuse(profile.browser) }
                    continue
                }
                // macOS lets the file be seen and still refuses to open it.
                if Self.isForbidden(path, O_RDONLY | O_NOFOLLOW) {
                    refuse(profile.browser)
                    continue
                }
                guard isOwnFile(path) else { continue }
                let label = data == .history ? words.history : words.trackingCookies
                var item = LuskoCleanerItem(id: profile.id(data), job: .browsers, section: section,
                                            title: section + " · " + label, detail: "", path: path,
                                            bytes: data == .history ? historyBytes(profile) : 0, permanent: true)
                if open {
                    // Its database is not read while the browser has it.
                    item.canTick = false
                    item.detail = String(format: words.quitFirstFormat, profile.browser.name)
                } else {
                    guard let database = Database(path), Self.knows(database, profile.browser.engine, data) else { continue }
                    if data == .history {
                        let any = database.rows("SELECT 1 FROM \(Self.visitsTable(profile.browser.engine)) LIMIT 1")
                        if any?.isEmpty != false { continue }
                    } else {
                        let count = Self.trackerHosts(database, profile.browser.engine).reduce(0) { $0 + $1.count }
                        if count == 0 { continue }
                        item.detail = String(format: words.cookiesFormat, count)
                    }
                }
                items.append(item)
            }
            if !items.isEmpty {
                any = true
                found(items)
            }
        }
        guard any else { return refused.isEmpty ? .ready : .needsAccess }
        // What could be read is shown, and what could not is said beside it.
        if !refused.isEmpty {
            found(refused.map { browser in
                LuskoCleanerItem(id: "browser:\(browser.bundle)//unreadable", job: .browsers, section: browser.name,
                                 title: browser.name, detail: String(format: words.needsAccessFormat, browser.name),
                                 bytes: 0, canTick: false, permanent: true)
            })
        }
        return .ready
    }

    private static func isForbidden(_ path: String, _ flags: Int32) -> Bool {
        let descriptor = open(path, flags | O_NONBLOCK)
        guard descriptor < 0 else {
            close(descriptor)
            return false
        }
        return errno == EPERM || errno == EACCES
    }

    // MARK: Clean

    func clean(_ items: [LuskoCleanerItem], mover: any LuskoCleanerMoving,
               progress: (Int) -> Void) -> LuskoCleanerPassResult {
        let words = LuskoCleanerJobsStrings.localized(language)
        let cleanup = LuskoCleanupStrings.localized(language)
        var result = LuskoCleanerPassResult(removed: 0, bytes: 0, left: [])
        let profiles = profiles()
        for (index, item) in items.enumerated() {
            defer { progress(index + 1) }
            // The id is matched against what is on the disk; no path is taken from it.
            let match = profiles.lazy.compactMap { profile -> (Profile, Part)? in
                [Part.history, .cookies].first { profile.id($0) == item.id }.map { (profile, $0) }
            }.first
            guard item.job == .browsers, let (profile, data) = match, let path = profile.database(data) else {
                result.left.append(.init(title: item.title, reason: cleanup.leftGone))
                continue
            }
            if let reason = remove(profile, data, path: path, words: words, cleanup: cleanup) {
                result.left.append(.init(title: item.title, reason: reason))
            } else {
                result.removed += 1
                result.bytes += item.bytes
            }
        }
        return result
    }

    private func remove(_ profile: Profile, _ data: Part, path: String, words: LuskoCleanerJobsStrings,
                        cleanup: LuskoCleanupStrings) -> String? {
        let quit = String(format: words.quitFirstFormat, profile.browser.name)
        if isOpen(profile) { return quit }
        guard isOwnFile(path) else { return cleanup.leftGone }
        guard let database = Database(path), database.lock() else { return words.databaseBusy }
        guard Self.knows(database, profile.browser.engine, data) else { return cleanup.leftNotOffered }
        // Once more with the lock held: the browser may have been opened meanwhile.
        if isOpen(profile) { return quit }
        let engine = profile.browser.engine
        switch data {
        case .history where engine == .firefox:
            return database.run("DELETE FROM moz_historyvisits") && database.run("COMMIT") ? nil : words.databaseBusy
        case .history:
            guard unlink(path) == 0 else { return cleanup.leftMoveFailed }
            var left = false
            for file in Self.historyFiles(profile) where file != path {
                if isOwnFile(file), unlink(file) != 0 { left = true }
            }
            return left ? cleanup.leftMoveFailed : nil
        case .cookies:
            let (table, host) = Self.cookieColumns(engine)
            for tracker in Self.trackerHosts(database, engine) {
                guard database.run("DELETE FROM \(table) WHERE \(host) = ?", tracker.host) else { return words.databaseBusy }
            }
            return database.run("COMMIT") ? nil : words.databaseBusy
        }
    }
}
