// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// THE FAILURE CHANNEL.
//
// The requirement WP-A was given is AGENT modifiability, not merely
// hand-editability, and the two differ in exactly one place: an agent has no
// eyes. A banner in a Settings window is a perfectly good failure channel for a
// person and is worth nothing to a script, so every problem this layer can
// detect has to be readable three ways:
//
//   1. `config.problems.json`, written next to `config.json` on every load and
//      every save, and DELETED when there is nothing wrong — so "the file is
//      not there" is itself a meaningful answer.
//   2. stdout from `--config-validate`, with an exit code.
//   3. the Lusko Config settings page, for a human.
//
// One type feeds all three.

import Foundation

struct LuskoConfigProblem: Codable, Sendable, Equatable, Identifiable {
    enum Severity: String, Codable, Sendable, Equatable {
        /// The file was read, but part of it cannot be used.
        case warning
        /// The file, or that part of it, is not usable at all.
        case error
    }

    /// Which part of the file. `"config.json"` for a whole-file problem,
    /// `"webApps[web.notes].work"` for a specific one.
    var scope: String
    var severity: Severity
    /// What is wrong AND what to do about it. A problem report that does not
    /// say what to change is a log line wearing a costume.
    var detail: String

    var id: String { "\(severity.rawValue)|\(scope)|\(detail)" }

    init(scope: String, severity: Severity, detail: String) {
        self.scope = scope
        self.severity = severity
        self.detail = detail
    }

    var line: String { "\(severity.rawValue): \(scope): \(detail)" }
}

/// The on-disk report, and the rule that it is removed when it is empty.
struct LuskoConfigProblemReport: Codable, Sendable, Equatable {
    /// ISO-8601, so a reader can tell a stale report from a current one.
    var generatedAt: String
    /// The file this report is about.
    var configPath: String
    /// True while Lusko is refusing to write anything at all. See
    /// `LuskoConfigStore.isWriteBlocked` — this is the state that matters most
    /// and the one a script is least likely to guess at.
    var writeBlocked: Bool
    /// Where an unreadable original was moved to, if it was.
    var preservedAt: String?
    var problems: [LuskoConfigProblem]

    var hasErrors: Bool { problems.contains { $0.severity == .error } || writeBlocked }

    /// `config.problems.json`, beside the config file.
    static func url(besideConfigAt configURL: URL) -> URL {
        configURL.deletingLastPathComponent()
            .appendingPathComponent("config.problems.json")
    }

    /// Writes the report, or removes it when there is nothing to report.
    ///
    /// Removing rather than writing `{"problems":[]}` is the deliberate choice:
    /// a stale empty report and a current empty report are indistinguishable,
    /// but a file that is absent is unambiguous, and `test -f` is the cheapest
    /// check an agent can make.
    ///
    /// This write does NOT go through the config store's guards, because it is
    /// not the user's file — it is ours, regenerated from scratch every time,
    /// and nothing is lost by overwriting it. It is also the one thing that
    /// must still be written while `isWriteBlocked` is true, since that is
    /// precisely the state it exists to report.
    @discardableResult
    func writeOrRemove(besideConfigAt configURL: URL) -> Bool {
        let url = LuskoConfigProblemReport.url(besideConfigAt: configURL)
        guard !problems.isEmpty || writeBlocked else {
            try? FileManager.default.removeItem(at: url)
            return true
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(self) else { return false }
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        guard (try? data.write(to: url, options: .atomic)) != nil else { return false }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600],
                                               ofItemAtPath: url.path)
        return true
    }

    static func timestamp(_ date: Date = Date()) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.string(from: date)
    }
}
