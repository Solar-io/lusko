// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// PURE and TEST-LINKED. What `writer status` can say about the Manual fix and rewrite, so "I pressed the key and nothing happened"
// can be told apart from outside: did the hotkey fire, which app was in front, and how the last press ended. Codes, counts and
// bundle ids only. NEVER any text from the field (the privacy rule of this folder), and nothing is written to disk: it lives for
// the session, like the rewrite counters.

import Foundation

/// What a Manual run did besides its outcome. Filled by `LuskoWriterManualController`.
struct LuskoWriterManualTrace: Equatable {
    /// How the text was first read: "ax" (Accessibility) or "paste" (copy through the clipboard); nil when the run never got that far.
    var read: String?
    /// The model took part in at least one sentence.
    var modelUsed = false
    /// The model answered with the sentence as it was (a rewrite found nothing to change).
    var modelReturnedSame = false
}

/// The last Manual press: one record, replaced by the next.
struct LuskoWriterManualRecord: Equatable {
    var at: Date
    var rewrite: Bool
    var bundleID: String?
    /// `fixed`, `unchanged`, `held-back`, `could-not-review`, `refused`, `nothing-to-fix`, `too-long`, `field-changed`, `cancelled`,
    /// `timed-out`, `busy` or `failed`.
    var result: String
    /// The refusal or failure code, or the review reason class; nil when there is none.
    var reason: String?
    var scope: String?
    /// How the fix was written: "ax" or "paste". Only for a fix.
    var method: String?
    /// How the text was read: "ax" or "paste". Nil when the run stopped before reading.
    var read: String?
    var modelUsed: Bool
    var modelReturnedSame: Bool

    init(at: Date, rewrite: Bool, bundleID: String?, outcome: LuskoWriterManualOutcome, trace: LuskoWriterManualTrace) {
        self.at = at
        self.rewrite = rewrite
        self.bundleID = bundleID
        let described = outcome.diagnostic
        result = described.result
        reason = described.reason
        scope = described.scope
        method = described.method
        read = trace.read
        modelUsed = trace.modelUsed
        modelReturnedSame = trace.modelReturnedSame
    }

    var json: [String: Any] {
        [
            "at": ISO8601DateFormatter().string(from: at),
            "kind": rewrite ? "rewrite" : "fix",
            "bundleID": bundleID ?? NSNull(),
            "result": result,
            "reason": reason ?? NSNull(),
            "scope": scope ?? NSNull(),
            "method": method ?? NSNull(),
            "read": read ?? NSNull(),
            "modelUsed": modelUsed,
            "modelReturnedSame": modelReturnedSame,
        ]
    }
}

extension LuskoWriterManualOutcome {
    /// The outcome as codes for `writer status`.
    var diagnostic: (result: String, reason: String?, scope: String?, method: String?) {
        switch self {
        case .fixed(let method, let scope, _): return ("fixed", nil, scope.rawValue, method.rawValue)
        case .unchanged(let scope): return ("unchanged", nil, scope.rawValue, nil)
        case .heldBack: return ("held-back", nil, nil, nil)
        case .couldNotReview(let reason): return ("could-not-review", reason, nil, nil)
        case .refused(let why): return ("refused", "\(why)", nil, nil)
        case .nothingToFix: return ("nothing-to-fix", nil, nil, nil)
        case .tooLong: return ("too-long", nil, nil, nil)
        case .fieldChanged: return ("field-changed", nil, nil, nil)
        case .cancelled: return ("cancelled", nil, nil, nil)
        case .timedOut: return ("timed-out", nil, nil, nil)
        case .busy: return ("busy", nil, nil, nil)
        case .failed(let why): return ("failed", why.rawValue, nil, nil)
        }
    }
}
