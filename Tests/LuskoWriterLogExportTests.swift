// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The Overview page's "Save to Desktop" for Strike's logs (`LuskoWriterLogExport`). Real files in temp folders and the real /usr/bin/ditto;
// the zip is read back with /usr/bin/zipinfo and /usr/bin/unzip. Expected values are HARDCODED. The zip leaves a work computer, so the
// cases that matter most are the ones that prove nothing but the five support files and the version file can get in.

import Foundation

enum LuskoWriterLogExportTests {
    static let caseNames = [
        "testOnlyTheSupportFilesGoIn", "testAMissingFolderIsAnError", "testAFolderWithoutLogsIsAnError", "testALinkIsNotFollowed",
        "testASecondSaveGetsItsOwnName", "testAZipThatCannotBeWrittenIsAnError", "testTheVersionFileHoldsOnlyVersions",
    ]
    static var expectedCases: Int { caseNames.count }

    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoWriterLogExportTests"
        suite.run("\(t).testOnlyTheSupportFilesGoIn") { onlySupportFiles(suite) }
        suite.run("\(t).testAMissingFolderIsAnError") { missingFolder(suite) }
        suite.run("\(t).testAFolderWithoutLogsIsAnError") { noLogs(suite) }
        suite.run("\(t).testALinkIsNotFollowed") { link(suite) }
        suite.run("\(t).testASecondSaveGetsItsOwnName") { secondSave(suite) }
        suite.run("\(t).testAZipThatCannotBeWrittenIsAnError") { unwritable(suite) }
        suite.run("\(t).testTheVersionFileHoldsOnlyVersions") { versionFile(suite) }
        return caseNames.count
    }

    // MARK: helpers

    /// 2027-01-15 08:00:00 UTC.
    private static let when = Date(timeIntervalSince1970: 1_800_000_000)
    private static let utc = TimeZone(identifier: "UTC")!
    private static let version = "Lusko 9.9.9 (build 4242)\nmacOS 26.2 (Build 25C56)\n"

    private static func folder(_ tag: String) -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("strike-logs-\(tag)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func put(_ text: String, _ name: String, in dir: URL) {
        try? Data(text.utf8).write(to: dir.appendingPathComponent(name))
    }

    private static func tool(_ path: String, _ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    /// The names in a zip, sorted.
    private static func entries(_ zip: URL) -> [String] {
        tool("/usr/bin/zipinfo", ["-1", zip.path]).split(separator: "\n").map(String.init).sorted()
    }

    private static func member(_ zip: URL, _ name: String) -> String { tool("/usr/bin/unzip", ["-p", zip.path, name]) }

    private static func listing(_ dir: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted()
    }

    // MARK: cases

    /// Three of the five files and an unrelated one: the zip holds exactly those three and version.txt.
    private static func onlySupportFiles(_ suite: TestSuite) {
        let name = "LuskoWriterLogExportTests.testOnlyTheSupportFilesGoIn"
        let source = folder("source"), desk = folder("desk")
        defer { try? FileManager.default.removeItem(at: source); try? FileManager.default.removeItem(at: desk) }
        put("{\"returns\":3}", "return-status.json", in: source)
        put("engine stopped: idle\n", "engine.log", in: source)
        put("{\"kind\":\"review\",\"outcome\":\"landed\"}\n", "strike-events.jsonl", in: source)
        put("{\"teh\":\"the\"}", "dictionary.json", in: source)
        try? FileManager.default.createDirectory(at: source.appendingPathComponent("models"), withIntermediateDirectories: true)
        put("weights", "models/fast.gguf", in: source)

        let result = LuskoWriterLogExport.export(from: source, to: desk, versionText: version, now: when, timeZone: utc)
        guard case .success(let saved) = result else { suite.expect(false, "\(name): the save failed (\(result))"); return }
        suite.expect(saved.url.lastPathComponent == "lusko-strike-2027-01-15-0800.zip", "\(name): the zip's name (\(saved.url.lastPathComponent))")
        suite.expect(saved.url.deletingLastPathComponent().standardizedFileURL == desk.standardizedFileURL, "\(name): the zip is in the destination")
        suite.expect(saved.included == ["return-status.json", "engine.log", "strike-events.jsonl"], "\(name): what it says went in (\(saved.included))")
        suite.expect(listing(desk) == ["lusko-strike-2027-01-15-0800.zip"], "\(name): one file on the Desktop (\(listing(desk)))")
        let got = entries(saved.url)
        suite.expect(got == ["engine.log", "return-status.json", "strike-events.jsonl", "version.txt"], "\(name): the zip holds exactly these, flat (\(got))")
        suite.expect(member(saved.url, "engine.log") == "engine stopped: idle\n", "\(name): a file goes in unchanged")
        suite.expect(member(saved.url, "version.txt") == version, "\(name): version.txt is the text it was given")
        suite.expect(listing(source) == ["dictionary.json", "engine.log", "models", "return-status.json", "strike-events.jsonl"],
                     "\(name): the source folder is left as it was (\(listing(source)))")
    }

    private static func missingFolder(_ suite: TestSuite) {
        let name = "LuskoWriterLogExportTests.testAMissingFolderIsAnError"
        let desk = folder("desk")
        defer { try? FileManager.default.removeItem(at: desk) }
        let gone = FileManager.default.temporaryDirectory.appendingPathComponent("strike-logs-none-\(UUID().uuidString)", isDirectory: true)
        let result = LuskoWriterLogExport.export(from: gone, to: desk, versionText: version, now: when, timeZone: utc)
        suite.expect(result == .failure(.nothingToSave), "\(name): a missing folder is nothingToSave (\(result))")
        suite.expect(listing(desk).isEmpty, "\(name): nothing is written (\(listing(desk)))")
    }

    private static func noLogs(_ suite: TestSuite) {
        let name = "LuskoWriterLogExportTests.testAFolderWithoutLogsIsAnError"
        let source = folder("source"), desk = folder("desk")
        defer { try? FileManager.default.removeItem(at: source); try? FileManager.default.removeItem(at: desk) }
        put("{}", "dictionary.json", in: source)
        try? FileManager.default.createDirectory(at: source.appendingPathComponent("tap-status.json"), withIntermediateDirectories: true)
        let result = LuskoWriterLogExport.export(from: source, to: desk, versionText: version, now: when, timeZone: utc)
        suite.expect(result == .failure(.nothingToSave), "\(name): only unrelated files and a folder with a log's name is nothingToSave (\(result))")
        suite.expect(listing(desk).isEmpty, "\(name): nothing is written (\(listing(desk)))")
    }

    /// A link named like a log could carry any file on the Mac into the zip: it is skipped, the real files still go in.
    private static func link(_ suite: TestSuite) {
        let name = "LuskoWriterLogExportTests.testALinkIsNotFollowed"
        let source = folder("source"), desk = folder("desk"), elsewhere = folder("elsewhere")
        defer { for dir in [source, desk, elsewhere] { try? FileManager.default.removeItem(at: dir) } }
        put("a private note", "note.txt", in: elsewhere)
        try? FileManager.default.createSymbolicLink(at: source.appendingPathComponent("engine.log"), withDestinationURL: elsewhere.appendingPathComponent("note.txt"))
        put("{\"taps\":1}", "tap-status.json", in: source)
        let result = LuskoWriterLogExport.export(from: source, to: desk, versionText: version, now: when, timeZone: utc)
        guard case .success(let saved) = result else { suite.expect(false, "\(name): the save failed (\(result))"); return }
        suite.expect(saved.included == ["tap-status.json"], "\(name): the link is left out (\(saved.included))")
        suite.expect(entries(saved.url) == ["tap-status.json", "version.txt"], "\(name): the zip has no engine.log (\(entries(saved.url)))")
        suite.expect(!member(saved.url, "engine.log").contains("private note"), "\(name): the linked file's text is not in the zip")
    }

    private static func secondSave(_ suite: TestSuite) {
        let name = "LuskoWriterLogExportTests.testASecondSaveGetsItsOwnName"
        let source = folder("source"), desk = folder("desk")
        defer { try? FileManager.default.removeItem(at: source); try? FileManager.default.removeItem(at: desk) }
        put("{}", "capability.json", in: source)
        let first = LuskoWriterLogExport.export(from: source, to: desk, versionText: version, now: when, timeZone: utc)
        let second = LuskoWriterLogExport.export(from: source, to: desk, versionText: version, now: when, timeZone: utc)
        guard case .success(let a) = first, case .success(let b) = second else { suite.expect(false, "\(name): a save failed (\(first), \(second))"); return }
        suite.expect(a.url.lastPathComponent == "lusko-strike-2027-01-15-0800.zip" && b.url.lastPathComponent == "lusko-strike-2027-01-15-0800-2.zip",
                     "\(name): the second save in the same minute does not replace the first (\(a.url.lastPathComponent), \(b.url.lastPathComponent))")
        suite.expect(listing(desk).count == 2, "\(name): both zips are there (\(listing(desk)))")
    }

    /// The destination is a file, not a folder: a failure with a reason, no crash, no stray zip.
    private static func unwritable(_ suite: TestSuite) {
        let name = "LuskoWriterLogExportTests.testAZipThatCannotBeWrittenIsAnError"
        let source = folder("source"), parent = folder("parent")
        defer { try? FileManager.default.removeItem(at: source); try? FileManager.default.removeItem(at: parent) }
        put("{}", "return-status.json", in: source)
        put("not a folder", "Desktop", in: parent)
        let result = LuskoWriterLogExport.export(from: source, to: parent.appendingPathComponent("Desktop"), versionText: version, now: when, timeZone: utc)
        guard case .failure(.couldNotSave(let reason)) = result else { suite.expect(false, "\(name): expected couldNotSave (\(result))"); return }
        suite.expect(reason == "Cannot create parent directory", "\(name): ditto's reason, without the path it names (\(reason))")
        suite.expect(LuskoWriterStrings.healthLogsFailed(reason) == "Strike could not save the logs. Cannot create parent directory.", "\(name): the line the page shows")
        suite.expect(LuskoWriterLogExport.dittoReason("ditto: /Users/someone/Desktop/lusko-strike-2027-01-15-0800.zip: Permission denied\n") == "Permission denied",
                     "\(name): the read-only Desktop form drops the path")
        suite.expect(listing(parent) == ["Desktop"], "\(name): nothing else is written (\(listing(parent)))")
    }

    private static func versionFile(_ suite: TestSuite) {
        let name = "LuskoWriterLogExportTests.testTheVersionFileHoldsOnlyVersions"
        let text = LuskoWriterLogExport.versionText(app: "Lusko", version: "1.4.0", build: "4229", system: "26.2 (Build 25C56)")
        suite.expect(text == "Lusko 1.4.0 (build 4229)\nmacOS 26.2 (Build 25C56)\n", "\(name): the two lines (\(text))")
        let current = LuskoWriterLogExport.currentVersionText().split(separator: "\n").map(String.init)
        suite.expect(current.count == 2 && current[1].hasPrefix("macOS ") && !current[1].hasPrefix("macOS Version"),
                     "\(name): the running app's text is two lines, the second the macOS version (\(current))")
        suite.expect(LuskoWriterLogExport.fileNames == ["return-status.json", "tap-status.json", "capability.json", "engine.log", "strike-events.jsonl"],
                     "\(name): the five support files and no others")
    }
}
