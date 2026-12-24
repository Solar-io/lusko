// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-3 (docs/lusko/WPW-WRITER.md §5.1 mode resolution, §7 exclusions and defaults). PURE and
// TEST-LINKED: Foundation only. The settings page and, from WPW-4, the input layer both ask this file
// "what does Strike do in this app", so there is exactly one answer.
//
// Resolution order, first match wins (steps 1 to 3 cannot be overridden by anything the user stores):
//   1. secure event input is on (password fields, including ones in browsers)        -> Off
//   2. Strike's own window is key                                                    -> Off
//   3. password managers and "never learn from" apps (`LuskoNeverLearn`)             -> Off, locked
//   4. the user's rule for the app: exact bundle id, else the longest `prefix*` rule
//   5. the shipped default rules
//   6. auto-downgrade (an app Strike could not write to, §4.2) caps the result at Manual
//   7. the global default mode (Automatic: the maintainer, 2026-10-25, answer to Q5)
// Step 6 acts on the result of 4, 5 and 7. Off stays Off.

import Foundation

enum LuskoWriterMode: String, CaseIterable, Equatable {
    case automatic, sentenceEnd, manual, off
    /// Terminals only (§7): fix the final `.`/`?` of the last line at Return and nothing else.
    case endingOnly

    var title: String {
        switch self {
        case .automatic: return LuskoWriterStrings.modeAutomatic
        case .sentenceEnd: return LuskoWriterStrings.modeSentenceEnd
        case .manual: return LuskoWriterStrings.modeManual
        case .off: return LuskoWriterStrings.modeOff
        case .endingOnly: return LuskoWriterStrings.modeEndingOnly
        }
    }

    /// The line under the default-mode picker: what the mode that is picked does.
    var help: String {
        switch self {
        case .automatic: return LuskoWriterStrings.modeHelpAutomatic
        case .sentenceEnd: return LuskoWriterStrings.modeHelpSentenceEnd
        case .manual: return LuskoWriterStrings.modeHelpManual
        case .off, .endingOnly: return LuskoWriterStrings.modeHelpOff
        }
    }

    /// What a stored value means; anything else is nil so garbage in the defaults store falls back.
    static func parse(_ raw: String?) -> LuskoWriterMode? { raw.flatMap { LuskoWriterMode(rawValue: $0) } }

    /// The modes the global default may take.
    static let globalChoices: [LuskoWriterMode] = [.automatic, .sentenceEnd, .manual, .off]
}

/// Where a resolved mode came from. The panel and the settings page show it; tests pin the order with it.
enum LuskoWriterModeSource: String, Equatable {
    case masterOff, secureInput, ownWindow, lockedPasswordManager, userRule, shippedDefault, autoDowngrade, globalDefault
}

struct LuskoWriterResolution: Equatable {
    var mode: LuskoWriterMode
    var source: LuskoWriterModeSource
}

enum LuskoWriterAppRules {
    // MARK: the shipped table (§7)

    /// The password managers the Apps page always lists as locked. Not the rule: `isLocked` is, and it covers many more.
    static let passwordManagers: Set<String> = [
        "com.1password.1password", "com.agilebits.onepassword7", "com.agilebits.onepassword-osx", "com.bitwarden.desktop",
        "com.dashlane.dashlanephonefinal", "com.lastpass.lastpassmacdesktop", "org.keepassxc.keepassxc", "in.sinew.Enpass-Desktop",
        "com.apple.Passwords", "com.apple.keychainaccess",
    ]

    static let terminals: [String] = [
        "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable",
        "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm", "co.zeit.hyper",
    ]

    static let codeEditors: [String] = [
        "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "com.todesktop.230313mzl4w4u92",
        "dev.zed.Zed", "dev.zed.Zed-Preview", "com.sublimetext.4", "com.sublimetext.3",
        "com.apple.dt.Xcode", "com.panic.Nova", "org.vim.MacVim", "org.gnu.Emacs", "com.jetbrains.*",
    ]

    static let remoteAndVM: [String] = [
        "com.apple.ScreenSharing", "com.microsoft.rdc.macos", "com.parallels.desktop.console",
        "com.vmware.fusion", "com.utmapp.UTM",
    ]

    /// WPW-7 delta (spec 1): launcher and search apps. Their one-line field is a command box, not prose; Strike stays out.
    static let launchers: [String] = [
        "com.apple.Spotlight", "com.raycast.macos", "com.runningwithcrayons.Alfred", "at.obdev.LaunchBar", "com.blacktree.Quicksilver",
    ]

    static let spreadsheets: [String] = ["com.apple.iWork.Numbers", "com.microsoft.Excel"]

    /// The shipped (pattern, mode) rules below the locked password managers, in display order. Lusko itself is
    /// added from `ownBundleID`, which differs between the release and the developer build.
    static func shippedDefaults(ownBundleID: String) -> [(pattern: String, mode: LuskoWriterMode)] {
        var rules: [(pattern: String, mode: LuskoWriterMode)] = []
        rules += terminals.map { ($0, LuskoWriterMode.off) }
        rules += codeEditors.map { ($0, LuskoWriterMode.off) }
        rules += remoteAndVM.map { ($0, LuskoWriterMode.off) }
        rules += launchers.map { ($0, LuskoWriterMode.off) }
        if !ownBundleID.isEmpty { rules.append((ownBundleID, .off)) }
        rules += spreadsheets.map { ($0, LuskoWriterMode.manual) }
        return rules
    }

    /// Q5: Automatic (the plan proposed Sentence-end; it was overridden).
    static let globalDefault: LuskoWriterMode = .automatic

    // MARK: matching

    /// Also true for an app with no name: Strike never types into what it cannot tell apart.
    static func isLocked(_ bundleID: String, in defaults: UserDefaults = .standard) -> Bool {
        LuskoNeverLearn.refusesSending(bundleID, in: defaults)
    }

    /// Strike stays out: locked, or the person's rule for the app is Off. Every path that reads or writes a field outside `resolve` asks this.
    static func isExcluded(_ bundleID: String, userRules: [String: LuskoWriterMode], in defaults: UserDefaults = .standard) -> Bool {
        isLocked(bundleID, in: defaults) || userRules[bundleID] == .off
    }

    static func isLauncher(_ bundleID: String) -> Bool {
        let id = bundleID.lowercased()
        return launchers.contains { $0.lowercased() == id }
    }

    static func isTerminal(_ bundleID: String) -> Bool {
        let id = bundleID.lowercased()
        return terminals.contains { $0.lowercased() == id }
    }

    /// A pattern is a bundle id, or a bundle-id prefix ending in one `*`.
    static func isValidPattern(_ pattern: String) -> Bool {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed == pattern, !trimmed.contains(where: { $0.isWhitespace }) else { return false }
        let stars = trimmed.filter { $0 == "*" }.count
        if stars == 0 { return true }
        return stars == 1 && trimmed.hasSuffix("*") && trimmed.count > 1
    }

    /// Exact patterns match case-insensitively; `prefix*` matches any bundle id starting with `prefix`.
    static func matches(pattern: String, bundleID: String) -> Bool {
        let p = pattern.lowercased(), id = bundleID.lowercased()
        guard !p.isEmpty, !id.isEmpty else { return false }
        if p.hasSuffix("*") { return id.hasPrefix(String(p.dropLast())) }
        return p == id
    }

    /// The modes a row's picker offers. A terminal never gets Automatic, Sentence-end or Manual (§7, §4.1: its
    /// text is not Strike's to rewrite); everything else gets the four ordinary modes.
    static func allowedModes(forPattern pattern: String) -> [LuskoWriterMode] {
        if isLocked(pattern) { return [.off] }
        if isTerminal(pattern) { return [.off, .endingOnly] }
        return [.automatic, .sentenceEnd, .manual, .off]
    }

    static func isAllowed(_ mode: LuskoWriterMode, forBundleID bundleID: String) -> Bool {
        if isLocked(bundleID) { return mode == .off }
        if isTerminal(bundleID) { return mode == .off || mode == .endingOnly }
        return mode != .endingOnly
    }

    /// Parses the stored `[pattern: modeRaw]` dictionary. Entries with a bad pattern or an unknown mode are dropped.
    static func parseUserRules(_ raw: [String: Any]?) -> [String: LuskoWriterMode] {
        var rules: [String: LuskoWriterMode] = [:]
        for (pattern, value) in raw ?? [:] {
            guard isValidPattern(pattern), let mode = LuskoWriterMode.parse(value as? String) else { continue }
            rules[pattern] = mode
        }
        return rules
    }

    /// The user's rule for `bundleID`: an exact match beats a prefix match, and a longer prefix beats a shorter one.
    /// A rule whose mode is not allowed for that app (Automatic on a terminal, say) is skipped, not clamped.
    static func userMode(for bundleID: String, in rules: [String: LuskoWriterMode]) -> LuskoWriterMode? {
        let candidates = rules
            .filter { matches(pattern: $0.key, bundleID: bundleID) && isAllowed($0.value, forBundleID: bundleID) }
            .sorted { lhs, rhs in
                let l = lhs.key.hasSuffix("*"), r = rhs.key.hasSuffix("*")
                if l != r { return !l }                       // exact before prefix
                if lhs.key.count != rhs.key.count { return lhs.key.count > rhs.key.count }
                return lhs.key < rhs.key
            }
        return candidates.first?.value
    }

    static func shippedMode(for bundleID: String, ownBundleID: String) -> LuskoWriterMode? {
        // Several shipped rules never overlap, but `com.jetbrains.*` is a prefix; first match in table order wins.
        shippedDefaults(ownBundleID: ownBundleID).first { matches(pattern: $0.pattern, bundleID: bundleID) }?.mode
    }

    // MARK: resolution

    static func resolve(bundleID: String,
                        secureInput: Bool,
                        ownWindowKey: Bool,
                        autoDowngraded: Bool,
                        userRules: [String: LuskoWriterMode],
                        globalDefault: LuskoWriterMode,
                        ownBundleID: String,
                        neverLearn: UserDefaults = .standard) -> LuskoWriterResolution {
        if secureInput { return LuskoWriterResolution(mode: .off, source: .secureInput) }
        if ownWindowKey { return LuskoWriterResolution(mode: .off, source: .ownWindow) }
        if isLocked(bundleID, in: neverLearn) { return LuskoWriterResolution(mode: .off, source: .lockedPasswordManager) }

        var result: LuskoWriterResolution
        if let mode = userMode(for: bundleID, in: userRules) {
            result = LuskoWriterResolution(mode: mode, source: .userRule)
        } else if let mode = shippedMode(for: bundleID, ownBundleID: ownBundleID) {
            result = LuskoWriterResolution(mode: mode, source: .shippedDefault)
        } else {
            result = LuskoWriterResolution(mode: globalDefault, source: .globalDefault)
        }
        if autoDowngraded, result.mode != .off, result.mode != .manual {
            result = LuskoWriterResolution(mode: .manual, source: .autoDowngrade)
        }
        return result
    }

    // MARK: editing the user's rules

    /// Sets (or replaces, ignoring case) the user's rule for `pattern`. Returns nil, changing nothing, when the
    /// pattern is invalid, is a locked password manager, or the mode is not one the app may have.
    static func setting(_ mode: LuskoWriterMode, forPattern pattern: String,
                        in rules: [String: String]) -> [String: String]? {
        guard isValidPattern(pattern), !isLocked(pattern), allowedModes(forPattern: pattern).contains(mode) else { return nil }
        var next = removing(pattern, from: rules)
        next[pattern] = mode.rawValue
        return next
    }

    static func removing(_ pattern: String, from rules: [String: String]) -> [String: String] {
        rules.filter { $0.key.lowercased() != pattern.lowercased() }
    }

    // MARK: the table the settings page shows

    struct Row: Equatable, Identifiable {
        enum Origin: String, Equatable { case locked, shipped, shippedChanged, custom, autoSwitched, installed }
        var pattern: String
        var mode: LuskoWriterMode
        var origin: Origin
        var id: String { pattern }
        var isLocked: Bool { origin == .locked }
        var allowedModes: [LuskoWriterMode] { LuskoWriterAppRules.allowedModes(forPattern: pattern) }
    }

    /// Locked password managers, then the shipped rules (showing the user's change where there is one), then the
    /// user's own rules, then (WPW-8) apps Strike switched to Manual on its own that no other row covers, so the reason
    /// and its Reset are never hidden. Rules the user stored for a locked app are not shown: they have no effect.
    /// `autoSwitched` are bundle ids, shown with `globalDefault` as the mode the picker starts from. `listed` are apps that get a row even
    /// with no rule (installed Chromium browsers: their accessibility switch lives on the row), also at `globalDefault`.
    static func rows(userRules: [String: LuskoWriterMode], ownBundleID: String,
                     autoSwitched: [String] = [], globalDefault: LuskoWriterMode = LuskoWriterAppRules.globalDefault,
                     listed: [String] = [], neverLearn: UserDefaults = .standard) -> [Row] {
        let locked = passwordManagers.sorted() + LuskoNeverLearn.apps(in: neverLearn)
        var rows: [Row] = locked.map { Row(pattern: $0, mode: .off, origin: .locked) }
        var shownPatterns = Set(locked.map { $0.lowercased() })
        for rule in shippedDefaults(ownBundleID: ownBundleID) {
            let key = rule.pattern.lowercased()
            guard shownPatterns.insert(key).inserted else { continue }
            if let changed = userRules.first(where: { $0.key.lowercased() == key })?.value,
               isAllowed(changed, forBundleID: rule.pattern) {
                rows.append(Row(pattern: rule.pattern, mode: changed, origin: .shippedChanged))
            } else {
                rows.append(Row(pattern: rule.pattern, mode: rule.mode, origin: .shipped))
            }
        }
        for (pattern, mode) in userRules.sorted(by: { $0.key.lowercased() < $1.key.lowercased() })
        where !shownPatterns.contains(pattern.lowercased()) && !isLocked(pattern) {
            rows.append(Row(pattern: pattern, mode: mode, origin: .custom))
        }
        for id in autoSwitched.sorted(by: { $0.lowercased() < $1.lowercased() })
        where isValidPattern(id) && !id.hasSuffix("*") && !isLocked(id)
            && !rows.contains(where: { matches(pattern: $0.pattern, bundleID: id) }) {
            rows.append(Row(pattern: id, mode: globalDefault, origin: .autoSwitched))
        }
        for id in listed where isValidPattern(id) && !id.hasSuffix("*")
            && !rows.contains(where: { matches(pattern: $0.pattern, bundleID: id) }) {
            rows.append(Row(pattern: id, mode: globalDefault, origin: .installed))
        }
        return rows
    }
}
