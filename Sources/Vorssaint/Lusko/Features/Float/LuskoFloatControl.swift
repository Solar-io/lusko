// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F additions. The decisions behind "pin the frontmost window", "release",
// and the AppleScript commands (find a window by app and title).
//
// PURE and TEST-LINKED. The live half (`Live/LuskoFloatHotkeys.swift`,
// `Live/LuskoFloatScripting.swift`) reads the window list and acts; every
// choice about WHICH window or WHICH float is made here, so it can be tested
// without a display.

import CoreGraphics
import Foundation

/// One entry of the on-screen window list, front to back, reduced to what the
/// choice needs.
struct LuskoFloatWindowRow: Equatable, Sendable {
    var windowID: UInt32
    var ownerPID: Int32
    var layer: Int
    var alpha: Double
    var size: CGSize
}

/// A float as far as these decisions are concerned.
struct LuskoFloatRef: Equatable, Sendable {
    var id: String
    /// The window this float is bound to in this launch, if resolved.
    var boundWindowID: UInt32?
}

/// A window a script or the picker could name.
struct LuskoFloatNameable: Equatable, Sendable {
    var windowID: UInt32
    var appName: String
    var bundleID: String
    var title: String
    var isOnScreen: Bool
}

enum LuskoFloatControl {
    /// The smallest window worth calling "the frontmost window". Below this it
    /// is a helper surface (a tooltip, a hidden palette), not what a person
    /// would mean.
    static let minimumEdge: CGFloat = 50

    /// The topmost ordinary window of the frontmost app. `rows` must be in
    /// front-to-back order (the order `CGWindowListCopyWindowInfo` returns).
    /// Lusko itself is never the answer: a float of the app is a feedback loop.
    static func frontmostWindowID(rows: [LuskoFloatWindowRow], frontPID: Int32,
                                  ownPID: Int32) -> UInt32? {
        guard frontPID != ownPID else { return nil }
        return rows.first { row in
            row.ownerPID == frontPID && row.layer == 0 && row.alpha > 0.01
                && row.size.width >= minimumEdge && row.size.height >= minimumEdge
        }?.windowID
    }

    enum PinPlan: Equatable, Sendable {
        case pin(windowID: UInt32)
        /// The window already has a float; bring that one forward.
        case alreadyPinned(floatID: String)
        case nothingToPin
    }

    static func pinPlan(frontWindowID: UInt32?, floats: [LuskoFloatRef]) -> PinPlan {
        guard let frontWindowID else { return .nothingToPin }
        if let held = floats.first(where: { $0.boundWindowID == frontWindowID }) {
            return .alreadyPinned(floatID: held.id)
        }
        return .pin(windowID: frontWindowID)
    }

    /// Which float "release" means. The frontmost window's own float if it has
    /// one (the user is looking at the real window it is glued to); otherwise
    /// the most recently pinned float, which is the last in `floats`.
    static func releaseTarget(frontWindowID: UInt32?, floats: [LuskoFloatRef]) -> String? {
        if let frontWindowID,
           let held = floats.first(where: { $0.boundWindowID == frontWindowID }) {
            return held.id
        }
        return floats.last?.id
    }

    /// Finds a window by app (name or bundle id) and an optional title.
    /// Candidates should already be in picker order (on-screen first). With a
    /// title, an exact match beats a substring match; without one, the first
    /// on-screen window of the app wins, then the first of any.
    static func match(app: String, title: String?, in candidates: [LuskoFloatNameable]) -> UInt32? {
        let wanted = fold(app)
        guard !wanted.isEmpty else { return nil }
        let ofApp = candidates.filter { fold($0.appName) == wanted || fold($0.bundleID) == wanted }
        guard !ofApp.isEmpty else { return nil }
        let preferred = ofApp.sorted { $0.isOnScreen && !$1.isOnScreen }
        guard let title, !fold(title).isEmpty else { return preferred.first?.windowID }
        let wantedTitle = fold(title)
        if let exact = preferred.first(where: { fold($0.title) == wantedTitle }) {
            return exact.windowID
        }
        return preferred.first(where: { fold($0.title).contains(wantedTitle) })?.windowID
    }

    private static func fold(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

/// What a script is told. Plain text: AppleScript has no use for a Swift enum
/// and a Raycast extension parses the first word.
enum LuskoFloatReply {
    static func list(_ entries: [Entry]) -> String {
        let objects: [[String: Any]] = entries.map { entry in
            var object: [String: Any] = [
                "id": entry.id, "app": entry.app, "bundleID": entry.bundleID,
                "title": entry.title, "state": entry.state, "autoUnpinMinutes": entry.autoUnpinMinutes ?? 0,
            ]
            if let left = entry.minutesLeft { object["minutesLeft"] = left }
            return object
        }
        guard let data = try? JSONSerialization.data(withJSONObject: objects,
                                                     options: [.sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8) else { return "[]" }
        return text
    }

    /// `list windows`: the windows a script may pin (the picker's allowed set).
    struct WindowEntry: Equatable, Sendable {
        var windowID: UInt32
        var app: String
        var bundleID: String
        var title: String
        var onScreen: Bool
    }

    static func windows(_ entries: [WindowEntry]) -> String {
        let objects: [[String: Any]] = entries.map {
            ["windowID": Int($0.windowID), "app": $0.app, "bundleID": $0.bundleID,
             "title": $0.title, "onScreen": $0.onScreen]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: objects,
                                                     options: [.sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8) else { return "[]" }
        return text
    }

    struct Entry: Equatable, Sendable {
        var id: String
        var app: String
        var bundleID: String
        var title: String
        var state: String
        var autoUnpinMinutes: Int?
        var minutesLeft: Int?
    }
}
