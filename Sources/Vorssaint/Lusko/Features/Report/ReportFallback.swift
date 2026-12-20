// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What a build WITHOUT the build-time intake settings does instead of sending: it shows the report as plain text and
// offers "Copy report text". Nothing is uploaded and no other route (no issue page, no mail) is opened.
// Also the recent-errors attachment shared by both routes: the same text is previewed, can be unticked, and is sent
// (inside context.json) or copied only while ticked.

import Foundation

/// Where a report goes. Decided from the bundle's Info.plist: no settings, no sending.
enum ReportRoute: Equatable {
    case upload(ReportConfig)
    case copyText

    static func resolve(config: ReportConfig?) -> ReportRoute {
        config.map(ReportRoute.upload) ?? .copyText
    }

    static func current(bundle: Bundle = .main) -> ReportRoute { resolve(config: ReportConfig.current(bundle: bundle)) }
}

/// The text of a report for a build that cannot upload. Carries the notes, the app and platform and, only when given,
/// the recent errors the person left ticked. Never an email (the window does not ask for one) or any other context.
enum ReportFallback {
    static func text(app: ReportAppInfo, kind: ReportKind, category: String, notes: String, recentErrors: String? = nil) -> String {
        let trimmed = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        var lines = [
            "\(kind == .bug ? "Bug" : "Feature request"): \(category)",
            "",
            trimmed.isEmpty ? "(no notes)" : trimmed,
            "",
            "App: \(ReportConfig.displayName) \(app.appVersion) (\(app.commit))",
            "Platform: \(app.platform)",
        ]
        if let errors = recentErrors, !errors.isEmpty {
            lines += ["", "Recent errors:", errors]
        }
        return lines.joined(separator: "\n")
    }
}

/// Recent error-level log lines from the app's own loggers. Pure formatting here; the log store read is in the coordinator.
enum ReportDiagnostics {
    static let maxLines = 20
    static let maxLineLength = 300
    /// The context.json key.
    static let contextKey = "recentErrors"

    struct Entry: Equatable {
        var date: Date
        var category: String
        var message: String
    }

    /// Paths under the home folder become `~`, and anything shaped like an email address is removed.
    static func scrub(_ s: String, home: String = NSHomeDirectory()) -> String {
        var out = s
        if home.count > 1 { out = out.replacingOccurrences(of: home, with: "~") }
        out = out.replacingOccurrences(of: #"/Users/[^/\s]+"#, with: "/Users/~", options: .regularExpression)
        return out.replacingOccurrences(of: #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#, with: "<email>", options: .regularExpression)
    }

    /// The last `maxLines` entries, oldest first, one line each: `2026-11-25T10:00:00Z [category] message`.
    /// Empty when there are none. Each line is scrubbed, flattened to one line and cut at `maxLineLength`.
    static func format(_ entries: [Entry], home: String = NSHomeDirectory()) -> String {
        entries.sorted { $0.date < $1.date }.suffix(maxLines).map { e in
            let flat = scrub(e.message, home: home).split(whereSeparator: \.isNewline).joined(separator: " ")
            let line = "\(ReportBundle.iso8601UTC(e.date).prefix(19))Z [\(e.category)] \(flat)"
            return String(line.prefix(maxLineLength))
        }.joined(separator: "\n")
    }

    /// context.json for a report: `base` plus the errors when the person left them ticked and there are any.
    static func context(base: [String: String], errors: String, attach: Bool) -> [String: String] {
        var c = base
        if attach && !errors.isEmpty { c[contextKey] = errors }
        return c
    }
}
