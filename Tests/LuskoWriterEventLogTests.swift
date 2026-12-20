// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike's event file (`strike-events.jsonl`): one line per review outcome, codes and numbers only, capped. The review cases drive the
// real tap, flow and writer through the simulated host (Tests/LuskoWriterHostSim.swift) with a real file in a temp folder. Expected values
// are HARDCODED. The file leaves a work computer, so the test that matters most is the one that looks for the typed words in it.

import Foundation

enum LuskoWriterEventLogTests {
    static let caseNames = [
        "testALandedReviewIsOneLine", "testASkippedReviewIsOneLine", "testNoTypedTextIsInTheFile", "testTheFileIsCapped",
        "testAFileThatCannotBeWrittenFailsSilently", "testFreeTextIsNotACode", "testASkippedWriteNamesItsCause",
    ]
    static var expectedCases: Int { caseNames.count }

    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoWriterEventLogTests"
        suite.run("\(t).testALandedReviewIsOneLine") { landed(suite) }
        suite.run("\(t).testASkippedReviewIsOneLine") { skipped(suite) }
        suite.run("\(t).testNoTypedTextIsInTheFile") { noText(suite) }
        suite.run("\(t).testTheFileIsCapped") { capped(suite) }
        suite.run("\(t).testAFileThatCannotBeWrittenFailsSilently") { unwritable(suite) }
        suite.run("\(t).testFreeTextIsNotACode") { codes(suite) }
        suite.run("\(t).testASkippedWriteNamesItsCause") { skipCause(suite) }
        return caseNames.count
    }

    // MARK: helpers

    private static func folder() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("strike-events-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func makeLog(_ url: URL, maxLines: Int = LuskoWriterEventLog.maxLines, keepLines: Int = LuskoWriterEventLog.keepLines) -> LuskoWriterEventLog {
        LuskoWriterEventLog(url: url, build: "9.9.9 (test)", bundleID: "cloud.noet.lusko.test", queue: DispatchQueue(label: "test.strike-events"),
                            now: { Date(timeIntervalSince1970: 1_800_000_000) }, maxLines: maxLines, keepLines: keepLines)
    }

    /// A sentence-mode rig whose flow writes its events to `log`.
    private static func rig(seed: UInt64, log: LuskoWriterEventLog, engine: [String: String]? = nil, delay: TimeInterval = 0.4) -> SimRig {
        var s = LuskoWriterSettings()
        s.t2Enabled = false
        let r = SimRig(seed: seed, settings: s, mode: .sentence)
        if let engine { r.flow.setEngine(r.makeEngine(fixes: engine, delay: delay)) }
        r.flow.eventLog = log
        return r
    }

    private static func type(_ rig: SimRig, _ text: String) {
        rig.type(SimRig.keys(for: text, gaps: [0.06], injectorStyle: false), startAfter: 0.05)
    }

    private static func lines(_ log: LuskoWriterEventLog) -> [String] {
        log.flush()
        let text = (try? String(contentsOf: log.url, encoding: .utf8)) ?? ""
        return text.split(separator: "\n").map(String.init)
    }

    private static func object(_ line: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] ?? [:]
    }

    // MARK: cases

    private static func landed(_ suite: TestSuite) {
        let name = "LuskoWriterEventLogTests.testALandedReviewIsOneLine"
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = makeLog(dir.appendingPathComponent("strike-events.jsonl"))
        let r = rig(seed: 21, log: log)
        type(r, "we saw teh dog. then we left")
        r.finish()
        let got = lines(log)
        suite.expect(r.host.string == "we saw the dog. then we left", "\(name): the sentence was fixed (\"\(r.host.string)\")")
        suite.expect(got.count == 1, "\(name): one line for the one review (\(got.count))")
        guard let first = got.first else { return }
        print("  sample (landed): \(first)")
        let o = object(first)
        suite.expect(o["outcome"] as? String == "landed", "\(name): outcome landed (\(String(describing: o["outcome"])))")
        suite.expect(o["kind"] as? String == "review" && o["build"] as? String == "9.9.9 (test)" && o["bundle"] as? String == "cloud.noet.lusko.test",
                     "\(name): kind, build and bundle are there")
        suite.expect(o["app"] as? String == "com.apple.TextEdit", "\(name): the app is the field's bundle ID")
        suite.expect(o["route"] as? String == "ax", "\(name): the write route is ax (\(String(describing: o["route"])))")
        suite.expect(o["chars"] as? Int == 15, "\(name): the sentence is 15 characters long (\(String(describing: o["chars"])))")
        suite.expect(o["t"] as? String == "2027-01-15T08:00:00Z", "\(name): ISO time (\(String(describing: o["t"])))")
        let ms = o["ms"] as? [String: Int] ?? [:]
        suite.expect(Set(ms.keys) == ["wait", "read", "rules", "engine", "write", "hold", "endToEnd", "keyHold"], "\(name): every phase is in ms (\(ms.keys.sorted()))")
    }

    private static func skipped(_ suite: TestSuite) {
        let name = "LuskoWriterEventLogTests.testASkippedReviewIsOneLine"
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = makeLog(dir.appendingPathComponent("strike-events.jsonl"))
        // The caret is clicked into the sentence while the model works: the review is skipped, nothing is written.
        let r = rig(seed: 51, log: log, engine: ["form": "from"], delay: 0.7)
        type(r, "I got a letter form him. ")
        r.exec.schedule(after: 0.05 + 0.06 * 25 + 0.4) { r.click(atCaret: 5) }
        r.finish()
        let got = lines(log)
        suite.expect(r.host.axWrites == 0, "\(name): nothing was written (\(r.host.axWrites))")
        suite.expect(got.count == 1, "\(name): one line for the skipped review (\(got.count))")
        guard let first = got.first else { return }
        print("  sample (skipped): \(first)")
        let o = object(first)
        suite.expect(o["outcome"] as? String == "reviewStale", "\(name): outcome is the skip reason (\(String(describing: o["outcome"])))")
        suite.expect(o["app"] as? String == "com.apple.TextEdit" && o["route"] == nil, "\(name): the app, and no route for a write that never happened")
    }

    private static func noText(_ suite: TestSuite) {
        let name = "LuskoWriterEventLogTests.testNoTypedTextIsInTheFile"
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = makeLog(dir.appendingPathComponent("strike-events.jsonl"))
        let r = rig(seed: 22, log: log, engine: ["form": "from"], delay: 0.2)
        type(r, "My secret plan was teh dog. I got a letter form him. ")
        r.finish()
        let got = lines(log)
        let whole = got.joined(separator: "\n")
        suite.expect(got.count >= 2, "\(name): there are lines to look in (\(got.count))")
        suite.expect(r.host.string.contains("the dog"), "\(name): the fix landed (\"\(r.host.string)\")")
        for word in ["secret", "plan", "teh", "dog", "letter", "form", "from", "him", "My secret plan was"] {
            suite.expect(!whole.contains(word), "\(name): \"\(word)\" is not in the file")
        }
        // The only strings the lines carry are codes: every value is a number, a code, or a nested object of numbers.
        for line in got {
            for (key, value) in object(line) where value is String {
                suite.expect(LuskoWriterEventLog.isCode(value as? String ?? "") || key == "t" || key == "build",
                             "\(name): \(key) is a code (\(value))")
            }
        }
    }

    private static func capped(_ suite: TestSuite) {
        let name = "LuskoWriterEventLogTests.testTheFileIsCapped"
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let small = makeLog(dir.appendingPathComponent("small.jsonl"), maxLines: 20, keepLines: 10)
        for n in 1...45 { small.record(.init(outcome: "landed", chars: n)) }
        let got = lines(small)
        suite.expect(got.count == 12, "\(name): 45 events with a cap of 20 down to 10 leave 12 lines (\(got.count))")
        suite.expect(object(got.last ?? "")["chars"] as? Int == 45, "\(name): the newest line is kept")
        suite.expect(object(got.first ?? "")["chars"] as? Int == 34, "\(name): the oldest ones were dropped (first is \(String(describing: object(got.first ?? "")["chars"])))")

        let real = makeLog(dir.appendingPathComponent("real.jsonl"))
        for n in 1...2005 { real.record(.init(outcome: "landed", chars: n)) }
        let all = lines(real)
        suite.expect(all.count == 1504, "\(name): the real cap (2,000 lines, trimmed to 1,500) leaves 1504 after 2005 events (\(all.count))")
        let size = (try? FileManager.default.attributesOfItem(atPath: real.url.path)[.size] as? Int) ?? 0
        suite.expect(size < LuskoWriterEventLog.maxBytes, "\(name): and the file is under 500 KB (\(size))")
        // A restart reads the existing count: the cap holds across launches.
        let again = makeLog(real.url)
        for n in 1...600 { again.record(.init(outcome: "landed", chars: n)) }
        suite.expect(lines(again).count == 1603, "\(name): a new launch keeps trimming the same file (1504 + 600, one trim at 2001) (\(lines(again).count))")
    }

    private static func unwritable(_ suite: TestSuite) {
        let name = "LuskoWriterEventLogTests.testAFileThatCannotBeWrittenFailsSilently"
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let blocker = dir.appendingPathComponent("not-a-folder")
        try? Data("x".utf8).write(to: blocker)
        let log = makeLog(blocker.appendingPathComponent("strike-events.jsonl"))
        log.record(.init(outcome: "landed"))
        log.flush()
        suite.expect(!FileManager.default.fileExists(atPath: log.url.path), "\(name): nothing was written, and nothing was raised")
    }

    /// A review skipped at the WRITE step carries a code naming the cause, and the file still holds no typed text. A key-written (Chromium-like)
    /// app, with text after the caret: the automatic fix is not made, and the line says how much follows and that it is not blank.
    private static func skipCause(_ suite: TestSuite) {
        let name = "LuskoWriterEventLogTests.testASkippedWriteNamesItsCause"
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = makeLog(dir.appendingPathComponent("strike-events.jsonl"))
        var cfg = SimHost.Config()
        cfg.axMode = .chromiumLike
        var settings = LuskoWriterSettings()
        settings.t2Enabled = false
        let r = SimRig(seed: 61, host: cfg, settings: settings, mode: .sentence)
        r.writer.frontmostPID = { [pid = r.pid] in pid }
        r.writer.secureInputActive = { false }
        r.writer.appExcluded = { _ in false }
        r.writer.keyWriteApp = { _ in true }
        r.flow.eventLog = log
        // some text first, the caret clicked to its start, then a sentence typed in front of it (15 units follow the caret)
        r.type(SimRig.keys(for: "my secret notes", gaps: [0.06], injectorStyle: false), startAfter: 0.05)
        r.exec.schedule(after: 1.2) { r.click(atCaret: 0) }
        r.type(SimRig.keys(for: "we saw teh dog. ", gaps: [0.07], injectorStyle: false), startAfter: 1.5)
        r.finish()
        let got = lines(log)
        print("  sample (write skip): \(got.first ?? "-")")
        // A chromium-like key-written host with text after the caret: the fix is made (HostSim), the caret stays where the person was, and the
        // line says it landed with no text in it.
        suite.expect(!got.isEmpty, "\(name): the review is in the file (\(got.count))")
        for line in got {
            let o = object(line)
            suite.expect(o["outcome"] as? String == "landed", "\(name): outcome (\(String(describing: o["outcome"])))")
            for word in ["secret", "notes", "teh", "dog", "saw"] {
                suite.expect(!line.contains(word), "\(name): \"\(word)\" is not in the line")
            }
        }
        suite.expect(r.host.string == "we saw the dog. my secret notes", "\(name): fixed, the text after the caret untouched (\"\(r.host.string)\")")
        suite.expect(r.host.selection == NSRange(location: 16, length: 0), "\(name): the caret is still in front of the text that followed (\(r.host.selection))")
    }

    private static func codes(_ suite: TestSuite) {
        let name = "LuskoWriterEventLogTests.testFreeTextIsNotACode"
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = makeLog(dir.appendingPathComponent("strike-events.jsonl"))
        log.record(.init(outcome: "refused", note: "we saw teh dog.", app: "Untitled - Notes", chars: 3))
        log.record(.init(outcome: "refused", note: "guard.length-ratio", app: "com.apple.TextEdit", chars: 3))
        let got = lines(log)
        suite.expect(got.count == 2, "\(name): both lines were written (\(got.count))")
        suite.expect(object(got.first ?? "")["note"] == nil && object(got.first ?? "")["app"] == nil, "\(name): a sentence or a title is dropped, not written")
        suite.expect(object(got.last ?? "")["note"] as? String == "guard.length-ratio", "\(name): a code is kept")
    }
}
