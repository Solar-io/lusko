// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Pins the stored VALUES of every persisted name that contains "mixer": defaults keys, raw values,
// sidecar JSON keys, legacy file suffixes. A source-wide rename rewrites identifiers, never these
// values. The expected strings are hardcoded on purpose: if one changes, existing users silently lose
// settings, annotations, backups or sidecars, so a failure here means the rename went too far. Do not
// "fix" a failure by editing an expected value.

import Foundation

enum PersistedNamePinTests {
    static func run(_ suite: TestSuite) {
        suite.run("PersistedNamePin.testStaticConstantsKeepTheirStoredValues") { constants(suite) }
        suite.run("PersistedNamePin.testRawValuesKeepTheirStoredValues") { rawValues(suite) }
        suite.run("PersistedNamePin.testBackupSidecarKeepsItsJSONKeys") { sidecarKeys(suite) }
        suite.run("PersistedNamePin.testLegacySidecarSuffixIsUnchanged") { legacySuffix(suite) }
    }

    /// (label, actual, expected). The label is only for the failure message.
    private static let pins: [(String, String, String)] = [
            // Core/Defaults.swift
            ("DefaultsKey.mixerCallAppVolumeEnabled", DefaultsKey.mixerCallAppVolumeEnabled, "mixerCallAppVolumeEnabled"),
            ("DefaultsKey.mixerUniversalOutputDevice", DefaultsKey.mixerUniversalOutputDevice, "mixerUniversalOutputDevice"),
            ("DefaultsKey.mixerShowFinder", DefaultsKey.mixerShowFinder, "mixerShowFinder"),
            ("DefaultsKey.mixerMenuBarApps", DefaultsKey.luskoMenuBarApps, "mixerMenuBarApps"),
            ("DefaultsKey.mixerMenuBarLaunchers", DefaultsKey.luskoMenuBarLaunchers, "mixerMenuBarLaunchers"),
            ("DefaultsKey.mixerLauncherApprovals", DefaultsKey.luskoLauncherApprovals, "mixerLauncherApprovals"),
            ("DefaultsKey.mixerScratchpadColor", DefaultsKey.luskoScratchpadColor, "mixerScratchpadColor"),
            ("DefaultsKey.mixerScratchpadTextFormat", DefaultsKey.luskoScratchpadTextFormat, "mixerScratchpadTextFormat"),
            ("DefaultsKey.mixerScratchpadStandalone", DefaultsKey.luskoScratchpadStandalone, "mixerScratchpadStandalone"),
            ("DefaultsKey.mixerScratchpadWidth", DefaultsKey.luskoScratchpadWidth, "mixerScratchpadWidth"),
            ("DefaultsKey.mixerScratchpadHeight", DefaultsKey.luskoScratchpadHeight, "mixerScratchpadHeight"),
            ("DefaultsKey.mixerAppArrangement", DefaultsKey.mixerAppArrangement, "mixerAppArrangement"),
            ("DefaultsKey.mixerHideInactiveApps", DefaultsKey.mixerHideInactiveApps, "mixerHideInactiveApps"),
            ("DefaultsKey.mixerHiddenApps", DefaultsKey.mixerHiddenApps, "mixerHiddenApps"),
            ("DefaultsKey.mixerLowerVolumeOnHeadphonesDisconnect", DefaultsKey.mixerLowerVolumeOnHeadphonesDisconnect, "mixerLowerVolumeOnHeadphonesDisconnect"),
            ("DefaultsKey.mixerHeadphonesDisconnectVolumePercent", DefaultsKey.mixerHeadphonesDisconnectVolumePercent, "mixerHeadphonesDisconnectVolumePercent"),
            ("DefaultsKey.mixerHeadphonesDisconnectSilenceAllowed", DefaultsKey.mixerHeadphonesDisconnectSilenceAllowed, "mixerHeadphonesDisconnectSilenceAllowed"),
            ("DefaultsKey.monitorShowMixer", DefaultsKey.monitorShowMixer, "monitorShowMixer"),
            ("DefaultsKey.mixerCommandBarWidth", DefaultsKey.luskoCommandBarWidth, "mixerCommandBarWidth"),
            ("DefaultsKey.mixerCommandBarHeight", DefaultsKey.luskoCommandBarHeight, "mixerCommandBarHeight"),
            // Lusko/Features/Backup/LuskoNightlyBackupSupport.swift
            ("MixerNightlyBackupDefaults.enabledKey", LuskoNightlyBackupDefaults.enabledKey, "mixer.backup.enabled"),
            ("MixerNightlyBackupDefaults.retentionKey", LuskoNightlyBackupDefaults.retentionKey, "mixer.backup.retention"),
            ("MixerNightlyBackupDefaults.folderKey", LuskoNightlyBackupDefaults.folderKey, "mixer.backup.folder"),
            ("MixerNightlyBackupDefaults.lastAttemptKey", LuskoNightlyBackupDefaults.lastAttemptKey, "mixer.backup.lastAttempt"),
            ("MixerNightlyBackupDefaults.lastSuccessKey", LuskoNightlyBackupDefaults.lastSuccessKey, "mixer.backup.lastSuccess"),
            ("MixerNightlyBackupDefaults.lastErrorKey", LuskoNightlyBackupDefaults.lastErrorKey, "mixer.backup.lastError"),
            // Lusko/Features/CameraMic/LuskoCameraMicConfig.swift
            ("MixerCameraMicKeys.prefix", LuskoCameraMicKeys.prefix, "mixer.cameraMic"),
            // Lusko/Features/CapturePlus/LuskoCaptureDefaults.swift
            ("MixerCaptureDefaults.windowHotkeyEnabledKey", LuskoCaptureDefaults.windowHotkeyEnabledKey, "mixer.capturePlus.windowHotkeyEnabled"),
            ("MixerCaptureDefaults.windowHotkeyShortcutKey", LuskoCaptureDefaults.windowHotkeyShortcutKey, "mixer.capturePlus.windowHotkey"),
            // Lusko/Features/CapturePlus/LuskoCaptureEditorLayout.swift
            ("MixerCaptureEditorLayout.panelShownKey", LuskoCaptureEditorLayout.panelShownKey, "mixerCaptureBackdropPanelShown"),
            // Lusko/Features/CapturePlus/LuskoCaptureFocus.swift
            ("MixerCaptureFocus.keepFocusedAppOpenKey", LuskoCaptureFocus.keepFocusedAppOpenKey, "mixer.capturePlus.keepFocusedAppOpen"),
            // Lusko/Features/CapturePlus/LuskoCapturePlusFeature.swift
            ("MixerCapturePlusKeys.prefix", LuskoCapturePlusKeys.prefix, "mixer.capturePlus"),
            // Lusko/Features/CapturePlus/LuskoCaptureTimer.swift
            ("MixerCaptureTimer.defaultsKey", LuskoCaptureTimer.defaultsKey, "mixer.capturePlus.timerDelay"),
            // Lusko/Features/CapturePlus/LuskoMegaSupport.swift
            ("MixerMegaAppData.prefix", LuskoMegaAppData.prefix, "mixer:"),
            // Lusko/Features/CapturePlus/LuskoRulerDefaults.swift
            ("MixerRulerDefaults.sensitivityKey", LuskoRulerDefaults.sensitivityKey, "mixer.capturePlus.rulerSensitivity"),
            ("MixerRulerDefaults.unitsKey", LuskoRulerDefaults.unitsKey, "mixer.capturePlus.rulerUnits"),
            ("MixerRulerDefaults.hotkeyEnabledKey", LuskoRulerDefaults.hotkeyEnabledKey, "mixer.capturePlus.rulerHotkeyEnabled"),
            ("MixerRulerDefaults.hotkeyShortcutKey", LuskoRulerDefaults.hotkeyShortcutKey, "mixer.capturePlus.rulerHotkey"),
            // Lusko/Features/ClipOrganizer/LuskoClipActivation.swift
            ("MixerClipActivation.enabledKey", LuskoClipActivation.enabledKey, "mixer.clip.doubleTap.enabled"),
            ("MixerClipActivation.modifierKey", LuskoClipActivation.modifierKey, "mixer.clip.doubleTap.modifier"),
            // Lusko/Features/ClipOrganizer/LuskoClipBridgeURLs.swift
            ("MixerClipExclusionDefaults.excludedURLsKey", LuskoClipExclusionDefaults.excludedURLsKey, "mixer.clip.excludedURLs"),
            // Lusko/Features/ClipOrganizer/LuskoClipBrowserModel.swift
            ("MixerClipBrowserModel.historyHiddenKey", LuskoClipBrowserModel.historyHiddenKey, "mixer.clip.historyHidden"),
            ("MixerClipBrowserModel.viewModesKey", LuskoClipBrowserModel.viewModesKey, "mixer.clip.viewModes"),
            ("MixerClipBrowserModel.pinsOpenKey", LuskoClipBrowserModel.pinsOpenKey, "mixer.clip.pinsOpen"),
            // Lusko/Features/ClipOrganizer/LuskoClipCodeThemes.swift
            ("MixerClipCodeOptions.themeKey", LuskoClipCodeOptions.themeKey, "mixer.clip.code.theme"),
            ("MixerClipCodeOptions.fontKey", LuskoClipCodeOptions.fontKey, "mixer.clip.code.font"),
            ("MixerClipCodeOptions.autoDetectKey", LuskoClipCodeOptions.autoDetectKey, "mixer.clip.code.autoDetect"),
            // Lusko/Features/ClipOrganizer/LuskoClipColorFormats.swift
            ("MixerClipColorFormats.key", LuskoClipColorFormats.key, "mixer.clip.colorFormats"),
            // Lusko/Features/ClipOrganizer/LuskoClipFeature.swift
            ("MixerClipDefaults.opensWithShortcutKey", LuskoClipDefaults.opensWithShortcutKey, "mixer.clip.opensWithShortcut"),
            ("MixerClipDefaults.historyLimitKey", LuskoClipDefaults.historyLimitKey, "mixer.clip.historyLimit"),
            ("MixerClipDefaults.maxImageBytesKey", LuskoClipDefaults.maxImageBytesKey, "mixer.clip.maxImageBytes"),
            ("MixerClipDefaults.keepRichTextKey", LuskoClipDefaults.keepRichTextKey, "mixer.clip.keepRichText"),
            ("MixerClipDefaults.cleanLinksKey", LuskoClipDefaults.cleanLinksKey, "mixer.clip.cleanLinks"),
            ("MixerClipDefaults.maxRichBytesKey", LuskoClipDefaults.maxRichBytesKey, "mixer.clip.maxRichBytes"),
            ("MixerClipDefaults.pendingClearBeforeKey", LuskoClipDefaults.pendingClearBeforeKey, "mixer.clip.pendingClearBefore"),
            ("MixerClipDefaults.keepOpenKey", LuskoClipDefaults.keepOpenKey, "mixer.clip.keepOpen"),
            ("MixerClipDefaults.pasteGapKey", LuskoClipDefaults.pasteGapKey, "mixer.clip.pasteGap"),
            // Lusko/Features/ClipOrganizer/LuskoClipPanelForm.swift
            ("MixerClipPanelFrames.key", LuskoClipPanelFrames.key, "mixer.clip.panelFrames"),
            // Lusko/Features/ClipOrganizer/LuskoClipSettingsTabs.swift
            ("MixerClipAppearance.viewLockKey", LuskoClipAppearance.viewLockKey, "mixer.clip.viewLock"),
            ("MixerClipAppearance.textScaleKey", LuskoClipAppearance.textScaleKey, "mixer.clip.textScale"),
            // Lusko/Features/Dictation/LuskoDictationDefaults.swift
            ("MixerDictationDefaults.hotkeyEnabledKey", LuskoDictationDefaults.hotkeyEnabledKey, "mixer.dictation.hotkeyEnabled"),
            ("MixerDictationDefaults.hotkeyShortcutKey", LuskoDictationDefaults.hotkeyShortcutKey, "mixer.dictation.hotkey"),
            ("MixerDictationDefaults.outputKey", LuskoDictationDefaults.outputKey, "mixer.dictation.output"),
            ("MixerDictationDefaults.cleanupKey", LuskoDictationDefaults.cleanupKey, "mixer.dictation.cleanup"),
            ("MixerDictationDefaults.inputDeviceKey", LuskoDictationDefaults.inputDeviceKey, "mixer.dictation.inputDevice"),
            ("MixerDictationDefaults.inputDeviceNameKey", LuskoDictationDefaults.inputDeviceNameKey, "mixer.dictation.inputDeviceName"),
            ("MixerDictationDefaults.wordsKey", LuskoDictationDefaults.wordsKey, "mixer.dictation.words"),
            ("MixerDictationDefaults.maxMinutesKey", LuskoDictationDefaults.maxMinutesKey, "mixer.dictation.maxMinutes"),
            // Lusko/Features/Downloader/LuskoDLUpdater.swift
            ("MixerDLEngineStore.markerName", LuskoDLEngineStore.markerName, ".mixer-selftest-ok"),
            // Lusko/Features/Filer/FilerDevFiles.swift
            ("FilerDevFiles.environmentKey", FilerDevFiles.environmentKey, "MIXER_FILER_DEV_FILES"),
            ("FilerDevFiles.folderEnvironmentKey", FilerDevFiles.folderEnvironmentKey, "MIXER_FILER_DEV_FOLDERS"),
            ("FilerDevSnapshot.environmentKey", FilerDevSnapshot.environmentKey, "MIXER_FILER_DEV_SNAPSHOT_DIR"),
            ("FilerDevTimingPath.environmentKey", FilerDevTimingPath.environmentKey, "MIXER_FILER_DEV_TIMING"),
            // Lusko/Features/Filer/FilerWindowRules.swift
            ("FilerWindowRules.frameName", FilerWindowRules.frameName, "MixerFilerWindow"),
            // Lusko/Features/Flash/LuskoFlashCoreProtocol.swift
            ("FlashProtocol.askpassPrompt", FlashProtocol.askpassPrompt, "MIXER_FLASH_ASKPASS"),
            // Lusko/Features/Flash/LuskoFlashSupport.swift
            ("FlashOptionsStore.trimKey", FlashOptionsStore.trimKey, "mixer.flash.trimPartitions"),
            ("FlashOptionsStore.decompressKey", FlashOptionsStore.decompressKey, "mixer.flash.decompressFirst"),
            ("FlashOptionsStore.notificationsKey", FlashOptionsStore.notificationsKey, "mixer.flash.notifications"),
            ("FlashOptionsStore.allowHTTPKey", FlashOptionsStore.allowHTTPKey, "mixer.flash.allowUnencryptedDownloads"),
            ("FlashOptionsStore.extraFreeKey", FlashOptionsStore.extraFreeKey, "mixer.flash.shrinkExtraFreeMiB"),
            ("FlashOptionsStore.keepRawKey", FlashOptionsStore.keepRawKey, "mixer.flash.keepUnshrunkImage"),
            // Lusko/Features/Float/Live/LuskoRaycastInstaller.swift
            ("MixerRaycastRunner.marker", LuskoRaycastRunner.marker, ".mixer-installed"),
            ("MixerRaycastRunner.hashFile", LuskoRaycastRunner.hashFile, ".mixer-source-hash"),
            // Lusko/Features/Float/LuskoFloatFeature.swift
            ("MixerFloatKeys.prefix", LuskoFloatKeys.prefix, "mixer.float"),
            // Lusko/Features/Jiggler/LuskoJigglerFeature.swift
            ("MixerJigglerDefaults.mouseEnabledKey", LuskoJigglerDefaults.mouseEnabledKey, "mixer.jiggler.mouse.enabled"),
            ("MixerJigglerDefaults.mouseIntervalKey", LuskoJigglerDefaults.mouseIntervalKey, "mixer.jiggler.mouse.intervalSeconds"),
            ("MixerJigglerDefaults.keyEnabledKey", LuskoJigglerDefaults.keyEnabledKey, "mixer.jiggler.key.enabled"),
            ("MixerJigglerDefaults.keyIntervalKey", LuskoJigglerDefaults.keyIntervalKey, "mixer.jiggler.key.intervalSeconds"),
            ("MixerJigglerDefaults.keyCodeKey", LuskoJigglerDefaults.keyCodeKey, "mixer.jiggler.key.code"),
            ("MixerJigglerDefaults.onlyWhileIdleKey", LuskoJigglerDefaults.onlyWhileIdleKey, "mixer.jiggler.onlyWhileIdle"),
            // Lusko/Features/Launch/LuskoLauncherCleanup.swift
            ("MixerLauncherMarker.plistKey", LuskoLauncherMarker.plistKey, "MixerLauncher"),
            ("MixerLauncherCleanup.doneKey", LuskoLauncherCleanup.doneKey, "mixer.launcherCleanup.done"),
            ("MixerLauncherCleanup.directoryKey", LuskoLauncherCleanup.directoryKey, "mixer.launchers.directory"),
            // Lusko/Features/Measure/LuskoMeasureDefaults.swift
            ("MixerMeasureDefaults.hotkeyEnabledKey", LuskoMeasureDefaults.hotkeyEnabledKey, "mixer.measure.hotkeyEnabled"),
            ("MixerMeasureDefaults.hotkeyShortcutKey", LuskoMeasureDefaults.hotkeyShortcutKey, "mixer.measure.hotkey"),
            ("MixerMeasureDefaults.unitsKey", LuskoMeasureDefaults.unitsKey, "mixer.measure.units"),
            ("MixerMeasureDefaults.sensitivityKey", LuskoMeasureDefaults.sensitivityKey, "mixer.measure.sensitivity"),
            ("MixerMeasureDefaults.lineColorKey", LuskoMeasureDefaults.lineColorKey, "mixer.measure.lineColor"),
            ("MixerMeasureDefaults.labelColorKey", LuskoMeasureDefaults.labelColorKey, "mixer.measure.labelColor"),
            ("MixerMeasureDefaults.showUnitsKey", LuskoMeasureDefaults.showUnitsKey, "mixer.measure.showUnits"),
            ("MixerMeasureDefaults.freezeKey", LuskoMeasureDefaults.freezeKey, "mixer.measure.freeze"),
            ("MixerMeasureDefaults.savePaddingKey", LuskoMeasureDefaults.savePaddingKey, "mixer.measure.savePadding"),
            ("MixerMeasureDefaults.saveOneXKey", LuskoMeasureDefaults.saveOneXKey, "mixer.measure.saveOneX"),
            ("MixerMeasureDefaults.backgroundKey", LuskoMeasureDefaults.backgroundKey, "mixer.measure.background"),
            ("MixerMeasureDefaults.restoreSessionKey", LuskoMeasureDefaults.restoreSessionKey, "mixer.measure.restoreSession"),
            // Lusko/Features/Nav/LuskoNavDefaults.swift
            ("MixerNavDefaults.menuItems", LuskoNavDefaults.menuItems, "mixer.menuItems"),
            ("MixerNavDefaults.menuPlacementVersion", LuskoNavDefaults.menuPlacementVersion, "mixer.menuPlacement.version"),
            ("MixerNavDefaults.favorites", LuskoNavDefaults.favorites, "mixer.nav.favorites"),
            ("MixerNavDefaults.lastItem", LuskoNavDefaults.lastItem, "mixer.nav.lastItem"),
            ("MixerNavDefaults.monitorTab", LuskoNavDefaults.monitorTab, "mixer.systemMonitor.tab"),
            ("MixerNavDefaults.monitorMenuTab", LuskoNavDefaults.monitorMenuTab, "mixer.systemMonitor.menuTab"),
            // Lusko/Features/OTP/LuskoOTPFeature.swift
            ("MixerOTPDefaults.requireUnlockKey", LuskoOTPDefaults.requireUnlockKey, "mixer.otp.requireUnlock"),
            ("MixerOTPDefaults.lockWindowKey", LuskoOTPDefaults.lockWindowKey, "mixer.otp.lockWindowMinutes"),
            ("MixerOTPDefaults.ownIconPlacedKey", LuskoOTPDefaults.ownIconPlacedKey, "mixer.otp.ownIconPlaced"),
            // Lusko/Features/Organizer/LuskoOrganizerFeature.swift
            ("MixerOrganizerDefaults.enabledKey", LuskoOrganizerDefaults.enabledKey, "mixer.organizer.enabled"),
            ("MixerOrganizerDefaults.notifyKey", LuskoOrganizerDefaults.notifyKey, "mixer.organizer.notify"),
            ("MixerOrganizerDefaults.menuBarOnlyKey", LuskoOrganizerDefaults.menuBarOnlyKey, "mixer.organizer.menuBarOnly"),
            ("MixerOrganizerDefaults.menuBarItemKey", LuskoOrganizerDefaults.menuBarItemKey, "mixer.organizer.menuBarItem"),
            ("MixerOrganizerDefaults.hotkeyEnabledKey", LuskoOrganizerDefaults.hotkeyEnabledKey, "mixer.organizer.hotkeyEnabled"),
            ("MixerOrganizerDefaults.hotkeyShortcutKey", LuskoOrganizerDefaults.hotkeyShortcutKey, "mixer.organizer.hotkey"),
            // Lusko/Features/Player/LuskoPlayerLayout.swift
            ("MixerPlayerLayoutDefaults.pillStyleKey", LuskoPlayerLayoutDefaults.pillStyleKey, "mixerPlayerPillStyle"),
            ("MixerPlayerLayoutDefaults.pillArtworkKey", LuskoPlayerLayoutDefaults.pillArtworkKey, "mixerPlayerPillArtwork"),
            ("MixerPlayerLayoutDefaults.panelArtworkKey", LuskoPlayerLayoutDefaults.panelArtworkKey, "mixerPlayerPanelArtwork"),
            ("MixerPlayerLayoutDefaults.showPlaylistKey", LuskoPlayerLayoutDefaults.showPlaylistKey, "mixerPlayerShowPlaylist"),
            ("MixerPlayerLayoutDefaults.panelLayoutKey", LuskoPlayerLayoutDefaults.panelLayoutKey, "mixerPlayerPanelLayout"),
            ("MixerPlayerLayoutDefaults.panelTabKey", LuskoPlayerLayoutDefaults.panelTabKey, "mixerPlayerPanelTab"),
            ("MixerPlayerLayoutDefaults.feedURLKey", LuskoPlayerLayoutDefaults.feedURLKey, "mixerPlayerFeedURL"),
            // Lusko/Features/Player/LuskoPlayerSources.swift
            ("MixerPlayerDefaults.pillEnabledKey", LuskoPlayerDefaults.pillEnabledKey, "mixerPlayerPillEnabled"),
            // Lusko/Features/Processes/LuskoProcessesFeature.swift
            ("MixerProcessesDefaults.refreshSecondsKey", LuskoProcessesDefaults.refreshSecondsKey, "mixer.processes.refreshSeconds"),
            ("MixerProcessesDefaults.expandMacOSKey", LuskoProcessesDefaults.expandMacOSKey, "mixer.processes.expandMacOS"),
            ("MixerProcessesDefaults.flatKey", LuskoProcessesDefaults.flatKey, "mixer.processes.flat"),
            // Lusko/Features/Processes/LuskoProcessesWindowRules.swift
            ("MixerProcessesWindowRules.frameName", LuskoProcessesWindowRules.frameName, "MixerProcessesWindow"),
            // Lusko/Features/Report/ReportSender.swift
            ("ReportConfig.endpointInfoPlistKey", ReportConfig.endpointInfoPlistKey, "MixerReportEndpoint"),
            ("ReportConfig.publicKeyInfoPlistKey", ReportConfig.publicKeyInfoPlistKey, "MixerReportPublicKey"),
            ("ReportConfig.keyIDInfoPlistKey", ReportConfig.keyIDInfoPlistKey, "MixerReportKeyID"),
            ("ReportConfig.signingKeyInfoPlistKey", ReportConfig.signingKeyInfoPlistKey, "MixerReportSigningKey"),
            ("ReportConfig.appName", ReportConfig.appName, "mixer"),
            // Lusko/Features/Rules/LuskoRulesFeature.swift
            ("MixerRulesDefaults.enabledKey", LuskoRulesDefaults.enabledKey, "mixer.rules.enabled"),
            ("MixerRulesDefaults.notifyKey", LuskoRulesDefaults.notifyKey, "mixer.rules.notify"),
            // Lusko/Features/WebPortal/LuskoWebSeed.swift
            ("MixerWebPortalKeys.prefix", LuskoWebPortalKeys.prefix, "mixer.webPortal"),
            // Lusko/Features/Writer/LuskoWriterExclusions.swift
            ("MixerWriterExclusions.dismissedKey", LuskoWriterExclusions.dismissedKey, "mixer.writer.exclusionSuggestions.dismissed"),
            // Lusko/Features/Writer/LuskoWriterFeature.swift
            ("MixerWriterDefaults.enabledKey", LuskoWriterDefaults.enabledKey, "mixer.writer.enabled"),
            ("MixerWriterDefaults.defaultModeKey", LuskoWriterDefaults.defaultModeKey, "mixer.writer.defaultMode"),
            ("MixerWriterDefaults.askKey", LuskoWriterDefaults.askKey, "mixer.writer.ask"),
            ("MixerWriterDefaults.t2EnabledKey", LuskoWriterDefaults.t2EnabledKey, "mixer.writer.t2Enabled"),
            ("MixerWriterDefaults.t3PauseKey", LuskoWriterDefaults.t3PauseKey, "mixer.writer.t3PauseSeconds"),
            ("MixerWriterDefaults.hotkeyKey", LuskoWriterDefaults.hotkeyKey, "mixer.writer.hotkey"),
            ("MixerWriterDefaults.dialectKey", LuskoWriterDefaults.dialectKey, "mixer.writer.dialect"),
            ("MixerWriterDefaults.hudKey", LuskoWriterDefaults.hudKey, "mixer.writer.hud"),
            ("MixerWriterDefaults.appRulesKey", LuskoWriterDefaults.appRulesKey, "mixer.writer.appRules"),
            ("MixerWriterDefaults.unloadAfterKey", LuskoWriterDefaults.unloadAfterKey, "mixer.writer.unloadAfterSeconds"),
            ("MixerWriterDefaults.modelIDKey", LuskoWriterDefaults.modelIDKey, "mixer.writer.modelID"),
            ("MixerWriterDefaults.lineKey", LuskoWriterDefaults.lineKey, "mixer.writer.line"),
            ("MixerWriterDefaults.commasKey", LuskoWriterDefaults.commasKey, "mixer.writer.commas"),
            ("MixerWriterDefaults.lineThicknessKey", LuskoWriterDefaults.lineThicknessKey, "mixer.writer.line.thickness"),
            ("MixerWriterDefaults.noteSecondsKey", LuskoWriterDefaults.noteSecondsKey, "mixer.writer.noteSeconds"),
            ("MixerWriterDefaults.lineSweepKey", LuskoWriterDefaults.lineSweepKey, "mixer.writer.line.sweep"),
            ("MixerWriterDefaults.lineHoldKey", LuskoWriterDefaults.lineHoldKey, "mixer.writer.line.hold"),
            ("MixerWriterDefaults.lineFadeKey", LuskoWriterDefaults.lineFadeKey, "mixer.writer.line.fade"),
            ("MixerWriterDefaults.lineEaseOutKey", LuskoWriterDefaults.lineEaseOutKey, "mixer.writer.line.easeOut"),
            ("MixerWriterDefaults.lineOpacityLightKey", LuskoWriterDefaults.lineOpacityLightKey, "mixer.writer.line.opacityLight"),
            ("MixerWriterDefaults.lineOpacityDarkKey", LuskoWriterDefaults.lineOpacityDarkKey, "mixer.writer.line.opacityDark"),
            ("MixerWriterDefaults.rewriteAutoKey", LuskoWriterDefaults.rewriteAutoKey, "mixer.writer.rewrite.auto"),
            ("MixerWriterDefaults.rewriteIdleKey", LuskoWriterDefaults.rewriteIdleKey, "mixer.writer.rewrite.idleSeconds"),
            ("MixerWriterDefaults.doubleTapWindowKey", LuskoWriterDefaults.doubleTapWindowKey, "mixer.writer.doubleTap.window"),
            ("MixerWriterDefaults.rewriteAutoApplyKey", LuskoWriterDefaults.rewriteAutoApplyKey, "mixer.writer.rewrite.autoApply"),
            ("MixerWriterDefaults.rewriteHotkeyKey", LuskoWriterDefaults.rewriteHotkeyKey, "mixer.writer.rewriteHotkey"),
            ("MixerWriterDefaults.toggleHotkeyKey", LuskoWriterDefaults.toggleHotkeyKey, "mixer.writer.toggleHotkey"),
            ("MixerWriterDefaults.acceptHotkeyKey", LuskoWriterDefaults.acceptHotkeyKey, "mixer.writer.acceptHotkey"),
            ("MixerWriterDefaults.rewritePreviewKey", LuskoWriterDefaults.rewritePreviewKey, "mixer.writer.rewrite.preview"),
            ("MixerWriterDefaults.automaticModeKey", LuskoWriterDefaults.automaticModeKey, "mixer.writer.automaticMode"),
            ("MixerWriterDefaults.reviewFallbackKey", LuskoWriterDefaults.reviewFallbackKey, "mixer.writer.review.fallbackRules"),
            ("MixerWriterDefaults.writeWhileTypingKey", LuskoWriterDefaults.writeWhileTypingKey, "mixer.writer.review.writeWhileTyping"),
            ("MixerWriterDefaults.axOptInKey", LuskoWriterDefaults.axOptInKey, "mixer.writer.axOptIn"),
            ("MixerWriterDefaults.chromiumWriteKey", LuskoWriterDefaults.chromiumWriteKey, "mixer.writer.chromiumWrite"),
            // Lusko/Features/Writer/LuskoWriterPage.swift
            ("MixerWriterWindowRules.frameName", LuskoWriterWindowRules.frameName, "MixerWriterWindow"),
            // Lusko/Features/Writer/LuskoWriterPause.swift
            ("MixerWriterPause.untilKey", LuskoWriterPause.untilKey, "mixer.writer.pausedUntil"),
            // Lusko/Features/Writer/LuskoWriterRules.swift
            ("MixerWriterRules.autoShareKey", LuskoWriterRules.autoShareKey, "mixer.writer.rules.autoSharePercent"),
            ("MixerWriterRules.promptKey", LuskoWriterRules.promptKey, "mixer.writer.rules.systemPrompt"),
            // Lusko/LuskoMigration.swift
            ("LuskoMigration.legacyPrefix", LuskoMigration.legacyPrefix, "cloud.noet.mixer"),
            // Lusko/LuskoPanelSections.swift
            ("MixerPanelSections.sectionIDPrefix", LuskoPanelSections.sectionIDPrefix, "mixer.panel/"),
            ("MixerPanelSections.unclaimedMarker", LuskoPanelSections.unclaimedMarker, "MIXER-UNCLAIMED-SECTION"),
            ("MixerPanelIntegrity.scope", LuskoPanelIntegrity.scope, "MixerPanelSections"),
            // Lusko/LuskoRegistry.swift
            ("MixerRegistry.unclaimedMarker", LuskoRegistry.unclaimedMarker, "MIXER-UNCLAIMED"),
            ("MixerRegistryIntegrity.scope", LuskoRegistryIntegrity.scope, "MixerRegistry"),
            // Lusko/LuskoSettingsBundle.swift
            ("MixerSettingsBundle.extrasVersionKey", LuskoSettingsBundle.extrasVersionKey, "mixerExtrasVersion"),
            ("MixerSettingsBundle.defaultsKey", LuskoSettingsBundle.defaultsKey, "mixerDefaults"),
            ("MixerSettingsBundle.filesKey", LuskoSettingsBundle.filesKey, "mixerFiles"),
            // Lusko/LuskoStatusItems.swift
            ("MixerStatusItemPlan.autosavePrefix", LuskoStatusItemPlan.autosavePrefix, "mixer.status"),
            // Lusko/LuskoUpdateSupport.swift
            ("MixerUpdateSupport.autoCheckKey", LuskoUpdateSupport.autoCheckKey, "mixer.update.autoCheck"),
            ("MixerUpdateSupport.lastCheckKey", LuskoUpdateSupport.lastCheckKey, "mixer.update.lastCheck"),
            ("MixerUpdateSupport.includePrereleasesKey", LuskoUpdateSupport.includePrereleasesKey, "mixer.update.includePrereleases"),
            // Lusko/LuskoWhatsNewSupport.swift
            ("MixerWhatsNewSupport.seenBuildKey", LuskoWhatsNewSupport.seenBuildKey, "mixer.whatsNew.seenBuild"),
    ]

    private static func constants(_ suite: TestSuite) {
        suite.expect(pins.count == 193, "pinned constant count changed: \(pins.count)")
        for (label, actual, expected) in pins {
            suite.expect(actual == expected, "\(label) is \"\(actual)\", stored data expects \"\(expected)\"")
        }
    }

    private static func rawValues(_ suite: TestSuite) {
        let raws: [(String, String, String)] = [
            ("AppFeature.mixer", AppFeature.mixer.rawValue, "mixer"),
            ("AppFeature.mixerConfig", AppFeature.luskoConfig.rawValue, "mixerConfig"),
            ("ScreenshotSupport.Tool.mixerSpotlight", ScreenshotSupport.Tool.luskoSpotlight.rawValue, "mixerSpotlight"),
            ("ScreenshotSupport.Tool.mixerMagnifier", ScreenshotSupport.Tool.luskoMagnifier.rawValue, "mixerMagnifier"),
            ("ScreenshotSupport.Tool.mixerCallout", ScreenshotSupport.Tool.luskoCallout.rawValue, "mixerCallout"),
            ("ScreenshotSupport.Tool.mixerCurve", ScreenshotSupport.Tool.luskoCurve.rawValue, "mixerCurve"),
            ("ScreenshotSupport.Tool.mixerShape", ScreenshotSupport.Tool.luskoShape.rawValue, "mixerShape"),
            ("ScreenshotSupport.Tool.mixerOverlay", ScreenshotSupport.Tool.luskoOverlay.rawValue, "mixerOverlay"),
            ("MixerMicPinEnforcer.mixer", LuskoMicPinEnforcer.mixer.rawValue, "mixer"),
        ]
        for (label, actual, expected) in raws {
            suite.expect(actual == expected, "\(label) raw value is \"\(actual)\", stored data expects \"\(expected)\"")
        }
        suite.expect(AppFeature(rawValue: "mixerConfig") == .luskoConfig, "stored feature id mixerConfig no longer decodes")
        suite.expect(ScreenshotSupport.Tool(rawValue: "mixerOverlay") == .luskoOverlay, "stored annotation tool mixerOverlay no longer decodes")
    }

    private static func sidecarKeys(_ suite: TestSuite) {
        let meta = BackupMeta(v: 1, imageSha256: "a", imageBytes: 1, artifactSha256: "b", format: "img.xz", shrunk: true,
                              sourceModel: "SD", sourceMediaBytes: 2, table: "mbr",
                              created: "2026-10-16T08:41:00Z", luskoVersion: "1.4.0", repaired: true)
        guard let data = try? JSONEncoder().encode(meta),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            suite.expect(false, "BackupMeta did not encode")
            return
        }
        let expected = ["artifactSha256", "created", "format", "imageBytes", "imageSha256", "mixerVersion", "repaired",
                        "shrunk", "sourceMediaBytes", "sourceModel", "table", "v"]
        suite.expect(object.keys.sorted() == expected, "BackupMeta JSON keys are \(object.keys.sorted())")
        // An old sidecar, written before any rename, still decodes.
        let old = Data("""
        {"v":1,"imageSha256":"a","imageBytes":1,"artifactSha256":"b","format":"img.xz","shrunk":false,
        "sourceModel":"SD","sourceMediaBytes":2,"table":"gpt","created":"2026-10-16T08:41:00Z","mixerVersion":"1.0.0"}
        """.utf8)
        let decoded = try? JSONDecoder().decode(BackupMeta.self, from: old)
        suite.expect(decoded?.luskoVersion == "1.0.0", "a stored sidecar's mixerVersion no longer decodes")
    }

    private static func legacySuffix(_ suite: TestSuite) {
        suite.expect(BackupSidecars.legacyMetaPath("/x/a.img") == "/x/a.img.mixer.json", "legacy sidecar suffix changed")
        suite.expect(BackupSidecars.metaPath("/x/a.img") == "/x/a.img.lusko.json", "current sidecar suffix changed")
    }
}
