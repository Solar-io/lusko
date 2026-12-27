// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Self-support: why a failure happened, the app log, and the reset to a clean start. Everything runs in a
// temporary folder with an in-memory preferences domain; the "Trash" is a folder there. Expected values
// are written out by hand. Run with `./build.sh --test-suite=lusko-selfsupport`.

import Foundation

private final class MemoryDefaults: LuskoDefaultsStoring {
    var domains: [String: [String: Any]] = [:]
    func persistentDomain(forName domainName: String) -> [String: Any]? { domains[domainName] }
    func setPersistentDomain(_ domain: [String: Any], forName domainName: String) { domains[domainName] = domain }
}

enum LuskoSelfSupportTests {
    /// The welcome page follows the chosen language: in no other language is a row's sentence the English one.
    private static func welcomeLanguages(_ suite: TestSuite) {
        let english = LuskoWelcome.highlights(.enUS)
        let still = AppLanguage.allCases.filter { language in
            language != .enUS && zip(LuskoWelcome.highlights(language), english).contains { row, source in
                row.text == source.text || row.text.contains("Add it two steps") || (row.id == "noticed" && row.title == source.title)
            }
        }
        suite.expect(still.isEmpty, "welcome: these languages still read English: \(still.map(\.rawValue))")
        let french = LuskoWelcome.highlights(.fr)
        suite.expect(french.map(\.title) == ["Filer", "Lusko a remarqué"]
                        && french[0].text.hasPrefix("Trie et renomme les fichiers")
                        && french[1].text.hasSuffix("sous Fonctions dans les Réglages."),
                     "welcome: French rows are French")
    }

    static func run(_ suite: TestSuite) {
        setAsideIsSaid(suite)
        otherLogs(suite)
        suite.run("SelfSupport.testRepeatedFailureIsWrittenOnce") { repeats(suite) }
        suite.run("SelfSupport.testFilerLinesLeaveNamesAndProviderTextOut") { filerLines(suite) }
        // JotCalc's sheets live in its web data, under WebKit/<bundle id>, which a reset moves to the Trash.
        suite.expect(LuskoReset.dataPaths(bundleID: "x").contains("WebKit/x")
                        && LuskoStrings.resetConfirmBody.contains("with your JotCalc sheets, go to the Trash"),
                     "reset: the warning says JotCalc sheets go to the Trash")
        suite.expect(LuskoWelcome.highlights.map(\.title) == ["Filer", "Lusko noticed"],
                     "welcome: Filer and Lusko noticed are named on the first screen")
        welcomeLanguages(suite)
        suite.run("SelfSupport.testFailureSaysWhatToDo") { reasons(suite) }
        suite.run("SelfSupport.testBadBackupFilesAreTold") { backupFiles(suite) }
        suite.run("SelfSupport.testRestoreReportsItsError") { restoreError(suite) }
        suite.run("SelfSupport.testLogScrubsAndStaysSmall") { appLog(suite) }
        suite.run("SelfSupport.testResetGivesACleanStart") { reset(suite) }
        suite.run("SelfSupport.testResetLeavesEverythingWhenItCannot") { resetRefused(suite) }
        suite.run("SelfSupport.testStaleOrMissingRequestResetsNothing") { resetStale(suite) }
        suite.run("SelfSupport.testRequestIsWithdrawnWhenTheAppDoesNotQuit") { notRelaunched(suite) }
        suite.run("SelfSupport.testMountedDriveBlocksReset") { drives(suite) }
    }

    private static let id = "cloud.noet.lusko.test"
    private static let now = Date(timeIntervalSince1970: 1_790_000_000)

    private static func temporary(_ body: (URL) -> Void) {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("lusko-selfsupport-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
            try? FileManager.default.removeItem(at: root)
        }
        body(root)
    }

    private static func write(_ text: String, _ url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: url)
    }

    private static func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

    private static func cocoa(_ code: Int) -> NSError { NSError(domain: NSCocoaErrorDomain, code: code) }

    private static func reasons(_ suite: TestSuite) {
        let cases: [(NSError, String)] = [
            (cocoa(NSFileWriteOutOfSpaceError), LuskoStrings.adviceDiskFull),
            (cocoa(NSFileWriteVolumeReadOnlyError), LuskoStrings.adviceReadOnly),
            (cocoa(NSFileWriteNoPermissionError), LuskoStrings.advicePermission),
            (cocoa(NSFileNoSuchFileError), LuskoStrings.adviceMissing),
            (NSError(domain: NSPOSIXErrorDomain, code: 28), LuskoStrings.adviceDiskFull),
            (NSError(domain: "other", code: 1), LuskoStrings.adviceOther),
        ]
        for (error, advice) in cases {
            suite.expect(LuskoFailureReason.advice(for: error) == advice, "\(error.domain) \(error.code): \(advice)")
            suite.expect(LuskoFailureReason.describe(error) == "\(error.localizedDescription) \(advice)",
                         "the system's reason comes before the advice")
        }
        // A real write into a folder that cannot be written to.
        temporary { root in
            try? FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
            do {
                try LuskoNightlyBackupSupport.write(Data("x".utf8), named: "a.plist", in: root, keep: 1)
                suite.expect(false, "writing into a read-only folder must fail")
            } catch {
                suite.expect(LuskoFailureReason.advice(for: error) == LuskoStrings.advicePermission,
                             "a real refused write asks about permissions: \(error)")
            }
        }
    }

    private static func backupFiles(_ suite: TestSuite) {
        func failure(_ data: Data) -> LuskoBackupFileFailure? {
            if case .failure(let failure) = LuskoBackupFileFailure.payload(from: data) { return failure }
            return nil
        }
        func plist(_ value: [String: Any]) -> Data {
            (try? PropertyListSerialization.data(fromPropertyList: value, format: .xml, options: 0)) ?? Data()
        }
        suite.expect(failure(Data("not a plist {{".utf8)) == .notABackup, "garbage is not a backup")
        suite.expect(failure(plist(["some": "thing"])) == .notABackup, "another app's plist is not a backup")
        suite.expect(failure(plist(["vorssaintBackupVersion": 99, "settings": [String: Any]()])) == .newerVersion,
                     "a newer format says so")
        suite.expect(failure(plist(["vorssaintBackupVersion": 1])) == .notABackup, "no settings: damaged")
        suite.expect(failure(plist(["vorssaintBackupVersion": 1, "settings": [String: Any]()])) == nil,
                     "a backup is accepted")
    }

    private static func restoreError(_ suite: TestSuite) {
        temporary { root in
            // The container is a file, so no file can be restored into it.
            let container = root.appendingPathComponent("container")
            write("in the way", container)
            var extras = LuskoSettingsBundle.Extras()
            extras.files["config.json"] = Data("{}".utf8)
            let name = "com.vorssaint.tests.selfsupport"
            let defaults = UserDefaults(suiteName: name)!
            defaults.removePersistentDomain(forName: name)
            defaults.set(true, forKey: DefaultsKey.autoQuitEnabled)
            let error = SettingsBackupSupport.restoreError(
                settings: [DefaultsKey.autoQuitEnabled: false], mixer: extras,
                into: defaults, domainName: name, container: container)
            suite.expect(error != nil, "a restore that cannot write reports why")
            suite.expect(defaults.bool(forKey: DefaultsKey.autoQuitEnabled), "and changes no preference")
            defaults.removePersistentDomain(forName: name)
        }
    }

    private static func appLog(_ suite: TestSuite) {
        temporary { root in
            let log = LuskoAppLog(url: root.appendingPathComponent("logs/App.log"), limit: 400)
            log.add("backup", "Failed at /Users/someone/x\nfor a@example.com", at: now)
            suite.expect(log.text == "2026-09-21T14:13:20Z [backup] Failed at /Users/~/x for <email>\n",
                         "one scrubbed line: \(log.text)")
            for index in 1...20 { log.add("app", "line \(index)", at: now) }
            let lines = log.text.split(separator: "\n")
            suite.expect(log.text.utf8.count <= 400, "the log stays under its limit")
            suite.expect(lines.last == "2026-09-21T14:13:20Z [app] line 20", "the newest line is kept")
            suite.expect(lines.allSatisfy { $0.hasPrefix("2026-") }, "only whole lines are kept")
        }
    }

    /// A used install: data in every place, plus one owed system restore.
    private static func seed(_ library: URL, _ defaults: MemoryDefaults) {
        for path in ["Application Support/\(id)/config.json", "Application Support/\(id)/MouseAccelerationRecovery.json",
                     "Application Support/\(id)/share-shield/journal.json", "Caches/\(id)/c", "WebKit/\(id)/w",
                     "HTTPStorages/\(id)/h", "HTTPStorages/\(id).binarycookies",
                     "Saved Application State/\(id).savedState/s", "Application Support/Lusko Backups/old.plist"] {
            write(path, library.appendingPathComponent(path))
        }
        defaults.domains[id] = ["mixer.zz.setting": "custom", DefaultsKey.autoQuitEnabled: true,
                                DefaultsKey.hasOnboarded: true, DefaultsKey.sleepDisabledFlag: true,
                                "mixer.backup.retention": 60]
    }

    private static func perform(_ library: URL, _ defaults: MemoryDefaults, at date: Date,
                                trash: (URL) throws -> Void) -> Bool {
        LuskoReset.performIfPending(bundleID: id, library: library, defaults: defaults,
                                    mouseJournal: "MouseAccelerationRecovery.json", now: date,
                                    trash: trash, log: { _ in })
    }

    private static func repeats(_ suite: TestSuite) {
        temporary { root in
            let log = LuskoAppLog(url: root.appendingPathComponent("App.log"))
            log.addOnce("audio", "tap failed", at: now)
            log.addOnce("audio", "tap failed", at: now.addingTimeInterval(599))
            log.addOnce("fans", "tap failed", at: now.addingTimeInterval(599))
            log.addOnce("audio", "tap failed", at: now.addingTimeInterval(600))
            suite.expect(log.text == "2026-09-21T14:13:20Z [audio] tap failed\n2026-09-21T14:23:19Z [fans] tap failed\n"
                            + "2026-09-21T14:23:20Z [audio] tap failed\n", "a repeat is dropped for ten minutes: \(log.text)")
        }
    }

    private static func filerLines(_ suite: TestSuite) {
        let answered = LuskoAIStrings.message(for: .http(status: 500, body: "PRIVATE BODY"))
        let cut = FilerLog.withoutProviderText("Waiting: \(answered)")
        suite.expect(cut == "Waiting: The provider answered 500", "the provider's text is left out: \(cut)")
        let limit = FilerLog.withoutProviderText(LuskoAIStrings.message(for: .usageLimit("PRIVATE ACCOUNT")))
        suite.expect(limit == "Usage limit reached", "also for a usage limit: \(limit)")
        suite.expect(FilerLog.withoutProviderText("AI is off: turn it on.") == "AI is off: turn it on.", "other reasons are whole")
        let named = FilerLog.withoutNames("Check /a/out/tax 2026.pdf and /a/in/scan.pdf, then tax 2026.pdf.",
                                          paths: ["/a/in/scan.pdf", "/a/out/tax 2026.pdf"], names: ["scan.pdf"])
        suite.expect(named == "Check <file> and <file>, then <file>.", "file names are replaced: \(named)")
        let system = FilerLog.scrubbed("A watched folder: „Scheidung“ “Divorce” cannot read budget.numbers at /Users/me/Private, Stuff: old (error 13).")
        suite.expect(system == "A watched folder: <name> <name> cannot read <file> at <path>", "names and paths are dropped: \(system)")
        suite.expect(FilerLog.apply(FilerApplyResult(runID: 1, moved: [1])) == nil, "nothing to say when all moved")
    }

    private static func otherLogs(_ suite: TestSuite) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tail-\(UUID().uuidString).log")
        defer { try? FileManager.default.removeItem(at: url) }
        try? Data("old\nmount failed for someone@example.com\nlast\n".utf8).write(to: url)
        let tail = LuskoAppLog.tail(of: url, lines: 2) ?? ""
        suite.expect(tail.hasSuffix("last") && !tail.contains("old") && !tail.contains("someone@example.com")
                        && LuskoAppLog.tail(of: url.appendingPathExtension("missing")) == nil,
                     "log: another log's last lines are included, scrubbed")
    }

    private final class Said: @unchecked Sendable { var lines: [String] = [] }

    private static func setAsideIsSaid(_ suite: TestSuite) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("aside-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let queue = root.appendingPathComponent("queue.json"), shares = root.appendingPathComponent("shares.json")
        try? Data("{broken".utf8).write(to: queue)
        try? Data("{broken".utf8).write(to: shares)
        let said = Said()
        _ = LuskoDLFileStore(path: queue.path, notice: { said.lines.append($0) }).load()
        _ = LuskoShareLedger(path: shares.path, notice: { said.lines.append($0) }).records()
        suite.expect(said.lines.count == 2 && said.lines[0].hasPrefix("The download list could not be read. It was set aside")
                        && said.lines[1].hasPrefix("The list of shared links could not be read. It was set aside"),
                     "unreadable: the download list and the share list say they were set aside")
    }

    private static func reset(_ suite: TestSuite) {
        temporary { root in
            let library = root.appendingPathComponent("Library"), bin = root.appendingPathComponent("Trash")
            try? FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            let defaults = MemoryDefaults()
            seed(library, defaults)
            var moved = 0
            LuskoReset.request(bundleID: id, defaults: defaults, now: now)
            let done = perform(library, defaults, at: now.addingTimeInterval(3)) { url in
                moved += 1
                try FileManager.default.moveItem(at: url, to: bin.appendingPathComponent("\(moved)"))
            }
            suite.expect(done, "a fresh request resets")
            suite.expect(moved == 6, "all six places go to the Trash, got \(moved)")
            suite.expect(read(bin.appendingPathComponent("1/config.json")) == "Application Support/\(id)/config.json",
                         "the data can be recovered from the Trash")
            let support = library.appendingPathComponent("Application Support/\(id)")
            let left = (try? FileManager.default.subpathsOfDirectory(atPath: support.path))?.sorted()
            suite.expect(left == ["MouseAccelerationRecovery.json", "share-shield", "share-shield/journal.json"],
                         "only the recovery journals are left: \(left ?? [])")
            suite.expect(read(library.appendingPathComponent("Application Support/Lusko Backups/old.plist")) != nil,
                         "backups are not touched")
            let domain = defaults.domains[id] ?? [:]
            suite.expect(Set(domain.keys) == [DefaultsKey.sleepDisabledFlag, "mixer.backup.retention",
                                              "mixer.backup.lastAttempt", "lusko.migration.keychainDone"],
                         "settings are gone, owed restores and backup retention stay: \(domain.keys.sorted())")

            // The next launch must not bring an old Mixer install's data back.
            defaults.domains["cloud.noet.mixer.test"] = ["mixer.zz.setting": "old"]
            suite.expect(!LuskoMigration.migrateDefaults(legacyID: "cloud.noet.mixer.test", currentID: id,
                                                         defaults: defaults),
                         "old preferences are not imported after a reset")
            suite.expect(!perform(library, defaults, at: now.addingTimeInterval(4)) { _ in moved += 1 },
                         "the request is used once")
            suite.expect(moved == 6, "nothing more is moved")
        }
    }

    private static func resetRefused(_ suite: TestSuite) {
        temporary { root in
            let library = root.appendingPathComponent("Library")
            let defaults = MemoryDefaults()
            seed(library, defaults)
            LuskoReset.request(bundleID: id, defaults: defaults, now: now)
            var attempts = 0
            let done = perform(library, defaults, at: now) { _ in
                attempts += 1
                throw cocoa(NSFileWriteNoPermissionError)
            }
            suite.expect(!done && attempts == 1, "the support folder comes first and its failure stops the reset")
            suite.expect(defaults.domains[id]?["mixer.zz.setting"] as? String == "custom", "settings are kept")
            suite.expect(defaults.domains[id]?[LuskoReset.pendingKey] == nil, "it is not retried at every launch")
            suite.expect((defaults.domains[id]?[LuskoReset.failureKey] as? String)?
                .hasSuffix(LuskoStrings.advicePermission) == true, "Settings can say why")
        }
    }

    private static func resetStale(_ suite: TestSuite) {
        temporary { root in
            let library = root.appendingPathComponent("Library")
            let defaults = MemoryDefaults()
            seed(library, defaults)
            var attempts = 0
            suite.expect(!perform(library, defaults, at: now) { _ in attempts += 1 }, "no request, no reset")
            LuskoReset.request(bundleID: id, defaults: defaults, now: now)
            suite.expect(!perform(library, defaults, at: now.addingTimeInterval(3600)) { _ in attempts += 1 },
                         "a request from a quit that never happened is dropped")
            suite.expect(attempts == 0 && defaults.domains[id]?["mixer.zz.setting"] as? String == "custom"
                         && defaults.domains[id]?[LuskoReset.pendingKey] == nil, "nothing is touched")
        }
    }

    private static func notRelaunched(_ suite: TestSuite) {
        temporary { root in
            let library = root.appendingPathComponent("Library")
            let defaults = MemoryDefaults()
            seed(library, defaults)
            var pendingDuringRelaunch = false
            LuskoReset.request(bundleID: id, defaults: defaults) {
                pendingDuringRelaunch = defaults.domains[id]?[LuskoReset.pendingKey] != nil
            }
            suite.expect(pendingDuringRelaunch, "the request is there for the next process to find")
            suite.expect(defaults.domains[id]?[LuskoReset.pendingKey] == nil, "a relaunch that returns withdraws it")
            var attempts = 0
            suite.expect(!perform(library, defaults, at: Date()) { _ in attempts += 1 } && attempts == 0,
                         "a launch right afterwards resets nothing")
            suite.expect(defaults.domains[id]?["mixer.zz.setting"] as? String == "custom", "settings are kept")
        }
    }

    private static func drives(_ suite: TestSuite) {
        temporary { support in
            suite.expect(!LuskoReset.hasMountedDrives(support: support, mountTable: ["/Volumes/x"]), "no drives")
            var state = LuskoCloudStateFile()
            state.mounts = [LuskoCloudMountRecord(accountID: "a", port: 1, serveID: "s",
                                                  mountPoint: "/tmp/cloud/a", mountedAt: "2026")]
            write(String(decoding: (try? JSONEncoder().encode(state)) ?? Data(), as: UTF8.self),
                  support.appendingPathComponent("cloud/state.json"))
            suite.expect(LuskoReset.hasMountedDrives(support: support, mountTable: ["/tmp/cloud/a"]), "mounted")
            suite.expect(!LuskoReset.hasMountedDrives(support: support, mountTable: ["/"]), "recorded, not mounted")
        }
    }
}
