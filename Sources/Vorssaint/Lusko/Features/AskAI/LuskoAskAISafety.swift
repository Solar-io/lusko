// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Ask AI's pure safety decisions: where Replace may write, what is pasted, how an Accessibility error counts for the password check,
// what the Command Bar hands over, and which app was in front before the menu bar opened. No AppKit or Accessibility calls here;
// the live code gathers the facts and asks these functions what to do with them.

import Foundation

// MARK: - Replace

/// What the focused element of the app is, as far as Accessibility can say.
enum LuskoAskAIFocus: Equatable, Sendable {
    case editable, terminal, unknown
}

enum LuskoAskAIReplaceRule {
    /// What a terminal is called in the languages VS Code ships. Matching folds case and diacritics (so "Terminál" matches) and is a
    /// substring match ("terminal" also covers "Terminale"). This list is not complete: a label it misses is still caught for multi-line
    /// answers in the listed editors by `allowed`, which does not depend on the focus at all.
    static let terminalWords = ["terminal", "терминал", "ターミナル", "终端", "終端機", "端末", "터미널"]

    /// Apps whose window can hold a terminal next to the text, so a multi-line paste there may run as commands. Built from the shared
    /// lists in `LuskoWriterAppRules` (code editors, with their `com.jetbrains.*` pattern, and remote or VM windows, which may show a
    /// terminal), plus the extras below. A pattern ending in `*` matches by prefix.
    static func canShowTerminal(_ bundleID: String) -> Bool {
        let shared = LuskoWriterAppRules.codeEditors + LuskoWriterAppRules.remoteAndVM
        let listed = shared.contains { pattern in
            pattern.hasSuffix("*") ? bundleID.hasPrefix(String(pattern.dropLast())) : bundleID == pattern
        }
        return listed || extraTerminalFamilies.contains { bundleID.hasPrefix($0) }
    }

    /// Extra apps with an integrated terminal, matched as families because preview and insider builds add a suffix (VSCodiumInsiders,
    /// windsurfNext). Sources, checked 2026-12-21: `com.microsoft.VSCode` and `com.google.antigravity` from the installed
    /// apps; `com.vscodium` from Homebrew's VSCodium cask data and VSCodium's own prepare_vscode.sh; `com.exafunction.windsurf` and `com.google.android.studio` from Homebrew's cask
    /// data. A wrong or missing id means that app loses the multi-line protection, so a change here needs the same check.
    static let extraTerminalFamilies: [String] = [
        "com.microsoft.VSCode",
        "com.google.antigravity",
        "com.vscodium",
        "com.exafunction.windsurf",
        "com.google.android.studio",
    ]

    /// Classifies the focused element from its role and its descriptive strings. A terminal is named as one in any of them, in any
    /// language in `terminalWords`; an editable text role that is not named as a terminal is editable; anything else is unknown.
    /// `unanswered` says one of those reads failed or timed out: the name that was not read could be the one saying "terminal", so
    /// the element is then never editable.
    static func focus(role: String?, descriptions: [String?], unanswered: Bool = false) -> LuskoAskAIFocus {
        let named = descriptions.contains { text in
            terminalWords.contains { word in
                text?.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                    .contains(word.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)) == true
            }
        }
        if named { return .terminal }
        if unanswered { return .unknown }
        switch role {
        case "AXTextArea", "AXTextField": return .editable
        default: return .unknown
        }
    }

    /// Whether a Replace may write `answer` into the focused element. Judged on the text that would actually be pasted (`sanitized`).
    /// A focus that is a terminal is withheld in every app. In an app that can show a terminal (`canShowTerminal`), Replace also needs a
    /// focus that was read and is an editable text field: an unknown one (the lookup failed or timed out, or the app does not say) could
    /// be the integrated terminal. There a multi-line paste is withheld whatever the focus says, so a terminal label this app does not
    /// recognise cannot get past that. An editor that tells Accessibility nothing about its text fields therefore gets Copy only.
    ///
    /// Leftover risk, accepted: a browser, or an app outside these lists, whose terminal has a label the word list does not know gets
    /// Replace for a multi-line answer. Blocking multi-line in every browser, or in every unidentified field, would remove Replace from
    /// webmail and most Electron apps. Browser terminals built on xterm.js carry a "Terminal input" label, which the word list catches.
    static func allowed(bundleID: String, focus: LuskoAskAIFocus, answer: String) -> Bool {
        let pasted = sanitized(answer)
        if focus == .terminal { return false }
        if canShowTerminal(bundleID) && (focus != .editable || isMultiLine(pasted)) { return false }
        return true
    }

    /// Whether the cursor is still in the field the selection came from. `same` compares the two fields and is nil when either one could
    /// not be read: an app that names no field cannot be judged here, so the other checks decide.
    static func fieldAllows(same: Bool?) -> Bool { same != false }

    /// Several lines: a newline, or a Unicode line or paragraph separator, which some terminals also treat as a line end.
    static func isMultiLine(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0 == "\n" || $0 == "\u{2028}" || $0 == "\u{2029}" }
    }

    /// The text that is pasted: control characters are removed, C1 controls included, except the newline and the tab, which a paste needs.
    /// A carriage return is removed as well, because a terminal can read it as Enter.
    static func sanitized(_ answer: String) -> String {
        String(String.UnicodeScalarView(answer.unicodeScalars.filter { scalar in
            if scalar == "\n" || scalar == "\t" { return true }
            return !(scalar.value < 0x20 || (0x7F...0x9F).contains(scalar.value))
        }))
    }
}

// MARK: - Password check

/// What one Accessibility read of the focused element gave back, reduced to the cases the password check cares about.
enum LuskoAskAIAXOutcome: Equatable, Sendable {
    /// The read worked; `subrole` is the element's subrole, nil when it has none.
    case value(subrole: String?)
    /// No focused element, or no value there: the app simply does not say, which is a normal answer.
    case noValue
    /// The app did not answer in time (Accessibility's cannotComplete).
    case cannotComplete
    /// Any other error: treated as a normal answer, the same as an unsupported attribute.
    case other
}

enum LuskoAskAIPasswordCheck {
    enum Verdict: Equatable, Sendable {
        case password, clear, inconclusive
    }

    /// One attempt, then one retry with the longer timeout. Accessibility answers a slow app late, not never.
    static let timeouts: [Float] = [0.35, 1.0]

    /// The verdict for one read. Secure event input is on, or the element is a secure text field: a password. A timeout is
    /// inconclusive, and the caller retries it. Every other answer, including an unsupported attribute or no value, is clear.
    static func verdict(secureInput: Bool, outcome: LuskoAskAIAXOutcome) -> Verdict {
        if secureInput { return .password }
        switch outcome {
        case .value(let subrole): return subrole == "AXSecureTextField" ? .password : .clear
        case .noValue, .other: return .clear
        case .cannotComplete: return .inconclusive
        }
    }

    /// Whether one read is enough. A timeout is asked again, and so is an app that names no focused element: it may only be late.
    static func settled(_ outcome: LuskoAskAIAXOutcome) -> Bool { outcome != .cannotComplete && outcome != .noValue }

    /// The verdict of all reads, in order. The last one counts, except that "no value" after a timeout does not clear the app:
    /// it never said what has the focus.
    static func verdict(of outcomes: [LuskoAskAIAXOutcome]) -> Verdict {
        guard let last = outcomes.last else { return .inconclusive }
        if last == .noValue && outcomes.contains(.cannotComplete) { return .inconclusive }
        return verdict(secureInput: false, outcome: last)
    }

    /// The copy fallback copies the selection by sending a keystroke, so it must never run in a password field. A verdict that is
    /// still inconclusive after the retry does not allow it either, and neither does secure input turning on in the meantime.
    static func copyFallbackAllowed(_ verdict: Verdict, secureInputNow: Bool) -> Bool {
        verdict == .clear && !secureInputNow
    }
}

// MARK: - Command Bar

/// What the Command Bar hands over when one of its Ask AI rows is chosen: the text it already read, and the app it came from.
struct LuskoAskAIHandoff: Equatable, Sendable {
    let text: String
    let processID: pid_t
    let bundleID: String
    let readOnly: Bool

    /// The selection the policy judges. `secureField` is not known to the bar, so the caller passes what it re-checked.
    func selection(secureField: Bool, ownBundleID: String?) -> LuskoAskAISelection {
        var selection = LuskoAskAISelection(text: text, bundleID: bundleID, readOnly: readOnly)
        selection.ownWindow = bundleID == ownBundleID
        selection.lockedApp = LuskoWriterAppRules.isLocked(bundleID)
        selection.secureField = secureField
        return selection
    }
}

/// One Ask AI row of the Command Bar's selection section. Plain data, so the catalog only maps it to a row.
struct LuskoAskAIBarRow: Equatable, Sendable {
    let action: LuskoAskAIAction
    let id: String

    /// Translate, Shorten and Explain, offered when there is text to work on and Ask AI is on.
    static func rows(hasText: Bool, featureOn: Bool) -> [LuskoAskAIBarRow] {
        guard hasText, featureOn else { return [] }
        return [
            LuskoAskAIBarRow(action: .translate, id: "selection.askAI.translate"),
            LuskoAskAIBarRow(action: .shorten, id: "selection.askAI.shorten"),
            LuskoAskAIBarRow(action: .explain, id: "selection.askAI.explain"),
        ]
    }
}

// MARK: - Menu bar

/// The app that was in front before the menu bar opened. Lusko's own activation is never recorded, so the menu row can still find the app the person was in.
struct LuskoAskAIFrontApp: Equatable, Sendable {
    private(set) var processID: pid_t = 0
    private(set) var bundleID: String = ""

    mutating func activated(processID: pid_t, bundleID: String, ownBundleID: String?) {
        guard !bundleID.isEmpty, bundleID != ownBundleID, processID > 0 else { return }
        self.processID = processID
        self.bundleID = bundleID
    }
}
