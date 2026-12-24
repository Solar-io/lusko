// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F. One persisted float (docs/lusko/WPF-FLOAT.md §4.8).
//
// PURE and TEST-LINKED. `id` is persisted identity: add fields, never rename
// them. Session-only state (the resolved window id, the last frame) is NEVER
// here: a frame in `config.json` would be a screenshot nobody asked for.

import CoreGraphics
import Foundation

enum LuskoFloatLevel: String, Codable, CaseIterable, Sendable {
    case floating
    case statusBar
}

struct LuskoFloatRecord: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var bundleID: String
    var windowTitle: String
    var titleIsStable: Bool
    var displayID: UInt32
    /// `[x, y, width, height]` in AppKit global points (bottom-left origin).
    var frame: [Double]
    var scaleMode: LuskoFloatScaleMode
    var mode: LuskoFloatMode
    var rate: LuskoFloatRate
    var opacity: Double
    var clickThrough: Bool
    var level: LuskoFloatLevel
    /// V2: false (the default) is the glued, usable float; true is v1's scaled
    /// picture, which a click cannot hand over to the app. A v1 file has no key
    /// and loads as glued.
    var pictureOnly: Bool
    /// V2 W6: forward scroll over an idle float to the real window. Off until
    /// spike S10 has shown the app accepts it.
    var forwardScroll: Bool
    /// Auto-unpin setting in minutes; nil is off. Persisted so the choice
    /// survives a relaunch (`LuskoFloatAutoUnpin`).
    var unpinMinutes: Int?
    /// Wall-clock deadline (seconds since 1970) when the timer is armed; the
    /// float is released once it passes, including across a relaunch.
    var unpinAt: Double?

    init(id: String, bundleID: String, windowTitle: String, titleIsStable: Bool,
         displayID: UInt32 = 0, frame: [Double] = [0, 0, 480, 300],
         scaleMode: LuskoFloatScaleMode = .fitWidth, mode: LuskoFloatMode = .live,
         rate: LuskoFloatRate = .standard, opacity: Double = 1.0,
         clickThrough: Bool = false, level: LuskoFloatLevel = .floating,
         pictureOnly: Bool = false, forwardScroll: Bool = false,
         unpinMinutes: Int? = nil, unpinAt: Double? = nil) {
        self.id = id
        self.bundleID = bundleID
        self.windowTitle = windowTitle
        self.titleIsStable = titleIsStable
        self.displayID = displayID
        self.frame = frame
        self.scaleMode = scaleMode
        self.mode = mode
        self.rate = rate
        self.opacity = opacity
        self.clickThrough = clickThrough
        self.level = level
        self.pictureOnly = pictureOnly
        self.forwardScroll = forwardScroll
        self.unpinMinutes = unpinMinutes
        self.unpinAt = unpinAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, bundleID, windowTitle, titleIsStable, displayID, frame, scaleMode, mode, rate
        case opacity, clickThrough, level, pictureOnly, forwardScroll, unpinMinutes, unpinAt
    }

    /// Every v1 key is required exactly as before; the V2 keys are optional so a
    /// v1 file still loads (glued and interactive, scroll forwarding off).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        bundleID = try c.decode(String.self, forKey: .bundleID)
        windowTitle = try c.decode(String.self, forKey: .windowTitle)
        titleIsStable = try c.decode(Bool.self, forKey: .titleIsStable)
        displayID = try c.decode(UInt32.self, forKey: .displayID)
        frame = try c.decode([Double].self, forKey: .frame)
        scaleMode = try c.decode(LuskoFloatScaleMode.self, forKey: .scaleMode)
        mode = try c.decode(LuskoFloatMode.self, forKey: .mode)
        rate = try c.decode(LuskoFloatRate.self, forKey: .rate)
        opacity = try c.decode(Double.self, forKey: .opacity)
        clickThrough = try c.decode(Bool.self, forKey: .clickThrough)
        level = try c.decode(LuskoFloatLevel.self, forKey: .level)
        pictureOnly = try c.decodeIfPresent(Bool.self, forKey: .pictureOnly) ?? false
        forwardScroll = try c.decodeIfPresent(Bool.self, forKey: .forwardScroll) ?? false
        unpinMinutes = try c.decodeIfPresent(Int.self, forKey: .unpinMinutes)
        unpinAt = try c.decodeIfPresent(Double.self, forKey: .unpinAt)
    }

    /// A "never learn from" app's window title is not written down; the float keeps it in memory only.
    func encode(to encoder: Encoder) throws {
        let covered = LuskoNeverLearn.covers(bundleID)
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(bundleID, forKey: .bundleID)
        try c.encode(covered ? "" : windowTitle, forKey: .windowTitle)
        try c.encode(covered ? false : titleIsStable, forKey: .titleIsStable)
        try c.encode(displayID, forKey: .displayID)
        try c.encode(frame, forKey: .frame)
        try c.encode(scaleMode, forKey: .scaleMode)
        try c.encode(mode, forKey: .mode)
        try c.encode(rate, forKey: .rate)
        try c.encode(opacity, forKey: .opacity)
        try c.encode(clickThrough, forKey: .clickThrough)
        try c.encode(level, forKey: .level)
        try c.encode(pictureOnly, forKey: .pictureOnly)
        try c.encode(forwardScroll, forKey: .forwardScroll)
        try c.encodeIfPresent(unpinMinutes, forKey: .unpinMinutes)
        try c.encodeIfPresent(unpinAt, forKey: .unpinAt)
    }

    var frameRect: CGRect {
        guard frame.count == 4 else { return CGRect(x: 0, y: 0, width: 480, height: 300) }
        return CGRect(x: frame[0], y: frame[1], width: frame[2], height: frame[3])
    }

    mutating func setFrame(_ rect: CGRect) {
        frame = [Double(rect.minX), Double(rect.minY), Double(rect.width), Double(rect.height)]
    }

    var identity: LuskoFloatIdentity {
        LuskoFloatIdentity(bundleID: bundleID, windowTitle: windowTitle,
                           titleIsStable: titleIsStable, displayID: displayID,
                           frameAtCapture: frameRect)
    }

    /// A new id that is not in `existing`. `f1`, `f2`, … so a hand-edited file
    /// stays readable.
    static func nextID(avoiding existing: [String]) -> String {
        var n = 1
        while existing.contains("f\(n)") { n += 1 }
        return "f\(n)"
    }

    var problems: [LuskoConfigProblem] {
        var found: [LuskoConfigProblem] = []
        let scope = "floats[\(id)]"
        if id.isEmpty {
            found.append(LuskoConfigProblem(
                scope: "floats", severity: .error,
                detail: "A float has an empty \"id\". Give it a stable id; it is what "
                    + "its position and settings are remembered under."))
        }
        if frame.count != 4 || frame.contains(where: { !$0.isFinite }) {
            found.append(LuskoConfigProblem(
                scope: scope, severity: .warning,
                detail: "\"frame\" must be four numbers [x, y, width, height]. The "
                    + "float will open at a default size and position."))
        } else if frame[2] < 1 || frame[3] < 1 {
            found.append(LuskoConfigProblem(
                scope: scope, severity: .warning,
                detail: "\"frame\" has a width or height under 1 point. Make it larger."))
        }
        if !opacity.isFinite || opacity < 0.1 || opacity > 1.0 {
            found.append(LuskoConfigProblem(
                scope: scope, severity: .warning,
                detail: "\"opacity\" must be between 0.1 and 1.0; it will be clamped."))
        }
        if bundleID.isEmpty {
            found.append(LuskoConfigProblem(
                scope: scope, severity: .warning,
                detail: "\"bundleID\" is empty, so this float can never find its window. "
                    + "Re-pick it from the Float page."))
        }
        return found
    }

    /// Opacity as the panel should use it.
    var clampedOpacity: Double {
        opacity.isFinite ? min(1.0, max(0.1, opacity)) : 1.0
    }
}
