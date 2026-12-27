// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner, the app's side of the engine: the Cleaner's own items come from a `JunkCleaner` of the store's own, so the
// scheduled cleanup and the old page are not disturbed. APP ONLY: the logic it serves is in the test-linked files.

import AppKit
import Combine

@MainActor final class LuskoCleanerJunkAdapter: LuskoCleanerOwnItems {
    private let cleaner = JunkCleaner()
    private var watch: AnyCancellable?
    /// One removal at a time, on a cleaner of its own so that a scan cannot reset it halfway.
    private var remover: JunkCleaner?
    private var removing: AnyCancellable?
    /// As the last scan saw them: each carries the identity the removal insists on.
    private var items: [String: JunkCleaner.Item] = [:]

    func scan(_ done: @escaping @MainActor ([LuskoCleanerFound], [CleanerSupport.Category: Int]) -> Void) {
        cleaner.reset()
        watch = cleaner.$phase.dropFirst().sink { [weak self] phase in
            MainActor.assumeIsolated {
                guard let self, phase == .results else { return }
                self.watch = nil
                self.items = Dictionary(self.cleaner.items.map { ($0.url.path, $0) }, uniquingKeysWith: { first, _ in first })
                done(self.cleaner.items.map(Self.found), self.cleaner.hiddenByRules)
            }
        }
        cleaner.scan(attended: true)
    }

    func stop() {
        watch = nil
        cleaner.reset()
    }

    func clean(_ chosen: [LuskoCleanerFound], record: LuskoCleanupRecord,
               done: @escaping @MainActor (LuskoCleanupCleanerNote, Set<String>) -> Void) {
        let picked = chosen.compactMap { found -> JunkCleaner.Item? in
            guard var item = items[found.path] else { return nil }
            item.include = true
            return item
        }
        guard !picked.isEmpty else { return done(LuskoCleanupCleanerNote(), []) }
        let remover = JunkCleaner()
        self.remover = remover
        remover.undoRecord = record
        remover.items = picked
        removing = remover.$phase.dropFirst().sink { [weak self] phase in
            MainActor.assumeIsolated {
                guard let self, case let .done(freed, _) = phase else { return }
                let note = remover.lastPass
                self.removing = nil
                self.remover = nil
                let gone = picked.filter { item in
                    // Emptying leaves the folder; the other items are gone when their path is.
                    if item.category == .trash { return freed > 0 }
                    var info = stat()
                    return lstat(item.url.path, &info) != 0 && errno == ENOENT
                }
                done(note, Set(gone.map(\.url.path)))
            }
        }
        remover.cleanSelected(escalate: true)
    }

    private static func found(_ item: JunkCleaner.Item) -> LuskoCleanerFound {
        var title = item.url.lastPathComponent
        var date: Date?
        switch item.category {
        case .caches, .logs, .loginItems: title = appName(title) ?? title
        case .leftovers: title = appName(item.detail) ?? item.detail.split(separator: ".").last.map(String.init) ?? title
        case .deviceBackups:
            let info = NSDictionary(contentsOf: item.url.appendingPathComponent("Info.plist"))
            title = info?["Device Name"] as? String ?? title
            date = info?["Last Backup Date"] as? Date
        case .screenshots: date = (try? item.url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
        case .developer, .trash: break
        }
        return LuskoCleanerFound(path: item.url.path, category: item.category, bytes: item.size, detail: item.detail,
                                 recommended: item.recommended, title: title, date: date)
    }

    /// The name Finder shows for the installed app with this identifier.
    private static func appName(_ entry: String) -> String? {
        var identifier = entry
        if identifier.hasSuffix(".plist") { identifier.removeLast(6) }
        guard identifier.contains("."),
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) else { return nil }
        let name = FileManager.default.displayName(atPath: url.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }
}

extension LuskoCleanerStore {
    /// What the window uses, with every finder the app has.
    static let shared: LuskoCleanerStore = {
        let language = L10n.shared.language
        return LuskoCleanerStore(engine: LuskoCleanerEngine(LuskoCleanerEnvironment(
            emptyTrash: {
                let result = AppleScriptRunner.runDetailed("tell application \"Finder\" to empty trash")
                if result.ok { return .emptied }
                return [-1743, -1744].contains(result.errorNumber) ? .refused : .failed
            },
            junk: LuskoCleanerJunkAdapter(),
            sources: [LuskoCleanerProjects(language: language), LuskoCleanerDocker(language: language),
                      LuskoCleanerBrowsers(language: language)],
            finders: [LuskoCleanerInstallers()], language: language)))
    }()
}
