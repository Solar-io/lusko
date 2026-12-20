// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One-time codes: the Google Authenticator `otpauth-migration://offline?data=...` decoder (WPO-OTP §4.3). A hand-written
// protobuf reader for the two messages involved, so no dependency and no generated code. Foundation only, test-linked.
//
// The reader works on untrusted bytes: every length is checked against what is left before it is used, varints stop at
// ten bytes, and nothing is allocated from a length the buffer cannot back. Refusals carry no payload text.

import Foundation

enum LuskoOTPMigration {
    /// The whole link is capped before it is parsed.
    static let maxBytes = 64 * 1024
    /// A batch position is believed only up to this size; a hostile export can claim billions.
    static let maxBatchSize = 64

    static func parse(_ text: String) -> Result<LuskoOTPImportBatch, LuskoOTPImportError> {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .failure(.empty) }
        if trimmed.utf8.count > maxBytes { return .failure(.tooLarge) }
        let scheme = "otpauth-migration:"
        guard trimmed.lowercased().hasPrefix(scheme) else { return .failure(.notAnOTPLink) }
        guard let mark = trimmed.firstIndex(of: "?") else { return .failure(.malformed) }
        var encoded: String?
        var hash = trimmed[trimmed.index(after: mark)...]
        if let fragment = hash.firstIndex(of: "#") { hash = hash[..<fragment] }
        for pair in hash.split(separator: "&", omittingEmptySubsequences: true) {
            guard let equals = pair.firstIndex(of: "=") else { continue }
            guard pair[..<equals].lowercased() == "data" else { continue }
            if encoded != nil { return .failure(.malformed) }
            encoded = String(pair[pair.index(after: equals)...])
        }
        guard let encoded, let decoded = encoded.removingPercentEncoding,
              let data = decodeBase64(decoded) else { return .failure(.malformed) }
        return decode(data)
    }

    /// Standard or URL-safe base64, padded or not. A space stands for a `+` that a form encoder turned into one.
    static func decodeBase64(_ text: String) -> Data? {
        var cleaned = text.replacingOccurrences(of: " ", with: "+")
            .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        cleaned.removeAll { $0 == "\n" || $0 == "\r" }
        while cleaned.hasSuffix("=") { cleaned.removeLast() }
        guard !cleaned.isEmpty, cleaned.count % 4 != 1 else { return nil }
        cleaned += String(repeating: "=", count: (4 - cleaned.count % 4) % 4)
        return Data(base64Encoded: cleaned)
    }

    // MARK: Protobuf

    private struct Reader {
        let bytes: [UInt8]
        var position = 0

        init(_ bytes: [UInt8]) { self.bytes = bytes }

        var atEnd: Bool { position >= bytes.count }
        var remaining: Int { bytes.count - position }

        /// Nil for a truncated varint or one longer than ten bytes (or whose tenth byte overflows 64 bits).
        mutating func varint() -> UInt64? {
            var value: UInt64 = 0
            for index in 0..<10 {
                guard position < bytes.count else { return nil }
                let byte = bytes[position]
                position += 1
                if index == 9, byte > 1 { return nil }
                value |= UInt64(byte & 0x7F) << UInt64(7 * index)
                if byte & 0x80 == 0 { return value }
            }
            return nil
        }

        /// A length-delimited field's bytes. Nil when the length runs past the end of the buffer.
        mutating func lengthDelimited() -> [UInt8]? {
            guard let length = varint(), length <= UInt64(remaining) else { return nil }
            let count = Int(length)
            let slice = Array(bytes[position..<position + count])
            position += count
            return slice
        }

        /// Skips an unknown field. Groups and fixed32 are refused even when unknown, with the invalid wire types.
        mutating func skip(wireType: UInt64) -> Bool {
            switch wireType {
            case 0: return varint() != nil
            case 1:
                guard remaining >= 8 else { return false }
                position += 8
                return true
            case 2: return lengthDelimited() != nil
            default: return false
            }
        }
    }

    private struct Entry {
        var secret: [UInt8] = []
        var name = ""
        var issuer = ""
        var algorithm = 0
        var digits = 0
        var type = 0
    }

    /// Decodes the protobuf `MigrationPayload`.
    static func decode(_ data: Data) -> Result<LuskoOTPImportBatch, LuskoOTPImportError> {
        if data.isEmpty { return .failure(.empty) }
        if data.count > maxBytes { return .failure(.tooLarge) }
        var reader = Reader([UInt8](data))
        var entries: [Entry] = []
        var batchSize: Int?
        var batchIndex: Int?
        while !reader.atEnd {
            guard let tag = reader.varint() else { return .failure(.malformed) }
            let field = tag >> 3
            let wire = tag & 7
            switch (field, wire) {
            case (1, 2):
                guard let body = reader.lengthDelimited(), let entry = decodeEntry(body) else {
                    return .failure(.malformed)
                }
                entries.append(entry)
            case (2, 0), (5, 0):
                guard reader.varint() != nil else { return .failure(.malformed) }
            case (3, 0):
                guard let value = reader.varint() else { return .failure(.malformed) }
                batchSize = Int(Int32(truncatingIfNeeded: value))
            case (4, 0):
                guard let value = reader.varint() else { return .failure(.malformed) }
                batchIndex = Int(Int32(truncatingIfNeeded: value))
            case (1...5, _):
                // A known field with the wrong wire type, including groups (3, 4) and fixed32 (5).
                return .failure(.malformed)
            default:
                guard reader.skip(wireType: wire) else { return .failure(.malformed) }
            }
        }
        if entries.isEmpty { return .failure(.empty) }

        var batch = LuskoOTPImportBatch(drafts: [])
        if let size = batchSize, let index = batchIndex, (1...maxBatchSize).contains(size), index >= 0, index < size {
            batch.batchSize = size
            batch.batchIndex = index
        }
        for entry in entries {
            switch draft(from: entry) {
            case .added(let draft): batch.drafts.append(draft)
            case .skipped(let skipped): batch.skipped.append(skipped)
            }
        }
        return .success(batch)
    }

    private static func decodeEntry(_ body: [UInt8]) -> Entry? {
        var reader = Reader(body)
        var entry = Entry()
        while !reader.atEnd {
            guard let tag = reader.varint() else { return nil }
            let field = tag >> 3
            let wire = tag & 7
            switch (field, wire) {
            case (1, 2):
                guard let value = reader.lengthDelimited() else { return nil }
                entry.secret = value
            case (2, 2):
                guard let value = reader.lengthDelimited() else { return nil }
                entry.name = String(decoding: value, as: UTF8.self)
            case (3, 2):
                guard let value = reader.lengthDelimited() else { return nil }
                entry.issuer = String(decoding: value, as: UTF8.self)
            case (4, 0), (5, 0), (6, 0):
                guard let value = reader.varint() else { return nil }
                let small = value > 1000 ? 1000 : Int(value)
                if field == 4 { entry.algorithm = small } else if field == 5 { entry.digits = small } else { entry.type = small }
            case (7, 0):
                guard reader.varint() != nil else { return nil }
            case (1...7, _):
                // A known field with the wrong wire type, including groups (3, 4) and fixed32 (5).
                return nil
            default:
                guard reader.skip(wireType: wire) else { return nil }
            }
        }
        return entry
    }

    private enum Converted {
        case added(LuskoOTPDraft)
        case skipped(LuskoOTPSkippedEntry)
    }

    private static func draft(from entry: Entry) -> Converted {
        let names = LuskoOTPURI.splitLabel(entry.name, issuerParameter: entry.issuer)
        let label = [names.issuer, names.account].filter { !$0.isEmpty }.joined(separator: ": ")
        func skip(_ reason: LuskoOTPSkipReason) -> Converted {
            .skipped(LuskoOTPSkippedEntry(label: label, reason: reason))
        }
        // 0 unspecified, 1 HOTP, 2 TOTP. Unspecified reads as TOTP, the only kind v1 imports.
        if entry.type == 1 { return skip(.hotp) }
        if entry.type > 2 { return skip(.hotp) }
        var parameters = LuskoOTPParameters.default
        switch entry.algorithm {
        case 0, 1: parameters.algorithm = .sha1
        case 2: parameters.algorithm = .sha256
        case 3: parameters.algorithm = .sha512
        default: return skip(.md5)
        }
        switch entry.digits {
        case 0, 1: parameters.digits = 6
        case 2: parameters.digits = 8
        default: return skip(.badDigits)
        }
        if entry.secret.isEmpty { return skip(.badSecret) }
        guard LuskoOTPSecret.byteRange.contains(entry.secret.count) else { return skip(.secretLength) }
        return .added(LuskoOTPDraft(issuer: names.issuer, accountName: names.account, parameters: parameters,
                                    secret: LuskoOTPSecret(bytes: Data(entry.secret))))
    }
}
