// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The scratchpad docked at the left or right side of the screen: where it
// sits, where it slides from, when the pointer at that edge opens it, and how
// its tabs stack. Foundation-only so the self-test runner covers it;
// `ScratchpadService` holds the window and `Live/LuskoPadEdgeMonitor` the
// pointer. The notes are the same ones the floating pad and the island show.
// Tests: ./build.sh --test-suite=lusko-pad-dock.

import Foundation

/// Which side of the screen the pad is docked at. Off keeps the floating pad
/// (and the island) exactly as they were.
enum LuskoPadDock: String, CaseIterable {
    case off, left, right

    static let defaultsValue = LuskoPadDock.off.rawValue

    static func sanitized(_ rawValue: String?) -> LuskoPadDock {
        rawValue.flatMap(LuskoPadDock.init(rawValue:)) ?? .off
    }

    static func current(in defaults: UserDefaults = .standard) -> LuskoPadDock {
        sanitized(defaults.string(forKey: DefaultsKey.luskoScratchpadDock))
    }
}

/// What the pointer does at the docked edge. Command is the default: a pad
/// that opens on a bare touch of the edge opens by accident.
enum LuskoPadEdgeOpening: String, CaseIterable {
    case command, hover, off

    static let defaultsValue = LuskoPadEdgeOpening.command.rawValue

    static func sanitized(_ rawValue: String?) -> LuskoPadEdgeOpening {
        rawValue.flatMap(LuskoPadEdgeOpening.init(rawValue:)) ?? .command
    }

    static func current(in defaults: UserDefaults = .standard) -> LuskoPadEdgeOpening {
        sanitized(defaults.string(forKey: DefaultsKey.luskoScratchpadDockEdge))
    }
}

/// The one "Where it opens" choice in Settings, over the two preferences that
/// hold it: the dock side, and the older "its own window, not the island".
enum LuskoPadPlace: Hashable {
    case island, window, left, right

    /// The island is offered only while it can show the pad.
    static func choices(islandShowsPad: Bool) -> [LuskoPadPlace] {
        islandShowsPad ? [.island, .window, .left, .right] : [.window, .left, .right]
    }

    /// The choices behind the icon on the pad itself, in the order they lie on
    /// the screen. The island has a pad of its own and stays a Settings choice.
    static let onThePad: [LuskoPadPlace] = [.left, .window, .right]

    /// Where a pad that is up is standing. A pad moved out of the island floats
    /// while Settings still says island, so this asks the dock side alone.
    static func standing(at dock: LuskoPadDock) -> LuskoPadPlace {
        switch dock {
        case .left: return .left
        case .right: return .right
        case .off: return .window
        }
    }

    func title(language: AppLanguage) -> String {
        switch self {
        case .island: return LuskoToolWords.text("Dynamic Island", language: language)
        case .window: return LuskoToolWords.text("Window", language: language)
        case .left: return LuskoToolWords.text("Left edge", language: language)
        case .right: return LuskoToolWords.text("Right edge", language: language)
        }
    }

    /// The icon on a pad standing here: a sidebar, on the pad's own side once
    /// it has one.
    var padIconName: String { self == .right ? "sidebar.right" : "sidebar.left" }

    /// The icon's tooltip and its name for VoiceOver.
    func padIconLabel(language: AppLanguage) -> String {
        LuskoToolWords.text(dock == .off ? "Dock at the side of the screen" : "Undock or change sides",
                            language: language)
    }

    static func current(dock: LuskoPadDock, standalone: Bool, islandShowsPad: Bool) -> LuskoPadPlace {
        switch dock {
        case .left: return .left
        case .right: return .right
        case .off: return islandShowsPad && !standalone ? .island : .window
        }
    }

    var dock: LuskoPadDock {
        switch self {
        case .left: return .left
        case .right: return .right
        case .island, .window: return .off
        }
    }

    /// The page header's sentence: where opening the pad puts it. Each is one
    /// line in English, so choosing a place does not move the tiles below.
    func openingSentence(language: AppLanguage) -> String {
        switch self {
        case .window: return LuskoAppLaunch.openingSentence(.window, language: language)
        case .island:
            return LuskoToolWords.text("Opens in the Dynamic Island. Double-click it in the sidebar.",
                                       language: language)
        case .left:
            return LuskoToolWords.text("Opens at the left edge. Double-click it in the sidebar to open it.",
                                       language: language)
        case .right:
            return LuskoToolWords.text("Opens at the right edge. Double-click it in the sidebar to open it.",
                                       language: language)
        }
    }

    /// The header's description. "Floating pads" is only true of the window.
    func summary(_ strings: ScratchpadFeatureStrings) -> String {
        self == .window ? strings.hubDescription : strings.panelCaption
    }

    var symbolName: String {
        switch self {
        case .window: return "macwindow"
        case .island: return "rectangle.topthird.inset.filled"
        case .left: return "sidebar.left"
        case .right: return "sidebar.right"
        }
    }

    /// Writes the choice. With the island off, "Window" leaves the island
    /// preference alone, so switching the island on later behaves as before.
    /// Docking switches the shortcut on: a pad hidden at the edge needs a key
    /// that brings it back, and the switch is on the same page.
    func store(islandShowsPad: Bool, in defaults: UserDefaults) {
        let wasDocked = LuskoPadDock.current(in: defaults) != .off
        defaults.set(dock.rawValue, forKey: DefaultsKey.luskoScratchpadDock)
        switch self {
        case .island: defaults.set(false, forKey: DefaultsKey.luskoScratchpadStandalone)
        case .window where islandShowsPad: defaults.set(true, forKey: DefaultsKey.luskoScratchpadStandalone)
        case .window: break
        case .left, .right:
            if !wasDocked { defaults.set(true, forKey: DefaultsKey.scratchpadShortcutEnabled) }
        }
    }
}

/// The docked pad's frame: against the side of the screen, as tall as the
/// room between the menu bar and the Dock less a margin.
enum LuskoPadDockLayout {
    static let defaultWidth: CGFloat = 360
    static let widthRange: ClosedRange<CGFloat> = 280...560
    static let verticalMargin: CGFloat = 16
    private static let minimumHeight: CGFloat = 220

    /// The saved width is a request: a bad value falls back to the default,
    /// and a narrow display wins over a width chosen on a wide one.
    static func width(saved: Double, visibleFrame: CGRect) -> CGFloat {
        let wanted = saved.isFinite && saved >= widthRange.lowerBound ? CGFloat(saved) : defaultWidth
        return clampedWidth(wanted, visibleFrame: visibleFrame)
    }

    static func clampedWidth(_ width: CGFloat, visibleFrame: CGRect) -> CGFloat {
        let room = max(widthRange.lowerBound, visibleFrame.width - 32)
        return min(max(width, widthRange.lowerBound), widthRange.upperBound, room)
    }

    static func frame(side: LuskoPadDock, width: CGFloat, visibleFrame: CGRect) -> CGRect {
        let height = max(minimumHeight, visibleFrame.height - verticalMargin * 2)
        let x = side == .left ? visibleFrame.minX : visibleFrame.maxX - width
        return CGRect(x: x, y: visibleFrame.midY - height / 2, width: width, height: height)
    }

    /// Where the pad slides in from and out to: just past the screen's edge.
    /// Nil when another display is there, where the pad would cross somebody
    /// else's screen on its way; it fades in place instead.
    static func hiddenFrame(side: LuskoPadDock, shown: CGRect, screen: CGRect, screens: [CGRect]) -> CGRect? {
        var hidden = shown
        hidden.origin.x = side == .left ? screen.minX - shown.width : screen.maxX
        let crossed = hidden.insetBy(dx: 1, dy: 1)
        return screens.contains { $0 != screen && $0.intersects(crossed) } ? nil : hidden
    }

    /// The width while the inner edge is dragged: outward from the docked side.
    static func draggedWidth(side: LuskoPadDock, startWidth: CGFloat, pointerDelta: CGFloat,
                             visibleFrame: CGRect) -> CGFloat {
        clampedWidth(startWidth + (side == .left ? pointerDelta : -pointerDelta), visibleFrame: visibleFrame)
    }
}

/// Whether the pointer is pressed against the docked side of a display.
enum LuskoPadEdge {
    /// The wall itself: a display's edge stops the pointer, so it needs no reach.
    static let reach: CGFloat = 2
    /// The ends of the edge belong to hot corners, the menu bar and the Dock.
    static let cornerMargin: CGFloat = 48

    /// The display whose docked edge the pointer is against, or nil. An edge
    /// with another display beyond it is not a wall: the pointer passes
    /// through it on its way there, so it never opens the pad.
    static func screen(at point: CGPoint, side: LuskoPadDock, screens: [CGRect]) -> CGRect? {
        guard side != .off else { return nil }
        return screens.first { screen in
            let edge = side == .left ? screen.minX : screen.maxX
            let beyond = CGPoint(x: side == .left ? edge - 1 : edge + 1, y: point.y)
            // Up to a point past the edge: AppKit may report the wall's own coordinate.
            let inward = side == .left ? point.x - edge : edge - point.x
            return inward >= -1 && inward <= reach
                && point.y >= screen.minY + cornerMargin && point.y <= screen.maxY - cornerMargin
                && !screens.contains { $0 != screen && $0.contains(beyond) }
        }
    }
}

/// Turns pointer moves into one opening per visit to the edge. The rules that
/// keep it from opening by accident:
///   - Command has to be down as the pointer arrives (or right after), so a
///     pointer parked on a scroll bar does nothing during Command-C.
///   - Command alone: other modifiers belong to other features.
///   - A drag never opens it. Window tiling and the Shelf own drags to the edge.
///   - After it fires, the pointer has to leave the edge before it fires again.
struct LuskoPadEdgeWatch {
    enum Step: Equatable {
        case none
        /// Ask again after this long: a resting pointer sends no more moves.
        case wait(TimeInterval)
        case fire(screen: CGRect, byCommand: Bool)
    }

    enum Keys: Equatable { case none, command, other }

    /// How long after arriving Command still counts as held on the way in.
    static let commandGrace: TimeInterval = 0.5
    /// How long a bare pointer rests at the edge in the hover setting.
    static let hoverDwell: TimeInterval = 0.4

    private var arrivedAt: TimeInterval?
    private var isSpent = false

    mutating func pointer(at point: CGPoint, keys: Keys, isDragging: Bool, now: TimeInterval,
                          side: LuskoPadDock, opening: LuskoPadEdgeOpening, screens: [CGRect]) -> Step {
        guard opening != .off, let screen = LuskoPadEdge.screen(at: point, side: side, screens: screens) else {
            arrivedAt = nil
            isSpent = false
            return .none
        }
        if isDragging { isSpent = true }
        guard !isSpent else { return .none }
        let arrival = arrivedAt ?? now
        let isArriving = arrivedAt == nil
        arrivedAt = arrival
        switch keys {
        case .other:
            return .none
        case .command:
            guard now - arrival <= Self.commandGrace else { return .none }
            isSpent = true
            return .fire(screen: screen, byCommand: true)
        case .none:
            guard opening == .hover else { return .none }
            guard now - arrival >= Self.hoverDwell else { return isArriving ? .wait(Self.hoverDwell) : .none }
            isSpent = true
            return .fire(screen: screen, byCommand: false)
        }
    }
}

/// The docked pad's tabs. The pad is narrow but as tall as the screen, so they
/// stack: one full-width row each, instead of a strip where two of them fit.
enum LuskoPadTabStack {
    static let rowHeight: CGFloat = 32
    /// The most of the pad's height the tabs take before they scroll.
    static let heightShare: CGFloat = 0.4
    private static let minimumRows = 3

    /// Every row while they fit; past that a whole number of rows and a half,
    /// so the cut row itself says there are more.
    static func height(count: Int, padHeight: CGFloat) -> CGFloat {
        let all = CGFloat(max(count, 1)) * rowHeight
        let room = padHeight * heightShare
        guard all > room else { return all }
        let rows = max(minimumRows, Int(room / rowHeight))
        guard rows < count else { return all }
        return (CGFloat(rows) - 0.5) * rowHeight
    }

    /// The first words of a note, shown quietly after its name: with names
    /// like "Scratchpad 4" they are what tells one tab from the next. Read
    /// from the note's Markdown without its marks; empty when it has no words.
    static func opening(of markdown: String) -> String {
        for line in markdown.split(maxSplits: 20, whereSeparator: \.isNewline).prefix(20) {
            let words = ScratchpadRichText(markdown: String(line.prefix(160))).string
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if words.contains(where: { $0.isLetter || $0.isNumber }) { return words }
        }
        return ""
    }
}
