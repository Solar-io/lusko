// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I7.4: FlashLog redaction and the ring buffer. Every expectation is a literal.
// Mutation B14 (Tests/LuskoFlashURLMutations.sh) must turn FlashLog.testRedacts red.

import Foundation

enum LuskoFlashLogTests {
    static func run(_ suite: TestSuite) -> Int {
        var count = 0
        func named(_ name: String, _ body: () -> Void) { count += 1; suite.run(name, body) }

        named("FlashLog.testRedacts") {  // B14
            let cases: [(String, String)] = [
                ("GET https://alice:hunter2@host.example/img.xz", "GET https://host.example/img.xz"),
                ("https://alice@host.example/a", "https://host.example/a"),
                ("https://host.example/a?token=SEKRET&x=1#frag", "https://host.example/a?token=***&x=***"),
                ("https://alice:pa/ss@host.example:8443/f?k=v", "https://host.example:8443/f?k=***"),
                ("https://host.example:8080/@alice/file.img", "https://host.example:8080/@alice/file.img"),
                ("Authorization: Basic YWxpY2U6aHVudGVyMg==", "Authorization: ***"),
                ("proxy-authorization=Bearer abc.def", "proxy-authorization=***"),
                ("Cookie: session=abcdef", "Cookie: ***"),
                ("password=hunter2 next", "password=*** next"),
                ("token: abc123", "token: ***"),
                ("nothing secret here, 12 MiB", "nothing secret here, 12 MiB"),
            ]
            for (input, expected) in cases {
                suite.expect(FlashLog.redact(input) == expected, "\(input) -> \(FlashLog.redact(input)), expected \(expected)")
            }
            let url = URL(string: "https://alice:hunter2@host.example/a?token=SEKRET#frag")!
            suite.expect(FlashLog.redact(url: url) == "https://host.example/a?token=***", "redact(url:) = \(FlashLog.redact(url: url))")
        }

        named("FlashLog.testRegisteredSecretsAreScrubbedInEveryForm") {
            let secret = "p@ss w/rd"
            let forms = [secret, "p%40ss%20w%2Frd", Data(secret.utf8).base64EncodedString()]
            for form in forms {
                let out = FlashLog.redact("noise \(form) noise", secrets: [secret])
                suite.expect(!out.contains(form), "form \(form) survived: \(out)")
            }
            suite.expect(FlashLog.redact("keep this", secrets: [""]) == "keep this", "an empty secret must not blank the text")
        }

        named("FlashLog.testRingKeepsTheNewest5000Lines") {
            let store = FlashLogStore(mirror: nil, now: { Date(timeIntervalSince1970: 0) })
            for i in 0..<5_003 { store.append("line \(i)") }
            suite.expect(store.lines.count == 5_000, "kept \(store.lines.count) lines")
            suite.expect(store.lines.first?.hasSuffix("line 3") == true, "oldest is \(store.lines.first ?? "nil")")
            suite.expect(store.lines.last?.hasSuffix("line 5002") == true, "newest is \(store.lines.last ?? "nil")")
            suite.expect(store.lines.first?.hasPrefix("1970-01-01T00:00:00Z ") == true, "timestamp prefix: \(store.lines.first ?? "")")
        }

        named("FlashLog.testStoreRedactsBeforeItStoresCopiesOrSaves") {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("flash-log-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: dir) }
            let mirror = dir.appendingPathComponent("Flash.log")
            let store = FlashLogStore(mirror: mirror)
            store.register(secret: "hunter2")
            store.append("GET https://alice:hunter2@host.example/a?token=SEKRET\nsecond line says hunter2")
            let saved = dir.appendingPathComponent("saved.log")
            try? store.save(to: saved)
            let onDisk = (try? String(contentsOf: mirror, encoding: .utf8)) ?? ""
            let exported = (try? String(contentsOf: saved, encoding: .utf8)) ?? ""
            for (label, text) in [("lines", store.lines.joined(separator: "\n")), ("copy", store.text), ("mirror", onDisk), ("save", exported)] {
                suite.expect(!text.isEmpty, "\(label) is empty")
                suite.expect(!text.contains("hunter2") && !text.contains("SEKRET"), "\(label) leaked: \(text)")
            }
            suite.expect(store.lines.count == 2, "a two-line message makes two lines, got \(store.lines.count)")
        }

        named("FlashLog.testMirrorRotatesAtTheLimitAndKeepsOneOlderFile") {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("flash-log-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: dir) }
            let mirror = dir.appendingPathComponent("Flash.log")
            let store = FlashLogStore(mirror: mirror, rotationBytes: 2_000)
            for i in 0..<100 { store.append("row \(i) " + String(repeating: "x", count: 40)) }
            let fm = FileManager.default
            suite.expect(fm.fileExists(atPath: mirror.path), "current log exists")
            suite.expect(fm.fileExists(atPath: mirror.path + ".1"), "rotated log exists")
            suite.expect(!fm.fileExists(atPath: mirror.path + ".2"), "only one older file is kept")
            let size = (try? fm.attributesOfItem(atPath: mirror.path))?[.size] as? Int ?? -1
            suite.expect(size > 0 && size <= 2_000, "current log is \(size) bytes, limit 2000")
            let mode = (try? fm.attributesOfItem(atPath: mirror.path))?[.posixPermissions] as? Int ?? -1
            suite.expect(mode == 0o600, "log mode is \(String(mode, radix: 8))")
        }

        return count
    }
}
