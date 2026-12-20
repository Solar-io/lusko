// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike engine reliability (STRIKE_INPUT_LAYER_REVIEW.md section 7; the maintainer, 2026-10-26: the model helper stopped answering after ~220 calls and
// nothing noticed). PURE and TEST-LINKED. Three small pieces the live `LuskoWriterEngineProcess` uses:
//
//   * `LuskoWriterEngineHealth`: a circuit breaker. A timeout, a bad reply or a refused connection from a helper that says it is ready counts as
//     a failure; two in a row trip the breaker: for 30 s the engine reports "not ready" (every caller already treats that as "rules only", so the
//     typing path never waits), the helper is restarted, and the first call after the pause is a probe that either closes the breaker or trips it
//     again. It also asks for a recycle (a clean restart while idle) before the helper reaches the call count where it was measured to fail.
//   * `LuskoWriterEngineLog`: what a helper's stderr may leave on disk: a bounded 0600 file of REASON lines only. A line is kept when it names a
//     failure (abort, out of memory, ...), cut to 160 characters, and refused when it could carry anything typed.
//   * nothing here reads or stores text.

import Foundation

struct LuskoWriterEngineHealth: Equatable {
    enum Outcome: Equatable {
        case success
        case timeout
        case badReply
        /// The socket refused or dropped the connection while the helper was supposed to be serving.
        case transport
    }

    enum Action: Equatable {
        case none
        /// The breaker tripped: restart the helper now.
        case restart
    }

    /// Consecutive failures that trip the breaker.
    static let failuresToTrip = 2
    /// How long the engine reports "not ready" after a trip, before the probe.
    static let pauseAfterTrip: TimeInterval = 30
    /// A clean restart while idle after this many calls since the helper started. Chosen below the measured failure point
    /// (see Tools/lusko-writer-engine-soak.py and docs/lusko/WPW-WRITER.md); 0 disables it.
    var recycleAfterCalls: Int
    /// The helper must have been idle this long before a recycle.
    static let recycleIdleSeconds: TimeInterval = 20

    enum State: Equatable {
        case healthy
        case tripped(until: TimeInterval)
        /// The pause is over; one call is allowed through to find out.
        case probing(inFlight: Bool)
    }

    private(set) var state = State.healthy
    private(set) var consecutiveFailures = 0
    private(set) var callsSinceStart = 0
    private(set) var trips = 0
    private(set) var lastCallAt: TimeInterval = 0
    /// Failure counts by kind, for `writer status` (counts only).
    private(set) var failures: [String: Int] = [:]

    init(recycleAfterCalls: Int = LuskoWriterEngineHealth.defaultRecycleAfterCalls) { self.recycleAfterCalls = recycleAfterCalls }

    static let defaultRecycleAfterCalls = 150

    /// Whether a call may be made now. A tripped breaker says no until its pause is over; then exactly one probe is let through.
    mutating func allows(now: TimeInterval) -> Bool {
        switch state {
        case .healthy:
            return true
        case .tripped(let until):
            guard now >= until else { return false }
            state = .probing(inFlight: true)
            return true
        case .probing(let inFlight):
            if inFlight { return false }
            state = .probing(inFlight: true)
            return true
        }
    }

    /// For `isReady`: true unless the breaker is open (a probe-in-waiting does not count as ready: the next call finds out).
    func isOpen(now: TimeInterval) -> Bool {
        switch state {
        case .healthy: return false
        case .tripped(let until): return now < until
        case .probing(let inFlight): return inFlight
        }
    }

    @discardableResult
    mutating func record(_ outcome: Outcome, now: TimeInterval) -> Action {
        lastCallAt = now
        callsSinceStart += 1
        switch outcome {
        case .success:
            consecutiveFailures = 0
            state = .healthy
            return .none
        case .timeout, .badReply, .transport:
            consecutiveFailures += 1
            failures[Self.name(outcome), default: 0] += 1
            let probing: Bool
            if case .probing = state { probing = true } else { probing = false }
            if probing || consecutiveFailures >= Self.failuresToTrip {
                state = .tripped(until: now + Self.pauseAfterTrip)
                trips += 1
                consecutiveFailures = 0
                return .restart
            }
            return .none
        }
    }

    /// The helper (re)started: its call count starts again, and a tripped breaker waits out its pause on the new process.
    mutating func helperStarted() { callsSinceStart = 0 }

    /// A clean restart is due: enough calls since the helper started, and nothing asked of it for a while.
    func shouldRecycle(now: TimeInterval) -> Bool {
        recycleAfterCalls > 0 && callsSinceStart >= recycleAfterCalls && now - lastCallAt >= Self.recycleIdleSeconds
    }

    private static func name(_ outcome: Outcome) -> String {
        switch outcome {
        case .success: return "success"
        case .timeout: return "timeout"
        case .badReply: return "badReply"
        case .transport: return "transport"
        }
    }
}

enum LuskoWriterEngineLog {
    static let maxLineCharacters = 160
    static let maxFileBytes = 64 * 1024

    /// Words that make a helper's stderr line a REASON (why it stopped or refused). Anything else is progress chatter and is dropped.
    private static let reasonWords = ["error", "fail", "abort", "assert", "fatal", "out of memory", "oom", "exceed", "overflow", "invalid",
                                      "cannot", "can't", "unable", "killed", "signal", "segmentation", "terminate", "exception",
                                      "no space", "timeout", "timed out", "denied"]
    /// Markers that mean a line quotes a request or a reply. Such a line is never kept, whatever else it says.
    private static let quoted = ["<text>", "</text>", "<context>", "\"content\"", "\"messages\"", "prompt:", "input:", "user:"]

    /// The line as it may be stored, or nil when it must not be. Quoted material in brackets or quotes is removed first so a reason such as
    /// `failed to parse "..."` keeps its shape and loses what was inside.
    static func reasonLine(_ raw: String) -> String? {
        let lower = raw.lowercased()
        guard !quoted.contains(where: { lower.contains($0) }), reasonWords.contains(where: { lower.contains($0) }) else { return nil }
        var out = ""
        var depth: Character?
        for ch in raw where !ch.isNewline {
            if let open = depth {
                if ch == open { depth = nil; out += "\(ch)" }
                continue
            }
            switch ch {
            case "\"": depth = "\""; out += "\""
            case "'": depth = "'"; out += "'"
            case "[": depth = "]"; out += "["
            case "{": depth = "}"; out += "{"
            default: out.append(ch)
            }
        }
        let trimmed = out.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(maxLineCharacters))
    }

    /// Appends reason lines to a log held as text, keeping it under `maxFileBytes` by dropping the oldest lines.
    static func appending(_ lines: [String], to existing: String) -> String {
        var all = existing.split(separator: "\n", omittingEmptySubsequences: true).map(String.init) + lines
        var text = all.joined(separator: "\n") + "\n"
        while text.utf8.count > maxFileBytes, all.count > 1 {
            all.removeFirst()
            text = all.joined(separator: "\n") + "\n"
        }
        return text
    }
}

/// Which helper executable the app launches. The `LUSKO_WRITER_HELPER` override (how the test-only stub engine in `Tools/` is reached) is
/// honoured ONLY by the developer build; every other build, release included, ignores it and uses the bundled helper.
enum LuskoWriterHelperResolution {
    static let developerBundleIdentifier = "cloud.noet.lusko.dev"

    static func resolve(override: String?, bundleIdentifier: String?, bundled: URL, isExecutable: (String) -> Bool) -> URL? {
        if let override, !override.isEmpty, bundleIdentifier == developerBundleIdentifier {
            return isExecutable(override) ? URL(fileURLWithPath: override) : nil
        }
        return isExecutable(bundled.path) ? bundled : nil
    }
}
