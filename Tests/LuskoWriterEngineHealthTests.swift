// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike engine reliability: the circuit breaker, the recycle rule and the helper's stderr filter (Sources/.../LuskoWriterEngineHealth.swift).
// Expected values are HARDCODED. Tests/LuskoWriterCoreMutations.sh breaks each mechanism and names the case that must fail.
//
// What this cannot show: a real helper failing. Tools/lusko-writer-engine-soak.py drives the real helper for hundreds of calls.

import Foundation

enum LuskoWriterEngineHealthTests {
    static let caseNames = ["testBreakerTripsAfterTwoFailuresAndProbes", "testRecycleWaitsForIdle", "testStderrKeepsReasonsOnly",
                            "testOwnKeysAreTold", "testHostTypingRow", "testHelperDiesWithItsApp", "testOrphanRule",
                            "testHelperOverrideIsDeveloperBuildOnly"]
    static var expectedCases: Int { caseNames.count }

    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoWriterEngineHealthTests"
        suite.run("\(t).testBreakerTripsAfterTwoFailuresAndProbes") { breaker(suite) }
        suite.run("\(t).testRecycleWaitsForIdle") { recycle(suite) }
        suite.run("\(t).testStderrKeepsReasonsOnly") { stderrLines(suite) }
        suite.run("\(t).testOwnKeysAreTold") { ownKeys(suite) }
        suite.run("\(t).testHostTypingRow") { hostTypingRow(suite) }
        suite.run("\(t).testHelperDiesWithItsApp") { helperDiesWithItsApp(suite) }
        suite.run("\(t).testOrphanRule") { orphanRule(suite) }
        suite.run("\(t).testHelperOverrideIsDeveloperBuildOnly") { helperOverride(suite) }
        return caseNames.count
    }

    private static func breaker(_ suite: TestSuite) {
        let name = "LuskoWriterEngineHealthTests.testBreakerTripsAfterTwoFailuresAndProbes"
        var h = LuskoWriterEngineHealth(recycleAfterCalls: 0)
        suite.expect(h.allows(now: 0) && !h.isOpen(now: 0), "\(name): healthy at the start")
        suite.expect(h.record(.timeout, now: 1) == .none && !h.isOpen(now: 1), "\(name): one failure does not trip it")
        suite.expect(h.record(.success, now: 2) == .none, "\(name): a success clears the count")
        suite.expect(h.record(.badReply, now: 3) == .none && h.record(.transport, now: 4) == .restart, "\(name): two in a row trip it and ask for a restart")
        suite.expect(h.isOpen(now: 5) && !h.allows(now: 5), "\(name): while tripped nothing is let through (callers run rules only)")
        suite.expect(h.isOpen(now: 33) && !h.allows(now: 33), "\(name): still open 29 s after the trip")
        suite.expect(h.allows(now: 35), "\(name): after 30 s one probe is let through")
        suite.expect(!h.allows(now: 35.1) && h.isOpen(now: 35.1), "\(name): and only one while it is in flight")
        suite.expect(h.record(.timeout, now: 36) == .restart && h.isOpen(now: 37), "\(name): a failed probe trips it again at once")
        suite.expect(h.allows(now: 67), "\(name): the next probe comes 30 s later")
        suite.expect(h.record(.success, now: 67.2) == .none && !h.isOpen(now: 68) && h.allows(now: 68), "\(name): a good probe closes it")
        suite.expect(h.trips == 2 && h.failures["timeout"] == 2 && h.failures["badReply"] == 1 && h.failures["transport"] == 1,
                     "\(name): trips and failures by kind are counted (\(h.trips), \(h.failures))")
    }

    private static func recycle(_ suite: TestSuite) {
        let name = "LuskoWriterEngineHealthTests.testRecycleWaitsForIdle"
        var h = LuskoWriterEngineHealth(recycleAfterCalls: 3)
        h.helperStarted()
        for i in 1...2 { h.record(.success, now: Double(i)) }
        suite.expect(!h.shouldRecycle(now: 100), "\(name): below the call count there is no recycle")
        h.record(.success, now: 3)
        suite.expect(!h.shouldRecycle(now: 10), "\(name): at the call count but the helper was used 7 s ago: not yet")
        suite.expect(h.shouldRecycle(now: 24), "\(name): idle for 20 s: recycle")
        h.helperStarted()
        suite.expect(!h.shouldRecycle(now: 1000), "\(name): a new helper starts counting again")
        let off = LuskoWriterEngineHealth(recycleAfterCalls: 0)
        suite.expect(!off.shouldRecycle(now: 1_000_000), "\(name): 0 turns it off")
        suite.expect(LuskoWriterEngineHealth.defaultRecycleAfterCalls > 0, "\(name): the default is on")
    }

    private static func ownKeys(_ suite: TestSuite) {
        let name = "LuskoWriterEngineHealthTests.testOwnKeysAreTold"
        typealias K = LuskoWriterOwnKey
        let mine = K.marker(nonce: 0x1234500), theirs = K.marker(nonce: 0x6789A00)
        suite.expect(mine != theirs && mine != K.Marker.shared, "\(name): two launches have different markers, neither is the shared constant")
        suite.expect(K.makeNonce() != 0, "\(name): the nonce is never zero")
        func ours(pid: Int64 = 0, data: Int64, selfPosting: Bool = false) -> Bool {
            K.isOurs(sourceProcessID: pid, userData: data, ownProcessID: 500, ownMarker: mine, selfPosting: selfPosting)
        }
        suite.expect(ours(data: mine), "\(name): a key stamped with this launch's marker is ours")
        suite.expect(!ours(data: theirs), "\(name): a key stamped by another copy of the app is not")
        suite.expect(ours(pid: 500, data: 0), "\(name): a key the window server says this process posted is ours")
        suite.expect(!ours(pid: 777, data: 0), "\(name): a key another process posted is not")
        suite.expect(!ours(data: K.Marker.shared), "\(name): the shared marker alone, with no post in progress, is somebody else's")
        suite.expect(ours(data: K.Marker.shared, selfPosting: true), "\(name): the shared marker while Strike is posting is ours (the upstream snippet typist)")
        suite.expect(!ours(pid: 777, data: theirs, selfPosting: true), "\(name): another copy's marker is not ours even while we post")
    }

    private static func hostTypingRow(_ suite: TestSuite) {
        let name = "LuskoWriterEngineHealthTests.testHostTypingRow"
        typealias H = LuskoWriterHostTyping
        let on = H.read { key in key == H.autocorrectKey ? true : (key == H.capitalizeKey ? true : (key == H.periodKey ? false : nil)) }
        suite.expect(on.autocorrect && on.capitalize && !on.periodSubstitution && on.smartQuotes, "\(name): the keys are read; a missing key is the macOS default, on")
        let off = H.read { _ in false }
        suite.expect(!off.autocorrect && !off.capitalize && !off.periodSubstitution && !off.smartQuotes, "\(name): all off")
        let card = H.card(on, dismissed: false)
        suite.expect(card?.headline == "macOS autocorrect is on" && card?.rows == ["Capitalize words automatically: on", "Add period with double-space: off"],
                     "\(name): autocorrect on shows the row with the two informational lines (\(String(describing: card)))")
        suite.expect(H.card(off, dismissed: false) == nil, "\(name): autocorrect off shows nothing")
        suite.expect(H.card(on, dismissed: true) == nil, "\(name): a dismissed row stays away while autocorrect stays on")
        suite.expect(H.keyboardSettingsURL == "x-apple.systempreferences:com.apple.Keyboard-Settings.extension", "\(name): the button opens Keyboard settings")
        var input = LuskoWriterPanelModel.Input()
        input.hostTypingCard = card
        suite.expect(LuskoWriterPanelModel.make(input).hostTypingCard == card, "\(name): the panel model carries the row")
        input.enabled = false
        suite.expect(LuskoWriterPanelModel.make(input).hostTypingCard == nil, "\(name): and hides it when Strike is off")
    }

    private static func helperOverride(_ suite: TestSuite) {
        let name = "LuskoWriterEngineHealthTests.testHelperOverrideIsDeveloperBuildOnly"
        typealias R = LuskoWriterHelperResolution
        let bundled = URL(fileURLWithPath: "/Applications/Lusko.app/Contents/Helpers/lusko-llm")
        let anyExecutable: (String) -> Bool = { _ in true }
        suite.expect(R.resolve(override: "/tmp/stub", bundleIdentifier: "cloud.noet.lusko.dev", bundled: bundled, isExecutable: anyExecutable)?.path == "/tmp/stub",
                     "\(name): the developer build honours the override")
        suite.expect(R.resolve(override: "/tmp/stub", bundleIdentifier: "cloud.noet.lusko", bundled: bundled, isExecutable: anyExecutable) == bundled,
                     "\(name): a release build ignores it and uses the bundled helper")
        suite.expect(R.resolve(override: "/tmp/stub", bundleIdentifier: nil, bundled: bundled, isExecutable: anyExecutable) == bundled,
                     "\(name): so does a process with no bundle id")
        suite.expect(R.resolve(override: "/tmp/stub", bundleIdentifier: "cloud.noet.lusko.dev", bundled: bundled, isExecutable: { $0 != "/tmp/stub" }) == nil,
                     "\(name): an override that is not executable is nil, never a silent fallback to the bundled helper")
        suite.expect(R.resolve(override: "", bundleIdentifier: "cloud.noet.lusko.dev", bundled: bundled, isExecutable: anyExecutable) == bundled,
                     "\(name): an empty override is no override")
    }

    private static func orphanRule(_ suite: TestSuite) {
        let name = "LuskoWriterEngineHealthTests.testOrphanRule"
        typealias O = LuskoWriterOrphanRule
        let bundle = "/Applications/Lusko (Developer).app/Contents/Helpers/lusko-llm"
        suite.expect(O.shouldReap(path: bundle, parentPID: 1, ourHelperPath: nil), "\(name): a helper whose parent is launchd is nobody's: reaped")
        suite.expect(O.shouldReap(path: "/tmp/other-build/Lusko.app/Contents/Helpers/lusko-llm", parentPID: 1, ourHelperPath: bundle),
                     "\(name): a copy left by ANOTHER build is reaped too")
        suite.expect(!O.shouldReap(path: bundle, parentPID: 4242, ourHelperPath: bundle), "\(name): a helper with a live parent is never touched, even ours")
        suite.expect(!O.shouldReap(path: bundle, parentPID: 0, ourHelperPath: bundle), "\(name): only pid 1 means orphaned")
        suite.expect(!O.shouldReap(path: "/usr/bin/llama-server", parentPID: 1, ourHelperPath: bundle), "\(name): another program with no parent is not ours")
        suite.expect(O.shouldReap(path: "/tmp/dev/lusko-llm", parentPID: 1, ourHelperPath: "/tmp/dev/lusko-llm"), "\(name): the CLI's own helper path matches exactly")
        suite.expect(O.shouldReap(path: "/Applications/Mixer.app/Contents/Helpers/mixer-llm", parentPID: 1, ourHelperPath: bundle),
                     "\(name): a helper under the pre-rename name `mixer-llm`, left running across an update, is still reaped")
        suite.expect(!O.shouldReap(path: "/Applications/Mixer.app/Contents/Helpers/mixer-llm", parentPID: 4242, ourHelperPath: bundle),
                     "\(name): an old-named helper with a live parent is never touched")
        suite.expect(O.isEngineSocketDirectory("lusko-writer-83f682a5") && !O.isEngineSocketDirectory("lusko-writer-83f682a") && !O.isEngineSocketDirectory("lusko-writer-xyz12345")
                     && !O.isEngineSocketDirectory("other-83f682a5"), "\(name): socket folders are recognised by name only")
        suite.expect(O.isEngineSocketDirectory("lusko-writer-83f682a5") && !O.isEngineSocketDirectory("lusko-writer-83f682a"),
                     "\(name): a socket folder under the pre-rename name is still cleaned up")
    }

    /// The real watchdog script against real processes: a fake app and a fake helper (two `sleep`s). Kill the app with SIGKILL and the helper
    /// must be gone (the script acts in about 1 s; 15 s allows for a busy machine, and an unkilled helper lasts 300 s); while the app lives the helper is left alone; and the watchdog ends by itself when the helper is gone.
    private static func helperDiesWithItsApp(_ suite: TestSuite) {
        let name = "LuskoWriterEngineHealthTests.testHelperDiesWithItsApp"
        func sleeper() -> Process {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sleep")
            p.arguments = ["300"]
            try? p.run()
            return p
        }
        func watchdog(_ app: Process, _ helper: Process) -> Process {
            let w = Process()
            w.executableURL = URL(fileURLWithPath: "/bin/sh")
            w.arguments = LuskoWriterWatchdog.arguments(appPID: app.processIdentifier, helperPID: helper.processIdentifier)
            try? w.run()
            return w
        }
        func alive(_ p: Process) -> Bool { p.isRunning }
        func wait(_ seconds: Double, until done: () -> Bool) -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end { if done() { return true }; Thread.sleep(forTimeInterval: 0.05) }
            return done()
        }
        let app = sleeper(), helper = sleeper()
        let dog = watchdog(app, helper)
        Thread.sleep(forTimeInterval: 1.5)
        suite.expect(alive(helper) && alive(dog), "\(name): while the app lives the helper is left alone")
        kill(app.processIdentifier, SIGKILL)
        let started = Date()
        let gone = wait(15) { !alive(helper) }
        suite.expect(gone, "\(name): the app is killed with SIGKILL and the helper is gone within 15 s (took \(String(format: "%.1f", Date().timeIntervalSince(started))) s)")
        suite.expect(wait(15) { !alive(dog) }, "\(name): and the watchdog is gone too")
        _ = wait(1) { !alive(app) }

        // The helper ends first: the watchdog ends by itself and touches nothing else.
        let app2 = sleeper(), helper2 = sleeper()
        let dog2 = watchdog(app2, helper2)
        Thread.sleep(forTimeInterval: 1.2)
        kill(helper2.processIdentifier, SIGKILL)
        suite.expect(wait(15) { !alive(dog2) } && alive(app2), "\(name): a helper that ends on its own ends the watchdog and leaves the app alone")
        kill(app2.processIdentifier, SIGKILL)
        _ = wait(1) { !alive(app2) }
    }

    private static func stderrLines(_ suite: TestSuite) {
        let name = "LuskoWriterEngineHealthTests.testStderrKeepsReasonsOnly"
        typealias L = LuskoWriterEngineLog
        suite.expect(L.reasonLine("ggml_metal_graph_compute: command buffer 1 failed with status 5") != nil, "\(name): a Metal failure is kept")
        suite.expect(L.reasonLine("error: failed to decode, n_ctx exceeded") != nil, "\(name): a decode error is kept")
        suite.expect(L.reasonLine("slot update_slots: id 0 | task 12 | n_tokens = 205") == nil, "\(name): progress chatter is dropped")
        suite.expect(L.reasonLine("srv  log_server_r: request: POST /v1/chat/completions 200") == nil, "\(name): request lines are dropped")
        suite.expect(L.reasonLine("error: bad request body <text>I sent her the check yesterday</text>") == nil, "\(name): a line that quotes a request is never kept")
        suite.expect(L.reasonLine("failed to parse grammar \"root ::= my secret sentence\" at 12") == "failed to parse grammar \"\" at 12",
                     "\(name): quoted material inside a reason is removed, the reason stays (\(String(describing: L.reasonLine("failed to parse grammar \"root ::= my secret sentence\" at 12"))))")
        suite.expect(L.reasonLine("error: " + String(repeating: "x", count: 500))?.count == 160, "\(name): a line is cut to 160 characters")
        var text = ""
        for i in 0..<5000 { text = L.appending(["error number \(i) " + String(repeating: "y", count: 40)], to: text) }
        suite.expect(text.utf8.count <= L.maxFileBytes && text.contains("error number 4999") && !text.contains("error number 0 "),
                     "\(name): the file is bounded and keeps the newest lines (\(text.utf8.count) bytes)")
    }
}
