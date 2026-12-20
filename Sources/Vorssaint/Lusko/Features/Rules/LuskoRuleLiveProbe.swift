// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-M, slice M6. The real file-system answers behind the planner's and undo's probes.
// READ-ONLY. Foundation + CryptoKit, so it is test-linked.

import CryptoKit
import Darwin
import Foundation

struct LuskoRuleLiveProbe: LuskoRuleUndoProbe {
    init() {}

    /// lstat, not fileExists: a dangling symbolic link still occupies the name.
    func exists(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0
    }

    func fileKey(_ path: String) -> String? {
        guard exists(path) else { return nil }
        let key = LuskoRuleFactsReader.fileKey(URL(fileURLWithPath: path),
                                               volumeUUID: (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeUUIDStringKey]))?.volumeUUIDString)
        return key.isEmpty ? nil : key
    }

    func tags(_ path: String) -> [String]? {
        (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.tagNamesKey]))?.tagNames
    }

    func label(_ path: String) -> Int? {
        (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.labelNumberKey]))?.labelNumber
    }

    /// Byte-for-byte equality by SHA-256, streamed. Folders are never "identical".
    func isIdentical(_ a: String, _ b: String) -> Bool {
        guard let sa = Self.sha256(a), let sb = Self.sha256(b) else { return false }
        return sa == sb
    }

    static func sha256(_ path: String) -> String? {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue,
              let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = handle.readData(ofLength: 1 << 20)
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
