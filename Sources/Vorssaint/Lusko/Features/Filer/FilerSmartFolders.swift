// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Smart Folders (kept at solar.io's word, Slice 12): saved searches that show where files are and move nothing. They are stored where the old Organizer kept them, in
// config.json under `organizer.smartFolders`, in the same format, so the ones a person already saved are still there. That section is an unrecognised key to this build
// (`LuskoConfigDocument.extras`), so everything here edits the raw JSON and leaves every other key of it, and of the file, as it was. A folder this build cannot read is
// skipped on screen and left in the file.
//
// They run over Filer's own Library: words and meaning through `FilerLibrarySearch`, then the filters against what Filer knows of each file. Filer describes a file with four
// fields (`kind`, `who`, `date`, `amount`) where the old index had separate company, person, type, date and amount columns. How each old filter is matched, and where it
// cannot be told apart, is in `FilerSmartFolders.matches`. Foundation only. TEST-LINKED.

import Foundation

struct FilerSmartQuery: Codable, Equatable, Sendable {
    static let maxTextLength = 200
    static let maxFieldLength = 100
    static let amountLimit = 1_000_000_000_000.0

    var text: String?
    var docType: String?
    var vendor: String?
    var person: String?
    var ext: String?
    /// yyyy-MM-dd, inclusive.
    var dateFrom: String?
    var dateTo: String?
    var minAmount: Double?
    var maxAmount: Double?
    /// Only files under this folder.
    var folder: String?

    init(text: String? = nil, docType: String? = nil, vendor: String? = nil, person: String? = nil, ext: String? = nil, dateFrom: String? = nil,
         dateTo: String? = nil, minAmount: Double? = nil, maxAmount: Double? = nil, folder: String? = nil) {
        self.text = text; self.docType = docType; self.vendor = vendor; self.person = person; self.ext = ext; self.dateFrom = dateFrom
        self.dateTo = dateTo; self.minAmount = minAmount; self.maxAmount = maxAmount; self.folder = folder
    }

    private enum CodingKeys: String, CodingKey { case text, docType, vendor, person, ext, dateFrom, dateTo, minAmount, maxAmount, folder }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func short(_ key: CodingKeys, limit: Int) throws -> String? {
            guard let value = try c.decodeIfPresent(String.self, forKey: key) else { return nil }
            guard value.count <= limit else { throw DecodingError.dataCorruptedError(forKey: key, in: c, debugDescription: "longer than \(limit) characters") }
            return value
        }
        text = try short(.text, limit: Self.maxTextLength)
        docType = try short(.docType, limit: Self.maxFieldLength)
        vendor = try short(.vendor, limit: Self.maxFieldLength)
        person = try short(.person, limit: Self.maxFieldLength)
        ext = try short(.ext, limit: 16)
        folder = try short(.folder, limit: 1_000)
        for key in [CodingKeys.dateFrom, .dateTo] {
            guard let value = try c.decodeIfPresent(String.self, forKey: key) else { continue }
            guard FilerSmartFolders.isDay(value) else { throw DecodingError.dataCorruptedError(forKey: key, in: c, debugDescription: "must be a day like 2026-03-31") }
            if key == .dateFrom { dateFrom = value } else { dateTo = value }
        }
        for key in [CodingKeys.minAmount, .maxAmount] {
            guard let value = try c.decodeIfPresent(Double.self, forKey: key) else { continue }
            guard value.isFinite, abs(value) <= Self.amountLimit else { throw DecodingError.dataCorruptedError(forKey: key, in: c, debugDescription: "out of range") }
            if key == .minAmount { minAmount = value } else { maxAmount = value }
        }
    }

    var isEmpty: Bool {
        (text ?? "").trimmingCharacters(in: .whitespaces).isEmpty && docType == nil && vendor == nil && person == nil && ext == nil && dateFrom == nil
            && dateTo == nil && minAmount == nil && maxAmount == nil && folder == nil
    }
}

struct FilerSmartFolder: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var title: String
    /// Shown in the menu bar panel as well as in the window.
    var pinned: Bool
    var query: FilerSmartQuery

    init(id: String, title: String, pinned: Bool = false, query: FilerSmartQuery) { self.id = id; self.title = title; self.pinned = pinned; self.query = query }

    private enum CodingKeys: String, CodingKey { case id, title, pinned, query }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = (try c.decodeIfPresent(String.self, forKey: .title)).map { String($0.prefix(120)) } ?? id
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        query = try c.decode(FilerSmartQuery.self, forKey: .query)
    }
}

enum FilerSmartFolders {
    static let maxCount = 50
    static let maxResults = 500
    /// config.json: `organizer` (the old Organizer's section, kept verbatim) and the list inside it.
    static let sectionKey = LuskoConfigDocument.legacyOrganizerKey
    static let listKey = "smartFolders"

    static func isDay(_ text: String) -> Bool {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]), (1...12).contains(m), (1...31).contains(d), y > 0 else { return false }
        return true
    }

    /// Smart Folders that are safe to run: unique ids, a bounded number, and a query that asks for something.
    static func valid(_ folders: [FilerSmartFolder]) -> [FilerSmartFolder] {
        var seen = Set<String>()
        var out: [FilerSmartFolder] = []
        for folder in folders where !folder.id.isEmpty && !folder.query.isEmpty && seen.insert(folder.id).inserted {
            out.append(folder)
            if out.count >= maxCount { break }
        }
        return out
    }

    /// The pinned ones, for the panel: five at most, in the person's own order.
    static func pinned(_ folders: [FilerSmartFolder]) -> [FilerSmartFolder] { Array(valid(folders).filter(\.pinned).prefix(5)) }

    // MARK: config.json

    private static func rawList(_ extras: [String: LuskoJSONValue]) -> [LuskoJSONValue] {
        extras[sectionKey]?.objectValue?[listKey]?.arrayValue ?? []
    }

    /// The Smart Folders config.json holds, in its order. An entry this build cannot read is left out here and stays in the file.
    static func read(_ extras: [String: LuskoJSONValue]) -> [FilerSmartFolder] {
        rawList(extras).compactMap { try? $0.decoded(as: FilerSmartFolder.self) }
    }

    private static func put(_ list: [LuskoJSONValue], into extras: inout [String: LuskoJSONValue]) {
        var section = extras[sectionKey]?.objectValue ?? [:]
        section[listKey] = .array(list)
        extras[sectionKey] = .object(section)
    }

    private static func idOf(_ raw: LuskoJSONValue) -> String? { raw.objectValue?["id"]?.stringValue }

    /// Adds the folder, or replaces the one with its id. Only that entry changes: the rest of the list, and every other key of the section, stay as they are.
    @discardableResult
    static func save(_ folder: FilerSmartFolder, into extras: inout [String: LuskoJSONValue]) -> Bool {
        guard let encoded = try? LuskoJSONValue.encoding(folder) else { return false }
        var list = rawList(extras)
        if let at = list.firstIndex(where: { idOf($0) == folder.id }) {
            list[at] = encoded
        } else {
            guard list.count < maxCount else { return false }
            list.append(encoded)
        }
        put(list, into: &extras)
        return true
    }

    @discardableResult
    static func remove(id: String, from extras: inout [String: LuskoJSONValue]) -> Bool {
        var list = rawList(extras)
        guard let at = list.firstIndex(where: { idOf($0) == id }) else { return false }
        list.remove(at: at)
        put(list, into: &extras)
        return true
    }

    /// An id not in use: `s1`, `s2`, ... (the old editor's own pattern).
    static func uniqueID(existing: [String]) -> String {
        var n = existing.count + 1
        while existing.contains("s\(n)") { n += 1 }
        return "s\(n)"
    }

    // MARK: matching

    /// Which of Filer's fields answers each old filter. Filer keeps `kind`, `who`, `date` and `amount` per file (and whatever a deep read adds):
    ///  - docType: `kind`, contains, ignoring case.
    ///  - vendor / person: Filer has ONE field for the party, `who`, so both look in it (and in `company` / `vendor` or `person` / `name` where a deep read made them).
    ///    A company filter and a person filter cannot be told apart.
    ///  - dateFrom / dateTo: the `date` field's day, inclusive. A file with no date does not match a date filter.
    ///  - minAmount / maxAmount: the number in `amount` ("1,234.50 USD" is 1234.5), inclusive. A file with no amount does not match.
    ///  - ext, folder: the file's own extension and place.
    static let docTypeKeys = ["kind"]
    static let vendorKeys = ["who", "company", "vendor"]
    static let personKeys = ["who", "person", "name"]

    static func day(of text: String?) -> String? {
        guard let text, text.count >= 10 else { return nil }
        let head = String(text.prefix(10))
        return isDay(head) ? head : nil
    }

    static func amount(of text: String?) -> Double? {
        guard let text else { return nil }
        var number = ""
        for ch in text {
            if ch.isNumber || ch == "." || (ch == "-" && number.isEmpty) { number.append(ch) }
            else if ch == "," && !number.isEmpty { continue }
            else if !number.isEmpty { break }
        }
        return Double(number)
    }

    private static func has(_ fields: [String: String], _ keys: [String], _ needle: String) -> Bool {
        let wanted = needle.lowercased()
        return keys.contains { (fields[$0] ?? "").lowercased().contains(wanted) }
    }

    static func matches(_ q: FilerSmartQuery, row: FilerFileRow, fields: [String: String], home: String = NSHomeDirectory()) -> Bool {
        if let ext = q.ext?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". ")), !ext.isEmpty, row.ext.lowercased() != ext { return false }
        if let folder = q.folder?.trimmingCharacters(in: .whitespaces), !folder.isEmpty {
            let root = LuskoRulePaths.expand(folder, home: home)
            guard row.path == root || row.path.hasPrefix(root.hasSuffix("/") ? root : root + "/") else { return false }
        }
        if let kind = q.docType, !kind.isEmpty, !has(fields, docTypeKeys, kind) { return false }
        if let vendor = q.vendor, !vendor.isEmpty, !has(fields, vendorKeys, vendor) { return false }
        if let person = q.person, !person.isEmpty, !has(fields, personKeys, person) { return false }
        if q.dateFrom != nil || q.dateTo != nil {
            guard let when = day(of: fields["date"]) else { return false }
            if let from = q.dateFrom, when < from { return false }
            if let to = q.dateTo, when > to { return false }
        }
        if q.minAmount != nil || q.maxAmount != nil {
            guard let value = amount(of: fields["amount"]) else { return false }
            if let minimum = q.minAmount, value < minimum { return false }
            if let maximum = q.maxAmount, value > maximum { return false }
        }
        return true
    }

    /// Runs one Smart Folder over the Library. Reads the store; changes nothing on disk. A file that is no longer there is left out.
    static func results(of folder: FilerSmartFolder, store: FilerStore, embedder: (any LuskoEmbedding)?, home: String = NSHomeDirectory(),
                        exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> [FilerFileRow] {
        let q = folder.query
        let text = (q.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var candidates: [FilerFileRow]
        if text.isEmpty {
            candidates = []
            var offset = 0
            while offset < 10_000 {
                let page = store.list(query: nil, limit: 1_000, offset: offset)
                candidates += page
                if page.count < 1_000 { break }
                offset += 1_000
            }
        } else {
            candidates = FilerLibrarySearch.search(store: store, text: text, embedder: embedder, limit: 1_000).rows
        }
        var out: [FilerFileRow] = []
        for row in candidates {
            let fields = store.description(id: row.id)?.fields ?? [:]
            guard matches(q, row: row, fields: fields, home: home), exists(row.path) else { continue }
            out.append(row)
            if out.count >= maxResults { break }
        }
        return out
    }
}
