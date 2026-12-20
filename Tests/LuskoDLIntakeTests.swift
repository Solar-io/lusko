// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, slice D6: `mixer://download` intake, the pairing token, the burst gate and the clipboard
// decision logic (docs/lusko/WPI-DOWNLOADER.md "D6 built"). Part of
// `./build.sh --test-suite=lusko-downloader` (LuskoDLTests.run calls LuskoDLIntakeTests.run).
//
// Every expectation is a hardcoded value, never derived from the constant it pins.

import Foundation

enum LuskoDLIntakeTests {
    private static let token = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"

    static func run(_ suite: TestSuite) {
        suite.run("IntakeTests.testWellFormedLinkParses") { testParses(suite) }
        suite.run("IntakeTests.testOnlyHTTPAndHTTPSTargetsSurvive") { testSchemeAllowlist(suite) }
        suite.run("IntakeTests.testUserinfoIsRefused") { testUserinfo(suite) }
        suite.run("IntakeTests.testDuplicateAndMissingParameters") { testDuplicates(suite) }
        suite.run("IntakeTests.testOtherActionsAndSchemesAreRefused") { testActions(suite) }
        suite.run("IntakeTests.testHugeAndControlPayloads") { testPayloads(suite) }
        suite.run("IntakeTests.testTitleIsCleanedAndCapped") { testTitle(suite) }
        suite.run("TokenTests.testMatchesOnlyTheExactWellFormedToken") { testTokenMatch(suite) }
        suite.run("TokenTests.testStoreCreatesRegeneratesAndRepairs") { testTokenStore(suite) }
        suite.run("GateTests.testUnpairedAlwaysConfirms") { testGateUnpaired(suite) }
        suite.run("GateTests.testBurstConfirmsAndTheWindowSlides") { testGateBurst(suite) }
        suite.run("GateTests.testSummaryShowsHostAndTitle") { testSummary(suite) }
        suite.run("ClipboardTests.testDisabledNeverOffers") { testClipboardDisabled(suite) }
        suite.run("ClipboardTests.testListedSitesAndAnyLink") { testClipboardModes(suite) }
        suite.run("ClipboardTests.testTrackerOffersEachCopyOnce") { testClipboardTracker(suite) }
        suite.run("ClipboardTests.testSettingsDefaultOffAndRoundTrip") { testClipboardSettings(suite) }
    }

    private static func parsed(_ text: String) -> LuskoDLIntakeRequest? {
        if case .success(let r) = LuskoDLIntake.parse(text) { return r }
        return nil
    }

    private static func rejection(_ text: String) -> LuskoDLIntakeRejection? {
        if case .failure(let r) = LuskoDLIntake.parse(text) { return r }
        return nil
    }

    // MARK: Parsing

    private static func testParses(_ suite: TestSuite) {
        let r = parsed("mixer://download?url=https%3A%2F%2Fwww.youtube.com%2Fwatch%3Fv%3DjNQXAC9IVRw&title=Me%20at%20the%20zoo&token=abc")
        suite.expect(r?.url.absoluteString == "https://www.youtube.com/watch?v=jNQXAC9IVRw", "url decoded once: \(String(describing: r?.url))")
        suite.expect(r?.title == "Me at the zoo", "title: \(String(describing: r?.title))")
        suite.expect(r?.token == "abc", "token carried")
        let l = parsed("lusko://download?url=https%3A%2F%2Fwww.youtube.com%2Fwatch%3Fv%3DjNQXAC9IVRw&token=abc")
        suite.expect(l?.url.absoluteString == "https://www.youtube.com/watch?v=jNQXAC9IVRw" && l?.token == "abc", "the lusko:// scheme carries a download the same way")
        suite.expect(parsed("lusk://download?url=http%3A%2F%2Fexample.org%2Fa") == nil, "a near-miss scheme is refused")
        suite.expect(parsed("MIXER://Download/?URL=http%3A%2F%2Fexample.org%2Fa")?.url.host == "example.org", "scheme, host and names are case-insensitive")
        suite.expect(parsed("mixer://download?url=http%3A%2F%2Fexample.org%2Fa&unknown=1")?.url.host == "example.org", "unknown parameters are ignored")
    }

    private static func testSchemeAllowlist(_ suite: TestSuite) {
        let hostile = [
            "file%3A%2F%2F%2Fetc%2Fpasswd",
            "javascript%3Aalert(1)",
            "data%3Atext%2Fhtml%2C%3Cscript%3E",
            "ftp%3A%2F%2Fexample.org%2Fa",
            "mixer%3A%2F%2Fdownload%3Furl%3Dhttp%253A%252F%252Fa.b",
            "--exec%3Drm%20-rf%20%2F",
            "--exec%3Dtouch%2Fx",
            "-o%20%2Fetc%2Fcron.d%2Fx",
            "%2F%2Fexample.org%2Fa",
            "example.org%2Fa",
            // double encoding: one decode leaves https%3A%2F%2F…, which has no scheme
            "https%253A%252F%252Fexample.org%252Fa",
        ]
        for u in hostile {
            suite.expect(parsed("mixer://download?url=\(u)") == nil, "refused: \(u)")
        }
        suite.expect(rejection("mixer://download?url=file%3A%2F%2F%2Fetc%2Fpasswd") == .invalidURL(.notHTTP), "file: names the reason")
        suite.expect(parsed("mixer://download?url=https%3A%2F%2Fexample.org%2Fa") != nil, "https passes")
        suite.expect(parsed("mixer://download?url=HTTP%3A%2F%2Fexample.org%2Fa") != nil, "HTTP passes")
    }

    private static func testUserinfo(_ suite: TestSuite) {
        suite.expect(parsed("mixer://download?url=http%3A%2F%2Fa%40evil.example%2Fx") == nil, "user@ refused")
        suite.expect(parsed("mixer://download?url=http%3A%2F%2Fuser%3Apw%40evil.example%2Fx") == nil, "user:pw@ refused")
        suite.expect(parsed("mixer://download?url=http%3A%2F%2Fgood.example%40evil.example%2F") == nil, "lookalike host in userinfo refused")
    }

    private static func testDuplicates(_ suite: TestSuite) {
        suite.expect(rejection("mixer://download?url=http%3A%2F%2Fa.example%2F&url=http%3A%2F%2Fb.example%2F") == .duplicateParameter("url"), "two url= refused")
        suite.expect(rejection("mixer://download?url=http%3A%2F%2Fa.example%2F&URL=http%3A%2F%2Fb.example%2F") == .duplicateParameter("url"), "case-variant duplicate refused")
        suite.expect(rejection("mixer://download?url=http%3A%2F%2Fa.example%2F&token=a&token=b") == .duplicateParameter("token"), "two token= refused")
        suite.expect(rejection("mixer://download") == .missingURL, "no query")
        suite.expect(rejection("mixer://download?url=") == .missingURL, "empty url")
        suite.expect(rejection("mixer://download?title=x") == .missingURL, "title only")
    }

    private static func testActions(_ suite: TestSuite) {
        suite.expect(rejection("mixer://pair?token=\(token)") == .unknownAction, "there is no pair action")
        suite.expect(rejection("mixer://download/extra?url=http%3A%2F%2Fa.example%2F") == .unknownAction, "path refused")
        suite.expect(rejection("mixer://u@download?url=http%3A%2F%2Fa.example%2F") == .unknownAction, "userinfo on the link refused")
        suite.expect(rejection("https://download?url=http%3A%2F%2Fa.example%2F") == .notLuskoLink, "wrong scheme")
        suite.expect(rejection("not a url") == .notLuskoLink, "garbage")
    }

    private static func testPayloads(_ suite: TestSuite) {
        let huge = String(repeating: "a", count: 20_000)
        suite.expect(rejection("mixer://download?url=http%3A%2F%2Fa.example%2F\(huge)") == .tooLong, "20 KB link refused")
        let long = String(repeating: "a", count: 4100)
        suite.expect(parsed("mixer://download?url=http%3A%2F%2Fa.example%2F\(long)") == nil, "inner URL over 4096 refused")
        for bad in ["%00", "%0A", "%0D%0A", "%09", "%20"] {
            suite.expect(parsed("mixer://download?url=http%3A%2F%2Fa.example%2F\(bad)b") == nil, "control or space \(bad) refused")
        }
        suite.expect(parsed("mixer://download?url=http%3A%2F%2Fa.example%2F%3Bcurl%20evil") == nil, "space inside refused")
        suite.expect(parsed("mixer://download?url=http%3A%2F%2Fa.example%2F%24(id)%60id%60%3B%7Cx")?.url != nil, "shell metacharacters stay data in one URL")
    }

    private static func testTitle(_ suite: TestSuite) {
        suite.expect(parsed("mixer://download?url=http%3A%2F%2Fa.example%2F&title=a%0Ab%00c")?.title == "abc", "control characters removed")
        suite.expect(parsed("mixer://download?url=http%3A%2F%2Fa.example%2F&title=%E2%80%AEevil")?.title == "evil", "bidi override removed")
        suite.expect(parsed("mixer://download?url=http%3A%2F%2Fa.example%2F&title=%20%20")?.title == nil, "blank title dropped")
        let long = String(repeating: "x", count: 500)
        suite.expect(parsed("mixer://download?url=http%3A%2F%2Fa.example%2F&title=\(long)")?.title?.count == 200, "title capped at 200")
        let hugeToken = String(repeating: "f", count: 129)
        suite.expect(parsed("mixer://download?url=http%3A%2F%2Fa.example%2F&token=\(hugeToken)")?.token == nil, "oversized token dropped")
    }

    // MARK: Token

    private static func testTokenMatch(_ suite: TestSuite) {
        suite.expect(LuskoDLIntakeToken.matches(supplied: token, stored: token), "equal tokens match")
        suite.expect(!LuskoDLIntakeToken.matches(supplied: nil, stored: token), "no claim does not match")
        suite.expect(!LuskoDLIntakeToken.matches(supplied: "", stored: token), "empty claim does not match")
        var flipped = token; flipped.removeLast(); flipped.append("0")
        suite.expect(!LuskoDLIntakeToken.matches(supplied: flipped, stored: token), "last character differs")
        var firstFlipped = token; firstFlipped.removeFirst(); firstFlipped = "f" + firstFlipped
        suite.expect(!LuskoDLIntakeToken.matches(supplied: firstFlipped, stored: token), "first character differs")
        suite.expect(!LuskoDLIntakeToken.matches(supplied: String(token.dropLast()), stored: token), "prefix does not match")
        suite.expect(!LuskoDLIntakeToken.matches(supplied: token + "0", stored: token), "extension does not match")
        suite.expect(!LuskoDLIntakeToken.matches(supplied: "", stored: ""), "empty stored token never matches")
        suite.expect(!LuskoDLIntakeToken.matches(supplied: "abc", stored: "abc"), "malformed stored token never matches")
        suite.expect(!LuskoDLIntakeToken.matches(supplied: token.uppercased(), stored: token), "case matters")
        suite.expect(LuskoDLIntakeToken.isWellFormed(LuskoDLIntakeToken.generate()), "generated tokens are well formed")
        suite.expect(LuskoDLIntakeToken.generate() != LuskoDLIntakeToken.generate(), "generated tokens differ")
    }

    private static func testTokenStore(_ suite: TestSuite) {
        let dir = NSTemporaryDirectory() + "lusko-intake-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let store = LuskoDLIntakeTokenStore(path: dir + "/downloader/intake-token")
        let first = store.load()
        suite.expect(LuskoDLIntakeToken.isWellFormed(first), "created on first use")
        suite.expect(store.load() == first, "stable across loads")
        let mode = (try? FileManager.default.attributesOfItem(atPath: store.path)[.posixPermissions] as? Int) ?? -1
        suite.expect(mode == 0o600, "mode 0600, was \(String(mode, radix: 8))")
        let second = store.regenerate()
        suite.expect(second != first && store.load() == second, "regenerate replaces it")
        try? "hand edited".write(toFile: store.path, atomically: true, encoding: .utf8)
        let repaired = store.load()
        suite.expect(LuskoDLIntakeToken.isWellFormed(repaired) && repaired != "hand edited", "a malformed file is replaced")
    }

    // MARK: Gate

    private static func testGateUnpaired(_ suite: TestSuite) {
        var gate = LuskoDLIntakeGate()
        let t = Date(timeIntervalSince1970: 1000)
        suite.expect(gate.evaluate(tokenValid: false, at: t) == .confirm(.unpaired), "first unpaired request confirms")
        suite.expect(gate.evaluate(tokenValid: false, at: t.addingTimeInterval(60)) == .confirm(.unpaired), "and so does the next one, there is no remembered origin")
        suite.expect(gate.evaluate(tokenValid: true, at: t.addingTimeInterval(61)) == .accept, "a paired request after unpaired ones is accepted")
    }

    private static func testGateBurst(_ suite: TestSuite) {
        var gate = LuskoDLIntakeGate()
        let t = Date(timeIntervalSince1970: 2000)
        var decisions: [LuskoDLIntakeDecision] = []
        for i in 0..<7 { decisions.append(gate.evaluate(tokenValid: true, at: t.addingTimeInterval(Double(i) * 0.5))) }
        suite.expect(decisions[0..<5].allSatisfy { $0 == .accept }, "first five in 10 s are accepted: \(decisions)")
        suite.expect(decisions[5] == .confirm(.burst) && decisions[6] == .confirm(.burst), "the sixth and seventh confirm: \(decisions)")
        suite.expect(gate.evaluate(tokenValid: true, at: t.addingTimeInterval(30)) == .accept, "after the window slides, accepted again")
        // Exactly five spread over more than the window never trips it.
        var slow = LuskoDLIntakeGate()
        let slowDecisions = (0..<12).map { slow.evaluate(tokenValid: true, at: t.addingTimeInterval(Double($0) * 3)) }
        suite.expect(slowDecisions.allSatisfy { $0 == .accept }, "one request every 3 s is never a burst: \(slowDecisions)")
        // Unpaired requests do not use up the paired budget.
        var mixed = LuskoDLIntakeGate()
        for _ in 0..<20 { _ = mixed.evaluate(tokenValid: false, at: t) }
        suite.expect(mixed.evaluate(tokenValid: true, at: t) == .accept, "unpaired traffic does not poison paired budget")
    }

    private static func testSummary(_ suite: TestSuite) {
        let one = parsed("mixer://download?url=https%3A%2F%2Fwww.youtube.com%2Fwatch%3Fv%3Dx&title=Zoo")!
        suite.expect(LuskoDLIntakeSummary.line(for: one) == "Zoo (www.youtube.com)", "title and host: \(LuskoDLIntakeSummary.line(for: one))")
        let bare = parsed("mixer://download?url=https%3A%2F%2Fwww.youtube.com%2Fwatch%3Fv%3Dx")!
        suite.expect(LuskoDLIntakeSummary.line(for: bare) == "www.youtube.com", "host only")
        let many = Array(repeating: bare, count: 11)
        let text = LuskoDLIntakeSummary.lines(for: many)
        suite.expect(text.split(separator: "\n").count == 9 && text.hasSuffix("…and 3 more"), "capped at 8 lines plus a count: \(text)")
    }

    // MARK: Clipboard

    private static func testClipboardDisabled(_ suite: TestSuite) {
        suite.expect(LuskoDLClipboardSettings().enabled == false, "off by default")
        suite.expect(LuskoDLClipboardPolicy.candidate(text: "https://youtu.be/x", settings: LuskoDLClipboardSettings()) == nil, "disabled never offers")
    }

    private static func testClipboardModes(_ suite: TestSuite) {
        var s = LuskoDLClipboardSettings(); s.enabled = true
        suite.expect(LuskoDLClipboardPolicy.candidate(text: "https://www.youtube.com/watch?v=x", settings: s) != nil, "subdomain of a listed site")
        suite.expect(LuskoDLClipboardPolicy.candidate(text: "https://youtu.be/x", settings: s) != nil, "listed site")
        suite.expect(LuskoDLClipboardPolicy.candidate(text: "https://notyoutube.com/x", settings: s) == nil, "a longer name that merely ends the same is not listed")
        suite.expect(LuskoDLClipboardPolicy.candidate(text: "https://youtube.com.evil.example/x", settings: s) == nil, "listed name as a prefix is not listed")
        suite.expect(LuskoDLClipboardPolicy.candidate(text: "https://example.org/x", settings: s) == nil, "unlisted site")
        suite.expect(LuskoDLClipboardPolicy.candidate(text: "file:///etc/passwd", settings: s) == nil, "non-http never offered")
        suite.expect(LuskoDLClipboardPolicy.candidate(text: "https://youtu.be/x some words", settings: s) == nil, "text containing a link is not a link")
        suite.expect(LuskoDLClipboardPolicy.candidate(text: nil, settings: s) == nil, "empty pasteboard")
        s.mode = .anyLink
        suite.expect(LuskoDLClipboardPolicy.candidate(text: "https://example.org/x", settings: s) != nil, "any link mode")
        suite.expect(LuskoDLClipboardPolicy.candidate(text: "ftp://example.org/x", settings: s) == nil, "any link mode is still http(s) only")
        suite.expect(LuskoDLClipboardPolicy.candidate(text: "http://u@example.org/x", settings: s) == nil, "any link mode still refuses userinfo")
    }

    private static func testClipboardTracker(_ suite: TestSuite) {
        var s = LuskoDLClipboardSettings(); s.enabled = true
        var tracker = LuskoDLClipboardTracker(startingChangeCount: 10)
        suite.expect(tracker.consider(changeCount: 10, text: "https://youtu.be/a", settings: s) == nil, "what was there at start never prompts")
        suite.expect(tracker.consider(changeCount: 11, text: "https://youtu.be/a", settings: s)?.host == "youtu.be", "a new copy prompts")
        suite.expect(tracker.consider(changeCount: 11, text: "https://youtu.be/a", settings: s) == nil, "same change count is silent")
        suite.expect(tracker.consider(changeCount: 12, text: "https://youtu.be/a", settings: s) == nil, "copying the same link again does not re-prompt")
        suite.expect(tracker.consider(changeCount: 13, text: "hello", settings: s) == nil, "plain text is silent")
        suite.expect(tracker.consider(changeCount: 14, text: "https://youtu.be/b", settings: s) != nil, "a different link prompts")
    }

    private static func testClipboardSettings(_ suite: TestSuite) {
        suite.expect(LuskoDLClipboardSettings.decode(nil) == LuskoDLClipboardSettings(), "nothing stored is the default")
        suite.expect(LuskoDLClipboardSettings.decode(Data("garbage".utf8)).enabled == false, "garbage is disabled")
        var s = LuskoDLClipboardSettings(); s.enabled = true; s.mode = .anyLink; s.sites = ["a.example"]
        suite.expect(LuskoDLClipboardSettings.decode(s.encoded()) == s, "round trip")
        suite.expect(LuskoDLClipboardSettings.defaultSites.count == 6, "small default list")
    }
}
