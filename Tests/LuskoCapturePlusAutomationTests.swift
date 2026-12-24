// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G4: AppleScript / Raycast automation (docs/lusko/WPG-SHOTTR.md
// section 9 M15, M16, MC9 and section 21). The pure half: parsing, planning,
// gating, replies, the open-image check and the waiting rules.
//
// Every expectation is a hard-coded value worked out by hand, never read back
// from the constant it pins.
//
// Run with `./build.sh --test-suite=lusko-capture-plus`.

import CoreGraphics
import Foundation

enum LuskoCapturePlusAutomationTests {
    static func run(_ suite: TestSuite) {
        suite.run("AutomationTests.testPlanKeepsKindDelayAndActionOrder") { testPlanOrder(suite) }
        suite.run("AutomationTests.testUnknownDuplicateAndEmptyActionsAreErrors") { testBadActions(suite) }
        suite.run("AutomationTests.testDelayBounds") { testDelay(suite) }
        suite.run("AutomationTests.testDestinationIsAnIdNeverAPathAndNeedsSend") { testDestination(suite) }
        suite.run("AutomationTests.testWindowSelectorRules") { testWindowSelector(suite) }
        suite.run("AutomationTests.testGateOrderAndSendSwitch") { testGate(suite) }
        suite.run("AutomationTests.testPrepareRunsTheGateBeforeTheParse") { testPrepare(suite) }
        suite.run("AutomationTests.testFailureSentenceIsRedactedOneLineAndNamesWhatRan") { testFailureSentence(suite) }
        suite.run("AutomationTests.testCapturedReplyIsSortedJSON") { testCapturedReply(suite) }
        suite.run("AutomationTests.testSendResultPrefersTheLink") { testSendResult(suite) }
        suite.run("AutomationTests.testDestinationsReplyCarriesNoAccountOrHandle") { testDestinationsReply(suite) }
        suite.run("AutomationTests.testRecentIsNewestFirstDatedAndClamped") { testRecentReply(suite) }
        suite.run("AutomationTests.testOpenImageValidation") { testOpenImage(suite) }
        suite.run("AutomationTests.testWatchdogCancelsWhenIdleAndTimesOut") { testWatchdog(suite) }
        suite.run("AutomationTests.testCountdownRoundsUp") { testCountdown(suite) }
        suite.run("AutomationTests.testErrorEchoIsClippedToOneLine") { testClip(suite) }
        suite.run("AutomationConfigTests.testDefaultsOffRoundTripAndWrongTypes") { testConfig(suite) }
        suite.run("AutomationHookTests.testInterceptAndRepeatSeams") { testHook(suite) }
        suite.run("AutomationHotkeyTests.testWindowHotkeyDefaultsAndActivation") { testWindowHotkey(suite) }
    }

    // MARK: Fixtures

    private static func local(_ id: String) -> LuskoDestination {
        .local(LuskoLocalDestination(id: id, label: id.uppercased(), path: "/\(id)", bookmark: nil))
    }

    private static func config(_ destinations: [LuskoDestination], defaultID: String? = nil) -> LuskoCapturePlusConfig {
        var config = LuskoCapturePlusConfig()
        config.destinations = destinations
        config.defaultDestination = defaultID
        return config
    }

    private static func plan(_ kind: LuskoCaptureKind = .area, delay: Int? = nil, then: [String]? = nil,
                             destination: String? = nil, windowID: Int? = nil, app: String? = nil,
                             title: String? = nil, config cfg: LuskoCapturePlusConfig = LuskoCapturePlusConfig())
        -> Result<LuskoCapturePlan, LuskoCommandError> {
        LuskoCaptureCommand.plan(kind: kind, delay: delay, then: then, destination: destination,
                                 windowID: windowID, app: app, title: title, config: cfg)
    }

    private static func message(_ result: Result<LuskoCapturePlan, LuskoCommandError>) -> String? {
        if case .failure(let error) = result { return error.message }
        return nil
    }

    // MARK: M15 plan

    private static func testPlanOrder(_ suite: TestSuite) {
        let name = "AutomationTests.testPlanKeepsKindDelayAndActionOrder"
        let cfg = config([local("a")])
        guard case .success(let p) = plan(.fullScreen, delay: 7, then: ["Save", " PIN ", "send", "copy"], config: cfg) else {
            suite.expect(false, "\(name): a valid request must plan")
            return
        }
        suite.expect(p.kind == .fullScreen && p.delaySeconds == 7, "\(name): kind and delay carried: \(p)")
        suite.expect(p.actions == [.save, .pin, .send, .copy],
                     "\(name): the caller's order is kept, case and spaces forgiven: \(p.actions)")
        suite.expect(p.destinationID == "a", "\(name): send with one destination resolves it: \(String(describing: p.destinationID))")
        guard case .success(let bare) = plan() else {
            suite.expect(false, "\(name): no parameters is a valid request")
            return
        }
        suite.expect(bare.delaySeconds == 0 && bare.actions.isEmpty && bare.destinationID == nil && bare.window.isFrontmost,
                     "\(name): defaults are no delay, no actions, no destination: \(bare)")
    }

    private static func testBadActions(_ suite: TestSuite) {
        let name = "AutomationTests.testUnknownDuplicateAndEmptyActionsAreErrors"
        suite.expect(message(plan(then: ["copy", "upload"])) == "Unknown action \"upload\". Use: copy, save, edit, pin, thumbnail, send.",
                     "\(name): an unknown action is an error naming the choices (M15): \(String(describing: message(plan(then: ["copy", "upload"]))))")
        suite.expect(message(plan(then: ["copy", "COPY"])) == "The action \"copy\" is listed twice.",
                     "\(name): a repeat is an error, not silently merged")
        suite.expect(message(plan(then: ["  "])) == "An empty action was given. Use: copy, save, edit, pin, thumbnail, send.",
                     "\(name): an empty word is an error")
        suite.expect(message(plan(then: [])) == nil, "\(name): an empty list is the same as none")
    }

    private static func testDelay(_ suite: TestSuite) {
        let name = "AutomationTests.testDelayBounds"
        for ok in [0, 1, 7, 30, 300] {
            suite.expect(message(plan(delay: ok)) == nil, "\(name): \(ok) s is accepted")
        }
        for bad in [-1, 301, 100000] {
            suite.expect(message(plan(delay: bad)) == "The delay must be between 0 and 300 seconds.",
                         "\(name): \(bad) s is refused")
        }
    }

    // MARK: MC9 destinations

    private static func testDestination(_ suite: TestSuite) {
        let name = "AutomationTests.testDestinationIsAnIdNeverAPathAndNeedsSend"
        let two = config([local("a"), local("b")])
        guard case .success(let named) = plan(then: ["send"], destination: " b ", config: two) else {
            suite.expect(false, "\(name): a configured id resolves")
            return
        }
        suite.expect(named.destinationID == "b", "\(name): the named id wins: \(String(describing: named.destinationID))")
        suite.expect(message(plan(then: ["send"], destination: "../../etc", config: two))
                        == "No destination with id \"../../etc\". Known ids: a, b.",
                     "\(name): a path is not an id (MC9): \(String(describing: message(plan(then: ["send"], destination: "../../etc", config: two))))")
        suite.expect(message(plan(then: ["send"], destination: "/tmp", config: two))
                        == "No destination with id \"/tmp\". Known ids: a, b.",
                     "\(name): an absolute path is not an id either")
        suite.expect(message(plan(then: ["send"], config: two))
                        == "Name a destination: no default is chosen. Known ids: a, b.",
                     "\(name): two destinations and no default means the caller must say which")
        suite.expect(message(plan(then: ["send"], config: config([local("a"), local("b")], defaultID: "b"))) == nil,
                     "\(name): a configured default is used when none is named")
        suite.expect(message(plan(then: ["send"], config: LuskoCapturePlusConfig()))
                        == "No destination is set up. Add one in Capture+ settings.",
                     "\(name): no destinations at all")
        suite.expect(message(plan(then: ["copy"], destination: "a", config: two))
                        == "A destination only applies when the actions include send.",
                     "\(name): a destination with no send is an error, not ignored")
        switch LuskoCaptureCommand.resolveDestination(named: nil, in: config([local("a")])) {
        case .success(let found): suite.expect(found.id == "a", "\(name): send last capture falls back to the only destination")
        case .failure: suite.expect(false, "\(name): the only destination is the default")
        }
    }

    private static func testWindowSelector(_ suite: TestSuite) {
        let name = "AutomationTests.testWindowSelectorRules"
        guard case .success(let byID) = plan(.window, windowID: 4242) else {
            suite.expect(false, "\(name): a window id plans")
            return
        }
        suite.expect(byID.window == LuskoWindowSelector(windowID: 4242, app: nil, title: nil), "\(name): id carried: \(byID.window)")
        guard case .success(let byApp) = plan(.window, app: " Safari ", title: "Docs") else {
            suite.expect(false, "\(name): app and title plan")
            return
        }
        suite.expect(byApp.window == LuskoWindowSelector(windowID: nil, app: "Safari", title: "Docs"),
                     "\(name): app trimmed, title kept: \(byApp.window)")
        suite.expect(message(plan(.window, windowID: 0)) == "That window id is not valid.", "\(name): zero is not a window")
        suite.expect(message(plan(.window, windowID: -5)) == "That window id is not valid.", "\(name): negative is not a window")
        suite.expect(message(plan(.window, windowID: 7, app: "Safari")) == "Give a window id, or an app and title, not both.",
                     "\(name): id and app together")
        suite.expect(message(plan(.window, title: "Docs")) == "A title needs an app too.", "\(name): title alone")
        suite.expect(message(plan(.area, app: "Safari")) == "A window id, app or title only applies to \"capture window\".",
                     "\(name): a selector on an area capture is an error")
    }

    // MARK: Gate

    private static func testGate(_ suite: TestSuite) {
        let name = "AutomationTests.testGateOrderAndSendSwitch"
        let off = LuskoAutomationConfig()
        var on = LuskoAutomationConfig()
        on.enabled = true
        var sending = on
        sending.allowSend = true
        suite.expect(LuskoAutomationGate.refusal(installed: false, automation: sending, sends: true)?.message
                        == "Capture+ is not installed. Install it from the Lusko hub first.",
                     "\(name): not installed beats every switch")
        suite.expect(LuskoAutomationGate.refusal(installed: true, automation: off, sends: false)?.message
                        == "Scripting is off. Turn on \"Allow scripts and Raycast\" in Capture+ settings.",
                     "\(name): scripting is off by default")
        suite.expect(LuskoAutomationGate.refusal(installed: true, automation: on, sends: false) == nil,
                     "\(name): a capture with scripting on is allowed")
        suite.expect(LuskoAutomationGate.refusal(installed: true, automation: on, sends: true)?.message
                        == "Sending from scripts is off. Turn on \"Allow scripts to send\" in Capture+ settings.",
                     "\(name): a send needs its own switch")
        suite.expect(LuskoAutomationGate.refusal(installed: true, automation: sending, sends: true) == nil,
                     "\(name): both switches allow a send")
        var sendOnly = LuskoAutomationConfig()
        sendOnly.allowSend = true
        suite.expect(LuskoAutomationGate.refusal(installed: true, automation: sendOnly, sends: true)?.message
                        == "Scripting is off. Turn on \"Allow scripts and Raycast\" in Capture+ settings.",
                     "\(name): allow-send alone does not open the door")
    }

    // MARK: Front door

    private static func testPrepare(_ suite: TestSuite) {
        let name = "AutomationTests.testPrepareRunsTheGateBeforeTheParse"
        var cfg = config([local("a"), local("b")])
        func prep(_ installed: Bool, then: [String]? = nil, destination: String? = nil, delay: Int? = nil)
            -> Result<LuskoCapturePlan, LuskoCommandError> {
            LuskoCaptureCommand.prepare(kind: .area, installed: installed, config: cfg, delay: delay, then: then,
                                        destination: destination, windowID: nil, app: nil, title: nil)
        }
        // Scripting off: a bad destination must not reveal the configured ids.
        let off = message(prep(true, then: ["send"], destination: "nope"))
        suite.expect(off == "Scripting is off. Turn on \"Allow scripts and Raycast\" in Capture+ settings.",
                     "\(name): a caller who is not allowed gets the gate, not the destination list: \(String(describing: off))")
        suite.expect(message(prep(false)) == "Capture+ is not installed. Install it from the Lusko hub first.", "\(name): not installed")
        cfg.automation.enabled = true
        suite.expect(message(prep(true, then: ["copy"])) == nil, "\(name): on, a plain capture plans")
        suite.expect(message(prep(true, then: ["bogus"])) == "Unknown action \"bogus\". Use: copy, save, edit, pin, thumbnail, send.",
                     "\(name): on, the parse error is reported")
        suite.expect(message(prep(true, then: ["send"], destination: "a"))
                        == "Sending from scripts is off. Turn on \"Allow scripts to send\" in Capture+ settings.",
                     "\(name): a plan that sends needs the send switch")
        suite.expect(message(prep(true, then: ["copy"], delay: 999)) == "The delay must be between 0 and 300 seconds.",
                     "\(name): a parse failure without a send is not masked by the send switch")
        cfg.automation.allowSend = true
        suite.expect(message(prep(true, then: ["send"], destination: "a")) == nil, "\(name): both switches on, the send plans")
    }

    private static func testFailureSentence(_ suite: TestSuite) {
        let name = "AutomationTests.testFailureSentenceIsRedactedOneLineAndNamesWhatRan"
        let s = LuskoCaptureReply.failure(step: "send", reason: "upload failed at https://mega.nz/file/AbC#SECRETKEY123 for pat@example.com",
                                          completed: [.copy, .save])
        suite.expect(s == "The send step failed: upload failed at https://mega.nz/file/AbC#… for p***@example.com. Already done: copy, save.",
                     "\(name): link fragment and address redacted, finished steps named: \(s)")
        suite.expect(!s.contains("SECRETKEY123") && !s.contains("pat@"), "\(name): nothing secret survives")
        suite.expect(LuskoCaptureReply.failure(step: "save", reason: "disk full", completed: [])
                        == "The save step failed: disk full.", "\(name): nothing done, nothing listed")
        let long = LuskoCaptureReply.failure(step: "copy", reason: String(repeating: "y", count: 400) + "\nsecond line", completed: [])
        suite.expect(long.count == "The copy step failed: ".count + 160 + 3 + 1 && !long.contains("\n"), "\(name): one line, 160 characters of reason")
    }

    // MARK: Replies

    private static func testCapturedReply(_ suite: TestSuite) {
        let name = "AutomationTests.testCapturedReplyIsSortedJSON"
        let full = LuskoCaptureReply.Captured(id: "abc", kind: .area, width: 800, height: 600,
                                              path: "/tmp/a b.png", link: "https://x.test/l",
                                              actions: [.copy, .save])
        suite.expect(LuskoCaptureReply.captured(full)
                        == #"{"actions":["copy","save"],"format":"png","height":600,"id":"abc","kind":"area","link":"https://x.test/l","path":"/tmp/a b.png","width":800}"#,
                     "\(name): sorted keys, slashes unescaped: \(LuskoCaptureReply.captured(full))")
        let bare = LuskoCaptureReply.Captured(id: "z", kind: .fullScreen, width: 1, height: 2, path: nil, link: nil, actions: [])
        suite.expect(LuskoCaptureReply.captured(bare) == #"{"actions":[],"height":2,"id":"z","kind":"fullScreen","width":1}"#,
                     "\(name): path and link are left out when absent: \(LuskoCaptureReply.captured(bare))")
        let quoted = LuskoCaptureReply.Captured(id: "q", kind: .window, width: 1, height: 1, path: "/tmp/\"x\".png", link: nil, actions: [])
        suite.expect(LuskoCaptureReply.captured(quoted).contains(#""path":"/tmp/\"x\".png""#),
                     "\(name): a quote in a path is escaped: \(LuskoCaptureReply.captured(quoted))")
    }

    private static func testSendResult(_ suite: TestSuite) {
        let name = "AutomationTests.testSendResultPrefersTheLink"
        suite.expect(LuskoCaptureReply.sendResult(path: "/p.png", link: "https://l") == "https://l", "\(name): link wins")
        suite.expect(LuskoCaptureReply.sendResult(path: "/p.png", link: nil) == "/p.png", "\(name): path otherwise")
        suite.expect(LuskoCaptureReply.sendResult(path: "/p.png", link: "") == "/p.png", "\(name): an empty link is no link")
        suite.expect(LuskoCaptureReply.sendResult(path: nil, link: nil) == "", "\(name): nothing is the empty string")
    }

    private static func testDestinationsReply(_ suite: TestSuite) {
        let name = "AutomationTests.testDestinationsReplyCarriesNoAccountOrHandle"
        let mega = LuskoMegaDestination(id: "m", label: "MEGA", account: "sam.secret@example.com", folderHandle: 987654321,
                                        folderPath: "/Lusko/Screenshots", exportLink: true, linkConfirmed: true)
        let cfg = config([local("a"), .mega(mega)], defaultID: "a")
        let reply = LuskoCaptureReply.destinations(cfg)
        suite.expect(reply == #"[{"default":true,"id":"a","kind":"local","label":"A","path":"/a"},"#
                        + #"{"default":false,"folder":"/Lusko/Screenshots","id":"m","kind":"mega","label":"MEGA","link":true}]"#,
                     "\(name): exact shape: \(reply)")
        suite.expect(!reply.contains("@") && !reply.contains("987654321") && !reply.contains("secret"),
                     "\(name): no account address, node handle or session text: \(reply)")
        suite.expect(LuskoCaptureReply.destinations(LuskoCapturePlusConfig()) == "[]", "\(name): none is an empty array")
    }

    private static func testRecentReply(_ suite: TestSuite) {
        let name = "AutomationTests.testRecentIsNewestFirstDatedAndClamped"
        let old = LuskoCaptureReply.Recent(id: "old", kind: "screenshot", created: Date(timeIntervalSince1970: 1_700_000_000),
                                           width: 100, height: 50, path: nil)
        let new = LuskoCaptureReply.Recent(id: "new", kind: "recording", created: Date(timeIntervalSince1970: 1_700_000_100),
                                           width: nil, height: nil, path: "/r.mov")
        let reply = LuskoCaptureReply.recent([old, new], limit: nil)
        suite.expect(reply == #"[{"created":"2023-11-14T22:15:00Z","id":"new","kind":"recording","path":"/r.mov"},"#
                        + #"{"created":"2023-11-14T22:13:20Z","height":50,"id":"old","kind":"screenshot","width":100}]"#,
                     "\(name): newest first, UTC ISO dates, absent fields left out: \(reply)")
        let many = (0..<80).map {
            LuskoCaptureReply.Recent(id: "\($0)", kind: "screenshot", created: Date(timeIntervalSince1970: Double($0)),
                                     width: nil, height: nil, path: nil)
        }
        let count = { (limit: Int?) -> Int in
            let data = LuskoCaptureReply.recent(many, limit: limit).data(using: .utf8)!
            return (try! JSONSerialization.jsonObject(with: data) as! [Any]).count
        }
        suite.expect(count(nil) == 10, "\(name): default limit is 10: \(count(nil))")
        suite.expect(count(500) == 50, "\(name): the limit is capped at 50: \(count(500))")
        suite.expect(count(0) == 1 && count(-3) == 1, "\(name): the limit is at least 1")
        suite.expect(count(3) == 3, "\(name): an in-range limit is honoured")
    }

    // MARK: Open image

    private static func testOpenImage(_ suite: TestSuite) {
        let name = "AutomationTests.testOpenImageValidation"
        let present = { (_: String) in LuskoFileFacts(exists: true, isRegularFile: true, size: 1000) }
        func source(_ path: String?, clipboard: Bool = false,
                    facts: @escaping (String) -> LuskoFileFacts = present) -> Result<LuskoOpenImageSource, LuskoCommandError> {
            LuskoOpenImage.source(path: path, clipboard: clipboard, home: "/Users/tester", facts: facts)
        }
        func text(_ result: Result<LuskoOpenImageSource, LuskoCommandError>) -> String {
            switch result {
            case .success(let s): return "\(s)"
            case .failure(let e): return e.message
            }
        }
        suite.expect(text(source("/tmp/a.png")) == "file(\"/tmp/a.png\")", "\(name): a plain path: \(text(source("/tmp/a.png")))")
        suite.expect(text(source("~/Pictures/a.JPG")) == "file(\"/Users/tester/Pictures/a.JPG\")",
                     "\(name): ~ expands and the extension is case-blind: \(text(source("~/Pictures/a.JPG")))")
        suite.expect(text(source("/tmp/x/../a.png")) == "file(\"/tmp/a.png\")", "\(name): .. is resolved before the check")
        suite.expect(text(source(nil, clipboard: true)) == "clipboard", "\(name): the clipboard")
        suite.expect(text(source("/tmp/a.png", clipboard: true)) == "Give a file or the clipboard, not both.", "\(name): both")
        suite.expect(text(source(nil)) == "Give a file path, or say clipboard.", "\(name): neither")
        suite.expect(text(source("a.png")) == "Give the full path of the image, starting with /.", "\(name): relative")
        suite.expect(text(source("/tmp/a\0.png")) == "That path is not valid.", "\(name): NUL")
        suite.expect(text(source("/tmp/notes.txt")) == "That is not an image file Lusko can open.", "\(name): extension allow-list")
        suite.expect(text(source("/tmp/a.png", facts: { _ in LuskoFileFacts(exists: false, isRegularFile: false, size: 0) }))
                        == "There is no image file at that path.", "\(name): missing")
        suite.expect(text(source("/tmp/a.png", facts: { _ in LuskoFileFacts(exists: true, isRegularFile: false, size: 0) }))
                        == "There is no image file at that path.", "\(name): a directory named a.png")
        suite.expect(text(source("/tmp/a.png", facts: { _ in LuskoFileFacts(exists: true, isRegularFile: true, size: 200 * 1024 * 1024) }))
                        == "file(\"/tmp/a.png\")", "\(name): exactly 200 MB is allowed")
        suite.expect(text(source("/tmp/a.png", facts: { _ in LuskoFileFacts(exists: true, isRegularFile: true, size: 200 * 1024 * 1024 + 1) }))
                        == "That image is larger than 200 MB.", "\(name): one byte over is not")
    }

    // MARK: Waiting

    private static func testWatchdog(_ suite: TestSuite) {
        let name = "AutomationTests.testWatchdogCancelsWhenIdleAndTimesOut"
        var dog = LuskoCaptureWatchdog(idleLimit: 5, overallLimit: 600)
        suite.expect(dog.observe(active: true, elapsed: 1) == .keepWaiting, "\(name): active keeps waiting")
        suite.expect(dog.observe(active: false, elapsed: 10) == .keepWaiting, "\(name): idle starts counting at 10")
        suite.expect(dog.observe(active: false, elapsed: 14.9) == .keepWaiting, "\(name): 4.9 s idle is not yet cancelled")
        suite.expect(dog.observe(active: false, elapsed: 15) == .cancelled, "\(name): 5 s idle is cancelled")
        var again = LuskoCaptureWatchdog(idleLimit: 5, overallLimit: 600)
        _ = again.observe(active: false, elapsed: 0)
        _ = again.observe(active: false, elapsed: 4)
        suite.expect(again.observe(active: true, elapsed: 4.5) == .keepWaiting, "\(name): coming back on screen resets the idle clock")
        suite.expect(again.observe(active: false, elapsed: 8) == .keepWaiting, "\(name): the clock restarted at 8")
        suite.expect(again.observe(active: false, elapsed: 13) == .cancelled, "\(name): and runs out at 13")
        var slow = LuskoCaptureWatchdog(idleLimit: 5, overallLimit: 600)
        suite.expect(slow.observe(active: true, elapsed: 599.9) == .keepWaiting, "\(name): just under the overall limit")
        suite.expect(slow.observe(active: true, elapsed: 600) == .timedOut, "\(name): the overall limit ends even an active wait")
        suite.expect(LuskoCaptureWatchdog.idleLimit(kind: .area, userDelaySeconds: 0) == 5, "\(name): an area gives up after 5 s idle")
        suite.expect(LuskoCaptureWatchdog.idleLimit(kind: .fullScreen, userDelaySeconds: 10) == 15,
                     "\(name): the person's own delay is added")
        suite.expect(LuskoCaptureWatchdog.idleLimit(kind: .repeatArea, userDelaySeconds: 10) == 2,
                     "\(name): repeating the last area waits 2 s for an overlay")
        suite.expect(LuskoCaptureWatchdog.sentence(for: .cancelled, kind: .repeatArea) == "There is no previous area to repeat.",
                     "\(name): the repeat message")
        suite.expect(LuskoCaptureWatchdog.sentence(for: .cancelled, kind: .window) == "The capture was cancelled.", "\(name): cancel message")
        suite.expect(LuskoCaptureWatchdog.sentence(for: .timedOut, kind: .area) == "The capture did not finish within 10 minutes.",
                     "\(name): timeout message")
    }

    private static func testCountdown(_ suite: TestSuite) {
        let name = "AutomationTests.testCountdownRoundsUp"
        suite.expect(LuskoCaptureCountdown.secondsLeft(deadline: 10, now: 0) == 10, "\(name): 10 left")
        suite.expect(LuskoCaptureCountdown.secondsLeft(deadline: 10, now: 6.8) == 4, "\(name): 3.2 left reads 4")
        suite.expect(LuskoCaptureCountdown.secondsLeft(deadline: 10, now: 9.99) == 1, "\(name): the last tick reads 1")
        suite.expect(LuskoCaptureCountdown.secondsLeft(deadline: 10, now: 10) == 0, "\(name): at the deadline 0")
        suite.expect(LuskoCaptureCountdown.secondsLeft(deadline: 10, now: 12) == 0, "\(name): past it never goes negative")
    }

    private static func testClip(_ suite: TestSuite) {
        let name = "AutomationTests.testErrorEchoIsClippedToOneLine"
        suite.expect(LuskoCaptureCommand.clip("a\nb\u{7}c") == "abc", "\(name): control characters are dropped")
        suite.expect(LuskoCaptureCommand.clip(String(repeating: "x", count: 40)) == String(repeating: "x", count: 40),
                     "\(name): 40 characters pass whole")
        suite.expect(LuskoCaptureCommand.clip(String(repeating: "x", count: 41)) == String(repeating: "x", count: 40) + "...",
                     "\(name): 41 are cut with an ellipsis")
    }

    // MARK: Config

    private static func testConfig(_ suite: TestSuite) {
        let name = "AutomationConfigTests.testDefaultsOffRoundTripAndWrongTypes"
        let fresh = LuskoCapturePlusConfig(json: nil)
        suite.expect(!fresh.automation.enabled && !fresh.automation.allowSend,
                     "\(name): everything is off when the key is absent")
        var config = LuskoCapturePlusConfig()
        config.automation.enabled = true
        config.automation.allowSend = true
        config.automation.extras["future"] = .string("keep")
        let back = LuskoCapturePlusConfig(json: config.json)
        suite.expect(back.automation.enabled && back.automation.allowSend, "\(name): both switches round-trip")
        suite.expect(back.automation.extras["future"] == .string("keep"), "\(name): an unknown key inside automation survives")
        let object = config.json.objectValue?["automation"]?.objectValue
        suite.expect(object?["enabled"] == .bool(true) && object?["allowSend"] == .bool(true),
                     "\(name): spelled enabled / allowSend in the file")

        let wrong = LuskoCapturePlusConfig(json: .object(["automation": .object(["enabled": .string("yes"), "allowSend": .bool(true)])]))
        suite.expect(!wrong.automation.enabled && wrong.automation.allowSend,
                     "\(name): a wrong-typed switch degrades to off, the other stands")
        let problems = wrong.problems(resolves: { _ in true }).map(\.scope)
        suite.expect(problems == ["capturePlus.automation.enabled"], "\(name): and --config-validate names it: \(problems)")
        let notAnObject = LuskoCapturePlusConfig(json: .object(["automation": .bool(true)]))
        suite.expect(!notAnObject.automation.enabled, "\(name): a non-object automation is off")
        suite.expect(notAnObject.problems(resolves: { _ in true }).map(\.scope) == ["capturePlus.automation"],
                     "\(name): and reported")
    }

    // MARK: Hook

    private static func testHook(_ suite: TestSuite) {
        let name = "AutomationHookTests.testInterceptAndRepeatSeams"
        let saved = LuskoCaptureHook.onCapture
        defer { LuskoCaptureHook.onCapture = saved; LuskoCaptureHook.repeatRequested = false }
        let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let image = ctx.makeImage()!
        LuskoCaptureHook.onCapture = nil
        suite.expect(!LuskoCaptureHook.intercepts(image, scale: 2, anchor: .zero), "\(name): nothing installed means nothing taken")
        var seen: (CGFloat, CGRect)?
        LuskoCaptureHook.onCapture = { _, scale, rect in seen = (scale, rect); return true }
        suite.expect(LuskoCaptureHook.intercepts(image, scale: 2, anchor: CGRect(x: 1, y: 2, width: 3, height: 4)),
                     "\(name): the closure's answer is returned")
        suite.expect(seen?.0 == 2 && seen?.1 == CGRect(x: 1, y: 2, width: 3, height: 4), "\(name): scale and anchor are passed through")
        LuskoCaptureHook.onCapture = { _, _, _ in false }
        suite.expect(!LuskoCaptureHook.intercepts(image, scale: 1, anchor: .zero), "\(name): false means the default route runs")

        suite.expect(!LuskoCaptureHook.takeRepeatRequest(), "\(name): no request by default")
        LuskoCaptureHook.repeatRequested = true
        suite.expect(LuskoCaptureHook.takeRepeatRequest(), "\(name): a request is seen once")
        suite.expect(!LuskoCaptureHook.takeRepeatRequest(), "\(name): and consumed")
    }

    // MARK: Hotkey

    private static func testWindowHotkey(_ suite: TestSuite) {
        let name = "AutomationHotkeyTests.testWindowHotkeyDefaultsAndActivation"
        guard let defaults = UserDefaults(suiteName: "vorss.tests.mixer.captureWindowHotkey") else {
            suite.expect(false, "\(name): a scratch defaults suite")
            return
        }
        defaults.removePersistentDomain(forName: "vorss.tests.mixer.captureWindowHotkey")
        defer { defaults.removePersistentDomain(forName: "vorss.tests.mixer.captureWindowHotkey") }
        suite.expect(!LuskoCaptureDefaults.windowHotkeyEnabled(defaults: defaults), "\(name): ships off")
        suite.expect(LuskoCaptureDefaults.windowHotkey(defaults: defaults) == LuskoCaptureDefaults.defaultWindowHotkey,
                     "\(name): the default combination when nothing is saved")
        suite.expect(LuskoCaptureDefaults.defaultWindowHotkey.keyCode == 13
                        && LuskoCaptureDefaults.defaultWindowHotkey.modifiers == [.control, .option, .shift, .command],
                     "\(name): Control-Option-Shift-Command-W (key code 13)")
        let saved = GlobalShortcut(keyCode: 14, modifiers: [.command, .shift])
        defaults.set(saved.storageValue, forKey: LuskoCaptureDefaults.windowHotkeyShortcutKey)
        suite.expect(LuskoCaptureDefaults.windowHotkey(defaults: defaults) == saved, "\(name): a saved combination is read back")
        defaults.set("garbage", forKey: LuskoCaptureDefaults.windowHotkeyShortcutKey)
        suite.expect(LuskoCaptureDefaults.windowHotkey(defaults: defaults) == LuskoCaptureDefaults.defaultWindowHotkey,
                     "\(name): garbage falls back to the default")
        suite.expect(LuskoCaptureDefaults.windowHotkeyActive(installed: true, enabled: true), "\(name): installed and on")
        suite.expect(!LuskoCaptureDefaults.windowHotkeyActive(installed: false, enabled: true), "\(name): not installed means not registered")
        suite.expect(!LuskoCaptureDefaults.windowHotkeyActive(installed: true, enabled: false), "\(name): off means not registered")
    }
}
