// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike RW3 (the Strike design notes section 7, decision 3). PURE and TEST-LINKED. The exclude list:
//
//   * "Exclude this app" writes the app's rule as Off. Off is the existing mode that never buffers a key, so an excluded app gets
//     zero processing: no shadow line, no word fixes, no rewrite, no Return hold (secure fields stay excluded by the gate as before).
//   * Terminals and code editors are SUGGESTED exclusions, never forced. A suggestion shows in the Apps table until the person
//     excludes it or dismisses it; neither choice is undone by Strike.
//
// Nothing here logs or touches the defaults store; the view writes the rules through `LuskoWriterAppRules`.

import Foundation

enum LuskoWriterExclusions {
    struct Suggestion: Equatable {
        let bundleID: String
        let name: String
    }

    /// The dismissed suggestions (bundle ids), in the defaults store. Dismissing is the person's choice; Strike never re-adds it.
    static let dismissedKey = "mixer.writer.exclusionSuggestions.dismissed"

    /// Terminals and code editors. Exact bundle ids, so a suggestion never matches an app it was not written for.
    static let suggestions: [Suggestion] = [
        Suggestion(bundleID: "com.microsoft.VSCode", name: "Visual Studio Code"),
        Suggestion(bundleID: "com.apple.Terminal", name: "Terminal"),
        Suggestion(bundleID: "com.googlecode.iterm2", name: "iTerm2"),
        Suggestion(bundleID: "com.apple.dt.Xcode", name: "Xcode"),
        Suggestion(bundleID: "com.jetbrains.intellij", name: "IntelliJ IDEA"),
        Suggestion(bundleID: "com.jetbrains.pycharm", name: "PyCharm"),
        Suggestion(bundleID: "com.jetbrains.WebStorm", name: "WebStorm"),
        Suggestion(bundleID: "com.jetbrains.goland", name: "GoLand"),
    ]

    /// The suggestions the Apps table still shows: not already a rule of any kind, not dismissed, not locked.
    static func pending(userRules: [String: LuskoWriterMode], dismissed: Set<String>) -> [Suggestion] {
        suggestions.filter { suggestion in
            userRules[suggestion.bundleID] == nil && !dismissed.contains(suggestion.bundleID) && !LuskoWriterAppRules.isLocked(suggestion.bundleID)
        }
    }

    /// The rules after "Exclude this app": the app is Off. Other rules are kept as they are.
    static func excluding(_ bundleID: String, from rules: [String: String]) -> [String: String] {
        var next = rules
        next[bundleID] = LuskoWriterMode.off.rawValue
        return next
    }

    /// The apps that are excluded right now (rules set to Off), sorted for display.
    static func excludedApps(in userRules: [String: LuskoWriterMode]) -> [String] {
        userRules.filter { $0.value == .off }.map(\.key).sorted()
    }
}
