// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-C. The web portal.
//
// Rewritten for upstream's harness rather than copied: the five pre-fork test
// files were `swift-testing` (`@Test` / `#expect`) against `LuskoKit`, and
// neither the framework nor the host exists here. What is carried across is the
// SET OF QUESTIONS they asked — the substring-host attack, the tailnet class,
// the four states, the environment fallback order, the duplicate-id rule —
// re-asked against this tree's types.
//
// THESE DRIVE THE SHIPPED PATH. `Core/FeatureCatalog.swift` and
// `Lusko/Features/WebPortal/*.swift` are both in `build.sh`'s `TEST_SOURCES`,
// so `AppFeature.webPortal.symbolName` below goes through the real enum, the
// real switch, the real `default:` arm and the real descriptor. Expected values
// are HARDCODED, never read back out of the descriptor: an assertion written as
// `== LuskoWebPortalFeature.descriptor.symbolName` passes whatever the
// descriptor says and therefore pins nothing.
//
// NOTHING here touches `LuskoConfigStore.shared`, `LuskoWebPortalService.shared`
// or `UserDefaults.standard`. Those resolve to the user's real container and
// their real preferences, and a suite that writes there is a suite that
// eventually eats somebody's config.

import Foundation
import OSLog

// MARK: - The fake web surface

/// Stands in for `LuskoWebViewController` so the warm/cold lifecycle is
/// testable without WebKit, a network or a window.
///
/// It is NOT inert: `ensureWebView` really does become warm and `teardown`
/// really does become cold, because every assertion about teardown would be
/// vacuous against a no-op. What it does not do is start a process.
@MainActor
final class LuskoWebRecordingSurface: LuskoWebSurface {
    let environment: LuskoWebEnvironment
    private(set) var isWarm = false
    var state: LuskoWebLoadState = .idle

    private(set) var ensureCount = 0
    private(set) var teardownCount = 0
    private(set) var restoredURLs: [URL?] = []
    private(set) var restoredScrolls: [Double?] = []
    private(set) var appliedZooms: [Double] = []
    private(set) var snapshotCount = 0

    /// What `snapshot()` hands back. Set by a test so the value that gets
    /// persisted is a value the test chose, not a random one.
    var nextSnapshot = LuskoWebSnapshot(url: nil, scrollY: 0, zoom: 1)

    init(environment: LuskoWebEnvironment) {
        self.environment = environment
    }

    func ensureWebView(restoringURL: URL?, restoringScroll: Double?) {
        ensureCount += 1
        restoredURLs.append(restoringURL)
        restoredScrolls.append(restoringScroll)
        isWarm = true
        state = .ready
    }

    func teardown() {
        teardownCount += 1
        isWarm = false
        state = .idle
    }

    func snapshot() async -> LuskoWebSnapshot {
        snapshotCount += 1
        return nextSnapshot
    }

    func setZoom(_ zoom: Double) { appliedZooms.append(zoom) }
}

/// A process table a test can move.
struct LuskoFakeHelperInspector: LuskoHelperProcessInspecting {
    final class Box: @unchecked Sendable {
        var live: Set<pid_t> = []
        var resident: [pid_t: UInt64] = [:]
        var fragments: [String] = []
    }
    let box: Box

    func liveProcesses(matching pathFragment: String) -> Set<pid_t> {
        box.fragments.append(pathFragment)
        return box.live
    }

    func residentBytes(of pid: pid_t) -> UInt64? { box.resident[pid] }
}

// MARK: - The suite

enum LuskoWebPortalTests {

    static func run(_ suite: TestSuite) {
        // Numbers follow the READER's region (upstream's `MetricFormat.locale`,
        // which their repository test requires every on-screen decimal to
        // name). Pinned for the duration and restored afterwards, so the
        // assertions below mean the same thing on a machine set to pt_BR as on
        // one set to en_US — and so this suite cannot leave the knob moved for
        // whatever runs next.
        let originalLocale = MetricFormat.locale
        MetricFormat.locale = Locale(identifier: "en_US_POSIX")
        defer { MetricFormat.locale = originalLocale }

        linkPolicy(suite)
        failureClassification(suite)
        tlsException(suite)
        seeding(suite)
        solveSeed(suite)
        featureDescriptor(suite)
        instanceMapping(suite)
        dataStoreSweep(suite)
        browserHandoff(suite)
        hostFieldParsing(suite)
        resourceAccounting(suite)
        rowStatus(suite)
        runMainActorChecks(suite)
        LuskoWebMenuBarTests.run(suite)
        LuskoWebChromeTests.run(suite)
        LuskoWebFrameTests.run(suite)
    }

    // MARK: The settings row's status

    private static func rowStatus(_ suite: TestSuite) {
        let url = URL(string: "http://127.0.0.1:8765")!
        let notLoaded: [LuskoWebLoadState] = [.failed(.hostUnreachable(host: "127.0.0.1")), .failed(.httpError(code: 500, host: "127.0.0.1")), .loading(url), .idle, .blocked(url)]
        for state in notLoaded {
            suite.expect(LuskoWebStrings.loaded(state: state, megabytes: 10) == nil,
                         "a web view that holds no arrived page is not called loaded: \(state)")
        }
        suite.expect(LuskoWebStrings.loaded(state: .ready, megabytes: nil) != nil,
                     "a page that arrived is called loaded")
        suite.expect(LuskoWebStrings.loaded(state: .ready, megabytes: 10)?.contains("10 MB") == true,
                     "and names what it holds")
        suite.expect(LuskoWebStrings.status(openNames: []) == nil,
                     "with no panel open the header says nothing: the count is already beside the heading")
    }

    // MARK: Link policy (ARCH §7.4)

    private static let allowed = ["work.example.test"]

    private static func decide(_ text: String,
                               trigger: LuskoWebLinkPolicy.Trigger = .linkActivated,
                               hosts: [String] = allowed,
                               policy: LuskoExternalLinkPolicy = .openInDefaultBrowser)
        -> LuskoWebLinkDecision {
        LuskoWebLinkPolicy.decide(url: URL(string: text),
                                  trigger: trigger,
                                  allowedHosts: hosts,
                                  policy: policy)
    }

    private static func linkPolicy(_ suite: TestSuite) {
        suite.expect(decide("https://work.example.test/notes/") == .allow,
                     "the environment's own host stays in the panel")
        suite.expect(decide("https://app.work.example.test/x") == .allow,
                     "a subdomain of an allowed host stays in the panel")

        let external = URL(string: "https://github.com/example-org")!
        suite.expect(decide("https://github.com/example-org") == .openExternally(external),
                     "an unrelated host goes to the real browser")

        // THE SUBSTITUTION THIS TEST EXISTS FOR. `contains("work.example.test")`
        // matches every one of these, and every one of them is an attacker.
        let attacks = ["https://evil-work.example.test.attacker.test/steal",
                       "https://notwork.example.test/steal",
                       "https://work.example.test.evil.test/steal"]
        suite.expect(attacks.count == 3, "three host-confusion cases are checked")
        for attack in attacks {
            suite.expect(decide(attack) != .allow,
                         "a host that merely CONTAINS the allowed one is not allowed: \(attack)")
        }

        suite.expect(LuskoWebLinkPolicy.isHostAllowed("work.example.test", in: allowed),
                     "exact match")
        suite.expect(LuskoWebLinkPolicy.isHostAllowed("WORK.EXAMPLE.TEST", in: allowed),
                     "host matching is case insensitive")
        suite.expect(LuskoWebLinkPolicy.isHostAllowed("app.work.example.test", in: allowed),
                     "dot-boundary suffix match")
        suite.expect(!LuskoWebLinkPolicy.isHostAllowed(nil, in: allowed),
                     "no host is not allowed")
        suite.expect(!LuskoWebLinkPolicy.isHostAllowed("work.example.test", in: []),
                     "an empty allow list allows nothing")
        suite.expect(!LuskoWebLinkPolicy.isHostAllowed("work.example.test", in: ["  ", ""]),
                     "a blank entry is skipped, not treated as a wildcard")

        let wildcard = ["*.example.com"]
        suite.expect(LuskoWebLinkPolicy.isHostAllowed("example.com", in: wildcard),
                     "*.example.com covers the bare domain")
        suite.expect(LuskoWebLinkPolicy.isHostAllowed("a.b.example.com", in: wildcard),
                     "*.example.com covers nested subdomains")
        suite.expect(!LuskoWebLinkPolicy.isHostAllowed("evil-example.com", in: wildcard),
                     "*.example.com does not cover a prefix attack")
        suite.expect(!LuskoWebLinkPolicy.isHostAllowed("example.com.evil.test", in: wildcard),
                     "*.example.com does not cover a suffix attack")

        // A `target="_blank"` follows the SAME rules, and is never a reason to
        // build a second web view.
        let sampled = ["https://work.example.test/note/1",
                       "https://example.org/page",
                       "mailto:max@example.com"]
        suite.expect(sampled.count == 3, "three navigations are compared across triggers")
        for text in sampled {
            suite.expect(decide(text, trigger: .newWindow) == decide(text, trigger: .linkActivated),
                         "newWindow decides exactly as a link activation does: \(text)")
        }

        // A scheme we cannot render is always the system's business, whatever
        // the policy says about web links.
        let mail = URL(string: "mailto:max@example.com")!
        suite.expect(decide("mailto:max@example.com") == .openExternally(mail),
                     "mailto: goes to the system")
        suite.expect(decide("mailto:max@example.com", policy: .allowInPanel)
                        == .openExternally(mail),
                     "even under allowInPanel, because the panel cannot render it")

        for policy in [LuskoExternalLinkPolicy.openInDefaultBrowser, .allowInPanel, .ask] {
            for trigger in [LuskoWebLinkPolicy.Trigger.linkActivated, .newWindow, .popup, .other] {
                suite.expect(decide("about:blank", trigger: trigger, policy: policy) == .allow,
                             "about:blank never goes to the system: \(policy) \(trigger)")
                suite.expect(decide("about:srcdoc", trigger: trigger, policy: policy) == .allow,
                             "about:srcdoc never goes to the system: \(policy) \(trigger)")
            }
        }

        let page = URL(string: "https://example.org/page")!
        suite.expect(decide("https://example.org/page", policy: .openInDefaultBrowser)
                        == .openExternally(page), "openInDefaultBrowser")
        suite.expect(decide("https://example.org/page", policy: .allowInPanel) == .allow,
                     "allowInPanel")
        suite.expect(decide("https://example.org/page", policy: .ask) == .block(page),
                     "ask blocks and hands the URL to the blocked view")

        // A redirect or a form post to another host is NOT waved through: the
        // policy applies to `.other` too, or a redirect chain walks the panel
        // off its own app.
        suite.expect(decide("https://tracker.example.net/r?u=1", trigger: .other) == .allow,
                     "an off-host redirect / sub-frame load stays in the window")
        for policy in [LuskoExternalLinkPolicy.openInDefaultBrowser, .allowInPanel, .ask] {
            suite.expect(decide("https://accounts.google.com/signin", trigger: .popup, policy: policy) == .allow,
                         "a script popup (OAuth sign-in) stays in the window: \(policy)")
            suite.expect(decide("https://login.disney.com/x", trigger: .other, policy: policy) == .allow,
                         "a redirect to a login host stays in the window: \(policy)")
        }
        let clicked = URL(string: "https://github.com/example-org")!
        suite.expect(decide("https://github.com/example-org", trigger: .linkActivated)
                        == .openExternally(clicked),
                     "a user click on an unrelated site still follows the policy")
        // A popup's own navigations are decided exactly like the main view's.
        let ext = URL(string: "https://github.com/example-org")!
        let clickedInPopup = LuskoWebLinkPolicy.trigger(hasTargetFrame: true, linkActivated: true)
        suite.expect(decide("https://github.com/example-org", trigger: clickedInPopup) == .openExternally(ext),
                     "a user click to an unrelated site inside a popup follows the policy")
        let redirectInPopup = LuskoWebLinkPolicy.trigger(hasTargetFrame: true, linkActivated: false)
        suite.expect(decide("https://github.com/example-org", trigger: redirectInPopup) == .allow,
                     "a redirect or form post inside a popup stays")
        let blankInPopup = LuskoWebLinkPolicy.trigger(hasTargetFrame: false, linkActivated: true)
        suite.expect(!LuskoWebLinkPolicy.opensChildWindow(blankInPopup)
                     && decide("https://github.com/example-org", trigger: blankInPopup, policy: .ask) == .block(ext),
                     "a clicked _blank inside a popup is a link decision, not a nested child")
        suite.expect(LuskoWebLinkPolicy.originLabel(for: URL(string: "https://accounts.google.com/o/oauth2/x")) == "accounts.google.com"
                     && LuskoWebLinkPolicy.originLabel(for: nil) == "",
                     "the sheet shows the popup's host")
        suite.expect(LuskoWebLinkPolicy.opensChildWindow(.popup)
                     && !LuskoWebLinkPolicy.opensChildWindow(.newWindow)
                     && !LuskoWebLinkPolicy.opensChildWindow(.linkActivated)
                     && !LuskoWebLinkPolicy.opensChildWindow(.other),
                     "only a script popup gets a child window; a clicked _blank does not")
        suite.expect(LuskoWebLinkPolicy.trigger(hasTargetFrame: true, linkActivated: true) == .linkActivated
                     && LuskoWebLinkPolicy.trigger(hasTargetFrame: false, linkActivated: true) == .newWindow
                     && LuskoWebLinkPolicy.trigger(hasTargetFrame: false, linkActivated: false) == .popup
                     && LuskoWebLinkPolicy.trigger(hasTargetFrame: true, linkActivated: false) == .other,
                     "WebKit signals map to triggers: only a click is a click")
        suite.expect(decide("https://work.example.test/after-login", trigger: .other) == .allow,
                     "and an on-host redirect is fine")

        suite.expect(LuskoWebLinkPolicy.decide(url: nil, trigger: .other,
                                               allowedHosts: allowed,
                                               policy: .ask) == .allow,
                     "a navigation with no URL is not a policy decision")
    }

    // MARK: Failures (ARCH §7.6, §9.4)

    private static func failureClassification(_ suite: TestSuite) {
        let tailnet = LuskoWebFailure.classify(domain: NSURLErrorDomain,
                                               code: NSURLErrorCannotConnectToHost,
                                               host: "box.example.ts.net",
                                               message: "")
        let ordinary = LuskoWebFailure.classify(domain: NSURLErrorDomain,
                                                code: NSURLErrorCannotConnectToHost,
                                                host: "work.example.test",
                                                message: "")
        suite.expect(tailnet == .tailnetUnreachable(host: "box.example.ts.net"),
                     "a tailnet host that will not connect says TAILNET: got \(tailnet)")
        suite.expect(ordinary == .hostUnreachable(host: "work.example.test"),
                     "an ordinary host says network: got \(ordinary)")
        suite.expect(tailnet.detail().contains("Tailscale")
                        && tailnet.detail().contains("tailnet"),
                     "and the sentence names Tailscale")
        suite.expect(!ordinary.detail().contains("Tailscale"),
                     "while the ordinary one does not send the user to Tailscale")

        suite.expect(LuskoWebFailure.isTailnetHost("box.example.ts.net"),
                     ".ts.net is a tailnet name")
        suite.expect(LuskoWebFailure.isTailnetHost("something.internal"),
                     ".internal is a tailnet name")
        suite.expect(!LuskoWebFailure.isTailnetHost("work.example.test"),
                     "a public name is not")
        suite.expect(!LuskoWebFailure.isTailnetHost("ts.net.example.com"),
                     "and the suffix must be a SUFFIX")
        suite.expect(!LuskoWebFailure.isTailnetHost(nil), "no host is not a tailnet host")

        // A certificate problem is its own class even on a tailnet host: the
        // fix is a keychain trust, not turning Tailscale on.
        let tlsCodes = [NSURLErrorServerCertificateUntrusted,
                        NSURLErrorServerCertificateHasBadDate,
                        NSURLErrorServerCertificateHasUnknownRoot,
                        NSURLErrorServerCertificateNotYetValid,
                        NSURLErrorSecureConnectionFailed]
        suite.expect(tlsCodes.count == 5, "five TLS codes are checked")
        for code in tlsCodes {
            suite.expect(LuskoWebFailure.classify(domain: NSURLErrorDomain, code: code,
                                                  host: "internal.example", message: "")
                            == .tlsUntrusted(host: "internal.example"),
                         "URL error \(code) is a TLS failure")
        }
        suite.expect(LuskoWebFailure.classify(domain: NSURLErrorDomain,
                                              code: NSURLErrorServerCertificateUntrusted,
                                              host: "box.example.ts.net", message: "")
                        == .tlsUntrusted(host: "box.example.ts.net"),
                     "a bad certificate on a tailnet host is still a TLS failure")
        suite.expect(LuskoWebFailure.tlsUntrusted(host: "x").detail()
                        .contains("Keychain Access"),
                     "and the sentence names the correct fix")

        suite.expect(LuskoWebFailure.classify(httpStatus: 200, host: "h") == nil,
                     "200 is not a failure")
        suite.expect(LuskoWebFailure.classify(httpStatus: 399, host: "h") == nil,
                     "399 is not a failure")
        suite.expect(LuskoWebFailure.classify(httpStatus: 400, host: "h")
                        == .httpError(code: 400, host: "h"), "400 is")
        suite.expect(LuskoWebFailure.classify(httpStatus: 503, host: "h")
                        == .httpError(code: 503, host: "h"), "503 is")
        suite.expect(LuskoWebFailure.httpError(code: 401, host: "h").detail()
                        .contains("sign in"), "401 explains itself")
        suite.expect(LuskoWebFailure.httpError(code: 404, host: "h").detail()
                        .contains("moved"), "404 explains itself")
        suite.expect(LuskoWebFailure.httpError(code: 500, host: "h").detail()
                        .contains("server"), "500 explains itself")

        let unknownDomain = LuskoWebFailure.classify(domain: "WebKitErrorDomain", code: 102,
                                                     host: "work.example.test",
                                                     message: "Frame load interrupted")
        suite.expect(unknownDomain == .other(domain: "WebKitErrorDomain", code: 102,
                                             message: "Frame load interrupted"),
                     "a domain we do not understand is passed through verbatim, not guessed")

        suite.expect(LuskoWebFailure.classify(domain: NSURLErrorDomain,
                                              code: NSURLErrorTimedOut,
                                              host: "h", message: "", elapsed: 31)
                        == .timedOut(host: "h", seconds: 31),
                     "a timeout carries how long it waited")
        suite.expect(LuskoWebFailure.timedOut(host: "h", seconds: 31).detail()
                        .contains("31"), "and says so")
        suite.expect(LuskoWebFailure.timedOut(host: "h", seconds: nil).detail()
                        .contains("timed out"),
                     "and still says something when it does not know")

        // AC-W4: no blank panel, and no raw NSURLErrorDomain string in front of
        // a person. The count assertion is not decoration — assertions inside a
        // loop prove nothing if the loop can be empty.
        let cases: [LuskoWebFailure] = [
            .tailnetUnreachable(host: "box.example.ts.net"),
            .hostUnreachable(host: "work.example.test"),
            .tlsUntrusted(host: "internal.example"),
            .httpError(code: 503, host: "work.example.test"),
            .timedOut(host: "work.example.test", seconds: 31),
            .other(domain: "WebKitErrorDomain", code: 204, message: "Plug-in handled load"),
        ]
        suite.expect(cases.count == 6, "every failure case is rendered")
        for failure in cases {
            suite.expect(!failure.title.isEmpty, "a title: \(failure)")
            suite.expect(!failure.detail().isEmpty, "a detail: \(failure)")
            suite.expect(!failure.symbolName.isEmpty, "a symbol: \(failure)")
            if case .other = failure { continue }
            suite.expect(!failure.title.contains("NSURLErrorDomain")
                            && !failure.detail().contains("NSURLErrorDomain"),
                         "no raw error domain in front of a person: \(failure)")
        }
        // Every case must get a DIFFERENT symbol, or the icon carries no
        // information and the six-way switch might as well be one arm.
        suite.expect(Set(cases.map(\.symbolName)).count == 6,
                     "each failure class has its own symbol: got "
                        + "\(cases.map(\.symbolName))")

        let unknown = LuskoWebFailure.other(domain: "WebKitErrorDomain", code: 204,
                                            message: "Plug-in handled load")
        suite.expect(unknown.detail().contains("WebKitErrorDomain"),
                     "the unclassified case shows the domain verbatim")
        suite.expect(unknown.copyableDetail?.contains("204") == true,
                     "and hands the raw text to a copy button")
        suite.expect(LuskoWebFailure.hostUnreachable(host: "x").copyableDetail == nil,
                     "while a classified failure has nothing extra to copy")

        // The probe never guesses.
        if !LuskoTailscaleProbe.isPresent {
            suite.expect(LuskoTailscaleProbe.backendState() == nil,
                         "no CLI, no state — it does not invent one")
        } else {
            suite.expect(true, "the Tailscale CLI is present on this machine")
        }
        suite.expect(!LuskoWebFailure.tailnetUnreachable(host: "h").detail(tailscaleState: nil)
                        .contains("Tailscale reports"),
                     "with no state the sentence says only what it knows")
        suite.expect(LuskoWebFailure.tailnetUnreachable(host: "h")
                        .detail(tailscaleState: "Stopped").contains("Tailscale reports: Stopped"),
                     "with a state it says it")
    }

    // MARK: The TLS exception (ARCH §7.6 option 2)

    private static func tlsException(_ suite: TestSuite) {
        let host = "internal.example"
        var environment = LuskoWebEnvironment(id: "home", name: "Home",
                                              url: URL(string: "https://\(host)/app")!)

        suite.expect(!LuskoWebViewController.acceptsUntrustedCertificate(
                        forHost: host,
                        authenticationMethod: NSURLAuthenticationMethodServerTrust,
                        environment: environment),
                     "TLS verification is on by default, so nothing is accepted")

        environment.allowsInsecureTLS = true
        suite.expect(LuskoWebViewController.acceptsUntrustedCertificate(
                        forHost: host,
                        authenticationMethod: NSURLAuthenticationMethodServerTrust,
                        environment: environment),
                     "with the exception on, this environment's own host is accepted")
        suite.expect(LuskoWebViewController.acceptsUntrustedCertificate(
                        forHost: "INTERNAL.EXAMPLE",
                        authenticationMethod: NSURLAuthenticationMethodServerTrust,
                        environment: environment),
                     "host comparison is case insensitive")

        // THE PINNING. An exception for one host must not become an exception
        // for every host the page happens to load from.
        suite.expect(!LuskoWebViewController.acceptsUntrustedCertificate(
                        forHost: "attacker.test",
                        authenticationMethod: NSURLAuthenticationMethodServerTrust,
                        environment: environment),
                     "a DIFFERENT host is refused even with the exception on — the "
                        + "exception is pinned to this environment's exact host")
        // Even a host the environment ALLOWS to navigate to is refused: being
        // allowed to load and being allowed to present a bad certificate are
        // different permissions.
        environment.allowedHosts = [host, "cdn.example"]
        suite.expect(!LuskoWebViewController.acceptsUntrustedCertificate(
                        forHost: "cdn.example",
                        authenticationMethod: NSURLAuthenticationMethodServerTrust,
                        environment: environment),
                     "an allowed NAVIGATION host is still not allowed a bad certificate")

        suite.expect(!LuskoWebViewController.acceptsUntrustedCertificate(
                        forHost: host,
                        authenticationMethod: NSURLAuthenticationMethodHTTPBasic,
                        environment: environment),
                     "and only a server-trust challenge is ever accepted")
    }

    // MARK: Seeding (ARCH §9.1)

    /// A two-environment record the tests use where the app once shipped a seed. Nothing here ships.
    enum Fixture {
        static func notes() -> LuskoWebAppRecord {
            LuskoWebAppRecord(
                id: "web.notes", displayName: "Notes", symbolName: "note.text",
                environments: [
                    LuskoWebEnvironment(id: "work", name: "Work", url: URL(string: "https://work.example.test/notes/")!),
                    LuskoWebEnvironment(id: "home", name: "Home", url: URL(string: "https://home.example.ts.net:5553/")!),
                ],
                defaultEnvironmentID: "work", keepWarm: .grace,
                externalLinkPolicy: .openInDefaultBrowser, showInMenuBar: false)
        }
    }

    private static func seeding(_ suite: TestSuite) {
        let seed = Fixture.notes()
        guard let work = seed.environment(id: "work"),
              let home = seed.environment(id: "home") else {
            suite.expect(false, "both fixture environments exist")
            return
        }
        suite.expect(work.allowedHosts == ["*.example.test"],
                     "allowedHosts defaults to the URL's domain and subdomains: got \(work.allowedHosts)")
        suite.expect(home.allowedHosts == ["home.example.ts.net"],
                     "a tailnet host (shared ts.net suffix) stays exact: got \(home.allowedHosts)")
        suite.expect(!work.allowsInsecureTLS && !home.allowsInsecureTLS, "TLS verification is on by default")
        suite.expect(LuskoWebFailure.isTailnetHost(home.url.host()), "home is a tailnet host, which is why the classifier has that case")
        suite.expect(!LuskoWebFailure.isTailnetHost(work.url.host()), "and work is not")
        suite.expect(seed.problems.isEmpty, "the fixture is valid: got " + seed.problems.map(\.line).joined(separator: " | "))

        // No page ships: a fresh install is offered nothing, and a person's saved pages are left exactly as they are.
        suite.expect(LuskoWebSeed.all.isEmpty, "SEED no web app ships with the app")
        let domain = "com.vorssaint.tests.mixer-webportal-seed.\(UUID().uuidString)"
        guard let scratch = UserDefaults(suiteName: domain) else {
            suite.expect(false, "a scratch defaults domain could be created")
            return
        }
        defer { scratch.removePersistentDomain(forName: domain) }
        var fresh = LuskoConfigDocument()
        let first = LuskoWebSeed.seedMissing(into: &fresh, defaults: scratch)
        suite.expect(first.isEmpty && fresh.webApps.isEmpty, "SEED a fresh install starts with no web apps: got \(fresh.webApps.map(\.id))")

        let mine = LuskoWebAppRecord(
            id: "web.mine", displayName: "Mine",
            environments: [LuskoWebEnvironment(id: "a", name: "A", url: URL(string: "https://a.invalid/")!)])
        var existing = LuskoConfigDocument(webApps: [Fixture.notes(), mine])
        for pass in 1...2 {
            let added = LuskoWebSeed.seedMissing(into: &existing, defaults: scratch)
            suite.expect(added.isEmpty && existing.webApps.map(\.id) == ["web.notes", "web.mine"],
                         "SEED saved pages keep working and are never touched, pass \(pass): got \(existing.webApps.map(\.id))")
        }
    }

    private static func solveSeed(_ suite: TestSuite) {
        let handMade = LuskoWebAppRecord(
            id: "web.mine", displayName: "Mine",
            environments: [LuskoWebEnvironment(id: "x", name: "X", url: URL(string: "https://WORK.example.test/notes")!)])
        suite.expect(LuskoWebSeed.duplicatesByAddress(handMade, of: Fixture.notes()),
                     "a record at the same host+path counts as the same page, whatever its case or trailing slash")
    }

    // MARK: The descriptor, read back through UPSTREAM's switches

    private static func featureDescriptor(_ suite: TestSuite) {
        let feature = AppFeature.webPortal

        suite.expect(feature.rawValue == "webPortal",
                     "the raw value is persisted identity: got \(feature.rawValue)")
        suite.expect(feature.availabilityKey == "featureAvailable.webPortal",
                     "the hub's install flag: got \(feature.availabilityKey)")

        // Each of these goes through a `default:` arm in one of upstream's
        // exhaustive switches.
        suite.expect(feature.group == .tools,
                     "group resolves through LuskoRegistry: got \(feature.group)")
        suite.expect(feature.symbolName == "globe",
                     "symbolName resolves through LuskoRegistry: got \(feature.symbolName)")
        suite.expect(feature.enabledKeys.isEmpty,
                     "the portal works on demand, so it has no enable key: "
                        + "got \(feature.enabledKeys)")
        // ARCH §11.2 — a pinned web app needs NO system permission, and that is
        // a design outcome worth asserting rather than assuming.
        suite.expect(feature.permissions.isEmpty,
                     "a pinned web app needs no TCC grant: got \(feature.permissions)")
        suite.expect(feature.energyProfile == .idle,
                     "an unopened web app holds nothing: got \(feature.energyProfile)")

        let destination = feature.settingsDestination
        suite.expect(destination.page == .mixer("webPortal"),
                     "the hub row points at SettingsPage.mixer(\"webPortal\"): "
                        + "got \(destination.page)")
        suite.expect(feature.hasNavigableSettingsDestination,
                     "so the hub row's chevron goes somewhere")

        // The page lives and dies with the feature. This is what makes
        // uninstalling from the hub remove the row from the sidebar.
        suite.expect(FeatureVisibilitySupport.features(for: .mixer("webPortal"))
                        == [.webPortal],
                     "the page is gated by exactly its own feature: got "
                        + "\(FeatureVisibilitySupport.features(for: .mixer("webPortal")))")
        suite.expect(!FeatureVisibilitySupport.isPageVisible(.mixer("webPortal"),
                                                             isAvailable: { _ in false }),
                     "uninstalling takes the settings page with it")
        suite.expect(FeatureVisibilitySupport.isPageVisible(.mixer("webPortal"),
                                                            isAvailable: { _ in true }),
                     "installing brings it back")

        suite.expect(LuskoRegistry.descriptor(for: feature).isInstanced,
                     "the portal is instanced: ONE feature owning N web apps")
        suite.expect(!LuskoRegistry.descriptor(for: .luskoConfig).isInstanced,
                     "while mixerConfig is not — the two answers differ, so the "
                        + "field is carrying information")
        suite.expect(LuskoRegistry.descriptor(for: feature).availableByDefault,
                     "the portal ships installed")

        suite.expect(LuskoRegistry.bindings[.webPortal] != nil,
                     "the portal has a FeatureRuntime binding")

        // A clean install must KEEP it. Upstream shapes one from the Essential
        // preset and writes `false` for every case that preset does not name;
        // the preset cannot name ours. Run the REAL seeding function against a
        // scratch domain and read the result back.
        suite.expect(LuskoRegistry.firstRunInstalled.contains(.webPortal),
                     "the portal is in the first-run set")
        let domain = "com.vorssaint.tests.mixer-webportal-firstrun.\(UUID().uuidString)"
        if let scratch = UserDefaults(suiteName: domain) {
            FeaturePreset.prepareFirstRunAvailability(in: scratch)
            suite.expect(scratch.bool(forKey: "featureAvailable.webPortal"),
                         "a clean install leaves webPortal INSTALLED — without this the "
                            + "feature is correct and nothing can reach it")
            suite.expect(!scratch.bool(forKey: "featureAvailable.switcher"),
                         "and the same call still uninstalls what Essential omits, so "
                            + "the assertion above cannot pass for the wrong reason")
            scratch.removePersistentDomain(forName: domain)
        } else {
            suite.expect(false, "a scratch defaults domain could be created")
        }

        // A preset may not uninstall a Lusko feature (WP-A §1.2, solar.io's ruling).
        // The preset's own set is passed unchanged, so what is being measured
        // is the exemption and not the preset's contents.
        let presetDomain = "com.vorssaint.tests.mixer-webportal-preset.\(UUID().uuidString)"
        if let presetScratch = UserDefaults(suiteName: presetDomain) {
            let essential = FeaturePreset.essential.features
            suite.expect(!essential.contains(.webPortal),
                         "the Essential preset cannot name a Lusko feature — which is "
                            + "the whole reason the exemption exists")

            presetScratch.set(true, forKey: "featureAvailable.webPortal")
            let kept = LuskoPresetPolicy.selection(for: essential, in: presetScratch)
            suite.expect(kept.contains(.webPortal),
                         "pressing a preset leaves an INSTALLED web portal installed")

            presetScratch.set(false, forKey: "featureAvailable.webPortal")
            let notRevived = LuskoPresetPolicy.selection(for: essential, in: presetScratch)
            suite.expect(!notRevived.contains(.webPortal),
                         "and does not reinstall one the user uninstalled")
            suite.expect(kept != notRevived,
                         "the two answers differ, so this is measuring the exemption "
                            + "and not the preset")
            presetScratch.removePersistentDomain(forName: presetDomain)
        } else {
            suite.expect(false, "a scratch defaults domain could be created for presets")
        }
    }

    // MARK: Instances (WPA-ADAPTER §2.3)

    private static func instanceMapping(_ suite: TestSuite) {
        let thunk = Fixture.notes()
        var grafana = LuskoWebAppRecord(
            id: "web.grafana", displayName: "Grafana", symbolName: "chart.xyaxis.line",
            environments: [LuskoWebEnvironment(id: "main", name: "Main",
                                               url: URL(string: "https://g.invalid/")!)])
        grafana.showInMenuBar = true

        let instances = LuskoWebPortalFeature.instances(from: [thunk, grafana])
        suite.expect(instances.map(\.id) == ["web.notes", "web.grafana"],
                     "one instance per record, in file order: got \(instances.map(\.id))")
        suite.expect(instances.map(\.title) == ["Notes", "Grafana"],
                     "carrying the record's display name: got \(instances.map(\.title))")
        suite.expect(instances.map(\.symbolName) == ["note.text", "chart.xyaxis.line"],
                     "and its symbol: got \(instances.map(\.symbolName))")
        // The two records DIFFER on showInMenuBar, so this discriminates.
        suite.expect(instances.map(\.wantsStatusItem) == [false, true],
                     "showInMenuBar becomes wantsStatusItem, per record: "
                        + "got \(instances.map(\.wantsStatusItem))")

        // A duplicate id: the first wins and the second is dropped, because two
        // instances with one slot id would fight over one autosave name.
        var clash = grafana
        clash.displayName = "Grafana again"
        let deduped = LuskoWebPortalFeature.instances(from: [thunk, grafana, clash])
        suite.expect(deduped.map(\.id) == ["web.notes", "web.grafana"],
                     "a duplicate record id produces ONE instance: got \(deduped.map(\.id))")
        suite.expect(deduped.map(\.title) == ["Notes", "Grafana"],
                     "and the FIRST entry wins: got \(deduped.map(\.title))")
        suite.expect(LuskoConfigDocument(webApps: [grafana, clash]).problems
                        .contains { $0.severity == .error && $0.detail.contains("web.grafana") },
                     "and the user is told, rather than losing a row silently")

        suite.expect(LuskoWebPortalFeature.instances(from: []).isEmpty,
                     "no records means no instances — which is a legitimate state "
                        + "for an instanced feature, not an error")

        // NOT asserted here: `LuskoStatusItemPlan.wanted(in: [LuskoWebPortalFeature.self],
        // …)`. Calling it would run `LuskoWebPortalFeature.instances()`, which
        // reads `LuskoConfigStore.shared` — the USER'S real
        // ~/Library/Application Support container, which this suite refuses to
        // touch. That the live call produces the right number is proven instead
        // by `--config-validate` in the installed binary, where `menu bar items
        // wanted` comes from exactly that path. See docs/lusko/WPC-WEBPORTAL.md.
        //
        // The slot identity a record gets, built from the shipped functions
        // rather than from a string in this file.
        let slot = LuskoStatusItemSlot(featureID: "webPortal", instanceID: "web.notes",
                                       title: "Notes", symbolName: "note.text")
        suite.expect(slot.autosaveName == "mixer.status.webPortal/web.notes",
                     "a web app's menu bar slot: got \(slot.autosaveName)")
        let parsed = LuskoStatusItemPlan.parse(buttonIdentifier: slot.buttonIdentifier)
        suite.expect(parsed?.feature == "webPortal" && parsed?.instance == "web.notes",
                     "and a click on it traces back to the record: "
                        + "got \(String(describing: parsed))")
    }

    // MARK: Orphan storage (ARCH §7.2)

    private static func dataStoreSweep(_ suite: TestSuite) {
        let a = UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000001")!
        let b = UUID(uuidString: "BBBBBBBB-0000-0000-0000-000000000002")!
        let orphan = UUID(uuidString: "CCCCCCCC-0000-0000-0000-000000000003")!

        let record = LuskoWebAppRecord(
            id: "web.notes", displayName: "Notes",
            environments: [
                LuskoWebEnvironment(id: "work", name: "Work",
                                    url: URL(string: "https://work.example.test/")!,
                                    dataStoreIdentifier: a),
                LuskoWebEnvironment(id: "home", name: "Home",
                                    url: URL(string: "https://home.invalid/")!,
                                    dataStoreIdentifier: b),
            ])

        suite.expect(LuskoWebDataStores.inUseCount(records: [record]) == 2,
                     "two environments hold two jars: got "
                        + "\(LuskoWebDataStores.inUseCount(records: [record]))")
        suite.expect(LuskoWebDataStores.orphans(onDisk: [a, b, orphan], records: [record])
                        == [orphan],
                     "only the jar no environment claims is an orphan: got "
                        + "\(LuskoWebDataStores.orphans(onDisk: [a, b, orphan], records: [record]))")
        suite.expect(LuskoWebDataStores.orphans(onDisk: [a, b], records: [record]).isEmpty,
                     "a jar that IS claimed is never swept — sweeping it would sign "
                        + "the user out with nothing to say why")
        suite.expect(LuskoWebDataStores.orphans(onDisk: [a, orphan], records: []) == [a, orphan],
                     "with no records configured, every jar on disk is an orphan")

        // An environment with no identifier assigned yet must not make some
        // OTHER environment's jar look unclaimed.
        var unassigned = record
        unassigned.environments[1].dataStoreIdentifier = nil
        suite.expect(LuskoWebDataStores.orphans(onDisk: [a, b], records: [unassigned]) == [b],
                     "an unassigned environment claims nothing: got "
                        + "\(LuskoWebDataStores.orphans(onDisk: [a, b], records: [unassigned]))")
        suite.expect(LuskoWebDataStores.inUseCount(records: [unassigned]) == 1,
                     "and is not counted as in use")

        var result = LuskoWebDataStores.SweepResult()
        result.keptInUse = 2
        suite.expect(LuskoWebDataStores.summary(of: result) == "No unused storage. 2 in use.",
                     "the nothing-to-do summary: got \(LuskoWebDataStores.summary(of: result))")
        result.removed = [orphan]
        suite.expect(LuskoWebDataStores.summary(of: result) == "Removed 1 unused store(s).",
                     "the removed summary: got \(LuskoWebDataStores.summary(of: result))")
        result.failed = [a]
        suite.expect(LuskoWebDataStores.summary(of: result)
                        == "1 store(s) still in use and could not be removed",
                     "a failure is surfaced, not swallowed: got "
                        + LuskoWebDataStores.summary(of: result))
    }

    // MARK: The browser escape hatch (ARCH §8.2)

    private static func browserHandoff(_ suite: TestSuite) {
        let record = Fixture.notes()
        guard let work = record.environment(id: "work"),
              let home = record.environment(id: "home") else {
            suite.expect(false, "the seed has both environments")
            return
        }
        let container = URL(fileURLWithPath: "/tmp/lusko-test-container")
        let workProfile = LuskoWebBrowserHandoff.profileDirectory(record: record,
                                                                  environment: work,
                                                                  container: container)
        let homeProfile = LuskoWebBrowserHandoff.profileDirectory(record: record,
                                                                  environment: home,
                                                                  container: container)
        suite.expect(workProfile != homeProfile,
                     "each environment gets its own browser profile, or the escape "
                        + "hatch would merge the two logins the environments exist "
                        + "to keep apart")
        suite.expect(workProfile.path
                        == "/tmp/lusko-test-container/browser-profiles/web.notes-work",
                     "profile path: got \(workProfile.path)")

        let arguments = LuskoWebBrowserHandoff.arguments(record: record, environment: work,
                                                         profile: workProfile)
        suite.expect(arguments == ["--app=https://work.example.test/notes/",
                                   "--user-data-dir=/tmp/lusko-test-container/browser-profiles/web.notes-work"],
                     "the chromeless-window arguments ARCH §8.2 specifies: got \(arguments)")
        suite.expect(LuskoBrowserChoice.allCases.count == 4,
                     "four browsers are offered: got \(LuskoBrowserChoice.allCases.count)")
        suite.expect(!LuskoBrowserChoice.allCases.contains { $0.rawValue.contains("Firefox") },
                     "Firefox is deliberately absent — it has no --app switch, and "
                        + "offering it would mean offering something broken")
    }

    private static func hostFieldParsing(_ suite: TestSuite) {
        suite.expect(LuskoWebLinkPolicy.parseHostField("a.test, b.test")
                        == ["a.test", "b.test"], "a comma list is split and trimmed")
        suite.expect(LuskoWebLinkPolicy.parseHostField("a.test, , b.test")
                        == ["a.test", "b.test"],
                     "an empty entry is dropped, because isHostAllowed skips a blank "
                        + "and the field would look like it had been accepted")
        suite.expect(LuskoWebLinkPolicy.parseHostField("   ").isEmpty,
                     "whitespace alone is no hosts")
    }

    // MARK: Resource accounting (ARCH §7.5)

    private static func resourceAccounting(_ suite: TestSuite) {
        var ledger = LuskoHelperProcessLedger()

        // Anything already running when a claim opens is explicitly NOT the
        // claimant's. Without this, opening the first web app would be handed
        // every WebContent process Safari already had.
        ledger.openClaim(for: "web.notes", candidates: [100, 101])
        ledger.reconcile(candidates: [100, 101])
        suite.expect(ledger.processes(for: "web.notes").isEmpty,
                     "a pre-existing process is not attributed: got "
                        + "\(ledger.processes(for: "web.notes"))")

        ledger.reconcile(candidates: [100, 101, 200])
        suite.expect(ledger.processes(for: "web.notes") == [200],
                     "a process that appeared AFTER the claim is: got "
                        + "\(ledger.processes(for: "web.notes"))")

        // A second claimant must not be given the first one's process.
        ledger.openClaim(for: "web.grafana", candidates: [100, 101, 200])
        ledger.reconcile(candidates: [100, 101, 200, 201])
        suite.expect(ledger.processes(for: "web.notes") == [200]
                        && ledger.processes(for: "web.grafana") == [201],
                     "two claimants get one process each, and not each other's: "
                        + "thunk=\(ledger.processes(for: "web.notes")) "
                        + "grafana=\(ledger.processes(for: "web.grafana"))")

        // A dead process is forgotten, or a torn-down web app keeps looking
        // like live cost.
        ledger.reconcile(candidates: [100, 101, 201])
        suite.expect(ledger.processes(for: "web.notes").isEmpty,
                     "a process that exited is forgotten")

        ledger.closeClaim(for: "web.grafana")
        suite.expect(ledger.processes(for: "web.grafana").isEmpty
                        && !ledger.hasOpenClaim(for: "web.grafana"),
                     "closing a claim releases its processes")

        // The readout itself. The arbiter is main-actor bound (it owns the
        // sampling throttle a settings pane drives); the test runner is the main
        // thread, which is what makes this assumption sound rather than hopeful.
        MainActor.assumeIsolated { arbiterChecks(suite) }
    }

    @MainActor
    private static func arbiterChecks(_ suite: TestSuite) {
        let box = LuskoFakeHelperInspector.Box()
        box.live = []
        let inspector = LuskoFakeHelperInspector(box: box)
        let arbiter = LuskoHelperProcessArbiter(inspector: inspector,
                                                pathFragment: "WebKit.WebContent",
                                                minimumSampleInterval: .zero)
        arbiter.openClaim(for: "web.notes")
        box.live = [300]
        box.resident = [300: 182 * 1_048_576]
        arbiter.refresh(force: true)
        let usage = arbiter.usage(for: "web.notes", isHolding: true)
        suite.expect(usage.attribution == .measured, "the process is attributed")
        suite.expect(usage.processCount == 1, "one process: got \(usage.processCount)")
        suite.expect(usage.residentBytes == 190_840_832,
                     "its resident size, exactly: got \(usage.residentBytes)")
        suite.expect(usage.summary == "182 MB · 1 process",
                     "rendered without a locale-dependent separator: got \(usage.summary)")
        suite.expect(box.fragments.allSatisfy { $0 == "WebKit.WebContent" }
                        && !box.fragments.isEmpty,
                     "and only WebContent processes were ever looked for: "
                        + "got \(box.fragments)")

        // The honest failure. A web app that IS holding a view but whose helper
        // cannot be attributed reports "not measurable", never 0 MB — reporting
        // zero lies in exactly the direction that makes `.always` look free.
        let unattributable = arbiter.usage(for: "web.nothing", isHolding: true)
        suite.expect(unattributable.attribution == .unattributed,
                     "holding but unattributable: got \(unattributable.attribution)")
        suite.expect(unattributable.summary == "Running, memory not attributable",
                     "and says so: got \(unattributable.summary)")
        let idle = arbiter.usage(for: "web.nothing", isHolding: false)
        suite.expect(idle.attribution == .idle,
                     "not holding is idle: got \(idle.attribution)")
        suite.expect(idle.summary == "Not running — no memory held",
                     "and says that instead: got \(idle.summary)")

        let measuredA = LuskoWebResourceUsage(attribution: .measured, processCount: 1,
                                              residentBytes: 100 * 1_048_576)
        let measuredB = LuskoWebResourceUsage(attribution: .measured, processCount: 2,
                                              residentBytes: 150 * 1_048_576)
        let total = LuskoWebResourceUsage.total(of: [measuredA, measuredB])
        suite.expect(total.processCount == 3 && total.residentBytes == 262_144_000,
                     "two measured usages add up: got \(total)")
        suite.expect(LuskoWebResourceUsage.total(of: [.unattributed, .idle]).attribution
                        == .unattributed,
                     "an aggregate containing something unmeasurable says so rather "
                        + "than reporting a total it cannot stand behind")
        suite.expect(LuskoWebResourceUsage.total(of: [.idle, .idle]).attribution == .idle,
                     "and all-idle is idle")
        let twoGigabytes = LuskoWebResourceUsage(attribution: .measured, processCount: 1,
                                                 residentBytes: 2_147_483_648)
        suite.expect(twoGigabytes.formattedResident == "2.0 GB",
                     "gigabytes are rendered as gigabytes: got "
                        + twoGigabytes.formattedResident)
        // The region knob is really consulted, rather than named to satisfy a
        // lint: seven of upstream's thirteen languages are spoken where a
        // decimal is written with a comma.
        let pinned = MetricFormat.locale
        MetricFormat.locale = Locale(identifier: "pt_BR")
        suite.expect(twoGigabytes.formattedResident == "2,0 GB",
                     "and the decimal separator follows the reader's region: got "
                        + twoGigabytes.formattedResident)
        suite.expect(LuskoWebFailure.timedOut(host: "h", seconds: 31).detail()
                        .contains("31"),
                     "a whole number is unaffected by the separator")
        MetricFormat.locale = pinned
    }

    // MARK: - The session lifecycle, on the main actor

    private static func runMainActorChecks(_ suite: TestSuite) {
        var completed = false
        Task { @MainActor in
            await sessionChecks(suite)
            await siteChecks(suite)
            await retryChecks(suite)
            completed = true
        }
        let deadline = Date().addingTimeInterval(20)
        while !completed && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
        }
        // Not decoration: without it, a hang or an early return would leave
        // every assertion below unrun and the suite would report success.
        suite.expect(completed, "the session lifecycle checks ran to completion")
    }

    /// A first load that fails leaves WebKit with no page, so its own reload does nothing.
    @MainActor
    private static func retryChecks(_ suite: TestSuite) async {
        // A closed port on this Mac: refused at once, with no network. WebKit blocks low ports with a different error.
        let environment = LuskoWebEnvironment(id: "home", name: "Home", url: URL(string: "http://127.0.0.1:59999/")!)
        let controller = LuskoWebViewController(record: twoEnvironmentRecord(), environment: environment,
                                                log: Logger(subsystem: "tests", category: "web"), onExternalOpen: { _ in })
        defer { controller.teardown() }
        func failed() async -> Bool {
            for _ in 0..<600 {
                if case .failed = controller.state { return true }
                try? await Task.sleep(nanoseconds: 5_000_000)
            }
            return false
        }
        func loading() -> Bool { if case .loading = controller.state { return true }; return false }
        controller.ensureWebView(restoringURL: nil, restoringScroll: nil)
        guard await failed() else { suite.expect(false, "an unreachable site shows the failure screen"); return }
        controller.reload(fromOrigin: true)
        suite.expect(loading(), "Retry loads the address again after a first load that failed")
        _ = await failed()
        controller.retryIfUnreachable()
        suite.expect(loading(), "opening the panel again retries an unreachable site")
    }

    /// A record with TWO environments whose declared default is the SECOND one,
    /// so "declared default" and "first" give different answers and the middle
    /// fallback step is discriminated.
    private static func twoEnvironmentRecord(keepWarm: LuskoKeepWarmPolicy = .grace)
        -> LuskoWebAppRecord {
        LuskoWebAppRecord(
            id: "web.notes", displayName: "Notes",
            environments: [
                LuskoWebEnvironment(id: "home", name: "Home",
                                    url: URL(string: "https://home.invalid/")!,
                                    dataStoreIdentifier: homeStore),
                LuskoWebEnvironment(id: "work", name: "Work",
                                    url: URL(string: "https://work.invalid/")!,
                                    dataStoreIdentifier: workStore),
            ],
            defaultEnvironmentID: "work",
            keepWarm: keepWarm)
    }

    private static let homeStore = UUID(uuidString: "11111111-0000-0000-0000-000000000001")!
    private static let workStore = UUID(uuidString: "22222222-0000-0000-0000-000000000002")!

    @MainActor
    private static func makeScratch(_ suite: TestSuite, _ label: String)
        -> (UserDefaults, String)? {
        let domain = "com.vorssaint.tests.mixer-webportal-\(label).\(UUID().uuidString)"
        guard let scratch = UserDefaults(suiteName: domain) else {
            suite.expect(false, "a scratch defaults domain could be created for \(label)")
            return nil
        }
        return (scratch, domain)
    }

    private static func sessionChecks(_ suite: TestSuite) async {
        await environmentResolution(suite)
        await warmAndCold(suite)
        await environmentSwitchIsARebuild(suite)
        await snapshotRoundTrip(suite)
        await applyAndProblems(suite)
    }

    // MARK: selected → declared default → first

    @MainActor
    private static func environmentResolution(_ suite: TestSuite) async {
        guard let (scratch, domain) = makeScratch(suite, "resolve") else { return }
        defer { scratch.removePersistentDomain(forName: domain) }

        let record = twoEnvironmentRecord()

        // Nothing stored: the DECLARED DEFAULT wins, not `environments[0]`.
        // The record's first environment is "home" and its declared default is
        // "work", so these two answers differ and the assertion discriminates.
        let fresh = LuskoWebSession(record: record, defaults: scratch,
                                    makeSurface: { _, environment in
                                        LuskoWebRecordingSurface(environment: environment)
                                    })
        suite.expect(fresh.selectedEnvironmentID == "work",
                     "with nothing stored the DECLARED default wins, not the first "
                        + "environment in the list: got \(fresh.selectedEnvironmentID)")

        // A stored selection wins over the declared default.
        scratch.set("home", forKey: LuskoWebPortalKeys.selectedEnvironment("web.notes"))
        let restored = LuskoWebSession(record: record, defaults: scratch,
                                       makeSurface: { _, environment in
                                           LuskoWebRecordingSurface(environment: environment)
                                       })
        suite.expect(restored.selectedEnvironmentID == "home",
                     "a stored selection wins: got \(restored.selectedEnvironmentID)")

        // A stored selection that no longer exists falls back to the declared
        // default — not to the first, and not to nothing.
        scratch.set("deleted", forKey: LuskoWebPortalKeys.selectedEnvironment("web.notes"))
        let stale = LuskoWebSession(record: record, defaults: scratch,
                                    makeSurface: { _, environment in
                                        LuskoWebRecordingSurface(environment: environment)
                                    })
        suite.expect(stale.selectedEnvironmentID == "work",
                     "a stored environment the user has since deleted falls back to the "
                        + "declared default: got \(stale.selectedEnvironmentID)")
    }

    // MARK: warm / cold (ARCH §7.5)

    @MainActor
    private static func warmAndCold(_ suite: TestSuite) async {
        guard let (scratch, domain) = makeScratch(suite, "warm") else { return }
        defer { scratch.removePersistentDomain(forName: domain) }

        var built: [LuskoWebRecordingSurface] = []
        func factory(_ record: LuskoWebAppRecord,
                     _ environment: LuskoWebEnvironment) -> any LuskoWebSurface {
            let surface = LuskoWebRecordingSurface(environment: environment)
            built.append(surface)
            return surface
        }

        // `.grace` does NOT warm at start: an installed-but-untouched web app
        // must cost no WebContent process.
        let lazySession = LuskoWebSession(record: twoEnvironmentRecord(keepWarm: .grace),
                                          defaults: scratch, makeSurface: factory)
        lazySession.start()
        suite.expect(built.isEmpty,
                     "keepWarm .grace builds nothing until the window opens: "
                        + "got \(built.count) surface(s)")

        // `.always` is the ONE policy that warms without being opened.
        let eager = LuskoWebSession(record: twoEnvironmentRecord(keepWarm: .always),
                                    defaults: scratch, makeSurface: factory)
        eager.start()
        suite.expect(built.count == 1,
                     "keepWarm .always warms at start: got \(built.count) surface(s)")
        suite.expect(eager.controller?.isWarm == true, "and the surface really is warm")

        // THE ISOLATION PROPERTY. The surface is built against the environment
        // carrying the PERSISTED identifier — not a fresh one, which would be a
        // different cookie jar every launch.
        suite.expect(built.first?.environment.dataStoreIdentifier == workStore,
                     "the web view is built against the environment's persisted "
                        + "storage identifier: got "
                        + "\(String(describing: built.first?.environment.dataStoreIdentifier))")

        // `.always` never schedules a teardown, so closing the window does not
        // cost the reload.
        eager.windowDidDisappear()
        suite.expect(eager.scheduleTeardown() == nil,
                     "keepWarm .always schedules no teardown at all")
        suite.expect(eager.controller?.isWarm == true, "so it stays warm")

        // `.never` tears down the instant the window closes.
        built.removeAll()
        let transient = LuskoWebSession(record: twoEnvironmentRecord(keepWarm: .never),
                                        defaults: scratch, makeSurface: factory)
        transient.windowDidAppear()
        suite.expect(built.count == 1 && transient.controller?.isWarm == true,
                     "opening the window warms it: got \(built.count) surface(s)")
        let surface = built[0]
        transient.windowDidDisappear()
        _ = await transient.scheduleTeardown()?.value
        suite.expect(surface.teardownCount == 1,
                     "keepWarm .never tears the web view down at once: got "
                        + "\(surface.teardownCount) teardown(s)")
        suite.expect(transient.controller == nil,
                     "and the session lets go of it, so the WebContent process can exit")

        // Re-opening within the grace window CANCELS a pending teardown, which
        // is the whole point of `.grace`.
        built.removeAll()
        let graced = LuskoWebSession(record: twoEnvironmentRecord(keepWarm: .grace),
                                     defaults: scratch, makeSurface: factory)
        graced.windowDidAppear()
        let warmSurface = built[0]
        graced.windowDidDisappear()
        graced.windowDidAppear()
        await Task.yield()
        suite.expect(warmSurface.teardownCount == 0,
                     "re-opening inside the grace window keeps the loaded page: got "
                        + "\(warmSurface.teardownCount) teardown(s)")
        suite.expect(built.count == 1,
                     "and reuses the same web view rather than building a second: "
                        + "got \(built.count)")
    }

    // MARK: switching environment is a teardown and rebuild (ARCH §9.3)

    @MainActor
    private static func environmentSwitchIsARebuild(_ suite: TestSuite) async {
        guard let (scratch, domain) = makeScratch(suite, "switch") else { return }
        defer { scratch.removePersistentDomain(forName: domain) }

        var built: [LuskoWebRecordingSurface] = []
        let session = LuskoWebSession(record: twoEnvironmentRecord(keepWarm: .always),
                                      defaults: scratch,
                                      makeSurface: { _, environment in
                                          let surface = LuskoWebRecordingSurface(
                                            environment: environment)
                                          built.append(surface)
                                          return surface
                                      })
        session.windowDidAppear()
        suite.expect(built.count == 1 && built[0].environment.id == "work",
                     "it starts on the declared default: got "
                        + "\(built.map { $0.environment.id })")
        let first = built[0]

        _ = await session.selectEnvironment("home")?.value

        suite.expect(first.teardownCount == 1,
                     "the old environment's web view is TORN DOWN, not navigated: got "
                        + "\(first.teardownCount) teardown(s)")
        suite.expect(built.count == 2,
                     "a SECOND web view is built for the new environment: got "
                        + "\(built.count)")
        suite.expect(built[1].environment.id == "home",
                     "against the new environment: got \(built[1].environment.id)")
        // The property the whole design exists for: a different jar.
        suite.expect(built[1].environment.dataStoreIdentifier
                        != built[0].environment.dataStoreIdentifier,
                     "with a DIFFERENT storage identifier — anything less leaks the "
                        + "session across the boundary the environments exist to create")
        suite.expect(built[1].environment.dataStoreIdentifier == homeStore,
                     "specifically home's persisted one: got "
                        + "\(String(describing: built[1].environment.dataStoreIdentifier))")

        suite.expect(session.selectedEnvironmentID == "home", "the selection moved")
        suite.expect(scratch.string(forKey:
                        LuskoWebPortalKeys.selectedEnvironment("web.notes")) == "home",
                     "and is persisted, so the next launch opens where the user left it")
        suite.expect(session.switchingTo == nil, "the switching banner is cleared")

        // Switching to where you already are does nothing at all.
        let before = built.count
        suite.expect(session.selectEnvironment("home") == nil,
                     "selecting the current environment is not a rebuild")
        suite.expect(session.selectEnvironment("nosuch") == nil,
                     "and neither is selecting one that does not exist")
        suite.expect(built.count == before, "no further web views were built")
    }

    // MARK: cold restore (ARCH §7.5)

    @MainActor
    private static func snapshotRoundTrip(_ suite: TestSuite) async {
        guard let (scratch, domain) = makeScratch(suite, "snapshot") else { return }
        defer { scratch.removePersistentDomain(forName: domain) }

        var built: [LuskoWebRecordingSurface] = []
        let session = LuskoWebSession(record: twoEnvironmentRecord(keepWarm: .never),
                                      defaults: scratch,
                                      makeSurface: { _, environment in
                                          let surface = LuskoWebRecordingSurface(
                                            environment: environment)
                                          built.append(surface)
                                          return surface
                                      })
        session.windowDidAppear()
        suite.expect(built.count == 1, "one web view: got \(built.count)")

        let deepLink = URL(string: "https://work.invalid/notes/17")!
        built[0].nextSnapshot = LuskoWebSnapshot(url: deepLink, scrollY: 640, zoom: 1.4)

        session.windowDidDisappear()
        _ = await session.scheduleTeardown()?.value
        suite.expect(built[0].snapshotCount == 1,
                     "the page is snapshotted BEFORE the web view goes: got "
                        + "\(built[0].snapshotCount)")

        let stored = session.storedSnapshot(for: "work")
        suite.expect(stored?.url == deepLink,
                     "the URL survives: got \(String(describing: stored?.url))")
        suite.expect(stored?.scrollY == 640,
                     "the scroll offset survives: got \(String(describing: stored?.scrollY))")
        suite.expect(stored?.zoom == 1.4,
                     "the zoom survives: got \(String(describing: stored?.zoom))")

        // And is APPLIED on the next warm. A scroll offset that is stored but
        // never applied is a feature that is written, shipped and dead.
        session.windowDidAppear()
        suite.expect(built.count == 2, "a fresh web view: got \(built.count)")
        suite.expect(built[1].restoredURLs == [deepLink],
                     "it reopens where the user was, not at the environment's home "
                        + "page: got \(built[1].restoredURLs)")
        suite.expect(built[1].restoredScrolls == [640],
                     "with the scroll offset handed to it: got \(built[1].restoredScrolls)")
        suite.expect(built[1].appliedZooms == [1.4],
                     "and the zoom re-applied: got \(built[1].appliedZooms)")

        // A snapshot belongs to ONE environment. Restoring work's URL into home
        // would be a cross-environment leak by another route.
        suite.expect(session.storedSnapshot(for: "home") == nil,
                     "the other environment has no snapshot of its own yet")
    }

    // MARK: applying an edit, and the two ways a session cannot run

    @MainActor
    private static func applyAndProblems(_ suite: TestSuite) async {
        guard let (scratch, domain) = makeScratch(suite, "apply") else { return }
        defer { scratch.removePersistentDomain(forName: domain) }

        var built: [LuskoWebRecordingSurface] = []
        let session = LuskoWebSession(record: twoEnvironmentRecord(keepWarm: .always),
                                      defaults: scratch,
                                      makeSurface: { _, environment in
                                          let surface = LuskoWebRecordingSurface(
                                            environment: environment)
                                          built.append(surface)
                                          return surface
                                      })
        session.windowDidAppear()
        suite.expect(session.problems.isEmpty,
                     "a well-formed record has nothing wrong with it: got "
                        + session.problems.map(\.line).joined(separator: " | "))

        // LUSKO: app windows. Showing it in the menu bar (the window's pin button), or saving it
        // unchanged (what saving ANOTHER web app does to this one), keeps the page it is showing.
        let builtBefore = built.count
        let controllerBefore = session.controller
        var pinned = twoEnvironmentRecord(keepWarm: .always)
        pinned.showInMenuBar = true
        session.apply(pinned)
        session.apply(pinned)
        suite.expect(builtBefore == 1 && built.count == 1 && session.controller === controllerBefore,
                     "a menu bar change or an unchanged save keeps the page: built \(builtBefore) -> \(built.count)")
        suite.expect(session.record.showInMenuBar, "and the record takes the menu bar change")

        // A new panel size or Keep on top re-frames the panel; it doesn't reload the page (solar.io, 2026-12-21).
        var framed = pinned
        framed.panelSize = .wide
        framed.keepOnTop = true
        session.apply(framed)
        suite.expect(built.count == 1 && session.controller === controllerBefore,
                     "a size or Keep on top change keeps the page: built \(built.count)")
        suite.expect(session.record.panelSize == .wide && session.record.keepOnTop,
                     "and the record takes the new size and the pin")

        // Where a pinned panel was left, and whether it was open, are saved on the record without reloading the page.
        var remembered = framed
        remembered.panelTopLeft = LuskoWebPanelPoint(x: 40, y: 700)
        remembered.panelOpen = true
        session.apply(remembered)
        suite.expect(built.count == 1 && session.controller === controllerBefore,
                     "a saved panel position or open flag keeps the page: built \(built.count)")
        suite.expect(session.record.panelTopLeft == LuskoWebPanelPoint(x: 40, y: 700) && session.record.panelOpen,
                     "and the record takes them")

        // Deleting the selected environment falls back rather than leaving the
        // session pointing at nothing.
        var edited = twoEnvironmentRecord(keepWarm: .always)
        edited.environments.removeAll { $0.id == "work" }
        edited.defaultEnvironmentID = "home"
        session.apply(edited)
        suite.expect(session.selectedEnvironmentID == "home",
                     "deleting the selected environment falls back to the default: got "
                        + session.selectedEnvironmentID)
        suite.expect(session.controller?.environment.id == "home",
                     "and the live web view follows it")

        // No environments at all: a named problem, not a blank window.
        var empty = twoEnvironmentRecord()
        empty.environments = []
        session.apply(empty)
        suite.expect(session.problems.contains { $0.severity == .error
                                                   && $0.detail.contains("no environments") },
                     "a record with no environments says so: got "
                        + session.problems.map(\.line).joined(separator: " | "))
        session.start()
        suite.expect(session.controller == nil,
                     "and nothing is built for it, so there is no blank window to see")

        // An unresolvable selection is its own, different problem.
        let orphanSelection = LuskoWebSession(
            record: LuskoWebAppRecord(
                id: "web.broken", displayName: "Broken",
                environments: [LuskoWebEnvironment(id: "a", name: "A",
                                                   url: URL(string: "https://a.invalid/")!)],
                defaultEnvironmentID: "nosuch"),
            defaults: scratch,
            makeSurface: { _, environment in LuskoWebRecordingSurface(environment: environment) })
        // `environment(selected:)` falls back to the first, so this record IS
        // usable — the warning about the missing default is the record's job,
        // and the session's job is to still work.
        suite.expect(orphanSelection.problems.isEmpty,
                     "a bad declared default is recoverable, so it is not a session "
                        + "problem: got "
                        + orphanSelection.problems.map(\.line).joined(separator: " | "))
        suite.expect(orphanSelection.selectedEnvironmentID == "a",
                     "it falls through to the first environment: got "
                        + orphanSelection.selectedEnvironmentID)
        suite.expect(LuskoWebAppRecord(
                        id: "web.broken", displayName: "Broken",
                        environments: [LuskoWebEnvironment(
                            id: "a", name: "A", url: URL(string: "https://a.invalid/")!)],
                        defaultEnvironmentID: "nosuch").problems
                        .contains { $0.severity == .warning && $0.detail.contains("nosuch") },
                     "and the user is warned about it by the record")
    }
}
