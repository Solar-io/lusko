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
    /// The override flow takes several screens, so the old-entry advice waits longer there.
    static let overrideStaleAfter: TimeInterval = 120
    /// Seconds without System Settings ever opening before the card takes that as a refusal and leaves.
    static let refusalAfter: TimeInterval = 30
    /// At least the card's height with the stale-entry advice showing.
    static let grownHeight: CGFloat = 260

    /// From macOS 27.3 Accessibility is granted on "System & App Protection Override": an empty list, a
    /// sheet, Apple's warning and a password. 27.2 and earlier still have a list with a switch.
    static func usesProtectionOverride(_ version: OperatingSystemVersion) -> Bool {
        version.majorVersion > 27 || (version.majorVersion == 27 && version.minorVersion >= 3)
    }

    static var usesProtectionOverride: Bool { usesProtectionOverride(ProcessInfo.processInfo.operatingSystemVersion) }

    /// The override card is narrow and tall, to fit beside the sheets on a small screen.
    static let overrideCardWidth: CGFloat = 230
    /// Half the width of the column, centred on the System Settings window, that its sheets and their
    /// buttons occupy (Override System Protections, Allow, sit at the sheet's left edge).
    static let sheetHalfWidth: CGFloat = 270

    /// Like `cardOrigin`, but the card must stay off every button of the flow: beside the window if there is
    /// room, otherwise at the screen edge that is clear of the sheets, over the window's margin.
    static func overrideCardOrigin(card: CGSize, visible: CGRect, settings: CGRect?) -> CGPoint {
        let margin: CGFloat = 20, gap: CGFloat = 12, edge: CGFloat = 8
        let corner = CGPoint(x: visible.maxX - card.width - margin, y: visible.maxY - card.height - margin)
        guard let settings, CGRect(origin: corner, size: card).intersects(settings) else { return corner }
        let beside = [settings.maxX + gap, settings.minX - gap - card.width]
        if let x = beside.first(where: { $0 >= visible.minX && $0 + card.width <= visible.maxX }) {
            return CGPoint(x: x, y: corner.y)
        }
        let right = visible.maxX - edge - card.width, left = visible.minX + edge
        let rightOverlap = settings.midX + sheetHalfWidth - right
        let leftOverlap = left + card.width - (settings.midX - sheetHalfWidth)
        return CGPoint(x: rightOverlap <= max(0, leftOverlap) ? right : left, y: corner.y)
    }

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

    static func showsStaleHint(phase: Phase, secondsInSettings: TimeInterval,
                               after: TimeInterval = staleAfter) -> Bool {
        phase == .inSettings && secondsInSettings >= after
    }

    static func shouldGiveUp(phase: Phase, secondsAwaiting: TimeInterval) -> Bool {
        phase == .awaitingAnswer && secondsAwaiting >= refusalAfter
    }
}
