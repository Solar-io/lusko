// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The call recorder's seam (docs/lusko/WPN-FILER-REBUILD.md §0.8). PURE, TEST-LINKED. The gated provider hands every underlying request to a
// recorder, exact as sent, with its exact reply, tokens, time and any web tool the model used. A repair retry is its own record. A recorder
// is optional: with none, nothing is kept, which is what folder runs do. The activity log stays metadata-only; this is the one place that
// holds what was sent, and a person opts in to it by working in Workbench.

import Foundation

struct LuskoAICallRecord: Sendable, Equatable {
    var stage: String
    var runID: Int64?
    var fileIDs: [String]
    var provider: String
    var model: String
    var messages: [LuskoAIMessage]
    var schema: LuskoJSONValue?
    var maxOutputTokens: Int
    var webTools: Bool
    var replyText: String
    var usage: LuskoAIUsage?
    var toolUses: [LuskoAIToolUse]
    var elapsed: TimeInterval
    /// `ok` or `error`.
    var outcome: String
    var error: String?
    var at: Date
}

protocol LuskoAICallRecording: Sendable {
    func record(_ call: LuskoAICallRecord)
}
