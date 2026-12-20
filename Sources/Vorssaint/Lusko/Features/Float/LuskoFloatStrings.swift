// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F's user-visible strings, in a file of ours (English only, never in
// upstream's localisation files; same rule as LuskoCameraMicStrings).

import Foundation

enum LuskoFloatStrings {
    static let title = "Float"
    static let summary =
        "Pins any window as a small always-on-top view that keeps updating while "
        + "you work in something else. Needs Screen Recording. Protected streaming "
        + "video (Netflix, Disney+, Apple TV+) appears black; unprotected video, "
        + "including local files and YouTube, works."

    // MARK: Settings and panel

    static let enableToggle = "Allow floats"
    static let enableDetail =
        "Floats capture the window you pick and show it in a panel that stays on "
        + "top. Nothing is written to disk and nothing leaves this Mac."
    static let pickWindow = "Float a window…"
    static let closeAll = "Close all floats"
    static let noFloats = "No floats yet."
    static let openScreenRecordingSettings = "Grant Screen Recording"
    static let keepsVisibleNote =
        "A float keeps the window's contents on screen until you close it. "
        + "Password managers are not offered unless you allow them below."
    static let requiresMacOS14 = "Float requires macOS 14 or later."

    // MARK: Raycast extension

    static let raycastHeader = "Raycast"
    static let raycastNote =
        "Installs Float's Raycast commands (Float Frontmost Window, Manage Floats and more). "
        + "Needs Raycast and Node.js. Pressing Install downloads the extension's locked npm "
        + "packages from the npm registry (npm ci, install scripts off) and runs the Raycast "
        + "CLI to register it. Lusko makes no network request itself. "
        + "Nothing happens until you press Install."
    static let raycastInstall = "Install Raycast extension"
    static let raycastReinstall = "Reinstall"
    static let raycastRemove = "Remove files"
    static let raycastRemoveDetail =
        "Removing deletes the copied files. If Raycast still lists the extension, remove it in Raycast's Extensions settings."
    static let raycastUpdate = "Update"
    static func raycastStatus(_ status: LuskoRaycastStatus) -> String {
        switch status {
        case .raycastNotFound: return "Raycast not found in /Applications."
        case .nodeNotFound: return "Node.js not found."
        case .notInstalled: return "Not installed."
        case .installing(let step): return "Installing… \(step)"
        case .installed(let path): return "Installed: \(path)"
        case .outdated(let path): return "Out of date: \(path)"
        case .failed(let message): return "Failed: \(message)"
        }
    }

    static let sensitiveAppsHeader = "Allowed credential apps"
    static let sensitiveAppsDetail =
        "Password managers are hidden from the picker by default."
    static let mirroringToggle = "Allow windows on a mirrored display"

    static let rateHeader = "Frame rate"
    static func rateName(_ rate: LuskoFloatRate) -> String {
        switch rate {
        case .economy: return "Economy (10 fps)"
        case .standard: return "Standard (30 fps)"
        case .smooth: return "Smooth (60 fps)"
        }
    }

    static func scaleName(_ mode: LuskoFloatScaleMode) -> String {
        switch mode {
        case .fitWidth: return "Fit to width"
        case .percent50: return "50%"
        case .percent100: return "100%"
        case .actualSize: return "Actual size (1:1)"
        }
    }

    static let modeLive = "Live"
    static let modeFrozen = "Frozen"
    static let refresh = "Refresh"
    static let freeze = "Freeze"
    static let goLive = "Go live"
    static let clickThrough = "Click-through"
    static let opacity = "Opacity"
    static let level = "Level"
    static let levelFloating = "Floating"
    static let levelStatusBar = "Above menus"
    static let raiseSource = "Raise source"
    static let copyImage = "Copy image"
    static let closeFloat = "Close"
    static let repick = "Re-pick"
    static let pictureOnly = "Picture only (scaled)"
    static let forwardScroll = "Forward scroll (experimental)"

    // MARK: Hotkeys, auto-unpin, scripting

    static let hotkeyPin = "Float the frontmost window"
    static let hotkeyRelease = "Release the frontmost float"
    static let hotkeyReleaseAll = "Release all floats"
    static let hotkeysToggle = "Global hotkeys"
    static let hotkeysDetail =
        "Off until you turn it on. Pin and release a window from the keyboard "
        + "without opening the picker."
    static let autoUnpin = "Auto-unpin"
    static let autoUnpinOff = "Off"
    static let autoUnpinDefault = "Auto-unpin new floats"
    static let autoUnpinCustom = "Custom…"
    static let autoUnpinPrompt = "Release this float after how long?"
    static let autoUnpinPromptDetail = "Minutes, or a number with m or h, such as 45, 90m or 2h. Up to 24 hours."
    static let autoUnpinSet = "Set"
    static let cancel = "Cancel"
    static func autoUnpinMinutes(_ minutes: Int) -> String {
        if minutes % 60 == 0 { return minutes == 60 ? "1 hour" : "\(minutes / 60) hours" }
        return "\(minutes) min"
    }
    static func autoUnpinLeft(_ minutes: Int) -> String { "\(minutes) min left" }

    // Replies to hotkeys and AppleScript. Plain sentences: a script prints them.
    static let scriptNotActive = "Float is not installed or not turned on in Lusko."
    static let scriptNoPermission = "Float needs Screen Recording permission."
    static let scriptNoWindowList = "Lusko could not list windows."
    static let scriptNoSuchWindow = "No matching window."
    static let scriptNoFrontWindow = "There is no frontmost window to float."
    static let scriptNoSuchFloat = "No float with that id."
    static func scriptRefused(_ reason: LuskoFloatPolicy.Reason) -> String {
        switch reason {
        case .ownWindow: return "Lusko's own windows cannot be floated."
        case .anonymous, .notCapturable: return "That window cannot be floated."
        case .sensitiveApp: return "That app holds credentials; allow it in Lusko settings first."
        case .mirroringDisplay: return "That window is on a mirrored display; allow it in Lusko settings first."
        }
    }

    // MARK: Using the floated app (V2)

    static let clickToUse = "Click to use"
    static func engageRefusal(_ reason: LuskoFloatPortal.Refusal) -> String {
        switch reason {
        case .pictureOnly: return "Picture only: use Raise source."
        case .sensitive: return "This app holds credentials, so a click will not open it from here."
        case .fullScreen: return "Full screen: use Raise source."
        case .minimized: return "The window is minimized."
        case .offSpace: return "The window is on another Space."
        case .noAccessibility: return "Allow Accessibility to use this window here."
        case .notGlued: return "Lusko cannot reach this window through Accessibility."
        }
    }
    static func glueRefusal(_ refusal: LuskoFloatGlue.Refusal) -> String {
        switch refusal {
        case .position: return "This window cannot be moved by Lusko; the float follows it."
        case .size: return "This window cannot be resized by Lusko; the float follows it."
        case .positionAndSize: return "This window cannot be moved or resized by Lusko; the float follows it."
        }
    }
    static let fullScreenNote = "The window is full screen. The float shows it but cannot be used."

    // MARK: Picker

    static let pickerTitle = "Choose a window"
    static let pickerEmpty = "No windows to float."
    static let pickerRefused = "Not available"
    static func refusalReason(_ reason: LuskoFloatPolicy.Reason) -> String {
        switch reason {
        case .ownWindow: return "This is Lusko's own window."
        case .anonymous: return "This window has no name."
        case .notCapturable: return "The system does not allow this window to be captured."
        case .sensitiveApp: return "Hidden because the app holds credentials. Allow it in Settings."
        case .mirroringDisplay: return "On a mirrored display. Allow it in Settings."
        }
    }

    // MARK: States (§4.4) — one line each, never a black rectangle

    static func stateTitle(_ state: LuskoFloatState) -> String {
        switch state {
        case .resolving: return "Finding the window…"
        case .live: return ""
        case .frozen: return "Frozen"
        case .protected: return "This window does not allow capture."
        case .offSpace: return "On another Space"
        case .permissionRequired: return "Screen Recording is off."
        case .sourceGone: return "The window closed."
        case .sourceMinimized: return "The window is minimized."
        case .suspended: return "Paused"
        case .unresolved: return "Could not find this window after launch."
        }
    }

    static func stateDetail(_ state: LuskoFloatState) -> String {
        switch state {
        case .protected: return "Protected playback is blanked by the system before any app can see it."
        case .permissionRequired: return "Grant it in System Settings. Floats stay idle until then."
        case .offSpace: return "The picture is the last one captured. Return to that Space to update it."
        case .sourceMinimized: return "Restore it to continue."
        case .unresolved: return "Pick the window again."
        default: return ""
        }
    }

    static func frozenStrip(at time: String) -> String { "Frozen · \(time)" }
}
