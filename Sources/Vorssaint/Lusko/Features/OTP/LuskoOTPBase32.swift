// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One-time codes: RFC 4648 base32. Keys are shown to people as base32 text and kept as raw bytes; this is the only
// place the two meet. TEST-LINKED, Foundation only.

import Foundation

enum LuskoOTPBase32 {
    private static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567".utf8)
    private static let lookup: [UInt8: UInt8] = {
        var table: [UInt8: UInt8] = [:]
        for (index, byte) in alphabet.enumerated() { table[byte] = UInt8(index) }
        return table
    }()

    /// The bytes behind base32 text, or nil when it is not base32. Case-insensitive, ignores spaces, tabs, newlines
    /// and `-` (authenticator apps group the key for reading), and treats `=` padding as optional: it may only come
    /// at the end. A length that no byte count produces (1, 3 or 6 characters over a multiple of 8) is refused.
    static func decode(_ text: String) -> Data? {
        var symbols: [UInt8] = []
        var padding = 0
        for scalar in text.unicodeScalars {
            if scalar == " " || scalar == "\t" || scalar == "\n" || scalar == "\r" || scalar == "-" { continue }
            guard scalar.isASCII else { return nil }
            if scalar == "=" { padding += 1; continue }
            // Data after padding began means the padding was in the middle.
            guard padding == 0 else { return nil }
            var byte = UInt8(scalar.value)
            if byte >= 0x61 && byte <= 0x7A { byte -= 0x20 }
            guard let value = lookup[byte] else { return nil }
            symbols.append(value)
        }
        guard padding <= 6 else { return nil }
        switch symbols.count % 8 {
        case 0, 2, 4, 5, 7: break
        default: return nil
        }
        var out = Data()
        out.reserveCapacity(symbols.count * 5 / 8)
        var buffer: UInt32 = 0
        var bits = 0
        for symbol in symbols {
            buffer = (buffer << 5) | UInt32(symbol)
            bits += 5
            if bits >= 8 {
                bits -= 8
                out.append(UInt8((buffer >> UInt32(bits)) & 0xFF))
                buffer &= (1 << UInt32(bits)) - 1
            }
        }
        return out
    }

    /// Base32 with padding. For tests and the duplicate check, never for storage.
    static func encode(_ data: Data) -> String {
        var out: [UInt8] = []
        var buffer: UInt32 = 0
        var bits = 0
        for byte in data {
            buffer = (buffer << 8) | UInt32(byte)
            bits += 8
            while bits >= 5 {
                bits -= 5
                out.append(alphabet[Int((buffer >> UInt32(bits)) & 0x1F)])
            }
            buffer &= (1 << UInt32(bits)) - 1
        }
        if bits > 0 { out.append(alphabet[Int((buffer << UInt32(5 - bits)) & 0x1F)]) }
        while out.count % 8 != 0 { out.append(UInt8(ascii: "=")) }
        return String(decoding: out, as: UTF8.self)
    }

    /// Typed or scanned base32 as a secret, or why it is not one: `.badSecret` for text that is not base32 and
    /// `.secretLength` for a key outside `LuskoOTPSecret.byteRange`.
    static func secret(from text: String) -> Result<LuskoOTPSecret, LuskoOTPImportError> {
        guard let bytes = decode(text) else { return .failure(.badSecret) }
        guard LuskoOTPSecret.byteRange.contains(bytes.count) else { return .failure(.secretLength) }
        return .success(LuskoOTPSecret(bytes: bytes))
    }
}
