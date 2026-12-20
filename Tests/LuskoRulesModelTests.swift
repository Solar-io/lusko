// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What is left of the rules model after Slice 12 (docs/lusko/WPN-FILER-REBUILD.md §4.1): the strict-decoding helper and the path helpers Filer's config
// uses, a file's facts, and the guarantee that the old `folderRules` and `organizer` sections of config.json are written back exactly as they were.

import Foundation

enum LuskoRulesModelTests {
    static func run(_ suite: TestSuite) {
        suite.run("RulesModel.factsAccessors") { factsAccessors(suite) }
        suite.run("RulesModel.pathsExpandAndClassify") { paths(suite) }
        suite.run("RulesModel.decodingNamesUnknownKeys") { unknownKeys(suite) }
        suite.run("RulesModel.oldKeysAreKeptVerbatim") { oldKeysVerbatim(suite) }
        suite.run("RulesModel.oldOrganizerProvidersCarryOver") { legacyProviders(suite) }
        suite.run("RulesModel.oldFolderRulesNotAnArrayIsNoLongerALoadError") { notAnArrayLoads(suite) }
    }

    private struct Strict: Decodable {
        var a: Int
        init(from decoder: Decoder) throws {
            try LuskoRuleDecoding.rejectUnknownKeys(decoder, allowed: ["a"], what: "test thing")
            a = try decoder.container(keyedBy: LuskoRuleDecoding.Key.self).decode(Int.self, forKey: LuskoRuleDecoding.Key("a"))
        }
    }

    private static func paths(_ suite: TestSuite) {
        let n = "RulesModel.pathsExpandAndClassify"
        suite.expect(LuskoRulePaths.isAbsoluteOrHome("/a") && LuskoRulePaths.isAbsoluteOrHome("~") && LuskoRulePaths.isAbsoluteOrHome("~/a"), "\(n): rooted paths")
        suite.expect(!LuskoRulePaths.isAbsoluteOrHome("a/b") && !LuskoRulePaths.isAbsoluteOrHome("~x") && !LuskoRulePaths.isAbsoluteOrHome(""), "\(n): relative paths")
        suite.expect(LuskoRulePaths.expand("~/Docs/", home: "/Users/u") == "/Users/u/Docs", "\(n): tilde and trailing slash")
        suite.expect(LuskoRulePaths.expand("~", home: "/Users/u") == "/Users/u", "\(n): bare tilde")
        suite.expect(LuskoRulePaths.expand("/a/b/../c/./d") == "/a/c/d", "\(n): dots resolved")
    }

    private static func unknownKeys(_ suite: TestSuite) {
        let n = "RulesModel.decodingNamesUnknownKeys"
        let good = try? JSONDecoder().decode(Strict.self, from: Data(#"{"a":1}"#.utf8))
        suite.expect(good?.a == 1, "\(n): control: a known key decodes")
        do {
            _ = try JSONDecoder().decode(Strict.self, from: Data(#"{"a":1,"zebra":2,"apple":3}"#.utf8))
            suite.expect(false, "\(n): unknown keys must throw")
        } catch {
            let text = LuskoConfigDocument.describe(error)
            suite.expect(text.contains("unknown keys \"apple\", \"zebra\" in a test thing") && text.contains("Allowed: a"), "\(n): both are named, sorted: \(text)")
        }
    }

    private static let oldConfig = #"""
    {"schemaVersion":1,
     "folderRules":[{"id":"downloads","folder":"~/Downloads","rules":[{"id":"r1","name":"PDFs","conditions":[]}]},{"nonsense":true}],
     "organizer":{"profiles":[{"id":"p"}],"watchFolders":[{"folder":"~/Desktop"}],"smartFolders":[{"id":"s"}],
                  "ai":{"enabled":true,"providers":[{"id":"mine","kind":"openAICompatible","displayName":"Mine","baseURL":"http://localhost:1234/v1"}],"textProvider":"mine"}},
     "filer":{"folders":[]}}
    """#

    private static func oldKeysVerbatim(_ suite: TestSuite) {
        let n = "RulesModel.oldKeysAreKeptVerbatim"
        guard let doc = try? LuskoConfigDocument(serialized: Data(oldConfig.utf8)) else { suite.expect(false, "\(n): the old config loads"); return }
        let written = doc.document.objectValue
        let original = try? JSONDecoder().decode(LuskoJSONValue.self, from: Data(oldConfig.utf8)).objectValue
        suite.expect(written?["folderRules"] == original?["folderRules"], "\(n): folderRules, including the entry that was never valid, comes back exactly")
        suite.expect(written?["organizer"] == original?["organizer"], "\(n): organizer comes back exactly, smart folders and watch folders included")
        suite.expect(doc.extras.keys.sorted() == ["folderRules", "organizer"], "\(n): they travel as unrecognised keys: \(doc.extras.keys.sorted())")
        suite.expect(!LuskoConfigDocument.knownKeys.contains("folderRules") && !LuskoConfigDocument.knownKeys.contains("organizer"), "\(n): they are no longer known keys")
        suite.expect(doc.problems.isEmpty, "\(n): nothing in them is reported as a problem any more: \(doc.problems.map(\.detail))")
    }

    private static func legacyProviders(_ suite: TestSuite) {
        let n = "RulesModel.oldOrganizerProvidersCarryOver"
        guard let doc = try? LuskoConfigDocument(serialized: Data(oldConfig.utf8)) else { suite.expect(false, "\(n): loads"); return }
        let ai = doc.legacyOrganizerAI
        suite.expect(ai?.enabled == true && ai?.textProvider == "mine" && ai?.providers.map(\.id) == ["mine"], "\(n): the ai block of the old section is read: \(String(describing: ai))")
        suite.expect((try? LuskoConfigDocument(serialized: Data(#"{"schemaVersion":1}"#.utf8)))?.legacyOrganizerAI == nil, "\(n): none when the section is absent")
        suite.expect((try? LuskoConfigDocument(serialized: Data(#"{"schemaVersion":1,"organizer":{"ai":"nonsense"}}"#.utf8)))?.legacyOrganizerAI == nil, "\(n): none when it does not decode")
        suite.expect((doc.filer?.ai.providers ?? []).isEmpty && doc.sharedAI.providers.map(\.id) == ["mine"], "\(n): the shared list has them before Filer has started: \(doc.sharedAI.providers.map(\.id))")
    }

    private static func notAnArrayLoads(_ suite: TestSuite) {
        let n = "RulesModel.oldFolderRulesNotAnArrayIsNoLongerALoadError"
        let doc = try? LuskoConfigDocument(serialized: Data(#"{"schemaVersion":1,"folderRules":{"a":1}}"#.utf8))
        suite.expect(doc != nil && doc?.extras["folderRules"] != nil, "\(n): the config loads and the value is kept")
    }

    private static func factsAccessors(_ suite: TestSuite) {
        let n = "RulesModel.factsAccessors"
        var f = LuskoRuleFacts(path: "/tmp/in/Report.final.PDF")
        suite.expect(f.fullName == "Report.final.PDF" && f.name == "Report.final" && f.fileExtension == "PDF" && f.parentPath == "/tmp/in",
                     "\(n): name parts: \(f.name) | \(f.fileExtension)")
        suite.expect(LuskoRuleFacts(path: "/tmp/in/.zshrc").fileExtension == "" && LuskoRuleFacts(path: "/tmp/in/.zshrc").name == ".zshrc",
                     "\(n): a dotfile has no extension")
        suite.expect(LuskoRuleFacts(path: "/tmp/in/Makefile").name == "Makefile" && LuskoRuleFacts(path: "/tmp/in/Makefile").fileExtension == "",
                     "\(n): no extension")
        f.sourceURLs = ["not a url", "https://Dl.Example.COM/a/b.pdf", "https://other.org"]
        suite.expect(f.sourceHost == "dl.example.com", "\(n): first parseable host, lowercased: \(String(describing: f.sourceHost))")
        f.size = 10
        f.dateModified = Date(timeIntervalSince1970: 1_000)
        let h1 = f.factsHash
        f.size = 11
        suite.expect(h1 == "Report.final.PDF|10|1000000" && f.factsHash == "Report.final.PDF|11|1000000", "\(n): hash covers name, size, mtime ms: \(h1)")
    }
}
