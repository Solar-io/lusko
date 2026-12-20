// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-M, slice M2: the live facts reader, against real scratch files under the temp directory.

import Foundation

/// Scratch folders and tiny file helpers shared by the Rules suites. Everything lives under the
/// system temp directory and is removed by the caller's `defer`.
enum LuskoRulesFixtures {
    static func scratch(_ label: String = "rules") -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("mixer-\(label)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        // standardizedFileURL is the normalization the reader and planner use (it maps /private/var to /var).
        return url.standardizedFileURL
    }

    @discardableResult
    static func write(_ dir: URL, _ name: String, _ text: String = "x") -> URL {
        let url = dir.appendingPathComponent(name)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: url)
        return url
    }

    static func bytes(_ url: URL) -> Data? { try? Data(contentsOf: url) }

    static func remove(_ url: URL) { try? FileManager.default.removeItem(at: url) }

    static func facts(_ path: String, size: Int64 = 1, modified: Double = 1_000, added: Double = 1_000,
                      type: String? = "public.data", tags: [String] = [], depth: Int = 0, key: String? = nil) -> LuskoRuleFacts {
        var f = LuskoRuleFacts(path: path)
        f.size = size
        f.contentType = type
        f.dateModified = Date(timeIntervalSince1970: modified)
        f.dateAdded = Date(timeIntervalSince1970: added)
        f.dateCreated = Date(timeIntervalSince1970: added)
        f.tags = tags
        f.depth = depth
        f.fileKey = key ?? "vol:\(path)"
        return f
    }
}

enum LuskoRulesFactsTests {
    static func run(_ suite: TestSuite) {
        suite.run("RulesFacts.basicFileFacts") { basic(suite) }
        suite.run("RulesFacts.fileKeySurvivesRenameAndMove") { fileKey(suite) }
        suite.run("RulesFacts.whereFromsAndHost") { whereFroms(suite) }
        suite.run("RulesFacts.tagsAndLabel") { tagsAndLabel(suite) }
        suite.run("RulesFacts.quarantineAgentAndUrls") { quarantine(suite) }
        suite.run("RulesFacts.vanishedAndSymlinkAreNil") { vanished(suite) }
        suite.run("RulesFacts.candidatesRespectDepthHiddenLinksPackages") { candidates(suite) }
    }

    private static func basic(_ suite: TestSuite) {
        let n = "RulesFacts.basicFileFacts"
        let dir = LuskoRulesFixtures.scratch(); defer { LuskoRulesFixtures.remove(dir) }
        let file = LuskoRulesFixtures.write(dir, "notes.txt", String(repeating: "a", count: 1234))
        guard let f = LuskoRuleFactsReader.facts(for: file, depth: 2) else { suite.expect(false, "\(n): facts"); return }
        suite.expect(f.path == file.path && f.fullName == "notes.txt" && f.fileExtension == "txt", "\(n): path and name: \(f.path)")
        suite.expect(f.size == 1234, "\(n): size is the 1234 bytes written, got \(f.size)")
        suite.expect(f.contentType == "public.plain-text", "\(n): a .txt is public.plain-text, got \(String(describing: f.contentType))")
        suite.expect(!f.isFolder && !f.isPackage && f.depth == 2, "\(n): not a folder, depth passed through")
        suite.expect(abs((f.dateModified ?? .distantPast).timeIntervalSinceNow) < 60, "\(n): modified a moment ago")
        suite.expect(f.dateAdded != nil && f.dateCreated != nil, "\(n): added and created dates present")
        suite.expect(!f.fileKey.isEmpty, "\(n): a file key")
        let sub = dir.appendingPathComponent("sub")
        try? FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        suite.expect(LuskoRuleFactsReader.facts(for: sub)?.isFolder == true, "\(n): a directory is a folder")
    }

    private static func fileKey(_ suite: TestSuite) {
        let n = "RulesFacts.fileKeySurvivesRenameAndMove"
        let dir = LuskoRulesFixtures.scratch(); defer { LuskoRulesFixtures.remove(dir) }
        let a = LuskoRulesFixtures.write(dir, "a.txt"), b = LuskoRulesFixtures.write(dir, "b.txt")
        let ka = LuskoRuleFactsReader.facts(for: a)?.fileKey, kb = LuskoRuleFactsReader.facts(for: b)?.fileKey
        suite.expect(ka != nil && kb != nil && ka != kb, "\(n): two files have different keys")
        let moved = dir.appendingPathComponent("sub/renamed.txt")
        try? FileManager.default.createDirectory(at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.moveItem(at: a, to: moved)
        suite.expect(LuskoRuleFactsReader.facts(for: moved)?.fileKey == ka, "\(n): the key follows a rename+move")
    }

    private static func whereFroms(_ suite: TestSuite) {
        let n = "RulesFacts.whereFromsAndHost"
        let dir = LuskoRulesFixtures.scratch(); defer { LuskoRulesFixtures.remove(dir) }
        let file = LuskoRulesFixtures.write(dir, "r.pdf")
        let list = ["https://Dl.Amazon.com/invoice.pdf", "https://www.amazon.com/orders"]
        let plist = try! PropertyListSerialization.data(fromPropertyList: list, format: .binary, options: 0)
        let rc = plist.withUnsafeBytes { setxattr(file.path, "com.apple.metadata:kMDItemWhereFroms", $0.baseAddress, plist.count, 0, 0) }
        suite.expect(rc == 0, "\(n): the test could set the xattr")
        let f = LuskoRuleFactsReader.facts(for: file)
        suite.expect(f?.sourceURLs == list, "\(n): both urls in order: \(String(describing: f?.sourceURLs))")
        suite.expect(f?.sourceHost == "dl.amazon.com", "\(n): host from the first url, lowercased: \(String(describing: f?.sourceHost))")
        let bare = LuskoRulesFixtures.write(dir, "bare.pdf")
        suite.expect(LuskoRuleFactsReader.facts(for: bare)?.sourceURLs == [] && LuskoRuleFactsReader.facts(for: bare)?.sourceHost == nil,
                     "\(n): no xattr, no source")
    }

    private static func tagsAndLabel(_ suite: TestSuite) {
        let n = "RulesFacts.tagsAndLabel"
        let dir = LuskoRulesFixtures.scratch(); defer { LuskoRulesFixtures.remove(dir) }
        let file = LuskoRulesFixtures.write(dir, "t.txt")
        do {
            // The URLResourceValues.tagNames setter needs macOS 26; the NSURL form works everywhere.
            try (file as NSURL).setResourceValue(["Work", "Urgent"], forKey: .tagNamesKey)
            try (file as NSURL).setResourceValue(6, forKey: .labelNumberKey)
        } catch { suite.expect(false, "\(n): set tags: \(error)") }
        let f = LuskoRuleFactsReader.facts(for: file)
        suite.expect(Set(f?.tags ?? []) == ["Work", "Urgent"], "\(n): tags: \(String(describing: f?.tags))")
        suite.expect(f?.colorLabel == 6, "\(n): label 6 (red), got \(String(describing: f?.colorLabel))")
    }

    private static func quarantine(_ suite: TestSuite) {
        let n = "RulesFacts.quarantineAgentAndUrls"
        let dir = LuskoRulesFixtures.scratch(); defer { LuskoRulesFixtures.remove(dir) }
        var file = LuskoRulesFixtures.write(dir, "q.jpg")
        var values = URLResourceValues()
        values.quarantineProperties = ["LSQuarantineAgentName": "WhatsApp",
                                       "LSQuarantineAgentBundleIdentifier": "net.whatsapp.WhatsApp",
                                       "LSQuarantineDataURL": URL(string: "https://mmg.whatsapp.net/f/1.jpg")!,
                                       "LSQuarantineTimeStamp": Date()]
        do { try file.setResourceValues(values) } catch { suite.expect(false, "\(n): set quarantine: \(error)") }
        let f = LuskoRuleFactsReader.facts(for: file)
        suite.expect(f?.quarantineAgentName == "WhatsApp" && f?.quarantineAgentBundleID == "net.whatsapp.WhatsApp",
                     "\(n): agent: \(String(describing: f?.quarantineAgentName))")
        let urls = LuskoRuleFactsReader.quarantineURLs(["LSQuarantineDataURL": URL(string: "https://mmg.whatsapp.net/f/1.jpg")!,
                                                         "LSQuarantineOriginURL": "https://web.whatsapp.com/"])
        suite.expect(urls == ["https://mmg.whatsapp.net/f/1.jpg", "https://web.whatsapp.com/"], "\(n): data then origin url, URL or String: \(urls)")
        suite.expect(LuskoRuleFactsReader.quarantineURLs(["LSQuarantineAgentName": "x", "LSQuarantineDataURL": ""]) == [], "\(n): empty and absent give none")
    }

    private static func vanished(_ suite: TestSuite) {
        let n = "RulesFacts.vanishedAndSymlinkAreNil"
        let dir = LuskoRulesFixtures.scratch(); defer { LuskoRulesFixtures.remove(dir) }
        suite.expect(LuskoRuleFactsReader.facts(for: dir.appendingPathComponent("nope.txt")) == nil, "\(n): missing file")
        let real = LuskoRulesFixtures.write(dir, "real.txt")
        let link = dir.appendingPathComponent("link.txt")
        try? FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        suite.expect(LuskoRuleFactsReader.facts(for: link) == nil, "\(n): a symbolic link is never a candidate")
        suite.expect(LuskoRuleFactsReader.facts(for: real) != nil, "\(n): the target itself is")
    }

    private static func candidates(_ suite: TestSuite) {
        let n = "RulesFacts.candidatesRespectDepthHiddenLinksPackages"
        let dir = LuskoRulesFixtures.scratch(); defer { LuskoRulesFixtures.remove(dir) }
        LuskoRulesFixtures.write(dir, "a.txt")
        LuskoRulesFixtures.write(dir, "sub/b.txt")
        LuskoRulesFixtures.write(dir, "sub/deeper/c.txt")
        LuskoRulesFixtures.write(dir, ".hidden")
        LuskoRulesFixtures.write(dir, "Pkg.app/inner.txt")
        try? FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("link"), withDestinationURL: dir.appendingPathComponent("a.txt"))
        func names(_ depth: Int) -> [String] {
            LuskoRuleFactsReader.candidates(in: dir, depth: depth).map { entry in
                (entry.url.path.components(separatedBy: dir.lastPathComponent + "/").last ?? "") + "@\(entry.depth)"
            }
        }
        suite.expect(names(0) == ["Pkg.app@0", "a.txt@0", "sub@0"], "\(n): depth 0: \(names(0))")
        suite.expect(names(1) == ["Pkg.app@0", "a.txt@0", "sub@0", "sub/b.txt@1", "sub/deeper@1"], "\(n): depth 1: \(names(1))")
        suite.expect(names(2).contains("sub/deeper/c.txt@2") && !names(2).contains { $0.contains("inner") && true },
                     "\(n): depth 2 reaches c.txt and never the inside of a package: \(names(2))")
        suite.expect(!names(2).contains { $0.hasPrefix(".hidden") } && !names(2).contains { $0.hasPrefix("link") },
                     "\(n): hidden files and links are skipped")
    }
}
