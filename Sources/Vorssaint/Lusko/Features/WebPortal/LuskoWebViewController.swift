// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-C. Owns one `WKWebView` for ONE environment of ONE web app.
//
// Ported from `Sources/LuskoModules/WebPortal/WebViewController.swift`
// (ARCH §7.2-§7.6). Rebuilt from scratch when the environment changes, because
// switching environment is a TEARDOWN AND REBUILD, not a navigation (ARCH
// §9.3): anything less leaks session state across the boundary the environments
// exist to create.
//
// EVERY API USED HERE WAS CHECKED against the deployment target this fork
// actually ships (`arm64-apple-macosx14.0`, `build.sh:66`) rather than the
// macOS 26 the pre-fork code was written for:
// `WKWebsiteDataStore(forIdentifier:)` is 14.0+, `pageZoom` 11.0+,
// `customUserAgent` 10.11+, `allowsBackForwardNavigationGestures` 10.11+,
// `isInspectable` 13.3+. Measured, by type-checking this file at that target.
// No availability shim is needed and none is present.

import Foundation
import WebKit
import AppKit
import os

/// What the portal is showing. ARCH §7.4 — four states, each a named view.
/// **No blank panel is acceptable in any state.**
enum LuskoWebLoadState: Equatable, Sendable {
    case idle
    case loading(URL)
    case ready
    case failed(LuskoWebFailure)
    case blocked(URL)
}

/// URL, scroll offset and zoom, for a cold restore (ARCH §7.5).
///
/// Three boring inspectable values rather than `WKWebView.interactionState`'s
/// opaque blob, which is deferred deliberately: the boring thing is the one you
/// can read in `defaults read` when it misbehaves.
struct LuskoWebSnapshot: Codable, Sendable, Equatable {
    var url: URL?
    var scrollY: Double
    var zoom: Double

    init(url: URL? = nil, scrollY: Double = 0, zoom: Double = 1) {
        self.url = url
        self.scrollY = scrollY
        self.zoom = zoom
    }
}

/// What a session needs from a live web view.
///
/// It exists so the warm/cold lifecycle in `LuskoWebSession` — which is where
/// the interesting decisions live — is testable without a `WKWebView`, a
/// network or a window. The SHIPPED implementation is
/// `LuskoWebViewController`; a test supplies a recorder. The session under test
/// is the real one either way, which is the distinction between a seam and a
/// replica.
@MainActor
protocol LuskoWebSurface: AnyObject {
    var environment: LuskoWebEnvironment { get }
    var isWarm: Bool { get }
    var state: LuskoWebLoadState { get }
    func ensureWebView(restoringURL: URL?, restoringScroll: Double?)
    func teardown()
    func snapshot() async -> LuskoWebSnapshot
    func setZoom(_ zoom: Double)
}

@MainActor
@Observable
final class LuskoWebViewController: NSObject, LuskoWebSurface {

    private(set) var state: LuskoWebLoadState = .idle
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var pageTitle: String?
    private(set) var currentURL: URL?
    /// True when this environment has TLS verification switched off. Drives the
    /// undismissable warning strip (ARCH §7.6).
    private(set) var isTLSVerificationDisabled = false
    /// The page's `<meta name="theme-color">` for the current appearance, or
    /// nil when it declares none. Drives the title bar (`LuskoWebChromeStyle`).
    private(set) var themeColor: LuskoWebRGB?
    /// The page's icon, as image bytes, once it has been fetched.
    private(set) var iconData: Data?
    /// The document the icon was fetched for, so a same-page navigation (a
    /// single-page app changing route) does not refetch it.
    private var iconOrigin: String?
    /// Set once this web view has been given the keyboard (`focusPageOnFirstLoad`).
    private var didFocusPage = false

    let environment: LuskoWebEnvironment
    let record: LuskoWebAppRecord

    private var webView: WKWebView?
    private var navigationStart: Date?
    /// The address behind the failure screen. A page that never loaded has nothing for WebKit to reload.
    private var failedURL: URL?
    /// Applied once, on the next successful load. A scroll offset that is
    /// stored but never applied is a feature that is written, shipped and dead.
    private var pendingScrollRestore: Double?
    private var observations: [NSKeyValueObservation] = []
    /// Open sign-in popups; closed with the site's window.
    fileprivate var popups: [LuskoWebPopup] = []
    private let log: Logger
    private let onExternalOpen: (URL) -> Void

    init(record: LuskoWebAppRecord,
         environment: LuskoWebEnvironment,
         log: Logger,
         onExternalOpen: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }) {
        self.record = record
        self.environment = environment
        self.log = log
        self.onExternalOpen = onExternalOpen
        self.isTLSVerificationDisabled = environment.allowsInsecureTLS
        super.init()
    }

    // MARK: - Lifecycle

    /// Builds the web view if it is not already built. Cheap to call.
    @discardableResult
    func ensureWebViewReturningView(restoringURL restored: URL?,
                                    restoringScroll scroll: Double? = nil) -> WKWebView {
        if let webView { return webView }
        pendingScrollRestore = scroll

        let configuration = WKWebViewConfiguration()

        // ARCH §7.2 — Apple's own isolation primitive, ONE STORE PER
        // ENVIRONMENT. We do not roll our own cookie jar, and we do not use a
        // non-persistent store, which would lose the login on every relaunch —
        // the opposite of what a pinned app is for.
        //
        // The identifier is read from the record; it is generated ONCE by
        // `LuskoConfigDocument.assignMissingDataStoreIdentifiers` and written
        // back to disk. A value regenerated here would be a different jar every
        // launch, and the user would be silently signed out every time. If it
        // is nil something upstream of us failed to persist it, and the honest
        // thing is the default store rather than a fresh random one that looks
        // like it worked.
        if let identifier = environment.dataStoreIdentifier {
            configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: identifier)
        } else {
            log.error("""
                no dataStoreIdentifier for \(self.environment.id, privacy: .public); \
                falling back to the shared store, so this environment is NOT isolated
                """)
        }

        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
        view.customUserAgent = record.userAgent.stringValue
        view.pageZoom = CGFloat(LuskoWebViewController.clampZoom(record.zoom))

        // ARCH §7.3 — without the inspector, diagnosing a broken internal web
        // app inside Mixer means guessing.
        #if DEBUG
        view.isInspectable = true
        #else
        view.isInspectable =
            UserDefaults.standard.bool(forKey: LuskoWebPortalKeys.inspectorEnabled)
        #endif

        observations = [
            view.observe(\.canGoBack, options: [.initial, .new]) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.canGoBack = view.canGoBack }
            },
            view.observe(\.canGoForward, options: [.initial, .new]) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.canGoForward = view.canGoForward }
            },
            view.observe(\.title, options: [.new]) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.pageTitle = view.title }
            },
            view.observe(\.url, options: [.new]) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.currentURL = view.url }
            },
            // Changes when the system appearance flips, because a page can
            // publish a different theme colour for light and dark.
            view.observe(\.themeColor, options: [.initial, .new]) { [weak self] view, _ in
                MainActor.assumeIsolated {
                    let color = LuskoWebRGB(view.themeColor)
                    if self?.themeColor != color { self?.themeColor = color }
                }
            },
        ]

        webView = view
        load(restored ?? environment.url)
        return view
    }

    func ensureWebView(restoringURL restored: URL?, restoringScroll scroll: Double?) {
        _ = ensureWebViewReturningView(restoringURL: restored, restoringScroll: scroll)
    }

    /// ARCH §7.5 — drops the web view so its `com.apple.WebKit.WebContent`
    /// process can exit. The caller snapshots what it needs first.
    func teardown() {
        popups.forEach { $0.close() }
        popups = []
        observations.forEach { $0.invalidate() }
        observations = []
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView?.uiDelegate = nil
        webView?.removeFromSuperview()
        webView = nil
        didFocusPage = false
        state = .idle
        log.debug("web view torn down for \(self.environment.id, privacy: .public)")
    }

    var isWarm: Bool { webView != nil }

    /// The live web view, for the `NSViewRepresentable` that hosts it.
    var currentWebView: WKWebView? { webView }

    // MARK: - Navigation

    func load(_ url: URL) {
        guard let webView else { return }
        navigationStart = Date()
        state = .loading(url)
        webView.load(URLRequest(url: url))
    }

    func reload(fromOrigin: Bool = false) {
        guard let webView else { return }
        if case .failed = state {
            load(failedURL ?? currentURL ?? environment.url)
            return
        }
        navigationStart = Date()
        if fromOrigin {
            // The one that actually helps when an internal app has shipped new
            // assets (ARCH §7.3).
            webView.reloadFromOrigin()
        } else {
            webView.reload()
        }
    }

    /// Opening the panel again tries once more when the site could not be reached, so an error from a Mac
    /// that was asleep or offline does not stay on screen.
    func retryIfUnreachable() {
        guard case .failed(let failure) = state else { return }
        switch failure {
        case .hostUnreachable, .tailnetUnreachable, .timedOut: reload()
        case .tlsUntrusted, .httpError, .other: break
        }
    }

    func goBack()    { webView?.goBack() }
    func goForward() { webView?.goForward() }

    /// 0.5 … 3.0, the range `LuskoWebAppRecord.problems` warns about.
    static func clampZoom(_ zoom: Double) -> Double { min(max(zoom, 0.5), 3.0) }

    func setZoom(_ zoom: Double) {
        webView?.pageZoom = CGFloat(LuskoWebViewController.clampZoom(zoom))
    }

    var zoom: Double { webView.map { Double($0.pageZoom) } ?? record.zoom }

    /// Restores the loading state after the user dismisses a `blocked` screen.
    func resume() {
        guard case .blocked = state else { return }
        state = webView?.url == nil ? .idle : .ready
    }

    func openExternally(_ url: URL) {
        onExternalOpen(url)
        resume()
    }

    func snapshot() async -> LuskoWebSnapshot {
        let scroll = await scrollOffset()
        return LuskoWebSnapshot(url: webView?.url, scrollY: scroll, zoom: zoom)
    }

    private func scrollOffset() async -> Double {
        guard let webView else { return 0 }
        return await withCheckedContinuation { continuation in
            webView.evaluateJavaScript("window.scrollY") { value, _ in
                continuation.resume(returning: (value as? NSNumber)?.doubleValue ?? 0)
            }
        }
    }

    /// Asks the page which icons it declares (manifest included), picks one
    /// and fetches it from inside the page. Once per origin: a single-page app
    /// that changes route does not refetch.
    private func refreshIcon(_ webView: WKWebView) {
        guard let url = webView.url, let host = url.host() else { return }
        let origin = "\(url.scheme ?? "")://\(host):\(url.port ?? 0)"
        guard origin != iconOrigin else { return }
        iconOrigin = origin
        Task { [weak self, weak webView] in
            guard let webView else { return }
            let listed = try? await webView.callAsyncJavaScript(
                LuskoWebIconPicker.candidatesScript, arguments: [:], contentWorld: .defaultClient)
            let candidates = (listed as? String)
                .flatMap { $0.data(using: .utf8) }
                .flatMap { try? JSONDecoder().decode([LuskoWebIconCandidate].self, from: $0) } ?? []
            var tries: [URL] = []
            if let best = LuskoWebIconPicker.best(candidates, base: url) { tries.append(best) }
            if let fallback = URL(string: "/favicon.ico", relativeTo: url)?.absoluteURL { tries.append(fallback) }
            for target in tries {
                let fetched = try? await webView.callAsyncJavaScript(
                    LuskoWebIconPicker.fetchScript, arguments: ["url": target.absoluteString],
                    contentWorld: .defaultClient)
                if let base64 = fetched as? String, let data = Data(base64Encoded: base64), data.starts(with: [0x89, 0x50, 0x4E, 0x47]),
                   NSImage(data: data) != nil {
                    self?.iconData = data
                    return
                }
            }
        }
    }

    func restoreScroll(_ offset: Double) {
        guard offset > 0, let webView else { return }
        webView.evaluateJavaScript("window.scrollTo(0, \(offset))")
    }
}

// MARK: - WKNavigationDelegate

extension LuskoWebViewController: WKNavigationDelegate {

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction)
        async -> WKNavigationActionPolicy {
        let trigger = LuskoWebLinkPolicy.trigger(
            hasTargetFrame: navigationAction.targetFrame != nil,
            linkActivated: navigationAction.navigationType == .linkActivated)

        let decision = LuskoWebLinkPolicy.decide(url: navigationAction.request.url,
                                                 trigger: trigger,
                                                 allowedHosts: environment.allowedHosts,
                                                 policy: record.externalLinkPolicy)

        switch decision {
        case .allow:
            return .allow
        case .openExternally(let url):
            log.info("external link → default browser: \(url.absoluteString, privacy: .public)")
            onExternalOpen(url)
            return .cancel
        case .block(let url):
            state = .blocked(url)
            return .cancel
        }
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationResponse: WKNavigationResponse)
        async -> WKNavigationResponsePolicy {
        guard navigationResponse.isForMainFrame,
              let response = navigationResponse.response as? HTTPURLResponse,
              let failure = LuskoWebFailure.classify(httpStatus: response.statusCode,
                                                     host: response.url?.host())
        else { return .allow }

        failedURL = response.url
        state = .failed(failure)
        return .cancel
    }

    func webView(_ webView: WKWebView,
                 didStartProvisionalNavigation navigation: WKNavigation!) {
        navigationStart = Date()
        if let url = webView.url { state = .loading(url) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        state = .ready
        currentURL = webView.url
        pageTitle = webView.title

        if let offset = pendingScrollRestore {
            pendingScrollRestore = nil
            restoreScroll(offset)
        }
        refreshIcon(webView)
        focusPageOnFirstLoad(webView)
    }

    /// The page, not the title bar, takes the keyboard when a web app opens.
    /// Without this, with Full Keyboard Access on, the window's first key view
    /// is the bar's first button and typing goes nowhere. Once per web view,
    /// so a later navigation never steals focus from where the user put it.
    private func focusPageOnFirstLoad(_ webView: WKWebView) {
        guard !didFocusPage, let window = webView.window else { return }
        didFocusPage = true
        if let responder = window.firstResponder as? NSView, responder.isDescendant(of: webView) { return }
        window.makeFirstResponder(webView)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!,
                 withError error: any Error) {
        recordFailure(error)
    }

    func webView(_ webView: WKWebView,
                 didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: any Error) {
        recordFailure(error)
    }

    private func recordFailure(_ error: any Error) {
        let nsError = error as NSError

        // A cancelled navigation is what our own link policy does on EVERY
        // external link. Reporting it as a failure would paint an error screen
        // every time the user clicks through to their browser.
        if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorCancelled {
            return
        }

        failedURL = nsError.userInfo[NSURLErrorFailingURLErrorKey] as? URL

        let host = failedURL?.host()
            ?? currentURL?.host()
            ?? environment.url.host()

        state = .failed(
            LuskoWebFailure.classify(
                domain: nsError.domain,
                code: nsError.code,
                host: host,
                message: nsError.localizedDescription,
                elapsed: navigationStart.map { Date().timeIntervalSince($0) }))
        log.error("""
            load failed for \(self.environment.id, privacy: .public): \
            \(nsError.domain, privacy: .public) \(nsError.code)
            """)
    }

    /// ARCH §7.6 option 2 — a per-environment TLS exception, **pinned to that
    /// environment's exact host**, never global, and never silent: the panel
    /// paints an amber strip the user cannot dismiss while it is on.
    func webView(_ webView: WKWebView,
                 didReceive challenge: URLAuthenticationChallenge)
        async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        guard LuskoWebViewController.acceptsUntrustedCertificate(
                  forHost: challenge.protectionSpace.host,
                  authenticationMethod: challenge.protectionSpace.authenticationMethod,
                  environment: environment),
              let trust = challenge.protectionSpace.serverTrust
        else {
            return (.performDefaultHandling, nil)
        }

        log.notice("""
            accepting an untrusted certificate for \
            \(challenge.protectionSpace.host, privacy: .public) because this \
            environment has TLS verification switched off
            """)
        return (.useCredential, URLCredential(trust: trust))
    }

    /// The whole TLS-exception rule, as a pure function.
    ///
    /// Lifted out of the delegate method on purpose: "pinned to this
    /// environment's exact host" is a security property, and a security
    /// property that can only be exercised by standing up a real TLS handshake
    /// is a security property with no test.
    nonisolated static func acceptsUntrustedCertificate(
        forHost host: String,
        authenticationMethod: String,
        environment: LuskoWebEnvironment) -> Bool {
        guard environment.allowsInsecureTLS,
              authenticationMethod == NSURLAuthenticationMethodServerTrust
        else { return false }
        return host.lowercased() == (environment.url.host()?.lowercased() ?? "")
    }
}

// MARK: - WKUIDelegate

extension LuskoWebViewController: WKUIDelegate {
    /// A script popup (`window.open`, the shape of every OAuth sign-in) gets a
    /// REAL child web view built from the configuration WebKit hands us, so it
    /// shares this environment's data store and keeps `window.opener` (the page
    /// postMessages the result back, then the popup closes itself). It lives in
    /// a sheet on this window and never goes to the default browser.
    ///
    /// A user click on a `target="_blank"` link is still a link decision, and
    /// is loaded here (or handed to the policy) rather than in a second view.
    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        let trigger = LuskoWebLinkPolicy.trigger(
            hasTargetFrame: false,
            linkActivated: navigationAction.navigationType == .linkActivated)
        if LuskoWebLinkPolicy.opensChildWindow(trigger) {
            return openPopup(configuration: configuration, features: windowFeatures,
                             opener: webView.window)
        }
        if let url = navigationAction.request.url, url.scheme?.lowercased() != "about" {
            let decision = LuskoWebLinkPolicy.decide(url: url,
                                                     trigger: trigger,
                                                     allowedHosts: environment.allowedHosts,
                                                     policy: record.externalLinkPolicy)
            switch decision {
            case .allow:                   webView.load(URLRequest(url: url))
            case .openExternally(let url): onExternalOpen(url)
            case .block(let url):          state = .blocked(url)
            }
        }
        return nil
    }

    fileprivate func openPopup(configuration: WKWebViewConfiguration,
                               features: WKWindowFeatures,
                               opener: NSWindow?) -> WKWebView {
        let popup = LuskoWebPopup(configuration: configuration, features: features,
                                  opener: opener, owner: self)
        popups.append(popup)
        return popup.webView
    }

    /// Applies the link policy to a navigation inside a popup. True = let it load.
    fileprivate func applyPopupDecision(url: URL, trigger: LuskoWebLinkPolicy.Trigger) -> Bool {
        switch LuskoWebLinkPolicy.decide(url: url, trigger: trigger,
                                         allowedHosts: environment.allowedHosts,
                                         policy: record.externalLinkPolicy) {
        case .allow:                   return true
        case .openExternally(let url): onExternalOpen(url); return false
        case .block(let url):          state = .blocked(url); return false
        }
    }

    fileprivate func popupClosed(_ popup: LuskoWebPopup) {
        popups.removeAll { $0 === popup }
    }
}

/// A sign-in popup: a child `WKWebView` presented as a sheet on the site's
/// window. Navigation inside it is never sent to the default browser; only a
/// scheme the web view cannot render (mailto:, an app scheme) goes to the system.
@MainActor
final class LuskoWebPopup: NSObject, WKNavigationDelegate, WKUIDelegate, NSWindowDelegate {
    let webView: WKWebView
    private let window: NSWindow
    private weak var owner: LuskoWebViewController?
    private var closing = false
    private weak var sheetHost: NSWindow?
    /// Where the sign-in page really is, so it cannot hide that.
    private let origin = NSTextField(labelWithString: "")
    private var originObservation: NSKeyValueObservation?

    init(configuration: WKWebViewConfiguration, features: WKWindowFeatures,
         opener: NSWindow?, owner: LuskoWebViewController) {
        let width = max(features.width?.doubleValue ?? 500, 360)
        let height = max(features.height?.doubleValue ?? 650, 400)
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: width, height: height),
                             configuration: configuration)
        webView = view
        window = NSWindow(contentRect: view.frame,
                          styleMask: [.titled, .closable],
                          backing: .buffered, defer: false)
        self.owner = owner
        super.init()
        view.navigationDelegate = self
        view.uiDelegate = self
        window.isReleasedWhenClosed = false
        // A sheet has no close box, so a popup that never closes itself needs
        // a way out.
        let done = NSButton(title: LuskoToolWords.text("Close"), target: self, action: #selector(closeTapped))
        done.keyEquivalent = "\u{1b}"
        origin.font = .systemFont(ofSize: 11)
        origin.textColor = .secondaryLabelColor
        origin.lineBreakMode = .byTruncatingHead
        origin.stringValue = LuskoWebLinkPolicy.originLabel(for: view.url)
        originObservation = view.observe(\.url, options: [.new]) { [weak self] web, _ in
            MainActor.assumeIsolated { self?.origin.stringValue = LuskoWebLinkPolicy.originLabel(for: web.url) }
        }
        let bar = NSStackView(views: [origin, NSView(), done])
        bar.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
        let column = NSStackView(views: [view, bar])
        column.orientation = .vertical
        column.spacing = 0
        column.alignment = .width
        window.contentView = column
        window.delegate = self
        // A sheet on the site's window: it is modal to that one site only and
        // moves with it. With no host window (never in practice) it floats.
        if let opener {
            sheetHost = opener
            opener.beginSheet(window, completionHandler: nil)
        } else {
            window.center()
            window.makeKeyAndOrderFront(nil)
        }
    }

    func close() {
        guard !closing else { return }
        closing = true
        originObservation?.invalidate()
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        window.delegate = nil
        if let host = sheetHost, window.sheetParent === host {
            host.endSheet(window)
        }
        window.orderOut(nil)
        owner?.popupClosed(self)
    }

    @objc private func closeTapped() { close() }

    func windowWillClose(_ notification: Notification) { close() }
    func webViewDidClose(_ webView: WKWebView) { close() }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url else { return .allow }
        // In-page content the web view renders itself.
        if let scheme = url.scheme?.lowercased(), scheme == "blob" || scheme == "data" {
            return .allow
        }
        // Same decision as the site's own view: a user click on an unrelated
        // site follows the policy; redirects, form posts and sub-frames stay.
        let trigger = LuskoWebLinkPolicy.trigger(
            hasTargetFrame: navigationAction.targetFrame != nil,
            linkActivated: navigationAction.navigationType == .linkActivated)
        guard let owner else { return .allow }
        return owner.applyPopupDecision(url: url, trigger: trigger) ? .allow : .cancel
    }

    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let owner else { return nil }
        let trigger = LuskoWebLinkPolicy.trigger(
            hasTargetFrame: false,
            linkActivated: navigationAction.navigationType == .linkActivated)
        if LuskoWebLinkPolicy.opensChildWindow(trigger) {
            return owner.openPopup(configuration: configuration, features: windowFeatures,
                                   opener: window)
        }
        if let url = navigationAction.request.url, url.scheme?.lowercased() != "about",
           owner.applyPopupDecision(url: url, trigger: trigger) {
            webView.load(URLRequest(url: url))
        }
        return nil
    }
}
