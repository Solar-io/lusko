// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// A local check for secrets in what Filer is about to send (docs/lusko/WPN-FILER-REBUILD.md §13, decision 19). Foundation only, TEST-LINKED.
//
// A file whose extracted text (or the text read off a picture) holds a private key block or a high-confidence credential is NOT sent to a provider:
// it becomes a name-only file with `FilerSecretCheck.note`, and a picture is not attached. The check is deliberately narrow, so prose ABOUT passwords
// ("password reset", "never share your password") goes as usual: it looks for the SHAPES of real credentials (a vendor's key prefix and length, a
// PEM header, an assignment with a value) and nothing else. It answers yes or no. The match is never returned, stored or logged.

import Foundation

enum FilerSecretCheck {
    /// The note a file carries when it was held back.
    static let note = "Looks like it holds a password or key, so Filer did not send it."

    /// Shapes that are credentials on their own.
    private static let shapes: [NSRegularExpression] = [
        // A private key block (PEM, OpenSSH, PGP).
        #"-----BEGIN [A-Z0-9 ]*PRIVATE KEY( BLOCK)?-----"#,
        // A service-account file's key field, even when the block itself was cut or escaped.
        #""private_key"\s*:\s*"[^"]{20,}"#,
        // Anthropic and OpenAI style keys, GitHub tokens, AWS access key ids, Slack tokens.
        #"(?<![A-Za-z0-9])sk-ant-[A-Za-z0-9_\-]{20,}"#,
        #"(?<![A-Za-z0-9])sk-proj-[A-Za-z0-9_\-]{20,}"#,
        #"(?<![A-Za-z0-9])sk-[A-Za-z0-9]{20,}"#,
        #"(?<![A-Za-z0-9])gh[pousr]_[A-Za-z0-9]{36,}"#,
        #"(?<![A-Za-z0-9])github_pat_[A-Za-z0-9_]{22,}"#,
        #"(?<![A-Za-z0-9])(?:AKIA|ASIA)[0-9A-Z]{16}(?![A-Za-z0-9])"#,
        #"(?<![A-Za-z0-9])xox[abposr]-[A-Za-z0-9\-]{10,}"#,
        // Stripe keys and Google API keys.
        #"(?<![A-Za-z0-9])[sr]k_(?:live|test)_[A-Za-z0-9]{16,}"#,
        #"(?<![A-Za-z0-9])AIza[0-9A-Za-z_\-]{35}"#,
        // A login carried in a header, or a long bearer token on its own.
        #"(?i)authorization[ \t]*:[ \t]*(?:bearer|basic|token)[ \t]+[A-Za-z0-9._~+/=\-]{12,}"#,
        #"(?<![A-Za-z0-9])Bearer[ \t]+[A-Za-z0-9._~+/\-]{20,}=*"#,
    ].compactMap { (pattern: String) -> NSRegularExpression? in try? NSRegularExpression(pattern: pattern) }

    private static let keyNames = #"(?:password|passwd|passphrase|pwd|secret|secret[_-]?key|client[_-]?secret|api[_-]?key|access[_-]?token|auth[_-]?token)"#

    /// `name = value`: any value of six or more characters that is not a placeholder (`${…}`, `<…>`, `%…`, `(…`, `[…`, `@…`).
    private static let assignment = try? NSRegularExpression(
        pattern: keyNames + #"["']?[ \t]*=[ \t]*["']?(?![$\{<%(\[@ \t"'])([^\s"'<>]{6,})"#, options: [.caseInsensitive])

    /// `name: value` (YAML, JSON): only when the value looks like a credential, not a word: eight characters or more with a digit in it. So the
    /// form label "Password: required" is not a secret and `password: Tr0ub4dor&3x` is.
    private static let colonAssignment = try? NSRegularExpression(
        pattern: keyNames + #"["']?[ \t]*:[ \t]*["']?(?![$\{<%(\[@ \t"'])([^\s"'<>]{8,})"#, options: [.caseInsensitive])

    /// `"name": "value"` (JSON): a quoted name and a quoted value of twelve characters or more with no spaces, digit or not.
    private static let jsonPair = try? NSRegularExpression(
        pattern: keyNames + #""[ \t]*:[ \t]*"(?![$\{<%(\[@])([^"\s]{12,})""#, options: [.caseInsensitive])

    /// `name = "a passphrase with spaces"`: a quoted value of six characters or more, which may hold spaces.
    private static let quotedAssignment = try? NSRegularExpression(
        pattern: keyNames + #"["']?[ \t]*=[ \t]*["'](?![$\{<%(\[@])([^"'\n]{6,})["']"#, options: [.caseInsensitive])

    /// A value that is read from somewhere else rather than written here.
    private static func readsFromElsewhere(_ value: String) -> Bool {
        let lowered = value.lowercased()
        return lowered.contains("environ") || lowered.contains("getenv") || lowered.contains("process.env") || lowered.contains("config.") || lowered.contains("secrets.")
    }

    /// True when `text` holds a private key block or a high-confidence credential. It answers yes or no and nothing else.
    static func looksLikeSecret(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        let whole = NSRange(text.startIndex..., in: text)
        for shape in shapes where shape.firstMatch(in: text, range: whole) != nil { return true }
        func value(_ match: NSTextCheckingResult) -> String? { Range(match.range(at: 1), in: text).map { String(text[$0]) } }
        for pattern in [assignment, jsonPair, quotedAssignment].compactMap({ $0 }) {
            for match in pattern.matches(in: text, range: whole) {
                if let found = value(match), !readsFromElsewhere(found) { return true }
            }
        }
        if let colonAssignment {
            for match in colonAssignment.matches(in: text, range: whole) {
                if let found = value(match), !readsFromElsewhere(found), found.contains(where: \.isNumber) { return true }
            }
        }
        return false
    }
}
