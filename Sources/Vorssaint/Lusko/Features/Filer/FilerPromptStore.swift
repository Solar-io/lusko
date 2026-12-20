// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The person's prompts and their versions (docs/lusko/WPN-FILER-REBUILD.md §0.4). PURE and TEST-LINKED: Foundation only.
//
// A prompt is authored work, so it does NOT live in `filer.sqlite` (Clear Library and an uninstall delete that file). Every version is its own
// file, `<filer folder>/prompts/<id>/0003.json`, mode `0600`, written once and never changed. Saving makes the next version. Restoring an old
// version makes a NEW version holding the old text, so history only grows. There is no delete here.
//
// `FilerPromptModel` is the state the Prompt page shows and edits. It holds no view code, so the page is a thin layer over it.
//
// The one file that is not a version is `draft.json`: what the editor held when it was last left, so unsaved typing survives a quit. It is replaced
// freely and is removed by Save, and nothing is ever sent from it unless the person runs it.

import Combine
import Foundation

/// One saved version of a prompt. `organizing` is sent with the organize pass; `reading` is what deep read asks of each file (decision 28).
struct FilerPromptVersion: Codable, Equatable, Sendable {
    var n: Int
    var organizing: String
    var reading: String
    var note: String
    var createdAt: Double
}

/// `filer.prompts[]` in config.json: which prompts exist and which version the editor opens. The texts are in `FilerPromptStore`.
struct FilerPromptEntry: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    var current: Int

    init(id: String, name: String, current: Int) { self.id = id; self.name = name; self.current = current }

    private enum CodingKeys: String, CodingKey { case id, name, current }

    init(from decoder: Decoder) throws {
        try LuskoRuleDecoding.rejectUnknownKeys(decoder, allowed: ["id", "name", "current"], what: "filer.prompts")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        current = try c.decodeIfPresent(Int.self, forKey: .current) ?? 1
    }
}

/// The default prompt a new library starts with. It is written for anyone: no person's words, spelling or folder names. `{source}` and `{output}` are the only
/// placeholders, and a library that already holds a prompt keeps its own text (`ensureDefault`).
enum FilerDefaultPrompt {
    static let id = "p_main"
    static let name = "Default prompt"

    static let organizing = """
        source folder: {source}
        output folder: {output}
        Organize the files in the source folder into the output folder, so that each file is easy to find later.
        Read each file's contents, not only its name, to decide what it is. Put related files together in folders named for their subject, for example manuals, receipts and invoices, photos, notes or tax records.
        Give each file a short, descriptive name that keeps its own extension. Put the document's date in the name when the file has one.
        If you are not sure where a file belongs, put it in a folder called Unsorted and say in its reason why.
        Do not change anything in the source folder.
        """

    /// Written for this plan, for the person to replace.
    static let reading = """
        Analyze the contents of the file and not just the name of the file. Say what the file's contents are, with what someone would need to organize it and find it later. Give the best date and where it came from: a date in the document, photo or video metadata, the original filename, then the file date. List anything worth the person's attention.
        """
}

enum FilerPromptError: Error, Equatable, CustomStringConvertible {
    case badID(String)
    case unknownVersion(String, Int)
    case tooLarge(Int)
    case io(String)

    var description: String {
        switch self {
        case .badID(let id): return "\"\(id)\" is not a usable prompt id"
        case .unknownVersion(let id, let n): return "prompt \(id) has no version \(n)"
        case .tooLarge(let cap): return "the prompt is larger than \(cap) bytes, the limit in settings"
        case .io(let why): return "the prompt could not be saved: \(why)"
        }
    }
}

final class FilerPromptStore: @unchecked Sendable {
    let directory: URL
    /// A size setting, not a rule: large by default, so a long prompt is never cut. It is there so a runaway paste cannot fill the disk.
    var maxBytes: Int
    private let lock = NSLock()

    init(directory: URL, maxBytes: Int = 1_048_576) {
        self.directory = directory
        self.maxBytes = maxBytes
    }

    /// Ids are file names, so they are plain: letters, digits, `_` and `-`. Nothing that climbs out of the prompts folder can be one.
    static func validID(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 64 && id.unicodeScalars.allSatisfy { ($0.value < 128) && (CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-") }
    }

    private func folder(_ id: String) throws -> URL {
        guard Self.validID(id) else { throw FilerPromptError.badID(id) }
        return directory.appendingPathComponent(id, isDirectory: true)
    }

    private func file(_ id: String, _ n: Int) throws -> URL {
        try folder(id).appendingPathComponent(String(format: "%04d.json", n))
    }

    /// The version numbers that exist, ascending.
    func versions(id: String) throws -> [Int] {
        let url = try folder(id)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
        return names.compactMap { name -> Int? in
            guard name.hasSuffix(".json"), name.count == 9, let n = Int(name.dropLast(5)), n > 0 else { return nil }
            return n
        }.sorted()
    }

    func latest(id: String) throws -> FilerPromptVersion? {
        guard let n = try versions(id: id).last else { return nil }
        return try version(id: id, n)
    }

    func version(id: String, _ n: Int) throws -> FilerPromptVersion {
        let url = try file(id, n)
        guard let data = try LuskoOrganizerSecureFile.read(url, maxBytes: maxBytes * 2 + 65_536) else { throw FilerPromptError.unknownVersion(id, n) }
        guard let found = try? JSONDecoder().decode(FilerPromptVersion.self, from: data) else { throw FilerPromptError.io("version \(n) of \(id) is not readable") }
        return found
    }

    /// Writes the next version and returns it. Never replaces a file: the name is created exclusively, so two saves at once cannot share a number.
    @discardableResult
    func save(id: String, organizing: String, reading: String, note: String = "", now: Date = Date()) throws -> FilerPromptVersion {
        lock.lock(); defer { lock.unlock() }
        guard organizing.utf8.count <= maxBytes, reading.utf8.count <= maxBytes else { throw FilerPromptError.tooLarge(maxBytes) }
        let url = try folder(id)
        try LuskoOrganizerSecureFile.makePrivateDirectory(directory)
        try LuskoOrganizerSecureFile.makePrivateDirectory(url)
        var n = (try versions(id: id).last ?? 0) + 1
        while true {
            let made = FilerPromptVersion(n: n, organizing: organizing, reading: reading, note: note, createdAt: now.timeIntervalSince1970)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let data = try encoder.encode(made)
            let path = try file(id, n).path
            let fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
            if fd < 0 {
                if errno == EEXIST { n += 1; continue }
                throw FilerPromptError.io(String(cString: strerror(errno)))
            }
            defer { close(fd) }
            var offset = 0
            try data.withUnsafeBytes { raw in
                while offset < raw.count {
                    let written = Darwin.write(fd, raw.baseAddress! + offset, raw.count - offset)
                    if written < 0 { if errno == EINTR { continue }; throw FilerPromptError.io(String(cString: strerror(errno))) }
                    offset += written
                }
            }
            fsync(fd)
            return made
        }
    }

    // MARK: the unsaved draft

    /// What the editor last held. It is not a version: `versions` only lists four-digit names.
    func saveDraft(id: String, organizing: String, reading: String) throws {
        guard organizing.utf8.count <= maxBytes, reading.utf8.count <= maxBytes else { throw FilerPromptError.tooLarge(maxBytes) }
        let draft = FilerPromptVersion(n: 0, organizing: organizing, reading: reading, note: "", createdAt: 0)
        let data = try JSONEncoder().encode(draft)
        try LuskoOrganizerSecureFile.makePrivateDirectory(directory)
        try LuskoOrganizerSecureFile.write(data, to: folder(id).appendingPathComponent("draft.json"))
    }

    func draft(id: String) -> FilerPromptVersion? {
        guard let url = try? folder(id).appendingPathComponent("draft.json"),
              let data = try? LuskoOrganizerSecureFile.read(url, maxBytes: maxBytes * 2 + 65_536) else { return nil }
        return try? JSONDecoder().decode(FilerPromptVersion.self, from: data)
    }

    func clearDraft(id: String) {
        guard let url = try? folder(id).appendingPathComponent("draft.json") else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// Makes a new version with the text of version `n`. Returns the new version.
    @discardableResult
    func restore(id: String, _ n: Int, now: Date = Date()) throws -> FilerPromptVersion {
        let old = try version(id: id, n)
        return try save(id: id, organizing: old.organizing, reading: old.reading, note: "Restored version \(n)", now: now)
    }

    /// Makes the default prompt if `id` has no version yet. Returns the entry for config.json.
    @discardableResult
    func ensureDefault(now: Date = Date()) throws -> FilerPromptEntry {
        if let latest = try latest(id: FilerDefaultPrompt.id) { return FilerPromptEntry(id: FilerDefaultPrompt.id, name: FilerDefaultPrompt.name, current: latest.n) }
        let made = try save(id: FilerDefaultPrompt.id, organizing: FilerDefaultPrompt.organizing, reading: FilerDefaultPrompt.reading, note: "Default", now: now)
        return FilerPromptEntry(id: FilerDefaultPrompt.id, name: FilerDefaultPrompt.name, current: made.n)
    }
}

// MARK: what the Prompt page shows

enum FilerPromptText {
    /// About four characters a token. An estimate for the counter beside the editor, never a limit.
    static func estimatedTokens(_ text: String) -> Int { (text.count + 3) / 4 }

    enum Line: Equatable, Sendable { case same(String), added(String), removed(String) }

    /// Words and the spaces after them, so joining the pieces gives the text back exactly.
    static func words(_ text: String) -> [String] {
        var out: [String] = []
        var current = ""
        var inSpace = false
        for character in text {
            let space = character.isWhitespace
            if space != inSpace, !current.isEmpty { out.append(current); current = "" }
            current.append(character)
            inSpace = space
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    /// A diff by word. A prompt is often one long paragraph, where a line diff would mark the whole of it for one changed word.
    static func wordDiff(_ old: String, _ new: String) -> [Line] {
        let a = words(old), b = words(new)
        var removed: [Int: String] = [:], inserted: [Int: String] = [:]
        for change in b.difference(from: a) {
            switch change {
            case .remove(let offset, let element, _): removed[offset] = element
            case .insert(let offset, let element, _): inserted[offset] = element
            }
        }
        var lines: [Line] = []
        func push(_ line: Line) {
            switch (lines.last, line) {
            case (.same(let x)?, .same(let y)): lines[lines.count - 1] = .same(x + y)
            case (.added(let x)?, .added(let y)): lines[lines.count - 1] = .added(x + y)
            case (.removed(let x)?, .removed(let y)): lines[lines.count - 1] = .removed(x + y)
            default: lines.append(line)
            }
        }
        var i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, let text = removed[i] { push(.removed(text)); i += 1; continue }
            if j < b.count, let text = inserted[j] { push(.added(text)); j += 1; continue }
            if i < a.count { push(.same(a[i])) }
            i += 1; j += 1
        }
        return lines
    }

    /// A line diff from `old` to `new`, for the version list.
    static func diff(_ old: String, _ new: String) -> [Line] {
        let a = old.components(separatedBy: "\n"), b = new.components(separatedBy: "\n")
        var lines: [Line] = []
        var removed: [Int: String] = [:], inserted: [Int: String] = [:]
        let difference = b.difference(from: a)
        for change in difference {
            switch change {
            case .remove(let offset, let element, _): removed[offset] = element
            case .insert(let offset, let element, _): inserted[offset] = element
            }
        }
        var i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, let text = removed[i] { lines.append(.removed(text)); i += 1; continue }
            if j < b.count, let text = inserted[j] { lines.append(.added(text)); j += 1; continue }
            if i < a.count { lines.append(.same(a[i])) }
            i += 1; j += 1
        }
        return lines
    }
}

/// The Prompt page's state: two drafts (organizing and reading), the version list, and the commands. No view code.
final class FilerPromptModel: ObservableObject, @unchecked Sendable {
    let store: FilerPromptStore
    let id: String
    @Published private(set) var versions: [FilerPromptVersion] = []
    /// What the editor shows. Differs from the latest version while the person has unsaved edits.
    @Published var organizing = ""
    @Published var reading = ""

    init(store: FilerPromptStore, id: String = FilerDefaultPrompt.id) throws {
        self.store = store
        self.id = id
        if id == FilerDefaultPrompt.id { try store.ensureDefault() }
        try reload()
        if let draft = store.draft(id: id) { organizing = draft.organizing; reading = draft.reading }
    }

    /// Keeps what the editor holds, or clears the file when there is nothing unsaved.
    func keepDraft() {
        if isDirty { try? store.saveDraft(id: id, organizing: organizing, reading: reading) } else { store.clearDraft(id: id) }
    }

    /// Throws away unsaved edits.
    func revert() {
        organizing = latest?.organizing ?? ""
        reading = latest?.reading ?? ""
        store.clearDraft(id: id)
    }

    func reload() throws {
        versions = try store.versions(id: id).map { try store.version(id: id, $0) }
        if let last = versions.last { organizing = last.organizing; reading = last.reading }
    }

    var latest: FilerPromptVersion? { versions.last }
    var isDirty: Bool { organizing != latest?.organizing || reading != latest?.reading }
    var organizingTokens: Int { FilerPromptText.estimatedTokens(organizing) }
    var readingTokens: Int { FilerPromptText.estimatedTokens(reading) }

    /// Saves the drafts as the next version. Saving with nothing changed is refused quietly (returns nil): a version should mean an edit.
    @discardableResult
    func save(note: String = "", now: Date = Date()) throws -> FilerPromptVersion? {
        guard isDirty else { return nil }
        let made = try store.save(id: id, organizing: organizing, reading: reading, note: note, now: now)
        store.clearDraft(id: id)
        try reload()
        return made
    }

    @discardableResult
    func restore(_ n: Int, now: Date = Date()) throws -> FilerPromptVersion {
        let made = try store.restore(id: id, n, now: now)
        store.clearDraft(id: id)
        try reload()
        return made
    }

    /// Version `n` compared with the one before it (or with nothing, for version 1), organizing text.
    func diffOrganizing(_ n: Int) -> [FilerPromptText.Line] {
        guard let at = versions.firstIndex(where: { $0.n == n }) else { return [] }
        return FilerPromptText.diff(at > 0 ? versions[at - 1].organizing : "", versions[at].organizing)
    }

    /// Version `n` by word, against the version before it, or against what the editor holds when `againstEditor` is set.
    func wordDiff(_ n: Int, reading isReading: Bool, againstEditor: Bool = false) -> [FilerPromptText.Line] {
        guard let at = versions.firstIndex(where: { $0.n == n }) else { return [] }
        let text: (FilerPromptVersion) -> String = { isReading ? $0.reading : $0.organizing }
        if againstEditor { return FilerPromptText.wordDiff(text(versions[at]), isReading ? reading : organizing) }
        return FilerPromptText.wordDiff(at > 0 ? text(versions[at - 1]) : "", text(versions[at]))
    }
}
