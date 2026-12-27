// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

// The runner lists every independently selectable suite. A filtered run says
// exactly which suites ran; an unknown or empty selection is an error.
@main
struct MetricsTests {
    static func main() {
        // LUSKO: the Filer picture-reading child is this same binary started with a flag (FilerOCRHelper.swift): answer frames, run no tests.
        if CommandLine.arguments.contains(FilerOCRHelper.flag) { FilerOCRHelperLoop.runAndExit() }
        let suite = TestSuite()
        let groups: [(String, () -> Void)] = [
            ("harness", {
                TestHarnessTests.run(suite)
                PreferenceNamespaceTests.run(suite)
            }),
            ("metrics", {
                MetricsFeatureTests.run(suite)
                MenuBarBatteryWarningTests.run(suite)
                MenuBarIndicatorTests.run(suite)
                ProcessNameContract.run(suite)
                SystemMonitorCPUTests.run(suite)
                SystemMonitorPlanTests.run(suite)
                SystemSectionBreakdownTests.run(suite)
            }),
            ("clipboard", {
                ClipboardFeatureTests.run(suite)
                PastePlainTests.run(suite)
            }),
            ("pointer-input", {
                PointerOnDisplayContract.run(suite)
                PointerInputFeatureTests.run(suite)
                MouseSpacesGestureTapTests.run(suite)
                SmoothScrollRoutingTests.run(suite)
                KeyboardDebounceTapTests.run(suite)
                PointerDisplayLookupContract.run(suite)
                SuperKeyTapContract.run(suite)
                PointerScreenContract.run(suite)
            }),
            ("scroll-modifier", { ScrollHorizontalModifierTests.run(suite) }),
            ("linear-scroll", { LinearScrollTapTests.run(suite) }),
            ("preferences", { PreferencesFeatureTests.run(suite) }),
            ("app-management", {
                AppManagementFeatureTests.run(suite)
                DiskImageHomebrewTests.run(suite)
            }),
            ("window-layout", { WindowLayoutFeatureTests.run(suite) }),
            ("media", { MediaFeatureTests.run(suite) }),
            ("mixer", {
                MixerRenderContinuityTests.run(suite)
                MixerNativeDragTests.run(suite)
                MixerOutputAdjustmentContract.run(suite)
                MixerHeadphonesDisconnectContract.run(suite)
                MixerLevelCompensationContract.run(suite)
                SoundOutputSwitchContract.run(suite)
                MixerUniversalRoutingContract.run(suite)
                AirPlayRingBufferContract.run(suite)
                AirPlayRouteContract.run(suite)
                AirPlayMixLimiterContract.run(suite)
                AirPlayStreamRegistryContract.run(suite)
                AirPlayFeedDriverContract.run(suite)
                AirPlayRateChangeContract.run(suite)
                AirPlayPrivateAPIContract.run(suite)
                AirPlayAvailabilityContract.run(suite)
                AirPlayConcurrentLanesContract.run(suite)
                AirPlayBacklogContract.run(suite)
                AirPlayIdleContract.run(suite)
                MixerInputVolumeContract.run(suite)
                MixerPercentKeyTests.run(suite)
                MixerFeatureTests.run(suite)
            }),
            ("audio-priority", { AudioPriorityTests.run(suite) }),
            ("shelf", { ShelfFeatureTests.run(suite) }),
            ("overlays", { OverlayPanelTests.run(suite) }),
            ("updates", {
                UpdateFeatureTests.run(suite)
                LaunchAtLoginSettingsTests.run(suite)
                PostUpdateStatusItemRecoveryTests.run(suite)
                UpdateAdminInstallContract.run(suite)
                UpdateHighlightsTests.run(suite)
                UpdateIntroFlowTests.run(suite)
                ReleaseDigestTests.run(suite)
            }),
            ("repository", { RepositoryFeatureTests.run(suite) }),
            ("screenshots", {
                ScreenshotCanvasSupportTests.run(suite)
                ScreenshotImageLayerTests.run(suite)
                ScreenshotCanvasModelTests.run(suite)
                ScreenTextCompletionTests.run(suite)
                ScreenshotOCRControlTests.run(suite)
                ScreenshotPreviewHoverTests.run(suite)
                ScreenshotWatermarkTests.run(suite)
                ScreenshotFeatureTests.run(suite)
                ScreenshotSpotlightEditingTests.run(suite)
                ScreenshotShareCompletionTests.run(suite)
                ScreenshotAutoShelfTests.run(suite)
                ScreenshotScrollingCaptureTests.run(suite)
                ScreenshotAttachedCaptureTests.run(suite)
                ScreenCaptureToolPickerTests.run(suite)
            }),
            ("recorder-text", { RecorderTextWrapTests.run(suite) }),  // Overlay text stays inside the frame; seconds, so it runs on its own too
            ("recorder-captions", { RecorderCaptionsTests.run(suite) }),  // Captions from speech: lines, trim and cuts, the exported file
            ("recorder-prompter", { RecorderPrompterTests.run(suite) }),  // LUSKO: the teleprompter and its absence from recordings
            ("recorder-color", { RecorderColorTests.run(suite) }),  // Colour sliders and Improve: the saved frame against the preview
            ("recorder-sound", { RecorderSoundTests.run(suite) }),  // Music, voice-over, fades, volume to 200%: real exports, measured
            ("recorder-retake", { RecorderRetakeTests.run(suite) }),  // Fix That Line: a sentence said again, measured in saved files
            ("recorder-opened", { RecorderOpenedFileTests.run(suite) }),  // A video opened with Edit File: the copy's name, undo, the part to cut out
            ("recorder-kept", { RecorderKeptEditTests.run(suite) }),  // LUSKO: videos kept after the editor closed: the choice, reopening, expiry, size limit
            ("recorder-saves", { RecorderSaveTests.run(suite) }),  // Muted exports and quitting during a save: real exports, seconds
            ("recorder", {
                RecorderGIFWriterTests.run(suite)
                RecorderFeatureTests.run(suite)
                RecorderZoomAimingTests.run(suite)
                RecorderExportSpeedTests.run(suite)
                RecorderExportRenderingTests.run(suite)
            }),
            ("recorder-timemap", { RecorderTimeMapTests.run(suite) }),  // Parts in any order and speed: the clock and real files
            ("recorder-reel", { RecorderReelTests.run(suite) }),  // LUSKO: added clips, dissolves, title cards: real exports
            ("recorder-video", { RecorderVideoEditTests.run(suite) }),  // Edit file's video tools: real clips, real exports, ~15 min
            ("command-bar", {
                CommandBarFeatureTests.run(suite)
                CommandBarSelectionTests.run(suite)
                LuskoBarInsideSearchTests.run(suite)  // LUSKO
            }),
            ("transient-paste", {
                TransientPasteTests.run(suite)
                LuskoPasteFitTests.run(suite)  // LUSKO
            }),
            ("notch-music", { NotchMusicExtrasTests.run(suite) }),
            ("notch", {
                NotchTests.run(suite)
                NotchCompactTests.run(suite)
                NotchCapsuleTests.run(suite)
                PlainTextLineMoverTests.run(suite)
                NotchVolumeKeyTests.run(suite)
                NotchSettingsTabRowTests.run(suite)
                NotchPresentationProbeArgumentTests.run(suite)
            }),
            ("switcher-model", { SwitcherModelFeatureTests.run(suite) }),
            ("agents", { NotchAgentTests.run(suite) }),
            ("features", {
                FeatureCatalogTests.run(suite)
                MenuPanelSectionGateContract.run(suite)
            }),
            ("utilities", {
                UtilitiesFeatureTests.run(suite)
                TextSnippetExpansionTests.run(suite)
                QuickTogglesAlertTests.run(suite)
                QuickTogglesQuitAllTests.run(suite)
                QuitAppsRuntimeTests.run(suite)
                PortManagerRefreshTests.run(suite)
            }),
            ("settings", {
                SettingsFeatureTests.run(suite)
                SettingsWindowTests.run { suite.expect($0, $1) }
                NotchSettingsChoiceTests.run(suite)
                MonitorTokenTests.run(suite)
            }),
            ("display-restoration", {
                DisplayRestorationTests.run(suite)
                BrightnessStepTests.run(suite)
                BrightnessKeyRoutingTests.run(suite)
            }),
            ("software-dimming", { SoftwareDimmingRouteTests.run { suite.expect($0, $1) } }),
            ("brightness-hang", { BrightnessHangTests.run { suite.expect($0, $1) } }),  // LUSKO: a monitor that never answers DDC
            ("capture", { ScreenshotSelectionRefreshContract.run(suite) }),
            ("keyboard", {
                KeyboardFeatureTests.run(suite)
                AssistiveKeyboardTests.run(suite)
                ScreenshotToolShortcutTests.run(suite)
                SystemShortcutTakeoverTests.run(suite)
            }),
            ("storage", {
                RecentCaptureStoreTests.run(suite)
                RecorderPresetImageStoreTests.run(suite)
                StorageFeatureTests.run(suite)
                ScratchpadStoreContractTests.run(suite)
            }),
            ("quit-protection", {
                QuitProtectionHUD.progressChecks(suite)
                QuitProtectionRoutingContract.QuitProtectionService.routingChecks(suite)
            }),
            ("scratchpad", { ScratchpadMarkTests.run { suite.expect($0, $1) } }),
            ("scratchpad-rich", { ScratchpadRichTextTests.run(suite) }),  // LUSKO: scratchpad rich text model, `--test-suite=scratchpad-rich`
            ("scratchpad-rich-editor", { RichTextEditorTests.run { suite.expect($0, $1) } }),
            ("scratchpad-rich-support", { ScratchpadRichSupportTests.run { suite.expect($0, $1) } }),  // LUSKO: rich editor rules, `--test-suite=scratchpad-rich-support`
            ("scratchpad-rich-strings", { ScratchpadRichStringsTests.run { suite.expect($0, $1) } }),  // LUSKO: rich-text translations
            ("recording", {
                RecorderPreparationTests.run(suite)
                RecorderSampleTimingTests.run(suite)
                RecorderWriterTests.run(suite)
                RecorderExportChipTests.run { suite.expect($0, $1) }
            }),
            ("network", {
                NetworkFeatureTests.run(suite)
                SpeedTestTests.run(suite)
                NetworkAddressTests.run { suite.expect($0, $1) }
            }),
            ("app-updates", {
                AppUpdateHandoffTests.run(suite)
                AppUpdatesContract.run(suite)
                AppUpdateRulesContract.run(suite)
            }),
            ("localization", {
                LocalizationTests.run(suite)
                LocalizationFeatureContractTests.run(suite)
            }),
            ("cleaner", {
                CleanerEligibilityTests.run(suite)
                CleanerLastRunContract.run(suite)
                CleanerScanFlowTests.run(suite)
            }),
            ("uninstaller", {
                UninstallerFlowTests.run(suite)
                UninstallerCommandBarCleanupTests.run(suite)
                SelfUninstallContract.run(suite)
                LuskoUninstallSweepTests.run(suite)  // LUSKO: nothing private is left
            }),
            ("force-quit", { ProcessForceQuitTests.run(suite) }),
            ("launcher", { QuickLauncherContract.run(suite) }),
            ("dock-autohide", {
                DockPreviewPositionTests.run(suite)
                DockPreviewScrollTests.run(suite)
                DockAutohideHoldTests.run(suite)
                DockPreviewFrameRestorationTests.run(suite)
            }),
            ("spaces-order", { SpacesOrderTests.run(suite) }),
            ("switcher", {
                SwitcherScrollContract.run(suite)
                SwitcherActivationTests.run(suite)
                WindowServerCaptureContract.run(suite)
            }),
            ("keep-awake", {
                KeepAwakeCatalogContract.run(suite)
                MenuPanelToggleLabelContract.run(suite)
                KeepAwakeLidSleepTests.run { suite.expect($0, $1) }
                KeepAwakeTimerHandoffTests.run { suite.expect($0, $1) }
            }),
            ("external-quit", { ExternalQuitContract.run(suite) }),  // LUSKO: sheets must not cancel an outside quit
            ("wallpaper", { WallpaperContract.run(suite) }),
            ("emoji", { CommandBarEmojiContract.run(suite) }),
            // LUSKO: our suites, appended. `./build.sh --test-suite=lusko-adapter`
            // runs just these. NOT called "mixer" — upstream already has a
            // group of that name (their volume mixer), and the runner would
            // silently run both.
            ("lusko-adapter", {
                LuskoAdapterTests.run(suite)
                LuskoConfigTests.run(suite)
            }),
            // LUSKO: WP-C. Its own group so `--test-suite=lusko-webportal`
            // runs just the portal.
            ("lusko-webportal", { LuskoWebPortalTests.run(suite) }),
            // LUSKO: WP-D, its own group so `--test-suite=lusko-panel` runs
            // just the saved-layout contract.
            // LUSKO: pins the stored values of every persisted name containing "mixer" (the Lusko rename must not move them).
            ("persisted-names", { PersistedNamePinTests.run(suite) }),
            ("lusko-panel", { LuskoPanelTests.run(suite) }),
            // LUSKO: apps in the menu bar. `--test-suite=lusko-menubar-apps` runs just its pure core.
            ("lusko-menubar-apps", { LuskoMenuBarAppsTests.run(suite) }),
            // LUSKO: WP-F. `--test-suite=lusko-float` runs just Float.
            ("lusko-pad-color", { LuskoPadColorTests.run(suite) }),  // LUSKO: scratchpad colour presets, `--test-suite=lusko-pad-color`
            ("lusko-pad-window", { LuskoPadWindowTests.run(suite) }),  // LUSKO: scratchpad size and pin, `--test-suite=lusko-pad-window`
            ("lusko-pad-dock", { LuskoPadDockTests.run(suite) }),  // LUSKO: the docked scratchpad, `--test-suite=lusko-pad-dock`
            ("lusko-command-bar-size", { LuskoCommandBarSizeTests.run(suite) }),  // LUSKO: command bar size, `--test-suite=lusko-command-bar-size`
            ("lusko-apple-shortcuts", { LuskoAppleShortcutsTests.run(suite) }),  // LUSKO: `--test-suite=lusko-apple-shortcuts`
            ("lusko-themes", { LuskoThemesTests.run(suite) }),  // LUSKO: colour themes, `--test-suite=lusko-themes`
            ("lusko-float",{ LuskoFloatTests.run(suite) }),
            // LUSKO: WP-G. `--test-suite=lusko-capture-plus` runs just Capture+.
            ("lusko-capture-plus", { LuskoCapturePlusTests.run(suite) }),
            // LUSKO: report sender (report-intake phase 6). `--test-suite=lusko-report` runs just it.
            ("lusko-report", { LuskoReportTests.run(suite) }),
            // LUSKO: build 4353 evaluation fixes (shortcut defaults, setup completion). `--test-suite=lusko-shortcut-defaults`.
            ("lusko-shortcut-defaults", { LuskoShortcutDefaultsTests.run(suite) }),
            ("lusko-flash-shrink", { LuskoFlashShrinkTests.run(suite) }),  // LUSKO: I8.1, `--test-suite=lusko-flash-shrink` runs just the shrink core
            // LUSKO: WP-H. `--test-suite=lusko-cloud-mount` runs just Cloud Mount's pure core.
            ("lusko-cloud-mount", { LuskoCloudMountTests.run(suite) }),
            // LUSKO: WP-I. `--test-suite=lusko-flash` runs just Flash's pure core.
            ("lusko-flash", { LuskoFlashTests.run(suite) }),
            // LUSKO: WP-I. `--test-suite=lusko-downloader` runs just the Downloader engine and queue.
            ("lusko-downloader", { LuskoDLTests.run(suite) }),
            // LUSKO: WP-I D5. Real-network engine update; a one-line SKIP unless LUSKO_DL_LIVE_UPDATE=1
            // (Tests/LuskoDownloaderUpdaterLiveTests.sh sets it).
            ("lusko-downloader-live", { LuskoDLUpdaterLiveTests.run(suite) }),
            ("lusko-measure", { LuskoMeasureTests.run(suite) }),  // LUSKO: WP-J, `--test-suite=lusko-measure` runs just Measure's pure core
            ("lusko-rules", { LuskoRulesTests.run(suite) }),  // LUSKO: WP-M, `--test-suite=lusko-rules` runs just the folder-rules core
            ("lusko-ai-client", { LuskoAIClientTests.run(suite) }),  // LUSKO: WP-O, `--test-suite=lusko-ai-client` runs just the AI client (fake server, fake claude)
            ("lusko-writer-remote", { LuskoWriterRemoteTests.run(suite) }),  // LUSKO: PLAN-CENTRAL-AI-MODELS Track F, `--test-suite=lusko-writer-remote` runs Strike on a chosen server: routing, agreement, breaker, timeout, fallback
            ("lusko-ai-models", { LuskoAIModelsPageTests.run(suite) }),  // LUSKO: PLAN-CENTRAL-AI-MODELS Track B, `--test-suite=lusko-ai-models` runs Lusko settings › AI Models' rows, choices, agreements and what a relaunch reads
            ("lusko-extraction", { LuskoExtractionTests.run(suite) }),  // LUSKO: WP-O, `--test-suite=lusko-extraction` runs just on-device extraction (real PDFKit, Vision, ImageIO)
            ("lusko-organizer", { LuskoOrganizerTests.run(suite) }),  // LUSKO: WP-O, `--test-suite=lusko-organizer` runs just Organizer's pure core
            ("lusko-launch", { LuskoLaunchTests.run(suite) }),  // LUSKO: WP-L, `--test-suite=lusko-launch` runs just the open link, gate, router and launcher plan
            ("lusko-recovery", { LuskoRecoveryTests.run(suite) }),  // LUSKO: backup before update and go back, `--test-suite=lusko-recovery`
            ("lusko-update", { LuskoUpdateTests.run(suite) }),  // LUSKO: update check, `--test-suite=lusko-update` runs just its pure logic
            ("lusko-whats-new", { LuskoWhatsNewTests.run(suite) }),  // LUSKO: What's New, `--test-suite=lusko-whats-new` runs just its pure logic
            ("lusko-writer", { LuskoWriterTests.run(suite) }),  // LUSKO: WP-W, `--test-suite=lusko-writer` runs just Writer's pure core
            ("lusko-writer-window", { _ = LuskoWriterWindowTests.run(suite) }),  // LUSKO: WP-W, just the Strike window's cases (also run from lusko-writer)
            ("lusko-writer-today", { _ = LuskoWriterTodayTests.run(suite) }),  // LUSKO: app windows, just the Strike window's Today record (also run from lusko-writer)
            ("lusko-filer", { _ = LuskoFilerTests.run(suite) }),  // LUSKO: Filer rebuild Slice 1, `--test-suite=lusko-filer` runs just the Filer window's pure half
            ("lusko-player", { LuskoPlayerTests.run(suite) }),  // LUSKO: WP-P, `--test-suite=lusko-player` runs the audio player core, resolver (stub yt-dlp) and snapshot
            ("lusko-convert-pdf", { LuskoConvertPDFTests.run(suite) }),  // LUSKO: Converter PDF engine, `--test-suite=lusko-convert-pdf`
            ("lusko-renamer", { LuskoRenamerTests.run(suite) }),  // LUSKO: Renamer, `--test-suite=lusko-renamer` runs the rename rules, preview and the run on real temp folders
            ("lusko-disk-usage", { LuskoDiskUsageTests.run(suite) }),  // LUSKO: Disk Usage, `--test-suite=lusko-disk-usage` scans real temp trees and checks the model, chart geometry and the Trash guard
            ("lusko-processes", { LuskoProcessesTests.run(suite) }),  // LUSKO: Processes, `--test-suite=lusko-processes` runs the grouping, origin, parsers, ledger, kill plan and list model
            ("lusko-dictation", { _ = LuskoDictationTests.run(suite) }),  // LUSKO: Dictation, `--test-suite=lusko-dictation` runs the hold-to-dictate path, permissions, paste/copy modes, the AI tidy-up gate and the real speech engine
            ("lusko-askai", { LuskoAskAITests.run(suite) }),  // LUSKO: Ask AI about selected text, `--test-suite=lusko-askai` runs the agreement rule, refusals, Replace, cancel, the log and the German words
            ("lusko-share-shield", { LuskoShareShieldTests.run(suite) }),  // LUSKO: Share shield, `--test-suite=lusko-share-shield`
            ("lusko-jiggler", { LuskoJigglerTests.run(suite) }),  // LUSKO: Jiggler, `--test-suite=lusko-jiggler` runs the scheduling, preferences, migration and Command Bar rows
            ("lusko-desk-setups", { LuskoDeskSetupsTests.run(suite) }),  // LUSKO: Desk setups, matching, monitors, restore and the saved file
            ("lusko-now-playing", { LuskoNowPlayingTests.run(suite) }),  // LUSKO: Now Playing, `--test-suite=lusko-now-playing` runs what is sent to a player, the state, the menu bar item, covers and the German words
            ("lusko-meeting-notes", { LuskoMeetingTests.run(suite) }),  // LUSKO: Meeting Notes, `--test-suite=lusko-meeting-notes`
            ("lusko-share", { LuskoShareTests.run(suite) }),  // LUSKO: Share Files, `--test-suite=lusko-share` runs the ledger, the delete guard, link fallback and expiry
            ("lusko-share-integration", { LuskoShareIntegrationTests.run(suite) }),  // LUSKO: run through Tests/LuskoShareIntegration.sh; skipped without its servers
            ("lusko-convert", { LuskoConvertTests.run(suite) }),  // LUSKO: the Converter, `--test-suite=lusko-convert` converts real pictures, video and sound
            ("lusko-edit-file", {  // LUSKO: Edit File, `--test-suite=lusko-edit-file` runs opening, each edit, marks, crops, the copy and the untouched original
                LuskoEditFileTests.run(suite)
                LuskoEditFileMarkTests.run(suite)  // Drawing, text, things on top, and what is kept for later
                LuskoEditFileSliderTests.run(suite)  // Light, colour, filters, straightening
                LuskoEditFileBackgroundTests.run(suite)  // Backgrounds, the brush, and erasing before a slider moves
                LuskoEditFileBatchTests.run(suite)  // More file types, fitting a size, RAW, many pictures, several in one
            }),
            ("lusko-edit-file-retouch", { LuskoEditFileRetouchTests.run(suite) }),  // LUSKO: Edit File retouching, `--test-suite=lusko-edit-file-retouch` runs the brush mask, erase and red-eye
            ("lusko-otp", { LuskoOTPTests.run(suite) }),  // LUSKO: One-time codes Track A, `--test-suite=lusko-otp` runs the codes, base32, store shape, order, lock, session, pasteboard, backup and the clipboard-history rule
            ("lusko-otp-keychain-live", { LuskoOTPKeychainLiveTests.run(suite) }),  // LUSKO: One-time codes, opt-in real login-Keychain run; a SKIP line unless LUSKO_OTP_KEYCHAIN_LIVE=1 (WPO-OTP §10.2)
            ("lusko-otp-contract", { LuskoOTPContractTests.run(suite) }),  // LUSKO: One-time codes Track 0, `--test-suite=lusko-otp-contract` runs the contract, the lock backup exclusion and the lock read
            ("lusko-otp-ui", { LuskoOTPUITests.run(suite) }),  // LUSKO: One-time codes Track B, `--test-suite=lusko-otp-ui` runs the panel and Settings models through the shipped session adapter, the panel hold and the first-install icon
            ("lusko-otp-import", { LuskoOTPImportTests.run(suite) }),  // LUSKO: One-time codes Track C, `--test-suite=lusko-otp-import` runs the setup-link and migration parsers, the review step and the scan outcome
            ("lusko-clip", { LuskoClipStoreTests.run(suite) }),  // LUSKO: WP-Q, `--test-suite=lusko-clip` runs the Clipboard Organizer store, retention and search
            ("lusko-clip-classify", { LuskoClipClassifyTests.run(suite) }),  // LUSKO: WP-Q Q3, `--test-suite=lusko-clip-classify` runs the clipboard classifier and its corpus floor
            ("lusko-clip-browser", { LuskoClipBrowserTests.run(suite) }),  // LUSKO: WP-Q Q4, `--test-suite=lusko-clip-browser` runs the browser model, every chord, paging, and the collections write and retention timers
            ("lusko-clip-add", { LuskoClipAddTests.run(suite) }),  // LUSKO: WP-Q Q4, `--test-suite=lusko-clip-add` runs adding many items at once: drops, Add Items, the markers, the limit
            ("lusko-clip-mirror", { LuskoClipMirrorTests.run(suite) }),  // LUSKO: WP-Q Q2, `--test-suite=lusko-clip-mirror` runs the capture seam, import, bridge and route against the production capture code
            ("lusko-clip-rich", { LuskoClipRichTests.run(suite) }),  // LUSKO: WP-Q QR, `--test-suite=lusko-clip-rich` runs rich text: the guarded second read, the formatted paste, the preview rules
            ("lusko-clip-ai", { LuskoClipAITests.run(suite) }),  // LUSKO: WP-Q Q5, `--test-suite=lusko-clip-ai` runs the clipboard AI: the switches and consent, what may be sent, proposals, and the two rich-text settings
            ("lusko-clip-ai-strike", { LuskoClipAIStrikeTests.run(suite) }),  // LUSKO: WP-Q Q5, `--test-suite=lusko-clip-ai-strike` runs Strike's on-device model as the one extra clipboard AI provider
            // LUSKO: IA restructure T0 pre-registers one suite per track; each track fills in only its own file.
            ("lusko-settings-bundle", { LuskoSettingsBundleTests.run(suite) }),  // LUSKO: settings export/import extras, --test-suite=lusko-settings-bundle runs the round trip, rejection and secrets checks
            ("lusko-selfsupport", { LuskoSelfSupportTests.run(suite) }),  // LUSKO: failure reasons, app log, reset to a clean start
            ("lusko-backup", { LuskoBackupTests.run(suite) }),  // LUSKO: export-wipe-import-compare, the version 1 fixture, clipboard rules, nightly backup retention and schedule, --test-suite=lusko-backup
            ("lusko-nav-foundation", { LuskoNavFoundationTests.run(suite) }),  // LUSKO: IA T0, `--test-suite=lusko-nav-foundation` runs the catalog, placement, migration and backup keys
            ("lusko-nav", { LuskoNavTests.run(suite) }),  // LUSKO: IA track A, `--test-suite=lusko-nav`
            ("lusko-jotcalc", { LuskoJotCalcTests.run(suite) }),  // LUSKO: `--test-suite=lusko-jotcalc` runs JotCalc: bundled files, the live-rates rule, the sheet copy, backup and restore
            ("lusko-never-learn", { LuskoNeverLearnTests.run(suite); LuskoNeverLearnPixelTests.run(suite); LuskoNeverLearnSurfaceTests.run(suite); LuskoNeverLearnLeakTests.run(suite) }),  // LUSKO: `--test-suite=lusko-never-learn` runs the shared "never learn from" rule and its readers
            ("lusko-noticed", { LuskoNoticedTests.run(suite) }),  // LUSKO: `--test-suite=lusko-noticed` runs Lusko noticed: eligibility, lines, the hashed ledger, answers and limits
            ("lusko-time-zones", { LuskoTimeZonesTests.run(suite) }),  // LUSKO: `--test-suite=lusko-time-zones` runs Time Zones: city search, rows, clock changes, the typed time and the meeting finder
            ("lusko-l10n", { LuskoLocaleTests.run(suite) }),  // LUSKO: Astra kzdss, `--test-suite=lusko-l10n` runs Lusko's German: every string filled, names current, the live switch
            ("lusko-app-window", { LuskoAppWindowTests.run(suite) }),  // LUSKO: IA track B, `--test-suite=lusko-app-window`
            ("lusko-color-picker", { LuskoColorPickerTests.run(suite) }),
            ("lusko-monitor", { LuskoMonitorTests.run(suite) }),  // LUSKO: IA track C, `--test-suite=lusko-monitor`
            ("lusko-monitor-wall", { LuskoMonitorWallTests.run(suite) }),  // LUSKO: apps redesign, `--test-suite=lusko-monitor-wall` runs System Monitor's card wall and the dropdown's six cards
            ("lusko-net-analyzer", { LuskoNetAnalyzerTests.run(suite) }),  // LUSKO: `--test-suite=lusko-net-analyzer` runs the Network Analyzer: netstat and nettop parsing on real captures, rows, filters, the country table, the resolver's limits and the poll loop
            ("lusko-menu-icon", { LuskoMenuIconTests.run(suite) }),  // LUSKO: IA track D, `--test-suite=lusko-menu-icon`
            ("lusko-filer-ondevice", { LuskoFilerOnDeviceTests.run(suite) }),  // LUSKO: `--test-suite=lusko-filer-ondevice` runs Filer on Strike's on-device model: the option, its config and First Run, the fitting to a 4096-token window, and no pictures
            ("lusko-cleanup", { LuskoCleanupTests.run(suite) }),  // LUSKO: cleanup scan, `--test-suite=lusko-cleanup` runs the gate, walk, Trash pass and Undo on scratch folders
            ("lusko-trash-cleanup", { LuskoTrashCleanupTests.run(suite) }),  // LUSKO: Trash leftovers review, `--test-suite=lusko-trash-cleanup` runs the removal gate
            ("lusko-cleaner-engine", { LuskoCleanerEngineTests.run(suite) }),  // LUSKO: Cleaner engine and rules
            ("lusko-cleaner-finders", { LuskoCleanerFindersTests.run(suite) }),  // LUSKO: Cleaner finders, `--test-suite=lusko-cleaner-finders`
            ("lusko-cleaner", { LuskoCleanerContractTests.run(suite) }),  // LUSKO: Cleaner window, `--test-suite=lusko-cleaner`
            ("lusko-cleaner-window", { LuskoCleanerWindowTests.run(suite) }),  // LUSKO: `--test-suite=lusko-cleaner-window` runs what stands under the Cleaner window's screens
            ("lusko-cleaner-apps", { LuskoCleanerAppsTests.run(suite) }),  // LUSKO: `--test-suite=lusko-cleaner-apps` runs what stands under Uninstall, Startup and Disk Usage in Cleaner
        ]
        var selected = Set<String>()
        var listOnly = false
        for argument in CommandLine.arguments.dropFirst() {
            if argument == "--list" {
                listOnly = true
                continue
            }
            guard argument.hasPrefix("--suite="),
                  groups.contains(where: { $0.0 == String(argument.dropFirst(8)) }) else {
                fputs("Unknown test selection: \(argument)\n", stderr)
                exit(2)
            }
            selected.insert(String(argument.dropFirst(8)))
        }
        if listOnly {
            groups.forEach { print($0.0) }
            exit(0)
        }
        // notch-music is a focused subset already executed by notch. Running it
        // twice in an unfiltered pass also repeats stateful adapter fixtures.
        for (name, body) in groups where (selected.isEmpty && name != "notch-music") || selected.contains(name) {
            suite.run(name, body)
        }
        suite.finish()
    }
}
