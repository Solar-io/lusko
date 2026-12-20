// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G1b. The one logging funnel for Capture+ (docs/lusko/WPG-SHOTTR.md
// §8, MC3).
//
// TEST-LINKED and PURE (plus one os.Logger). Every line Capture+ logs, and every
// line the MEGA SDK's logger emits, goes through `LuskoCapturePlusLog.line`,
// which calls `LuskoRedaction.redact` first. What it removes:
//
//   * the `#fragment` of any URL and of a bare `mega.nz/...` link (the fragment
//     of a MEGA link is the decryption key, i.e. a bearer secret);
//   * `sid=` values (a MEGA session id in an API URL);
//   * `password=`, `pin=`, `code=`, `token=`, `session=` values;
//   * (WP-H) `access_token=`, `refresh_token=`, `id_token=`, `client_secret=`,
//     `pass=`, `key=` values, the same names as JSON `"name": "…"` pairs, and
//     every URL query string (`?…`);
//   * the local part of an email address (`sam@example.com` -> `s***@example.com`);
//   * any string registered as a secret (the password and the 2FA code, for the
//     lifetime of the sign-in call only).
//
// No `print`, `NSLog` or `os_log` call in `CapturePlus/` may bypass it.

import Foundation
import os

enum LuskoRedaction {
    private static let linkFragment = try! NSRegularExpression(
        pattern: #"(\bhttps?://\S*?|\bmega\.nz/\S*?)#\S*"#, options: [.caseInsensitive])
    private static let sid = try! NSRegularExpression(
        pattern: #"(\bsid=)[^&\s"']+"#, options: [.caseInsensitive])
    private static let jsonSid = try! NSRegularExpression(
        pattern: #"("sid"\s*:\s*")[^"]*"#, options: [.caseInsensitive])
    private static let namedSecret = try! NSRegularExpression(
        pattern: #"(\b(?:password|pwd|pin|code|token|session)=)[^&\s"']+"#, options: [.caseInsensitive])
    private static let email = try! NSRegularExpression(
        pattern: #"([A-Za-z0-9._%+\-])[A-Za-z0-9._%+\-]*@([A-Za-z0-9.\-]+\.[A-Za-z]{2,})"#)

    // WP-H (docs/lusko/WPH-CLOUD-MOUNT.md §6.1). Cloud Mount logs through this same
    // funnel, so its credential names are listed here, once. `refresh_token` is
    // matched explicitly: `token=` above needs a word boundary, and `_` is a word
    // character, so `refresh_token=` would otherwise pass through.
    private static let cloudSecretNames = [
        "access_token", "refresh_token", "id_token", "client_secret", "pass", "key",
    ]
    private static let cloudNamedSecret = try! NSRegularExpression(
        pattern: #"(\b(?:"# + cloudSecretNames.joined(separator: "|") + #")=)[^&\s"']+"#,
        options: [.caseInsensitive])
    /// `"refresh_token": "…"` in JSON, rclone's rc error bodies and config dumps.
    private static let jsonSecret = try! NSRegularExpression(
        pattern: #"("(?:"# + (cloudSecretNames + ["password", "token", "secret"]).joined(separator: "|")
            + #")"\s*:\s*")[^"]*"#,
        options: [.caseInsensitive])
    /// Everything after `?` in a URL. Query strings carry codes, state and tokens.
    private static let urlQuery = try! NSRegularExpression(
        pattern: #"(\bhttps?://[^\s?#"'<>]*)\?[^\s#"'<>]*"#, options: [.caseInsensitive])

    /// Strings that must never appear in output while registered. Process-wide,
    /// guarded by a lock; the sign-in call registers the password and the code
    /// and clears them again before it returns.
    private static let lock = NSLock()
    nonisolated(unsafe) private static var secrets: [String: Int] = [:]

    static func register(_ secret: String) {
        guard !secret.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        secrets[secret, default: 0] += 1
    }

    static func unregister(_ secret: String) {
        lock.lock(); defer { lock.unlock() }
        guard let count = secrets[secret] else { return }
        if count <= 1 { secrets.removeValue(forKey: secret) } else { secrets[secret] = count - 1 }
    }

    static var registeredSecretCount: Int {
        lock.lock(); defer { lock.unlock() }
        return secrets.count
    }

    static func redact(_ text: String) -> String {
        var result = text
        lock.lock()
        // Longest first, so a secret that contains another is replaced whole.
        let known = secrets.keys.sorted { $0.count > $1.count }
        lock.unlock()
        for secret in known { result = result.replacingOccurrences(of: secret, with: "…") }
        result = apply(linkFragment, to: result, template: "$1#…")
        result = apply(sid, to: result, template: "$1…")
        result = apply(jsonSid, to: result, template: "$1…")
        result = apply(namedSecret, to: result, template: "$1…")
        result = apply(cloudNamedSecret, to: result, template: "$1…")
        result = apply(jsonSecret, to: result, template: "$1…")
        result = apply(urlQuery, to: result, template: "$1?…")
        result = apply(email, to: result, template: "$1***@$2")
        return result
    }

    /// How an email is shown anywhere in the UI: `s***@domain`.
    static func maskedEmail(_ address: String) -> String {
        redact(address)
    }

    private static func apply(_ expression: NSRegularExpression, to text: String, template: String) -> String {
        let range = NSRange(text.startIndex..., in: text)
        return expression.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }
}

/// The only way Capture+ writes a log line.
enum LuskoCapturePlusLog {
    private static let logger = Logger(subsystem: "cloud.noet.lusko", category: "capture-plus")

    /// Test seam: receives every redacted line. Nil in the app.
    nonisolated(unsafe) static var tap: ((String) -> Void)?

    static func line(_ message: String) {
        let clean = LuskoRedaction.redact(message)
        tap?(clean)
        logger.notice("\(clean, privacy: .public)")
    }
}
