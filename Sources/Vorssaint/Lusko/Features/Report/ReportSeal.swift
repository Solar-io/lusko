// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Report sender, phase 6 of report-intake (the header of ReportSender.swift). Wire formats: report-intake/docs/CONTRACT.md.
//
// The sealed box and the request signature. The sealed box is libsodium's crypto_box_seal, built from vendored
// TweetNaCl and BLAKE2 (Vendor/sealedbox/README.md); this file only frames it.

import CryptoKit
import Foundation
import LuskoSealedBox

enum ReportSeal {
    /// "RPT1": the envelope magic.
    static let magic: [UInt8] = [0x52, 0x50, 0x54, 0x31]
    static let overhead = Int(LUSKO_SEAL_OVERHEAD)

    enum Failure: Error, Equatable {
        case badPublicKey
        case badKeyID
        case sealFailed
    }

    /// libsodium `crypto_box_seal(message, publicKey)`. `ephemeralSecret` is for known-answer tests only.
    static func sealedBox(_ message: Data, publicKey: Data, ephemeralSecret: Data? = nil) throws -> Data {
        guard publicKey.count == Int(LUSKO_SEAL_PUBLICKEYBYTES) else { throw Failure.badPublicKey }
        var out = [UInt8](repeating: 0, count: message.count + overhead)
        let pk = [UInt8](publicKey)
        let m = [UInt8](message)
        let rc: Int32
        if let esk = ephemeralSecret {
            guard esk.count == Int(LUSKO_SEAL_SECRETKEYBYTES) else { throw Failure.sealFailed }
            rc = lusko_box_seal_with_secret(&out, m, m.count, pk, [UInt8](esk))
        } else {
            rc = lusko_box_seal(&out, m, m.count, pk)
        }
        guard rc == 0 else { throw Failure.sealFailed }
        return Data(out)
    }

    /// libsodium `crypto_box_seal_open`. Nil when the box does not open under this pair.
    static func openSealedBox(_ box: Data, publicKey: Data, secretKey: Data) -> Data? {
        guard publicKey.count == 32, secretKey.count == 32, box.count >= overhead else { return nil }
        var out = [UInt8](repeating: 0, count: box.count - overhead)
        let c = [UInt8](box)
        let rc = lusko_box_seal_open(&out, c, c.count, [UInt8](publicKey), [UInt8](secretKey))
        return rc == 0 ? Data(out) : nil
    }

    /// Envelope: "RPT1" + key ID byte + sealed box of the zip.
    static func envelope(zip: Data, publicKey: Data, keyID: Int, ephemeralSecret: Data? = nil) throws -> Data {
        guard (1...255).contains(keyID) else { throw Failure.badKeyID }
        var out = Data(magic)
        out.append(UInt8(keyID))
        out.append(try sealedBox(zip, publicKey: publicKey, ephemeralSecret: ephemeralSecret))
        return out
    }

    /// Opens an envelope (tests, and the shape of the pull side). Nil on bad magic or a non-matching pair.
    static func openEnvelope(_ envelope: Data, publicKey: Data, secretKey: Data) -> (keyID: Int, zip: Data)? {
        let bytes = [UInt8](envelope)
        guard bytes.count >= 5, Array(bytes[0..<4]) == magic else { return nil }
        guard let zip = openSealedBox(Data(bytes[5...]), publicKey: publicKey, secretKey: secretKey) else { return nil }
        return (Int(bytes[4]), zip)
    }
}

enum ReportSignature {
    static func hex(_ bytes: some Sequence<UInt8>) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func bytes(fromHex s: String) -> Data? {
        let chars = Array(s.utf8)
        guard !chars.isEmpty, chars.count % 2 == 0 else { return nil }
        var out = Data(capacity: chars.count / 2)
        func nibble(_ c: UInt8) -> UInt8? {
            switch c {
            case 48...57: return c - 48
            case 97...102: return c - 87
            case 65...70: return c - 55
            default: return nil
            }
        }
        var i = 0
        while i < chars.count {
            guard let hi = nibble(chars[i]), let lo = nibble(chars[i + 1]) else { return nil }
            out.append(hi << 4 | lo)
            i += 2
        }
        return out
    }

    static func sha256Hex(_ body: Data) -> String { hex(SHA256.hash(data: body)) }

    /// Lowercase hex HMAC-SHA256(signing key bytes, app + "\n" + timestamp + "\n" + hex(SHA-256(body))).
    /// The key arrives as 64 hex characters and is decoded to 32 raw bytes first. Nil when it is not hex.
    static func sign(signingKeyHex: String, app: String, timestamp: Int, body: Data) -> String? {
        guard let key = bytes(fromHex: signingKeyHex) else { return nil }
        let message = Data("\(app)\n\(timestamp)\n\(sha256Hex(body))".utf8)
        return hex(HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: key)))
    }
}
