// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-5 (docs/lusko/WPW-WRITER.md §5.5). PURE and TEST-LINKED: Foundation only.
//
// Strike takes over the FIRST Cmd-Z after one of its fixes, and only while the fix is fresh (under 10 s), nothing but
// Strike's own keys were typed since, and the same app is in front. Otherwise Cmd-Z belongs to the app, exactly as
// if Strike were not there. The record holds the text before and after, so the revert is the inverse key plan and
// restores the original EXACTLY. A message already sent by Return has no undo and no record.

import Foundation

struct LuskoWriterUndoRecord: Equatable {
    enum Method: String, Equatable { case keyPlan, axRange }

    var pid: Int32
    var bundleID: String
    var method: Method
    /// The line as typed (the shadow text before the fix) and as fixed.
    var before: String
    var after: String
    /// UTF-16 length of `after`: where the caret sat when the fix finished.
    var anchor: Int
    var at: TimeInterval
    /// Words the fix changed (the originals), for the session ignore list.
    var changedWords: [String] = []
    /// WPW-8 (§5.5): identity of the focused AX element when the fix was written; nil when AX could not say.
    var elementID: Int?
    /// RW3: for a sentence rewrite, the SHA-256 key of the sentence as typed (three undos suppress it). Nil for word fixes.
    var sentenceKey: String? = nil
    /// SENTENCE REVIEW: the write replaced one span of a sentence by AX range. Undo finds the sentence by its text in the field and puts
    /// the span back, so it works even after the person has typed on (the keys are after the sentence, not in it).
    var span: LuskoWriterUndoSpan? = nil
}

struct LuskoWriterUndoSpan: Equatable {
    /// The sentence as the review left it, and where in it (UTF-16) the replacement sits.
    var sentenceAfter: String
    /// Where the sentence starts in the field (UTF-16, absolute). The revert accepts the sentence at exactly that place and nowhere
    /// else: a second copy of the same words, an edit before it, or a host rewrite makes the revert stand down.
    var fieldStart: Int
    var range: Range<Int>
    /// What the span said before the review.
    var before: String
}

struct LuskoWriterUndoBook: Equatable {
    /// §5.5: a fix older than this is not Strike's to undo.
    static let window: TimeInterval = 10

    private(set) var record: LuskoWriterUndoRecord?
    /// Real keys (and clicks) since the record was stored; Strike's own posted keys are never counted.
    private(set) var keysSince = 0
    private var revertCounts: [String: Int] = [:]
    /// Words whose fix was reverted three times this session: the pipeline's G9 refuses them from then on (and the flow persists them).
    private(set) var ignoredWords: Set<String> = []

    mutating func store(_ new: LuskoWriterUndoRecord) {
        record = new
        keysSince = 0
    }

    mutating func clear() {
        record = nil
        keysSince = 0
    }

    /// A real key or click happened. Any of them makes the record unsafe to revert.
    mutating func noteKey() {
        guard record != nil else { return }
        keysSince += 1
    }

    /// WPW-7 delta (spec 2.5, Charm's behaviour): the third revert of the same word's fix suppresses it (it was twice before).
    static let revertsToSuppress = 3

    /// WPW-8: the panel's Undo button is pressed after the person has moved the pointer to the menu bar, so it gets a
    /// longer window than Cmd-Z. It keeps the rule that matters: no real key or click since the fix.
    static let panelWindow: TimeInterval = 60

    func shouldIntercept(now: TimeInterval, pid: Int32) -> Bool {
        eligible(now: now, pid: pid, window: Self.window)
    }

    /// Whether the panel may offer Undo for the stored record.
    func canUndoFromPanel(now: TimeInterval, pid: Int32) -> Bool {
        eligible(now: now, pid: pid, window: Self.panelWindow, allowTypedSince: true)
    }

    private func eligible(now: TimeInterval, pid: Int32, window: TimeInterval, allowTypedSince: Bool = false) -> Bool {
        guard let record else { return false }
        // A span record is found again by its text, so keys typed after the sentence do not make it unsafe; only Cmd-Z, which the
        // person means for the LAST thing they did, still needs "nothing since".
        return (keysSince == 0 || (allowTypedSince && record.span != nil)) && pid == record.pid && now - record.at <= window && now >= record.at
    }

    /// §5.5: "the same pid (and AX element, when known) is focused". A record with no element id (AX could not say when
    /// the fix was written) imposes nothing; a record WITH one is reverted only when the focused element is that one,
    /// and an unreadable focus counts as not matching.
    static func elementMatches(record: Int?, current: Int?) -> Bool {
        guard let record else { return true }
        return current == record
    }

    /// Takes the record for reverting when the rules allow, clearing it and counting the reverted words.
    mutating func take(now: TimeInterval, pid: Int32) -> LuskoWriterUndoRecord? {
        takeRecord(now: now, pid: pid, window: Self.window)
    }

    /// The panel's Undo: the same, with the panel's longer window.
    mutating func takeForPanel(now: TimeInterval, pid: Int32) -> LuskoWriterUndoRecord? {
        takeRecord(now: now, pid: pid, window: Self.panelWindow, allowTypedSince: true)
    }

    private mutating func takeRecord(now: TimeInterval, pid: Int32, window: TimeInterval, allowTypedSince: Bool = false) -> LuskoWriterUndoRecord? {
        guard eligible(now: now, pid: pid, window: window, allowTypedSince: allowTypedSince), let taken = record else { return nil }
        clear()
        for word in taken.changedWords {
            let key = word.lowercased()
            revertCounts[key, default: 0] += 1
            if revertCounts[key, default: 0] >= Self.revertsToSuppress { ignoredWords.insert(key) }
        }
        return taken
    }

    /// Cmd-Z, with no other modifier, on the Z key.
    static func isUndoShortcut(keyCode: Int, command: Bool, shift: Bool, option: Bool, control: Bool) -> Bool {
        keyCode == LuskoWriterKeyCode.z && command && !shift && !option && !control
    }
}
