// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The config layer: document round trip, the quarantine behaviour carried
// across from the pre-fork repository, the compare-and-swap, the problem file,
// and the file watcher.
//
// Every test here drives a REAL `LuskoConfigStore` against a REAL temporary
// directory. Nothing is stubbed, because what is being checked is what happens
// to bytes on a disk.
//
// NOTHING in this file touches `LuskoConfigStore.shared` or
// `LuskoConfigService.shared`. Those resolve to the user's real
// `~/Library/Application Support/cloud.noet.lusko/`, and a test suite that
// writes there is a test suite that eventually eats somebody's config — which
// is the exact defect this layer exists to prevent.

import Foundation

enum LuskoConfigTests {
    static func run(_ suite: TestSuite) {
        documentRoundTrip(suite)
        documentValidation(suite)
        dataStoreIdentity(suite)
        normalWriteAndBackup(suite)
        quarantineOnMalformed(suite)
        quarantineWhenTheMoveItselfFails(suite)
        compareAndSwap(suite)
        brokenWhileRunning(suite)
        problemFile(suite)
        validationReport(suite)
        watcherAppliesExternalEdits(suite)
        // The rename rides in this group so upstream's runner needs no edit.
        LuskoBrandingTests.run(suite)
        LuskoUpstreamPromptsTests.run(suite)
        LuskoMigrationTests.run(suite)
    }

    // MARK: - Helpers

    private static func makeDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("lusko-config-tests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func remove(_ url: URL) {
        try? FileManager.default.setAttributes([.posixPermissions: 0o700],
                                               ofItemAtPath: url.path)
        try? FileManager.default.removeItem(at: url)
    }

    private static func read(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    private static func names(in directory: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
    }

    /// Spins the main run loop until `condition` holds or the deadline passes.
    /// The watcher delivers on the main queue, and this binary's main thread is
    /// executing tests rather than running a loop, so without this nothing the
    /// watcher schedules would ever run — and the test would "pass" by never
    /// observing anything.
    @discardableResult
    private static func wait(upTo seconds: TimeInterval,
                             for condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        return condition()
    }

    private static let thunk = LuskoWebAppRecord(
        id: "web.thunk",
        displayName: "thunk",
        symbolName: "note.text",
        environments: [
            LuskoWebEnvironment(id: "work", name: "Work",
                                url: URL(string: "https://example.test/thunk/")!),
        ],
        defaultEnvironmentID: "work",
        showInMenuBar: true)

    // MARK: - Document

    private static func documentRoundTrip(_ suite: TestSuite) {
        var document = LuskoConfigDocument(webApps: [thunk])
        document.extras["somethingAFutureBuildWrote"] = .object(["keep": .int(7)])

        guard let data = try? document.serialized() else {
            suite.expect(false, "the document serializes")
            return
        }
        let text = String(decoding: data, as: UTF8.self)
        suite.expect(text.hasSuffix("\n"),
                     "the file ends with a newline, so diffs are clean")
        suite.expect(text.contains("\"https://example.test/thunk/\""),
                     "slashes are not escaped in the file a human reads: \(text.prefix(200))")

        guard let reloaded = try? LuskoConfigDocument(serialized: data) else {
            suite.expect(false, "the document parses back")
            return
        }
        suite.expect(reloaded == document, "round trip is exact")
        suite.expect(reloaded.extras["somethingAFutureBuildWrote"]?["keep"]?.intValue == 7,
                     "a key this build does not understand survives verbatim")

        // A config from the future refuses rather than guessing.
        let future = Data("""
            {"schemaVersion": 99}
            """.utf8)
        var futureError: (any Error)?
        do { _ = try LuskoConfigDocument(serialized: future) } catch { futureError = error }
        suite.expect(futureError as? LuskoConfigDocument.LoadError
                        == .fromTheFuture(found: 99, supported: 1),
                     "a newer schema is refused: got \(String(describing: futureError))")

        var notObject: (any Error)?
        do { _ = try LuskoConfigDocument(serialized: Data("[]".utf8)) } catch { notObject = error }
        suite.expect(notObject as? LuskoConfigDocument.LoadError == .notAnObject,
                     "a top-level array is refused")

        var wrongShape: (any Error)?
        do {
            _ = try LuskoConfigDocument(serialized: Data(#"{"webApps": 3}"#.utf8))
        } catch { wrongShape = error }
        suite.expect(wrongShape as? LuskoConfigDocument.LoadError == .webAppsNotAnArray,
                     "webApps must be an array: got \(String(describing: wrongShape))")

        // An empty webApps list is not written at all, so a file somebody
        // typed stays as short as they left it.
        let bare = LuskoConfigDocument()
        let bareText = String(decoding: (try? bare.serialized()) ?? Data(), as: UTF8.self)
        suite.expect(!bareText.contains("webApps"),
                     "an empty list is omitted: got \(bareText)")
    }

    private static func documentValidation(_ suite: TestSuite) {
        var second = thunk
        second.displayName = "thunk again"
        let clashing = LuskoConfigDocument(webApps: [thunk, second])
        suite.expect(clashing.problems.contains { $0.severity == .error
                                                    && $0.detail.contains("\"web.thunk\"") },
                     "two web apps with the same id is an error: got "
                        + clashing.problems.map(\.line).joined(separator: " | "))
        suite.expect(LuskoConfigDocument(webApps: [thunk]).problems.isEmpty,
                     "and one is fine")
    }

    private static func dataStoreIdentity(_ suite: TestSuite) {
        let fixed = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
        let preexisting = UUID(uuidString: "99999999-8888-7777-6666-555555555555")!

        var record = thunk
        record.environments.append(
            LuskoWebEnvironment(id: "home", name: "Home",
                                url: URL(string: "https://example.invalid/")!,
                                dataStoreIdentifier: preexisting))
        var document = LuskoConfigDocument(webApps: [record])

        let changed = document.assignMissingDataStoreIdentifiers(make: { fixed })
        suite.expect(changed, "assigning a missing identifier reports a change")
        suite.expect(document.webApps[0].environments[0].dataStoreIdentifier == fixed,
                     "the missing one is filled: got "
                        + String(describing: document.webApps[0].environments[0].dataStoreIdentifier))
        suite.expect(document.webApps[0].environments[1].dataStoreIdentifier == preexisting,
                     "an EXISTING identifier is never regenerated — regenerating it "
                        + "silently signs the user out")

        let again = document.assignMissingDataStoreIdentifiers(make: { UUID() })
        suite.expect(!again, "a second pass changes nothing")
    }

    // MARK: - Writing

    private static func normalWriteAndBackup(_ suite: TestSuite) {
        let directory = makeDirectory()
        defer { remove(directory) }
        let file = directory.appendingPathComponent("config.json")
        let backup = directory.appendingPathComponent("config.json.bak")

        let store = LuskoConfigStore(fileURL: file, autosaveDelay: 60)
        suite.expect(store.problems.isEmpty && !store.isWriteBlocked,
                     "a missing file is not a problem, it is a first run")

        store.mutate { $0.webApps = [thunk] }
        suite.expect(store.save() == .written, "the first save writes")
        suite.expect(FileManager.default.fileExists(atPath: file.path), "the file exists")
        suite.expect(!FileManager.default.fileExists(atPath: backup.path),
                     "nothing to back up on a first write")

        let first = read(file)
        var renamed = thunk
        renamed.displayName = "thunk II"
        store.mutate { $0.webApps = [renamed] }
        suite.expect(store.save() == .written, "the second save writes")
        suite.expect(read(backup) == first,
                     "the previous contents rotate to .bak")
        suite.expect(read(file)?.contains("thunk II") == true,
                     "and the new contents land: got \(read(file) ?? "<nil>")")

        // Owner-only. The file carries URLs of the user's own services.
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
        let mode = (attributes?[.posixPermissions] as? NSNumber)?.intValue
        suite.expect(mode == 0o600,
                     "config.json is owner-only: got \(String(describing: mode))")

        suite.expect(store.save() == .unchanged, "saving an unchanged document is a no-op")
        suite.expect(!names(in: directory).contains { $0.hasSuffix(".tmp") },
                     "no temporary file is left behind: \(names(in: directory))")
    }

    // MARK: - Quarantine

    private static func quarantineOnMalformed(_ suite: TestSuite) {
        let directory = makeDirectory()
        defer { remove(directory) }
        let file = directory.appendingPathComponent("config.json")
        let backup = directory.appendingPathComponent("config.json.bak")

        let handEdited = #"{"schemaVersion": 1, "webApps": [ {"id": "web.thunk" "#
        let lastGood = #"{"schemaVersion":1}"#
        try? Data(handEdited.utf8).write(to: file)
        try? Data(lastGood.utf8).write(to: backup)

        let store = LuskoConfigStore(fileURL: file, autosaveDelay: 60)

        suite.expect(store.loadFailure != nil, "the malformed file failed to load")
        suite.expect(store.preservedAt != nil,
                     "the unreadable original was moved somewhere")
        suite.expect(!store.isWriteBlocked,
                     "with the original safe, writing is allowed again")

        let quarantined = names(in: directory).filter { $0.hasPrefix("config.json.unreadable-") }
        suite.expect(quarantined.count == 1,
                     "exactly one quarantine file: \(names(in: directory))")
        if let preserved = store.preservedAt {
            suite.expect(read(preserved) == handEdited,
                         "the user's bytes are intact, not reformatted: "
                            + "got \(read(preserved) ?? "<nil>")")
        }
        suite.expect(!FileManager.default.fileExists(atPath: file.path),
                     "config.json is GONE, not overwritten — that is what stops the "
                        + "next save from destroying it")
        suite.expect(read(backup) == lastGood,
                     ".bak is untouched: got \(read(backup) ?? "<nil>")")

        // And now the part that the ordering exists for: a save must not
        // rotate the (absent) bad file over the good backup.
        store.mutate { $0.webApps = [thunk] }
        suite.expect(store.save() == .written, "writing resumes after a quarantine")
        suite.expect(read(backup) == lastGood,
                     ".bak is STILL the last good copy after a save: "
                        + "got \(read(backup) ?? "<nil>")")
        if let preserved = store.preservedAt {
            suite.expect(read(preserved) == handEdited,
                         "and the quarantined original is still intact after a save")
        }

        // Two failures in the same second must not clobber each other.
        try? Data(handEdited.utf8).write(to: file)
        let second = LuskoConfigStore(fileURL: file, autosaveDelay: 60)
        suite.expect(second.preservedAt != nil, "the second failure is preserved too")
        suite.expect(names(in: directory)
                        .filter { $0.hasPrefix("config.json.unreadable-") }.count == 2,
                     "two quarantine files, not one overwritten: \(names(in: directory))")
    }

    /// THE ONE THAT MATTERS MOST. If the original cannot even be moved, the
    /// store must write NOTHING for the rest of its life — because the
    /// alternative is destroying a file somebody typed by hand.
    private static func quarantineWhenTheMoveItselfFails(_ suite: TestSuite) {
        let directory = makeDirectory()
        defer { remove(directory) }
        let file = directory.appendingPathComponent("config.json")
        let original = #"{"schemaVersion": 1, "oops": "#
        try? Data(original.utf8).write(to: file)

        // Take away the directory's write bit, which is what a move needs.
        try? FileManager.default.setAttributes([.posixPermissions: 0o500],
                                               ofItemAtPath: directory.path)

        // VERIFY THE INSTRUMENT FIRST. Running as root, or on a filesystem
        // that ignores the mode, would make every assertion below pass for the
        // wrong reason.
        let probe = directory.appendingPathComponent("probe")
        let probeSucceeded = (try? Data("x".utf8).write(to: probe)) != nil
        suite.expect(!probeSucceeded,
                     "the read-only directory really is read-only — if this fails the "
                        + "rest of this test proves nothing")
        guard !probeSucceeded else {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700],
                                                   ofItemAtPath: directory.path)
            return
        }

        let before = names(in: directory)
        let store = LuskoConfigStore(fileURL: file, autosaveDelay: 60)

        suite.expect(store.isWriteBlocked,
                     "a failed move blocks every write")
        suite.expect(store.preservedAt == nil,
                     "nothing was preserved, because nothing could be moved")
        suite.expect(read(file) == original,
                     "the user's file is exactly as they left it: got \(read(file) ?? "<nil>")")
        suite.expect(store.problems.contains { $0.severity == .error
                                                 && $0.detail.contains("refusing to write") },
                     "and it says so, in the problem channel: got "
                        + store.problems.map(\.line).joined(separator: " | "))

        store.mutate { $0.webApps = [thunk] }
        suite.expect(store.save() == .blocked, "save is refused")
        suite.expect(store.saveNow() == .blocked, "so is an explicit saveNow")
        suite.expect(store.saveOverwritingExternalChanges() == .blocked,
                     "and so is the conflict escape hatch — it overrides the "
                        + "compare-and-swap, never this")
        suite.expect(names(in: directory) == before,
                     "not one byte was written anywhere: \(names(in: directory)) "
                        + "was \(before)")
        suite.expect(read(file) == original,
                     "and the original is STILL exactly as they left it")

        try? FileManager.default.setAttributes([.posixPermissions: 0o700],
                                               ofItemAtPath: directory.path)
    }

    // MARK: - Compare and swap

    private static func compareAndSwap(_ suite: TestSuite) {
        let directory = makeDirectory()
        defer { remove(directory) }
        let file = directory.appendingPathComponent("config.json")

        let store = LuskoConfigStore(fileURL: file, autosaveDelay: 60)
        store.mutate { $0.webApps = [thunk] }
        suite.expect(store.save() == .written, "the baseline is written")

        // Somebody else edits the file — `jq`, `vim`, another Lusko.
        let theirs = #"{"schemaVersion":1,"theirEdit":true}"# + "\n"
        try? Data(theirs.utf8).write(to: file)

        var mine = thunk
        mine.displayName = "mine"
        store.mutate { $0.webApps = [mine] }
        suite.expect(store.save() == .conflict,
                     "a file that moved underneath us is a conflict, not a race we win")
        suite.expect(read(file) == theirs,
                     "THEIR edit survives untouched: got \(read(file) ?? "<nil>")")
        suite.expect(store.problems.contains { $0.scope == LuskoConfigStore.conflictScope },
                     "and the conflict is reported: got "
                        + store.problems.map(\.line).joined(separator: " | "))

        // The escape hatch, for a surface that has told the user and asked.
        suite.expect(store.saveOverwritingExternalChanges() == .written,
                     "the explicit override writes")
        suite.expect(read(file)?.contains("mine") == true,
                     "and now ours is on disk: got \(read(file) ?? "<nil>")")
        suite.expect(!store.problems.contains { $0.scope == LuskoConfigStore.conflictScope },
                     "the conflict notice clears once the write lands")

        // Reload adopts the file's version instead.
        let external = #"{"schemaVersion":1,"webApps":[{"id":"other","environments":[]}]}"#
        try? Data(external.utf8).write(to: file)
        store.reload()
        suite.expect(store.document.webApps.map(\.id) == ["other"],
                     "reload takes the file's version: got \(store.document.webApps.map(\.id))")
        store.mutate { $0.extras["after"] = .bool(true) }
        suite.expect(store.save() == .written,
                     "and the stamp is re-armed, so the next save is not a conflict")
    }

    // MARK: - The problem file

    private static func brokenWhileRunning(_ suite: TestSuite) {
        let directory = makeDirectory()
        defer { remove(directory) }
        let file = directory.appendingPathComponent("config.json")
        let good = #"{"schemaVersion":1,"webApps":[{"id":"kept","environments":[{"id":"a","url":"https://a.invalid/"}]}]}"#
        try? Data(good.utf8).write(to: file)
        let store = LuskoConfigStore(fileURL: file, autosaveDelay: 60)
        let broken = "{\n\"schemaVersion\": 1,\n\"webApps\": [ {\"id\" \"x\" } ]\n}"
        try? Data(broken.utf8).write(to: file)
        store.reload()
        suite.expect(store.document.webApps.map(\.id) == ["kept"], "a typo leaves the last good sites in place")
        suite.expect(store.loadFailureNotice?.contains("line ") == true,
                     "the notice names the line: \(store.loadFailureNotice ?? "<nil>")")
        store.mutate { $0.extras["x"] = .bool(true) }
        _ = store.save()
        suite.expect((try? String(contentsOf: file, encoding: .utf8)) == broken, "and the file is not written over")
    }

    private static func problemFile(_ suite: TestSuite) {
        let directory = makeDirectory()
        defer { remove(directory) }
        let file = directory.appendingPathComponent("config.json")
        let reportURL = LuskoConfigProblemReport.url(besideConfigAt: file)

        // Two web apps with the same id: readable, but half of it is dead.
        let broken = #"""
            {"schemaVersion":1,"webApps":[
              {"id":"dup","environments":[{"id":"a","url":"https://a.invalid/"}]},
              {"id":"dup","environments":[{"id":"b","url":"https://b.invalid/"}]}
            ]}
            """#
        try? Data(broken.utf8).write(to: file)

        let store = LuskoConfigStore(fileURL: file, autosaveDelay: 60)
        suite.expect(store.loadFailure == nil, "it parsed; the problem is semantic")
        suite.expect(FileManager.default.fileExists(atPath: reportURL.path),
                     "config.problems.json is written beside the config: "
                        + "\(names(in: directory))")

        guard let data = try? Data(contentsOf: reportURL),
              let report = try? JSONDecoder().decode(LuskoConfigProblemReport.self, from: data)
        else {
            suite.expect(false, "the report is machine-readable JSON")
            return
        }
        suite.expect(report.configPath == file.path,
                     "it names the file it is about: got \(report.configPath)")
        suite.expect(!report.writeBlocked, "writing is not blocked here")
        suite.expect(report.hasErrors, "and it says the file has errors")
        suite.expect(report.problems.contains { $0.detail.contains("\"dup\"") },
                     "naming the duplicate: got \(report.problems.map(\.line))")

        // Fixing the file REMOVES the report. An absent file is the only
        // unambiguous "nothing is wrong" — an empty one could be stale.
        let fixed = #"{"schemaVersion":1,"webApps":[{"id":"one","environments":[{"id":"a","url":"https://a.invalid/"}]}]}"#
        try? Data(fixed.utf8).write(to: file)
        store.reload()
        suite.expect(store.problems.isEmpty,
                     "the fixed file has no problems: got \(store.problems.map(\.line))")
        suite.expect(!FileManager.default.fileExists(atPath: reportURL.path),
                     "and the report is REMOVED, not left empty: \(names(in: directory))")
    }

    // MARK: - --config-validate's rendering

    private static func validationReport(_ suite: TestSuite) {
        let path = "/tmp/does-not-exist/config.json"
        let warningOnly = LuskoValidationReport.render(
            configPath: path, writeBlocked: false, preservedAt: nil,
            problems: [LuskoConfigProblem(scope: "x", severity: .warning, detail: "careful")],
            webApps: [], statusItems: [], registryFeatureCount: 1)
        suite.expect(warningOnly.exitCode == 0,
                     "warnings do not fail the command: got \(warningOnly.exitCode)")
        suite.expect(warningOnly.lines.contains("RESULT: OK"),
                     "and it says so: \(warningOnly.lines)")

        let withError = LuskoValidationReport.render(
            configPath: path, writeBlocked: false, preservedAt: nil,
            problems: [LuskoConfigProblem(scope: "x", severity: .error, detail: "broken")],
            webApps: [], statusItems: [], registryFeatureCount: 1)
        suite.expect(withError.exitCode == 1, "an error fails: got \(withError.exitCode)")
        suite.expect(withError.lines.contains("RESULT: FAIL"), "and says FAIL")

        // A blocked write fails even with no problems recorded, because it is
        // the state in which nothing the user does will be saved.
        let blocked = LuskoValidationReport.render(
            configPath: path, writeBlocked: true, preservedAt: nil, problems: [],
            webApps: [], statusItems: [], registryFeatureCount: 1)
        suite.expect(blocked.exitCode == 1,
                     "a blocked write fails on its own: got \(blocked.exitCode)")
        suite.expect(blocked.lines.contains { $0.contains("WRITE BLOCKED") },
                     "and is named: \(blocked.lines)")

        let populated = LuskoValidationReport.render(
            configPath: path, writeBlocked: false, preservedAt: nil, problems: [],
            webApps: [thunk],
            statusItems: [LuskoStatusItemSlot(featureID: "web.thunk", instanceID: "main",
                                              title: "thunk", symbolName: "note.text")],
            registryFeatureCount: 2)
        suite.expect(populated.lines.contains("web apps: 1"),
                     "it counts the records: \(populated.lines)")
        suite.expect(populated.lines.contains("records asking for a menu bar item: 1"),
                     "and how many records ask for a menu bar item")
        suite.expect(populated.lines.contains("menu bar items wanted: 1"),
                     "and how many the registry actually produces")
        suite.expect(populated.lines.contains { $0.contains("mixer.status.web.thunk/main") },
                     "with the autosave name a reconcile would use")

        // The gap between "the file asks" and "the code produces" is named
        // rather than hidden. It is the honest state of the instanced path
        // until WP-C registers a feature that emits those instances.
        let gap = LuskoValidationReport.render(
            configPath: path, writeBlocked: false, preservedAt: nil, problems: [],
            webApps: [thunk], statusItems: [], registryFeatureCount: 1)
        suite.expect(gap.lines.contains("records asking for a menu bar item: 1")
                        && gap.lines.contains("menu bar items wanted: 0"),
                     "both numbers are reported even when they disagree: \(gap.lines)")
        suite.expect(gap.lines.contains { $0.hasPrefix("note: no registered feature") },
                     "and the disagreement is explained: \(gap.lines)")
        suite.expect(gap.exitCode == 0,
                     "an unwired instanced path is a stated gap, not a validation failure")
    }

    // MARK: - The watcher

    /// TWO edits, deliberately.
    ///
    /// A vnode source watches an inode, not a path, and every safe writer
    /// replaces the file by rename. A watcher that only re-arms on the first
    /// event — or never re-arms at all — works exactly once and then goes
    /// quiet. One edit cannot tell the two apart.
    private static func watcherAppliesExternalEdits(_ suite: TestSuite) {
        let directory = makeDirectory()
        defer { remove(directory) }
        let file = directory.appendingPathComponent("config.json")
        try? Data(#"{"schemaVersion":1}"#.utf8).write(to: file)

        let store = LuskoConfigStore(fileURL: file, autosaveDelay: 60)
        var changes = 0
        store.onExternalChange = { changes += 1 }

        let watcher = LuskoConfigWatcher(store: store)
        watcher.start()
        defer { watcher.stop() }

        suite.expect(watcher.isWatching,
                     "the watcher actually armed — without this the two negatives "
                        + "below would be indistinguishable from a dead instrument")
        suite.expect(store.document.webApps.isEmpty, "nothing configured yet")

        // Edit one: an ATOMIC REPLACE, the way `jq`, `vim` and our own store
        // all write. The inode changes.
        let firstEdit = #"{"schemaVersion":1,"webApps":[{"id":"first","environments":[{"id":"a","url":"https://a.invalid/"}]}]}"#
        try? Data(firstEdit.utf8).write(to: file, options: .atomic)
        let sawFirst = wait(upTo: 5) { store.document.webApps.map(\.id) == ["first"] }
        suite.expect(sawFirst,
                     "the first external edit applied with no relaunch: got "
                        + "\(store.document.webApps.map(\.id))")

        // Edit two, same way. This is the one that fails when the source was
        // not re-armed after the rename.
        let secondEdit = #"{"schemaVersion":1,"webApps":[{"id":"second","environments":[{"id":"a","url":"https://a.invalid/"}]}]}"#
        try? Data(secondEdit.utf8).write(to: file, options: .atomic)
        let sawSecond = wait(upTo: 5) { store.document.webApps.map(\.id) == ["second"] }
        suite.expect(sawSecond,
                     "the SECOND external edit applied too — the vnode source was "
                        + "re-armed after the rename: got \(store.document.webApps.map(\.id))")

        suite.expect(changes >= 2,
                     "and both were reported as external changes: got \(changes)")

        // An IN-PLACE write, which is what `echo >`, `sed -i` on some
        // platforms, and a few editors do. THIS is the step that needs the
        // vnode source to have been re-armed on the new inode: the directory
        // source cannot see it, because writing inside a directory does not
        // modify the directory.
        //
        // The settle is load-bearing. A rename produces several vnode events,
        // and without a quiet period a reload still pending from the edit
        // above can land AFTER this write and pick its contents up — which
        // makes the assertion pass while the mechanism it is testing is
        // broken. Measured: without this settle, deleting both re-arm calls
        // left the whole suite green.
        _ = wait(upTo: 1.2) { false }
        suite.expect(store.document.webApps.map(\.id) == ["second"],
                     "the watcher is quiet before the in-place write: got "
                        + "\(store.document.webApps.map(\.id))")
        if let handle = try? FileHandle(forWritingTo: file) {
            let thirdEdit = #"{"schemaVersion":1,"webApps":[{"id":"third","environments":[{"id":"a","url":"https://a.invalid/"}]}]}"#
            try? handle.truncate(atOffset: 0)
            try? handle.write(contentsOf: Data(thirdEdit.utf8))
            try? handle.close()
        }
        suite.expect(wait(upTo: 5) { store.document.webApps.map(\.id) == ["third"] },
                     "an in-place write applies as well: got "
                        + "\(store.document.webApps.map(\.id))")

        // OUR OWN writes must NOT come back as external changes, or a save
        // becomes an infinite reload loop.
        let before = changes
        store.mutate { $0.extras["ours"] = .bool(true) }
        suite.expect(store.save() == .written, "our own write lands")
        _ = wait(upTo: 1.5) { false }   // give the watcher every chance to fire
        suite.expect(changes == before,
                     "our own write is not reported as an external change: "
                        + "got \(changes), was \(before)")

        watcher.stop()
        suite.expect(!watcher.isWatching, "and it can be stopped")
    }
}
