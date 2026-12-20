// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G3: the ruler's user-visible strings (English only, ours, written
// fresh; docs/lusko/WPG-SHOTTR.md clean-room banner).

import Foundation

enum LuskoRulerStrings {
    static let rulerToggle = "Ruler (R)"
    static let logicalUnits = "Points"
    static let physicalUnits = "Pixels"
    static let sensitivity = "Sensitivity"
    static let pointAtSomething = "Move the pointer over the picture, or drag a rectangle."
    static let copyMeasurement = "Copy (M)"
    static let imprintButton = "Imprint (I)"
    static let imprintGuidesButton = "Imprint guides"
    static let imprinted = "Measurement added to the picture"
    static let imprintRefused = "Cannot imprint: turn off the backdrop and 1x downscale first"
    static let imprintNeedsEditor = "Open the inspector from the editor to imprint"
    static let zoomFit = "Fit"
    static let zoomActual = "100%"
    static let zoomSelection = "Selection"

    static func scaleNote(_ scale: Double) -> String {
        let text = scale == scale.rounded() ? String(Int(scale)) : String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), scale)
        return "This capture has \(text) pixel\(scale == 1 ? "" : "s") per point."
    }

    static func guideCount(_ n: Int) -> String { n == 1 ? "1 guide" : "\(n) guides" }

    static let keyHelp =
        "R turns the ruler on. Hold Shift for the outer size of what is under the pointer, "
        + "drag for a rectangle. U switches points and pixels, comma and full stop change the "
        + "sensitivity, M copies, I or a click imprints. Option-S and Option-D add guides, "
        + "Option-Delete clears them. Command-1 fits, Command-0 is 100%, Command-2 fits the "
        + "selection, Command-plus and minus zoom; pinch, Z-click, scroll, right-drag or "
        + "Space-drag move around."

    // MARK: Settings page

    static let settingsHeader = "Screen ruler"
    static let hotkeyToggle = "Screen ruler hotkey"
    static let hotkeyDetail =
        "Freezes the display under the pointer and opens it in the inspector with the ruler on. "
        + "Needs Screen Recording permission."
    static let hotkeyRegistrationFailed = "That combination is taken by another app."
    static let defaultSensitivity = "Default ruler sensitivity"
    static let defaultUnits = "Default ruler units"
    static let captureFailed = "Could not capture the screen"
}
