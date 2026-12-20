// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The plaintext of a report: a STORED zip of report.json, notes.md, screenshot.png and context.json
// (report-intake CONTRACT.md "Envelope"), plus the text-only fallback for builds with no upload settings.

import Foundation

enum ReportKind: String, CaseIterable {
    case bug
    case feature
}

struct ReportCategory: Equatable {
    let id: String
    let label: String
}

struct ReportSubmission {
    var kind: ReportKind
    var category: String
    var notes: String
    /// Typed by the user, optional. Travels only inside the sealed report.
    var email: String
    /// PNG bytes of the app window.
    var screenshot: Data?
}

struct ReportAppInfo {
    var app: String
    var appVersion: String
    var commit: String
    var platform: String
}

enum ReportBundleError: Error, Equatable {
    case screenshotRequired
    case badEmail
}

enum ReportZip {
    private static let crcTable: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func crc32(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for b in data { c = crcTable[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFF_FFFF
    }

    private static func dos(_ date: Date) -> (time: UInt16, date: UInt16) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let p = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let t = (p.hour! << 11) | (p.minute! << 5) | (p.second! >> 1)
        let d = (max(0, p.year! - 1980) << 9) | (p.month! << 5) | p.day!
        return (UInt16(t), UInt16(d))
    }

    private static func le16(_ v: UInt16) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8)] }
    private static func le32(_ v: UInt32) -> [UInt8] { (0..<4).map { UInt8((v >> (8 * UInt32($0))) & 0xFF) } }

    /// Stored (uncompressed) entries, UTF-8 names. Same layout as the TypeScript reporter's makeZip.
    static func make(_ entries: [(name: String, data: Data)], modified: Date) -> Data {
        let stamp = dos(modified)
        var out = Data()
        var central = Data()
        for e in entries {
            let name = Array(e.name.utf8)
            let crc = crc32(e.data)
            let offset = UInt32(out.count)
            out.append(contentsOf: le32(0x0403_4B50) + le16(20) + le16(0x0800) + le16(0) + le16(stamp.time) + le16(stamp.date))
            out.append(contentsOf: le32(crc) + le32(UInt32(e.data.count)) + le32(UInt32(e.data.count)))
            out.append(contentsOf: le16(UInt16(name.count)) + le16(0))
            out.append(contentsOf: name)
            out.append(e.data)
            central.append(contentsOf: le32(0x0201_4B50) + le16(20) + le16(20) + le16(0x0800) + le16(0))
            central.append(contentsOf: le16(stamp.time) + le16(stamp.date) + le32(crc))
            central.append(contentsOf: le32(UInt32(e.data.count)) + le32(UInt32(e.data.count)))
            central.append(contentsOf: le16(UInt16(name.count)) + le16(0) + le16(0) + le16(0) + le16(0))
            central.append(contentsOf: le32(0) + le32(offset))
            central.append(contentsOf: name)
        }
        let start = UInt32(out.count)
        out.append(central)
        out.append(contentsOf: le32(0x0605_4B50) + le16(0) + le16(0) + le16(UInt16(entries.count)) + le16(UInt16(entries.count)))
        out.append(contentsOf: le32(UInt32(central.count)) + le32(start) + le16(0))
        return out
    }

    /// Reads a stored zip back (tests). Nil when it is not one this writer could have made.
    static func read(_ zip: Data) -> [String: Data]? {
        let b = [UInt8](zip)
        func u16(_ p: Int) -> Int { Int(b[p]) | Int(b[p + 1]) << 8 }
        func u32(_ p: Int) -> Int { u16(p) | u16(p + 2) << 16 }
        guard b.count >= 22, u32(b.count - 22) == 0x0605_4B50 else { return nil }
        let count = u16(b.count - 22 + 10)
        var p = u32(b.count - 22 + 16)
        var out: [String: Data] = [:]
        for _ in 0..<count {
            guard p + 46 <= b.count, u32(p) == 0x0201_4B50 else { return nil }
            let method = u16(p + 10), crc = u32(p + 16), size = u32(p + 24)
            let nameLen = u16(p + 28), extraLen = u16(p + 30), commentLen = u16(p + 32), local = u32(p + 42)
            guard method == 0, p + 46 + nameLen <= b.count, local + 30 <= b.count else { return nil }
            let name = String(decoding: b[(p + 46)..<(p + 46 + nameLen)], as: UTF8.self)
            let start = local + 30 + u16(local + 26) + u16(local + 28)
            guard start + size <= b.count else { return nil }
            let data = Data(b[start..<(start + size)])
            guard UInt32(crc) == crc32(data) else { return nil }
            out[name] = data
            p += 46 + nameLen + extraLen + commentLen
        }
        return out
    }
}

enum ReportBundle {
    /// Matches the pull side's report.json category limit.
    static let maxCategoryLength = 64

    static func isPlausibleEmail(_ s: String) -> Bool {
        guard s.utf16.count <= 254, !s.contains(where: \.isWhitespace) else { return false }
        let parts = s.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, let dot = parts[1].lastIndex(of: ".") else { return false }
        return dot != parts[1].startIndex && parts[1].index(after: dot) != parts[1].endIndex
    }

    static func iso8601UTC(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        f.timeZone = TimeZone(identifier: "UTC")
        return f.string(from: date)
    }

    /// report.json (schema report/2). Key order is fixed so the bytes are stable.
    static func manifest(app: ReportAppInfo, submission s: ReportSubmission, email: String, now: Date) -> Data {
        var fields: [(String, String)] = [
            ("schema", "report/2"), ("app", app.app), ("appVersion", app.appVersion), ("commit", app.commit),
            ("kind", s.kind.rawValue), ("category", String(s.category.prefix(maxCategoryLength))),
            ("createdAt", iso8601UTC(now)), ("platform", app.platform),
        ]
        if !email.isEmpty { fields.append(("email", email)) }
        let body = fields.map { "  \(quoted($0.0)): \(quoted($0.1))" }.joined(separator: ",\n")
        return Data("{\n\(body)\n}".utf8)
    }

    private static func quoted(_ s: String) -> String {
        // JSONSerialization quotes and escapes correctly; wrap the string as a one-element array and strip the brackets.
        let data = (try? JSONSerialization.data(withJSONObject: [s], options: [.withoutEscapingSlashes])) ?? Data("[\"\"]".utf8)
        let text = String(decoding: data, as: UTF8.self)
        return String(text.dropFirst().dropLast())
    }

    /// `context` becomes context.json (sorted keys, so the same context gives the same bytes).
    static func zip(app: ReportAppInfo, submission s: ReportSubmission, context: [String: String], now: Date) throws -> (zip: Data, files: [String]) {
        if s.kind == .bug && s.screenshot == nil { throw ReportBundleError.screenshotRequired }
        let email = s.email.trimmingCharacters(in: .whitespacesAndNewlines)
        if !email.isEmpty && !isPlausibleEmail(email) { throw ReportBundleError.badEmail }
        var entries: [(name: String, data: Data)] = [
            ("report.json", manifest(app: app, submission: s, email: email, now: now)),
            ("notes.md", Data(s.notes.utf8)),
        ]
        if let shot = s.screenshot { entries.append(("screenshot.png", shot)) }
        if !context.isEmpty {
            let json = (try? JSONSerialization.data(withJSONObject: context, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
            entries.append(("context.json", json))
        }
        return (ReportZip.make(entries, modified: now), entries.map(\.name))
    }
}
