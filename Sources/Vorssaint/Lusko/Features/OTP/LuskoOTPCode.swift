// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One-time codes: HOTP (RFC 4226) and TOTP (RFC 6238). TEST-LINKED, Foundation and CryptoKit only.
// HOTP is here because TOTP is built on it and its RFC vectors pin it; v1 does not offer HOTP accounts.

import CryptoKit
import Foundation

enum LuskoOTPCode {
    /// RFC 4226 §5.3: HMAC over the 8-byte big-endian counter, dynamic truncation to 31 bits, then `mod 10^digits`,
    /// left-padded with zeros.
    static func hotp(secret: Data, counter: UInt64, algorithm: LuskoOTPAlgorithm, digits: Int) -> String {
        var message = Data(count: 8)
        for index in 0..<8 { message[index] = UInt8((counter >> UInt64(8 * (7 - index))) & 0xFF) }
        let key = SymmetricKey(data: secret)
        let mac: [UInt8]
        switch algorithm {
        case .sha1: mac = Array(HMAC<Insecure.SHA1>.authenticationCode(for: message, using: key))
        case .sha256: mac = Array(HMAC<SHA256>.authenticationCode(for: message, using: key))
        case .sha512: mac = Array(HMAC<SHA512>.authenticationCode(for: message, using: key))
        }
        let offset = Int(mac[mac.count - 1] & 0x0F)
        let truncated = (UInt32(mac[offset] & 0x7F) << 24) | (UInt32(mac[offset + 1]) << 16)
            | (UInt32(mac[offset + 2]) << 8) | UInt32(mac[offset + 3])
        var modulus: UInt32 = 1
        for _ in 0..<min(max(digits, 1), 9) { modulus *= 10 }
        let number = String(truncated % modulus)
        return String(repeating: "0", count: max(0, digits - number.count)) + number
    }

    /// Whole seconds since 1970. A date before it counts as 0 rather than trapping on a negative conversion.
    static func unixSeconds(_ date: Date) -> UInt64 {
        let seconds = date.timeIntervalSince1970
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return UInt64(seconds)
    }

    /// RFC 6238: `counter = floor(unixSeconds / period)`, in 64-bit arithmetic.
    static func totp(secret: LuskoOTPSecret, parameters: LuskoOTPParameters, at date: Date) -> String {
        let period = UInt64(max(parameters.period, 1))
        return hotp(secret: secret.bytes, counter: unixSeconds(date) / period,
                    algorithm: parameters.algorithm, digits: parameters.digits)
    }

    /// Seconds until the code changes: `period - (unixSeconds mod period)`, so 1...period.
    static func remaining(parameters: LuskoOTPParameters, at date: Date) -> Int {
        let period = max(parameters.period, 1)
        return period - Int(unixSeconds(date) % UInt64(period))
    }

    /// For display: 3+3 for six digits, 4+4 for eight. The copied code has no space.
    static func grouped(_ code: String) -> String {
        guard code.count == 6 || code.count == 8 else { return code }
        let half = code.count / 2
        return String(code.prefix(half)) + " " + String(code.suffix(code.count - half))
    }
}
