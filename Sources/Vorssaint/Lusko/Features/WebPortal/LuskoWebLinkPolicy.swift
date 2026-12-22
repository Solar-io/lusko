// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-C. The navigation-policy decision, as a PURE FUNCTION.
//
// Ported from `Sources/LuskoModules/WebPortal/LinkPolicy.swift` in the pre-fork
// repository (ARCH §7.4), unchanged in behaviour and renamed into the `LuskoWeb`
// namespace because this tree is one Swift module shared with ~660 upstream
// files.
//
// It imports no WebKit deliberately: the whole decision is testable without a
// `WKWebView`, a network or a window, and the WebKit-shaped input (a
// `WKNavigationType`, a `targetFrame`) is mapped onto `Trigger` by the caller.

import Foundation

/// What to do with a navigation.
enum LuskoWebLinkDecision: Equatable, Sendable {
    case allow
    case openExternally(URL)
    /// Show the `blocked` state and let the user decide.
    case block(URL)
}

enum LuskoWebLinkPolicy {

    /// Why a navigation happened, mapped off `WKNavigationType` by the caller
    /// so this file needs no WebKit import and stays testable.
    enum Trigger: Equatable, Sendable {
        case linkActivated
        /// `targetFrame == nil` — a `target="_blank"`. Treated exactly as a
        /// link activation, and never as a reason to create a second web view.
        case newWindow
        /// A new window the PAGE asked for with script (`window.open`), with no
        /// user click behind it: an OAuth / sign-in popup. Loaded in this
        /// window, in this environment's data store.
        case popup
        case other
    }

    /// A script popup gets a real child web view (shared data store, kept
    /// `window.opener`) so OAuth can postMessage back; every other trigger is
    /// decided in the window it came from.
    static func opensChildWindow(_ trigger: Trigger) -> Bool { trigger == .popup }

    /// The host shown in a sign-in sheet's chrome ("" until something loads).
    static func originLabel(for url: URL?) -> String {
        guard let url else { return "" }
        if let host = url.host(), !host.isEmpty { return host }
        return url.scheme ?? ""
    }

    /// Maps what WebKit reports onto a `Trigger`. `linkActivated` is the only
    /// signal that a person clicked; a script popup or a redirect is the
    /// page's own business.
    static func trigger(hasTargetFrame: Bool, linkActivated: Bool) -> Trigger {
        if linkActivated { return hasTargetFrame ? .linkActivated : .newWindow }
        return hasTargetFrame ? .other : .popup
    }

    /// Host matching is **exact equality or a leading-dot suffix match**, never
    /// `String.contains`.
    ///
    /// `contains("example.com")` also matches `evil-example.com.attacker.test`,
    /// which is a real attack and not a hypothetical one. The test named
    /// `externalHostGoesToBrowser` exists to catch exactly that substitution.
    static func isHostAllowed(_ host: String?, in allowedHosts: [String]) -> Bool {
        guard let host = host?.lowercased(), !host.isEmpty else { return false }

        for raw in allowedHosts {
            let allowed = raw.lowercased().trimmingCharacters(in: .whitespaces)
            guard !allowed.isEmpty else { continue }

            if allowed.hasPrefix("*.") {
                // "*.example.com" means any subdomain AND the bare domain.
                let suffix = String(allowed.dropFirst(1))       // ".example.com"
                let bare = String(allowed.dropFirst(2))         // "example.com"
                if host == bare || host.hasSuffix(suffix) { return true }
                continue
            }

            if host == allowed { return true }
            // A bare entry still covers its own subdomains, but only on a DOT
            // boundary — which is the whole difference from `contains`.
            if host.hasSuffix("." + allowed) { return true }
        }
        return false
    }

    static func decide(url: URL?,
                       trigger: Trigger,
                       allowedHosts: [String],
                       policy: LuskoExternalLinkPolicy) -> LuskoWebLinkDecision {
        guard let url else { return .allow }

        // A scheme we cannot render is always the system's business: mailto:,
        // tel:, a custom app scheme. Handing it to the web view produces an
        // unexplained failure page.
        // `about:blank` and `about:srcdoc` are the page's own business — YouTube
        // and most embedded players navigate to them — and no application on the
        // Mac can open them ("There is no application set to open the URL
        // about:blank"), so they never leave the panel.
        if url.scheme?.lowercased() == "about" { return .allow }
        if let scheme = url.scheme?.lowercased(), scheme != "http", scheme != "https" {
            return .openExternally(url)
        }

        if isHostAllowed(url.host(), in: allowedHosts) { return .allow }

        // Only a deliberate click on a link to an unrelated site may leave the
        // window, and then only as the policy says. Redirects, form posts,
        // sub-frame loads and script popups (sign-in flows such as
        // accounts.google.com or a Disney login) stay in the window and its
        // own data store: sending them to Safari breaks the login.
        switch trigger {
        case .other, .popup:
            return .allow
        case .linkActivated, .newWindow:
            switch policy {
            case .openInDefaultBrowser: return .openExternally(url)
            case .allowInPanel:         return .allow
            case .ask:                  return .block(url)
            }
        }
    }

    /// The "Allowed hosts (comma separated)" settings field, parsed.
    ///
    /// It lives here rather than inside the SwiftUI row so it is testable
    /// without a settings window, and because the rule it enforces belongs to
    /// this file: `isHostAllowed` SKIPS a blank entry, so a field somebody
    /// types `"a.test, , b.test"` into must not produce one — an empty host in
    /// the list would look accepted and match nothing.
    static func parseHostField(_ text: String) -> [String] {
        text.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}
