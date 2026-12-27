// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-3 (docs/lusko/WPW-WRITER.md §8). Every user-visible string of the feature. English only, ours.
// The feature is called "Strike" everywhere a person can read it (it was renamed after the plan was
// written); the Swift types, the files and the settings page id (`writer`) keep the plan's names.
// A test pins that no string here says "Writer".

import Foundation

enum LuskoWriterStrings {
    static var title: String { LuskoToolWords.text("Strike") }
    static var summary: String { LuskoToolWords.text("Fixes the end of your sentences and obvious spelling mistakes as you type, in any app, on this Mac. The language model runs on-device by default; nothing goes over the network except a model download you start, or a server you choose and agree to in AI Models.") }

    // Master + defaults
    static var masterToggle: String { LuskoToolWords.text("Turn Strike on") }
    static var masterDetail: String { LuskoToolWords.text("Strike needs the Accessibility permission to see keys and fix text. Password fields are never touched.") }
    static var defaultModeHeader: String { LuskoToolWords.text("How Strike behaves") }
    static var defaultModeLabel: String { LuskoToolWords.text("Default for apps not listed in Apps") }
    static var modeHelpAutomatic: String { LuskoToolWords.text("Automatic fixes a sentence after a pause (see Pause length) and when you finish it.") }
    static var modeHelpSentenceEnd: String { LuskoToolWords.text("Sentence-end fixes a sentence's final mark and spelling only when you finish it.") }
    static var modeHelpManual: String { LuskoToolWords.text("Manual only acts when you press the shortcut.") }
    static var modeHelpOff: String { LuskoToolWords.text("Off leaves the app alone.") }

    // Modes
    static var modeAutomatic: String { LuskoToolWords.text("Automatic") }
    static var modeSentenceEnd: String { LuskoToolWords.text("Sentence-end") }
    static var modeManual: String { LuskoToolWords.text("Manual") }
    /// The Today panel row Strike switched on its own.
    static var modeManualAuto: String { LuskoToolWords.text("Manual (auto)") }
    static var modeOff: String { LuskoToolWords.text("Off") }
    static var modeEndingOnly: String { LuskoToolWords.text("Ending only") }

    // Sentence-end behaviour
    static var askHeader: String { LuskoToolWords.text("Before sending with Return") }
    static var askLabel: String { LuskoToolWords.text("When Strike fixes a message") }
    static var askAlways: String { LuskoToolWords.text("Always ask") }
    static var askWhenWordsChange: String { LuskoToolWords.text("Ask when words change") }
    static var askNever: String { LuskoToolWords.text("Never ask") }
    static var askDetail: String { LuskoToolWords.text("Asking means Strike applies the fix and waits for a second Return before the message is sent, so a wrong guess is never sent.") }

    // Triggers
    static var triggersHeader: String { LuskoToolWords.text("Triggers") }
    static var triggerT2: String { LuskoToolWords.text("Fix a sentence when I type its end mark and a space") }
    static var triggerT2Detail: String { LuskoToolWords.text("Looks at the sentence you just finished, for example turns \"is it done. \" into \"is it done? \".") }
    static var triggerT3Label: String { LuskoToolWords.text("Pause length") }
    static var writeWhileTypingToggle: String { LuskoToolWords.text("Fix while you keep typing") }
    static var writeWhileTypingDetail: String { LuskoToolWords.text("Fixes a finished sentence even when you have started the next one. Your keys wait a moment for the fix, then go on. Off: Strike waits for a pause in your typing.") }
    static func triggerT3Value(_ seconds: Double) -> String { String(format: "%.1f s", locale: Locale.current, seconds) }
    static var triggerT3Detail: String { LuskoToolWords.text("Automatic only. After this long without typing, Strike fixes the sentence you are on, even if it is not finished. Sentence-end ignores this and acts only when you finish a sentence (its end mark and a space, or Return).") }

    // Manual hotkey
    static var hotkeyHeader: String { LuskoToolWords.text("Manual shortcut") }
    static var hotkeyDetail: String { LuskoToolWords.text("Fixes the selected text, or the whole field when nothing is selected.") }
    static var hotkeyReset: String { LuskoToolWords.text("Reset") }
    static var shortcutsHeader: String { LuskoToolWords.text("Shortcuts") }
    static var shortcutsAction: String { LuskoToolWords.text("Action") }
    static var shortcutsTrigger: String { LuskoToolWords.text("Trigger") }
    static var shortcutsKeys: String { LuskoToolWords.text("Keys") }
    static var shortcutsRecord: String { LuskoToolWords.text("Record") }

    // Dialect + HUD
    static var dialectHeader: String { LuskoToolWords.text("Spelling") }
    static var dialectLabel: String { LuskoToolWords.text("Dialect") }
    static var dialectUS: String { LuskoToolWords.text("English (US)") }
    static var dialectGB: String { LuskoToolWords.text("English (UK)") }
    static var hudToggle: String { LuskoToolWords.text("Show Strike bubble") }
    static var hudDetail: String { LuskoToolWords.text("A small speech bubble over the line Strike is working on: Fixed, Working, Nothing to fix and rewrite offers. A problem that needs you still shows.") }

    // Model
    static var modelHeader: String { LuskoToolWords.text("Language model") }
    static var modelNote: String { LuskoToolWords.text("Strike works without the model, using rules only. The model makes the fixes smarter. Downloading it is the only time Strike uses the network.") }
    static func modelMeta(_ m: LuskoWriterModelManifest) -> String {
        String(format: LuskoToolWords.text("%@ · %@ licence"), modelSize(m.totalBytes), m.license)
    }
    static func modelSize(_ bytes: Int64) -> String { String(format: "%.1f GB", locale: Locale.current, Double(bytes) / 1_000_000_000) }
    static var modelNotDownloaded: String { LuskoToolWords.text("Not downloaded") }
    static func modelPartial(_ percent: Int) -> String { String(format: LuskoToolWords.text("Partly downloaded (%d%%)"), percent) }
    static var modelDownloaded: String { LuskoToolWords.text("Downloaded") }
    static var modelWrongSize: String { LuskoToolWords.text("The model file is damaged. Remove it and download again.") }
    static func modelDownloading(_ percent: Int) -> String { String(format: LuskoToolWords.text("Downloading... %d%%"), percent) }
    static func modelLineDownloaded(_ name: String) -> String { String(format: LuskoToolWords.text("%@, downloaded"), name) }
    static func modelLineDownloading(_ name: String, _ percent: Int) -> String {
        String(format: LuskoToolWords.text("%@, downloading %d%%"), name, percent)
    }
    static func modelLinePartial(_ name: String, _ percent: Int) -> String {
        String(format: LuskoToolWords.text("%@, partly downloaded (%d%%)"), name, percent)
    }
    static func modelLineAbsent(_ name: String) -> String { String(format: LuskoToolWords.text("%@, not downloaded"), name) }
    static func modelLineDamaged(_ name: String) -> String { String(format: LuskoToolWords.text("%@, damaged"), name) }
    static var modelDefaultTag: String { LuskoToolWords.text("Default") }
    static func modelRemoveTitle(_ name: String) -> String { String(format: LuskoToolWords.text("Remove %@?"), name) }
    static var modelRemoveBody: String { LuskoToolWords.text("Strike works without the model, using rules only.") }
    static var modelDownload: String { LuskoToolWords.text("Download") }
    static var modelResume: String { LuskoToolWords.text("Resume") }
    static var modelCancel: String { LuskoToolWords.text("Cancel") }
    static var modelRemove: String { LuskoToolWords.text("Remove") }
    static var engineHeader: String { LuskoToolWords.text("Engine") }
    static var engineRulesOnly: String { LuskoToolWords.text("Engine unavailable. Strike is using rules only.") }
    static var engineNoModel: String { LuskoToolWords.text("Waiting for the model.") }
    static var engineNotLoaded: String { LuskoToolWords.text("Not loaded. Strike loads the model when you start typing.") }
    static func engineLoaded(_ state: String) -> String { String(format: LuskoToolWords.text("Engine: %@"), state) }
    /// What the Engine rows say, from plain inputs (`runningState` is nil while no helper runs; `rssBytes` is its memory).
    static func engineText(helperPresent: Bool, modelReady: Bool, runningState: String?, rssBytes: UInt64?) -> String {
        if !helperPresent { return engineRulesOnly }
        if !modelReady { return engineNoModel }
        guard let runningState else { return engineNotLoaded }
        let memory = rssBytes.map { String(format: " (%.1f GB)", locale: Locale.current, Double($0) / 1_000_000_000) } ?? ""
        return engineLoaded(runningState) + memory
    }

    // The model Strike uses (chosen in Lusko settings › AI Models). Never names text.
    static var modelRowHeader: String { LuskoToolWords.text("Model") }
    private static var tailOnDevice: String { LuskoToolWords.text("Strike is using the on-device model meanwhile.") }
    private static var tailRulesOnly: String { LuskoToolWords.text("Strike is using its spelling rules only meanwhile.") }
    /// One line for the Overview, or nil while Strike simply uses the on-device model.
    static func modelStatusLine(_ status: LuskoWriterModelRouteStatus) -> String? {
        func tail(_ fallback: Bool) -> String { fallback ? tailOnDevice : tailRulesOnly }
        switch status {
        case .onDevice: return nil
        case .rulesOnly: return LuskoToolWords.text("No model is chosen for Strike in AI Models. Strike is using its spelling rules only.")
        case .remote(let title): return String(format: LuskoToolWords.text("Checking with %@, chosen in AI Models."), title)
        case .serverDown(let title, let fallback): return String(format: LuskoToolWords.text("%@ is not answering. %@ Strike tries again shortly."), title, tail(fallback))
        case .held(let hold, let fallback):
            switch hold {
            case .notAgreed(let title): return String(format: LuskoToolWords.text("Strike has not agreed to send what you type to %@. Agree in AI Models. %@"), title, tail(fallback))
            case .missing(let id): return String(format: LuskoToolWords.text("The model \"%@\" chosen for Strike is not in the list. %@"), id, tail(fallback))
            case .unsupported(let title): return String(format: LuskoToolWords.text("%@ cannot check typing in time. Choose another model in AI Models. %@"), title, tail(fallback))
            case .needsKey(let title): return String(format: LuskoToolWords.text("%@ needs its key in AI Models. %@"), title, tail(fallback))
            case .refused(let reason): return String(format: LuskoToolWords.text("Strike's model was refused: %@ %@"), reason, tail(fallback))
            }
        }
    }

    // Apps table
    static var appsDetail: String { LuskoToolWords.text("Each app gets its own mode. Password managers, terminals, code editors, remote screens and Strike's own windows are off by default.") }
    static var appsAdd: String { LuskoToolWords.text("Add app") }
    static var appsRestoreDefaults: String { LuskoToolWords.text("Restore defaults") }
    static var appsRestoreConfirmTitle: String { LuskoToolWords.text("Restore the default app list?") }
    static var appsRestoreConfirmBody: String { LuskoToolWords.text("Your own app rules are removed and the shipped ones come back.") }
    static var appsLocked: String { LuskoToolWords.text("Always off") }
    static var appsLockedHelp: String { LuskoToolWords.text("Password managers are always off. This cannot be changed.") }
    static var appsCustom: String { LuskoToolWords.text("Yours") }
    static var appsChanged: String { LuskoToolWords.text("Changed") }
    static var appsShipped: String { LuskoToolWords.text("Shipped") }
    static var appsInstalled: String { LuskoToolWords.text("Default mode") }
    static var appsColumnName: String { LuskoToolWords.text("Name") }
    static var appsColumnAccess: String { LuskoToolWords.text("Access") }
    static var appsColumnMode: String { LuskoToolWords.text("Mode") }
    static var appsColumnProfile: String { LuskoToolWords.text("Profile") }
    static var appsOrigin: String { LuskoToolWords.text("Origin") }
    static var appsSearch: String { LuskoToolWords.text("Search") }
    static var appsNoMatch: String { LuskoToolWords.text("No app matches that search.") }
    static func appsSuggestedCount(_ count: Int) -> String {
        count == 1 ? LuskoToolWords.text("1 app") : String(format: LuskoToolWords.text("%d apps"), count)
    }
    static var appsReset: String { LuskoToolWords.text("Reset") }
    static var appsRemove: String { LuskoToolWords.text("Remove") }
    static var appsExclude: String { LuskoToolWords.text("Exclude this app") }
    static var profileDefaultLabel: String { LuskoToolWords.text("Default profile") }
    static var profileAppLabel: String { LuskoToolWords.text("Profile") }
    static var rewriteHotkeyLabel: String { LuskoToolWords.text("Rewrite hotkey") }
    static var toggleHotkeyLabel: String { LuskoToolWords.text("Turn Strike on or off") }
    static var acceptHotkeyLabel: String { LuskoToolWords.text("Accept a suggested rewrite") }
    static var doubleTapWindowLabel: String { LuskoToolWords.text("Double-tap window") }
    static var rewritePreviewToggle: String { LuskoToolWords.text("Preview manual rewrites first") }
    static var rewritePreviewDetail: String { LuskoToolWords.text("Show the rewritten text and wait for Replace before it changes the field.") }
    static var doubleTapPermissionNote: String { LuskoToolWords.text("A double tap needs Input Monitoring for Strike, the same permission its typing support uses. Without it, double taps do nothing.") }
    static var hotkeyKindChord: String { LuskoToolWords.text("Key combination") }
    static var hotkeyKindDoubleShift: String { LuskoToolWords.text("Double-tap Shift") }
    static var hotkeyKindDoubleControl: String { LuskoToolWords.text("Double-tap Control") }
    static var hotkeyKindDoubleOption: String { LuskoToolWords.text("Double-tap Option") }
    static var hotkeyKindDoubleCommand: String { LuskoToolWords.text("Double-tap Command") }
    static var hotkeyKindNone: String { LuskoToolWords.text("Off") }
    static var profilesHeader: String { LuskoToolWords.text("Rewrite profiles") }
    static var customProfileDetail: String { LuskoToolWords.text("Saved as you type. Choosing another profile keeps this one.") }
    static var customStrengthLabel: String { LuskoToolWords.text("How far it can go") }
    static func strengthTitle(_ strength: LuskoWriterProfileStrength) -> String {
        switch strength {
        case .light: return LuskoToolWords.text("Light")
        case .standard: return LuskoToolWords.text("Standard")
        case .strong: return LuskoToolWords.text("Strong")
        }
    }
    /// Why an edit to Custom was not saved, or nil when it was.
    static func customProfileProblem(_ problems: [LuskoWriterProfile.Problem]) -> String? {
        guard let first = problems.first else { return nil }
        switch first {
        case .emptyInstruction: return LuskoToolWords.text("Not saved: write an instruction. Your last one is kept until then.")
        case .instructionTooLong:
            return String(format: LuskoToolWords.text("Not saved: keep it to %d characters. Your last one is kept until then."), LuskoWriterProfile.maxInstruction)
        case .markup: return LuskoToolWords.text("Not saved: remove the < and > signs. Your last one is kept until then.")
        case .notSaved: return LuskoToolWords.text("Not saved: the file could not be written. Check free disk space, then edit again.")
        default: return LuskoToolWords.text("Not saved. Your last instruction is kept.")
        }
    }
    static var autoApplyDetail: String { LuskoToolWords.text("Apply rewrites without a key. Off by default: larger changes (a sentence or tone rewrite) ask first. Spelling and small grammar fixes stay automatic.") }
    static var rewritePreviewTitle: String { LuskoToolWords.text("Strike's rewrite is ready") }
    static var rewritePreviewReplace: String { LuskoToolWords.text("Replace") }
    static var rewritePreviewCancel: String { LuskoToolWords.text("Cancel") }
    static var appsChromiumAccessibility: String { LuskoToolWords.text("Chromium accessibility") }
    static var appsChromiumAccessibilityHelp: String { LuskoToolWords.text("Turns on the browser's full accessibility mode while Strike is on, so Strike can see where a fixed word is and draw its line. Stays on until the app quits or you turn this off. Measured cost in Brave: typing latency unchanged, about 15-20 MB more memory.") }
    static var appsExcludeHelp: String { LuskoToolWords.text("Strike does nothing in this app: no fixes, no rewrites, and keys are not read.") }
    static var appsSuggestedHeader: String { LuskoToolWords.text("Suggested exclusions") }
    static var appsSuggestedDetail: String { LuskoToolWords.text("Terminals and code editors often hold code, not prose. Exclude them if you do not want Strike there.") }
    static var appsDismiss: String { LuskoToolWords.text("Dismiss") }
    static var appsExcluded: String { LuskoToolWords.text("Excluded") }
    static var appsAddLockedRefused: String { LuskoToolWords.text("Strike never works in password managers, so that app cannot be added.") }

    // Apps table, WPW-8: what Strike learned about an app, and the automatic switch to Manual
    static var badgeAX: String { LuskoToolWords.text("AX") }
    static var badgeKeys: String { LuskoToolWords.text("Keys") }
    static var badgePaste: String { LuskoToolWords.text("Paste") }
    static var badgeAXHelp: String { LuskoToolWords.text("Strike edits this app's text directly through Accessibility.") }
    static var badgeKeysHelp: String { LuskoToolWords.text("Strike types its fixes as keystrokes, checked against the field first where the app allows it.") }
    static var badgePasteHelp: String { LuskoToolWords.text("Strike switched this app to Manual: a fix is pasted over your selection when you press the shortcut.") }
    static func appsAutoSwitched(_ reason: String) -> String { String(format: LuskoToolWords.text("Manual (auto-switched): %@"), reason) }
    static var appsAutoSwitchedLabel: String { LuskoToolWords.text("Switched to Manual") }
    static var appsResetAutoSwitch: String { LuskoToolWords.text("Reset") }
    static var appsResetAutoSwitchItem: String { LuskoToolWords.text("Reset \u{2014} let Strike try again") }
    static var appsAutoSwitchedHelp: String { LuskoToolWords.text("Strike could not write to this app reliably, so it now fixes only when you press the shortcut. Reset to let it try again.") }
    static var appsUnloadLabel: String { LuskoToolWords.text("Unload the language model after") }
    static func appsUnloadChoice(_ seconds: Int) -> String {
        if seconds == 0 { return LuskoToolWords.text("Never") }
        return String(format: LuskoToolWords.text(seconds % 60 == 0 ? "%d min idle" : "%d s idle"), seconds % 60 == 0 ? seconds / 60 : seconds)
    }
    /// `rssBytes` is the running helper's memory, the figure the Engine row shows and what stopping it gives back. With no
    /// helper running the model's files are the least it will hold.
    static func unloadDetail(rssBytes: UInt64?, modelBytes: Int64) -> String {
        if let rssBytes {
            return String(format: LuskoToolWords.text("Frees about %@ of memory, what the model holds now, when you stop typing. The model loads again in about a second when you start."), modelSize(Int64(rssBytes)))
        }
        return String(format: LuskoToolWords.text("Frees the model's memory, %@ or more, when you stop typing. The model loads again in about a second when you start."), modelSize(modelBytes))
    }

    // Model choice, inline line and commas, WPW-8
    static var modelPickDetail: String { LuskoToolWords.text("Fast is the default. Best is slower and uses more memory and disk, and is better at rewording. Each model is downloaded once, on request.") }
    static var lineToggle: String { LuskoToolWords.text("Draw a thin red line across a word Strike replaces") }
    static var lineDetail: String { LuskoToolWords.text("Sweeps left to right for a moment. It never delays the fix, and apps that do not tell Strike where a word is get no line.") }
    static var commasToggle: String { LuskoToolWords.text("Add missing commas") }
    static var commasDetail: String { LuskoToolWords.text("Off by default. After an introductory word, between list items, in dates and before a name you address. Strike never changes how a sentence ends.") }

    // Dictionary page, WPW-8
    static var dictTabWords: String { LuskoToolWords.text("Never change") }
    static var dictTabForced: String { LuskoToolWords.text("Always fix") }
    static var dictTabUndone: String { LuskoToolWords.text("Undone three times") }
    static func dictTab(_ title: String, _ count: Int) -> String { "\(title)  \(count)" }
    static var dictWordsHeader: String { LuskoToolWords.text("Words Strike should never change") }
    static var dictWordsEmpty: String { LuskoToolWords.text("No words yet. Names, product names and slang you type often go here.") }
    static var dictAddWordPlaceholder: String { LuskoToolWords.text("Add a word") }
    static var dictAdd: String { LuskoToolWords.text("Add") }
    static var dictRemove: String { LuskoToolWords.text("Remove") }
    static var dictRefusedWord: String { LuskoToolWords.text("Strike can store a word of letters, apostrophes and hyphens, up to 64 characters.") }
    static var dictRefusedSaving: String { LuskoToolWords.text("Strike could not save the dictionary. Nothing changed.") }
    static var dictForcedHeader: String { LuskoToolWords.text("Always fix these") }
    static var dictForcedEmpty: String { LuskoToolWords.text("None of your own yet. Add one and Strike fixes it the moment you finish typing it.") }
    static var dictFromPlaceholder: String { LuskoToolWords.text("When I type") }
    static var dictToPlaceholder: String { LuskoToolWords.text("Change it to") }
    static var dictRefusedForced: String { LuskoToolWords.text("Strike could not add that pair. Both sides need to be single words, different from each other, and the second must not itself be changed.") }
    static var dictBuiltInToggle: String { LuskoToolWords.text("Fix common typos instantly") }
    static func dictBuiltInDetail(_ count: Int, sample: [String]) -> String {
        String(format: LuskoToolWords.text("Strike corrects %@ typos it is sure about, such as %@, without waiting for the language model. A word in your dictionary is never changed. The list is generated from SymSpell's word list (MIT)."),
               count.formatted(), sample.prefix(3).joined(separator: ", "))
    }
    static var dictLookupPlaceholder: String { LuskoToolWords.text("Check a typo") }
    static func dictLookupFound(_ word: String, _ fix: String) -> String { "\(word) \u{2192} \(fix)" }
    static var dictLookupMissing: String { LuskoToolWords.text("Not in the built-in list") }
    static var dictSuppressedHeader: String { LuskoToolWords.text("Fixes you undid three times") }
    static var dictSuppressedDetail: String { LuskoToolWords.text("Strike has stopped fixing these words. Remove one to let Strike fix it again.") }
    static var dictSnippetsNote: String { LuskoToolWords.text("Expansions that grow a short code into a longer text live in Text Snippets. Strike only fixes mistakes.") }
    static var dictOpenSnippets: String { LuskoToolWords.text("Open Text Snippets") }
    static func dictCount(_ words: Int, _ pairs: Int) -> String {
        "\(words) \(LuskoToolWords.text(words == 1 ? "word" : "words")) \u{00B7} \(pairs) \(LuskoToolWords.text(pairs == 1 ? "fix" : "fixes"))"
    }

    // Panel section, WPW-8
    static var panelOn: String { LuskoToolWords.text("Strike is on") }
    static var panelOff: String { LuskoToolWords.text("Strike is off") }
    static var panelOffDetail: String { LuskoToolWords.text("Turn it on in Strike's settings.") }
    static var panelPaused: String { LuskoToolWords.text("Strike is paused") }
    static func panelPausedUntil(_ time: String) -> String { time.isEmpty ? panelPaused : String(format: LuskoToolWords.text("Paused until %@"), time) }
    static var panelNeedsAccess: String { LuskoToolWords.text("Strike needs Accessibility") }
    static var panelNeedsAccessDetail: String { LuskoToolWords.text("Allow it in System Settings to fix text as you type.") }
    static var panelNoApp: String { LuskoToolWords.text("Switch to an app to see how Strike behaves there.") }
    static func panelModeIn(_ mode: String, _ app: String) -> String { app.isEmpty ? mode : "\(mode) in \(app)" }
    static func panelLocked(_ app: String) -> String {
        app.isEmpty ? LuskoToolWords.text("Always off here") : String(format: LuskoToolWords.text("Always off in %@"), app)
    }
    static var panelSecureField: String { LuskoToolWords.text("Off while a password field is active") }
    static var panelOwnWindow: String { LuskoToolWords.text("Off in Strike's own windows") }
    static func unreadableTitle(_ app: String) -> String { String(format: LuskoToolWords.text("Strike can't read text in %@"), app) }
    static var unreadableBody: String { LuskoToolWords.text("Strike tried to check your writing here several times and the app would not show it the text, so nothing was fixed. Turn Strike off for this app, or keep trying? You can change this later in Strike's Apps list.") }
    static func unreadableTurnOff(_ app: String) -> String { String(format: LuskoToolWords.text("Turn off for %@"), app) }
    static var unreadableKeepTrying: String { LuskoToolWords.text("Keep trying") }
    static var panelAutoSwitchedShort: String { LuskoToolWords.text("(switched automatically)") }
    static var panelAutoSwitchedNote: String { LuskoToolWords.text("Strike switched this app to Manual after repeated failed fixes. Reset it in Strike's settings, under Apps.") }
    static var panelModeLabel: String { LuskoToolWords.text("In this app") }
    static var panelPause: String { LuskoToolWords.text("Pause 1 h") }
    static var panelResume: String { LuskoToolWords.text("Resume") }
    static var panelUndo: String { LuskoToolWords.text("Undo") }
    static var panelLastFix: String { LuskoToolWords.text("Last fix") }
    static var panelBefore: String { LuskoToolWords.text("Before") }
    static var panelAfter: String { LuskoToolWords.text("After") }
    static var panelAddToDictionary: String { LuskoToolWords.text("Add to dictionary") }
    static func panelAddWord(_ word: String) -> String { String(format: LuskoToolWords.text("Add \u{201C}%@\u{201D} to dictionary"), word) }
    static var panelUndoUnavailable: String { LuskoToolWords.text("Undo works right after a fix, in the app where it was made.") }
    static var panelUndoFailed: String { LuskoToolWords.text("Strike could not undo that safely. Use \u{2318}Z in the app.") }
    static var panelEngineRulesOnly: String { LuskoToolWords.text("Rules only. Download the language model in Lusko settings, AI Models, to make fixes smarter.") }
    static var panelEngineNoModel: String { LuskoToolWords.text("Rules only until the language model is downloaded.") }
    static var panelEngineReady: String { LuskoToolWords.text("Language model ready") }
    static var panelEngineLoaded: String { LuskoToolWords.text("Language model loaded") }
    /// The kind of the last fix, on its chip. Nil when the edits are of no kind a person would name.
    static func fixKind(_ kinds: [LuskoWriterEdit.Kind]) -> String? {
        if kinds.contains(.spelling) { return LuskoToolWords.text("Spelling") }
        if kinds.contains(where: { $0.changesWords }) { return LuskoToolWords.text("Grammar") }
        if kinds.contains(.comma) || kinds.contains(.endMark) { return LuskoToolWords.text("Punctuation") }
        if kinds.contains(.capital) { return LuskoToolWords.text("Capital letter") }
        return nil
    }
    static var appearanceNoteHeader: String { LuskoToolWords.text("Note") }
    static var appearanceLineHeader: String { LuskoToolWords.text("Line") }
    static var appearanceThickness: String { LuskoToolWords.text("Thickness") }
    static var appearanceSweep: String { LuskoToolWords.text("Sweep") }
    static var appearanceHold: String { LuskoToolWords.text("Hold") }
    static var appearanceFade: String { LuskoToolWords.text("Fade") }
    static var appearanceNoteStays: String { LuskoToolWords.text("Note stays for") }
    static var appearanceEaseOut: String { LuskoToolWords.text("Ease out the sweep") }
    static var appearanceOpacityLight: String { LuskoToolWords.text("Opacity, light") }
    static var appearanceOpacityDark: String { LuskoToolWords.text("Opacity, dark") }
    static var appearanceSlowMotion: String { LuskoToolWords.text("Slow motion ×8") }
    static var appearancePreview: String { LuskoToolWords.text("Preview on screen") }
    static var appearanceReplay: String { LuskoToolWords.text("Replay") }
    static var appearanceReset: String { LuskoToolWords.text("Reset to defaults") }
    static var appearanceSampleLead: String { LuskoToolWords.text("Did you ") }
    static var appearanceSampleTypo: String { LuskoToolWords.text("recieve") }
    static var appearanceSampleFixed: String { LuskoToolWords.text("receive") }
    static var appearanceSampleTail: String { LuskoToolWords.text(" the new mix") }
    static func appearanceTiming(_ tuning: LuskoWriterStrikeLine.Tuning, opacity: Double) -> String {
        func ms(_ seconds: TimeInterval) -> String { "\(Int((seconds * 1000).rounded())) ms" }
        let parts = [String(format: LuskoToolWords.text("Sweep %@"), ms(tuning.sweep)), String(format: LuskoToolWords.text("Hold %@"), ms(tuning.hold)),
                     String(format: LuskoToolWords.text("Fade %@"), ms(tuning.fade)),
                     String(format: LuskoToolWords.text("Opacity %.2f"), locale: Locale.current, opacity),
                     String(format: LuskoToolWords.text("%@ in total"), ms(tuning.total))]
        return parts.joined(separator: " \u{00B7} ")
    }

    // Strike's settings page and its window (docs/lusko/WPW-WRITER.md section 8)
    static var windowGroupWriting: String { LuskoToolWords.text("Writing") }
    static var windowGroupSystem: String { LuskoToolWords.text("System") }
    static var pageOverview: String { LuskoToolWords.text("Overview") }
    static var pageBehavior: String { LuskoToolWords.text("Behavior") }
    static var pageApps: String { LuskoToolWords.text("Apps") }
    static var pageDictionary: String { LuskoToolWords.text("Dictionary") }
    static var pageRewriting: String { LuskoToolWords.text("Rewriting") }
    static var pageAppearance: String { LuskoToolWords.text("Appearance") }
    static var pageModel: String { LuskoToolWords.text("Language Model") }
    static var pageRules: String { LuskoToolWords.text("Prompt and Rules") }
    /// The three section names the strip shortens; the rest fit as they are. "Appearance" set beside seven others on Lusko's
    /// narrowest page came out smaller than its neighbours, so it is "Look" there (its tooltip and VoiceOver keep "Appearance").
    static var pageAppearanceShort: String { LuskoToolWords.text("Look") }
    static var pageModelShort: String { LuskoToolWords.text("Model") }
    static var pageRulesShort: String { LuskoToolWords.text("Rules") }
    static var openStrike: String { LuskoToolWords.text("Open Strike\u{2026}") }
    /// The dropdown's way to Strike's settings, beside Open Strike.
    static var panelSettings: String { LuskoToolWords.text("Settings\u{2026}") }
    static var openSystemSettings: String { LuskoToolWords.text("Open System Settings") }
    static var hostKeyboardSettings: String { LuskoToolWords.text("Open Keyboard Settings") }
    static var windowBringAllToFront: String { LuskoToolWords.text("Bring All to Front") }
    static var statusOn: String { LuskoToolWords.text("On") }
    static var statusPaused: String { LuskoToolWords.text("Paused") }
    static var statusOff: String { LuskoToolWords.text("Off") }
    static var statusNeedsAccess: String { LuskoToolWords.text("Needs access") }
    static var overviewOffDetail: String { LuskoToolWords.text("Turn it on with the switch above.") }
    static var overviewPausedDetail: String { LuskoToolWords.text("Resume it here or in the Lusko panel.") }
    static var overviewLastUsedApp: String { LuskoToolWords.text("Last used app") }
    static var overviewMode: String { LuskoToolWords.text("Mode") }
    static var overviewProfile: String { LuskoToolWords.text("Rewrite profile") }
    static var overviewNoFix: String { LuskoToolWords.text("No fix to show. Strike keeps today\u{2019}s fixes in memory only.") }
    static func overviewUndoLine(_ app: String) -> String { String(format: LuskoToolWords.text("Undo from the Lusko menu or with \u{2318}Z in %@"), app) }

    // The Today record (Lusko app windows, docs/design/apps, "Strike")
    static var today: String { LuskoToolWords.text("Today") }
    static func todayFixes(_ count: Int) -> String { LuskoToolWords.text(count == 1 ? "fix today" : "fixes today") }
    static var todayUndone: String { LuskoToolWords.text("you undid") }
    static func todayRewrites(_ count: Int) -> String { LuskoToolWords.text(count == 1 ? "rewrite" : "rewrites") }
    static var todayPrivacy: String { LuskoToolWords.text("Everything runs on this Mac.\nNothing you type is sent anywhere.") }
    static var todayMemory: String { LuskoToolWords.text("Kept in memory only. Cleared when Strike pauses, the Mac locks or Lusko quits.") }
    static var todayEmpty: String { LuskoToolWords.text("No fixes yet today") }
    static var todayEmptyDetail: String { LuskoToolWords.text("As you type in other apps, each fix shows up here: the word Strike struck, then what it became.") }
    static func todayForgotten(_ time: String) -> String {
        String(format: LuskoToolWords.text("Fixes before %@ are not listed. Strike forgets the text when it pauses, the Mac locks or Strike is turned off."), time)
    }
    static var todayYouUndid: String { LuskoToolWords.text("You undid this") }
    static var todayRewriteTag: String { LuskoToolWords.text("Rewrite") }
    static var todayKeepSpelling: String { LuskoToolWords.text("Keep my spelling") }
    static func todayKeepSpellingHelp(_ word: String) -> String {
        String(format: LuskoToolWords.text("Add \u{201C}%@\u{201D} to your dictionary, so Strike leaves it alone"), word)
    }
    static func todayKept(_ word: String) -> String { String(format: LuskoToolWords.text("\u{201C}%@\u{201D} is in your dictionary"), word) }
    static func todayUndoHint(_ app: String) -> String { String(format: LuskoToolWords.text("\u{2318}Z in %@ undoes this"), app) }
    static var todayAppsHeader: String { LuskoToolWords.text("How Strike acts in each app") }
    static func todayAllApps(_ count: Int) -> String { String(format: LuskoToolWords.text("All %d apps"), count) }
    static var todayShortcutsHeader: String { LuskoToolWords.text("Shortcuts and spelling") }
    static var todayFixSelection: String { LuskoToolWords.text("Fix the selection") }
    static var todayRewriteSelection: String { LuskoToolWords.text("Rewrite the selection") }
    static var todayDictionary: String { LuskoToolWords.text("Your dictionary") }
    static func todayWords(_ count: Int) -> String { count == 1 ? LuskoToolWords.text("1 word") : String(format: LuskoToolWords.text("%d words"), count) }
    static var todayModelOnMac: String { LuskoToolWords.text("On this Mac") }
    static var todayModelRulesOnly: String { LuskoToolWords.text("Rules only") }
    static var todayNoShortcut: String { LuskoToolWords.text("None") }
    static var todaySettings: String { LuskoToolWords.text("Strike settings") }
    static var overviewHealth: String { LuskoToolWords.text("Health") }
    static var healthAccessibility: String { LuskoToolWords.text("Accessibility") }
    static var healthAllowed: String { LuskoToolWords.text("Allowed") }
    static var healthNotAllowed: String { LuskoToolWords.text("Not allowed") }
    static var healthLogs: String { LuskoToolWords.text("Logs") }
    static var healthLogsDetail: String { LuskoToolWords.text("For a bug report. Nothing you type is in them.") }
    static var healthLogsSave: String { LuskoToolWords.text("Save to Desktop") }
    static func healthLogsSaved(_ fileName: String) -> String { String(format: LuskoToolWords.text("Saved %@ to the Desktop."), fileName) }
    static var healthLogsNone: String { LuskoToolWords.text("Strike has not written any logs yet.") }
    static func healthLogsFailed(_ reason: String) -> String {
        String(format: LuskoToolWords.text("Strike could not save the logs. %@"), reason) + (reason.hasSuffix(".") ? "" : ".")
    }
    static var rewriteInstruction: String { LuskoToolWords.text("Instruction") }
    static var rewriteApplyWithoutKey: String { LuskoToolWords.text("Apply without a key") }
    static var rulesPrompt: String { LuskoToolWords.text("Prompt") }
    static var rulesEdited: String { LuskoToolWords.text("Edited") }
    static var rulesOff: String { LuskoToolWords.text("Off") }
    static var rulesPromptReset: String { LuskoToolWords.text("Reset to default") }
    static var rulesPromptDetail: String { LuskoToolWords.text("Sent to the model with every sentence. A change applies to the next sentence you type. Empty means the default.") }
    static func rulesFraming(_ sentence: String) -> String { String(format: LuskoToolWords.text("Strike adds after your prompt: %@"), sentence) }
    static var rulesHeader: String { LuskoToolWords.text("Checks on the model\u{2019}s answer") }
    static var rulesChecksReset: String { LuskoToolWords.text("Turn all on") }
    static var rulesSizeHeader: String { LuskoToolWords.text("Apply or offer") }
    static var rulesThresholdLabel: String { LuskoToolWords.text("Apply by itself up to") }
    static func rulesThresholdDetail(minimumWords: Int) -> String {
        String(format: LuskoToolWords.text("The share of a sentence\u{2019}s words a fix may change. A bigger fix, over %d words, is offered instead of applied."), minimumWords)
    }
    static var rulesSafety: String { LuskoToolWords.text("Always on: secure fields, undo, the checks before every write, and the apps Strike stays out of.") }
    static var rulesResetAll: String { LuskoToolWords.text("Reset all") }
    static var rulesEngineOff: String { LuskoToolWords.text("The language model is not running, so the prompt and checks change nothing right now. Strike is using rules only.") }
    static var rulesOpenModel: String { LuskoToolWords.text("Change model") }
    static var rulesTryHeader: String { LuskoToolWords.text("Try a sentence") }
    static var rulesTryDetail: String { LuskoToolWords.text("Asks the model with the prompt above, then applies the checks. Nothing is typed anywhere.") }
    static var rulesTryPlaceholder: String { LuskoToolWords.text("Type a sentence with a mistake in it") }
    static var rulesTry: String { LuskoToolWords.text("Try") }
    static var rulesTryAgain: String { LuskoToolWords.text("Try again") }
    static var rulesTryAsking: String { LuskoToolWords.text("Asking the model\u{2026}") }
    static var rulesTryModel: String { LuskoToolWords.text("Model") }
    static var rulesTryStrike: String { LuskoToolWords.text("Strike") }
    static var rulesTryNoEngine: String { LuskoToolWords.text("Trying a sentence needs the language model.") }
    static var rulesTryNothing: String { LuskoToolWords.text("Type a sentence with letters in it.") }
    static var rulesTryNoAnswer: String { LuskoToolWords.text("The model did not answer in time. Try again in a moment.") }
    static var rulesTryUnreadable: String { LuskoToolWords.text("The model\u{2019}s answer was not a sentence Strike could read. A prompt that changes the reply format does this.") }
    static var rulesTryStale: String { LuskoToolWords.text("Earlier prompt") }
    static func rulesTryTookOut(_ change: String) -> String { String(format: LuskoToolWords.text(" took out %@."), change) }
    static var rulesVerdictApplies: String { LuskoToolWords.text("Applies") }
    static var rulesVerdictOffered: String { LuskoToolWords.text("Offered") }
    static var rulesVerdictUnchanged: String { LuskoToolWords.text("No change") }
    static var rulesVerdictIgnored: String { LuskoToolWords.text("Ignored") }

    // "Add to dictionary" offer, WPW-8 (the second revert of the same word)
    static func offerTitle(_ word: String) -> String { String(format: LuskoToolWords.text("Keep \u{201C}%@\u{201D} as you typed it?"), word) }
    static var offerDetail: String { LuskoToolWords.text("You undid that fix twice.") }
    static var offerAdd: String { LuskoToolWords.text("Add to dictionary") }
    static var offerDismiss: String { LuskoToolWords.text("Not now") }
    static func offerDone(_ word: String) -> String { todayKept(word) }

    // Return-time HUD (WPW-5)
    /// "Fixed: What does this do?" with the line cut to a readable length (never the whole message).
    /// `before` is the text as typed: a fix can sit well above the end of a message, and the tail alone would call an untouched sentence fixed.
    static func hudFixed(_ line: String, from before: String? = nil) -> String {
        String(format: LuskoToolWords.text("Fixed: %@"), hudExcerpt(before.map { changedPart(of: line, from: $0) } ?? line))
    }
    static var hudAskDetail: String { LuskoToolWords.text("Return to send \u{00B7} \u{2318}Z to revert") }
    static var hudSentDetail: String { LuskoToolWords.text("Sent with the fix") }
    static var hudRevertDetail: String { LuskoToolWords.text("\u{2318}Z to revert") }
    static var hudUndone: String { LuskoToolWords.text("Restored what you typed") }
    static var hudUndoneDetail: String { LuskoToolWords.text("Strike reverted its fix") }

    // Manual mode HUD (WPW-6)
    static var hudManualWorking: String { LuskoToolWords.text("Strike is fixing\u{2026}") }
    static var hudManualWorkingDetail: String { LuskoToolWords.text("Esc to cancel") }
    static var hudManualClean: String { LuskoToolWords.text("Nothing to fix") }
    static var hudManualCleanDetail: String { LuskoToolWords.text("Strike found nothing to change") }
    static var hudManualUndoDetail: String { LuskoToolWords.text("\u{2318}Z to undo") }
    static var hudManualProblem: String { LuskoToolWords.text("Strike did not change anything") }
    static func hudManualFixed(edits: Int) -> String {
        edits == 1 ? LuskoToolWords.text("Fixed 1 thing") : String(format: LuskoToolWords.text("Fixed %d things"), edits)
    }
    static var hudPaused: String { LuskoToolWords.text("Strike is paused") }
    static var hudPausedDetail: String { LuskoToolWords.text("Resume it in the Lusko panel") }
    /// The rewrite offer's second line: "⌥⇥ to accept · keep typing to dismiss" (design section 2.1, with the configured key).
    static func hudOfferDetail(key: String) -> String {
        key.isEmpty ? LuskoToolWords.text("Keep typing to dismiss") : String(format: LuskoToolWords.text("%@ to accept \u{00B7} keep typing to dismiss"), key)
    }

    /// The sentences of `line` that differ from `other`; a long one is cut just past the change, for `hudExcerpt` to cut the front of.
    static func changedPart(of line: String, from other: String) -> String {
        let new = Array(line), old = Array(other)
        guard new != old, !new.isEmpty else { return line }
        var head = 0, tail = 0
        while head < min(new.count, old.count), new[head] == old[head] { head += 1 }
        while tail < min(new.count, old.count) - head, new[new.count - 1 - tail] == old[old.count - 1 - tail] { tail += 1 }
        let changeStart = min(head, new.count - 1)
        let changeEnd = max(changeStart + 1, new.count - tail)
        func endsSentence(_ i: Int) -> Bool {
            new[i].isNewline || (".!?".contains(new[i]) && (i + 1 == new.count || new[i + 1].isWhitespace))
        }
        let start = (0..<changeStart).last(where: endsSentence).map { $0 + 1 } ?? 0
        let end = ((changeEnd - 1)..<new.count).first(where: endsSentence).map { $0 + 1 } ?? new.count
        let cut = min(end, max(changeEnd + 20, start + 59))
        let part = String(new[start..<cut]).trimmingCharacters(in: .whitespacesAndNewlines)
        return cut < end ? part + "\u{2026}" : part
    }

    static func hudExcerpt(_ line: String, limit: Int = 60) -> String {
        let flat = line.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        guard flat.count > limit else { return flat }
        return "\u{2026}" + String(flat.suffix(limit))
    }
}
