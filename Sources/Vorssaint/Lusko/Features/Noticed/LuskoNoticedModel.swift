// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Lusko noticed: the one object the page, the panel and the watchers share. Main thread. TEST-LINKED: the folder, the
// defaults, the home folder and the clock are handed in.

import Combine
import Foundation

final class LuskoNoticedModel: ObservableObject {
    @Published private(set) var ledger: LuskoNoticedLedger

    /// Move rules, what they ask about and what they moved.
    @Published private(set) var book: LuskoNoticedRuleBook

    private let store: LuskoNoticedStore
    private let home: String
    private let added: (String) -> Date?
    /// What each from-folder held at the last look, and files still being written.
    private var listings: [String: [UInt64: LuskoNoticedFiles.Item]] = [:]
    private var sizes: [String: LuskoRuleObservation] = [:]
    private let defaults: UserDefaults
    private let calendar: Calendar
    private let now: () -> Date
    /// Suggestion id to the id of the snippet its Make it editor was opened with.
    private var making: [String: UUID] = [:]

    init(store: LuskoNoticedStore = LuskoNoticedStore(folder: LuskoNoticedStore.defaultFolder()),
         defaults: UserDefaults = .standard, calendar: Calendar = .current, now: @escaping () -> Date = Date.init,
         home: String = NSHomeDirectory(),
         added: @escaping (String) -> Date? = {
             (try? URL(fileURLWithPath: $0).resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate
         }) {
        self.home = home
        self.added = added
        book = store.loadBook()
        self.store = store
        self.defaults = defaults
        self.calendar = calendar
        self.now = now
        ledger = store.load()
        change { $0.prune(now: now()) }
    }

    private var snippets: [TextSnippet] {
        TextSnippetSupport.decode(defaults.data(forKey: DefaultsKey.textSnippets))
    }

    /// A line someone typed or copied. Returns true when it has just become a suggestion.
    @discardableResult
    func noticed(_ raw: String, source: LuskoNoticedSource, app: String?, secureInput: Bool) -> Bool {
        guard LuskoNoticedDefaults.isWatching(source, in: defaults), !secureInput,
              !LuskoNoticedRules.isExcluded(app, added: LuskoNoticedDefaults.neverLookedAt(in: defaults), defaults: defaults),
              let line = LuskoNoticedRules.eligibleLine(raw),
              !LuskoNoticedRules.isCovered(line, by: snippets),
              let key = store.key() else { return false }
        var made = false
        change { ledger in
            made = ledger.see(hash: LuskoNoticedStore.hash(line, key: key), source: source, offer: .snippet(text: line),
                              now: now(), calendar: calendar) != nil
        }
        return made
    }

    /// The snippet Make it opens for a line, not yet saved. The suggestion stays until it is saved.
    func draft(for suggestion: LuskoNoticedSuggestion) -> TextSnippet {
        switch suggestion.offer {
        case .moveRule:
            return TextSnippet(trigger: "", replacement: "")
        case .snippet(let text):
            var snippet = TextSnippet(trigger: LuskoNoticedRules.trigger(for: text, existing: snippets), replacement: text)
            snippet.name = text.count > 40 ? String(text.prefix(39)) + "…" : text
            making[suggestion.id] = snippet.id
            return snippet
        }
    }

    /// Drops what a snippet now does, whether Make it saved it or the person wrote it.
    func reconcile() {
        change { $0.prune(now: now()) }
        if !LuskoNoticedDefaults.isWatching(.moved, in: defaults) { forgetListings() }
        guard !ledger.suggestions.isEmpty else { return }
        let snippets = snippets
        let ids = Set(snippets.map(\.id))
        let done = ledger.suggestions.filter { suggestion in
            if let snippet = making[suggestion.id], ids.contains(snippet) { return true }
            switch suggestion.offer {
            case .snippet(let text): return LuskoNoticedRules.isCovered(text, by: snippets)
            case .moveRule: return false
            }
        }
        guard !done.isEmpty else { return }
        change { ledger in done.forEach { ledger.made($0.id) } }
        done.forEach { making[$0.id] = nil }
    }

    func notNow(_ id: String) {
        var word: String?
        if case .moveRule(let move)? = ledger.suggestions.first(where: { $0.id == id })?.offer, let shared = move.word,
           let key = store.key() {
            word = LuskoNoticedStore.hash(shared, key: key)
        }
        change { $0.notNow(id, now: now(), word: word) }
    }
    func never(_ id: String) { change { $0.neverAgain(id) } }

    /// The answer to "switch this source off?".
    func answerStreak(_ source: LuskoNoticedSource, switchOff: Bool) {
        if switchOff { defaults.set(false, forKey: LuskoNoticedDefaults.key(for: source)) }
        change { $0.neverStreak[source.rawValue] = nil }
    }

    /// The suggestion to notify about, at most once a day and never under secure input. Marks it sent.
    func takeAnnouncement(secureInput: Bool) -> LuskoNoticedSuggestion? {
        let date = now()
        guard !secureInput,
              !(ledger.lastNotified.map { calendar.isDate($0, inSameDayAs: date) } ?? false),
              let suggestion = ledger.suggestions.last(where: \.unannounced) else { return nil }
        change { ledger in
            ledger.lastNotified = date
            for index in ledger.suggestions.indices { ledger.suggestions[index].unannounced = false }
        }
        return suggestion
    }

    func forgetEverything() {
        store.erase()
        making = [:]
        listings = [:]
        // The rules stay; what was noticed and the list of moves go.
        changeBook { book in
            book.waiting = []
            book.moved = []
        }
        ledger = LuskoNoticedLedger()
    }

    // MARK: Files

    /// Watching stopped: what moves from now until it starts again is not compared with the last look.
    func forgetListings() {
        listings = [:]
        sizes = [:]
    }

    /// The folders to watch: the from-folders while moves are noticed, and every rule's. None with the master switch off.
    var watchedFolders: [String] {
        guard defaults.bool(forKey: LuskoNoticedDefaults.enabledKey) else { return [] }
        return Set(noticedFolders + book.rules.map(\.move.from)).sorted()
    }

    private var noticedFolders: [String] {
        guard LuskoNoticedDefaults.isWatching(.moved, in: defaults) else { return [] }
        return LuskoNoticedDefaults.fromFolders(in: defaults)
            .map { LuskoNoticedFiles.realPath(LuskoRulePaths.expand($0, home: home)) }
            .filter { LuskoRuleSafety.refusedReason(forFolder: $0, home: home) == nil }
    }

    /// Looks at the watched folders: counts what left a from-folder and runs the rules on what arrived. Returns true
    /// when a file that arrived may still be being written, so another look is wanted.
    @discardableResult
    func lookAtFolders() -> Bool {
        let noticing = Set(noticedFolders)
        listings = listings.filter { noticing.contains($0.key) }
        var unsettled = false
        var seen: [String: LuskoRuleObservation] = [:]
        for folder in watchedFolders {
            guard let items = LuskoNoticedFiles.list(folder) else { continue }
            followSaves(in: folder, items: items)
            if noticing.contains(folder) {
                if let before = listings[folder] {
                    for departure in LuskoNoticedFiles.departures(folder, before: before, now: items, home: home) {
                        noticedMove(departure.from, to: departure.to)
                    }
                }
                listings[folder] = items
            }
            for item in items.values.sorted(by: { $0.path < $1.path }) {
                let name = (item.path as NSString).lastPathComponent
                guard let rule = book.rules.first(where: {
                    $0.move.from == folder && !$0.handled.contains(item.inode) && $0.move.matches(name)
                }), let date = added(item.path), date > rule.created,
                      let facts = LuskoRuleFactsReader.facts(for: URL(fileURLWithPath: item.path)),
                      // A browser holds a download's name with an empty file while the bytes go to another one.
                      facts.size > 0 else { continue }
                // Settled: unchanged since the look before.
                seen[item.path] = LuskoRuleObservation(facts)
                guard LuskoRuleSafety.isSettled(facts, previous: sizes[item.path], requiresObservation: true, now: now()) else {
                    unsettled = true
                    continue
                }
                run(rule, on: item)
            }
        }
        sizes = seen
        // A file that has gone is no longer asked about.
        changeBook { book in book.waiting.removeAll { LuskoNoticedFiles.inode($0.path) != $0.inode } }
        return unsettled
    }

    /// A handled file that now has another inode under the same name was saved, not replaced by an arrival.
    private func followSaves(in folder: String, items: [UInt64: LuskoNoticedFiles.Item]) {
        let present = Dictionary(items.values.map { (($0.path as NSString).lastPathComponent, $0.inode) },
                                 uniquingKeysWith: { first, _ in first })
        changeBook { book in
            for index in book.rules.indices where book.rules[index].move.from == folder {
                for (name, old) in book.rules[index].names ?? [:] {
                    guard let inode = present[name], inode != old else { continue }
                    book.rules[index].handled.insert(inode)
                    // A question still open is now about the saved file.
                    for asked in book.waiting.indices where book.waiting[asked].ruleID == book.rules[index].id
                        && book.waiting[asked].inode == old {
                        book.waiting[asked].inode = inode
                    }
                }
                let handled = book.rules[index].handled
                book.rules[index].names = present.filter { handled.contains($0.value) }
            }
        }
    }

    private func noticedMove(_ item: LuskoNoticedFiles.Item, to path: String) {
        let name = (item.path as NSString).lastPathComponent
        let from = (item.path as NSString).deletingLastPathComponent
        let to = (path as NSString).deletingLastPathComponent
        let ext = (name as NSString).pathExtension.lowercased()
        guard !ext.isEmpty, (path as NSString).pathExtension.lowercased() == ext,
              !book.rules.contains(where: { $0.move.from == from && $0.move.to == to && $0.move.matches(name) }),
              let key = store.key() else { return }
        let words = Dictionary(uniqueKeysWithValues: LuskoNoticedFiles.words(name).map { (LuskoNoticedStore.hash($0, key: key), $0) })
        let hash = LuskoNoticedStore.hash(["move", from, to, ext].joined(separator: "\u{0}"), key: key)
        change { ledger in
            ledger.seeMove(hash: hash, file: item.inode, words: words.keys.sorted(), now: now()) { common in
                let word = common.compactMap { words[$0] }.sorted { ($0.count, $1) > ($1.count, $0) }.first
                return .moveRule(LuskoNoticedMove(from: from, to: to, ext: ext, word: word))
            }
        }
    }

    /// Make it for moved files: a rule that asks each time, for files that arrive from now on.
    func makeRule(_ suggestion: LuskoNoticedSuggestion) {
        guard case .moveRule(let move) = suggestion.offer else { return }
        let there = LuskoNoticedFiles.list(move.from) ?? [:]
        changeBook { book in
            let names = Dictionary(there.values.map { (($0.path as NSString).lastPathComponent, $0.inode) },
                                   uniquingKeysWith: { first, _ in first })
            book.rules.append(LuskoNoticedMoveRule(id: UUID().uuidString, move: move, created: now(), handled: Set(there.keys),
                                                   names: names))
        }
        change { $0.made(suggestion.id) }
    }

    /// Moving on its own needs a shared word; a rule for a whole file type always asks.
    func setAuto(_ ruleID: String, _ auto: Bool) {
        changeBook { book in
            guard let index = book.rules.firstIndex(where: { $0.id == ruleID }) else { return }
            book.rules[index].auto = auto && book.rules[index].move.word != nil
        }
    }

    func removeRule(_ ruleID: String) {
        changeBook { book in
            book.rules.removeAll { $0.id == ruleID }
            book.waiting.removeAll { $0.ruleID == ruleID }
        }
    }

    /// A rule meets a new file: move it, or ask.
    private func run(_ rule: LuskoNoticedMoveRule, on item: LuskoNoticedFiles.Item) {
        changeBook { book in
            // One file, one rule: another that matches must not move it while this one asks, or after a no.
            let name = (item.path as NSString).lastPathComponent
            for index in book.rules.indices where book.rules[index].move.from == rule.move.from && book.rules[index].move.matches(name) {
                book.rules[index].handled.insert(item.inode)
                book.rules[index].names = (book.rules[index].names ?? [:]).merging([name: item.inode]) { _, new in new }
            }
        }
        let waiting = LuskoNoticedWaiting(id: UUID().uuidString, ruleID: rule.id, path: item.path, inode: item.inode, to: rule.move.to)
        if rule.auto {
            perform(waiting)
        } else {
            changeBook { $0.waiting.append(waiting) }
        }
    }

    /// The yes to "move this file?".
    func moveWaiting(_ id: String) {
        guard let waiting = book.waiting.first(where: { $0.id == id }) else { return }
        guard LuskoNoticedFiles.inode(waiting.path) == waiting.inode else { return leave(id) }
        perform(waiting)
    }

    func leave(_ id: String) { changeBook { $0.waiting.removeAll { $0.id == id } } }

    private func perform(_ waiting: LuskoNoticedWaiting) {
        let result = LuskoNoticedFiles.move(waiting.path, into: waiting.to)
        // Lusko's own move is not one the person made.
        if case .success = result { listings[(waiting.path as NSString).deletingLastPathComponent]?[waiting.inode] = nil }
        changeBook { book in
            book.waiting.removeAll { $0.id == waiting.id }
            switch result {
            case .success(let op):
                book.moved.append(LuskoNoticedMoved(id: waiting.id, op: op, at: now()))
                book.moved = Array(book.moved.suffix(LuskoNoticedRuleBook.maxMoved))
            case .failure(let error):
                var failed = waiting
                failed.problem = error.problem
                book.waiting.append(failed)
            }
        }
    }

    func undo(_ id: String) {
        guard let moved = book.moved.first(where: { $0.id == id }) else { return }
        // Put back, it is not a new arrival for any rule.
        if let at = moved.op.to, let inode = LuskoNoticedFiles.inode(at) {
            changeBook { book in
                for index in book.rules.indices { book.rules[index].handled.insert(inode) }
            }
        }
        let problem = LuskoNoticedFiles.undo(moved.op)
        changeBook { book in
            guard let index = book.moved.firstIndex(where: { $0.id == id }) else { return }
            if let problem {
                book.moved[index].problem = problem
            } else {
                book.moved.remove(at: index)
            }
        }
    }

    /// A file a rule asks about that has not been announced yet. Not held to the one a day: the person made the rule to be asked.
    func takeWaitingAnnouncement(secureInput: Bool) -> LuskoNoticedWaiting? {
        guard !secureInput,
              let waiting = book.waiting.last(where: { $0.unannounced && $0.problem == nil }) else { return nil }
        changeBook { book in
            for index in book.waiting.indices { book.waiting[index].unannounced = false }
        }
        return waiting
    }

    private func changeBook(_ body: (inout LuskoNoticedRuleBook) -> Void) {
        var copy = book
        body(&copy)
        guard copy != book else { return }
        book = copy
        store.save(copy)
    }

    private func change(_ body: (inout LuskoNoticedLedger) -> Void) {
        var copy = ledger
        body(&copy)
        guard copy != ledger else { return }
        ledger = copy
        store.save(copy)
    }
}
