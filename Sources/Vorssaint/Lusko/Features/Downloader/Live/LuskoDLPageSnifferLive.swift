// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I. The live half of the page resolver: a WKWebView that loads a page, lets its scripts run,
// and reports which resources it fetched (docs/lusko/WPI-DOWNLOADER.md "Page resolver").
// APP-ONLY (the test binary does not glob `Live/`).
//
// The web view has its OWN persistent data store (a fixed identifier, used by nothing else in
// Lusko), so a sign-in made in the "Sign in to sites" window is the one the hidden loads reuse.
// Lusko reads no cookie and no token: the page's own scripts use them, and only the resource
// names and the html come back out.

import AppKit
import WebKit

@MainActor
final class LuskoDLWebSession: NSObject, WKNavigationDelegate {
    static let shared = LuskoDLWebSession()

    /// Persistent and downloader-specific. Never shared with a web app's store.
    static let storeIdentifier = UUID(uuidString: "5D1A8C2E-6B7F-4E0A-9C31-D0A1B2C3E4F5")!
    static let settleCap: TimeInterval = 20
    private static let pollInterval: TimeInterval = 0.5
    /// Polls with no new media id before the page counts as settled (3 s).
    private static let quietPolls = 6

    private let store = WKWebsiteDataStore(forIdentifier: LuskoDLWebSession.storeIdentifier)
    private var signInWindows: [NSWindow] = []
    private var loads: [ObjectIdentifier: CheckedContinuation<Bool, Never>] = [:]

    private func makeWebView(frame: NSRect) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        let view = WKWebView(frame: frame, configuration: configuration)
        view.navigationDelegate = self
        return view
    }

    // MARK: Sniffing

    func sniff(pageURL: URL) async -> LuskoDLPageSnapshot? {
        // A web view that is in no window gets its timers throttled, so it sits in an off-screen one.
        let view = makeWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 800))
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 1280, height: 800),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderBack(nil)
        defer { view.stopLoading(); view.navigationDelegate = nil; window.close() }

        async let raw = Self.rawHTML(of: pageURL)
        guard await load(pageURL, in: view) else { return nil }

        let start = Date()
        var lastIDs: [String] = []
        var quiet = 0
        var latest: (resources: [String], html: String, titles: [String])?
        while Date().timeIntervalSince(start) < Self.settleCap {
            try? await Task.sleep(nanoseconds: UInt64(Self.pollInterval * 1_000_000_000))
            if Task.isCancelled { return nil }
            guard let state = await readState(view) else { continue }
            latest = state
            let ids = LuskoDLPageResolver.candidateIDs(of: LuskoDLPageSnapshot(
                staticHTML: "", renderedHTML: state.html, resourceURLs: state.resources, titles: []))
            if ids == lastIDs { quiet += 1 } else { quiet = 0; lastIDs = ids }
            if !ids.isEmpty, quiet >= Self.quietPolls { break }
        }
        guard let latest else { return nil }
        return LuskoDLPageSnapshot(staticHTML: await raw ?? "", renderedHTML: latest.html,
                                   resourceURLs: latest.resources, titles: latest.titles)
    }

    private func readState(_ view: WKWebView) async -> (resources: [String], html: String, titles: [String])? {
        let script = """
        JSON.stringify({
          res: performance.getEntriesByType('resource').map(function (e) { return e.name; }),
          html: document.documentElement.outerHTML,
          titles: [
            (document.querySelector('meta[property="og:title"]') || {}).content || '',
            (document.querySelector('h1') || {}).innerText || '',
            document.title || ''
          ]
        })
        """
        guard let text = try? await view.evaluateJavaScript(script) as? String,
              let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return (object["res"] as? [String] ?? [], object["html"] as? String ?? "", object["titles"] as? [String] ?? [])
    }

    /// The page exactly as the server sends it, with no scripts run: the decoy ids live here.
    nonisolated private static func rawHTML(of url: URL) async -> String? {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
                         forHTTPHeaderField: "User-Agent")
        let session = URLSession(configuration: .ephemeral)
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? false else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    private func load(_ url: URL, in view: WKWebView) async -> Bool {
        await withCheckedContinuation { continuation in
            loads[ObjectIdentifier(view)] = continuation
            view.load(URLRequest(url: url, timeoutInterval: Self.settleCap))
        }
    }

    private func finishLoad(_ view: WKWebView, ok: Bool) {
        loads.removeValue(forKey: ObjectIdentifier(view))?.resume(returning: ok)
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        MainActor.assumeIsolated { finishLoad(webView, ok: true) }
    }
    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        MainActor.assumeIsolated { finishLoad(webView, ok: false) }
    }
    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        MainActor.assumeIsolated { finishLoad(webView, ok: false) }
    }

    // MARK: Sign-in window

    /// A normal, visible window on the SAME store, so a login made here is what `sniff` uses.
    func openSignIn(url: URL) {
        let frame = NSRect(x: 0, y: 0, width: 1000, height: 760)
        let view = makeWebView(frame: frame)
        let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "Sign in (Downloader)"
        window.contentView = view
        window.center()
        signInWindows.removeAll { !$0.isVisible }
        signInWindows.append(window)
        view.load(URLRequest(url: url))
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}

struct LuskoDLPageSnifferLive: LuskoDLPageSniffing {
    func sniff(pageURL: URL) async -> LuskoDLPageSnapshot? {
        await LuskoDLWebSession.shared.sniff(pageURL: pageURL)
    }
}
