// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Build settings and the sender that ties bundle, seal, signature, upload and outbox together.
//
// OVERVIEW. "Report a Problem or Idea…" (status-item menu, app menu, Settings > General, Command Bar) opens one window:
// Bug or Feature, an area, notes, optional email, a screenshot of the Lusko window and the list of what will be sent.
// Send builds a stored zip (report.json, notes.md, screenshot.png, context.json), seals it to the app's public key
// (envelope "RPT1" + key ID + libsodium sealed box, Vendor/sealedbox), signs the request at send time (HMAC-SHA256) and
// POSTs it. No answer, 429 or 5xx: the sealed envelope waits in <Application Support>/<bundle id>/ReportOutbox (ten at most,
// ciphertext only) and is retried at launch and every five minutes. A 401 is retried once with the server's serverTime; a
// second one keeps the report on disk but out of automatic retries. 400/413 are shown and not kept. A build without the
// build-time settings uploads nothing: the window shows the report as text with "Copy report text" (ReportFallback.swift).
// This replaces upstream's feedback form, which posted to upstream's server.
//
// SETTINGS. All of them are build-time, written into the built bundle's Info.plist by build.sh and none lives in source:
// MixerReportEndpoint (the intake URL), MixerReportPublicKey (base64, 32 bytes), MixerReportKeyID (integer) and
// MixerReportSigningKey (64 hex characters). The signing key is NOT a secret: it ships in every build and is only a
// scanner filter (docs/CONTRACT.md, "Upload"). build.sh reads them from LUSKO_REPORT_ENDPOINT, LUSKO_REPORT_PUBLIC_KEY,
// LUSKO_REPORT_KEY_ID and LUSKO_REPORT_HMAC; a build missing any of them has reporting switched off.
//
// NOT COVERED. The screenshot is drawn by AppKit from Lusko's own views (no Screen Recording permission, never another
// app's window); AppKit's cacheDisplay leaves some SwiftUI content undrawn (seen live: the onboarding window's body came
// out blank, only its footer buttons drew), as can Metal-backed or web content. A frontmost window such as the report
// window itself draws fully. No annotate or black-out tool. English only.
// Tests: ./build.sh --test-suite=lusko-report.

import Foundation

/// Build-time settings, all read from the built bundle's Info.plist (see the header). A build missing any of them is
/// "not configured" and nothing is ever uploaded.
struct ReportConfig: Equatable {
    var endpoint: URL
    var app: String
    var keyID: Int
    var publicKey: Data
    var signingKeyHex: String

    static let endpointInfoPlistKey = "MixerReportEndpoint"
    static let publicKeyInfoPlistKey = "MixerReportPublicKey"
    static let keyIDInfoPlistKey = "MixerReportKeyID"
    static let signingKeyInfoPlistKey = "MixerReportSigningKey"

    static let appName = "mixer"
    /// What a person reads. `appName` is the intake routing ID and must never change; this is only the label in copied report text.
    static let displayName = "Lusko"

    /// Nil unless every setting is present and valid: an https endpoint, a 32-byte public key, a key ID and a 64-hex signing key.
    static func make(signingKeyHex: String?, endpoint: String?, publicKeyBase64: String?, keyID: Int?) -> ReportConfig? {
        guard let hex = signingKeyHex?.trimmingCharacters(in: .whitespacesAndNewlines),
              hex.count == 64, ReportSignature.bytes(fromHex: hex) != nil,
              let endpoint = endpoint?.trimmingCharacters(in: .whitespacesAndNewlines),
              let url = URL(string: endpoint), url.scheme == "https", url.host?.isEmpty == false,
              let keyID,
              let b64 = publicKeyBase64?.trimmingCharacters(in: .whitespacesAndNewlines),
              let pk = Data(base64Encoded: b64), pk.count == 32 else { return nil }
        return ReportConfig(endpoint: url, app: appName, keyID: keyID, publicKey: pk, signingKeyHex: hex.lowercased())
    }

    static func current(bundle: Bundle = .main) -> ReportConfig? {
        func string(_ key: String) -> String? { bundle.object(forInfoDictionaryKey: key) as? String }
        return make(signingKeyHex: string(signingKeyInfoPlistKey), endpoint: string(endpointInfoPlistKey),
                    publicKeyBase64: string(publicKeyInfoPlistKey), keyID: string(keyIDInfoPlistKey).flatMap { Int($0) })
    }
}

enum ReportSubmitOutcome: Equatable {
    case sent(id: String, duplicate: Bool)
    /// Could not reach the server (or it is busy): kept on disk, retried automatically.
    case queued(message: String)
    /// The server will never take this report; nothing is kept.
    case rejected(message: String)
    /// The build credentials were refused twice: kept for a manual resend after updating.
    case heldBack(message: String)
    case invalid(ReportBundleError)
    case queueFull
}

final class ReportSender {
    let config: ReportConfig
    let outbox: ReportOutbox
    private let transport: ReportTransport
    private let now: () -> Date

    init(config: ReportConfig, outbox: ReportOutbox, transport: @escaping ReportTransport = ReportUploader.urlSessionTransport,
         now: @escaping () -> Date = Date.init) {
        self.config = config
        self.outbox = outbox
        self.transport = transport
        self.now = now
    }

    private var uploadConfig: ReportUploadConfig {
        ReportUploadConfig(endpoint: config.endpoint, app: config.app, signingKeyHex: config.signingKeyHex)
    }

    private func attempt(_ envelope: Data) async -> ReportSendResult {
        await ReportUploader.send(uploadConfig, envelope: envelope, transport: transport, now: now)
    }

    func envelope(app: ReportAppInfo, submission: ReportSubmission, context: [String: String]) throws -> Data {
        let built = try ReportBundle.zip(app: app, submission: submission, context: context, now: now())
        return try ReportSeal.envelope(zip: built.zip, publicKey: config.publicKey, keyID: config.keyID)
    }

    /// Bundle, seal, send. Offline or busy: queued. The ID comes back in `.sent`.
    func submit(app: ReportAppInfo, submission: ReportSubmission, context: [String: String]) async -> ReportSubmitOutcome {
        let sealed: Data
        do {
            sealed = try envelope(app: app, submission: submission, context: context)
        } catch let e as ReportBundleError {
            return .invalid(e)
        } catch {
            return .rejected(message: "This report could not be prepared.")
        }
        switch await attempt(sealed) {
        case .sent(let id, let dup):
            return .sent(id: id, duplicate: dup)
        case .rejected(_, let reason, let message):
            guard reason == .unauthorized else { return .rejected(message: message) }
            return queue(sealed, message: message, retryAfter: nil, held: true)
        case .retry(_, let after, let message):
            return queue(sealed, message: message, retryAfter: after, held: false)
        }
    }

    private func queue(_ sealed: Data, message: String, retryAfter: TimeInterval?, held: Bool) -> ReportSubmitOutcome {
        do {
            let meta = try outbox.enqueue(sealed, lastError: message, retryAfter: retryAfter)
            if held {
                // Same shape as a manual-resend entry: not retried automatically.
                outbox.markRejected(meta.id, message: message)
                return .heldBack(message: message)
            }
            return .queued(message: message)
        } catch {
            return .queueFull
        }
    }

    /// Sends what is waiting and due. Run at launch and on a timer while anything is queued.
    func flush(force: Bool = false) async -> ReportFlushOutcome {
        await outbox.flush(force: force) { await self.attempt($0) }
    }
}
