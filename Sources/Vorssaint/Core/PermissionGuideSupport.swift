// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import Foundation

/// What the floating permission guide may say. The card used to claim "macOS opened System Settings"
/// the moment it appeared, while the macOS prompt (Open System Settings / Deny) was still on screen, and
/// after Deny it waited for ever and offered advice about stale entries over the app. It now says only
/// what is true: System Settings running means the person went there; otherwise the prompt is still
/// theirs to answer, and no answer for a while is a refusal the card respects by leaving.
enum PermissionGuideSupport {
    enum Phase: Equatable {
        case granted
        /// The macOS prompt is, or was, the person's to answer; System Settings is not running.
        case awaitingAnswer
        /// System Settings is running: the three steps are true.
        case inSettings
    }

    /// Seconds in System Settings before "already on?" advice about an old entry is worth showing.
    static let staleAfter: TimeInterval = 12
    /// Seconds without System Settings ever opening before the card takes that as a refusal and leaves.
    static let refusalAfter: TimeInterval = 30

    static func phase(granted: Bool, settingsRunning: Bool) -> Phase {
        if granted { return .granted }
        return settingsRunning ? .inSettings : .awaitingAnswer
    }

    static func showsStaleHint(phase: Phase, secondsInSettings: TimeInterval) -> Bool {
        phase == .inSettings && secondsInSettings >= staleAfter
    }

    static func shouldGiveUp(phase: Phase, secondsAwaiting: TimeInterval) -> Bool {
        phase == .awaitingAnswer && secondsAwaiting >= refusalAfter
    }
}
