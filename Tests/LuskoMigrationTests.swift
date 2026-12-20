// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The one-time Lusko -> Lusko data migration (docs/lusko/BRANDING.md §9). Real temporary
// directories and a real clonefile(2); the Keychain and the preferences domains are in-memory
// fakes behind the migration's own protocols, because a test must never touch the user's login
// keychain or their real `cloud.noet.mixer` preferences.

import Foundation
import Darwin

private final class FakeDefaults: LuskoDefaultsStoring {
    var domains: [String: [String: Any]] = [:]
    func persistentDomain(forName domainName: String) -> [String: Any]? { domains[domainName] }
    func setPersistentDomain(_ domain: [String: Any], forName domainName: String) { domains[domainName] = domain }
}

private final class FakeKeychain: LuskoKeychainMigrating {
    struct Row { var data: Data; var label: String? }
    var items: [String: [String: Row]] = [:]      // service -> account -> row
    var failReads = false
    var readCount = 0
    func accounts(service: String) throws -> [String] { (items[service] ?? [:]).keys.sorted() }
    func exists(service: String, account: String) throws -> Bool { items[service]?[account] != nil }
    func read(service: String, account: String) throws -> (data: Data, label: String?)? {
        readCount += 1
        if failReads { throw LuskoMigrationKeychainError(status: errSecAuthFailed) }
        guard let row = items[service]?[account] else { return nil }
        return (row.data, row.label)
    }
    func add(service: String, account: String, label: String?, data: Data) throws {
        items[service, default: [:]][account] = Row(data: data, label: label)
    }
}

private struct CopyBoom: Error {}

enum LuskoMigrationTests {
    static func run(_ suite: TestSuite) {
        suite.run("LuskoMigration.testLegacyIdsFollowTheCurrentOne") { legacyIDs(suite) }
        suite.run("LuskoMigration.testCopiesTheSupportFolderWhenOnlyTheOldOneExists") { copiesSupport(suite) }
        suite.run("LuskoMigration.testNoOpWhenTheNewFolderExists") { noOpWhenNewExists(suite) }
        suite.run("LuskoMigration.testNoOpWhenThereIsNothingToMigrate") { noOpWhenNoOld(suite) }
        suite.run("LuskoMigration.testTheOldFolderIsLeftUntouchedAndASecondRunChangesNothing") { oldUntouchedAndIdempotent(suite) }
        suite.run("LuskoMigration.testAFailedCopyDoesNotThrowAndLeavesNoFolderBehind") { failedCopyIsFailOpen(suite) }
        suite.run("LuskoMigration.testASocketInTheOldFolderDoesNotBlockTheCopy") { socketIsSkipped(suite) }
        suite.run("LuskoMigration.testAStaleStagingFolderIsReplaced") { staleStaging(suite) }
        suite.run("LuskoMigration.testDevIdsMigrateOnlyDevData") { devIDs(suite) }
        suite.run("LuskoMigration.testPreferencesAreImportedOnlyIntoAnEmptyDomain") { defaultsImport(suite) }
        suite.run("LuskoMigration.testKeychainItemsAreCarriedOnceAndNotOverwritten") { keychainCarry(suite) }
        suite.run("LuskoMigration.testADeniedKeychainReadDoesNotThrowAndTheRestStillMigrates") { keychainDenied(suite) }
        suite.run("LuskoMigration.testNotARunOfTheLuskoBundleIsLeftAlone") { foreignBundle(suite) }
        suite.run("LuskoMigration.testAShellRunLeavesTheKeychainForTheNextLaunch") { shellRunSkipsKeychain(suite) }
    }

    // MARK: Helpers

    private static func makeRoot() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lm-\(UUID().uuidString.prefix(8))")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func write(_ text: String, to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: url)
    }

    private static func read(_ url: URL) -> String? {
        (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) }
    }

    private static func seedOld(_ root: URL, id: String = "cloud.noet.mixer") {
        let old = root.appendingPathComponent(id)
        write("{\"theme\":\"warm\"}", to: old.appendingPathComponent("config.json"))
        write("model-bytes", to: old.appendingPathComponent("writer/models/m.gguf"))
        write("clip", to: old.appendingPathComponent("clip/store.sqlite"))
    }

    private static func migrate(_ root: URL, id: String = "cloud.noet.lusko",
                                defaults: FakeDefaults = FakeDefaults(), keychain: FakeKeychain = FakeKeychain(),
                                copy: ((URL, URL) throws -> Void)? = nil) -> LuskoMigration.Report {
        if let copy {
            return LuskoMigration.migrate(currentID: id, supportRoot: root, defaults: defaults, keychain: keychain, copyTree: copy)
        }
        return LuskoMigration.migrate(currentID: id, supportRoot: root, defaults: defaults, keychain: keychain)
    }

    private static func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    // MARK: Tests

    private static func shellRunSkipsKeychain(_ suite: TestSuite) {
        suite.expect(LuskoMigration.isShellRun(["/Applications/Lusko.app/Contents/MacOS/Lusko", "--processes-dump"]), "a --flag is a shell run")
        suite.expect(!LuskoMigration.isShellRun(["/Applications/Lusko.app/Contents/MacOS/Lusko"]), "a plain launch is not")
        suite.expect(!LuskoMigration.isShellRun(["--processes-dump"]), "the executable path itself is never read as a flag")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-shellrun-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let keychain = FakeKeychain()
        keychain.items["cloud.noet.mixer.ai"] = ["anthropic": .init(data: Data("sk-old".utf8), label: "Mixer key")]
        let defaults = FakeDefaults()
        let skipped = LuskoMigration.migrate(currentID: "cloud.noet.lusko", supportRoot: root, defaults: defaults,
                                             keychain: keychain, includeKeychain: false)
        suite.expect(keychain.readCount == 0 && keychain.items["cloud.noet.lusko.ai"] == nil && skipped.keychainItemsCopied == 0,
                     "a shell run reads nothing from the keychain")
        let later = LuskoMigration.migrate(currentID: "cloud.noet.lusko", supportRoot: root, defaults: defaults, keychain: keychain)
        suite.expect(later.keychainItemsCopied == 1 && keychain.items["cloud.noet.lusko.ai"]?["anthropic"] != nil,
                     "the next normal launch still copies the item")
    }

    private static func legacyIDs(_ suite: TestSuite) {
        suite.expect(LuskoMigration.legacyBundleID(for: "cloud.noet.lusko") == "cloud.noet.mixer", "release id maps back")
        suite.expect(LuskoMigration.legacyBundleID(for: "cloud.noet.lusko.dev") == "cloud.noet.mixer.dev", "developer id maps back")
        suite.expect(LuskoMigration.legacyBundleID(for: "cloud.noet.lusko.filerproof.dev") == "cloud.noet.mixer.filerproof.dev", "a suffixed id maps back")
        suite.expect(LuskoMigration.legacyBundleID(for: "cloud.noet.luskofoo") == nil, "a prefix match without a dot is not ours")
        suite.expect(LuskoMigration.legacyBundleID(for: "com.vorssaint.utils") == nil, "upstream's app is never a migration target")
        suite.expect(LuskoMigration.legacyBundleID(for: "cloud.noet.mixer") == nil, "the old id has no legacy twin")
    }

    private static func copiesSupport(_ suite: TestSuite) {
        let root = makeRoot(); defer { try? FileManager.default.removeItem(at: root) }
        seedOld(root)
        let report = migrate(root)
        let new = root.appendingPathComponent("cloud.noet.lusko")
        suite.expect(report.supportCopied, "reported as copied")
        suite.expect(report.errors.isEmpty, "no errors: \(report.errors)")
        suite.expect(read(new.appendingPathComponent("config.json")) == "{\"theme\":\"warm\"}", "config.json arrived with its bytes")
        suite.expect(read(new.appendingPathComponent("writer/models/m.gguf")) == "model-bytes", "a nested model file arrived")
        suite.expect(read(new.appendingPathComponent("clip/store.sqlite")) == "clip", "the clip store arrived")
        suite.expect(!exists(root.appendingPathComponent("cloud.noet.lusko.migrating")), "no staging folder is left")
    }

    private static func noOpWhenNewExists(_ suite: TestSuite) {
        let root = makeRoot(); defer { try? FileManager.default.removeItem(at: root) }
        seedOld(root)
        let new = root.appendingPathComponent("cloud.noet.lusko")
        write("mine", to: new.appendingPathComponent("config.json"))
        let report = migrate(root)
        suite.expect(!report.supportCopied, "not reported as copied")
        suite.expect(read(new.appendingPathComponent("config.json")) == "mine", "the existing Lusko data is not replaced")
        suite.expect(!exists(new.appendingPathComponent("writer")), "nothing from the old folder is merged in")
    }

    private static func noOpWhenNoOld(_ suite: TestSuite) {
        let root = makeRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let report = migrate(root)
        suite.expect(!report.supportCopied && report.errors.isEmpty, "a fresh install migrates nothing and reports nothing")
        suite.expect(!exists(root.appendingPathComponent("cloud.noet.lusko")), "and does not create the folder")
    }

    private static func oldUntouchedAndIdempotent(_ suite: TestSuite) {
        let root = makeRoot(); defer { try? FileManager.default.removeItem(at: root) }
        seedOld(root)
        let old = root.appendingPathComponent("cloud.noet.mixer")
        _ = migrate(root)
        suite.expect(read(old.appendingPathComponent("config.json")) == "{\"theme\":\"warm\"}", "old config.json unchanged")
        suite.expect(read(old.appendingPathComponent("writer/models/m.gguf")) == "model-bytes", "old model file still there")
        let new = root.appendingPathComponent("cloud.noet.lusko")
        write("edited after migration", to: new.appendingPathComponent("config.json"))
        let again = migrate(root)
        suite.expect(!again.supportCopied, "the second run copies nothing")
        suite.expect(read(new.appendingPathComponent("config.json")) == "edited after migration", "and does not overwrite later edits")
        // Changing the new copy must not reach the old one (a clone is copy-on-write, a hardlink would not be).
        suite.expect(read(old.appendingPathComponent("config.json")) == "{\"theme\":\"warm\"}", "editing the new copy leaves the old one alone")
    }

    private static func failedCopyIsFailOpen(_ suite: TestSuite) {
        let root = makeRoot(); defer { try? FileManager.default.removeItem(at: root) }
        seedOld(root)
        let report = migrate(root, copy: { _, staging in
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            throw CopyBoom()                                  // dies half way, with a partial folder on disk
        })
        suite.expect(!report.supportCopied, "not reported as copied")
        suite.expect(report.errors.count == 1 && report.errors[0].hasPrefix("support:"), "the failure is reported, not thrown: \(report.errors)")
        suite.expect(!exists(root.appendingPathComponent("cloud.noet.lusko")), "no half-copied Lusko folder looks finished")
        suite.expect(!exists(root.appendingPathComponent("cloud.noet.lusko.migrating")), "the partial staging folder is removed")
        suite.expect(read(root.appendingPathComponent("cloud.noet.mixer/config.json")) == "{\"theme\":\"warm\"}", "the old data is intact")
        let retry = migrate(root)
        suite.expect(retry.supportCopied, "the next launch retries and succeeds")
    }

    private static func socketIsSkipped(_ suite: TestSuite) {
        let root = makeRoot(); defer { try? FileManager.default.removeItem(at: root) }
        seedOld(root)
        // A Unix socket left behind by the old app's cloud daemon: clonefile(2) and copyItem both refuse it.
        let sockPath = root.appendingPathComponent("cloud.noet.mixer/rc.sock").path
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        _ = withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            sockPath.withCString { strncpy(raw.baseAddress!.assumingMemoryBound(to: CChar.self), $0, raw.count - 1) }
        }
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        suite.expect(bound == 0, "the fixture socket was created (path \(sockPath.utf8.count) bytes)")
        defer { close(fd) }
        let report = migrate(root)
        let new = root.appendingPathComponent("cloud.noet.lusko")
        suite.expect(report.supportCopied && report.errors.isEmpty, "copied despite the socket: \(report.errors)")
        suite.expect(read(new.appendingPathComponent("writer/models/m.gguf")) == "model-bytes", "the data arrived")
        suite.expect(!exists(new.appendingPathComponent("rc.sock")), "the socket itself was not carried over")
    }

    private static func staleStaging(_ suite: TestSuite) {
        let root = makeRoot(); defer { try? FileManager.default.removeItem(at: root) }
        seedOld(root)
        write("junk from a crashed run", to: root.appendingPathComponent("cloud.noet.lusko.migrating/junk.txt"))
        let report = migrate(root)
        let new = root.appendingPathComponent("cloud.noet.lusko")
        suite.expect(report.supportCopied, "copied")
        suite.expect(!exists(new.appendingPathComponent("junk.txt")), "the crashed run's leftovers did not become part of the data")
    }

    private static func devIDs(_ suite: TestSuite) {
        let root = makeRoot(); defer { try? FileManager.default.removeItem(at: root) }
        seedOld(root, id: "cloud.noet.mixer")
        write("dev", to: root.appendingPathComponent("cloud.noet.mixer.dev/config.json"))
        _ = migrate(root, id: "cloud.noet.lusko.dev")
        suite.expect(read(root.appendingPathComponent("cloud.noet.lusko.dev/config.json")) == "dev", "the developer build takes the developer data")
        suite.expect(!exists(root.appendingPathComponent("cloud.noet.lusko")), "and does not create the release folder")
    }

    private static func defaultsImport(_ suite: TestSuite) {
        let root = makeRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let defaults = FakeDefaults()
        defaults.domains["cloud.noet.mixer"] = ["mixer.theme": "warm", "n": 3,
                                                "dir": "/Users/u/Library/Application Support/cloud.noet.mixer/launchers"]
        let report = migrate(root, defaults: defaults)
        suite.expect(report.defaultsImported, "imported into an empty domain")
        let new = defaults.domains["cloud.noet.lusko"] ?? [:]
        suite.expect(new["mixer.theme"] as? String == "warm" && new["n"] as? Int == 3, "values carried over")
        suite.expect(new["dir"] as? String == "/Users/u/Library/Application Support/cloud.noet.lusko/launchers",
                     "a path inside the old support folder now points at the new one")
        suite.expect((defaults.domains["cloud.noet.mixer"]?["n"] as? Int) == 3, "the old domain is untouched")

        let kept = FakeDefaults()
        kept.domains["cloud.noet.mixer"] = ["a": 1]
        kept.domains["cloud.noet.lusko"] = ["b": 2]
        let second = migrate(root, defaults: kept)
        suite.expect(!second.defaultsImported, "a domain that already holds settings is not touched")
        suite.expect(kept.domains["cloud.noet.lusko"]?["a"] == nil && kept.domains["cloud.noet.lusko"]?["b"] as? Int == 2, "its values are exactly as they were")
    }

    private static func keychainCarry(_ suite: TestSuite) {
        let root = makeRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let keychain = FakeKeychain()
        keychain.items["cloud.noet.mixer.ai"] = ["anthropic": .init(data: Data("sk-old".utf8), label: "Mixer — AI provider key")]
        keychain.items["cloud.noet.mixer.cloud"] = ["rclone-config": .init(data: Data("pass".utf8), label: "Mixer — Cloud Mount config key")]
        keychain.items["cloud.noet.lusko.ai"] = ["openai": .init(data: Data("sk-new".utf8), label: nil)]
        keychain.items["cloud.noet.mixer.ai"]?["openai"] = .init(data: Data("sk-stale".utf8), label: nil)
        let defaults = FakeDefaults()
        let report = migrate(root, defaults: defaults, keychain: keychain)
        suite.expect(report.keychainItemsCopied == 2, "two items carried: \(report.keychainItemsCopied) \(report.errors)")
        suite.expect(keychain.items["cloud.noet.lusko.ai"]?["anthropic"]?.data == Data("sk-old".utf8), "the AI key arrived under the new service")
        suite.expect(keychain.items["cloud.noet.lusko.ai"]?["anthropic"]?.label == "Lusko — AI provider key", "with the label saying Lusko")
        suite.expect(keychain.items["cloud.noet.lusko.cloud"]?["rclone-config"]?.data == Data("pass".utf8), "the Cloud Mount passphrase arrived")
        suite.expect(keychain.items["cloud.noet.lusko.ai"]?["openai"]?.data == Data("sk-new".utf8), "an account the new service already holds is not overwritten")
        suite.expect(keychain.items["cloud.noet.mixer.ai"]?["anthropic"]?.data == Data("sk-old".utf8), "the old item is still there")

        // Signing out of an account in Lusko must not be undone by the next launch.
        keychain.items["cloud.noet.lusko.ai"]?["anthropic"] = nil
        let reads = keychain.readCount
        let again = migrate(root, defaults: defaults, keychain: keychain)
        suite.expect(again.keychainItemsCopied == 0 && keychain.readCount == reads, "the second launch reads nothing")
        suite.expect(keychain.items["cloud.noet.lusko.ai"]?["anthropic"] == nil, "a removed item stays removed")
    }

    private static func keychainDenied(_ suite: TestSuite) {
        let root = makeRoot(); defer { try? FileManager.default.removeItem(at: root) }
        seedOld(root)
        let keychain = FakeKeychain()
        keychain.items["cloud.noet.mixer.mega"] = ["a@b.c": .init(data: Data("sess".utf8), label: nil)]
        keychain.failReads = true
        let report = migrate(root, keychain: keychain)
        suite.expect(report.supportCopied, "the data folder still migrated")
        suite.expect(report.keychainItemsCopied == 0 && report.errors.count == 1, "the refusal is reported: \(report.errors)")
        suite.expect(keychain.items["cloud.noet.lusko.mega"] == nil, "nothing half-written")
    }

    private static func foreignBundle(_ suite: TestSuite) {
        let root = makeRoot(); defer { try? FileManager.default.removeItem(at: root) }
        seedOld(root)
        let report = migrate(root, id: "com.vorssaint.utils")
        suite.expect(report.legacyID == nil && !report.supportCopied, "an id outside the Lusko family does nothing")
        suite.expect(!exists(root.appendingPathComponent("com.vorssaint.utils")), "and creates nothing")
    }
}
