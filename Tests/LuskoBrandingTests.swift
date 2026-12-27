// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The user-facing rename (docs/lusko/BRANDING.md). Run from LuskoConfigTests,
// so `./build.sh --test-suite=lusko-adapter` includes it with no edit to
// upstream's runner.
//
// Expected values are HARDCODED, never derived from LuskoBranding's own key
// lists: a test phrased in terms of the list it pins passes whatever the list
// becomes. The census below walks every String field by reflection instead,
// so removing a key from `brandedKeys`/`featureKeys` fails a test that names
// the field, and so does a hook line lost in a rebase.

import Foundation

enum LuskoBrandingTests {
    static func run(_ suite: TestSuite) {
        englishValues(suite)
        englishFeatureValues(suite)
        grammar(suite)
        everyLanguageCensus(suite)
        neighboursUntouched(suite)
        liveAccessorIsHooked(suite)
    }

    /// Fields that still say Vorssaint ON PURPOSE: they are about the upstream
    /// project, not the app. The prompts that show them are hidden (solar.io,
    /// 2026-10-11; LuskoUpstreamPromptsTests); the feedback caption awaits a
    /// decision (BRANDING.md §7).
    /// Any other field naming Vorssaint, in any language, is a failure.
    static let upstreamProjectFields: Set<String> = [
        "Strings.donateHeading", "Strings.donateMessage",
        "Strings.supportIntroTitle", "Strings.supportIntroMessage", "Strings.supportIntroStarButton",
        "Strings.supportIntroStarMessage", "Strings.supportIntroStarHint",
        "Strings.discordIntroTitle", "Strings.discordIntroMessage",
        "Strings.homebrewOfficialIntroMessage", "Strings.updateNotifyTitle",
        "FeedbackStrings.sectionCaption",
    ]

    /// Every `Strings` field that names the app, in English, exactly.
    private static func englishValues(_ suite: TestSuite) {
        let s = LuskoBranding.rebrand(Strings.localized(.enUS), language: .enUS)
        let expected: [(String, String, String)] = [
            ("statusIdleTooltip", s.statusIdleTooltip, "Lusko: normal sleep"),
            ("statusActiveUntil", s.statusActiveUntil, "Lusko: awake until"),
            ("statusActiveIndefinite", s.statusActiveIndefinite, "Lusko: awake indefinitely"),
            ("menuAbout", s.menuAbout, "About Lusko"),
            ("menuQuit", s.menuQuit, "Quit Lusko"),
            ("menuHide", s.menuHide, "Hide Lusko"),
            ("keepAwakeActiveIconVorssaint", s.keepAwakeActiveIconVorssaint, "Lusko"),
            ("notifyBatteryTitle", s.notifyBatteryTitle, "Lusko disabled"),
            ("adminPromptClamshellOn", s.adminPromptClamshellOn, "Lusko needs your password to keep the Mac going with the lid closed."),
            ("adminPromptClamshellOff", s.adminPromptClamshellOff, "Lusko needs your password to restore the Mac’s normal sleep."),
            ("adminPromptRecover", s.adminPromptRecover, "Lusko quit while the Mac’s sleep was disabled. Enter the password to restore normal sleep."),
            ("adminPromptUpdate", s.adminPromptUpdate, "Lusko needs your password to install the update."),
            ("adminPromptSudoersInstall", s.adminPromptSudoersInstall, "Lusko will create a restricted rule (pmset disablesleep only) to toggle closed-lid mode without asking for a password. This is the only time the password is needed."),
            ("adminPromptSudoersRemove", s.adminPromptSudoersRemove, "Lusko will remove the password-free closed-lid rule."),
            ("settingsTitle", s.settingsTitle, "Lusko Settings"),
            ("advancedResetDescription", s.advancedResetDescription, "Removes every permission you granted Lusko (Accessibility, Screen Recording, Full Disk Access and others), the login item and the closed-lid rule. Useful to start fresh or before uninstalling. The app stays installed."),
            ("advancedUninstallDescription", s.advancedUninstallDescription, "Does all of the above, then removes the preferences and moves Lusko and its data to the Trash. Your backup folder stays, and Keychain secrets stay unless you choose to delete them. The app quits when done. You can reinstall anytime."),
            ("advancedUninstallButton", s.advancedUninstallButton, "Uninstall Lusko completely"),
            ("advancedUninstallConfirmTitle", s.advancedUninstallConfirmTitle, "Uninstall Lusko?"),
            ("advancedUninstallConfirmBody", s.advancedUninstallConfirmBody, "Lusko will clear its permissions, remove its preferences and move to the Trash, then quit. This can’t be undone from the app, but it stays in the Trash until you empty it."),
            ("advancedUninstallFailedBody", s.advancedUninstallFailedBody, "Lusko could not put back a system setting it changed: sleep, fan speed, mouse acceleration or Space order. Nothing was removed. Try again and allow the password request if it appears."),
            ("keepAwakeAutoStart", s.keepAwakeAutoStart, "Keep Awake when Lusko opens"),
            ("switcherEnable", s.switcherEnable, "Use the Lusko switcher"),
            ("switcherTakeOverSystemShortcutsCaption", s.switcherTakeOverSystemShortcutsCaption, "Disables the matching macOS app and window shortcuts only while Lusko’s switcher is active. All running apps stay reachable."),
            ("uninstallerFDAHint", s.uninstallerFDAHint, "Turn Lusko on in the list. If it isn’t there, click + and pick Lusko from Applications. Access only applies after you reopen the app."),
            ("homebrewMissingBody", s.homebrewMissingBody, "Lusko can open Terminal with the official Homebrew installer. Terminal shows the steps and asks for your password if needed."),
            ("homebrewShellSetupBody", s.homebrewShellSetupBody, "Homebrew is installed, but Terminal may not find the brew command yet. Lusko can open Terminal with the setup command."),
            ("homebrewTerminalFallback", s.homebrewTerminalFallback, "This operation needs Terminal to ask for the administrator password. Lusko does not capture passwords."),
            ("updateNeedsApplicationsTitle", s.updateNeedsApplicationsTitle, "Move Lusko to Applications"),
            ("updateNeedsApplicationsBody", s.updateNeedsApplicationsBody, "The app is running from a place that cannot be updated, such as the disk image or a temporary system location. Drag Lusko to the Applications folder, open it from there and try again."),
            ("secureInputHeldFormat", s.secureInputHeldFormat, "%@ was the active app when it turned on and may be holding it, so Lusko cannot type for you. Dismiss its password field, or quit it, to release it."),
            ("secureInputUnidentified", s.secureInputUnidentified, "The app holding it could not be identified, so Lusko cannot type for you."),
            ("obStart", s.obStart, "Open Lusko"),
            ("obStepWelcomeTitle", s.obStepWelcomeTitle, "Welcome to Lusko"),
            ("obStepDoneBody", s.obStepDoneBody, "Lusko is already looking after your Mac."),
            ("obLanguageUpdateBody", s.obLanguageUpdateBody, "Lusko now speaks several languages. Choose the one you’d like to use; you can change it anytime in Settings."),
            ("cleaningNeedsAxBody", s.cleaningNeedsAxBody, "To lock the keyboard safely, Lusko needs Accessibility permission. Grant it in System Settings and try again."),
            ("menuBarIconManagerHintFormat", s.menuBarIconManagerHintFormat, "%@ is open and may be keeping the icon in its hidden section. Look for Lusko there, or set %@ to always show Lusko."),
            ("menuBarIconDisallowedBody", s.menuBarIconDisallowedBody, "macOS is keeping Lusko out of the menu bar. Open System Settings > Menu Bar, find Lusko in the app list and turn on “Allow in the Menu Bar”. The icon appears as soon as the switch is on."),
            ("shortcutTakeOverAction", s.shortcutTakeOverAction, "Take over while Lusko runs"),
            ("shortcutTakeOverCaption", s.shortcutTakeOverCaption, "macOS gets the key back whenever Lusko is not running or this feature is off."),
            ("cleanerNotifDenied", s.cleanerNotifDenied, "Lusko notifications are turned off in the system."),
            ("launchAtLoginNeedsApplications", s.launchAtLoginNeedsApplications, "The app is running from a place that cannot open at login. Drag Lusko to the Applications folder, open it from there and turn this on again."),
            ("launchAtLoginNeedsApproval", s.launchAtLoginNeedsApproval, "The login item is registered, but macOS still needs your approval. In System Settings, allow Lusko to open at login and to run in the background."),
            ("mouseAccelerationCaption", s.mouseAccelerationCaption, "Removes pointer acceleration for connected mice. Your previous setting returns when this is turned off or Lusko quits."),
        ]
        suite.expect(expected.count == 45, "English Strings expectations: \(expected.count)")
        for (key, actual, want) in expected {
            suite.expect(actual == want, "Strings.\(key): \(actual)")
        }
        suite.expect(AppInfo.name == "Lusko", "AppInfo.name: \(AppInfo.name)")
    }

    /// Every feature-table field that names the app, in English, exactly, read
    /// through the table's own (hooked) accessor.
    private static func englishFeatureValues(_ suite: TestSuite) {
        let expected: [(String, String, String)] = [
            ("BackupFeatureStrings.importMissingIslandBody", FeatureStrings.backup(.enUS).importMissingIslandBody, "This backup has no Dynamic Island settings. This Mac’s island settings will be kept. Re-export with Lusko 3.4 or newer on the other Mac to copy them. Other settings will be imported and the app will restart."),
            ("BackupFeatureStrings.invalidFile", FeatureStrings.backup(.enUS).invalidFile, "This file is not a valid Lusko backup."),
            ("BluetoothSleepStrings.restoreCaption", FeatureStrings.bluetoothSleep(.enUS).restoreCaption, "Only when Lusko was the one that switched it off."),
            ("CameraPreviewFeatureStrings.deniedMessage", FeatureStrings.cameraPreview(.enUS).deniedMessage, "Camera access for Lusko is turned off in System Settings."),
            ("CommandBarFeatureStrings.sourceActions", FeatureStrings.commandBar(.enUS).sourceActions, "Lusko actions"),
            ("FanControlFeatureStrings.approvalCaption", FeatureStrings.fanControl(.enUS).approvalCaption, "Allow Lusko in Login Items to use the protected fan controller."),
            ("FanControlFeatureStrings.helperUnavailable", FeatureStrings.fanControl(.enUS).helperUnavailable, "The protected fan controller is unavailable. Allow Lusko in Login Items, then try again."),
            ("WindowLayoutFeatureStrings.edgeSnapSystemConflict", FeatureStrings.windowLayout(.enUS).edgeSnapSystemConflict, "macOS is using the same edges. Turn off window tiling in Desktop & Dock so Lusko can take over."),
            ("WindowLayoutFeatureStrings.edgeSnapWaitingForSystem", FeatureStrings.windowLayout(.enUS).edgeSnapWaitingForSystem, "Enabled in Lusko. It starts working as soon as macOS tiling is off."),
            ("MonitorAlertFeatureStrings.notificationsDenied", FeatureStrings.monitorAlerts(.enUS).notificationsDenied, "Notifications for Lusko are off in System Settings, so alerts cannot appear."),
            ("GeneralSettingsStrings.pageDescription", FeatureStrings.generalSettings(.enUS).pageDescription, "How Lusko starts, how it looks and what its menu bar panel shows."),
            ("GeneralSettingsStrings.appearanceCaption", FeatureStrings.generalSettings(.enUS).appearanceCaption, "Applies to Lusko’s own windows and panels, not to the whole Mac."),
            ("GeneralSettingsStrings.panelIntro", FeatureStrings.generalSettings(.enUS).panelIntro, "Click Lusko’s icon in the menu bar to open the panel. Its tabs appear in this order."),
            ("GeneralSettingsStrings.menuBarIconCaption", FeatureStrings.generalSettings(.enUS).menuBarIconCaption, "Choose the icon Lusko shows in the menu bar."),
            ("GeneralSettingsStrings.menuBarIconOtherCaption", FeatureStrings.generalSettings(.enUS).menuBarIconOtherCaption, "Type the name of any SF Symbol. Leave it empty to use the Lusko icon."),
            ("GeneralSettingsStrings.menuBarIconReset", FeatureStrings.generalSettings(.enUS).menuBarIconReset, "Use the Lusko icon"),
            ("KillProcessFeatureStrings.adminPromptFormat", FeatureStrings.killProcess(.enUS).adminPromptFormat, "Lusko needs administrator access to end “%@”."),
            ("MouseButtonFeatureStrings.captureBlind", FeatureStrings.mouseButtons(.enUS).captureBlind, "Lusko cannot watch the mouse right now."),
            ("NotchAgentStrings.claudeLimitsPrivacy", FeatureStrings.notchAgents(.enUS).claudeLimitsPrivacy, "Claude Code checks your account’s limits, including use on other machines, with its own sign-in, which Lusko never reads. No prompt is sent. When it cannot check, the percentages the Claude app saves on this Mac are used."),
            ("NotchAgentStrings.resetsHelp", FeatureStrings.notchAgents(.enUS).resetsHelp, "A reset renews the Codex session and weekly limits at once. Codex checks your resets with its own sign-in, which Lusko never reads."),
            ("PermissionGuideStrings.stepToggle", FeatureStrings.permissionGuide(.enUS).stepToggle, "Turn Lusko on in that list."),
            ("PermissionGuideStrings.overridePick", FeatureStrings.permissionGuide(.enUS).overridePick, "Pick Lusko."),
            ("RadialMenuFeatureStrings.kindTool", FeatureStrings.radialMenu(.enUS).kindTool, "Lusko tool"),
            ("RadialMenuFeatureStrings.buttonTestSeen", FeatureStrings.radialMenu(.enUS).buttonTestSeen, "Lusko sees this button"),
            ("RadialMenuFeatureStrings.buttonTestBlind", FeatureStrings.radialMenu(.enUS).buttonTestBlind, "Lusko cannot watch the mouse right now"),
            ("RecorderShareStrings.privacyData", FeatureStrings.recorderShare(.enUS).privacyData, "Lusko sends only the final video created from this recording, including the audio you kept, and the expiration you choose. It does not send your name, account or device identifier."),
            ("ScreenshotFeatureStrings.sharePrivacyData", FeatureStrings.screenshot(.enUS).sharePrivacyData, "Lusko sends only the rendered image and the expiration you choose. It does not send your name, account, device identifier or MAC address. On this Mac, it keeps only the link, expiration and private deletion token while the link is active."),
            ("ScreenshotFeatureStrings.hideVorssaintWindowsToggle", FeatureStrings.screenshot(.enUS).hideVorssaintWindowsToggle, "Hide Lusko windows"),
            ("SuperKeyStrings.keyboardTapRefused", FeatureStrings.superKey(.enUS).keyboardTapRefused, "macOS reports Accessibility as allowed for Lusko but still refused the keyboard tap, which can happen after an update. In System Settings › Privacy & Security › Accessibility, remove Lusko with the minus button, add it again, then quit and reopen Lusko."),
            ("SuperKeyStrings.keyboardTapNeedsInputMonitoring", FeatureStrings.superKey(.enUS).keyboardTapNeedsInputMonitoring, "macOS would not let Lusko watch the keyboard because Input Monitoring is not allowed for it. Turn Lusko on in System Settings › Privacy & Security › Input Monitoring, then quit and reopen Lusko."),
            ("NotchEditorStrings.appPanelHint", FeatureStrings.notchEditor(.enUS).appPanelHint, "Choose where clicking the Lusko menu bar icon opens the app panel, on any display."),
            ("WallpaperFeatureStrings.addImagePrompt", FeatureStrings.wallpaper(.enUS).addImagePrompt, "Choose images to keep in Lusko’s wallpaper list"),
            ("WallpaperFeatureStrings.addFolderPrompt", FeatureStrings.wallpaper(.enUS).addFolderPrompt, "Choose a folder of images to keep in Lusko’s wallpaper list"),
            ("WhatsAppDownloadStrings.accessDenied", WhatsAppDownloadStrings.localized(.enUS).accessDenied, "Lusko cannot access Downloads. Allow it in Files & Folders."),
            ("WhatsAppDownloadStrings.localNote", WhatsAppDownloadStrings.localized(.enUS).localNote, "Only local file metadata is inspected. Lusko never reads chats or file contents."),
            ("WhatsAppOrganizerStrings.enabledCaption", WhatsAppOrganizerStrings.localized(.enUS).enabledCaption, "WhatsApp may download a moved file again. Lusko cannot prevent the network download, but it can detect and discard an identical extra copy."),
        ]
        suite.expect(expected.count == 36, "English feature expectations: \(expected.count)")
        for (key, actual, want) in expected {
            suite.expect(actual == want, "\(key): \(actual)")
        }
    }

    /// The languages that inflect the name.
    private static func grammar(_ suite: TestSuite) {
        let ko = LuskoBranding.rebrand(Strings.localized(.ko), language: .ko)
        suite.expect(ko.obStepWelcomeTitle.hasPrefix("Lusko에 "), "ko.obStepWelcomeTitle: \(ko.obStepWelcomeTitle)")
        let de = LuskoBranding.rebrand(Strings.localized(.de), language: .de)
        suite.expect(de.settingsTitle == "Lusko-Einstellungen", "de.settingsTitle: \(de.settingsTitle)")
        let pt = LuskoBranding.rebrand(Strings.localized(.ptBR), language: .ptBR)
        suite.expect(pt.obStepWelcomeTitle.contains("Lusko") && pt.menuQuit == "Sair do Lusko",
                     "ptBR: \(pt.obStepWelcomeTitle) / \(pt.menuQuit)")

        // The rules only fire on the forms they name.
        suite.expect(LuskoBranding.rewrite("vo Vorssainte", language: .enUS) == "vo Luskoe",
                     "a grammar rule leaked into another language")
        suite.expect(LuskoBranding.rewrite("Hide Others", language: .de) == "Hide Others", "text without the name changed")
    }

    /// Every language, every String field of the catalog and of every hooked
    /// feature table: nothing names Vorssaint except `upstreamProjectFields`,
    /// and nothing the plain swap could have produced badly survives.
    private static func everyLanguageCensus(_ suite: TestSuite) {
        let languages = AppLanguage.allCases
        suite.expect(languages.count == 13, "AppLanguage.allCases has \(languages.count) entries")
        var checked = 0
        var rebranded = 0
        for language in languages {
            var tables: [(String, Any)] = [("Strings", LuskoBranding.apply(Strings.localized(language), language: language))]
            tables += featureTables(language)
            for (type, value) in tables {
                for child in Mirror(reflecting: value).children {
                    guard let label = child.label, let text = child.value as? String else { continue }
                    checked += 1
                    let field = "\(type).\(label)"
                    if upstreamProjectFields.contains(field) { continue }
                    suite.expect(!text.contains("Vorssaint"), "\(language.rawValue).\(field) still says Vorssaint: \(text)")
                    if text.contains("Lusko") { rebranded += 1 }
                    suite.expect(!text.contains("Mixere") && !text.contains("vo Lusko") && !text.contains("Lusko’t"),
                                 "\(language.rawValue).\(field) has an ungrammatical form: \(text)")
                }
            }
        }
        // Guards against a census that silently reflected nothing.
        suite.expect(checked > 15 * 1_000, "census read only \(checked) fields")
        suite.expect(rebranded >= 15 * 45, "census found only \(rebranded) rebranded fields")
    }

    /// The hooked accessors, one value each. A new table that names the app
    /// needs its hook and a line here.
    static func featureTables(_ l: AppLanguage) -> [(String, Any)] {
        [
            ("BackupFeatureStrings", FeatureStrings.backup(l)),
            ("BluetoothSleepStrings", FeatureStrings.bluetoothSleep(l)),
            ("CameraPreviewFeatureStrings", FeatureStrings.cameraPreview(l)),
            ("CommandBarFeatureStrings", FeatureStrings.commandBar(l)),
            ("FanControlFeatureStrings", FeatureStrings.fanControl(l)),
            ("WindowLayoutFeatureStrings", FeatureStrings.windowLayout(l)),
            ("MonitorAlertFeatureStrings", FeatureStrings.monitorAlerts(l)),
            ("GeneralSettingsStrings", FeatureStrings.generalSettings(l)),
            ("KillProcessFeatureStrings", FeatureStrings.killProcess(l)),
            ("MouseButtonFeatureStrings", FeatureStrings.mouseButtons(l)),
            ("NotchAgentStrings", FeatureStrings.notchAgents(l)),
            ("NotchEditorStrings", FeatureStrings.notchEditor(l)),
            ("PermissionGuideStrings", FeatureStrings.permissionGuide(l)),
            ("RadialMenuFeatureStrings", FeatureStrings.radialMenu(l)),
            ("RecorderShareStrings", FeatureStrings.recorderShare(l)),
            ("ScreenshotFeatureStrings", FeatureStrings.screenshot(l)),
            ("SuperKeyStrings", FeatureStrings.superKey(l)),
            ("WallpaperFeatureStrings", FeatureStrings.wallpaper(l)),
            ("WhatsAppDownloadStrings", FeatureStrings.whatsAppDownloads(l)),
            ("WhatsAppOrganizerStrings", WhatsAppOrganizerStrings.localized(l)),
            ("FeedbackStrings", FeatureStrings.feedback(l)),
        ]
    }

    /// The write is in place by byte offset, so prove it hit only its targets:
    /// the field stored right after `menuHide`, unlisted fields that do name
    /// Vorssaint, and upstream's own values all come through unchanged.
    private static func neighboursUntouched(_ suite: TestSuite) {
        let s = LuskoBranding.rebrand(Strings.localized(.enUS), language: .enUS)
        suite.expect(s.menuHideOthers == "Hide Others", "menuHideOthers: \(s.menuHideOthers)")
        suite.expect(s.donateHeading == "Help Vorssaint keep growing", "donateHeading: \(s.donateHeading)")
        suite.expect(s.updateNotifyTitle == "Vorssaint update", "updateNotifyTitle: \(s.updateNotifyTitle)")
        suite.expect(s.aboutDescription.hasPrefix("A utility hub for your Mac."),
                     "aboutDescription: \(s.aboutDescription)")
        suite.expect(Strings.localized(.enUS).menuQuit == "Quit Vorssaint",
                     "the upstream catalog itself was mutated: \(Strings.localized(.enUS).menuQuit)")
        suite.expect(FeatureStrings.feedback(.enUS).sectionCaption.contains("maintains Vorssaint"),
                     "feedback caption: \(FeatureStrings.feedback(.enUS).sectionCaption)")
        suite.expect(FeatureStrings.unbrandedBackup(.enUS).invalidFile == "This file is not a valid Vorssaint backup.",
                     "the upstream backup table was mutated: \(FeatureStrings.unbrandedBackup(.enUS).invalidFile)")
        let general = FeatureStrings.generalSettings(.enUS)
        let upstreamGeneral = FeatureStrings.unbrandedGeneralSettings(.enUS)
        for child in Mirror(reflecting: general).children {
            guard let label = child.label, let text = child.value as? String,
                  let original = Mirror(reflecting: upstreamGeneral).children
                      .first(where: { $0.label == label })?.value as? String else { continue }
            if !original.contains("Vorssaint") {
                suite.expect(text == original, "GeneralSettingsStrings.\(label) changed without naming the app: \(text)")
            }
        }
    }

    /// `L10n.s` and each table accessor are the reads every view makes; losing
    /// a LUSKO: line in a rebase would silently bring "Quit Vorssaint" back.
    private static func liveAccessorIsHooked(_ suite: TestSuite) {
        let live = L10n.shared.s
        suite.expect(!live.menuQuit.contains("Vorssaint") && live.menuQuit.contains("Lusko"),
                     "L10n.shared.s is not branded: \(live.menuQuit)")
        suite.expect(L10n.shared.s.settingsTitle == live.settingsTitle, "cached value differs between reads")
        suite.expect(FeatureStrings.radialMenu(.enUS).kindTool == FeatureStrings.radialMenu(.enUS).kindTool,
                     "cached feature value differs between reads")
    }
}
