// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike RW3 (the Strike design notes section 7, decision 9). PURE and TEST-LINKED. A LARGER change (a sentence
// rewrite, a tone or profile rewrite) is an OFFER the person accepts with a key, never an edit made behind their back. This file
// holds the offer's whole lifecycle with no UI, no clock of its own and no AX, so every rule is unit-tested with fakes:
//
//   * one pending offer at a time (sentence range, original, rewritten text, profile, expiry), bound to the line it was made for;
//   * it ends exactly one way: accepted once, or dismissed (typing, a caret move, a click, a focus change, Escape, or 8 s);
//   * a dismissed or expired sentence is not offered again, and three dismissals of the same kind in one app suppress offers there
//     for the session;
//   * the accept key is swallowed only while an offer is pending (`LuskoWriterOfferKeyPlan`).
//
// Nothing here logs. Only counts and codes leave this file (`writer status`); sentences are held in memory while pending and, as
// SHA-256 keys, in the no-re-offer set (the same way `LuskoWriterRewriteSuppression` keeps them), cleared on quit.

import Foundation

/// Why a pending offer ended without being accepted.
enum LuskoWriterOfferDismissal: String, CaseIterable, Equatable {
    case typed, caretMove, click, focusChange, expired, escape
}

extension LuskoWriterOfferDismissal {
    /// What a key press means to a pending offer: Escape dismisses it on purpose, an arrow, Home, End, Page Up or Page Down moves the
    /// caret, anything else is typing. (Virtual key codes: Escape 53; arrows 123-126; Home 115, End 119, Page Up 116, Page Down 121.)
    static func forKey(code: UInt16) -> LuskoWriterOfferDismissal {
        switch code {
        case 53: return .escape
        case 123...126, 115, 116, 119, 121: return .caretMove
        default: return .typed
        }
    }
}

/// The codes `writer status` reports as `lastOfferSkip` (no text).
enum LuskoWriterOfferSkip {
    static let pending = "offer-pending"
    static let dismissed = "offer-dismissed"
    static let appSuppressed = "offer-app-suppressed"
    static let excludedApp = "excluded-app"
    static let secureField = "secure-field"
    static let imeComposing = "ime-composing"
}

struct LuskoWriterPendingOffer: Equatable {
    var bundleID: String
    var pid: Int32
    /// The whole buffer the offer was made for. Accepting is only allowed while the shadow still equals it (the stale guard).
    var line: String
    /// The sentence's UTF-16 range inside `line`.
    var range: Range<Int>
    var original: String
    var rewritten: String
    var profileID: String
    /// SHA-256 of `original` (`LuskoWriterRewriteSuppression.key`): the no-re-offer and undo-suppression key.
    var key: String
    /// Uptime seconds when the offer lapses. Set by `LuskoWriterOfferBook.present`.
    var expiresAt: TimeInterval = 0
}

/// May an offer be made here at all? Excluded apps, secure fields and an active IME composition never get one.
enum LuskoWriterOfferGate {
    /// The skip code, or nil when an offer is allowed. `composing` nil means AX could not say, which is treated as not composing
    /// (the stale guard and the verified write still protect the field).
    static func block(excluded: Bool, secureInput: Bool, composing: Bool?) -> String? {
        if excluded { return LuskoWriterOfferSkip.excludedApp }
        if secureInput { return LuskoWriterOfferSkip.secureField }
        if composing == true { return LuskoWriterOfferSkip.imeComposing }
        return nil
    }
}

final class LuskoWriterOfferBook {
    /// Seconds an offer stays up (8 s). A starting value, like every Strike timing.
    static let lifetime: TimeInterval = 8
    /// Escapes in one app that stop offers there for the session (typing past an offer never counts).
    static let suppressAfter = 3

    private let lock = NSLock()
    private let now: () -> TimeInterval
    private var current: LuskoWriterPendingOffer?
    private var dismissedKeys: Set<String> = []
    private var kindCounts: [String: Int] = [:]
    private var suppressedApps: Set<String> = []
    private var shownCount = 0
    private var acceptedCount = 0
    private var dismissedCount = 0
    private var lastSkipCode: String?

    init(now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) { self.now = now }

    var pending: LuskoWriterPendingOffer? { lock.withLock { current } }
    var isPending: Bool { lock.withLock { current != nil } }
    var counters: (shown: Int, accepted: Int, dismissed: Int, lastSkip: String?) {
        lock.withLock { (shownCount, acceptedCount, dismissedCount, lastSkipCode) }
    }

    /// Why an offer for this sentence in this app must not be made now, or nil. Checked BEFORE the model is asked.
    func blocked(bundleID: String, key: String) -> String? {
        lock.withLock { blockedLocked(bundleID: bundleID, key: key) }
    }

    private func blockedLocked(bundleID: String, key: String) -> String? {
        if current != nil { return LuskoWriterOfferSkip.pending }
        if suppressedApps.contains(bundleID) { return LuskoWriterOfferSkip.appSuppressed }
        if dismissedKeys.contains(key) { return LuskoWriterOfferSkip.dismissed }
        return nil
    }

    func noteSkip(_ code: String) { lock.withLock { lastSkipCode = code } }

    /// Stores `offer` as the pending one. Returns the skip code when it may not be (and stores nothing), else nil.
    /// `lifetime` is `LuskoWriterSettings.waitingSeconds`: "Note stays for", with a floor so the offer can still be answered.
    func present(_ offer: LuskoWriterPendingOffer, lifetime: TimeInterval = LuskoWriterOfferBook.lifetime) -> String? {
        lock.withLock {
            if let code = blockedLocked(bundleID: offer.bundleID, key: offer.key) {
                lastSkipCode = code
                return code
            }
            var stored = offer
            stored.expiresAt = now() + lifetime
            current = stored
            shownCount += 1
            return nil
        }
    }

    /// Ends the pending offer without applying it. Returns the dismissed offer, or nil when none was pending.
    @discardableResult
    func dismiss(_ kind: LuskoWriterOfferDismissal) -> LuskoWriterPendingOffer? {
        lock.withLock {
            guard let offer = current else { return nil }
            current = nil
            dismissedCount += 1
            // Guard audit E4: typing on, moving the caret, clicking or switching apps is NOT a rejection. Only Escape says "no": it is
            // the only kind that counts toward switching offers off in an app, and an offer that lapsed unanswered is not offered again,
            // but a sentence the writer typed past (or clicked away from) may be offered again.
            if kind == .escape || kind == .expired { dismissedKeys.insert(offer.key) }
            guard kind == .escape else { return offer }
            let slot = offer.bundleID + "\u{1F}" + kind.rawValue
            let count = (kindCounts[slot] ?? 0) + 1
            kindCounts[slot] = count
            if count >= Self.suppressAfter { suppressedApps.insert(offer.bundleID) }
            return offer
        }
    }

    /// Dismisses the offer when its time is up. True when it did.
    @discardableResult
    func expireIfDue() -> Bool {
        let due = lock.withLock { () -> Bool in
            guard let offer = current else { return false }
            return now() >= offer.expiresAt
        }
        return due && dismiss(.expired) != nil
    }

    /// Takes the pending offer for acceptance: exactly once, and never after it lapsed (an overdue offer is dismissed as expired).
    func takeForAccept() -> LuskoWriterPendingOffer? {
        let overdue = lock.withLock { () -> Bool in
            guard let offer = current else { return false }
            return now() >= offer.expiresAt
        }
        if overdue {
            dismiss(.expired)
            return nil
        }
        return lock.withLock {
            guard let offer = current else { return nil }
            current = nil
            acceptedCount += 1
            return offer
        }
    }
}

/// The accept key is swallowed ONLY while an offer is pending: with nothing pending the plan registers nothing, so the key reaches
/// the app untouched. A chord becomes a Carbon hot key (the hot key owns the press), a double tap goes to the modifier monitor.
enum LuskoWriterOfferKeyPlan {
    struct Plan: Equatable {
        var chord: GlobalShortcut?
        var doubleTap: LuskoWriterDoubleTapModifier?
        static let none = Plan(chord: nil, doubleTap: nil)
    }

    /// Is this key-down the accept chord? Exact modifiers, whatever the event's source (a real keyboard, a posted or scripted event).
    static func isAcceptChord(binding: LuskoWriterHotkeyBinding, keyCode: Int, shift: Bool, control: Bool, option: Bool, command: Bool) -> Bool {
        guard case .chord(let shortcut) = binding, Int64(keyCode) == shortcut.keyCode else { return false }
        var pressed: GlobalShortcutModifiers = []
        if shift { pressed.insert(.shift) }
        if control { pressed.insert(.control) }
        if option { pressed.insert(.option) }
        if command { pressed.insert(.command) }
        return pressed == shortcut.modifiers
    }

    static func plan(binding: LuskoWriterHotkeyBinding, pending: Bool) -> Plan {
        guard pending else { return .none }
        switch binding {
        case .none: return .none
        case .chord(let shortcut): return Plan(chord: shortcut, doubleTap: nil)
        case .doubleTap(let modifier): return Plan(chord: nil, doubleTap: modifier)
        }
    }
}

/// What the pill shows.
enum LuskoWriterOfferPreview {
    static let limit = 72

    /// The rewritten sentence on one line, cut with an ellipsis when it is longer than `limit` characters.
    static func text(_ rewritten: String, limit: Int = LuskoWriterOfferPreview.limit) -> String {
        let flat = rewritten.split(whereSeparator: { $0.isNewline }).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        guard flat.count > limit else { return flat }
        return String(flat.prefix(max(1, limit - 1))).trimmingCharacters(in: .whitespaces) + "\u{2026}"
    }

    static func keyName(_ binding: LuskoWriterHotkeyBinding) -> String {
        switch binding {
        case .none: return ""
        case .chord(let shortcut): return shortcut.displayString
        case .doubleTap(let modifier):
            switch modifier {
            case .shift: return "Shift Shift"
            case .control: return "Control Control"
            case .option: return "Option Option"
            case .command: return "Command Command"
            }
        }
    }
}
