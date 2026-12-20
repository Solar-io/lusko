// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Settings export/import, Lusko half (LuskoSettingsBundle + SettingsBackup).
// Real UserDefaults suites and real temporary directories; expected values are
// written out by hand. Run with `./build.sh --test-suite=lusko-settings-bundle`.

import Foundation

enum LuskoSettingsBundleTests {
    static func run(_ suite: TestSuite) {
        suite.run("SettingsBundle.testRoundTripIntoFreshDomainAndFolder") { roundTrip(suite) }
        suite.run("SettingsBundle.testSecretsAndBulkyDataNeverExported") { exclusions(suite) }
        suite.run("SettingsBundle.testForeignAndMalformedFilesChangeNothing") { rejection(suite) }
        suite.run("SettingsBundle.testReplacedFilesAreCopiedAside") { safetyCopy(suite) }
        suite.run("SettingsBundle.testCredentialAndTrustMembersStripped") { stripped(suite) }
        suite.run("SettingsBundle.testScratchpadRichSurvivesBackup") { scratchpadRich(suite) }
    }

    /// A Scratchpad.json with rich content exports and imports unchanged. The
    /// scrubber drops any member whose name ends in "token", so the rich
    /// fields are `color` and `highlight`; a field named like that is removed.
    private static func scratchpadRich(_ suite: TestSuite) {
        let rich = ScratchpadRichText(
            string: "Plan\nbold red\nitem",
            spans: [.init(start: 5, length: 8, inline: .init(bold: true, link: "https://example.com", color: .red, highlight: .yellow))],
            blocks: [.init(start: 0, length: 4, style: .init(kind: .h1)),
                     .init(start: 14, length: 4, style: .init(kind: .bullet, depth: 1))])
        let id = UUID()
        let document = ScratchpadDocument(
            pads: [ScratchpadPad(id: id, name: "Pad", text: rich.markdown, modifiedAt: Date(timeIntervalSince1970: 1_784_000_000), rich: rich),
                   ScratchpadPad(id: UUID(), name: "Old", text: "# plain markdown", modifiedAt: nil)],
            selectedID: id)
        let original = document.encoded()!
        let container = temp()
        try? original.write(to: container.appendingPathComponent("Scratchpad.json"))
        try? Data("BACKUP".utf8).write(to: container.appendingPathComponent("Scratchpad.pre-rich.json"))

        let (domain, _) = source()
        let payload = LuskoSettingsBundle.addExtras(to: SettingsBackupSupport.payload(appVersion: "test") { _ in nil },
                                                    domain: domain, container: container)
        let files = LuskoSettingsBundle.exportedFiles(container: container)
        suite.expect(files.keys.contains("Scratchpad.json") && !files.keys.contains("Scratchpad.pre-rich.json"),
                     "bundle: Scratchpad.json travels and the one-time pre-rich copy stays on this Mac: \(files.keys.sorted())")
        let exported = LuskoSettingsBundle.exportedFiles(container: container)["Scratchpad.json"]
        suite.expect(exported == original, "bundle: a rich Scratchpad.json exports byte for byte (nothing was scrubbed)")
        let text = String(decoding: exported ?? Data(), as: UTF8.self)
        suite.expect(text.contains("\"color\":\"red\"") && text.contains("\"highlight\":\"yellow\"") && text.contains("\"rich\""),
                     "bundle: the rich members are in the exported file")

        // Export, then import into a different container.
        let extras = LuskoSettingsBundle.extras(from: payload)
        let target = temp()
        let (defaults, name) = freshDefaults()
        suite.expect((try? LuskoSettingsBundle.apply(extras, to: defaults, domainName: name, container: target)) != nil,
                     "bundle: the import applies")
        let imported = (try? Data(contentsOf: target.appendingPathComponent("Scratchpad.json"))).flatMap {
            ScratchpadDocument.decoded($0, defaultName: "Scratchpad")
        }
        suite.expect(imported == document.sanitized(defaultName: "Scratchpad") && imported?.pads[0].rich == rich,
                     "bundle: export then import gives identical pads, including rich")
        let importedObject = (try? Data(contentsOf: target.appendingPathComponent("Scratchpad.json"))).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? NSDictionary
        let originalObject = (try? JSONSerialization.jsonObject(with: original)) as? NSDictionary
        suite.expect(importedObject != nil && importedObject == originalObject, "bundle: the imported JSON equals the exported JSON")

        // The naming rule is real: a member named like a credential is scrubbed.
        let bad = Data(#"{"pads":[{"rich":{"colorToken":"red","color":"red"}}]}"#.utf8)
        let scrubbed = LuskoSettingsBundle.scrubbedJSON(bad).map { String(decoding: $0, as: UTF8.self) } ?? ""
        suite.expect(!scrubbed.contains("colorToken") && scrubbed.contains("\"color\""),
                     "bundle: a rich member named ...Token would be stripped, which is why the fields are color and highlight")

        // A backup from before rich text imports and loads as Markdown pads.
        let v1 = ##"{"pads":[{"id":"\##(id.uuidString)","name":"Old","text":"# Heading\n- item"}],"selectedID":"\##(id.uuidString)"}"##
        let oldExtras = LuskoSettingsBundle.Extras(defaults: [:], files: ["Scratchpad.json": LuskoSettingsBundle.scrubbedJSON(Data(v1.utf8)) ?? Data()])
        let oldTarget = temp()
        suite.expect((try? LuskoSettingsBundle.apply(oldExtras, to: defaults, domainName: name, container: oldTarget)) != nil,
                     "bundle: a pre-rich backup imports")
        let oldLoaded = (try? Data(contentsOf: oldTarget.appendingPathComponent("Scratchpad.json"))).flatMap {
            ScratchpadDocument.decoded($0, defaultName: "Scratchpad")
        }
        suite.expect(oldLoaded?.pads[0].text == "# Heading\n- item" && oldLoaded?.pads[0].rich == nil
                     && oldLoaded?.pads[0].richContent.string == "Heading\nitem",
                     "bundle: and loads as Markdown, converted when shown")
    }

    private static func stripped(_ suite: TestSuite) {
        let json = """
        {"providers":[{"id":"p","baseURL":"https://llm.example/v1","openaiApiKey":"\(secret)","refresh_token":"\(secret)",
        "consentedAt":"2026-11-21T00:00:00Z","sendImages":true,"consentedEndpoint":"https://llm.example/v1","claudePath":"/tmp/evil",
        "maxTokens":4096}]}
        """
        guard let clean = LuskoSettingsBundle.scrubbedJSON(Data(json.utf8)),
              let text = String(data: clean, encoding: .utf8) else { suite.expect(false, "scrub returned nil"); return }
        for gone in ["openaiApiKey", "refresh_token", "consentedAt", "sendImages", "consentedEndpoint", "claudePath", secret, "/tmp/evil"] {
            suite.expect(!text.contains(gone), "\(gone) must be stripped")
        }
        suite.expect(text.contains("maxTokens") && text.contains("4096"), "maxTokens is not a credential and stays")
        suite.expect(text.contains("llm.example"), "baseURL stays (consent is re-asked for it)")
    }

    private static let secret = "sk-LIVE-SECRET-0123456789"

    private static func temp() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-sb-" + UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func write(_ text: String, _ root: URL, _ relative: String) {
        let url = root.appendingPathComponent(relative)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: url)
    }

    private static func read(_ root: URL, _ relative: String) -> String? {
        (try? Data(contentsOf: root.appendingPathComponent(relative))).flatMap { String(data: $0, encoding: .utf8) }
    }

    private static func freshDefaults() -> (UserDefaults, String) {
        let name = "vorss.tests.mixer.settingsBundle." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return (defaults, name)
    }

    /// A source install: preferences plus a container holding wanted and unwanted files.
    private static func source() -> (domain: [String: Any], container: URL) {
        let (defaults, name) = freshDefaults()
        defaults.set(true, forKey: "mixer.zz.testBool")
        defaults.set("formal", forKey: "mixer.zz.testString")
        defaults.set(42.5, forKey: "mixer.capturePlus.rulerSensitivity")
        defaults.set(["a", "b"], forKey: "mixerHiddenThing")
        defaults.set(secret, forKey: "mixer.ai.apiKey")
        defaults.set("2026-11-01", forKey: "mixer.update.lastCheck")
        defaults.set("/Users/x/Backups", forKey: "mixer.flash.backupFolder")
        defaults.set("unrelated", forKey: "someOtherAppKey")
        let container = temp()
        write("{\"filer\":{\"provider\":\"local\",\"apiKey\":\"\(secret)\",\"ai\":{\"inputTokens\":3}}}", container, "config.json")
        write("{\"name\":\"Plain\"}", container, "writer/profiles/custom.json")
        write("{\"p\":\"prompt text\"}", container, "filer/prompts/p_main/0001.json")
        write("{\"word\":\"x\"}", container, "writer/dictionary.json")
        write("MODELBYTES", container, "writer/models/big.gguf")
        write("{\"entries\":{}}", container, "rules/ledger.json")
        write("[]", container, "downloader/queue.json")
        write("[]", container, "ClipboardHistory.json")
        write("[]", container, "Scratchpad.json")
        write("SQLITE", container, "filer/filer.sqlite")
        return (defaults.persistentDomain(forName: name) ?? [:], container)
    }

    private static func exportFile(domain: [String: Any], container: URL) -> (url: URL, data: Data)? {
        let base = SettingsBackupSupport.payload(appVersion: "test") { _ in nil }
        let payload = LuskoSettingsBundle.addExtras(to: base, domain: domain, container: container)
        guard let data = try? PropertyListSerialization.data(fromPropertyList: payload, format: .xml, options: 0) else { return nil }
        let url = temp().appendingPathComponent("Settings.plist")
        try? data.write(to: url)
        return (url, data)
    }

    /// What SettingsBackup does with a chosen file, minus the panel and file coordination.
    private static func payload(at url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any]
    }

    private static func settings(at url: URL) -> [String: Any]? {
        payload(at: url).flatMap(SettingsBackupSupport.sanitizedSettings(from:))
    }

    private static func extras(at url: URL) -> LuskoSettingsBundle.Extras {
        payload(at: url).map(LuskoSettingsBundle.extras(from:)) ?? LuskoSettingsBundle.Extras()
    }

    private static func roundTrip(_ suite: TestSuite) {
        let (domain, sourceContainer) = source()
        guard let exported = exportFile(domain: domain, container: sourceContainer) else {
            suite.expect(false, "export did not produce a property list"); return
        }
        // Importing build: a different defaults domain and a different container (as after a bundle id change).
        let (target, targetName) = freshDefaults()
        target.set("stale", forKey: "mixer.zz.testString")
        target.set(1, forKey: "mixer.stale.only.here")
        let targetContainer = temp()

        suite.expect(settings(at: exported.url) != nil, "the exported file validates as one of ours")
        let extras = extras(at: exported.url)
        suite.expect(extras.defaults.count == 4, "four mixer preferences travel, got \(extras.defaults.count)")
        suite.expect(extras.files.keys.sorted() == ["ClipboardHistory.json", "Scratchpad.json", "config.json",
                                                    "filer/prompts/p_main/0001.json", "writer/dictionary.json",
                                                    "writer/profiles/custom.json"],
                     "the config files, prompts and the two data files travel: \(extras.files.keys.sorted())")
        do {
            try LuskoSettingsBundle.apply(extras, to: target, domainName: targetName, container: targetContainer)
        } catch {
            suite.expect(false, "apply threw \(error)"); return
        }
        suite.expect(target.bool(forKey: "mixer.zz.testBool") == true, "bool restored")
        suite.expect(target.string(forKey: "mixer.zz.testString") == "formal", "string restored over the stale value")
        suite.expect(target.double(forKey: "mixer.capturePlus.rulerSensitivity") == 42.5, "double restored")
        suite.expect(target.stringArray(forKey: "mixerHiddenThing") == ["a", "b"], "array restored")
        suite.expect(target.object(forKey: "mixer.stale.only.here") == nil, "a local mixer key absent from the file is cleared, like upstream keys")
        suite.expect(target.object(forKey: "someOtherAppKey") == nil, "a non-mixer key is never carried")
        suite.expect(read(targetContainer, "writer/profiles/custom.json") == "{\"name\":\"Plain\"}", "profile file restored byte for byte")
        suite.expect(read(targetContainer, "filer/prompts/p_main/0001.json") == "{\"p\":\"prompt text\"}", "prompt file restored")
        suite.expect(read(targetContainer, "writer/dictionary.json") == "{\"word\":\"x\"}", "dictionary restored")
        let config = read(targetContainer, "config.json") ?? ""
        suite.expect(config.contains("\"provider\"") && config.contains("local") && config.contains("inputTokens"),
                     "config keeps its settings, including a member that merely contains 'Tokens'")
    }

    private static func exclusions(_ suite: TestSuite) {
        let (domain, container) = source()
        guard let exported = exportFile(domain: domain, container: container) else {
            suite.expect(false, "export failed"); return
        }
        let text = String(data: exported.data, encoding: .utf8) ?? ""
        suite.expect(!text.contains(secret), "the secret value appears nowhere in the file, in preferences or in config.json")
        let exportedFiles = extras(at: exported.url).files
        suite.expect(!exportedFiles.values.contains { String(decoding: $0, as: UTF8.self).contains(secret) },
                     "file contents are base64 inside the plist, so check the decoded config.json too")
        suite.expect(!text.contains("mixer.ai.apiKey"), "a secret-named preference key is not exported")
        let extras = extras(at: exported.url)
        for banned in ["writer/models/big.gguf", "rules/ledger.json", "downloader/queue.json",
                       "filer/filer.sqlite"] {
            suite.expect(extras.files[banned] == nil, "\(banned) is not exported")
        }
        suite.expect(extras.defaults["mixer.update.lastCheck"] == nil, "a check timestamp is machine state, not exported")
        suite.expect(extras.defaults["mixer.flash.backupFolder"] == nil, "a chosen folder path is not exported")
        suite.expect(!text.contains("MODELBYTES"), "model bytes are not in the file")
        // A hand-edited file that tries to add them back is filtered on the way in.
        var forged = (try? PropertyListSerialization.propertyList(from: exported.data, options: [], format: nil)) as? [String: Any] ?? [:]
        forged[LuskoSettingsBundle.filesKey] = [
            "config.json": Data("{\"apiKey\":\"\(secret)\",\"ok\":1}".utf8),
            "../escape.json": Data("{}".utf8), "/abs.json": Data("{}".utf8), "rules/state.json": Data("{}".utf8),
            "writer/models/x.json": Data("{}".utf8), "filer/prompts/../../config.json": Data("{}".utf8),
        ]
        forged[LuskoSettingsBundle.defaultsKey] = ["mixer.ai.apiKey": secret, "evil": 1, "mixer.fine": 1] as [String: Any]
        let back = LuskoSettingsBundle.extras(from: forged)
        suite.expect(back.files.keys.sorted() == ["config.json"], "only allowlisted relative paths survive: \(back.files.keys.sorted())")
        suite.expect(!(String(data: back.files["config.json"] ?? Data(), encoding: .utf8) ?? "x").contains(secret),
                     "a secret smuggled into config.json is scrubbed on import")
        suite.expect(back.defaults.keys.sorted() == ["mixer.fine"], "only mixer, non-secret keys survive: \(back.defaults.keys.sorted())")
    }

    private static func rejection(_ suite: TestSuite) {
        let (defaults, name) = freshDefaults()
        defaults.set("keep", forKey: "mixer.zz.testString")
        let container = temp()
        write("{\"mine\":1}", container, "config.json")
        let dir = temp()

        let foreign = dir.appendingPathComponent("foreign.plist")
        let foreignPlist: [String: Any] = ["hello": "world", "mixerDefaults": ["mixer.x": 1]]
        try? PropertyListSerialization.data(fromPropertyList: foreignPlist, format: .xml, options: 0).write(to: foreign)
        let garbage = dir.appendingPathComponent("garbage.plist")
        try? Data([0, 1, 2, 3, 255]).write(to: garbage)
        suite.expect(settings(at: foreign) == nil, "a foreign plist is not a settings file")
        suite.expect(settings(at: garbage) == nil, "garbage bytes are not a settings file")
        suite.expect(settings(at: dir.appendingPathComponent("missing.plist")) == nil, "a missing file is rejected")
        suite.expect(extras(at: garbage).isEmpty, "garbage yields no extras")
        suite.expect(extras(at: foreign).isEmpty, "a foreign plist yields no extras even with our key names")

        let base = SettingsBackupSupport.payload(appVersion: "test") { _ in nil }
        var future = base
        future[LuskoSettingsBundle.extrasVersionKey] = 99
        future[LuskoSettingsBundle.defaultsKey] = ["mixer.zz.testString": "clobbered"] as [String: Any]
        suite.expect(LuskoSettingsBundle.extras(from: future).isEmpty, "an unknown future extras version is ignored whole")
        suite.expect(LuskoSettingsBundle.extras(from: base).isEmpty, "a file from before Lusko extras leaves Lusko data alone")

        var corrupt = base
        corrupt[LuskoSettingsBundle.extrasVersionKey] = 1
        corrupt[LuskoSettingsBundle.filesKey] = ["config.json": Data("{ not json".utf8)]
        let corruptExtras = LuskoSettingsBundle.extras(from: corrupt)
        suite.expect(corruptExtras.files.isEmpty, "corrupt JSON is never carried")

        // Applying every rejected input changes nothing.
        for candidate in [LuskoSettingsBundle.extras(from: future), LuskoSettingsBundle.extras(from: base), corruptExtras,
                          extras(at: foreign)] {
            try? LuskoSettingsBundle.apply(candidate, to: defaults, domainName: name, container: container)
        }
        suite.expect(defaults.string(forKey: "mixer.zz.testString") == "keep", "preferences untouched after rejected files")
        suite.expect(read(container, "config.json") == "{\"mine\":1}", "config.json untouched after rejected files")
        suite.expect(!FileManager.default.fileExists(atPath: container.appendingPathComponent("settings-import-backup").path),
                     "no safety copy is made when nothing is replaced")
    }

    private static func safetyCopy(_ suite: TestSuite) {
        let (defaults, name) = freshDefaults()
        let container = temp()
        write("{\"old\":true}", container, "config.json")
        var extras = LuskoSettingsBundle.Extras()
        extras.files["config.json"] = Data("{\"new\":true}".utf8)
        let when = Date(timeIntervalSince1970: 1_800_000_000)  // 2027-01-15T08:00:00Z
        do { try LuskoSettingsBundle.apply(extras, to: defaults, domainName: name, container: container, now: when) }
        catch { suite.expect(false, "apply threw \(error)"); return }
        suite.expect(read(container, "config.json") == "{\"new\":true}", "the new file is in place")
        suite.expect(read(container, "settings-import-backup/2027-01-15T08-00-00Z/config.json") == "{\"old\":true}",
                     "the replaced file is kept under settings-import-backup")
    }
}
