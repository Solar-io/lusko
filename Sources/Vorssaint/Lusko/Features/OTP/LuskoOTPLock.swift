// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One-time codes (WPO-OTP §5.3): when the codes are readable. A pure state machine; the Live service feeds it
// the clock and the system events, and decides what to do on a relock. TEST-LINKED, Foundation only.

import Foundation

/// What can lock the codes at once, whatever the unlock window says.
enum LuskoOTPLockEvent: Equatable, CaseIterable {
    case sleep, screenLocked, screensaver, sessionResigned, moduleDisabled, lockTurnedOn
}

/// Actions that may ask for a fresh authentication.
enum LuskoOTPGuardedAction: Equatable, CaseIterable {
    case turnOffLock, lengthenWindow, deleteAccount, editAccount, reveal, addAccount, exportAccounts
}

struct LuskoOTPLockPolicy: Equatable {
    enum State: Equatable {
        case locked
        /// `until` is nil for `.everyOpen`, which lasts until the panel closes.
        case unlocked(until: Date?)
    }

    private(set) var state: State = .locked
    private(set) var settings: LuskoOTPLockSettings
    /// When the person last authenticated. The window counts from here, never from later activity.
    private var authenticatedAt: Date?

    init(settings: LuskoOTPLockSettings = LuskoOTPLockSettings(requireUnlock: true, window: .default)) {
        self.settings = settings
    }

    // MARK: Reading

    /// Whether codes may be shown now. With the lock off they always may. Otherwise the window is checked against
    /// `now` itself, so a missed `tick` cannot leave an expired unlock open.
    func isUnlocked(now: Date) -> Bool {
        guard settings.requireUnlock else { return true }
        guard case .unlocked(let until) = state, let authenticatedAt else { return false }
        // The clock moved back past the moment of authentication: no longer provable, so locked.
        guard now >= authenticatedAt else { return false }
        if let until { return now < until }
        return true
    }

    /// Whether `action` must be preceded by an authentication of its own, even while unlocked.
    func needsFreshAuthentication(_ action: LuskoOTPGuardedAction, now: Date) -> Bool {
        switch action {
        case .turnOffLock, .lengthenWindow, .deleteAccount, .exportAccounts: return true
        case .editAccount: return settings.requireUnlock
        case .reveal: return !isUnlocked(now: now)
        case .addAccount: return false
        }
    }

    /// Whether choosing `new` instead of `old` keeps the codes readable for longer. `.lengthenWindow` is for this.
    static func lengthens(from old: LuskoOTPLockWindow, to new: LuskoOTPLockWindow) -> Bool {
        func length(_ window: LuskoOTPLockWindow) -> Int { window.stored }
        return length(new) > length(old)
    }

    // MARK: Inputs

    mutating func authenticated(at now: Date) {
        authenticatedAt = now
        state = .unlocked(until: settings.window.seconds.map { now.addingTimeInterval($0) })
    }

    /// Relocks when the window has run out. Returns whether it just did, so the caller can drop what it holds.
    @discardableResult
    mutating func tick(now: Date) -> Bool {
        guard case .unlocked = state, settings.requireUnlock, !isUnlocked(now: now) else { return false }
        relock()
        return true
    }

    /// `.everyOpen` ends with the panel. Returns whether it relocked.
    @discardableResult
    mutating func panelClosed(now: Date) -> Bool {
        guard case .unlocked = state else { return false }
        if settings.window == .everyOpen { relock(); return true }
        return tick(now: now)
    }

    /// Every event locks at once, whatever the window. Returns whether anything was open.
    @discardableResult
    mutating func event(_ event: LuskoOTPLockEvent) -> Bool {
        let wasOpen: Bool
        if case .unlocked = state { wasOpen = true } else { wasOpen = false }
        relock()
        return wasOpen
    }

    /// New preferences. Turning the lock on locks. A different window can only bring the end of a current unlock
    /// closer (counted from the same authentication): shortening takes effect now, every-open relocks, and a
    /// longer window keeps the old deadline. A longer window applies from the next authentication, which the
    /// caller asks for first (`needsFreshAuthentication(.lengthenWindow)`).
    mutating func apply(_ new: LuskoOTPLockSettings) {
        let wasOff = !settings.requireUnlock
        settings = new
        if new.requireUnlock, wasOff { relock(); return }
        if case .unlocked(let oldUntil) = state, let authenticatedAt {
            // Never extend or remove the current deadline. Every-open ends with the panel, so moving a timed
            // unlock to it relocks now; a timed window is clamped to the earlier of the two deadlines.
            guard let seconds = new.window.seconds else {
                if oldUntil != nil { relock() }
                return
            }
            let proposed = authenticatedAt.addingTimeInterval(seconds)
            state = .unlocked(until: oldUntil.map { min($0, proposed) } ?? proposed)
        }
    }

    private mutating func relock() {
        state = .locked
        authenticatedAt = nil
    }
}
