// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The chips in the Capture+ hint bar ("1-4", Return, S, Z, C, R) used to be
// pictures of keys. They looked like buttons, and a click on one fell through
// the bar to the overlay underneath, which read it as "click a window" and took
// a screenshot nobody asked for. Each chip is now a real button that does what
// its key does, through this one table, so a click and a key press cannot drift.
//
// TEST-LINKED: Foundation only.

import Foundation

/// What a chip does. One case per key shown in the bar.
enum LuskoCaptureChip: CaseIterable, Equatable {
    case nextMode
    case captureScreen
    case scrolling
    case zoom
    case copyColor
    case repeatRegion

    /// The only chip that takes a picture, and its tooltip says so.
    var capturesImmediately: Bool { self == .captureScreen }

    func perform(on target: LuskoCaptureChipTarget) {
        switch self {
        case .nextMode: target.chipSelectNextMode()
        case .captureScreen: target.chipCaptureScreen()
        case .scrolling: target.chipToggleScrolling()
        case .zoom: target.chipToggleZoom()
        case .copyColor: target.chipCopyColor()
        case .repeatRegion: target.chipRepeatRegion()
        }
    }
}

/// The selection session, as the chips see it.
protocol LuskoCaptureChipTarget: AnyObject {
    func chipSelectNextMode()
    func chipCaptureScreen()
    func chipToggleScrolling()
    func chipToggleZoom()
    func chipCopyColor()
    func chipRepeatRegion()
}

enum LuskoCaptureChipModes {
    /// The mode after `current`, wrapping. Nil when there is nothing to move to.
    static func next<T: Equatable>(after current: T, in available: [T]) -> T? {
        guard available.count > 1, let index = available.firstIndex(of: current) else { return nil }
        return available[(index + 1) % available.count]
    }
}
