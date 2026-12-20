// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One-time codes (WPO-OTP §4.2): the display order. A list of account UUIDs and nothing else: the Keychain is the
// source of truth, so a lost or corrupt file loses the order and never an account, an algorithm or a key.
// TEST-LINKED, Foundation only.

import Foundation

struct LuskoOTPOrderFile {
    let url: URL

    /// `LuskoConfigPaths.containerURL/OTP/order.json`.
    static var standard: LuskoOTPOrderFile {
        LuskoOTPOrderFile(url: LuskoConfigPaths.containerURL
            .appendingPathComponent("OTP", isDirectory: true).appendingPathComponent("order.json"))
    }

    var corruptURL: URL { url.appendingPathExtension("corrupt") }

    /// The saved order. No file is an empty order. A file that cannot be read as a list of strings is renamed to
    /// `order.json.corrupt` (so it is not read again and not silently overwritten by a stale write) and reads as empty.
    func load() -> [String] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        guard let ids = try? JSONDecoder().decode([String].self, from: data) else {
            let fileManager = FileManager.default
            try? fileManager.removeItem(at: corruptURL)
            try? fileManager.moveItem(at: url, to: corruptURL)
            return []
        }
        return ids
    }

    /// Writes the order. The folder is private to the user and the file is written whole or not at all.
    func save(_ ids: [String]) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let data = try JSONEncoder().encode(LuskoOTPOrder.unique(ids))
        try data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

enum LuskoOTPOrder {
    /// The accounts in display order: those in `order` first, in that order (an id that is not an account is
    /// dropped, a repeated one counts once), then the rest by creation date (the id breaks a tie so the result is
    /// stable).
    static func merge(order: [String], accounts: [LuskoOTPAccount]) -> [LuskoOTPAccount] {
        var byID: [String: LuskoOTPAccount] = [:]
        for account in accounts { byID[account.id] = account }
        var seen = Set<String>()
        var out: [LuskoOTPAccount] = []
        for id in order {
            guard let account = byID[id], seen.insert(id).inserted else { continue }
            out.append(account)
        }
        let rest = accounts.filter { !seen.contains($0.id) }
            .sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
        var restSeen = Set<String>()
        for account in rest where restSeen.insert(account.id).inserted { out.append(account) }
        return out
    }

    static func unique(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }

    /// `moveFrom`/`moveTo` as a list drag reports them (`onMove`): the ids after moving one row.
    static func moved(_ ids: [String], from source: Int, to destination: Int) -> [String] {
        guard ids.indices.contains(source), destination >= 0, destination <= ids.count else { return ids }
        var out = ids
        let item = out.remove(at: source)
        out.insert(item, at: destination > source ? destination - 1 : destination)
        return out
    }
}
