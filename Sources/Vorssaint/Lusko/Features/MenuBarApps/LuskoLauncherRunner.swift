// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What running a launcher item means. `plan` is pure (which program, with which
// arguments, or which thing to hand to macOS); `runProcess` runs a script
// through `BoundedProcessRunner` with a timeout and a cap on the output it
// keeps. Scripts run as the user, with no prompt, and only ever from an item
// the user added in Settings.

import CryptoKit
import Foundation

enum LuskoLauncherRunner {
    /// A script that has not finished by then is stopped and reported.
    static let scriptTimeout: TimeInterval = 60
    static let maxOutputBytes = 64 * 1024

    enum Plan: Equatable {
        case openApp(String)
        case open(path: String)
        case openURL(URL)
        case process(path: String, arguments: [String])
        case invalid(reason: String)
    }

    static let appleScriptExtensions: Set<String> = ["scpt", "scptd", "applescript"]

    /// `isExecutable` is injected so the choice can be tested without files.
    static func plan(_ item: LuskoLauncherItem,
                     isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) -> Plan {
        let target = item.target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return .invalid(reason: "Nothing is set for this item.") }
        switch item.kind {
        case .app: return .openApp(target)
        case .file, .folder: return .open(path: (target as NSString).expandingTildeInPath)
        case .url:
            guard let url = URL(string: target), let scheme = url.scheme, !scheme.isEmpty else {
                return .invalid(reason: "That is not a valid address.")
            }
            return .openURL(url)
        case .shell:
            return .process(path: "/bin/zsh", arguments: ["-c", item.target])
        case .appleScript:
            return .process(path: "/usr/bin/osascript", arguments: ["-e", item.target])
        case .scriptFile:
            let path = (target as NSString).expandingTildeInPath
            if appleScriptExtensions.contains((path as NSString).pathExtension.lowercased()) {
                return .process(path: "/usr/bin/osascript", arguments: [path])
            }
            // Runs directly when it has permission (and so its own shebang), else through zsh.
            return isExecutable(path) ? .process(path: path, arguments: [])
                                      : .process(path: "/bin/zsh", arguments: [path])
        }
    }

    struct Outcome: Equatable {
        let status: Int32
        let output: String
        let timedOut: Bool
        var succeeded: Bool { status == 0 && !timedOut }
    }

    /// GUI apps start with a bare PATH; scripts expect Homebrew's.
    static func environment(base: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var env = base
        let extra = "/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/local/sbin"
        let current = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = "\(extra):\(current)"
        return env
    }

    /// Blocking: call from a background queue.
    static func runProcess(path: String, arguments: [String],
                           timeout: TimeInterval = scriptTimeout,
                           environment: [String: String] = environment()) -> Outcome {
        let result = BoundedProcessRunner.runInNewSession(
            path, arguments, timeout: timeout, maxOutputBytes: maxOutputBytes, environment: environment)
        return Outcome(status: result.status,
                       output: String(decoding: result.output, as: UTF8.self)
                           .trimmingCharacters(in: .whitespacesAndNewlines),
                       timedOut: result.timedOut)
    }

    /// What to tell the user, or nil when nothing needs saying (a script that
    /// worked is silent).
    static func report(name: String, _ outcome: Outcome, timeout: TimeInterval = scriptTimeout)
        -> (title: String, body: String)? {
        if outcome.succeeded { return nil }
        let tail = outcome.output.isEmpty ? "" : "\n\n" + String(outcome.output.suffix(1500))
        if outcome.timedOut {
            return ("\(name) took too long", "It was stopped after \(Int(timeout)) seconds.\(tail)")
        }
        if outcome.status == -1 && outcome.output.isEmpty {
            return ("\(name) could not start", "The script could not be launched.")
        }
        return ("\(name) failed", "It exited with status \(outcome.status).\(tail)")
    }

    // MARK: Approval

    /// EVERY item runs only after it has been approved on THIS Mac, whatever its
    /// kind (an app, a .command or .workflow file and a custom-scheme link all
    /// run code). Items made or edited in Settings are approved at once
    /// (`approveUserMade`); an item that arrives any other way (a Settings
    /// import, a hand-edited backup) is not, and asks first, showing its full
    /// target. Approvals are keyed by what the item IS (kind + target), kept in
    /// a key that is never exported, so a backup cannot carry approval with it.
    static func fingerprint(_ item: LuskoLauncherItem) -> String {
        let digest = SHA256.hash(data: Data("\(item.kind.rawValue)\u{0}\(item.target)".utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func needsApproval(_ item: LuskoLauncherItem, approved: Set<String>) -> Bool {
        !approved.contains(fingerprint(item))
    }

    /// Only these schemes open without a question when the user made the item.
    static let safeURLSchemes: Set<String> = ["http", "https", "mailto"]

    static func isSafeURL(_ item: LuskoLauncherItem) -> Bool {
        guard item.kind == .url,
              let scheme = URL(string: item.target.trimmingCharacters(in: .whitespacesAndNewlines))?.scheme
        else { return false }
        return safeURLSchemes.contains(scheme.lowercased())
    }

    /// Called when the user creates or edits an item in Settings. A link with an
    /// unsafe scheme is still asked about on its first run.
    static func approveUserMade(_ item: LuskoLauncherItem, store: ApprovalStore) {
        if item.kind == .url && !isSafeURL(item) { return }
        store.approve(fingerprint(item))
    }

    /// The full text the user is asked to approve.
    static func approvalText(_ item: LuskoLauncherItem) -> String {
        switch item.kind {
        case .scriptFile, .file, .folder:
            return "\(item.kind == .scriptFile ? "Script file" : "Opens"): \((item.target as NSString).expandingTildeInPath)"
        case .app:
            return "Opens the app: \(item.target)"
        case .url:
            return "Opens the link: \(item.target)"
        case .shell, .appleScript:
            return item.target
        }
    }

    protocol ApprovalStore {
        var approved: Set<String> { get }
        func approve(_ fingerprint: String)
    }

    /// The one path every click takes. `confirm` shows the command and answers
    /// whether to run it; `perform` carries out the plan.
    static func launch(_ item: LuskoLauncherItem, store: ApprovalStore,
                       confirm: (_ name: String, _ command: String) -> Bool,
                       perform: (Plan) -> Void,
                       isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) {
        if needsApproval(item, approved: store.approved) {
            guard confirm(LuskoLauncherModel.displayName(of: item), approvalText(item)) else { return }
            store.approve(fingerprint(item))
        }
        perform(plan(item, isExecutable: isExecutable))
    }
}
