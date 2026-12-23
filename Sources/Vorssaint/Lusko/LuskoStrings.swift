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
        + "the scratchpad and clipboard text (not images or files) and your JotCalc sheets. API keys and other secrets are never saved: "
        + "enter them again after importing. One-time code accounts, models, screenshots, recordings, Filer's "
        + "index and downloads stay on this Mac."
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
    static let nightlyFailed = "The last backup failed. Check the folder, then try again."
    static let nightlyCouldNotBuild = "Lusko could not build the backup file."
}
