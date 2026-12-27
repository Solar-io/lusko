// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-8 (docs/lusko/WPW-WRITER.md §4.2, §8). PURE and TEST-LINKED: Foundation only. Everything the panel section and
// the Apps table SAY, decided in one place so the SwiftUI views only draw it:
//
//   * `LuskoWriterAppStatus`: the capability badge (AX / Keys / Paste) and the auto-switch reason of one app.
//   * `LuskoWriterPanelModel`: the panel section's state line, mode quick switch, Pause 1 h / Resume, last fix with Undo and
//     "Add to dictionary", and the engine line, from plain inputs (no clock, no system calls). The Strike window's toolbar and
//     Overview page read the same model, so the dropdown and the window can never disagree.
//   * `LuskoWriterFixParts`: which words of a last fix's before and after line were changed, for the struck and the bold word.
//
// The words on screen come from `LuskoWriterStrings` and say Strike, never Writer.

import Foundation

// MARK: - Apps table: capability badge and reason

enum LuskoWriterCapabilityBadge: String, Equatable {
    /// Strike edits the text through Accessibility (a write that read back correctly).
    case ax
    /// Strike types its fix as keystrokes, checked against Accessibility where it can.
    case keys
    /// The app was switched to Manual: fixes are pasted over the selection.
    case paste

    var title: String {
        switch self {
        case .ax: return LuskoWriterStrings.badgeAX
        case .keys: return LuskoWriterStrings.badgeKeys
        case .paste: return LuskoWriterStrings.badgePaste
        }
    }

    var help: String {
        switch self {
        case .ax: return LuskoWriterStrings.badgeAXHelp
        case .keys: return LuskoWriterStrings.badgeKeysHelp
        case .paste: return LuskoWriterStrings.badgePasteHelp
        }
    }
}

struct LuskoWriterAppStatus: Equatable {
    var badge: LuskoWriterCapabilityBadge?
    /// "Manual (auto-switched)" with the reason, nil when the app is not switched.
    var autoSwitchReason: String?

    var isAutoSwitched: Bool { autoSwitchReason != nil }

    /// What Strike has learned about one app. An app it has learned nothing about has no badge.
    static func status(for capability: LuskoWriterCapability) -> LuskoWriterAppStatus {
        if let reason = capability.downgradeReason {
            return LuskoWriterAppStatus(badge: .paste, autoSwitchReason: LuskoWriterStrings.appsAutoSwitched(reason))
        }
        if capability.axWrite == .yes { return LuskoWriterAppStatus(badge: .ax, autoSwitchReason: nil) }
        if capability.axRead != .unknown || capability.axWrite != .unknown || capability.keysVerified > 0 {
            return LuskoWriterAppStatus(badge: .keys, autoSwitchReason: nil)
        }
        return LuskoWriterAppStatus(badge: nil, autoSwitchReason: nil)
    }
}

// MARK: - the panel section

/// The last fix Strike made, kept in memory only (§9: cleared on pause, lock and quit).
struct LuskoWriterLastFix: Equatable {
    /// The line as typed, before the fix (spec 3: before and after live here, and only here).
    var before: String
    /// The line as fixed. Shown cut to a readable length, never stored.
    var line: String
    /// The words the fix changed, as the person typed them.
    var changedWords: [String]
    var bundleID: String
    /// A sentence rewrite from the rewrite lane rather than a word fix: the window's Today record strikes it dashed.
    var isRewrite = false
}

struct LuskoWriterPanelModel: Equatable {
    enum Tone: Equatable { case on, paused, off, needsAccess }

    struct LastFixCard: Equatable {
        var title: String
        /// Before and after, each cut to a readable tail. This row is the ONLY place the two are shown together (spec 3): there
        /// is no before/after popup while typing.
        var before: String
        var after: String
        var canUndo: Bool
        /// Words the person may add to the dictionary from here (empty hides the control).
        var addWords: [String]
        /// "Spelling", "Grammar" and so on; nil when the change is of no kind a person would name (a rewrite, say).
        var kind: String? = nil
        /// The app the fix was made in.
        var appName = ""

        var parts: LuskoWriterFixParts { LuskoWriterFixParts.parts(before: before, after: after) }
    }

    struct Input {
        var enabled = true
        var paused = false
        var pausedUntil: Date?
        var accessibilityGranted = true
        /// The app the person was last typing in (never Lusko itself) and its display name.
        var appBundleID: String?
        var appName: String?
        var resolution: LuskoWriterResolution?
        var helperPresent = false
        var modelReady = false
        var engineLoaded = false
        var lastFix: LuskoWriterLastFix?
        var undoAvailable = false
        /// The macOS autocorrect row, or nil when it should not show (off, or dismissed while it stays on).
        var hostTypingCard: LuskoWriterHostTyping.Card?
        var dictionary = LuskoWriterDictionary()
        /// "3:42 PM" in the person's locale; injected so the model stays pure.
        var timeText: (Date) -> String = { _ in "" }
        /// A bundle id's display name; injected for the same reason.
        var appDisplayName: (String) -> String = { _ in "" }
    }

    var tone: Tone
    var headline: String
    var detail: String?
    var appName: String?
    /// The mode now in force in that app; nil when there is no app yet.
    var mode: LuskoWriterMode?
    /// The quick-switch choices; empty when the person cannot change the app's mode here.
    var modeChoices: [LuskoWriterMode]
    var modeNote: String?
    var isPaused: Bool
    var pauseTitle: String
    var lastFix: LastFixCard?
    var engineLine: String
    var hostTypingCard: LuskoWriterHostTyping.Card? = nil

    /// The toolbar's tag.
    var statusTitle: String {
        switch tone {
        case .on: return LuskoWriterStrings.statusOn
        case .paused: return LuskoWriterStrings.statusPaused
        case .off: return LuskoWriterStrings.statusOff
        case .needsAccess: return LuskoWriterStrings.statusNeedsAccess
        }
    }

    /// Pause means nothing while Strike is off or cannot run.
    var showsPause: Bool { tone == .on || tone == .paused }

    /// The dropdown's mode and profile rows: none while Strike needs Accessibility, where the one thing to do is grant it.
    var showsModeRows: Bool { tone != .needsAccess && !modeChoices.isEmpty }

    /// The line under the Overview's headline. The window has a switch and a Resume of its own, so it words these two differently.
    var overviewDetail: String? {
        switch tone {
        case .off: return LuskoWriterStrings.overviewOffDetail
        case .paused: return LuskoWriterStrings.overviewPausedDetail
        case .on, .needsAccess: return detail
        }
    }

    static func make(_ input: Input) -> LuskoWriterPanelModel {
        var model = LuskoWriterPanelModel(tone: .on, headline: LuskoWriterStrings.panelOn, detail: nil, appName: input.appName,
                                          mode: input.resolution?.mode, modeChoices: [], modeNote: nil,
                                          isPaused: input.paused, pauseTitle: LuskoWriterStrings.panelPause,
                                          lastFix: nil, engineLine: engineLine(input))

        // State line, in the order the person would ask: is it on, is it paused, can it work at all.
        if !input.enabled {
            model.tone = .off
            model.headline = LuskoWriterStrings.panelOff
            model.detail = LuskoWriterStrings.panelOffDetail
        } else if input.paused {
            model.tone = .paused
            model.headline = input.pausedUntil.map { LuskoWriterStrings.panelPausedUntil(input.timeText($0)) }
                ?? LuskoWriterStrings.panelPaused
            model.pauseTitle = LuskoWriterStrings.panelResume
        } else if !input.accessibilityGranted {
            model.tone = .needsAccess
            model.headline = LuskoWriterStrings.panelNeedsAccess
            model.detail = LuskoWriterStrings.panelNeedsAccessDetail
        }

        // The frontmost app and the quick switch. Only a normal app gets a switch: a locked password manager, a secure
        // field and Strike's own windows are not the person's to change here.
        if input.enabled, let resolution = input.resolution {
            let name = input.appName ?? input.appBundleID ?? ""
            if model.tone == .on { model.detail = appLine(resolution, appName: name) }
            switch resolution.source {
            case .lockedPasswordManager, .secureInput, .ownWindow, .masterOff:
                model.modeChoices = []
            case .autoDowngrade:
                model.modeChoices = []
                model.modeNote = LuskoWriterStrings.panelAutoSwitchedNote
            case .userRule, .shippedDefault, .globalDefault:
                if let id = input.appBundleID { model.modeChoices = LuskoWriterAppRules.allowedModes(forPattern: id) }
            }
        } else if input.enabled, model.tone == .on {
            model.detail = LuskoWriterStrings.panelNoApp
        }

        if let fix = input.lastFix, input.enabled {
            model.lastFix = LastFixCard(
                title: LuskoWriterStrings.hudFixed(fix.line, from: fix.before),
                before: LuskoWriterStrings.hudExcerpt(LuskoWriterStrings.changedPart(of: fix.before, from: fix.line)),
                after: LuskoWriterStrings.hudExcerpt(LuskoWriterStrings.changedPart(of: fix.line, from: fix.before)),
                canUndo: input.undoAvailable,
                addWords: LuskoWriterDictionaryOffer.candidates(changedWords: fix.changedWords, dictionary: input.dictionary),
                kind: LuskoWriterStrings.fixKind((LuskoWriterAlignment.edits(from: fix.before, to: fix.line) ?? []).map(\.kind)),
                appName: input.appDisplayName(fix.bundleID))
        }
        model.hostTypingCard = input.enabled ? input.hostTypingCard : nil
        return model
    }

    private static func appLine(_ resolution: LuskoWriterResolution, appName: String) -> String {
        switch resolution.source {
        case .lockedPasswordManager: return LuskoWriterStrings.panelLocked(appName)
        case .secureInput: return LuskoWriterStrings.panelSecureField
        case .ownWindow: return LuskoWriterStrings.panelOwnWindow
        case .autoDowngrade: return LuskoWriterStrings.panelModeIn(LuskoWriterStrings.modeManual, appName) + " " + LuskoWriterStrings.panelAutoSwitchedShort
        case .masterOff, .userRule, .shippedDefault, .globalDefault:
            return LuskoWriterStrings.panelModeIn(resolution.mode.title, appName)
        }
    }

    private static func engineLine(_ input: Input) -> String {
        if !input.helperPresent { return LuskoWriterStrings.panelEngineRulesOnly }
        if !input.modelReady { return LuskoWriterStrings.panelEngineNoModel }
        return input.engineLoaded ? LuskoWriterStrings.panelEngineLoaded : LuskoWriterStrings.panelEngineReady
    }
}

// MARK: - the before and after line, word by word

/// A last fix's two lines cut into runs, so the changed words can be struck and bolded. In memory only, like the fix.
struct LuskoWriterFixParts: Equatable {
    struct Run: Equatable {
        var text: String
        var changed: Bool
    }

    var before: [Run]
    var after: [Run]

    /// Both lines whole when nothing can be aligned (a rewrite that changed most of the sentence). `hudExcerpt` cuts each line on its own,
    /// so two long lines can start at different letters: a difference at the very start of two excerpts is the cut, not a fix.
    static func parts(before: String, after: String) -> LuskoWriterFixParts {
        guard let aligned = LuskoWriterAlignment.edits(from: before, to: after) else {
            return LuskoWriterFixParts(before: [Run(text: before, changed: false)], after: [Run(text: after, changed: false)])
        }
        let excerpts = before.hasPrefix("\u{2026}") && after.hasPrefix("\u{2026}")
        let edits = excerpts ? aligned.filter { $0.range.lowerBound > 1 } : aligned
        let oldRanges = edits.map(\.range)
        let newRanges = edits.map { LuskoWriterStrikeLine.newRange(of: $0, among: aligned) }
        return LuskoWriterFixParts(before: runs(before, marking: oldRanges), after: runs(after, marking: newRanges))
    }

    private static func runs(_ text: String, marking ranges: [Range<Int>]) -> [Run] {
        var runs = [Run]()
        var cursor = 0
        let total = text.utf16.count
        func add(_ range: Range<Int>, changed: Bool) {
            guard !range.isEmpty else { return }
            runs.append(Run(text: LuskoWriterText.substring(text, range), changed: changed))
        }
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) where range.lowerBound >= cursor && range.upperBound <= total {
            add(cursor..<range.lowerBound, changed: false)
            add(range, changed: true)
            cursor = range.upperBound
        }
        add(cursor..<total, changed: false)
        return runs
    }
}
