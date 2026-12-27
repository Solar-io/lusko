// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import Foundation

/// Runs the real uninstall script against a made-up home folder and a stand-in app.
enum LuskoUninstallSweepTests {
    private final class Keychain: LuskoSecretServices {
        var items: [String: Int]
        var stuck: Set<String> = []
        init(_ items: [String: Int]) { self.items = items }
        func mayHold(service: String) -> Bool { items[service] != nil }
        func deleteAll(service: String) -> Bool {
            if stuck.contains(service) { return false }
            items[service] = nil
            return true
        }
    }

    /// Every Keychain secret is named when it is there, and goes only when deleting is asked for.
    private static func keychainSecrets(_ suite: TestSuite) {
        typealias Secrets = LuskoSecretsUninstall
        suite.expect(Secrets.present(in: Keychain([:]), developerBuild: false).isEmpty, "no secrets, nothing to ask")
        let kept: [(String, Secrets.Kind)] = [
            ("cloud.noet.lusko.otp", .oneTimeCodes), ("cloud.noet.lusko.ai", .aiKeys),
            ("cloud.noet.lusko.mega", .megaSignIn), ("cloud.noet.lusko.cloud", .cloudMountKey),
            ("cloud.noet.mixer.ai", .aiKeys), ("cloud.noet.mixer.mega", .megaSignIn),
            ("cloud.noet.mixer.cloud", .cloudMountKey),
        ]
        for (service, kind) in kept {
            let keychain = Keychain([service: 2])
            suite.expect(Secrets.present(in: keychain, developerBuild: false) == [kind], "\(service) is named")
            suite.expect(keychain.items == [service: 2], "asking deletes nothing")
        }
        let others = ["cloud.noet.lusko.dev.ai": 1, "com.example.other": 1]
        let keychain = Keychain(Dictionary(uniqueKeysWithValues: kept.map { ($0.0, 2) }).merging(others) { a, _ in a })
        suite.expect(Secrets.deleteAll(from: keychain, developerBuild: false) && keychain.items == others,
                     "delete removes every one of this build's, and nothing else")
        let stuck = Keychain(["cloud.noet.lusko.otp": 1, "cloud.noet.lusko.mega": 1])
        stuck.stuck = ["cloud.noet.lusko.otp"]
        suite.expect(!Secrets.deleteAll(from: stuck, developerBuild: false)
                        && stuck.items == ["cloud.noet.lusko.otp": 1], "one that stays is reported, the rest still go")
        let body = LuskoStrings.uninstallSecretsBody([.aiKeys, .megaSignIn])
        suite.expect(body.contains("AI provider keys") && body.contains("MEGA sign-in")
                        && !body.contains("one-time") && !body.contains("Cloud Mount"), "names what is there only")
    }

    static func run(_ suite: TestSuite) {
        keychainSecrets(suite)
        suite.run("Uninstall.testNothingButBackupsIsLeft") { leftovers(suite) }
        suite.run("Uninstall.testBackupFolderInsideTheDataStays") { backupsInside(suite) }
    }

    private static func leftovers(_ suite: TestSuite) {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("lusko-sweep-\(UUID().uuidString)")
        defer { try? files.removeItem(at: root) }
        let home = root.appendingPathComponent("home"), tmp = root.appendingPathComponent("tmp")
        let app = root.appendingPathComponent("Stand In.app")
        let id = "cloud.noet.lusko"
        // What quitting writes back after the app has already moved its data.
        let written = [
            "Library/Application Support/\(id)/clipboard-organizer/collections.json",
            "Library/Application Support/Lusko/Meetings/a.txt",
            "Library/WebKit/\(id)/WebsiteDataStore/x/data",
            "Library/Logs/Lusko/App.log",
            "Library/Caches/\(id)/c",
            "Library/HTTPStorages/\(id)/h",
        ]
        let backup = "Library/Application Support/Lusko Backups/Lusko Backup.plist"
        let other = "Library/Logs/Other/o.log"
        do {
            for path in written + [backup, other] {
                let url = home.appendingPathComponent(path)
                try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data("made up".utf8).write(to: url)
            }
            try files.createDirectory(at: app, withIntermediateDirectories: true)
            try files.createDirectory(at: tmp, withIntermediateDirectories: true)
            let script = root.appendingPathComponent("sweep.sh")
            try LuskoUninstallSweep.script.write(to: script, atomically: true, encoding: .utf8)
            let shell = Process()
            shell.executableURL = URL(fileURLWithPath: "/bin/sh")
            // No process has this number, so the script does not wait.
            shell.arguments = [script.path, app.path, "999999", id, home.path, tmp.path, ""]
            try shell.run()
            // A helper that writes the website data back after the first pass.
            Thread.sleep(forTimeInterval: 2.5)
            let late = home.appendingPathComponent("Library/WebKit/\(id)/late")
            try files.createDirectory(at: late, withIntermediateDirectories: true)
            shell.waitUntilExit()
        } catch {
            suite.expect(false, "the sweep could not run: \(error)")
            return
        }
        func there(_ path: String) -> Bool { files.fileExists(atPath: home.appendingPathComponent(path).path) }
        suite.expect(!files.fileExists(atPath: app.path), "the app went to the Trash")
        let left = written.filter(there)
        suite.expect(left.isEmpty, "nothing is left of the app, found \(left)")
        suite.expect(!there("Library/WebKit/\(id)") && !there("Library/Logs/Lusko")
                        && !there("Library/Application Support/\(id)"), "the folders themselves are gone")
        suite.expect(there(backup) && there(other), "the backup folder and other apps' files stay")
        suite.expect(there(".Trash/\(id)/clipboard-organizer/collections.json") && there(".Trash/Lusko/Meetings/a.txt"),
                     "data written back goes to the Trash")
    }

    private static func backupsInside(_ suite: TestSuite) {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("lusko-sweep-\(UUID().uuidString)")
        defer { try? files.removeItem(at: root) }
        let home = root.appendingPathComponent("home")
        let data = home.appendingPathComponent("Library/Application Support/Lusko")
        // A folder inside the data, then the data folder itself.
        for chosen in ["Mine/Backups", ""] {
            try? files.removeItem(at: home)
            let folder = chosen.isEmpty ? data : data.appendingPathComponent(chosen)
            let backup = folder.appendingPathComponent("Lusko Backup 2026-12-25 020000.plist")
            let beside = data.appendingPathComponent("Mine/private.txt")
            do {
                for url in [backup, beside, data.appendingPathComponent("Meetings/a.txt")] {
                    try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try Data("made up".utf8).write(to: url)
                }
                let app = root.appendingPathComponent("Stand In.app")
                try files.createDirectory(at: app, withIntermediateDirectories: true)
                let script = root.appendingPathComponent("sweep.sh")
                try LuskoUninstallSweep.script.write(to: script, atomically: true, encoding: .utf8)
                let shell = Process()
                shell.executableURL = URL(fileURLWithPath: "/bin/sh")
                shell.arguments = [script.path, app.path, "999999",
                                   "cloud.noet.lusko", home.path, "", folder.path]
                try shell.run()
                shell.waitUntilExit()
            } catch {
                suite.expect(false, "the sweep could not run: \(error)")
                return
            }
            suite.expect(files.fileExists(atPath: backup.path), "the backup stays, chosen \"\(chosen)\"")
            suite.expect(!files.fileExists(atPath: beside.path)
                            && !files.fileExists(atPath: data.appendingPathComponent("Meetings").path),
                         "the data around it goes, chosen \"\(chosen)\"")
            suite.expect(LuskoUninstallSweep.holds(data.path, backups: folder.path), "the app leaves it to the sweep")
        }
        suite.expect(!LuskoUninstallSweep.holds(data.path, backups: "")
                        && !LuskoUninstallSweep.holds(data.path, backups: data.path + " Backups"),
                     "a folder beside the data does not hold it back")
    }
}
