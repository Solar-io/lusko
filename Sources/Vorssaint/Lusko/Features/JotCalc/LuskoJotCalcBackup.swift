// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The copy of JotCalc's sheets that Lusko's backup carries, and how a restored copy gets back into JotCalc. TEST-LINKED.
//
// `jotcalc/sheets.json` in Lusko's folder is a JotCalc backup file (JotCalc can import it itself), rewritten after every
// change. It goes INTO JotCalc only in two cases: a Lusko backup was imported (`jotcalc/restore-pending.json` waits for
// the next time JotCalc is shown), or JotCalc's own database holds no sheet at all. A normal launch never loads it, so
// a deleted sheet stays deleted. Merging follows JotCalc's own rule (backupRestore.ts): the later `updatedAt` wins and
// a tie keeps the copy already here.

import Foundation

struct LuskoJotCalcSheet: Equatable {
    let id: String
    var name: String
    var content: String
    /// Milliseconds since 1970, as JotCalc keeps it.
    var updatedAt: Double
    var favorite: Bool?
    var folder: String?

    /// JotCalc's own checks. A saved time in the future counts as `now`, one before 1970 as 1970: the result always
    /// fits an integer, so a damaged file cannot crash the writing of it.
    init?(_ value: Any, now: Double) {
        guard let row = value as? [String: Any], let id = row["id"] as? String, !id.isEmpty,
              let name = row["name"] as? String, let content = row["content"] as? String,
              let updatedAt = row["updatedAt"] as? Double, updatedAt.isFinite else { return nil }
        self.id = id
        self.name = name
        self.content = content
        self.updatedAt = max(0, min(updatedAt, now))
        favorite = row["favorite"] as? Bool
        folder = row["folder"] as? String
    }

    var object: [String: Any] {
        var row: [String: Any] = ["id": id, "name": name, "content": content, "updatedAt": Int64(updatedAt)]
        if let favorite { row["favorite"] = favorite }
        if let folder { row["folder"] = folder }
        return row
    }
}

enum LuskoJotCalcBackup {
    static let mirrorPath = "jotcalc/sheets.json"
    static let pendingPath = "jotcalc/restore-pending.json"

    static func nowMilliseconds() -> Double { (Date().timeIntervalSince1970 * 1000).rounded(.down) }

    // MARK: File format

    /// A JotCalc backup file (exporter.ts `buildBackup`).
    static func encode(_ sheets: [LuskoJotCalcSheet], now: Date = Date()) -> Data? {
        let stamp = ISO8601DateFormatter()
        stamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let file: [String: Any] = ["app": "jotcalc", "kind": "backup", "version": 1,
                                   "exportedAt": stamp.string(from: now), "sheets": sheets.map(\.object)]
        return try? JSONSerialization.data(withJSONObject: file, options: [.prettyPrinted, .sortedKeys])
    }

    /// The sheets of a backup file, or nil when it is not one. A damaged row is left out rather than losing the rest.
    static func decode(_ data: Data, now: Double = nowMilliseconds()) -> [LuskoJotCalcSheet]? {
        guard let file = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              file["app"] as? String == "jotcalc", file["kind"] as? String == "backup", file["version"] as? Int == 1,
              let rows = file["sheets"] as? [Any] else { return nil }
        return rows.compactMap { LuskoJotCalcSheet($0, now: now) }
    }

    /// The bare array the page sends.
    static func decodeRows(_ json: String, now: Double = nowMilliseconds()) -> [LuskoJotCalcSheet]? {
        guard let rows = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [Any] else { return nil }
        return rows.compactMap { LuskoJotCalcSheet($0, now: now) }
    }

    static func encodeRows(_ sheets: [LuskoJotCalcSheet]) -> String? {
        (try? JSONSerialization.data(withJSONObject: sheets.map(\.object)))
            .map { String(decoding: $0, as: UTF8.self) }
    }

    // MARK: Merge

    /// What must be written over `local` to take in `incoming`: new ids, and ids whose incoming copy is newer. An id
    /// repeated in `incoming` counts once, at its newest.
    static func changes(local: [LuskoJotCalcSheet], incoming: [LuskoJotCalcSheet]) -> [LuskoJotCalcSheet] {
        var newest: [String: LuskoJotCalcSheet] = [:]
        var order: [String] = []
        for sheet in incoming {
            if let seen = newest[sheet.id] {
                if sheet.updatedAt > seen.updatedAt { newest[sheet.id] = sheet }
            } else {
                newest[sheet.id] = sheet
                order.append(sheet.id)
            }
        }
        var localTime: [String: Double] = [:]
        for sheet in local { localTime[sheet.id] = max(sheet.updatedAt, localTime[sheet.id] ?? 0) }
        return order.compactMap { id in
            guard let sheet = newest[id] else { return nil }
            if let here = localTime[id], sheet.updatedAt <= here { return nil }
            return sheet
        }
    }

    static func merged(local: [LuskoJotCalcSheet], incoming: [LuskoJotCalcSheet]) -> [LuskoJotCalcSheet] {
        var result = local
        for sheet in changes(local: local, incoming: incoming) {
            if let index = result.firstIndex(where: { $0.id == sheet.id }) {
                result[index] = sheet
            } else {
                result.append(sheet)
            }
        }
        return result
    }

    /// What to write into JotCalc's database before it runs. The mirror counts only when the database is empty.
    static func restorePlan(database: [LuskoJotCalcSheet], mirror: [LuskoJotCalcSheet],
                            pending: [LuskoJotCalcSheet]) -> [LuskoJotCalcSheet] {
        changes(local: database, incoming: pending + (database.isEmpty ? mirror : []))
    }

    // MARK: Files

    static func read(_ relative: String, container: URL) -> [LuskoJotCalcSheet] {
        guard let data = try? Data(contentsOf: container.appendingPathComponent(relative)) else { return [] }
        return decode(data) ?? []
    }

    static func write(_ sheets: [LuskoJotCalcSheet], to relative: String, container: URL) throws {
        let url = container.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = encode(sheets) else { throw CocoaError(.coderInvalidValue) }
        try data.write(to: url, options: .atomic)
    }

    /// Writes what the page sent as the new mirror. False, with the old file left as it was, when the text is not the
    /// sheets or cannot be written. The sheets themselves are in the web view's storage either way.
    @discardableResult
    static func writeMirror(rows json: String, container: URL) -> Bool {
        guard let sheets = decodeRows(json) else { return false }
        do {
            try write(sheets, to: mirrorPath, container: container)
            return true
        } catch {
            return false
        }
    }

    // MARK: Lusko's backup (LuskoSettingsBundle)

    /// Only a JotCalc backup file travels, and only what was read from it: the six fields of a sheet.
    static func portable(_ data: Data) -> Data? {
        decode(data).flatMap { encode($0) }
    }

    /// The mirror after an import: this Mac's sheets and the backup's.
    static func restoredMirror(_ restored: Data, _ local: Data?) -> Data {
        guard let incoming = decode(restored) else { return restored }
        let here = local.flatMap { decode($0) } ?? []
        return encode(merged(local: here, incoming: incoming)) ?? restored
    }

    /// Queues an imported file's sheets for JotCalc's database, beside any import still waiting.
    static func queueRestore(_ data: Data, container: URL) throws {
        guard let incoming = decode(data) else { return }
        let waiting = read(pendingPath, container: container)
        try write(merged(local: waiting, incoming: incoming), to: pendingPath, container: container)
    }

    static func clearPending(container: URL) {
        try? FileManager.default.removeItem(at: container.appendingPathComponent(pendingPath))
    }

    /// Posted after an import queued sheets, so an open window takes them in.
    static let didQueueRestore = Notification.Name("LuskoJotCalcDidQueueRestore")
}
