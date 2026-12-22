// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Downloader diagnostics. A failed job used to say only "The download failed." when yt-dlp's
// stderr did not match a known reason, with nothing kept to explain why. This file keeps the last
// meaningful lines of the run (or the exit status / signal when there were none), with every
// secret stripped, so the row and queue.json can show what happened.
//
// It also holds the cookie fallback rule: a job that used `--cookies-from-browser` and failed for
// a reason that is not about a login is retried ONCE without cookies, because most sites work
// anonymously and the cookie path (web clients, a JS runtime, Keychain access) has more ways to
// break than the anonymous one.
//
// TEST-LINKED and PURE.

import Foundation

// MARK: - Outcome accessors

extension LuskoDLProbeOutcome {
    /// `detail` is the sanitized explanation kept for the row; nil/empty is the plain `.failed`.
    static func make(failure: LuskoDLFailure, detail: String?) -> LuskoDLProbeOutcome {
        guard let detail, !detail.isEmpty else { return .failed(failure) }
        return .failedWithDetail(failure, detail)
    }

    var failure: LuskoDLFailure? {
        switch self {
        case .failed(let f), .failedWithDetail(let f, _): return f
        default: return nil
        }
    }

    var failureDetail: String? {
        if case .failedWithDetail(_, let d) = self { return d }
        return nil
    }
}

extension LuskoDLDownloadOutcome {
    static func make(failure: LuskoDLFailure, detail: String?) -> LuskoDLDownloadOutcome {
        guard let detail, !detail.isEmpty else { return .failed(failure) }
        return .failedWithDetail(failure, detail)
    }

    var failure: LuskoDLFailure? {
        switch self {
        case .failed(let f), .failedWithDetail(let f, _): return f
        default: return nil
        }
    }

    var failureDetail: String? {
        if case .failedWithDetail(_, let d) = self { return d }
        return nil
    }
}

// MARK: - Sanitizer and summary

enum LuskoDLDiagnostics {
    static let maxLength = 240

    /// Strip anything that could carry a credential, then flatten and truncate.
    /// Order matters: URLs are cut first (so a query is gone before any key rule sees it), then
    /// whole-value rules (Cookie headers), then the generic ones.
    static func sanitize(_ text: String, home: String = NSHomeDirectory()) -> String {
        var s = text
        // URLs keep scheme, host and path; the query and fragment (where tokens live) go.
        s = replace(s, #"(https?://[^\s?#'"<>]+)[?#][^\s'"<>]*"#, "$1")
        // user:pass@ inside a URL.
        s = replace(s, #"(https?://)[^\s/@'"]+@"#, "$1")
        // Header-like lines: the whole value goes.
        s = replace(s, #"(?i)\b(cookie|set-cookie|authorization|proxy-authorization)\b\s*[:=]\s*[^\n]*"#, "$1: <redacted>")
        s = replace(s, #"(?i)\bbearer\s+\S+"#, "bearer <redacted>")
        // key=value / key: value pairs whose key names a secret.
        s = replace(s, #"(?i)\b((?:[A-Za-z0-9_.\-]*(?:token|secret|password|passwd|apikey|api_key|sapisid|psid|apisid|signature|visitor_data)[A-Za-z0-9_.\-]*)|sid|ssid|sig|key|auth|__secure-[A-Za-z0-9_.\-]+)\s*[=:]\s*[^\s&;,'"]+"#, "$1=<redacted>")
        // Anything long and opaque is more likely a token than a word.
        s = replace(s, #"[A-Za-z0-9_\-+=%]{32,}"#, "<redacted>")
        if !home.isEmpty, home != "/" { s = s.replacingOccurrences(of: home, with: "~") }
        s = replace(s, #"/Users/[^/\s]+"#, "~")
        // Flatten.
        s = s.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        if s.count > maxLength { s = String(s.prefix(maxLength - 1)) + "\u{2026}" }
        return s
    }

    private static func replace(_ s: String, _ pattern: String, _ template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return s }
        return regex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
    }

    /// The explanation for a failed run. Prefers the last two `ERROR:` lines; when there are none,
    /// the last two non-empty lines; when stderr is empty, the exit status or signal. A
    /// `WARNING:` about a missing JavaScript runtime is kept alongside an error, because it is the
    /// usual reason a logged-in YouTube run finds no formats.
    static func summary(stderr: String, termination: LuskoDLProcessResult.Termination?,
                        home: String = NSHomeDirectory()) -> String {
        let lines = stderr.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let errors = lines.filter { $0.hasPrefix("ERROR:") }
        var picked = Array((errors.isEmpty ? lines : errors).suffix(2))
        if !errors.isEmpty,
           let runtime = lines.last(where: { $0.lowercased().contains("javascript runtime") }) {
            picked.insert(runtime, at: 0)
        }
        if picked.isEmpty { return sanitize(exitDescription(termination), home: home) }
        return sanitize(picked.joined(separator: " | "), home: home)
    }

    static func exitDescription(_ termination: LuskoDLProcessResult.Termination?) -> String {
        switch termination {
        case .exited(let code)?:
            return "yt-dlp exited with status \(code) and printed no error."
        case .signaled(let signal)?:
            return "yt-dlp was stopped by signal \(signal) and printed no error."
        case .launchFailed(let code)?:
            return "yt-dlp could not be started (error \(code))."
        case nil:
            return ""
        }
    }
}

// MARK: - Cookie fallback

enum LuskoDLCookieFallback {
    /// Failures that mean "the site wants a login" or "the cookies themselves are the problem" are
    /// reported as they are. So are failures no cookie change can fix. What is left (`.other`,
    /// `.network`, `.siteRefused`, `.jsRuntimeMissing`) is a run where dropping the cookies is
    /// worth one more try: the anonymous path uses other web clients.
    static func shouldRetryWithoutCookies(failure: LuskoDLFailure, browser: LuskoDLBrowser?) -> Bool {
        guard browser != nil else { return false }
        return failure == .other || failure == .network || failure == .siteRefused || failure == .jsRuntimeMissing
    }

    /// The text kept on the job. With no fallback it is the run's own detail. After one, it says
    /// which attempt failed with what.
    static func detail(firstAttempt: (browser: LuskoDLBrowser, detail: String?)?, final: String?) -> String? {
        func clean(_ text: String?) -> String? {
            guard let text else { return nil }
            let value = LuskoDLDiagnostics.sanitize(text)
            return value.isEmpty ? nil : value
        }
        guard let first = firstAttempt else { return clean(final) }
        let a = clean(first.detail) ?? "no details"
        let b = clean(final) ?? "no details"
        return "With \(first.browser.title) cookies: \(a) Retried without cookies: \(b)"
    }
}
