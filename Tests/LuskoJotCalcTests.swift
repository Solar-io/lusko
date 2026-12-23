// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// JotCalc (`./build.sh --test-suite=lusko-jotcalc`): which files the bundled page can be served, what it may reach with
// live rates on and off, how the sheet copy merges and travels in Lusko's backup, when it goes back into JotCalc, and
// that the committed bundle is the pinned one. Real temporary folders; expected values are written out.

import CryptoKit
import Foundation

enum LuskoJotCalcTests {
    static func run(_ suite: TestSuite) {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("jotcalc-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        files(suite, folder.appendingPathComponent("site"))
        network(suite)
        merge(suite)
        restoreRule(suite)
        mirror(suite, folder.appendingPathComponent("mirror"))
        damagedTimes(suite)
        suite.expect(LuskoJotCalcWeb.liveRatesScript(false).hasPrefix("window.__luskoLiveRates = false;")
                     && LuskoJotCalcWeb.liveRatesScript(true).hasPrefix("window.__luskoLiveRates = true;"),
                     "JotCalc is told which way the rates switch is")
        backup(suite, folder)
        tool(suite)
        bundle(suite)
    }

    private static func sheet(_ id: String, _ content: String, _ updatedAt: Double) -> LuskoJotCalcSheet {
        LuskoJotCalcSheet(["id": id, "name": id, "content": content, "updatedAt": updatedAt] as [String: Any],
                          now: 10_000)!
    }

    private static func words(_ sheets: [LuskoJotCalcSheet]) -> [String] {
        sheets.map { "\($0.id):\($0.content)" }
    }

    private static func files(_ suite: TestSuite, _ site: URL) {
        let manager = FileManager.default
        let root = site.appendingPathComponent("root")
        try? manager.createDirectory(at: root.appendingPathComponent("assets"), withIntermediateDirectories: true)
        for name in ["index.html", "assets/app.js"] { try? Data("x".utf8).write(to: root.appendingPathComponent(name)) }
        try? Data("secret".utf8).write(to: site.appendingPathComponent("secret.txt"))
        try? manager.createSymbolicLink(at: root.appendingPathComponent("out.txt"),
                                        withDestinationURL: site.appendingPathComponent("secret.txt"))
        try? manager.createSymbolicLink(at: root.appendingPathComponent("up"), withDestinationURL: site)
        func served(_ address: String) -> String? {
            LuskoJotCalcWeb.file(for: URL(string: address)!, root: root).map { $0.lastPathComponent }
        }
        suite.expect(served("lusko-jotcalc://app/") == "index.html", "the bare origin is the page")
        suite.expect(served("lusko-jotcalc://app/assets/app.js") == "app.js", "a bundled file is served")
        suite.expect(served("lusko-jotcalc://app/index.html?v=1#a") == "index.html", "query and fragment are ignored")
        for address in ["lusko-jotcalc://app/../secret.txt", "lusko-jotcalc://app/assets/../../secret.txt",
                        "lusko-jotcalc://app/%2e%2e/secret.txt", "lusko-jotcalc://app/..%2fsecret.txt",
                        "lusko-jotcalc://app/assets%2F..%2F..%2Fsecret.txt", "lusko-jotcalc://app/out.txt",
                        "lusko-jotcalc://app/up/secret.txt", "lusko-jotcalc://app/assets", "lusko-jotcalc://app/missing.js",
                        "lusko-jotcalc://other/index.html", "file://app/index.html"] {
            suite.expect(served(address) == nil, "nothing is served for \(address), got \(served(address) ?? "nil")")
        }
        suite.expect(LuskoJotCalcWeb.mimeType(forExtension: "js") == "text/javascript; charset=utf-8",
                     "a module script needs a script type")
    }

    private static func network(_ suite: TestSuite) {
        /// WebKit's reading of the list: the last matching rule decides.
        func reaches(_ address: String, liveRates: Bool) -> Bool {
            let data = Data(LuskoJotCalcWeb.contentRules(liveRates: liveRates).utf8)
            let rules = (try? JSONSerialization.jsonObject(with: data)) as? [[String: [String: String]]] ?? []
            var blocked = false
            for rule in rules {
                guard let filter = rule["trigger"]?["url-filter"],
                      let expression = try? NSRegularExpression(pattern: filter),
                      expression.firstMatch(in: address, range: NSRange(address.startIndex..., in: address)) != nil
                else { continue }
                blocked = rule["action"]?["type"] == "block"
            }
            return !rules.isEmpty && !blocked
        }
        let rates = ["https://api.frankfurter.dev/v1/latest?from=USD",
                     "https://api.coingecko.com/api/v3/simple/price?ids=bitcoin"]
        let others = ["https://example.com/", "http://api.frankfurter.dev/v1/latest", "https://api.frankfurter.dev.evil.test/",
                      "https://apixfrankfurter.dev/", "https://evil.test/https://api.coingecko.com/", "https://coingecko.com/",
                      "wss://api.coingecko.com/", "file:///etc/hosts"]
        for address in rates {
            suite.expect(reaches(address, liveRates: true), "live rates on reaches \(address)")
            suite.expect(!reaches(address, liveRates: false), "live rates off does not reach \(address)")
        }
        for address in others {
            suite.expect(!reaches(address, liveRates: true) && !reaches(address, liveRates: false),
                         "never reachable: \(address)")
        }
        for address in ["lusko-jotcalc://app/index.html", "blob:lusko-jotcalc://app/1234"] {
            suite.expect(reaches(address, liveRates: false), "the page's own files load with rates off: \(address)")
        }
        typealias Web = LuskoJotCalcWeb
        suite.expect(Web.navigation(to: Web.appURL, clicked: false) == .allow, "the bundled page loads")
        suite.expect(Web.navigation(to: URL(string: "https://www.coingecko.com")!, clicked: true) == .openExternally,
                     "a clicked link goes to the browser")
        for (address, clicked) in [("https://example.com", false), ("file:///etc/hosts", true),
                                   ("lusko-jotcalc://elsewhere/", true), ("javascript:alert(1)", true)] {
            suite.expect(Web.navigation(to: URL(string: address)!, clicked: clicked) == .cancel, "refused: \(address)")
        }
    }

    private static func merge(_ suite: TestSuite) {
        let local = [sheet("a", "local a", 100), sheet("b", "local b", 100), sheet("c", "local c", 100)]
        let incoming = [sheet("a", "newer a", 200), sheet("b", "tie b", 100), sheet("c", "older c", 50),
                        sheet("d", "old d", 1), sheet("d", "new d", 2)]
        suite.expect(words(LuskoJotCalcBackup.changes(local: local, incoming: incoming)) == ["a:newer a", "d:new d"],
                     "newer wins, a tie and an older copy keep the local one, a repeated id counts at its newest")
        suite.expect(words(LuskoJotCalcBackup.merged(local: local, incoming: incoming))
                        == ["a:newer a", "b:local b", "c:local c", "d:new d"], "the merge keeps every id once")
        suite.expect(sheet("f", "", 99_999).updatedAt == 10_000, "a saved time in the future counts as now")
        for broken: [String: Any] in [["id": "", "name": "n", "content": "", "updatedAt": 1.0],
                                      ["id": "x", "content": "", "updatedAt": 1.0],
                                      ["id": "x", "name": "n", "content": "", "updatedAt": "1"]] {
            suite.expect(LuskoJotCalcSheet(broken, now: 10) == nil, "not a sheet: \(broken)")
        }
    }

    private static func restoreRule(_ suite: TestSuite) {
        let kept = [sheet("kept", "1+1", 100)]
        let mirror = [sheet("kept", "1+1", 100), sheet("deleted", "2+2", 500)]
        suite.expect(LuskoJotCalcBackup.restorePlan(database: kept, mirror: mirror, pending: []).isEmpty,
                     "a normal launch loads nothing from the copy, so a deleted sheet stays deleted")
        suite.expect(words(LuskoJotCalcBackup.restorePlan(database: [], mirror: mirror, pending: []))
                        == ["kept:1+1", "deleted:2+2"], "an empty database takes the copy back")
        suite.expect(words(LuskoJotCalcBackup.restorePlan(database: kept, mirror: mirror,
                                                          pending: [sheet("imported", "3", 5)])) == ["imported:3"],
                     "after an import only the imported sheets go in")
    }

    private static func mirror(_ suite: TestSuite, _ container: URL) {
        let rows = #"[{"id":"a","name":"Trip","content":"2+2","updatedAt":1700000000000,"favorite":true,"folder":"Unsorted"}]"#
        suite.expect(LuskoJotCalcBackup.writeMirror(rows: rows, container: container), "the copy is written")
        let url = container.appendingPathComponent("jotcalc/sheets.json")
        let file = (try? JSONSerialization.jsonObject(with: Data(contentsOf: url))) as? [String: Any]
        suite.expect(file?["app"] as? String == "jotcalc" && file?["kind"] as? String == "backup"
                        && file?["version"] as? Int == 1, "the copy is a JotCalc backup file")
        let row = (file?["sheets"] as? [[String: Any]])?.first
        suite.expect(row?["content"] as? String == "2+2" && row?["favorite"] as? Bool == true
                        && row?["folder"] as? String == "Unsorted" && row?["updatedAt"] as? Int == 1_700_000_000_000,
                     "every field is kept: \(row ?? [:])")
        suite.expect(!LuskoJotCalcBackup.writeMirror(rows: "not json", container: container), "a bad message is refused")
        suite.expect(words(LuskoJotCalcBackup.read("jotcalc/sheets.json", container: container)) == ["a:2+2"],
                     "and leaves the copy as it was")
        let blocked = container.appendingPathComponent("blocked")
        try? Data().write(to: blocked)
        suite.expect(!LuskoJotCalcBackup.writeMirror(rows: rows, container: blocked), "a write that fails says so")
    }

    /// A backup edited or damaged by hand: a finite time no integer can hold.
    private static func damagedTimes(_ suite: TestSuite) {
        let rows = ["-1e300", "-1", "1e300", "1700000000000"].enumerated().map {
            #"{"id":"s\#($0.offset)","name":"n","content":"c","updatedAt":\#($0.element),"favorite":true,"folder":"Work","extra":1}"#
        }
        let file = Data(#"{"app":"jotcalc","kind":"backup","version":1,"sheets":[\#(rows.joined(separator: ","))]}"#.utf8)
        for (door, data) in [("export", LuskoJotCalcBackup.portable(file)),
                             ("import", LuskoJotCalcBackup.restoredMirror(file, nil))] {
            let written = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
            let sheets = written?["sheets"] as? [[String: Any]] ?? []
            let times = sheets.map { ($0["updatedAt"] as? NSNumber)?.int64Value ?? -99 }
            suite.expect(times.count == 4 && times[0] == 0 && times[1] == 0 && times[3] == 1_700_000_000_000,
                         "\(door): every sheet is kept, with a time before 1970 counted as 1970: \(times)")
            suite.expect(times.count == 4 && times[2] > 1_700_000_000_000 && times[2] < 10_000_000_000_000,
                         "\(door): a time in the far future counts as now: \(times)")
            suite.expect(sheets.first.map { $0.keys.sorted() } == ["content", "favorite", "folder", "id", "name", "updatedAt"],
                         "\(door): the six fields of a sheet, and nothing else that was in the file")
            suite.expect(sheets.first?["folder"] as? String == "Work" && sheets.first?["favorite"] as? Bool == true,
                         "\(door): the folder and the star are kept")
        }
    }

    private static func backup(_ suite: TestSuite, _ folder: URL) {
        let manager = FileManager.default
        let old = folder.appendingPathComponent("old-mac")
        let new = folder.appendingPathComponent("new-mac")
        try? LuskoJotCalcBackup.write([sheet("a", "from backup", 200), sheet("b", "backup b", 100)],
                                      to: "jotcalc/sheets.json", container: old)
        try? LuskoJotCalcBackup.write([sheet("a", "older here", 100), sheet("c", "only here", 100)],
                                      to: "jotcalc/sheets.json", container: new)
        let exported = LuskoSettingsBundle.exportedFiles(container: old)
        suite.expect(exported.keys.sorted() == ["jotcalc/sheets.json"], "Lusko's backup carries the sheets: \(exported.keys)")
        let payload: [String: Any] = [LuskoSettingsBundle.extrasVersionKey: 2, LuskoSettingsBundle.filesKey: exported]
        let extras = LuskoSettingsBundle.extras(from: payload)
        let name = "vorss.tests.jotcalc.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        do {
            try LuskoSettingsBundle.apply(extras, to: defaults, domainName: nil, container: new)
        } catch {
            suite.expect(false, "the import failed: \(error)")
        }
        let mirror = LuskoJotCalcBackup.read("jotcalc/sheets.json", container: new)
        suite.expect(words(mirror).sorted() == ["a:from backup", "b:backup b", "c:only here"],
                     "the import merges the copy by JotCalc's rule: \(words(mirror))")
        let pending = LuskoJotCalcBackup.read("jotcalc/restore-pending.json", container: new)
        suite.expect(words(pending) == ["a:from backup", "b:backup b"], "the backup's sheets wait for JotCalc: \(words(pending))")
        let plan = LuskoJotCalcBackup.restorePlan(database: [sheet("a", "edited since", 900), sheet("c", "only here", 100)],
                                                  mirror: mirror, pending: pending)
        suite.expect(words(plan) == ["b:backup b"], "a sheet edited since the backup is not overwritten: \(words(plan))")
        LuskoJotCalcBackup.clearPending(container: new)
        suite.expect(!manager.fileExists(atPath: new.appendingPathComponent("jotcalc/restore-pending.json").path),
                     "a restore happens once")
        try? manager.createDirectory(at: old.appendingPathComponent("jotcalc"), withIntermediateDirectories: true)
        try? Data(#"{"app":"other"}"#.utf8).write(to: old.appendingPathComponent("jotcalc/sheets.json"))
        suite.expect(LuskoSettingsBundle.exportedFiles(container: old).isEmpty, "a file that is not sheets does not travel")
    }

    private static func tool(_ suite: TestSuite) {
        let name = "vorss.tests.jotcalc.tool.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        suite.expect(LuskoJotCalcDefaults.liveRates(defaults), "live rates start on")
        defaults.set(false, forKey: "mixer.jotCalc.liveRates")
        suite.expect(!LuskoJotCalcDefaults.liveRates(defaults), "and can be turned off")
        suite.expect(SettingsBackupSupport.exportKeys().contains("mixer.jotCalc.liveRates"), "the switch travels with a backup")
        suite.expect(!LuskoJotCalcFeature.descriptor.availableByDefault, "added by choice, like the other tools")
        suite.expect(LuskoNavCatalog.item(forID: "jotCalc") != nil && LuskoAppWindowRules.rule(for: "jotCalc") != nil,
                     "it is an app with its own window")
        for language: AppLanguage in [.enUS, .de] {
            let words = LuskoJotCalcStrings(language: language)
            for host in LuskoJotCalcWeb.rateHosts {
                suite.expect(words.ratesOn.contains(host), "the settings page names \(host) (\(language))")
            }
        }
    }

    private static func bundle(_ suite: TestSuite) {
        func read(_ path: String) -> Data { (try? Data(contentsOf: URL(fileURLWithPath: path))) ?? Data() }
        func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
        let pin = String(decoding: read("Vendor/jotcalc/PIN"), as: UTF8.self)
        let sums = read("Vendor/jotcalc/CHECKSUMS")
        suite.expect(pin.contains("commit=272a0b105f471aeda64cdf9c250608cafa914be0") && pin.contains("version=1.5.8"),
                     "the pinned JotCalc")
        suite.expect(pin.contains("checksums_sha256=\(digest(sums))"), "PIN names these checksums")
        let listed = String(decoding: sums, as: UTF8.self).split(separator: "\n").map {
            $0.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true).map(String.init)
        }
        suite.expect(listed.count > 20, "the bundle is listed: \(listed.count) files")
        for entry in listed where entry.count == 2 {
            let path = entry[1].trimmingCharacters(in: .whitespaces)
            suite.expect(digest(read("Resources/JotCalc/\(path)")) == entry[0], "Resources/JotCalc/\(path) is as vendored")
        }
        let present = (FileManager.default.enumerator(atPath: "Resources/JotCalc")?.allObjects as? [String] ?? []).filter {
            var folder: ObjCBool = false
            return FileManager.default.fileExists(atPath: "Resources/JotCalc/\($0)", isDirectory: &folder) && !folder.boolValue
        }
        suite.expect(present.count == listed.count, "nothing beside the vendored files: \(present.count) of \(listed.count)")
        // The owner's own name, spelled in pieces so this file does not carry it.
        let name = "gall" + "ant"
        for root in ["Resources/JotCalc", "Vendor/jotcalc"] {
            let all = FileManager.default.enumerator(atPath: root)?.allObjects as? [String] ?? []
            let named = all.filter { String(decoding: read("\(root)/\($0)"), as: UTF8.self).lowercased().contains(name) }
            suite.expect(!all.isEmpty && named.isEmpty, "no personal name under \(root): \(named)")
        }
        for file in ["Resources/JotCalc/LICENSE.txt", "Resources/JotCalc/NOTICE.txt", "Vendor/jotcalc/source/LICENSE",
                     "Vendor/jotcalc/source/package.json", "Resources/JotCalc/licenses/IBM-Plex-OFL.txt"] {
            suite.expect(!read(file).isEmpty, "\(file) ships")
        }
    }
}
