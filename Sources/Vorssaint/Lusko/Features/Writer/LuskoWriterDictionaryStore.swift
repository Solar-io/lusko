// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-8 (docs/lusko/WPW-WRITER.md §3.3, §8, §9). PURE and TEST-LINKED (Foundation only). The live home of
// Strike's dictionary and forced corrections: one file (`writer/dictionary.json`, a 0700 directory and a 0600 file),
// read by the Return flow, Automatic, Manual, AppleScript and the CLI, and edited from the settings page and the
// panel. What it stores is the person's own words and their own `from -> to` pairs; typed text is never stored.
//
// Every edit goes through `LuskoWriterDictionary`'s validators and is written before it is reported as done: a save that
// fails puts the previous dictionary back and reports false, so the page never shows a word that will not be there
// after a restart.
//
// Also here: the "Add to dictionary" offer logic (which word to offer after a fix is reverted twice, and which words
// of the last fix the panel may offer).

import Foundation

final class LuskoWriterDictionaryStore {
    private let url: URL?
    private let lock = NSLock()
    private var value = LuskoWriterDictionary()
    private var changeCount = 0
    /// Called (off the lock) after every successful edit and after `reload()` changed anything.
    var onChange: (() -> Void)?

    /// `url == nil` keeps the dictionary in memory only (tests, and a build with no container).
    init(url: URL?) {
        self.url = url
        reload(notify: false)
    }

    static func fileURL(container: URL) -> URL {
        container.appendingPathComponent("writer", isDirectory: true).appendingPathComponent("dictionary.json")
    }

    /// A copy; safe to hand to a worker thread.
    var snapshot: LuskoWriterDictionary { lock.withLock { value } }

    /// Bumps on every change, so a view can tell when to redraw.
    var revision: Int { lock.withLock { changeCount } }

    /// Reads the file again (another process, or a hand edit). A missing or unreadable file is an empty dictionary
    /// with the built-in table on.
    func reload(notify: Bool = true) {
        guard let url else { return }
        let loaded = (try? Data(contentsOf: url)).map(LuskoWriterDictionary.decode) ?? LuskoWriterDictionary()
        let changed: Bool = lock.withLock {
            guard loaded != value else { return false }
            value = loaded
            changeCount += 1
            return true
        }
        if changed, notify { onChange?() }
    }

    @discardableResult func add(_ word: String) -> Bool { edit { $0.add(word) } }
    @discardableResult func remove(_ word: String) -> Bool { edit { $0.remove(word) } }
    @discardableResult func addForced(from: String, to: String) -> Bool { edit { $0.addForced(from: from, to: to) } }
    @discardableResult func removeForced(from: String) -> Bool { edit { $0.removeForced(from: from) } }
    @discardableResult func setBuiltIn(_ on: Bool) -> Bool { edit { $0.setBuiltInEnabled(on) } }
    @discardableResult func suppress(_ word: String) -> Bool { edit { $0.suppress(word) } }
    @discardableResult func unsuppress(_ word: String) -> Bool { edit { $0.unsuppress(word) } }

    /// Applies `change` to a copy; keeps it only when it changed something AND the file was written.
    private func edit(_ change: (inout LuskoWriterDictionary) -> Void) -> Bool {
        var changed = false
        let ok: Bool = lock.withLock {
            var next = value
            change(&next)
            guard next != value else { return false }
            guard persist(next) else { return false }
            value = next
            changeCount += 1
            changed = true
            return true
        }
        if changed { onChange?() }
        return ok
    }

    private func persist(_ dictionary: LuskoWriterDictionary) -> Bool {
        guard let url else { return true }
        guard let data = dictionary.encoded() else { return false }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch {
            return false
        }
    }
}

// MARK: - the "Add to dictionary" offer

enum LuskoWriterDictionaryOffer {
    /// After a revert: the first word of the reverted fix that the session ignore list has JUST gained (the second revert
    /// of the same word's fix, §5.5), and that the dictionary can take. Nil when there is nothing to offer.
    static func word(changedWords: [String], ignoredBefore: Set<String>, ignoredAfter: Set<String>,
                     dictionary: LuskoWriterDictionary) -> String? {
        for word in changedWords {
            let key = word.lowercased()
            guard ignoredAfter.contains(key), !ignoredBefore.contains(key) else { continue }
            let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
            if LuskoWriterDictionary.isValidWord(trimmed), !dictionary.contains(trimmed) { return trimmed }
        }
        return nil
    }

    /// The panel's "Add to dictionary" choices for the last fix: the words it changed, as the person typed them, that
    /// the dictionary can take and does not hold yet, without repeats (ignoring case), in order.
    static func candidates(changedWords: [String], dictionary: LuskoWriterDictionary) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for word in changedWords {
            let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
            guard LuskoWriterDictionary.isValidWord(trimmed), !dictionary.contains(trimmed),
                  seen.insert(LuskoWriterDictionary.key(trimmed)).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }
}
