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
    /// At least the card's height with the stale-entry advice showing.
    static let grownHeight: CGFloat = 260

    /// Where the card goes, in screen coordinates with the origin at the bottom left. The top right corner, unless System
    /// Settings is there: its switches are at the window's right edge, so the card moves beside or under the window, and on a
    /// screen with no room for that it takes the bottom left corner, over the sidebar.
    /// The card grows downward from its top once the stale-entry advice appears, so that corner keeps room for it.
    static func cardOrigin(card: CGSize, visible: CGRect, settings: CGRect?) -> CGPoint {
        let margin: CGFloat = 20, gap: CGFloat = 12
        let corner = CGPoint(x: visible.maxX - card.width - margin, y: visible.maxY - card.height - margin)
        guard let settings, CGRect(origin: corner, size: card).intersects(settings) else { return corner }
        let beside = [CGPoint(x: settings.maxX + gap, y: corner.y),
                      CGPoint(x: settings.minX - gap - card.width, y: corner.y),
                      CGPoint(x: corner.x, y: settings.minY - gap - card.height)]
        return beside.first { visible.contains(CGRect(origin: $0, size: card)) }
            ?? CGPoint(x: visible.minX + margin, y: visible.minY + margin + max(0, grownHeight - card.height))
    }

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
