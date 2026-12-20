// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H4. The pure checks around an OAuth sign-in (docs/lusko/WPH-CLOUD-MOUNT.md
// §6.1, §16.2; port of Stash `setup.ts:235-239` and `:363`).
//
// TEST-LINKED and PURE (Foundation only).
//
// HOW THE URL REACHES THE BROWSER. rclone's rc `config/oauthstatus` returns a
// LOOPBACK url, `http://127.0.0.1:<rclone's fixed port>/auth?state=...`. That route
// answers with a 307 to the provider's real authorize page. Lusko never opens the
// loopback URL and never trusts it as a destination. It (1) checks the loopback URL
// is exactly rclone's, (2) fetches it with redirects disabled, (3) applies the
// provider's host allow-list to the `Location` header, and only (4) opens THAT url.
// Anything else is refused with a closed reason and nothing is opened.
//
// KNOWN LIMITATION, PKCE. rclone 1.75.1 sends no PKCE challenge for Drive, Dropbox
// or OneDrive (as-built note, §16). The authorization code is protected by the
// client secret, which for an installed-app client is not confidential, plus the
// loopback redirect and the 128-character `state` rclone checks itself. Accepted
// for v1; rclone is not patched.

import Foundation

enum LuskoCloudOAuthGuard {
    /// rclone's fixed OAuth callback port (`lib/oauthutil/oauthutil.go:49-56`). It is
    /// rclone's, not a port Lusko allocates, so it is not in the port registry.
    static let loopbackPort = 53_682

    /// Why a sign-in URL was not opened. Closed, secret-free.
    enum Refusal: String, Error, Equatable, Sendable {
        /// The url rclone gave is not its own loopback `/auth?state=` url.
        case notRcloneLoopback = "not_rclone_loopback"
        /// The redirect `Location` is missing, relative, not https, has user info or a
        /// port, or its host is not on the provider's allow-list.
        case providerURLRefused = "provider_url_refused"
    }

    /// Checks the url `config/oauthstatus` returned and extracts its `state`.
    /// Exactly `http://127.0.0.1:<port>/auth?state=<non-empty>`: no other host, port,
    /// path, user info, fragment or extra query item.
    static func checkLoopbackStart(_ raw: String) -> Result<String, Refusal> {
        guard let url = URL(string: raw),
              url.scheme == "http",
              url.host == "127.0.0.1",
              url.port == loopbackPort,
              url.path == "/auth",
              url.user == nil, url.password == nil, url.fragment == nil,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              items.count == 1, items[0].name == "state",
              let state = items[0].value, !state.isEmpty else {
            return .failure(.notRcloneLoopback)
        }
        return .success(state)
    }

    /// Applies the provider allow-list to the redirect `Location` header. The result
    /// is the url to open. `LuskoCloudProviders.isAllowedOAuthURL` supplies the exact
    /// host match, https and no user info. A port is also refused here: a provider's
    /// sign-in page is on 443, and `www.dropbox.com:8443` is not it.
    static func checkProviderLocation(_ location: String?,
                                      for kind: LuskoCloudProviderKind) -> Result<URL, Refusal> {
        guard let location, location.count <= 8192,
              !location.contains(where: { $0.isWhitespace || $0.isNewline }),
              let url = URL(string: location),
              LuskoCloudProviders.isAllowedOAuthURL(url, for: kind),
              url.port == nil || url.port == 443 else {
            return .failure(.providerURLRefused)
        }
        return .success(url)
    }

    // MARK: Callback

    /// The query keys a provider's callback may carry. Microsoft adds `session_state`
    /// for work and school accounts (Stash `RELAY_CALLBACK_KEYS`).
    static let callbackKeys: Set<String> = ["code", "state", "scope", "session_state"]

    /// Whether a callback url is the one this sign-in expects. In the normal flow the
    /// browser calls rclone's loopback server directly and rclone checks `state`
    /// itself (`oauthutil.go:1100-1104`). This is the same check for a callback that
    /// reaches Lusko as text (a pasted url), so no state is ever accepted without
    /// being compared. Loopback on rclone's port only, path `/`, no user info or
    /// fragment, exactly one `state` that equals `expectedState`, exactly one
    /// non-empty `code`, and no key outside `callbackKeys`.
    static func isValidCallback(_ raw: String, expectedState: String?) -> Bool {
        guard let expectedState, !expectedState.isEmpty,
              raw.count <= 8192,
              let url = URL(string: raw),
              url.scheme == "http",
              let host = url.host, host == "127.0.0.1" || host == "localhost",
              url.port == loopbackPort,
              url.path == "/" || url.path.isEmpty,
              url.user == nil, url.password == nil, url.fragment == nil,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else {
            return false
        }
        if items.contains(where: { !callbackKeys.contains($0.name) }) { return false }
        let states = items.filter { $0.name == "state" }
        let codes = items.filter { $0.name == "code" }
        guard states.count == 1, states[0].value == expectedState,
              codes.count == 1, let code = codes[0].value, !code.isEmpty else { return false }
        return true
    }
}

/// Closed user-facing copy for the setup flow. Reasons only, never an upstream string.
enum LuskoCloudSetupStrings {
    static let portBusy = "Another app is signing in"
    static let badSignInPage = "Lusko did not open the sign-in page because it was not on the provider's site"
    static let signInTimedOut = "Sign-in took too long. Try again"
    static let signInFailed = "Sign-in did not finish. Try again"
    static let cancelled = "Sign-in cancelled"
    static let checkTimedOut = "The account did not answer in time. Nothing was saved"
    static let checkFailed = "Lusko could not list the top folder. Nothing was saved"
    static let badCredentials = "The provider refused these details. Nothing was saved"
    static let rateLimited = "The provider is slowing requests. Try again later"
    static let network = "Lusko could not reach the provider. Nothing was saved"
    static let certUntrusted = "The server's certificate is not trusted. Nothing was saved"
    static let helperUnavailable = "Cloud Mount is not running. Try again"
    static let unexpectedStep = "The provider asked for something Lusko does not support"
    static let invalidInput = "Check the details and try again"
    static let megaCodeRequired = "MEGA wants the code from your authenticator app"
    static let megaWrongCode = "That code was not accepted. Enter the current code"
    static let megaOtherAccount = "Another MEGA account is mounted. Unmount it first"
    static let megaNotReady = "MEGA did not finish loading your files. Nothing was saved"
    static let megaUnavailable = "This build does not include MEGA"
}
