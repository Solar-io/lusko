// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike input-layer restructure, STEP 2 (STRIKE_INPUT_LAYER_REVIEW.md sections 1-3). PURE and TEST-LINKED. A FIELD SESSION ties the shadow
// buffer to the field it was typed into. The shadow used to be one global buffer keyed only by the frontmost app, with a lifecycle guessed
// from reset events that can be lost (a new document made by a menu or a script posts none, and a focus observer that fails to register
// never fires for the app's whole run). Now every word boundary re-reads the focused element from Accessibility and compares its identity
// (pid + element hash) with the session's. A different field ends the session: what was typed before the last look belongs to the old
// field, so it is dropped, and what was typed since is kept only as far as the new field's own text agrees with it.
//
//   [no session] --first boundary, AX names an element--> ACTIVE(identity, generation)
//   ACTIVE --boundary, same element--> ACTIVE (observed point moves to the end of the shadow)
//   ACTIVE --boundary, other element--> ENDED --> ACTIVE(new identity, generation + 1)   (no write, no blame)
//   any state --click / navigation / chord / Tab / Esc / Return / app switch / secure input / IME--> the shadow resets (unchanged)
//
// Nothing here holds typed text beyond the shadow the tap already keeps in memory.

import Foundation

/// Which field a session belongs to. The element hash is `LuskoWriterAXIdentity.of(element)`: equal for two references to one element.
struct LuskoWriterFieldIdentity: Equatable {
    var pid: Int32
    var element: Int
    /// The window the field is in (0 = unknown). Chromium and Electron editors are remounted by their framework mid-typing, which changes the
    /// element's hash while pid, window and text stay: for an app read through the accessibility opt-in the identity falls back to pid + window
    /// when the text still lines up (`LuskoWriterTapCore.reconcileSession(relaxed:)`).
    var window = 0
}

struct LuskoWriterFieldSession: Equatable {
    var id: Int
    var identity: LuskoWriterFieldIdentity
    var generation: Int
}

enum LuskoWriterSessionChange: Equatable {
    /// The same field as at the last look.
    case same
    /// A session began, or the field changed under the typist. `kept` is the shadow now (the part that belongs to this field).
    case newField(kept: String)
}

enum LuskoWriterSessionReconcile {
    /// Keys the host may not have applied yet when the field is read: the field can trail the keys by this many characters.
    static let maxLag = 8

    /// The part of `segment` (the keys typed since the last look at the old field) that belongs to the field whose text before the caret is
    /// `fieldTail`. The field trails the keys by up to `maxLag` characters, so the segment's last `m` characters may not be in the field yet:
    /// the longest suffix of `segment` minus its last `m` characters that the field ends with (case, quotes and the like folded: the
    /// host capitalises) is what the field and the keys agree on, and the kept text is that plus the `m` trailing keys.
    ///
    /// * `fieldTail` nil (AX gave no text): the segment is kept as it is.
    /// * No agreement at all and the field is empty before the caret: a fresh field the keys have not reached yet; the segment is kept.
    /// * No agreement and the field holds text: the keys are not this field's (foreign); nothing is kept.
    static func kept(segment: String, fieldTail: String?, maxLag: Int = maxLag) -> String {
        guard let fieldTail else { return segment }
        let keys = Array(segment)
        let field = LuskoWriterAX.hostFolded(fieldTail)
        var best: (agreed: Int, lag: Int)?
        for lag in 0...min(maxLag, keys.count) {
            let body = keys.dropLast(lag)
            // A lone space or a letter that two unrelated fields happen to share is not agreement: at least three characters (or the whole
            // body when it is shorter), and at least one that is not whitespace.
            let needed = min(3, body.count)
            var k = body.count
            while k >= max(1, needed) {
                let candidate = String(body.suffix(k))
                if candidate.contains(where: { !$0.isWhitespace }), field.hasSuffix(LuskoWriterAX.hostFolded(candidate)) { break }
                k -= 1
            }
            let agreed = k >= max(1, needed) ? k : 0
            if agreed >= 1, best == nil || agreed > best!.agreed { best = (agreed, lag) }
            if agreed == body.count, agreed >= 1 { break }          // the whole body agrees: nothing longer exists
        }
        if let best { return String(keys.suffix(best.agreed + best.lag)) }
        return fieldTail.isEmpty ? segment : ""
    }
}
