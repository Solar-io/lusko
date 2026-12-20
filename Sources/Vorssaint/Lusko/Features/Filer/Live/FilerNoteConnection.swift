// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The the sync server connection the app uses (docs/lusko/FILER-WRAP-UP-PLAN.md section 7). APP-ONLY: it reads the Keychain and shows the sign-in sheet.
//
// Filer's the sync server session is one Keychain item in the same service as the AI keys (developer and release builds differ, so they sign in separately and have separate lineages). One
// `FilerSyncAuth` and one `FilerSyncClient` live as long as the app does, so a refresh is shared by every caller and the library is read from the sync server once, not on every Undo.

import AppKit
import AuthenticationServices
import Foundation

private final class FilerSyncShared: @unchecked Sendable {
    static let shared = FilerSyncShared()
    private let lock = NSLock()
    private var authHeld: (key: String, value: FilerSyncAuth)?
    private var syncHeld: (key: String, value: FilerSyncClient)?

    private func keychain() -> LuskoAIKeyStoring { LuskoKeychainAIKeyStore(service: LuskoAIKeychainSpec.service(developerBuild: AppInfo.isDeveloperBuild)) }

    func auth(_ settings: FilerSyncSettings) -> FilerSyncAuth {
        lock.lock(); defer { lock.unlock() }
        return authLocked(settings)
    }

    private func authLocked(_ settings: FilerSyncSettings) -> FilerSyncAuth {
        let key = settings.signInURL + "\n" + settings.signInKey + "\n" + settings.signInRedirect
        if let authHeld, authHeld.key == key { return authHeld.value }
        let made = FilerSyncAuth(signInURL: settings.signInURL, signInKey: settings.signInKey, redirect: settings.signInRedirect, store: keychain(), timeout: min(settings.timeout, 30))
        authHeld = (key, made)
        return made
    }

    func sync(_ settings: FilerSyncSettings) -> FilerSyncClient {
        lock.lock(); defer { lock.unlock() }
        let auth = authLocked(settings)
        let key = (settings.enabled ? settings.syncURL : "") + "\n" + String(settings.attachmentLimitBytes) + "\n" + settings.signInURL
        if let syncHeld, syncHeld.key == key { return syncHeld.value }
        let made = FilerSyncClient(address: settings.enabled ? settings.syncURL : "", auth: auth, timeout: settings.timeout, attachmentLimit: settings.attachmentLimitBytes)
        syncHeld = (key, made)
        return made
    }
}

extension FilerService {
    /// The connector for the addresses in Filer's settings. Without a sign-in it still exists and says to sign in, so a note waits with that in words.
    nonisolated static func syncConnector(config: FilerConfig) -> any FilerSyncConnecting {
        FilerSyncShared.shared.sync(config.sync ?? FilerSyncSettings())
    }

    /// Who Filer is signed in to the sync server as, or nil.
    nonisolated static func syncAccount(config: FilerConfig) -> FilerSyncAccount? {
        FilerSyncShared.shared.auth(config.sync ?? FilerSyncSettings()).signedIn()
    }

    /// Signs in with GitHub. Only the Settings button calls this: a sheet is never raised by a note that is waiting.
    @MainActor static func syncSignIn(config: FilerConfig) async throws -> FilerSyncAccount {
        let auth = FilerSyncShared.shared.auth(config.sync ?? FilerSyncSettings())
        let presenter = FilerSyncSignInPresenter()
        guard let scheme = auth.callbackScheme else { throw FilerSyncFailure.refused("set the sign-in redirect (scheme://host) first") }
        return try await auth.signIn { url in try await presenter.run(url, scheme: scheme) }
    }

    nonisolated static func syncSignOut(config: FilerConfig) async {
        await FilerSyncShared.shared.auth(config.sync ?? FilerSyncSettings()).signOut()
    }
}

/// The system sign-in sheet. It catches the configured redirect scheme itself, so Lusko registers no URL scheme. The browser session is NOT ephemeral, so the person's GitHub cookie is reused.
@MainActor
private final class FilerSyncSignInPresenter: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    func run(_ url: URL, scheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let made = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { callback, error in
                if let callback { continuation.resume(returning: callback) } else { continuation.resume(throwing: error ?? FilerSyncFailure.refused("the sign-in did not finish")) }
            }
            made.prefersEphemeralWebBrowserSession = false
            made.presentationContextProvider = self
            session = made
            if !made.start() { continuation.resume(throwing: FilerSyncFailure.refused("the sign-in could not start")) }
        }
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated { NSApp.keyWindow ?? NSApp.windows.first ?? ASPresentationAnchor() }
    }
}
