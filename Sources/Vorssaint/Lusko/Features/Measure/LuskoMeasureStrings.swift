// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-J: Measure's user-visible strings. English only, ours, written fresh
// (docs/lusko/MEASURE.md clean-room banner).

import Foundation

enum LuskoMeasureStrings {
    static let title = "Measure"
    static let summary = "Press a shortcut and measure anything on screen: hover for the width and height of the space under the pointer, or drag a box that snaps to the object inside it."

    static let captureFailed = "Could not photograph the screen"
    static let copied = "Size copied"

    // MARK: Overlay labels

    /// Appended to a size when the scan ran into the edge of the display.
    static let screenEdge = "(screen edge)"

    static let keyHelp = "Hover to measure. Click or press Return to hold a measurement, as many as you like. Hover a held one and click its \u{00D7} (or press Delete) to remove just that one; Option-Delete clears them all and Command-Z brings back the last removal. Hold Shift for the size of the whole object under the pointer. Arrow keys move the measuring point 1 pixel (Shift: 10). Drag to measure an area; hold Command or drag with the right button to skip snapping. Hold Shift while dragging for a square and Space to move the area instead of resizing it. Option-S puts a vertical guide at the pointer and Option-D a horizontal one, snapped to the nearest edge; guides are held marks, so they show the distance to each other and to the screen edge, and delete, clear and undo like any other. Held boxes and guides show the gap between them. X turns on a crosshair through the pointer. U switches points and pixels, comma and full stop change the sensitivity, M or Command-C copies the size. S saves the measurement as an image, I copies the image and T sends it through Capture+. B keeps the held marks (and an area on screen) over your apps and leaves: they stay, clicks pass through them, and the shortcut brings them back to be edited. Esc cancels a drag, then clears an area on screen, then clears the held marks, then closes."

    // MARK: Held marks (M2)

    /// The count pill on the overlay; clicking it clears every held mark.
    static func heldCount(_ n: Int, canUndo: Bool) -> String {
        var text = "\(n) held  \u{00D7} Clear all"
        if canUndo { text += "  \u{2318}Z Undo" }
        return text
    }

    /// The pill when nothing is held but the last removal can be put back.
    static let undoOnly = "\u{2318}Z Undo delete"

    // MARK: Background mode and restore (M5)

    static let backgroundOff = "Background mode is off in Settings"
    static let nothingToKeep = "Nothing held to keep: click to hold a measurement first"
    static func restored(_ n: Int) -> String { n == 1 ? "Restored 1 mark from the last session" : "Restored \(n) marks from the last session" }
    static let backgroundHeader = "Background and restore"
    static let backgroundToggle = "Allow background mode"
    static let backgroundDetail = "Press B in the overlay to keep the held marks on screen, over your apps, with clicks passing through them. Press the shortcut again to bring them back and edit them; delete or clear them there. Esc still clears a drag, then an area, then the held marks, then closes."
    static let restoreToggle = "Restore the last session"
    static let restoreDetail = "When you close the overlay holding marks they are saved (positions only, never a picture), and the shortcut reopens them. They come back only if your displays are laid out exactly as they were."
    static func backgroundCount(_ n: Int) -> String { n == 1 ? "1 mark is kept in the background" : "\(n) marks are kept in the background" }
    static let clearBackground = "Clear background marks"

    // MARK: Live mode and saving an image (M4)

    static let fileNamePrefix = "Measure"
    static let nothingToSave = "Nothing to save: hover or measure something first"
    static let imageSaved = "Image saved"
    static let imageCopied = "Image copied"
    static let imageFailed = "Could not make the image"
    static let saveFailed = "Could not save the image"
    static let sendNotInstalled = "Install Capture+ to send images"
    static let sendNoDestination = "Capture+ has no destination to send to"
    static let sentOK = "Image sent"
    static let sendFailed = "Capture+ could not send the image"

    static let modeHeader = "Mode"
    static let freeze = "Freeze the screen"
    static let freezeDetail = "On: the screen is photographed once and you measure the still. Off (live mode): the overlay is transparent and the screen is photographed again a moment after the pointer stops, so moving content measures correctly."
    static let imageHeader = "Saved image"
    static let savePadding = "Padding"
    static let savePaddingDetail = "Points of margin around the marks. S saves a PNG to the screenshot folder (the Desktop when none is set), I copies the image, T sends it through Capture+ when it is installed."
    static let saveOneX = "Downscale to 1x"
    static let saveOneXDetail = "On a 2x display, save one pixel per point instead of the screen's own pixels."

    // MARK: Menu panel and appearance (M2)

    static let measureScreen = "Measure screen"
    static let panelUnits = "Units"
    static let appearanceHeader = "Appearance"
    static let lineColor = "Line colour"
    static let labelColor = "Label colour"
    static let showUnits = "Show units on labels"
    static let showUnitsDetail = "20 pt or just 20. Copied text always includes the unit."
    static let resetAppearance = "Reset colours"

    // MARK: Settings page

    static let shortcutHeader = "Shortcut"
    static let hotkeyToggle = "Measure shortcut"
    static let hotkeyDetail = "Freezes every screen so you can measure what is on it. Press it again or Esc to leave."
    static let hotkeyRegistrationFailed = "Another app already uses this shortcut. Choose a different one."
    static let measureNow = "Measure now"

    static let detectionHeader = "Detection"
    static let sensitivity = "Sensitivity"
    static let sensitivityHint = "Raise it to find faint edges, lower it to ignore shadows and gradients."

    static let unitsHeader = "Units"
    static let units = "Show sizes in"
    static let logicalUnits = "Points (pt)"
    static let physicalUnits = "Pixels (px)"
    static let unitsNote = "Pixels are screenshot pixels: what a screenshot of that display would contain, which on a scaled display mode is not the number of physical dots."
}
