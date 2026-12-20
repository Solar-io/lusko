// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F v2 W3. Keeping a float and its real source window glued 1:1
// (docs/lusko/WPF-FLOAT-V2.md §3.3). The float and the window each have a
// frame; this decides, from one side's change, what the other side must do.
//
// Every frame here is in CG global TOP-LEFT coordinates (the space Accessibility
// reports in). The AppKit float frame is converted at the edge with
// `cgFrame(forAppKit:)`. Pure: no window, no Accessibility call. The live driver
// feeds events in and applies the returned `Action`.
//
// Two loops are possible and both are closed here:
//   * the float is moved -> we move the window -> the window reports a move ->
//     we move the float. An event whose frame is within `tolerance` of the last
//     agreed frame is an ECHO of our own write and is ignored.
//   * the window refuses (or only partly obeys) a move or resize. Reading the
//     window back after a write and adopting what it actually did stops us
//     from pushing the same request again and again.

import CoreGraphics

enum LuskoFloatGlue {
    /// Points. A read-back, or an event, this close to the agreed frame on every
    /// edge is the same frame (AppKit rounds to whole points; some apps snap).
    static let tolerance: CGFloat = 2
    /// Consecutive read-backs that disagree before an axis is called refused.
    static let refusalLimit = 3

    // MARK: Coordinate spaces

    static func cgFrame(forAppKit rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        LuskoFloatScale.cgRect(fromAppKit: rect, primaryHeight: primaryHeight)
    }

    static func appKitFrame(forCG rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        LuskoFloatScale.appKitRect(fromCG: rect, primaryHeight: primaryHeight)
    }

    // MARK: Comparison

    static func isSamePosition(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
    }

    static func isSameSize(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
    }

    static func isSame(_ a: CGRect, _ b: CGRect) -> Bool {
        isSamePosition(a, b) && isSameSize(a, b)
    }

    // MARK: Decisions

    enum Action: Equatable {
        case none
        /// Write this frame to the real window.
        case driveWindow(CGRect)
        /// Write this frame to the float.
        case moveFloat(CGRect)
        /// Write `window` to the real window AND `float` to the float (a clamp:
        /// the window refuses an axis, so the float must not keep it either).
        case both(window: CGRect, float: CGRect)
    }

    /// What Lusko could not do to the window, for the float to say so.
    enum Refusal: Equatable {
        case position
        case size
        case positionAndSize
    }

    struct Sync: Equatable {
        /// The last frame the float and the window were both held at.
        private(set) var agreed: CGRect?
        /// The user is dragging or resizing the float right now.
        private(set) var userDriving = false
        private(set) var positionMisses = 0
        private(set) var sizeMisses = 0

        init() {}

        var positionRefused: Bool { positionMisses >= LuskoFloatGlue.refusalLimit }
        var sizeRefused: Bool { sizeMisses >= LuskoFloatGlue.refusalLimit }

        var refusal: Refusal? {
            switch (positionRefused, sizeRefused) {
            case (true, true): return .positionAndSize
            case (true, false): return .position
            case (false, true): return .size
            case (false, false): return nil
            }
        }

        /// First attachment: the window wins. The float adopts where the window
        /// is, so attaching never moves anyone's window.
        mutating func begin(windowFrame: CGRect) -> Action {
            agreed = windowFrame
            positionMisses = 0
            sizeMisses = 0
            userDriving = false
            return .moveFloat(windowFrame)
        }

        /// Accessibility says an axis cannot be written (`AXUIElementIsAttributeSettable`):
        /// there is nothing to learn from trying, so it starts refused.
        mutating func declareUnsettable(position: Bool, size: Bool) {
            if position { positionMisses = LuskoFloatGlue.refusalLimit }
            if size { sizeMisses = LuskoFloatGlue.refusalLimit }
        }

        mutating func beginUserDrive() { userDriving = true }

        /// The float moved or resized (for any reason). `frame` is the float's.
        mutating func floatChanged(_ frame: CGRect) -> Action {
            guard let agreed else { return .none }
            // Echo of a write we made to the float ourselves.
            if LuskoFloatGlue.isSame(frame, agreed) { return .none }
            var target = frame
            if positionRefused { target.origin = agreed.origin }
            if sizeRefused { target.size = agreed.size }
            if LuskoFloatGlue.isSame(target, agreed) {
                // Nothing the window will take: put the float back where it is.
                return .moveFloat(agreed)
            }
            self.agreed = target
            return target == frame ? .driveWindow(target) : .both(window: target, float: target)
        }

        /// The real window reports its CURRENT frame (always freshly read, never
        /// a notification's stale payload).
        mutating func windowChanged(_ frame: CGRect) -> Action {
            // Mid-gesture the float is the leader; the window is only catching up.
            if userDriving { return .none }
            guard let agreed else { return .none }
            // Echo of a write we made to the window ourselves.
            if LuskoFloatGlue.isSame(frame, agreed) { return .none }
            self.agreed = frame
            return .moveFloat(frame)
        }

        /// After writing `requested` to the window, `actual` is what it reads back.
        mutating func readBack(requested: CGRect, actual: CGRect?) -> Action {
            guard let actual else { return .none }
            // Mid-gesture an app may not have applied the last write yet; judging
            // now would yank the float under the user's hand. `endUserDrive` judges.
            if userDriving { return .none }
            return judge(requested: requested, actual: actual)
        }

        /// The gesture ended; `actual` is the window's frame read now.
        mutating func endUserDrive(actual: CGRect?) -> Action {
            userDriving = false
            guard let actual, let agreed else { return .none }
            return judge(requested: agreed, actual: actual)
        }

        private mutating func judge(requested: CGRect, actual: CGRect) -> Action {
            let positionOK = LuskoFloatGlue.isSamePosition(requested, actual)
            let sizeOK = LuskoFloatGlue.isSameSize(requested, actual)
            // A refused axis stays refused: we stop writing it, so a clean
            // read-back no longer proves the window changed its mind.
            if !positionRefused { positionMisses = positionOK ? 0 : positionMisses + 1 }
            if !sizeRefused { sizeMisses = sizeOK ? 0 : sizeMisses + 1 }
            if positionOK && sizeOK { return .none }
            // Adopt what the window did, not what we asked.
            agreed = actual
            return .moveFloat(actual)
        }
    }
}
