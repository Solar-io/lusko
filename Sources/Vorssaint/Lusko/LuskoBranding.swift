// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Part of the same combined work as the rest of this tree, and therefore under
// the same licence. See LICENSE and docs/plans/VORSSAINT_BASE.md §5.

import Foundation

/// The user-facing rename from "Vorssaint" to "Lusko" (it was "Lusko" from 2026-10-10 to 2026-11-21) (docs/lusko/BRANDING.md).
///
/// Upstream's TRADEMARKS.md requires a fork to ship under a different name. The
/// name the system shows (menu bar app menu, About panel title, Dock, Force
/// Quit, System Settings lists, TCC prompt titles) comes from `CFBundleName` in
/// Resources/Info.plist. The rest are literal strings inside upstream's
/// localisation tables, one copy per language, ~1,400 of them. Editing those in
/// place would be rebase tax forever on the hottest files in the tree.
///
/// So they are rewritten HERE, for every language at once, at the points views
/// read strings from:
///
/// - `L10n.s`, the one accessor for the big `Strings` catalog (one `LUSKO:`
///   line in Localization.swift), rewrites `brandedKeys`;
/// - each feature table's own accessor (`FeatureStrings.backup(_:)` and so
///   on, one `LUSKO:` line each) calls `feature(_:_:)`, which rewrites the
///   `featureKeys` whose root is that table's type.
///
/// Adding a key to either list costs nothing on a rebase.
enum LuskoBranding {
    static let upstreamName = "Vorssaint"
    static let name = "Lusko"

    /// Shown under upstream's own About text. GPL attribution is not optional
    /// and the About box is where a user looks for it.
    static let jotCalcAttribution = "JotCalc is included under the GNU AGPL 3.0; its source is in Lusko's repository."
    static let aboutAttribution = "Lusko is based on Vorssaint by Pedro Gomes (vorssaint.com), "
        + "used under the GNU GPL v3. It is not an official Vorssaint build."

    /// The `Strings` fields that are rebranded: every field in which the app
    /// names ITSELF to the user.
    ///
    /// Deliberately NOT here: strings about the upstream PROJECT, where
    /// "Vorssaint" is the correct noun: `donate*`, `supportIntro*`,
    /// `discordIntro*`, `homebrewOfficialIntroMessage`, `updateNotifyTitle`.
    /// the maintainer decided on 2026-10-11 to hide the prompts that show them rather
    /// than rename them; see `LuskoUpstreamPrompts` (docs/lusko/BRANDING.md §7).
    /// `Tests/LuskoBrandingTests.swift` holds the same list as its allowlist
    /// and fails on any other field that still says Vorssaint.
    static let brandedKeys: [KeyPath<Strings, String>] = [
        // Menu bar menu, app menu, tooltip, Settings window.
        \.statusIdleTooltip,
        \.statusActiveUntil,
        \.statusActiveIndefinite,
        \.menuAbout,
        \.menuQuit,
        \.menuHide,
        \.settingsTitle,
        // The Keep Awake icon style that draws the brand glyph (now Faders).
        \.keepAwakeActiveIconVorssaint,
        \.keepAwakeAutoStart,
        \.notifyBatteryTitle,
        // Administrator password prompts.
        \.adminPromptClamshellOn,
        \.adminPromptClamshellOff,
        \.adminPromptRecover,
        \.adminPromptUpdate,
        \.adminPromptSudoersInstall,
        \.adminPromptSudoersRemove,
        // Settings > Advanced: reset and uninstall.
        \.advancedResetDescription,
        \.advancedUninstallDescription,
        \.advancedUninstallButton,
        \.advancedUninstallConfirmTitle,
        \.advancedUninstallConfirmBody,
        \.advancedUninstallFailedBody,
        \.uninstallerFDAHint,
        // Switcher and shortcuts.
        \.switcherEnable,
        \.switcherTakeOverSystemShortcutsCaption,
        \.shortcutTakeOverAction,
        \.shortcutTakeOverCaption,
        // Homebrew helper (the app opening Terminal, not the cask intro).
        \.homebrewMissingBody,
        \.homebrewShellSetupBody,
        \.homebrewTerminalFallback,
        // "Move the app to Applications" (update and login item).
        \.updateNeedsApplicationsTitle,
        \.updateNeedsApplicationsBody,
        \.launchAtLoginNeedsApplications,
        \.launchAtLoginNeedsApproval,
        // Secure input, cleaning, notifications, mouse.
        \.secureInputHeldFormat,
        \.secureInputUnidentified,
        \.secureInputUnattributed,
        \.uninstallerRefusedSelfFormat,
        \.cleaningNeedsAxBody,
        \.cleanerNotifDenied,
        \.mouseAccelerationCaption,
        // Onboarding.
        \.obStart,
        \.obStepWelcomeTitle,
        \.obStepDoneBody,
        \.obLanguageUpdateBody,
        // Menu bar icon hidden or disallowed.
        \.menuBarIconManagerHintFormat,
        \.menuBarIconDisallowedBody,
    ]

    /// Fields of the per-feature string tables (`Core/*Strings.swift`) that
    /// name the app. Each table's accessor carries one `LUSKO:` line that
    /// routes its value through `feature(_:_:)`.
    ///
    /// Deliberately NOT here: `FeedbackStrings.sectionCaption` ("the person who
    /// maintains Vorssaint"). Feedback is posted to upstream's server
    /// (FeedbackService), so that sentence is about the upstream project.
    static let featureKeys: [AnyKeyPath] = [
        \BackupFeatureStrings.importMissingIslandBody,
        \BackupFeatureStrings.invalidFile,
        \BluetoothSleepStrings.restoreCaption,
        \CameraPreviewFeatureStrings.deniedMessage,
        \CommandBarFeatureStrings.sourceActions,
        \FanControlFeatureStrings.approvalCaption,
        \FanControlFeatureStrings.helperUnavailable,
        \WindowLayoutFeatureStrings.edgeSnapSystemConflict,
        \WindowLayoutFeatureStrings.edgeSnapWaitingForSystem,
        \MonitorAlertFeatureStrings.notificationsDenied,
        \NotchEditorStrings.appPanelHint,
        \GeneralSettingsStrings.pageDescription,
        \GeneralSettingsStrings.appearanceCaption,
        \GeneralSettingsStrings.panelIntro,
        \GeneralSettingsStrings.menuBarIconCaption,
        \GeneralSettingsStrings.menuBarIconOtherCaption,
        \GeneralSettingsStrings.menuBarIconReset,
        \KillProcessFeatureStrings.adminPromptFormat,
        \MouseButtonFeatureStrings.captureBlind,
        \NotchAgentStrings.claudeLimitsPrivacy,
        \NotchAgentStrings.resetsHelp,
        \PermissionGuideStrings.stepToggle,
        \PermissionGuideStrings.overridePick,
        \PermissionGuideStrings.overrideRecover,
        \PermissionGuideStrings.fdaAdd,
        \PermissionGuideStrings.fdaSignIn,
        \PermissionGuideStrings.fdaRecover,
        \RadialMenuFeatureStrings.kindTool,
        \RadialMenuFeatureStrings.buttonTestSeen,
        \RadialMenuFeatureStrings.buttonTestBlind,
        \RecorderShareStrings.privacyData,
        \ScreenshotFeatureStrings.sharePrivacyData,
        \ScreenshotFeatureStrings.hideVorssaintWindowsToggle,
        \SuperKeyStrings.keyboardTapRefused,
        \SuperKeyStrings.keyboardTapNeedsInputMonitoring,
        \WallpaperFeatureStrings.addImagePrompt,
        \WallpaperFeatureStrings.addFolderPrompt,
        \WhatsAppDownloadStrings.accessDenied,
        \WhatsAppDownloadStrings.localNote,
        \WhatsAppOrganizerStrings.enabledCaption,
    ]

    /// Grammar the plain swap would get wrong, applied before it. Only the
    /// languages that attach endings to the name need anything.
    ///
    /// Korean needs nothing: upstream already uses the after-a-vowel particles
    /// (가, 를, 는), which suit 루스코 too. Russian and Ukrainian leave the Latin
    /// name undeclined. The Romance languages' articles and German's genitive
    /// and compounds work with the name as it is (Lusko-Einstellungen).
    static let grammar: [AppLanguage: [(pattern: String, template: String)]] = [:]

    /// One field's text in `language`, saying Lusko.
    static func rewrite(_ text: String, language: AppLanguage) -> String {
        guard text.contains(upstreamName) else { return text }
        var out = text
        for rule in grammar[language] ?? [] {
            out = out.replacingOccurrences(of: rule.pattern, with: rule.template, options: .regularExpression)
        }
        return out.replacingOccurrences(of: upstreamName, with: name)
    }

    private static let lock = NSLock()
    private static var cache: [AppLanguage: Strings] = [:]
    private static var featureCache: [FeatureCacheKey: Any] = [:]

    private struct FeatureCacheKey: Hashable {
        let type: ObjectIdentifier
        let language: AppLanguage
    }

    /// `strings` (the catalog for `language`) with every `brandedKeys` field
    /// saying Lusko. Cached per language: `L10n.s` is read on every render.
    static func apply(_ strings: Strings, language: AppLanguage) -> Strings {
        lock.lock()
        defer { lock.unlock() }
        if let hit = cache[language] { return hit }
        let branded = rebrand(strings, language: language)
        cache[language] = branded
        return branded
    }

    /// The uncached rewrite of the `Strings` catalog, exposed for the tests.
    static func rebrand(_ strings: Strings, language: AppLanguage) -> Strings {
        rewriting(strings, keys: brandedKeys, language: language)
    }

    /// A feature table's value for `language` with its `featureKeys` saying
    /// Lusko. Called from each table's accessor; cached per type and language.
    static func feature<T>(_ value: T, _ language: AppLanguage) -> T {
        let key = FeatureCacheKey(type: ObjectIdentifier(T.self), language: language)
        lock.lock()
        defer { lock.unlock() }
        if let hit = featureCache[key] as? T { return hit }
        let branded = rebrandFeature(value, language: language)
        featureCache[key] = branded
        return branded
    }

    /// The uncached rewrite of a feature table, exposed for the tests.
    static func rebrandFeature<T>(_ value: T, language: AppLanguage) -> T {
        rewriting(value, keys: featureKeys.compactMap { $0 as? KeyPath<T, String> }, language: language)
    }

    /// Upstream declares every string-table field `let`, and the memberwise
    /// initialisers take up to ~1,000 arguments, so a field cannot be replaced
    /// through the language. Changing those fields to `var` would be one edit
    /// per field in upstream's files. Instead the field is written in place in
    /// OUR COPY of the value: `MemoryLayout.offset(of:)` gives a stored
    /// property's byte offset (SE-0210), and the memory there is a `String`.
    /// A key path that is not a plain stored property returns nil and is
    /// skipped, which the tests turn into a named failure.
    private static func rewriting<T>(_ value: T, keys: [KeyPath<T, String>], language: AppLanguage) -> T {
        var copy = value
        withUnsafeMutableBytes(of: &copy) { raw in
            guard let base = raw.baseAddress else { return }
            for key in keys {
                guard let offset = MemoryLayout<T>.offset(of: key) else { continue }
                let field = (base + offset).assumingMemoryBound(to: String.self)
                field.pointee = rewrite(field.pointee, language: language)
            }
        }
        return copy
    }
}
