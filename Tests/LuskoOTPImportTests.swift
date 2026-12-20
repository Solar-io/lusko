// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One-time codes, Track C: setup-link parsing, Google Authenticator migration decoding, the review step.
// `./build.sh --test-suite=lusko-otp-import`. Every expected value is written out by hand. The migration vector is the
// one in WPO-OTP §4.3, built from the schema with a hand-written encoder that shares no code with the decoder; the
// other payloads here are built with the small encoder at the bottom of this file, which does not call the decoder.

import Foundation

enum LuskoOTPImportTests {
    static func run(_ suite: TestSuite) {
        uriHappyPath(suite)
        uriLabels(suite)
        uriRefusals(suite)
        uriSecretText(suite)
        migrationVector(suite)
        migrationRefusals(suite)
        migrationEntries(suite)
        migrationFuzz(suite)
        importRouting(suite)
        review(suite)
        scanOutcome(suite)
        redaction(suite)
    }

    // 12345678901234567890 (20 bytes) and the same digits extended to 32 bytes.
    private static let key20 = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"
    private static let key32 = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZA===="
    private static let ascii20 = Data("12345678901234567890".utf8)
    private static let ascii32 = Data("12345678901234567890123456789012".utf8)

    private static func draft(_ text: String) -> LuskoOTPDraft? {
        if case .success(let value) = LuskoOTPURI.parse(text) { return value }
        return nil
    }

    private static func refusal(_ text: String) -> LuskoOTPImportError? {
        if case .failure(let error) = LuskoOTPURI.parse(text) { return error }
        return nil
    }

    // MARK: otpauth://

    private static func uriHappyPath(_ suite: TestSuite) {
        let link = "otpauth://totp/Example:alice@example.com?secret=\(key20)&issuer=Example"
        let value = draft(link)
        suite.expect(value?.issuer == "Example" && value?.accountName == "alice@example.com",
                     "otpauth happy path: issuer Example, account alice@example.com")
        suite.expect(value?.parameters == LuskoOTPParameters(algorithm: .sha1, digits: 6, period: 30),
                     "otpauth defaults are SHA1, 6 digits, 30 s")
        suite.expect(value?.secret.bytes == ascii20, "otpauth secret decodes to the 20 ASCII bytes")

        let full = draft("otpauth://totp/Acme:bob?secret=\(key32)&algorithm=SHA256&digits=8&period=60")
        suite.expect(full?.parameters == LuskoOTPParameters(algorithm: .sha256, digits: 8, period: 60),
                     "otpauth reads SHA256, 8 digits, 60 s")
        suite.expect(full?.secret.bytes == ascii32, "otpauth 32-byte secret with padding decodes")
        suite.expect(draft("otpauth://totp/x?secret=\(key20)&algorithm=sha512")?.parameters.algorithm == .sha512,
                     "otpauth algorithm is case-insensitive")
        suite.expect(draft("  \n OTPAUTH://TOTP/x?secret=\(key20)\n")?.secret.bytes == ascii20,
                     "otpauth scheme and type are case-insensitive, and pasted whitespace is trimmed")
        suite.expect(draft("otpauth://totp/x?secret=\(key20)&image=https%3A%2F%2Fx.example%2Fa.png&lock=1") != nil,
                     "otpauth ignores parameters it does not know")
    }

    private static func uriLabels(_ suite: TestSuite) {
        let conflict = draft("otpauth://totp/Old:bob@example.com?secret=\(key20)&issuer=New")
        suite.expect(conflict?.issuer == "New" && conflict?.accountName == "bob@example.com",
                     "otpauth issuer parameter wins over the label prefix, and the remainder is the account")
        let encoded = draft("otpauth://totp/Acme%20Corp%3Aalice%40example.com?secret=\(key20)")
        suite.expect(encoded?.issuer == "Acme Corp" && encoded?.accountName == "alice@example.com",
                     "otpauth label is percent-decoded and split on the first colon")
        let twoColons = draft("otpauth://totp/Acme:team:alice?secret=\(key20)")
        suite.expect(twoColons?.issuer == "Acme" && twoColons?.accountName == "team:alice",
                     "otpauth splits on the first colon only")
        let bare = draft("otpauth://totp/alice?secret=\(key20)")
        suite.expect(bare?.issuer == "" && bare?.accountName == "alice", "otpauth label without a colon is the account")
        let paramOnly = draft("otpauth://totp/alice?secret=\(key20)&issuer=Example%20Co")
        suite.expect(paramOnly?.issuer == "Example Co" && paramOnly?.accountName == "alice",
                     "otpauth issuer parameter alone is the issuer")
        let long = String(repeating: "a", count: 300)
        suite.expect(draft("otpauth://totp/\(long)?secret=\(key20)")?.accountName.count == 256,
                     "otpauth account names are clipped to 256 characters")
    }

    private static func uriRefusals(_ suite: TestSuite) {
        let base = "otpauth://totp/x?secret=\(key20)"
        suite.expect(refusal("otpauth://hotp/x?secret=\(key20)&counter=1") == .unsupportedType,
                     "otpauth refuses hotp")
        suite.expect(refusal("\(base)&digits=7") == .badDigits, "otpauth refuses digits other than 6 and 8")
        suite.expect(refusal("\(base)&digits=") == .badDigits, "otpauth refuses an empty digits value, not a default")
        suite.expect(refusal("\(base)&digits=six") == .badDigits, "otpauth refuses digits that are not a number")
        suite.expect(refusal("\(base)&period=45") == .badPeriod, "otpauth refuses period 45")
        suite.expect(refusal("\(base)&period=0") == .badPeriod, "otpauth refuses period 0")
        suite.expect(refusal("\(base)&algorithm=MD5") == .badAlgorithm, "otpauth refuses MD5")
        suite.expect(refusal("\(base)&algorithm=") == .badAlgorithm, "otpauth refuses an empty algorithm")
        suite.expect(refusal("otpauth://totp/x?issuer=Example") == .missingSecret, "otpauth refuses a missing secret")
        suite.expect(refusal("otpauth://totp/x?secret=") == .missingSecret, "otpauth refuses an empty secret")
        suite.expect(refusal("otpauth://totp/x?secret=GEZD!!BV") == .badSecret, "otpauth refuses non-base32 text")
        suite.expect(refusal("otpauth://totp/x?secret=GEZDGNBV") == .secretLength,
                     "otpauth refuses a 5-byte secret (under 10 bytes)")
        suite.expect(refusal("otpauth://totp/x?secret=GEZDGNBVGY3TQOJ") == .secretLength,
                     "otpauth refuses a 9-byte secret")
        suite.expect(draft("otpauth://totp/x?secret=GEZDGNBVGY3TQOJQ")?.secret.bytes.count == 10,
                     "otpauth accepts a secret of exactly 10 bytes")
        let big = String(repeating: "GEZDGNBV", count: 26) // 26 * 5 = 130 bytes
        suite.expect(refusal("otpauth://totp/x?secret=\(big)") == .secretLength, "otpauth refuses a 130-byte secret")
        let blocks = String(repeating: "GEZDGNBV", count: 25)
        suite.expect(draft("otpauth://totp/x?secret=\(blocks)GEZDG")?.secret.bytes.count == 128,
                     "otpauth accepts a secret of exactly 128 bytes")
        suite.expect(refusal("otpauth://totp/x?secret=\(blocks)GEZDGNB") == .secretLength,
                     "otpauth refuses a secret of 129 bytes")
        suite.expect(draft("otpauth://totp/x?secret=\(String(repeating: "GEZDGNBV", count: 25)).")  == nil,
                     "otpauth refuses a stray character after the secret")
        suite.expect(refusal("otpauth://totp/x?secret=\(String(repeating: "GEZDGNBV", count: 25))") == nil,
                     "otpauth secret at exactly 125 bytes is accepted")
        suite.expect(refusal("\(base)&secret=\(key20)") == .malformed, "otpauth refuses a repeated secret parameter")
        suite.expect(refusal("\(base)&digits=6&digits=8") == .malformed, "otpauth refuses a repeated digits parameter")
        suite.expect(refusal("https://example.com/otpauth") == .notAnOTPLink, "otpauth refuses other links")
        suite.expect(refusal("otpauth:totp/x?secret=\(key20)") == .malformed, "otpauth refuses a link without //")
        suite.expect(refusal("otpauth://steam/x?secret=\(key20)") == .malformed, "otpauth refuses an unknown type")
        suite.expect(refusal("otpauth://totp/x%ZZ?secret=\(key20)") == .malformed, "otpauth refuses bad percent escapes")
        suite.expect(refusal("   \n") == .empty, "otpauth refuses empty text")
        let over = "otpauth://totp/x?secret=\(key20)&pad=" + String(repeating: "a", count: 4096)
        suite.expect(refusal(over) == .tooLarge, "otpauth refuses a link over 4 KB")
        let atLimit = "otpauth://totp/x?secret=\(key20)&pad="
        let fill = String(repeating: "a", count: 4096 - atLimit.utf8.count)
        suite.expect(draft(atLimit + fill) != nil, "otpauth accepts a link of exactly 4096 bytes")
    }

    private static func uriSecretText(_ suite: TestSuite) {
        let spaced = "gezd%20gnbv-gy3t%20qojq%20gezd%20gnbv%20gy3t%20qojq"
        suite.expect(draft("otpauth://totp/x?secret=\(spaced)")?.secret.bytes == ascii20,
                     "base32 accepts lowercase and spaces")
        suite.expect(draft("otpauth://totp/x?secret=\(key20)====")?.secret.bytes == ascii20,
                     "base32 accepts trailing padding on a full block")
        suite.expect(draft("otpauth://totp/x?secret=\(key32.replacingOccurrences(of: "=", with: ""))")?.secret.bytes == ascii32,
                     "base32 padding is optional")
        suite.expect(refusal("otpauth://totp/x?secret=GEZD=GNBV") == .badSecret, "base32 refuses padding in the middle")
        suite.expect(refusal("otpauth://totp/x?secret=GEZDGNBVG") == .badSecret, "base32 refuses an impossible length")
        suite.expect(refusal("otpauth://totp/x?secret=GEZDGNB1") == .badSecret, "base32 refuses the digit 1")
    }

    // MARK: Migration

    private static let vector = "otpauth-migration://offline?data=CkAKFDEyMzQ1Njc4OTAxMjM0NTY3ODkwEhlFeGFtcGxlOmFsaWNlQGV4YW1wbGUuY29tGgdFeGFtcGxlIAEoATACCj8KIDEyMzQ1Njc4OTAxMjM0NTY3ODkwMTIzNDU2Nzg5MDEyEg9ib2JAZXhhbXBsZS5vcmcaBEFjbWUgAigCMAIQARgBIAAoBw%3D%3D"

    private static func batch(_ text: String) -> LuskoOTPImportBatch? {
        if case .success(let value) = LuskoOTPMigration.parse(text) { return value }
        return nil
    }

    private static func migrationVector(_ suite: TestSuite) {
        let result = batch(vector)
        suite.expect(result?.drafts.count == 2 && result?.skipped.isEmpty == true,
                     "migration vector decodes to exactly two entries and skips none")
        let first = result?.drafts.first
        suite.expect(first?.issuer == "Example" && first?.accountName == "alice@example.com",
                     "migration entry 1: issuer Example, account alice@example.com (issuer prefix removed from name)")
        suite.expect(first?.secret.bytes == ascii20 && first?.parameters == LuskoOTPParameters(algorithm: .sha1, digits: 6, period: 30),
                     "migration entry 1: ASCII secret, SHA1, 6 digits, 30 s")
        let second = result?.drafts.last
        suite.expect(second?.issuer == "Acme" && second?.accountName == "bob@example.org",
                     "migration entry 2: issuer Acme, account bob@example.org")
        suite.expect(second?.secret.bytes == ascii32 && second?.parameters == LuskoOTPParameters(algorithm: .sha256, digits: 8, period: 30),
                     "migration entry 2: 32-byte secret, SHA256, 8 digits, 30 s")
        suite.expect(result?.batchIndex == 0 && result?.batchSize == 1, "migration vector is batch 0 of 1")
        suite.expect(batch(vector.replacingOccurrences(of: "%3D%3D", with: "=="))?.drafts.count == 2,
                     "migration accepts unescaped padding")
        suite.expect(batch(vector.replacingOccurrences(of: "%3D%3D", with: ""))?.drafts.count == 2,
                     "migration accepts missing padding")
        suite.expect(LuskoOTPMigration.decodeBase64("+/+/") == Data([0xFB, 0xFF, 0xBF])
                        && LuskoOTPMigration.decodeBase64("-_-_") == Data([0xFB, 0xFF, 0xBF])
                        && LuskoOTPMigration.decodeBase64(" /+/") == Data([0xFB, 0xFF, 0xBF]),
                     "migration base64 accepts standard, URL-safe and form-mangled plus signs")
        suite.expect(batch("OTPAUTH-MIGRATION://offline?data=" + vector.components(separatedBy: "data=")[1])?.drafts.count == 2,
                     "migration scheme is case-insensitive")
    }

    private static func migrationLink(_ bytes: [UInt8]) -> String {
        "otpauth-migration://offline?data=" + Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "%2B").replacingOccurrences(of: "=", with: "%3D")
    }

    private static func migrationError(_ bytes: [UInt8]) -> LuskoOTPImportError? {
        if case .failure(let error) = LuskoOTPMigration.decode(Data(bytes)) { return error }
        return nil
    }

    private static func migrationRefusals(_ suite: TestSuite) {
        let good = Proto.entry(secret: [UInt8](ascii20), name: "a", issuer: "b", algorithm: 1, digits: 1, type: 2)
        // Length past the end: an entry field that promises 0x40 bytes and has 3.
        suite.expect(migrationError([0x0A, 0x40, 0x01, 0x02, 0x03]) == .malformed,
                     "migration refuses a length past the buffer")
        // An entry whose own inner length runs past the entry: field 1 (secret) says 0x20, holds 2.
        suite.expect(migrationError([0x0A, 0x04, 0x0A, 0x20, 0x01, 0x02]) == .malformed,
                     "migration refuses an inner length past the entry")
        suite.expect(migrationError([0x0A]) == .malformed, "migration refuses a field cut off after its tag")
        suite.expect(migrationError([0x0A, 0x80]) == .malformed, "migration refuses a truncated varint")
        suite.expect(migrationError([0x10]) == .malformed, "migration refuses a varint field with no value")
        suite.expect(migrationError([0x10] + [UInt8](repeating: 0xFF, count: 10) + [0x01]) == .malformed,
                     "migration refuses a varint over ten bytes")
        suite.expect(migrationError([0x10] + [UInt8](repeating: 0xFF, count: 9) + [0x02]) == .malformed,
                     "migration refuses a ten-byte varint that overflows 64 bits")
        suite.expect(migrationError([0x0B]) == .malformed, "migration refuses wire type 3 on a known field")
        suite.expect(migrationError([0x0C]) == .malformed, "migration refuses wire type 4 on a known field")
        suite.expect(migrationError([0x0D, 0, 0, 0, 0]) == .malformed, "migration refuses wire type 5 on a known field")
        suite.expect(migrationError([0x15, 0, 0, 0, 0]) == .malformed, "migration refuses wire type 5 on the version field")
        suite.expect(migrationError([0x0A, 0x01, 0x0B]) == .malformed, "migration refuses wire type 3 inside an entry")
        suite.expect(migrationError([0x0A, 0x01, 0x0C]) == .malformed, "migration refuses wire type 4 inside an entry")
        suite.expect(migrationError([0x0A, 0x05, 0x0D, 0, 0, 0, 0]) == .malformed,
                     "migration refuses wire type 5 inside an entry")
        suite.expect(migrationError([0x0A, 0x01, 0x07]) == .malformed, "migration refuses wire type 7 inside an entry")
        suite.expect(migrationError([0x4F]) == .malformed, "migration refuses an unknown field with wire type 7")
        suite.expect(migrationError([0x49, 1, 2, 3]) == .malformed, "migration refuses a truncated unknown fixed64")
        suite.expect(migrationError([]) == .empty, "migration refuses an empty payload")
        suite.expect(migrationError([0x10, 0x01]) == .empty, "migration refuses a payload with no entries")
        suite.expect(migrationError(good + [0x0B]) == .malformed, "migration refuses trailing garbage after a good entry")

        suite.expect(LuskoOTPMigration.parse("otpauth-migration://offline") == .failure(.malformed),
                     "migration refuses a link with no data")
        suite.expect(LuskoOTPMigration.parse("otpauth-migration://offline?data=!!!!") == .failure(.malformed),
                     "migration refuses data that is not base64")
        suite.expect(LuskoOTPMigration.parse("otpauth-migration://offline?data=Q") == .failure(.malformed),
                     "migration refuses base64 of an impossible length")
        suite.expect(LuskoOTPMigration.parse(vector + "&data=AAAA") == .failure(.malformed),
                     "migration refuses a repeated data parameter")
        suite.expect(LuskoOTPMigration.parse("otpauth-migration://offline?data=" + String(repeating: "A", count: 65_536))
                        == .failure(.tooLarge), "migration refuses a link over 64 KB")
        suite.expect(batch(migrationLink(good))?.drafts.count == 1, "migration accepts one hand-built entry")
    }

    private static func migrationEntries(_ suite: TestSuite) {
        let totp = Proto.entry(secret: [UInt8](ascii20), name: "alice", issuer: "Example", algorithm: 0, digits: 0, type: 0)
        let hotp = Proto.entry(secret: [UInt8](ascii20), name: "counter", issuer: "Old", algorithm: 1, digits: 1, type: 1)
        let md5 = Proto.entry(secret: [UInt8](ascii20), name: "md5", issuer: "Legacy", algorithm: 4, digits: 1, type: 2)
        let digits3 = Proto.entry(secret: [UInt8](ascii20), name: "odd", issuer: "Odd", algorithm: 1, digits: 3, type: 2)
        let short = Proto.entry(secret: [1, 2, 3, 4, 5], name: "short", issuer: "Tiny", algorithm: 1, digits: 1, type: 2)
        let empty = Proto.entry(secret: [], name: "none", issuer: "Blank", algorithm: 1, digits: 1, type: 2)
        let sha512 = Proto.entry(secret: [UInt8](ascii32), name: "big", issuer: "Wide", algorithm: 3, digits: 2, type: 2)

        let mixed = batch(migrationLink(totp + hotp + md5 + digits3 + short + empty + sha512 + Proto.varint(field: 3, 4) + Proto.varint(field: 4, 2)))
        suite.expect(mixed?.drafts.map(\.issuer) == ["Example", "Wide"], "migration imports the good entries around the bad ones")
        suite.expect(mixed?.skipped == [
            LuskoOTPSkippedEntry(label: "Old: counter", reason: .hotp),
            LuskoOTPSkippedEntry(label: "Legacy: md5", reason: .md5),
            LuskoOTPSkippedEntry(label: "Odd: odd", reason: .badDigits),
            LuskoOTPSkippedEntry(label: "Tiny: short", reason: .secretLength),
            LuskoOTPSkippedEntry(label: "Blank: none", reason: .badSecret),
        ], "migration reports HOTP, MD5, odd digits, short and empty keys as skipped, with their labels")
        suite.expect(mixed?.batchIndex == 2 && mixed?.batchSize == 4, "migration reports its batch position (3 of 4)")
        suite.expect(mixed?.drafts.first?.parameters == LuskoOTPParameters(algorithm: .sha1, digits: 6, period: 30),
                     "migration unspecified algorithm and digits mean SHA1 and 6")
        suite.expect(mixed?.drafts.last?.parameters == LuskoOTPParameters(algorithm: .sha512, digits: 8, period: 30),
                     "migration SHA512 and eight digits")

        let outOfRange = batch(migrationLink(totp + Proto.varint(field: 3, 2) + Proto.varint(field: 4, 5)))
        suite.expect(outOfRange?.batchIndex == nil && outOfRange?.batchSize == nil,
                     "migration drops a batch position that is outside its own size")
        // A hostile export claims 2^31 batches: the position is dropped and the review stays bounded.
        let huge = batch(migrationLink(totp + Proto.varint(field: 3, 2_147_483_648 - 1) + Proto.varint(field: 4, 0)))
        suite.expect(huge?.drafts.count == 1 && huge?.batchIndex == nil && huge?.batchSize == nil,
                     "migration drops a huge batch_size and imports as a single batch")
        let atCap = batch(migrationLink(totp + Proto.varint(field: 3, 64) + Proto.varint(field: 4, 63)))
        suite.expect(atCap?.batchSize == 64 && atCap?.batchIndex == 63, "migration keeps a batch position at size 64")
        suite.expect(batch(migrationLink(totp + Proto.varint(field: 3, 65) + Proto.varint(field: 4, 0)))?.batchSize == nil,
                     "migration drops a batch_size of 65")
        var hostile = LuskoOTPImportBatch(drafts: [])
        hostile.batchSize = Int(Int32.max)
        hostile.batchIndex = 0
        var hostileReview = LuskoOTPImportReview()
        hostileReview.add(hostile, existing: [])
        suite.expect(hostileReview.missingBatches.count <= 64 && hostileReview.batchSize == nil,
                     "huge batch_size: the review ignores it and missingBatches stays bounded")
        let onlySkipped = batch(migrationLink(hotp))
        suite.expect(onlySkipped?.drafts.isEmpty == true && onlySkipped?.skipped.count == 1,
                     "migration with only unsupported entries is a result with nothing to add, not an error")

        let unknown = Proto.varint(field: 9, 5) + Proto.field(10, [0xAA, 0xBB]) + Proto.field(11, [])
        suite.expect(batch(migrationLink(totp + unknown))?.drafts.count == 1, "migration skips unknown fields")
        let unknownInEntry = Proto.field(1, Proto.field(1, [UInt8](ascii20)) + Proto.varint(field: 12, 99) + Proto.field(2, Array("n".utf8)))
        suite.expect(batch(migrationLink(unknownInEntry))?.drafts.first?.accountName == "n",
                     "migration skips unknown fields inside an entry")
        let named = batch(migrationLink(Proto.entry(secret: [UInt8](ascii20), name: "Other:carol", issuer: "Mine", algorithm: 1, digits: 1, type: 2)))
        suite.expect(named?.drafts.first?.issuer == "Mine" && named?.drafts.first?.accountName == "carol",
                     "migration name prefix that disagrees with the issuer is dropped, issuer kept")
        let noIssuer = batch(migrationLink(Proto.entry(secret: [UInt8](ascii20), name: "Site:dave", issuer: "", algorithm: 1, digits: 1, type: 2)))
        suite.expect(noIssuer?.drafts.first?.issuer == "Site" && noIssuer?.drafts.first?.accountName == "dave",
                     "migration with no issuer takes it from the name prefix")
    }

    /// Fixed-seed generator, so a failure is reproducible.
    private struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return state
        }
    }

    private static func migrationFuzz(_ suite: TestSuite) {
        var generator = SeededGenerator(state: 0x9E37_79B9_7F4A_7C15)
        var decoded = 0
        var refused = 0
        for _ in 0..<2000 {
            let count = Int.random(in: 0...200, using: &generator)
            let bytes = (0..<count).map { _ in UInt8.random(in: 0...255, using: &generator) }
            if case .success = LuskoOTPMigration.decode(Data(bytes)) { decoded += 1 } else { refused += 1 }
        }
        suite.expect(decoded + refused == 2000 && refused > 0,
                     "migration fuzz: 2000 random buffers decoded or were refused without crashing")

        // Damaged copies of the real vector: no crash, and every draft that does come out is valid.
        let original = [UInt8](Data(base64Encoded: "CkAKFDEyMzQ1Njc4OTAxMjM0NTY3ODkwEhlFeGFtcGxlOmFsaWNlQGV4YW1wbGUuY29tGgdFeGFtcGxlIAEoATACCj8KIDEyMzQ1Njc4OTAxMjM0NTY3ODkwMTIzNDU2Nzg5MDEyEg9ib2JAZXhhbXBsZS5vcmcaBEFjbWUgAigCMAIQARgBIAAoBw==")!)
        var bounded = true
        for _ in 0..<2000 {
            var mutated = original
            let flips = Int.random(in: 1...3, using: &generator)
            for _ in 0..<flips { mutated[Int.random(in: 0..<mutated.count, using: &generator)] = UInt8.random(in: 0...255, using: &generator) }
            if Bool.random(using: &generator) { mutated.removeLast(Int.random(in: 0..<mutated.count, using: &generator)) }
            if case .success(let result) = LuskoOTPMigration.decode(Data(mutated)),
               !result.drafts.allSatisfy({ LuskoOTPSecret.byteRange.contains($0.secret.bytes.count) && $0.parameters.isValid }) {
                bounded = false
            }
        }
        suite.expect(bounded, "migration fuzz: damaged copies of the vector only produce drafts with valid keys and parameters")
        var everyPrefixSafe = true
        for length in 0..<original.count {
            if case .success(let result) = LuskoOTPMigration.decode(Data(original[0..<length])),
               result.drafts.count + result.skipped.count > 2 { everyPrefixSafe = false }
        }
        suite.expect(everyPrefixSafe, "migration: every truncation of the vector decodes or is refused, without crashing")
    }

    // MARK: Import and review

    private static func importRouting(_ suite: TestSuite) {
        if case .success(let single) = LuskoOTPImport.parse("otpauth://totp/Example:a?secret=\(key20)") {
            suite.expect(single.drafts.count == 1 && single.skipped.isEmpty && single.batchIndex == nil,
                         "import routes an otpauth link to one draft with no batch position")
        } else {
            suite.expect(false, "import routes an otpauth link")
        }
        suite.expect(LuskoOTPImport.parse(vector) == LuskoOTPMigration.parse(vector),
                     "import routes a migration link to the migration decoder")
        suite.expect(LuskoOTPImport.parse("https://example.com") == .failure(.notAnOTPLink), "import refuses other text")
        suite.expect(LuskoOTPImport.parse("") == .failure(.empty), "import refuses empty text")
        suite.expect(LuskoOTPImport.parse(String(repeating: "x", count: 70_000)) == .failure(.tooLarge),
                     "import refuses text over 64 KB before routing it")
        suite.expect(LuskoOTPImport.parse("otpauth://hotp/x?secret=\(key20)") == .failure(.unsupportedType),
                     "import passes the HOTP refusal through")
    }

    private static func account(_ id: String, _ issuer: String, _ name: String) -> LuskoOTPAccount {
        LuskoOTPAccount(id: id, issuer: issuer, accountName: name, parameters: .default, createdAt: Date(timeIntervalSince1970: 0))
    }

    private static func review(_ suite: TestSuite) {
        guard case .success(let one) = LuskoOTPImport.parse(vector) else { suite.expect(false, "review: vector parses"); return }
        var fresh = LuskoOTPImportReview()
        fresh.add(one, existing: [])
        suite.expect(fresh.rows.count == 2 && fresh.selectedDrafts.count == 2 && fresh.duplicateCount == 0,
                     "review: two new accounts, both selected, none duplicate")

        var named = LuskoOTPImportReview()
        named.add(one, existing: [account("1", " EXAMPLE ", "Alice@Example.com")])
        suite.expect(named.rows.map(\.isDuplicate) == [true, false] && named.rows.map(\.isSelected) == [false, true],
                     "review: same issuer and name (any case) is a duplicate and starts off")
        named.setSelected(true, id: named.rows[0].id)
        suite.expect(named.selectedDrafts.count == 2, "review: a duplicate can be turned back on")

        var secretReads: [String] = []
        var byKey = LuskoOTPImportReview()
        byKey.add(one, existing: [account("other", "Renamed", "someone")], storedSecret: { id in
            secretReads.append(id)
            return LuskoOTPSecret(bytes: ascii20)
        })
        suite.expect(byKey.rows.map(\.isDuplicate) == [true, false] && secretReads == ["other", "other"],
                     "review: a stored account with the same key is a duplicate under another name")
        var nameOnly = LuskoOTPImportReview()
        nameOnly.add(one, existing: [account("other", "Renamed", "someone")])
        suite.expect(nameOnly.duplicateCount == 0, "review: without a secret reader, no key is compared or read")

        var twice = LuskoOTPImportReview()
        twice.add(one, existing: [])
        twice.add(one, existing: [])
        suite.expect(twice.rows.count == 4 && twice.rows.map(\.isDuplicate) == [false, false, true, true],
                     "review: scanning the same code twice marks the second pass duplicate")

        let three: [(Int, Int)] = [(0, 3), (2, 3)]
        var multi = LuskoOTPImportReview()
        for (index, size) in three {
            var part = one
            part.batchIndex = index
            part.batchSize = size
            multi.add(part, existing: [])
        }
        suite.expect(multi.missingBatches == [1] && multi.batchSize == 3, "review: batch 2 of 3 is still missing")
        suite.expect(LuskoOTPImportReview().isEmpty && !multi.isEmpty, "review: isEmpty")
    }

    private static func scanOutcome(_ suite: TestSuite) {
        suite.expect(LuskoOTPImport.interpret(payloads: []) == .noCode, "scan: no payloads is no code")
        suite.expect(LuskoOTPImport.interpret(payloads: ["https://example.com/menu"]) == .notOTP,
                     "scan: a web address QR is not a setup code")
        suite.expect(LuskoOTPImport.interpret(payloads: ["otpauth://hotp/x?secret=\(key20)"]) == .failed(.unsupportedType),
                     "scan: a refused setup link reports why")
        if case .batches(let found) = LuskoOTPImport.interpret(payloads: ["https://example.com", vector, "otpauth://totp/x?digits=7&secret=\(key20)"]) {
            suite.expect(found.count == 1 && found[0].drafts.count == 2,
                         "scan: valid links win over other codes in the same region")
        } else {
            suite.expect(false, "scan: valid link found among others")
        }
    }

    // MARK: Redaction

    private static func redaction(_ suite: TestSuite) {
        guard case .success(let one) = LuskoOTPImport.parse("otpauth://totp/Example:a?secret=\(key20)"),
              case .success(let many) = LuskoOTPImport.parse(vector) else { suite.expect(false, "redaction: inputs parse"); return }
        var review = LuskoOTPImportReview()
        review.add(many, existing: [])
        let renderings: [String] = [
            "\(one)", String(reflecting: one), dumped(one),
            "\(many)", String(reflecting: many), dumped(many),
            "\(review)", String(reflecting: review), dumped(review),
            "\(many.drafts[0])", dumped(many.drafts[1]),
            "\(many.drafts[0].secret)", String(reflecting: many.drafts[1].secret), dumped(one.drafts[0].secret),
        ]
        let forbidden = ["12345678901234567890", "GEZDGNBV", "3132333435", "MTIzNDU2Nzg5MDEyMzQ1Njc4OTA"]
        var clean = true
        for text in renderings { for needle in forbidden where text.contains(needle) { clean = false } }
        suite.expect(clean, "secret never prints: batches, drafts and the review hold no seed in any rendering")
        suite.expect(renderings.contains { $0.contains("<secret>") },
                     "secret rendering is the redaction marker")

        let marker = "SecretIssuerQ7"
        let inputs = [
            "otpauth://totp/\(marker):x?digits=7&secret=\(key20)&issuer=\(marker)",
            "otpauth://totp/\(marker):x?issuer=\(marker)&secret=GEZD%21%21BV\(key20)",
            "otpauth://hotp/\(marker):x?secret=\(key20)",
            "otpauth://totp/\(marker):x?secret=GEZDGNBV",
        ]
        var errorsClean = true
        for input in inputs {
            if case .failure(let error) = LuskoOTPImport.parse(input) {
                let text = "\(error) \(String(reflecting: error)) \(dumped(error)) \(error.localizedDescription)"
                if text.contains(marker) || text.contains(key20) || text.contains("GEZDGNBV") { errorsClean = false }
            } else {
                errorsClean = false
            }
        }
        suite.expect(errorsClean, "import errors carry no issuer, account or key text")
        var skipClean = true
        if case .success(let skippedBatch) = LuskoOTPMigration.decode(Data(Proto.entry(secret: [UInt8](ascii20), name: "n", issuer: "i", algorithm: 4, digits: 1, type: 2))) {
            let text = "\(skippedBatch.skipped) \(dumped(skippedBatch.skipped))"
            skipClean = !text.contains("12345678901234567890") && !text.contains("GEZDGNBV") && skippedBatch.skipped.count == 1
        } else {
            skipClean = false
        }
        suite.expect(skipClean, "skipped entries carry a label and a reason, never a key")
    }

    private static func dumped<T>(_ value: T) -> String {
        var out = ""
        dump(value, to: &out)
        return out
    }

    // MARK: Hand encoder (shares nothing with the decoder)

    private enum Proto {
        static func varintBytes(_ value: UInt64) -> [UInt8] {
            var rest = value
            var out: [UInt8] = []
            while rest >= 0x80 {
                out.append(UInt8(rest & 0x7F) | 0x80)
                rest >>= 7
            }
            out.append(UInt8(rest))
            return out
        }

        static func varint(field: UInt64, _ value: UInt64) -> [UInt8] { varintBytes(field << 3) + varintBytes(value) }

        static func field(_ number: UInt64, _ body: [UInt8]) -> [UInt8] {
            varintBytes(number << 3 | 2) + varintBytes(UInt64(body.count)) + body
        }

        /// One `MigrationPayload.otp_parameters` field.
        static func entry(secret: [UInt8], name: String, issuer: String, algorithm: UInt64, digits: UInt64, type: UInt64) -> [UInt8] {
            var body = field(1, secret) + field(2, Array(name.utf8)) + field(3, Array(issuer.utf8))
            if algorithm != 0 { body += varint(field: 4, algorithm) }
            if digits != 0 { body += varint(field: 5, digits) }
            if type != 0 { body += varint(field: 6, type) }
            return field(1, body)
        }
    }
}
