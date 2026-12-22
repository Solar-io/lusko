// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Strings for the report window. English only, like the rest of Lusko's own text (LuskoStrings.swift).

import Foundation

enum LuskoReportStrings {
    static let menuItem = "Report a Problem or Request a Feature…"
    /// Where the menu item goes in a build with no in-app intake configured.
    static let webReportURL = URL(string: "https://lusko.io/report")!
    static let windowTitle = "Report a Problem or Idea"
    /// The card on General speaks the app's language (`LuskoSettingsStrings`); the window itself is English.
    static var settingsTitle: String { LuskoSettingsStrings.current.reportTitle }
    static var settingsCaption: String { LuskoSettingsStrings.current.reportCaption }
    static var settingsButton: String { LuskoSettingsStrings.current.reportButton }

    static let kindLabel = "Type"
    static let kindBug = "Bug"
    static let kindFeature = "Feature"
    static let categoryLabel = "Area"
    static let notesLabel = "What happened, or what would you like?"
    static let notesPlaceholder = "Describe it in your own words."
    static let emailLabel = "Email (optional)"
    static let emailNote = "Only used to follow up on this report."
    static let emailInvalid = "That email address does not look right."

    static let screenshotLabel = "Screenshot"
    static let screenshotAttach = "Include a screenshot"
    static let windowLabel = "Window"
    static let thisWindow = "This report window"
    static let settingsWindow = "Lusko Settings"
    static let otherWindow = "Lusko window"
    static let retake = "Retake"
    static let useScreenRecording = "Use Screen Recording…"
    static let screenRecordingHint = "Lusko only captures its own windows. If a window comes out incomplete, Screen Recording lets macOS draw it exactly as you see it. macOS asks once; you can decline and keep this picture."
    static let screenRecordingOff = "Screen Recording is not allowed for Lusko, so this picture is drawn by Lusko itself and may be incomplete. To use it, allow Lusko in System Settings > Privacy & Security > Screen Recording, then press Use Screen Recording again."
    static let screenRecordingFailed = "Screen Recording could not capture that window, so this picture is drawn by Lusko itself and may be incomplete."
    static let cannotDraw = "Lusko could not draw that window. Pick another window, or use Screen Recording."
    static let blackOutHint = "Drag on the picture to black out anything private. It is erased from the picture itself, and this is exactly what will be sent."
    static let undo = "Undo"
    static let clearBlackouts = "Clear"
    static let screenshotMissing = "A bug report needs a screenshot. Pick a window to capture."
    static let defaultWindowNote = "Only the window named above is captured. Lusko's other windows (clipboard history, Shelf, Filer) are captured only if you pick them."

    static let willSendHeading = "What will be sent"
    static let willSendReport = "report.json: the type, area, Lusko version and build, macOS version and your email if you typed one"
    static let willSendNotes = "notes.md: what you wrote above"
    static let willSendScreenshot = "screenshot.png: the picture above, with any black-out burned in"
    static let willSendContext = "context.json: macOS version, Mac model, language and update channel (no files, no settings, no usage)"
    static let willSendSealed = "It is encrypted on your Mac before it leaves. Only the maintainer can read it."

    static let send = "Send"
    static let sending = "Sending…"
    static let close = "Close"
    static let sendAnother = "Send another"

    static func sent(_ id: String) -> String { "Sent. Your report number is \(id)." }
    static func sentDuplicate(_ id: String) -> String { "This report was already received. Its number is \(id)." }
    static let queued = "Saved on this Mac. Lusko will send it when the report server can be reached, and keeps trying."
    static let queueFull = "10 reports are already waiting to be sent. Try again once they have gone out."
    static let heldBack = "The report server did not accept this build. The report is kept on this Mac; update Lusko and it can be sent again."
    static let notPrepared = "This report could not be prepared."

    static let unavailableTitle = "This build cannot send reports"
    static let unavailableBody = "It was built without the report settings, so nothing is sent from it. Below is the report as plain text. Check it, press Copy report text and send it wherever you like. Official builds from lusko.io send reports from here."
    static let copyPreviewHeading = "Report text"
    static let copyText = "Copy report text"
    static let copied = "Copied"

    static let errorsHeading = "Recent errors from Lusko"
    static let errorsAttach = "Include these recent errors"
    static let errorsNone = "No errors have been logged since Lusko started."
    static let errorsNote = "Lusko's own error log lines since it started, with your home folder and email addresses removed. Untick to leave them out."
    static let willSendErrors = "context.json also lists the recent errors shown below, if ticked"

    /// Sent as `category` (the pull side allows 64 characters).
    static let categories: [ReportCategory] = [
        ReportCategory(id: "menu-bar", label: "Menu bar and panel"),
        ReportCategory(id: "windows", label: "Windows, Spaces and shortcuts"),
        ReportCategory(id: "files", label: "Filer, Clipboard and Shelf"),
        ReportCategory(id: "capture", label: "Screenshots and recording"),
        ReportCategory(id: "media", label: "Music, Player and Camera"),
        ReportCategory(id: "monitoring", label: "Monitoring, Processes and Notch"),
        ReportCategory(id: "settings", label: "Settings and updates"),
        ReportCategory(id: "performance", label: "Speed or battery"),
        ReportCategory(id: "other", label: "Something else"),
    ]
}
