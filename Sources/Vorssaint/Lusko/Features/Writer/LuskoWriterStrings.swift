// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-3 (docs/lusko/WPW-WRITER.md §8). Every user-visible string of the feature. English only, ours.
// The feature is called "Strike" everywhere a person can read it (it was renamed after the plan was
// written); the Swift types, the files and the settings page id (`writer`) keep the plan's names.
// A test pins that no string here says "Writer".

import Foundation

enum LuskoWriterStrings {
    static let title = "Strike"
    static let summary = "Fixes the end of your sentences and obvious spelling mistakes as you type, in any app, on this Mac. The language model runs on-device; the only network use is a one-time model download that you start."

    // Master + defaults
    static let masterToggle = "Turn Strike on"
    static let masterDetail = "Strike needs the Accessibility permission to see keys and fix text. Password fields are never touched."
    static let defaultModeHeader = "How Strike behaves"
    static let defaultModeLabel = "Default for apps not listed in Apps"
    static let modeHelpAutomatic = "Automatic fixes a sentence after a pause (see Pause length) and when you finish it."
    static let modeHelpSentenceEnd = "Sentence-end fixes a sentence's final mark and spelling only when you finish it."
    static let modeHelpManual = "Manual only acts when you press the shortcut."
    static let modeHelpOff = "Off leaves the app alone."

    // Modes
    static let modeAutomatic = "Automatic"
    static let modeSentenceEnd = "Sentence-end"
    static let modeManual = "Manual"
    /// The Today panel row Strike switched on its own.
    static let modeManualAuto = "Manual (auto)"
    static let modeOff = "Off"
    static let modeEndingOnly = "Ending only"

    // Sentence-end behaviour
    static let askHeader = "Before sending with Return"
    static let askLabel = "When Strike fixes a message"
    static let askAlways = "Always ask"
    static let askWhenWordsChange = "Ask when words change"
    static let askNever = "Never ask"
    static let askDetail = "Asking means Strike applies the fix and waits for a second Return before the message is sent, so a wrong guess is never sent."

    // Triggers
    static let triggersHeader = "Triggers"
    static let triggerT2 = "Fix a sentence when I type its end mark and a space"
    static let triggerT2Detail = "Looks at the sentence you just finished, for example turns \"is it done. \" into \"is it done? \"."
    static let triggerT3Label = "Pause length"
    static let writeWhileTypingToggle = "Fix while you keep typing"
    static let writeWhileTypingDetail = "Fixes a finished sentence even when you have started the next one. Your keys wait a moment for the fix, then go on. Off: Strike waits for a pause in your typing."
    static func triggerT3Value(_ seconds: Double) -> String { String(format: "%.1f s", locale: Locale.current, seconds) }
    static let triggerT3Detail = "Automatic only. After this long without typing, Strike fixes the sentence you are on, even if it is not finished. Sentence-end ignores this and acts only when you finish a sentence (its end mark and a space, or Return)."

    // Manual hotkey
    static let hotkeyHeader = "Manual shortcut"
    static let hotkeyDetail = "Fixes the selected text, or the whole field when nothing is selected."
    static let hotkeyReset = "Reset"
    static let shortcutsHeader = "Shortcuts"
    static let shortcutsAction = "Action"
    static let shortcutsTrigger = "Trigger"
    static let shortcutsKeys = "Keys"
    static let shortcutsRecord = "Record"

    // Dialect + HUD
    static let dialectHeader = "Spelling"
    static let dialectLabel = "Dialect"
    static let dialectUS = "English (US)"
    static let dialectGB = "English (UK)"
    static let hudToggle = "Show Strike bubble"
    static let hudDetail = "A small speech bubble over the line Strike is working on: Fixed, Working, Nothing to fix and rewrite offers. A problem that needs you still shows."

    // Model
    static let modelHeader = "Language model"
    static let modelNote = "Strike works without the model, using rules only. The model makes the fixes smarter. Downloading it is the only time Strike uses the network."
    static func modelMeta(_ m: LuskoWriterModelManifest) -> String { "\(modelSize(m.totalBytes)) \u{00B7} \(m.license) licence" }
    static func modelSize(_ bytes: Int64) -> String { String(format: "%.1f GB", locale: Locale.current, Double(bytes) / 1_000_000_000) }
    static let modelNotDownloaded = "Not downloaded"
    static func modelPartial(_ percent: Int) -> String { "Partly downloaded (\(percent)%)" }
    static let modelDownloaded = "Downloaded"
    static let modelWrongSize = "The model file is damaged. Remove it and download again."
    static func modelDownloading(_ percent: Int) -> String { "Downloading... \(percent)%" }
    static func modelLineDownloaded(_ name: String) -> String { "\(name), downloaded" }
    static func modelLineDownloading(_ name: String, _ percent: Int) -> String { "\(name), downloading \(percent)%" }
    static func modelLinePartial(_ name: String, _ percent: Int) -> String { "\(name), partly downloaded (\(percent)%)" }
    static func modelLineAbsent(_ name: String) -> String { "\(name), not downloaded" }
    static func modelLineDamaged(_ name: String) -> String { "\(name), damaged" }
    static let modelDefaultTag = "Default"
    static func modelRemoveTitle(_ name: String) -> String { "Remove \(name)?" }
    static let modelRemoveBody = "Strike works without the model, using rules only."
    static let modelDownload = "Download"
    static let modelResume = "Resume"
    static let modelCancel = "Cancel"
    static let modelRemove = "Remove"
    static let engineHeader = "Engine"
    static let engineRulesOnly = "Engine unavailable. Strike is using rules only."
    static let engineNoModel = "Waiting for the model."
    static let engineNotLoaded = "Not loaded. Strike loads the model when you start typing."
    static func engineLoaded(_ state: String) -> String { "Engine: \(state)" }
    /// What the Engine rows say, from plain inputs (`runningState` is nil while no helper runs; `rssBytes` is its memory).
    static func engineText(helperPresent: Bool, modelReady: Bool, runningState: String?, rssBytes: UInt64?) -> String {
        if !helperPresent { return engineRulesOnly }
        if !modelReady { return engineNoModel }
        guard let runningState else { return engineNotLoaded }
        let memory = rssBytes.map { String(format: " (%.1f GB)", locale: Locale.current, Double($0) / 1_000_000_000) } ?? ""
        return engineLoaded(runningState) + memory
    }

    // Apps table
    static let appsDetail = "Each app gets its own mode. Password managers, terminals, code editors, remote screens and Strike's own windows are off by default."
    static let appsAdd = "Add app"
    static let appsRestoreDefaults = "Restore defaults"
    static let appsRestoreConfirmTitle = "Restore the default app list?"
    static let appsRestoreConfirmBody = "Your own app rules are removed and the shipped ones come back."
    static let appsLocked = "Always off"
    static let appsLockedHelp = "Password managers are always off. This cannot be changed."
    static let appsCustom = "Yours"
    static let appsChanged = "Changed"
    static let appsShipped = "Shipped"
    static let appsInstalled = "Default mode"
    static let appsColumnName = "Name"
    static let appsColumnAccess = "Access"
    static let appsColumnMode = "Mode"
    static let appsColumnProfile = "Profile"
    static let appsOrigin = "Origin"
    static let appsSearch = "Search"
    static let appsNoMatch = "No app matches that search."
    static func appsSuggestedCount(_ count: Int) -> String { count == 1 ? "1 app" : "\(count) apps" }
    static let appsReset = "Reset"
    static let appsRemove = "Remove"
    static let appsExclude = "Exclude this app"
    static let profileDefaultLabel = "Default profile"
    static let profileAppLabel = "Profile"
    static let rewriteHotkeyLabel = "Rewrite hotkey"
    static let toggleHotkeyLabel = "Turn Strike on or off"
    static let acceptHotkeyLabel = "Accept a suggested rewrite"
    static let doubleTapWindowLabel = "Double-tap window"
    static let rewritePreviewToggle = "Preview manual rewrites first"
    static let rewritePreviewDetail = "Show the rewritten text and wait for Replace before it changes the field."
    static let doubleTapPermissionNote = "A double tap needs Input Monitoring for Strike, the same permission its typing support uses. Without it, double taps do nothing."
    static let hotkeyKindChord = "Key combination"
    static let hotkeyKindDoubleShift = "Double-tap Shift"
    static let hotkeyKindDoubleControl = "Double-tap Control"
    static let hotkeyKindDoubleOption = "Double-tap Option"
    static let hotkeyKindDoubleCommand = "Double-tap Command"
    static let hotkeyKindNone = "Off"
    static let profilesHeader = "Rewrite profiles"
    static let customProfileDetail = "Saved as you type. Choosing another profile keeps this one."
    static let customStrengthLabel = "How far it can go"
    static func strengthTitle(_ strength: LuskoWriterProfileStrength) -> String {
        switch strength {
        case .light: return "Light"
        case .standard: return "Standard"
        case .strong: return "Strong"
        }
    }
    /// Why an edit to Custom was not saved, or nil when it was.
    static func customProfileProblem(_ problems: [LuskoWriterProfile.Problem]) -> String? {
        guard let first = problems.first else { return nil }
        switch first {
        case .emptyInstruction: return "Not saved: write an instruction. Your last one is kept until then."
        case .instructionTooLong: return "Not saved: keep it to \(LuskoWriterProfile.maxInstruction) characters. Your last one is kept until then."
        case .markup: return "Not saved: remove the < and > signs. Your last one is kept until then."
        default: return "Not saved. Your last instruction is kept."
        }
    }
    static let autoApplyDetail = "Apply rewrites without a key. Off by default: larger changes (a sentence or tone rewrite) ask first. Spelling and small grammar fixes stay automatic."
    static let rewritePreviewTitle = "Strike's rewrite is ready"
    static let rewritePreviewReplace = "Replace"
    static let rewritePreviewCancel = "Cancel"
    static let appsChromiumAccessibility = "Chromium accessibility"
    static let appsChromiumAccessibilityHelp = "Turns on the browser's full accessibility mode while Strike is on, so Strike can see where a fixed word is and draw its line. Stays on until the app quits or you turn this off. Measured cost in Brave: typing latency unchanged, about 15-20 MB more memory."
    static let appsExcludeHelp = "Strike does nothing in this app: no fixes, no rewrites, and keys are not read."
    static let appsSuggestedHeader = "Suggested exclusions"
    static let appsSuggestedDetail = "Terminals and code editors often hold code, not prose. Exclude them if you do not want Strike there."
    static let appsDismiss = "Dismiss"
    static let appsExcluded = "Excluded"
    static let appsAddLockedRefused = "Strike never works in password managers, so that app cannot be added."

    // Apps table, WPW-8: what Strike learned about an app, and the automatic switch to Manual
    static let badgeAX = "AX"
    static let badgeKeys = "Keys"
    static let badgePaste = "Paste"
    static let badgeAXHelp = "Strike edits this app's text directly through Accessibility."
    static let badgeKeysHelp = "Strike types its fixes as keystrokes, checked against the field first where the app allows it."
    static let badgePasteHelp = "Strike switched this app to Manual: a fix is pasted over your selection when you press the shortcut."
    static func appsAutoSwitched(_ reason: String) -> String { "Manual (auto-switched): \(reason)" }
    static let appsAutoSwitchedLabel = "Switched to Manual"
    static let appsResetAutoSwitch = "Reset"
    static let appsResetAutoSwitchItem = "Reset \u{2014} let Strike try again"
    static let appsAutoSwitchedHelp = "Strike could not write to this app reliably, so it now fixes only when you press the shortcut. Reset to let it try again."
    static let appsUnloadLabel = "Unload the language model after"
    static func appsUnloadChoice(_ seconds: Int) -> String {
        if seconds == 0 { return "Never" }
        return seconds % 60 == 0 ? "\(seconds / 60) min idle" : "\(seconds) s idle"
    }
    static let unloadDetail = "Frees about 3 GB of memory when you stop typing. The model loads again in about a second when you start."

    // Model choice, inline line and commas, WPW-8
    static let modelPickDetail = "Fast is the default. Best is slower and uses more memory and disk, and is better at rewording. Each model is downloaded once, on request."
    static let lineToggle = "Draw a thin red line across a word Strike replaces"
    static let lineDetail = "Sweeps left to right for a moment. It never delays the fix, and apps that do not tell Strike where a word is get no line."
    static let commasToggle = "Add missing commas"
    static let commasDetail = "Off by default. After an introductory word, between list items, in dates and before a name you address. Strike never changes how a sentence ends."

    // Dictionary page, WPW-8
    static let dictTabWords = "Never change"
    static let dictTabForced = "Always fix"
    static let dictTabUndone = "Undone three times"
    static func dictTab(_ title: String, _ count: Int) -> String { "\(title)  \(count)" }
    static let dictWordsHeader = "Words Strike should never change"
    static let dictWordsEmpty = "No words yet. Names, product names and slang you type often go here."
    static let dictAddWordPlaceholder = "Add a word"
    static let dictAdd = "Add"
    static let dictRemove = "Remove"
    static let dictRefusedWord = "Strike can store a word of letters, apostrophes and hyphens, up to 64 characters."
    static let dictRefusedSaving = "Strike could not save the dictionary. Nothing changed."
    static let dictForcedHeader = "Always fix these"
    static let dictForcedEmpty = "None of your own yet. Add one and Strike fixes it the moment you finish typing it."
    static let dictFromPlaceholder = "When I type"
    static let dictToPlaceholder = "Change it to"
    static let dictRefusedForced = "Strike could not add that pair. Both sides need to be single words, different from each other, and the second must not itself be changed."
    static let dictBuiltInToggle = "Fix common typos instantly"
    static func dictBuiltInDetail(_ count: Int, sample: [String]) -> String {
        "Strike corrects \(count.formatted()) typos it is sure about, such as \(sample.prefix(3).joined(separator: ", ")), without waiting for the language model. A word in your dictionary is never changed. The list is generated from SymSpell's word list (MIT)."
    }
    static let dictLookupPlaceholder = "Check a typo"
    static func dictLookupFound(_ word: String, _ fix: String) -> String { "\(word) \u{2192} \(fix)" }
    static let dictLookupMissing = "Not in the built-in list"
    static let dictSuppressedHeader = "Fixes you undid three times"
    static let dictSuppressedDetail = "Strike has stopped fixing these words. Remove one to let Strike fix it again."
    static let dictSnippetsNote = "Expansions that grow a short code into a longer text live in Text Snippets. Strike only fixes mistakes."
    static let dictOpenSnippets = "Open Text Snippets"
    static func dictCount(_ words: Int, _ pairs: Int) -> String { "\(words) \(words == 1 ? "word" : "words") · \(pairs) \(pairs == 1 ? "fix" : "fixes")" }

    // Panel section, WPW-8
    static let panelOn = "Strike is on"
    static let panelOff = "Strike is off"
    static let panelOffDetail = "Turn it on in Strike's settings."
    static let panelPaused = "Strike is paused"
    static func panelPausedUntil(_ time: String) -> String { time.isEmpty ? panelPaused : "Paused until \(time)" }
    static let panelNeedsAccess = "Strike needs Accessibility"
    static let panelNeedsAccessDetail = "Allow it in System Settings to fix text as you type."
    static let panelNoApp = "Switch to an app to see how Strike behaves there."
    static func panelModeIn(_ mode: String, _ app: String) -> String { app.isEmpty ? mode : "\(mode) in \(app)" }
    static func panelLocked(_ app: String) -> String { app.isEmpty ? "Always off here" : "Always off in \(app)" }
    static let panelSecureField = "Off while a password field is active"
    static let panelOwnWindow = "Off in Strike's own windows"
    static func unreadableTitle(_ app: String) -> String { "Strike can't read text in \(app)" }
    static let unreadableBody = "Strike tried to check your writing here several times and the app would not show it the text, so nothing was fixed. Turn Strike off for this app, or keep trying? You can change this later in Strike's Apps list."
    static func unreadableTurnOff(_ app: String) -> String { "Turn off for \(app)" }
    static let unreadableKeepTrying = "Keep trying"
    static let panelAutoSwitchedShort = "(switched automatically)"
    static let panelAutoSwitchedNote = "Strike switched this app to Manual after repeated failed fixes. Reset it in Strike's settings, under Apps."
    static let panelModeLabel = "In this app"
    static let panelPause = "Pause 1 h"
    static let panelResume = "Resume"
    static let panelUndo = "Undo"
    static let panelLastFix = "Last fix"
    static let panelBefore = "Before"
    static let panelAfter = "After"
    static let panelAddToDictionary = "Add to dictionary"
    static func panelAddWord(_ word: String) -> String { "Add \u{201C}\(word)\u{201D} to dictionary" }
    static let panelUndoUnavailable = "Undo works right after a fix, in the app where it was made."
    static let panelUndoFailed = "Strike could not undo that safely. Use \u{2318}Z in the app."
    static let panelEngineRulesOnly = "Rules only. Download the language model in Strike's settings to make fixes smarter."
    static let panelEngineNoModel = "Rules only until the language model is downloaded."
    static let panelEngineReady = "Language model ready"
    static let panelEngineLoaded = "Language model loaded"
    /// The kind of the last fix, on its chip. Nil when the edits are of no kind a person would name.
    static func fixKind(_ kinds: [LuskoWriterEdit.Kind]) -> String? {
        if kinds.contains(.spelling) { return "Spelling" }
        if kinds.contains(where: { $0.changesWords }) { return "Grammar" }
        if kinds.contains(.comma) || kinds.contains(.endMark) { return "Punctuation" }
        if kinds.contains(.capital) { return "Capital letter" }
        return nil
    }
    static let appearanceNoteHeader = "Note"
    static let appearanceLineHeader = "Line"
    static let appearanceThickness = "Thickness"
    static let appearanceSweep = "Sweep"
    static let appearanceHold = "Hold"
    static let appearanceFade = "Fade"
    static let appearanceNoteStays = "Note stays for"
    static let appearanceEaseOut = "Ease out the sweep"
    static let appearanceOpacityLight = "Opacity, light"
    static let appearanceOpacityDark = "Opacity, dark"
    static let appearanceSlowMotion = "Slow motion ×8"
    static let appearancePreview = "Preview on screen"
    static let appearanceReplay = "Replay"
    static let appearanceReset = "Reset to defaults"
    static let appearanceSampleLead = "Did you "
    static let appearanceSampleTypo = "recieve"
    static let appearanceSampleFixed = "receive"
    static let appearanceSampleTail = " the new mix"
    static func appearanceTiming(_ tuning: LuskoWriterStrikeLine.Tuning, opacity: Double) -> String {
        func ms(_ seconds: TimeInterval) -> String { "\(Int((seconds * 1000).rounded())) ms" }
        let parts = ["Sweep \(ms(tuning.sweep))", "Hold \(ms(tuning.hold))", "Fade \(ms(tuning.fade))",
                     String(format: "Opacity %.2f", locale: Locale.current, opacity), "\(ms(tuning.total)) in total"]
        return parts.joined(separator: " \u{00B7} ")
    }

    // Strike's settings page and its window (docs/lusko/WPW-WRITER.md section 8)
    static let windowGroupWriting = "Writing"
    static let windowGroupSystem = "System"
    static let pageOverview = "Overview"
    static let pageBehavior = "Behavior"
    static let pageApps = "Apps"
    static let pageDictionary = "Dictionary"
    static let pageRewriting = "Rewriting"
    static let pageAppearance = "Appearance"
    static let pageModel = "Language Model"
    static let pageRules = "Prompt and Rules"
    /// The three section names the strip shortens; the rest fit as they are. "Appearance" set beside seven others on Lusko's
    /// narrowest page came out smaller than its neighbours, so it is "Look" there (its tooltip and VoiceOver keep "Appearance").
    static let pageAppearanceShort = "Look"
    static let pageModelShort = "Model"
    static let pageRulesShort = "Rules"
    static let openStrike = "Open Strike\u{2026}"
    /// The dropdown's way to Strike's settings, beside Open Strike.
    static let panelSettings = "Settings\u{2026}"
    static let openSystemSettings = "Open System Settings"
    static let hostKeyboardSettings = "Open Keyboard Settings"
    static let windowBringAllToFront = "Bring All to Front"
    static let statusOn = "On"
    static let statusPaused = "Paused"
    static let statusOff = "Off"
    static let statusNeedsAccess = "Needs access"
    static let overviewOffDetail = "Turn it on with the switch above."
    static let overviewPausedDetail = "Resume it here or in the Lusko panel."
    static let overviewLastUsedApp = "Last used app"
    static let overviewMode = "Mode"
    static let overviewProfile = "Rewrite profile"
    static let overviewNoFix = "No fix to show. Strike keeps today\u{2019}s fixes in memory only."
    static func overviewUndoLine(_ app: String) -> String { "Undo from the Lusko menu or with \u{2318}Z in \(app)" }

    // The Today record (Lusko app windows, docs/design/apps, "Strike")
    static let today = "Today"
    static func todayFixes(_ count: Int) -> String { count == 1 ? "fix today" : "fixes today" }
    static let todayUndone = "you undid"
    static func todayRewrites(_ count: Int) -> String { count == 1 ? "rewrite" : "rewrites" }
    static let todayPrivacy = "Everything runs on this Mac.\nNothing you type is sent anywhere."
    static let todayMemory = "Kept in memory only. Cleared when Strike pauses, the Mac locks or Lusko quits."
    static let todayEmpty = "No fixes yet today"
    static let todayEmptyDetail = "As you type in other apps, each fix shows up here: the word Strike struck, then what it became."
    static func todayForgotten(_ time: String) -> String {
        "Fixes before \(time) are not listed. Strike forgets the text when it pauses, the Mac locks or Strike is turned off."
    }
    static let todayYouUndid = "You undid this"
    static let todayRewriteTag = "Rewrite"
    static let todayKeepSpelling = "Keep my spelling"
    static func todayKeepSpellingHelp(_ word: String) -> String { "Add \u{201C}\(word)\u{201D} to your dictionary, so Strike leaves it alone" }
    static func todayKept(_ word: String) -> String { "\u{201C}\(word)\u{201D} is in your dictionary" }
    static func todayUndoHint(_ app: String) -> String { "\u{2318}Z in \(app) undoes this" }
    static let todayAppsHeader = "How Strike acts in each app"
    static func todayAllApps(_ count: Int) -> String { "All \(count) apps" }
    static let todayShortcutsHeader = "Shortcuts and spelling"
    static let todayFixSelection = "Fix the selection"
    static let todayRewriteSelection = "Rewrite the selection"
    static let todayDictionary = "Your dictionary"
    static func todayWords(_ count: Int) -> String { count == 1 ? "1 word" : "\(count) words" }
    static let todayModelOnMac = "On this Mac"
    static let todayModelRulesOnly = "Rules only"
    static let todayNoShortcut = "None"
    static let todaySettings = "Strike settings"
    static let overviewHealth = "Health"
    static let healthAccessibility = "Accessibility"
    static let healthAllowed = "Allowed"
    static let healthNotAllowed = "Not allowed"
    static let healthLogs = "Logs"
    static let healthLogsDetail = "For a bug report. Nothing you type is in them."
    static let healthLogsSave = "Save to Desktop"
    static func healthLogsSaved(_ fileName: String) -> String { "Saved \(fileName) to the Desktop." }
    static let healthLogsNone = "Strike has not written any logs yet."
    static func healthLogsFailed(_ reason: String) -> String {
        "Strike could not save the logs. \(reason)" + (reason.hasSuffix(".") ? "" : ".")
    }
    static let rewriteInstruction = "Instruction"
    static let rewriteApplyWithoutKey = "Apply without a key"
    static let rulesPrompt = "Prompt"
    static let rulesEdited = "Edited"
    static let rulesOff = "Off"
    static let rulesPromptReset = "Reset to default"
    static let rulesPromptDetail = "Sent to the model with every sentence. A change applies to the next sentence you type. Empty means the default."
    static func rulesFraming(_ sentence: String) -> String { "Strike adds after your prompt: \(sentence)" }
    static let rulesHeader = "Checks on the model\u{2019}s answer"
    static let rulesChecksReset = "Turn all on"
    static let rulesSizeHeader = "Apply or offer"
    static let rulesThresholdLabel = "Apply by itself up to"
    static func rulesThresholdDetail(minimumWords: Int) -> String {
        "The share of a sentence\u{2019}s words a fix may change. A bigger fix, over \(minimumWords) words, is offered instead of applied."
    }
    static let rulesSafety = "Always on: secure fields, undo, the checks before every write, and the apps Strike stays out of."
    static let rulesResetAll = "Reset all"
    static let rulesEngineOff = "The language model is not running, so the prompt and checks change nothing right now. Strike is using rules only."
    static let rulesOpenModel = "Language Model"
    static let rulesTryHeader = "Try a sentence"
    static let rulesTryDetail = "Asks the model with the prompt above, then applies the checks. Nothing is typed anywhere."
    static let rulesTryPlaceholder = "Type a sentence with a mistake in it"
    static let rulesTry = "Try"
    static let rulesTryAgain = "Try again"
    static let rulesTryAsking = "Asking the model\u{2026}"
    static let rulesTryModel = "Model"
    static let rulesTryStrike = "Strike"
    static let rulesTryNoEngine = "Trying a sentence needs the language model."
    static let rulesTryNothing = "Type a sentence with letters in it."
    static let rulesTryNoAnswer = "The model did not answer in time. Try again in a moment."
    static let rulesTryUnreadable = "The model\u{2019}s answer was not a sentence Strike could read. A prompt that changes the reply format does this."
    static let rulesTryStale = "Earlier prompt"
    static func rulesTryTookOut(_ change: String) -> String { " took out \(change)." }
    static let rulesVerdictApplies = "Applies"
    static let rulesVerdictOffered = "Offered"
    static let rulesVerdictUnchanged = "No change"
    static let rulesVerdictIgnored = "Ignored"

    // "Add to dictionary" offer, WPW-8 (the second revert of the same word)
    static func offerTitle(_ word: String) -> String { "Keep \u{201C}\(word)\u{201D} as you typed it?" }
    static let offerDetail = "You undid that fix twice."
    static let offerAdd = "Add to dictionary"
    static let offerDismiss = "Not now"
    static func offerDone(_ word: String) -> String { "\u{201C}\(word)\u{201D} is in your dictionary" }

    // Return-time HUD (WPW-5)
    /// "Fixed: What does this do?" with the line cut to a readable length (never the whole message).
    static func hudFixed(_ line: String) -> String { "Fixed: \(hudExcerpt(line))" }
    static let hudAskDetail = "Return to send \u{00B7} \u{2318}Z to revert"
    static let hudSentDetail = "Sent with the fix"
    static let hudRevertDetail = "\u{2318}Z to revert"
    static let hudUndone = "Restored what you typed"
    static let hudUndoneDetail = "Strike reverted its fix"

    // Manual mode HUD (WPW-6)
    static let hudManualWorking = "Strike is fixing\u{2026}"
    static let hudManualWorkingDetail = "Esc to cancel"
    static let hudManualClean = "Nothing to fix"
    static let hudManualCleanDetail = "Strike found nothing to change"
    static let hudManualUndoDetail = "\u{2318}Z to undo"
    static let hudManualProblem = "Strike did not change anything"
    static func hudManualFixed(edits: Int) -> String { edits == 1 ? "Fixed 1 thing" : "Fixed \(edits) things" }
    static let hudPaused = "Strike is paused"
    static let hudPausedDetail = "Resume it in the Lusko panel"
    /// The rewrite offer's second line: "⌥⇥ to accept · keep typing to dismiss" (design section 2.1, with the configured key).
    static func hudOfferDetail(key: String) -> String {
        key.isEmpty ? "Keep typing to dismiss" : "\(key) to accept \u{00B7} keep typing to dismiss"
    }

    static func hudExcerpt(_ line: String, limit: Int = 60) -> String {
        let flat = line.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        guard flat.count > limit else { return flat }
        return "\u{2026}" + String(flat.suffix(limit))
    }
}
