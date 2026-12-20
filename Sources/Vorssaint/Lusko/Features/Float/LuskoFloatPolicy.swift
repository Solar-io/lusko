// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F. Who may be floated (docs/lusko/WPF-FLOAT.md §4.7).
//
// PURE and TEST-LINKED. The policy declines more often than it accepts: a float
// keeps a window's contents on screen indefinitely, which is not what "locked"
// means for a password manager.

import Foundation

/// The facts about a window the policy needs. Built by the live enumerator.
struct LuskoFloatWindowFacts: Equatable, Sendable {
    var ownerPID: Int32
    var bundleID: String?
    var title: String
    var windowLayer: Int
    var size: CGSize
    var displayIsMirroring: Bool = false
}

enum LuskoFloatPolicy {
    enum Decision: Equatable, Sendable {
        case allowed
        case refused(Reason)

        var isAllowed: Bool { self == .allowed }
    }

    enum Reason: String, Equatable, Sendable {
        /// Our own windows: a float of the app itself is a feedback loop.
        case ownWindow
        /// No title and no owning app: nothing to show a person.
        case anonymous
        /// Menu bar, Dock, overlays: not an ordinary window.
        case notCapturable
        /// A credential-holding app, until the user allow-lists it.
        case sensitiveApp
        /// On a display that is currently mirroring, until the user opts in.
        case mirroringDisplay
    }

    /// What the picker may reveal about a window (§4.7, R8). A refused window
    /// shows its app name and the reason and nothing of its contents: no title
    /// (a vault name or an account can be in it) and no thumbnail (the capture
    /// itself would be the exposure). Our own windows are not listed at all.
    struct PickerPresentation: Equatable, Sendable {
        var listed: Bool
        var showsTitle: Bool
        var showsThumbnail: Bool
    }

    static func pickerPresentation(for decision: Decision) -> PickerPresentation {
        switch decision {
        case .allowed:
            return PickerPresentation(listed: true, showsTitle: true, showsThumbnail: true)
        case .refused(.ownWindow):
            return PickerPresentation(listed: false, showsTitle: false, showsThumbnail: false)
        case .refused:
            return PickerPresentation(listed: true, showsTitle: false, showsThumbnail: false)
        }
    }

    /// Apps whose windows contain credentials. Default-denied; the user may add
    /// an app to the allow list in Settings.
    static let defaultDeniedBundleIDs: Set<String> = [
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.agilebits.onepassword-osx",
        "com.bitwarden.desktop",
        "com.dashlane.dashlanephonefinal",
        "com.lastpass.lastpassmacdesktop",
        "org.keepassxc.keepassxc",
        "com.enpass.Enpass",
        "com.apple.Passwords",
        "com.apple.keychainaccess",
    ]

    static func mayFloat(_ window: LuskoFloatWindowFacts,
                         ownBundleID: String,
                         ownPID: Int32,
                         allowedSensitiveBundleIDs: Set<String> = [],
                         allowMirroringDisplays: Bool = false) -> Decision {
        // Unconditional: nothing below can override these.
        if window.ownerPID == ownPID || window.bundleID == ownBundleID {
            return .refused(.ownWindow)
        }
        if window.windowLayer != 0 || window.size.width < 1 || window.size.height < 1 {
            return .refused(.notCapturable)
        }
        let bundle = window.bundleID ?? ""
        if bundle.isEmpty && window.title.isEmpty {
            return .refused(.anonymous)
        }
        // Opt-in.
        if defaultDeniedBundleIDs.contains(bundle), !allowedSensitiveBundleIDs.contains(bundle) {
            return .refused(.sensitiveApp)
        }
        if window.displayIsMirroring, !allowMirroringDisplays {
            return .refused(.mirroringDisplay)
        }
        return .allowed
    }
}
