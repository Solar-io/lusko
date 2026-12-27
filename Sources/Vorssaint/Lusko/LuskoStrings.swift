// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Every user-visible string Lusko adds, in one file of ours.
//
// WHY THIS FILE EXISTS AT ALL: upstream's 13 localisation files churn at about
// 14 commits per fortnight EACH (plan §2.4), which makes them the single worst
// place in the tree to put a line of ours. Their own contract test
// (`Tests/LocalizationFeatureContractTests.swift`) runs over
// `LocalizationTests.languages`, which is THEIR list, so English-only strings
// here do not have to satisfy the thirteen-language rule and do not break their
// suite.
//
// If Lusko is ever localised, this file grows a language switch. It still never
// becomes an edit to one of their 13 files.

import Foundation

enum LuskoStrings {
    // MARK: Config feature

    static let recentCapturesKeepHint = "Keeps your last screenshots and recordings so you can reopen them. Switching this off records nothing more, and asks what to do with the screenshots already kept."
    static let recentCapturesOffTitle = "Stop keeping recent captures?"
    static let recentCapturesOffBody = "Screenshots you have not saved exist only in this list. Keep them there, "
        + "or move them to the Trash. Either way, nothing new is added, and files you saved stay where they are."
    static let recentCapturesOffKeep = "Keep captures"
    static let recentCapturesOffTrash = "Move to Trash"
    static let recentCapturesTrashFailed = "Some captures could not be moved to the Trash, so they stay in the list."
    static let recentCapturesShortcutToggle = "Keyboard shortcut for recent captures"
    static let brewCheckFailed = "Could not check for updates. Refresh to try again."
    static let configTitle = "Lusko Config"
    static let configSummary =
        "The one file Lusko's own features are configured from. Readable, "
        + "diffable, and safe to edit by hand or by script while the app is running."

    static let configFileSection = "Configuration file"
    static let configRevealButton = "Reveal in Finder"
    static let configReloadButton = "Reload now"
    static let configValidateHint =
        "Run `Lusko.app/Contents/MacOS/Lusko --config-validate` to check the "
        + "file without launching the app. It exits 0 when the file is good and "
        + "1 when it is not."

    static let configProblemsSection = "Problems"
    static let configNoProblems = "No problems. The file was read and applied."
    static let configWriteBlocked =
        "Lusko is NOT writing this file. It could not read the file and could "
        + "not move it aside either, so writing anything would destroy it. Fix "
        + "the file, then press Reload."

    static let configWebAppsSection = "Web apps"
    static let configNoWebApps =
        "No web apps configured. Add a \"webApps\" array to the file."

    static let configStatusItemsSection = "Menu bar items these records ask for"
    static let configNoStatusItems = "None of the configured records asks for a menu bar item."

    static func configProblemCount(_ count: Int) -> String {
        count == 1 ? "1 problem" : "\(count) problems"
    }

    // MARK: Config panel section (WP-D)

    static let panelHealthy = "Configuration is good"
    static let panelWriteBlockedTitle = "Lusko is not writing this file"
    static let panelWatching = "Watching for edits. Changes apply without a relaunch."
    static let panelNotWatching = "Not watching. Install this feature in the Features hub."

    static func panelMoreProblems(_ count: Int) -> String {
        count == 1 ? "1 more in Settings" : "\(count) more in Settings"
    }

    // MARK: Command bar size (Command Bar page)

    static let commandBarWidth = "Width"
    static let commandBarHeight = "Height"
    static let commandBarSizeUnit = "pt"
    static let commandBarSizeReset = "Use 650 × 650"

    static func commandBarSizeCaption(minimum: CGSize) -> String {
        "Drag the bar's sides or bottom to resize it, and Lusko keeps the size. "
            + "The smallest is \(Int(minimum.width)) × \(Int(minimum.height))."
    }

    static func commandBarSizeFitted(_ size: CGSize) -> String {
        "This screen has room for \(Int(size.width)) × \(Int(size.height)), "
            + "so the bar opens at that size here."
    }

    // MARK: Colour themes (General page, Command Bar page)

    static let themeLightTitle = "Light theme"
    static let themeDarkTitle = "Dark theme"
    static let themeInUse = "In use"
    static let themeCaption = "Lusko shows the light theme while it is light and the dark theme while it is dark. "
        + "The command bar can be light or dark on its own, on the Command Bar page."
    static let commandBarAppearanceTitle = "Command bar appearance"
    static let commandBarAppearanceCaption = "Match app follows Lusko. Light and Dark keep the bar that way "
        + "and use the light or dark theme chosen on the General page."

    // MARK: Settings backup (Advanced page)

    static let backupLuskoNote =
        "The file also carries Lusko's own settings, Filer prompts, Strike profiles, the Lusko config file, "
        + "the scratchpad, clipboard text and clipboard collections (text only, not images or files), your JotCalc sheets, and meeting notes "
        + "and transcripts. "
        + "Not in the file: API keys and other secrets, one-time code accounts, models, screenshots, recordings, meeting "
        + "audio, Lusko noticed rules, the Player playlist, Filer's index, downloads, "
        + "shared links and cloud drive settings. The file is not encrypted, "
        + "so keep it somewhere private."
    static let backupLuskoImportNote =
        "Lusko's own settings and files in this backup replace the ones here. The files they replace "
        + "are copied to settings-import-backup in Lusko's support folder first. API keys and one-time code "
        + "accounts are not in the file: add them again afterwards. This Mac's clipboard images and files are kept. "
        + "JotCalc sheets are added to the ones here; where both have a sheet, the newer copy wins."

    // MARK: Nightly backup (Advanced page)

    static let nightlyTitle = "Nightly backup"
    static let nightlyDescription =
        "Once a day, while Lusko is running, a settings backup is written to the folder below. "
        + "If the Mac was asleep or Lusko was closed, it runs at the next launch. You own these files: "
        + "Lusko never uploads them."
    static let nightlyEnabledToggle = "Back up every night"
    static let nightlyFolderLabel = "Folder"
    static let nightlyChooseFolder = "Choose…"
    static let nightlyShowInFinder = "Show in Finder"
    static let nightlyRetentionLabel = "Keep"
    static func nightlyRetentionValue(_ count: Int) -> String { "\(count) backups" }
    static let nightlyLastBackupLabel = "Last backup"
    static let nightlyNever = "Never"
    static let nightlyBackUpNow = "Back up now"
    static let nightlyWorking = "Backing up…"
    static func nightlyFailed(_ reason: String) -> String { "The last backup failed. \(reason)" }
    static let nightlyCouldNotBuild = "Lusko could not build the backup file. Restart Lusko and try again; "
        + "if it still fails, check the app log below."

    // MARK: Self-support (failure advice, app log, reset)

    static let adviceDiskFull = "Free up space on that disk, or choose another one, then try again."
    static let adviceReadOnly = "That disk is read-only. Choose a folder on another disk."
    static let advicePermission =
        "Check that the disk is connected and that you have access, or choose another file or folder."
    static let adviceMissing = "Check that the folder exists and its disk is connected, then try again."
    static let adviceOther = "Try another folder. The app log in Settings > Advanced has the details."

    static func importUnreadable(_ reason: String) -> String { "Lusko could not read that file. \(reason)" }
    static let importNotABackup = "It may be another kind of file, or damaged. "
        + "Choose a file made with Export, or one from the backup folder."
    static let importNewerVersion =
        "That backup was made by a newer Lusko. Update Lusko, then import it again."
    static func restoreFailed(_ reason: String) -> String {
        "The restore failed and your settings were not changed. \(reason)"
    }

    static let uninstallConfirmBody = "Lusko moves itself and its data to the Trash: Scratchpad notes, clipboard history "
        + "and collections, snippets, recorded meetings and every other file it keeps. Its settings and permissions "
        + "are removed for good, with its logs, caches and the websites' stored sign-ins. What goes to the Trash "
        + "can still be read there until you empty it. Your nightly backup folder stays. To keep your setup, export your settings first "
        + "(meeting notes and transcripts are in that file, meeting audio is not)."
    static let uninstallExportFirst = "Export settings first…"
    static func uninstallSecretsBody(_ kinds: [LuskoSecretsUninstall.Kind]) -> String {
        let names = kinds.map { kind in
            switch kind {
            case .oneTimeCodes: return "• the secrets behind your one-time codes"
            case .aiKeys: return "• your AI provider keys"
            case .megaSignIn: return "• your MEGA sign-in"
            case .cloudMountKey: return "• the key to Cloud Mount’s saved settings"
            }
        }
        var body = "\n\nThese secrets are in your Mac’s Keychain and stay there unless you tick the box below:\n"
            + names.joined(separator: "\n")
            + "\nKept, they are there for a later install. Deleted, they cannot be recovered."
        if kinds.contains(.oneTimeCodes) {
            body += " Your one-time codes may be your only way into those accounts. To take them elsewhere, "
                + "export them first from the One-time codes settings."
        }
        return body
    }
    static let uninstallDeleteSecrets = "Also delete these Keychain secrets"
    static let uninstallSecretsNotDeleted = "The Keychain secrets could not all be deleted"
    static let uninstallSecretsNotDeletedBody = "Lusko will still be uninstalled. To find any that are left, "
        + "search Keychain Access for “cloud.noet”."

    static let commandBarShortcutOff = "is off"
    static let commandBarShortcutTurnOn = "Turn on"

    static let appUpdateDownloadPage = "Download page"

    static let logTitle = "App log"
    static let logDescription = "What Lusko has recorded, including why something failed. "
        + "It stays on this Mac until you copy or save it."
    static let logView = "View log…"
    static let logRefresh = "Refresh"
    static let logCopy = "Copy"
    static let logSave = "Save…"
    static let logClose = "Close"
    static let logSavedHeading = "--- Saved log ---"
    static let logSessionHeading = "--- System log since Lusko started ---"
    static let logEmpty = "(nothing yet)"

    static let resetTitle = "Reset"
    static let resetDescription = "Starts Lusko again as if newly installed. Use it when something is stuck "
        + "and restarting does not help, then import a backup to get your setup back."
    static let resetButton = "Reset Lusko…"
    static let resetConfirmTitle = "Reset Lusko to a clean start?"
    static let resetConfirmBody = "Your settings and Lusko's data are removed, and Lusko restarts. Its folders, "
        + "with your JotCalc sheets, go to the Trash, so models and other files can be recovered until you empty it. A backup does not "
        + "hold models, one-time code accounts, clipboard images or recordings. Without a backup, "
        + "your settings, scratchpad, clipboard text, collections and JotCalc sheets are lost too. Permissions, the login item, Keychain passwords and your backup folder stay. Afterwards, use Import in Settings > Advanced."
    static let resetBackUpFirst = "Back up, then reset…"
    static let resetWithoutBackup = "Reset without backup"
    static let resetNotRestarted = "Nothing was reset: Lusko did not restart. Let uploads or downloads finish, "
        + "then try again."
    static let resetDrivesMounted = "Disconnect your cloud drives in Cloud Mount first, then reset."
    static func resetNotDoneNoBackup(_ reason: String) -> String {
        "Nothing was reset: the backup failed. \(reason)"
    }

    // MARK: Go back after an update

    static func goBackButton(_ version: String, _ build: Int) -> String { "Go back to \(version) (build \(build))…" }
    static let goBackNotDone = "Lusko did not go back"
    static let goBackDrivesMounted = "Disconnect your cloud drives in Cloud Mount first, then go back."
    static let goBackWhere = "To return to the version you had before the last update, use Go back in Settings > About > Updates."
    static func updateAgainTitle(_ build: Int) -> String { "Update to build \(build) again?" }
    static let updateAgainBody = "You went back from this build."
}
