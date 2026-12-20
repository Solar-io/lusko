// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-3 (docs/lusko/WPW-WRITER.md §3.3, §8). Strike as a Lusko feature. Strike is the name a person
// sees; the Swift types and the settings page id (`writer`) keep the plan's names.
//
// TEST-LINKED (build.sh's `Features/*/*.swift`): names only what the test binary links. The `sync()` witness
// lives in `Live/LuskoWriterService.swift` and the settings page in `Surface/`, both app-only.
//
// The enable key is the master switch, so upstream's Permissions tab names Strike as an Accessibility user only
// while it is installed AND switched on. The panel section (WPW-8) is claimed here and drawn in `Surface/`; a
// descriptor claim without a `LuskoPanelSurface` conformance fails `--config-validate`.

import Carbon.HIToolbox
import Foundation

enum LuskoWriterFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "writer",
        group: .mouseKeyboard,
        symbolName: "text.badge.checkmark",
        title: LuskoWriterStrings.title,
        summary: LuskoWriterStrings.summary,
        enabledKeys: [LuskoWriterDefaults.enabledKey],
        // The active event tap and the AX reads/writes (WPW-4). Input Monitoring is not needed.
        permissions: [.accessibility],
        energy: .idle,
        // Ships UNINSTALLED: a feature that watches keys is chosen by the person it watches.
        availableByDefault: false,
        // MUST equal the feature id (see LuskoCameraMicFeature).
        settingsPageID: "writer",
        // The panel section is a CLAIM made good by `Surface/LuskoWriterPanelSection.swift` (WPW-8).
        panelSectionID: "writer",
        isInstanced: false)
}

enum LuskoWriterDefaults {
    static let enabledKey = "mixer.writer.enabled"
    static let defaultModeKey = "mixer.writer.defaultMode"
    static let askKey = "mixer.writer.ask"
    static let t2EnabledKey = "mixer.writer.t2Enabled"
    static let t3PauseKey = "mixer.writer.t3PauseSeconds"
    static let hotkeyKey = "mixer.writer.hotkey"
    static let dialectKey = "mixer.writer.dialect"
    static let hudKey = "mixer.writer.hud"
    /// `[bundle id or prefix*: mode raw value]`, the user's rules only. The shipped table is code, not data.
    static let appRulesKey = "mixer.writer.appRules"
    /// WPW-8: seconds of idleness before the language model is unloaded; 0 keeps it loaded.
    static let unloadAfterKey = "mixer.writer.unloadAfterSeconds"
    /// WPW-8 (spec 4): which language model Strike uses. Qwen3 4B is the default; Ornith 1.5 9B is "Best".
    static let modelIDKey = "mixer.writer.modelID"
    /// WPW-8: the thin red line across a replaced word. Shown only while the HUD note is on too.
    static let lineKey = "mixer.writer.line"
    /// WPW-8 (spec 4): comma insertion, off by default.
    static let commasKey = "mixer.writer.commas"
    /// WPW-8 (2026-10-25 18:50): the red line's thickness, sweep, hold, fade and ease-out, adjustable on the Appearance page.
    static let lineThicknessKey = "mixer.writer.line.thickness"
    /// Seconds the small "Fixed" note stays on screen (6 to 30).
    static let noteSecondsKey = "mixer.writer.noteSeconds"
    static let lineSweepKey = "mixer.writer.line.sweep"
    static let lineHoldKey = "mixer.writer.line.hold"
    static let lineFadeKey = "mixer.writer.line.fade"
    static let lineEaseOutKey = "mixer.writer.line.easeOut"
    static let lineOpacityLightKey = "mixer.writer.line.opacityLight"
    static let lineOpacityDarkKey = "mixer.writer.line.opacityDark"
    /// RW3: automatic sentence rewrite on/off (default on; a profile still has to allow it, see `LuskoWriterStrikeSentence.autoApplies`).
    static let rewriteAutoKey = "mixer.writer.rewrite.auto"
    /// RW3: seconds of idle after a finished sentence before the automatic rewrite starts (Charm's 1.5 s, a starting value).
    static let rewriteIdleKey = "mixer.writer.rewrite.idleSeconds"
    static let rewriteIdleRange = 0.5...4.0
    static let defaultRewriteIdle: TimeInterval = 1.5
    /// RW3: the double-tap window for a modifier hotkey (default 300 ms, plan section 7 decision 1).
    static let doubleTapWindowKey = "mixer.writer.doubleTap.window"
    /// RW3: per-profile 'apply without a key' switches, profile id -> Bool. Missing ids take the default (Improve on, others off).
    static let rewriteAutoApplyKey = "mixer.writer.rewrite.autoApply"
    /// RW3: the manual rewrite hotkey (default Control-Option-Command-R), the Strike on/off hotkey (none by default), and whether a
    /// manual rewrite shows its result to be accepted first. Stored as `LuskoWriterHotkeyBinding` strings.
    static let rewriteHotkeyKey = "mixer.writer.rewriteHotkey"
    static let toggleHotkeyKey = "mixer.writer.toggleHotkey"
    /// Decision 9: the key that accepts a pending rewrite offer (default Option-Tab; a chord or a double tap).
    static let acceptHotkeyKey = "mixer.writer.acceptHotkey"
    static let defaultAcceptHotkey = GlobalShortcut(keyCode: Int64(kVK_Tab), modifiers: [.option])
    static let rewritePreviewKey = "mixer.writer.rewrite.preview"
    /// Sentence review (default) or the earlier per-word mechanism, and the sentence review's own knobs.
    static let automaticModeKey = "mixer.writer.automaticMode"
    static let reviewFallbackKey = "mixer.writer.review.fallbackRules"
    /// STRIKE_LATENCY A2: a fix may be written while the person keeps typing the next sentence (their keys wait for the write). Default on.
    static let writeWhileTypingKey = "mixer.writer.review.writeWhileTyping"
    /// Per-app "Enable accessibility in this app" (bundle id -> on/off). A missing id takes `LuskoWriterAXOptIn.defaultOn`.
    static let axOptInKey = "mixer.writer.axOptIn"
    /// How a replacement goes over the selected span in a Chromium or Electron app: "keys" (typed) or "paste" (Cmd-V, clipboard restored).
    static let chromiumWriteKey = "mixer.writer.chromiumWrite"
    static let defaultRewriteHotkey = GlobalShortcut(keyCode: Int64(kVK_ANSI_R), modifiers: [.control, .option, .command])

    /// Where a hotkey's binding is stored.
    static func storageKey(for action: LuskoWriterHotkeyAction) -> String {
        switch action {
        case .fix: return hotkeyKey
        case .rewrite: return rewriteHotkeyKey
        case .toggle: return toggleHotkeyKey
        case .accept: return acceptHotkeyKey
        }
    }

    static let allKeys = [enabledKey, defaultModeKey, askKey, t2EnabledKey, t3PauseKey, writeWhileTypingKey, hotkeyKey,
                          dialectKey, hudKey, appRulesKey, unloadAfterKey, modelIDKey, lineKey, commasKey,
                          lineThicknessKey, lineSweepKey, lineHoldKey, lineFadeKey, lineEaseOutKey,
                          lineOpacityLightKey, lineOpacityDarkKey, noteSecondsKey]

    /// What the "Unload the model after" picker offers, in seconds (0 = never). The default is the engine's own 120 s.
    static let unloadChoices: [Int] = [60, 120, 300, 600, 900, 0]
    /// 15 minutes (was 120 s): the model is loaded at launch and while the person is typing, and a cold start in the middle of a sentence
    /// is what the review cannot afford. It still unloads when nothing has asked it for a quarter of an hour.
    static let defaultUnloadAfter = 900

    /// Control-Option-Command-G (configurable, Q4). It was Control-Option-Command-V, which is Clipboard History's (and so the
    /// Organizer's) shortcut. A person who recorded a key keeps it; only the unrecorded default moved.
    static let defaultHotkey = GlobalShortcut(keyCode: Int64(kVK_ANSI_G), modifiers: [.control, .option, .command])

    /// T3 pause length: plan default 1.2 s, bounded so a typo in the store cannot disable or flood the trigger.
    static let defaultT3Pause = 1.2
    static let t3PauseRange = 0.6...5.0

    /// What `Defaults.register()` registers (through `LuskoRegistry.preferenceDefaults`). Plist primitives only.
    static func registered(localeIdentifier: String = Locale.current.identifier) -> [String: Any] {
        [enabledKey: true,
         defaultModeKey: LuskoWriterAppRules.globalDefault.rawValue,
         askKey: LuskoWriterReturnPolicy.AskMode.whenWordsChange.rawValue,
         t2EnabledKey: true,
         t3PauseKey: defaultT3Pause,
         writeWhileTypingKey: true,
         hotkeyKey: defaultHotkey.storageValue,
         dialectKey: LuskoWriterDialect.systemDefault(localeIdentifier: localeIdentifier).rawValue,
         hudKey: true,
         appRulesKey: [String: String](),
         unloadAfterKey: defaultUnloadAfter,
         modelIDKey: LuskoWriterModelManifest.defaultID,
         lineKey: true,
         commasKey: false,
         lineThicknessKey: Double(LuskoWriterStrikeLine.defaultThickness),
         lineSweepKey: LuskoWriterStrikeLine.defaultSweepSeconds,
         lineHoldKey: LuskoWriterStrikeLine.defaultHoldSeconds,
         lineFadeKey: LuskoWriterStrikeLine.defaultFadeSeconds,
         lineEaseOutKey: LuskoWriterStrikeLine.defaultEaseOut,
         lineOpacityLightKey: LuskoWriterStrikeLine.opacityLight,
         lineOpacityDarkKey: LuskoWriterStrikeLine.opacityDark,
         noteSecondsKey: LuskoWriterHUDSpec.defaultNoteSeconds]
    }
}

extension LuskoWriterDialect {
    /// British spelling for the regions that use it; American otherwise. Only the region matters here.
    static func systemDefault(localeIdentifier: String) -> LuskoWriterDialect {
        let region = Locale(identifier: localeIdentifier).region?.identifier ?? ""
        let british: Set<String> = ["GB", "IE", "AU", "NZ", "ZA", "IN", "SG", "HK"]
        return british.contains(region) ? .enGB : .enUS
    }
}

/// Strike's settings, read from a defaults store. Garbage in any key falls back to the default instead of failing.
struct LuskoWriterSettings: Equatable {
    var enabled = true
    var defaultMode = LuskoWriterAppRules.globalDefault
    var ask = LuskoWriterReturnPolicy.AskMode.whenWordsChange
    var t2Enabled = true
    var t3Pause = LuskoWriterDefaults.defaultT3Pause
    var hotkey = LuskoWriterDefaults.defaultHotkey.storageValue
    var dialect = LuskoWriterDialect.enUS
    var hud = true
    /// "Note stays for": seconds every "Fixed" note stays on screen (1 to 30).
    var noteSeconds = LuskoWriterHUDSpec.defaultNoteSeconds
    /// How long a note that waits for an answer stays: "Note stays for", but never so short it cannot be answered.
    var waitingSeconds: TimeInterval { LuskoWriterHUDSpec.waitingSeconds(noteSeconds: noteSeconds) }
    var userRules: [String: LuskoWriterMode] = [:]
    /// WPW-8: nil = keep the model loaded.
    var unloadAfter: TimeInterval? = TimeInterval(LuskoWriterDefaults.defaultUnloadAfter)
    /// WPW-8: the selected language model's id (always one this build knows).
    var modelID = LuskoWriterModelManifest.defaultID
    /// WPW-8: the strike-through line over a replaced word (also needs `hud`).
    var line = true
    /// WPW-8: comma insertion (off unless the person turns it on).
    var commas = false
    /// WPW-8: how the red line looks and moves (thickness, sweep, hold, fade, ease-out).
    var lineTuning = LuskoWriterStrikeLine.Tuning.standard
    /// RW3: the automatic sentence rewrite (L3). It still needs a profile that allows it.
    var rewriteAuto = true
    /// RW3: idle seconds after a finished sentence before the automatic rewrite starts.
    var rewriteIdle: TimeInterval = LuskoWriterDefaults.defaultRewriteIdle
    /// RW3: the double-tap window, in seconds.
    var doubleTapWindow: TimeInterval = LuskoWriterDoubleTapRecogniser.defaultWindow
    /// RW3: per-profile 'apply without a key' switches (profile id -> on or off). A missing id takes the default.
    var rewriteAutoApply: [String: Bool] = [:]
    /// RW3: the Strike hotkeys (fix, rewrite, toggle, and accept for a pending offer), each a chord, a double tap, or none.
    var hotkeyBindings = LuskoWriterHotkeyConflicts.defaults()
    /// RW3: show the manual rewrite's result and ask before it replaces the selection.
    var rewritePreview = false
    /// Automatic = review a finished sentence (default, in apps that expose their text) or the earlier per-word mechanism.
    var automaticMode = LuskoWriterAutomaticMode.sentence
    /// Seconds of quiet after the last key before an unfinished sentence of three or more words is reviewed (700 to 1200 ms).
    /// When the engine is cold or down, the review ships the typo table and the checker's settled guesses instead of nothing.
    var reviewFallbackRules = true
    /// A2: write a fix while the writer keeps typing the next sentence. Off: a key typed after the review read the field drops the fix
    /// and the sentence is asked again once typing pauses (the 10/29 rule).
    var writeWhileTyping = true
    /// Plan item 11: the per-app accessibility opt-in for Chromium and Electron apps (see `LuskoWriterAXOptIn`).
    var axOptIn: [String: Bool] = [:]

    static func load(from defaults: UserDefaults = .standard,
                     localeIdentifier: String = Locale.current.identifier) -> LuskoWriterSettings {
        var s = LuskoWriterSettings()
        func bool(_ key: String, _ fallback: Bool) -> Bool { (defaults.object(forKey: key) as? Bool) ?? fallback }
        s.enabled = bool(LuskoWriterDefaults.enabledKey, true)
        s.t2Enabled = bool(LuskoWriterDefaults.t2EnabledKey, true)
        s.hud = bool(LuskoWriterDefaults.hudKey, true)
        s.line = bool(LuskoWriterDefaults.lineKey, true)
        s.commas = bool(LuskoWriterDefaults.commasKey, false)
        s.lineTuning = LuskoWriterStrikeLine.Tuning.load(from: defaults)
        s.rewriteAuto = bool(LuskoWriterDefaults.rewriteAutoKey, true)
        if let idle = defaults.object(forKey: LuskoWriterDefaults.rewriteIdleKey) as? Double, idle.isFinite {
            s.rewriteIdle = min(max(idle, LuskoWriterDefaults.rewriteIdleRange.lowerBound), LuskoWriterDefaults.rewriteIdleRange.upperBound)
        }
        // The fix key: a chord, a double tap or none. Anything else in the store is the default chord, not "none", because the fix is the one
        // hotkey a person relies on from the first day.
        if let raw = defaults.string(forKey: LuskoWriterDefaults.hotkeyKey) {
            let stored = LuskoWriterHotkeyBinding(storage: raw)
            if stored != .none || raw.isEmpty { s.hotkeyBindings[.fix] = stored }
        }
        if defaults.object(forKey: LuskoWriterDefaults.rewriteHotkeyKey) != nil {
            s.hotkeyBindings[.rewrite] = LuskoWriterHotkeyBinding(storage: defaults.string(forKey: LuskoWriterDefaults.rewriteHotkeyKey))
        }
        if defaults.object(forKey: LuskoWriterDefaults.toggleHotkeyKey) != nil {
            s.hotkeyBindings[.toggle] = LuskoWriterHotkeyBinding(storage: defaults.string(forKey: LuskoWriterDefaults.toggleHotkeyKey))
        }
        if defaults.object(forKey: LuskoWriterDefaults.acceptHotkeyKey) != nil {
            s.hotkeyBindings[.accept] = LuskoWriterHotkeyBinding(storage: defaults.string(forKey: LuskoWriterDefaults.acceptHotkeyKey))
        }
        s.rewritePreview = bool(LuskoWriterDefaults.rewritePreviewKey, false)
        if let raw = defaults.string(forKey: LuskoWriterDefaults.automaticModeKey), let mode = LuskoWriterAutomaticMode(rawValue: raw) {
            s.automaticMode = mode
        }
        s.reviewFallbackRules = bool(LuskoWriterDefaults.reviewFallbackKey, true)
        s.writeWhileTyping = bool(LuskoWriterDefaults.writeWhileTypingKey, true)
        if let raw = defaults.dictionary(forKey: LuskoWriterDefaults.axOptInKey) { s.axOptIn = raw.compactMapValues { $0 as? Bool } }
        if let raw = defaults.dictionary(forKey: LuskoWriterDefaults.rewriteAutoApplyKey) {
            s.rewriteAutoApply = raw.compactMapValues { $0 as? Bool }
        }
        if let window = defaults.object(forKey: LuskoWriterDefaults.doubleTapWindowKey) as? Double, window.isFinite {
            s.doubleTapWindow = min(max(window, LuskoWriterDoubleTapRecogniser.windowRange.lowerBound),
                                    LuskoWriterDoubleTapRecogniser.windowRange.upperBound)
        }
        s.modelID = LuskoWriterModelManifest.with(id: defaults.string(forKey: LuskoWriterDefaults.modelIDKey)).id
        if let mode = LuskoWriterMode.parse(defaults.string(forKey: LuskoWriterDefaults.defaultModeKey)),
           LuskoWriterMode.globalChoices.contains(mode) {
            s.defaultMode = mode
        }
        if let raw = defaults.string(forKey: LuskoWriterDefaults.askKey),
           let ask = LuskoWriterReturnPolicy.AskMode(rawValue: raw) {
            s.ask = ask
        }
        if let pause = defaults.object(forKey: LuskoWriterDefaults.t3PauseKey) as? Double, pause.isFinite {
            s.t3Pause = min(max(pause, LuskoWriterDefaults.t3PauseRange.lowerBound), LuskoWriterDefaults.t3PauseRange.upperBound)
        }
        if let raw = defaults.string(forKey: LuskoWriterDefaults.hotkeyKey), GlobalShortcut(storageValue: raw) != nil {
            s.hotkey = raw
        }
        s.dialect = defaults.string(forKey: LuskoWriterDefaults.dialectKey).flatMap { LuskoWriterDialect(rawValue: $0) }
            ?? LuskoWriterDialect.systemDefault(localeIdentifier: localeIdentifier)
        s.userRules = LuskoWriterAppRules.parseUserRules(defaults.dictionary(forKey: LuskoWriterDefaults.appRulesKey))
        s.noteSeconds = LuskoWriterHUDSpec.noteSeconds(defaults)
        // Only a value the picker offers is honoured; anything else is the default, so a typo cannot pin the model in memory.
        if let seconds = defaults.object(forKey: LuskoWriterDefaults.unloadAfterKey) as? Int,
           LuskoWriterDefaults.unloadChoices.contains(seconds) {
            s.unloadAfter = seconds == 0 ? nil : TimeInterval(seconds)
        }
        return s
    }

    /// What Strike does in the frontmost app. The master switch is the first gate: off means off everywhere.
    func resolve(bundleID: String, secureInput: Bool, ownWindowKey: Bool, autoDowngraded: Bool,
                 ownBundleID: String) -> LuskoWriterResolution {
        guard enabled else { return LuskoWriterResolution(mode: .off, source: .masterOff) }
        return LuskoWriterAppRules.resolve(bundleID: bundleID, secureInput: secureInput, ownWindowKey: ownWindowKey,
                                           autoDowngraded: autoDowngraded, userRules: userRules,
                                           globalDefault: defaultMode, ownBundleID: ownBundleID)
    }
}
