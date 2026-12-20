// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-C's user-visible strings, in a file of ours.
//
// Same reason as `Lusko/LuskoStrings.swift` (plan §2.4): upstream's 13
// localisation files churn at ~14 commits per fortnight EACH, which makes them
// the worst place in the tree to put a line of ours. English only; their
// contract test runs over THEIR language list, so nothing here has to satisfy
// the thirteen-language rule.

import Foundation

enum LuskoWebStrings {
    static let featureTitle = "Web Portal"
    static let featureSummary =
        "Pinned web apps in their own windows, each environment with its own "
        + "separate login. Adding one is an edit to Lusko's config file, not a "
        + "code change."

    // MARK: Settings page

    static let appsSection = "Web apps"
    static let noApps =
        "No web apps configured. Press + to add one, or add a \"webApps\" entry "
        + "to Lusko's config file."
    static let addButton = "Add a web app"
    static let removeButton = "Remove the selected web app"
    static let openButton = "Open"
    static let openHelp = "Open this web app in its own window"
    static let appearanceSection = "Appearance"
    static let environmentsSection = "Environments"
    static let behaviourSection = "Behaviour"
    static let storageSection = "Storage"

    static let keepWarmLabel = "When the window closes"
    static let keepWarmAlways = "Keep it loaded"
    static let keepWarmGrace = "Unload after 90 seconds"
    static let keepWarmNever = "Unload immediately"
    static let keepWarmNote =
        "A loaded web app keeps its own WebKit process, typically 80–250 MB. "
        + "Keeping several loaded is the small-footprint promise inverted."

    static let browsingLabel = "Where it can go"
    static let browsingLimited = "Only the allowed sites"
    static let browsingAnywhere = "Any website, like a normal browser"
    static let browsingNote =
        "With \"Only the allowed sites\", a link to anywhere else is handled by the "
        + "setting below. With \"Any website\" everything opens in this window and the "
        + "allowed sites list no longer matters."

    static let externalLinksLabel = "Links to other sites"
    static let externalOpenInBrowser = "Open in my default browser"
    static let externalAsk = "Ask me"

    static let userAgentLabel = "Identify as"
    static let userAgentNote =
        "A compatibility workaround for sites that gate on the browser name. "
        + "Not a feature; change it only if a site misbehaves."

    static let insecureTLSToggle = "Turn off TLS verification for this environment"
    static let insecureTLSNote =
        "Only for an internal host with a private certificate authority. The "
        + "correct fix is to trust that authority in Keychain Access. While this "
        + "is on, the window carries a warning you cannot dismiss."

    static let storageIdentifierLabel = "Storage"
    static let storageIdentifierNote =
        "The isolated cookie jar for this environment. Shown, never edited: "
        + "changing it signs you out of this environment with nothing to see."

    static let sweepButton = "Clean up unused storage"

    static let inspectorToggle = "Enable the Web Inspector"
    static let inspectorNote =
        "Lets you right-click inside a web app and choose Inspect Element. "
        + "Without it, diagnosing a broken internal web app means guessing."

    // MARK: Panel states

    static func switchingTitle(_ environmentName: String) -> String {
        "Switching to \(environmentName)…"
    }
    static let switchingDetail =
        "Building a fresh session for this environment. Nothing is shared "
        + "between environments, which is the point."

    static let retryButton = "Retry"
    static let copyDetailsButton = "Copy Details"
    static let openInBrowserButton = "Open in Browser"
    static let stayHereButton = "Stay Here"

    static func blockedTitle(_ appName: String) -> String {
        "This link opens outside \(appName)"
    }

    static func tlsStripText(_ host: String) -> String {
        "TLS verification is switched off for \(host). "
            + "Traffic to this site is not verified."
    }

    static let noEnvironmentsTitle = "No environments configured"
    static let noEnvironmentsDetail =
        "This web app has no environment to load. Add at least one with a "
        + "\"url\" in Lusko's config file, or in the Environments section of "
        + "this app's settings."

    static let browserWindowSection = "Open in a browser app window"
    static let copyAddressButton = "Copy Address"
    static let reloadIgnoringCacheButton = "Reload Ignoring Cache"
    // MARK: Menu bar item

    static let menuReload = "Reload"
    static let menuOpenInWindow = "Open in Window"
    static let menuEnvironment = "Environment"
    static let menuOpenInDefaultBrowser = "Open in Default Browser"
    static var menuQuit: String { "Quit \(LuskoBranding.name)" }

    // MARK: The window's frame (LUSKO: app windows)

    static let frameBack = "Back"
    static let frameForward = "Forward"
    static let frameReload = "Reload"
    static let frameOpenIn = "Open in a browser"
    static let framePin = "Show in the menu bar"
    static let frameUnpin = "Remove from the menu bar"
    static let frameMore = "More"
    static let frameAdd = "Add or edit web apps"
    static let frameSettings = "Web Portal settings"
    static let frameEnvironmentHelp = "Each environment has its own separate login"
    static let frameNotVerified = "TLS verification is off for this site"
    static let frameNotEncrypted = "This page is not encrypted"
    static let frameEncrypted = "Encrypted connection"

    /// A rail tile, for VoiceOver and the tooltip: "Notes, 3 unread".
    static func frameTile(_ name: String, unread: Int?) -> String {
        guard let unread else { return name }
        return "\(name), \(LuskoWebUnread.badge(unread)) unread"
    }
}
