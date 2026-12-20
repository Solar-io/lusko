// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-4 (docs/lusko/WPW-WRITER.md §4.1 layer 1, §5.6). PURE and TEST-LINKED: Foundation only.
//
// The shadow buffer is the text typed since the last RESET POINT, as typed, in memory only. The tap feeds it key
// by key through `LuskoWriterInput.handle`, which is the tap callback's whole brain with the CoreGraphics parts
// taken out: tests drive it with plain structs. Three promises are pinned here:
//   * nothing is buffered unless Strike is on, not paused, not in secure input, not in an Off/Manual app, and no
//     input method is active (secure input -> zero buffered characters);
//   * every reset point in §4.1 clears the buffer;
//   * Return facts (IME, completion menu, shadow validity) are computed BEFORE the Return resets the buffer, so
//     `LuskoWriterReturnPolicy` sees what was typed, not an empty line.

import Foundation

/// macOS virtual key codes the input layer treats specially (Carbon `kVK_*`). Hardcoded because this file is
/// Foundation-only; the tests restate the same numbers independently.
enum LuskoWriterKeyCode {
    static let returnKey = 36
    static let keypadEnter = 76
    static let tab = 48
    static let delete = 51
    static let escape = 53
    static let forwardDelete = 117
    static let home = 115
    static let end = 119
    static let pageUp = 116
    static let pageDown = 121
    static let leftArrow = 123
    static let rightArrow = 124
    static let downArrow = 125
    static let upArrow = 126
    /// The Z key, for Cmd-Z (WPW-5).
    static let z = 6

    static let navigation: Set<Int> = [leftArrow, rightArrow, downArrow, upArrow, home, end, pageUp, pageDown]
    /// Keys after which a completion or suggestion menu may have taken the next Return (§5.6).
    static let menuKeys: Set<Int> = [tab, upArrow, downArrow, escape]
    static func isReturn(_ code: Int) -> Bool { code == returnKey || code == keypadEnter }
}

struct LuskoWriterShadow: Equatable {
    /// Older text is dropped past this many UTF-16 units (§4.1).
    static let capacity = 2000

    enum ResetReason: String, Equatable {
        case focusChanged, appChanged, click, navigation, forwardDelete, commandChord, returnDelivered, escape, tab
        case secureInput, disabled, ownPostedKey, nonTextKey, inputMethod
    }

    /// The key before the current one, for the "a menu may have taken the Return" signal.
    enum LastKey: Equatable { case none, character, backspace, menuKey, other }

    private(set) var text = ""
    /// False once older text has been dropped to stay under the cap.
    private(set) var startKnown = true
    private(set) var lastKey: LastKey = .none
    private(set) var resetCount = 0
    private(set) var lastReset: ResetReason?

    var utf16Count: Int { text.utf16.count }
    var isEmpty: Bool { text.isEmpty }
    /// A buffer is trustworthy for a fix only while it holds something typed since the reset point.
    var isValid: Bool { !text.isEmpty }

    mutating func append(_ typed: String) {
        text += typed
        lastKey = .character
        guard text.utf16.count > Self.capacity else { return }
        // Drop whole characters from the front, never half of one.
        while text.utf16.count > Self.capacity, !text.isEmpty { text.removeFirst() }
        startKnown = false
    }

    mutating func backspace() {
        if !text.isEmpty { text.removeLast() }
        lastKey = .backspace
    }

    mutating func reset(_ reason: ResetReason) {
        text = ""
        startKnown = true
        resetCount += 1
        lastReset = reason
        lastKey = LuskoWriterShadow.menuResets.contains(reason) ? .menuKey : .other
    }

    /// Resets caused by Tab or Escape are also the "menu may be open" signal.
    private static let menuResets: Set<ResetReason> = [.tab, .escape]

    /// Marks the key just handled as a menu-capable key that is not a reset on its own (up/down arrows reset via
    /// navigation, then become the menu signal).
    mutating func noteMenuKey() { lastKey = .menuKey }

    /// After an ask-first fix the Return was NOT sent, so the line is still on screen: the buffer is the fixed text
    /// again (WPW-5). Capped like `append`.
    mutating func restore(_ line: String) {
        text = ""
        startKnown = true
        append(line)
        lastKey = .other
    }

    /// After Strike itself types a fix (§4.1), the buffer follows the text it just put on screen.
    mutating func apply(_ plan: LuskoWriterKeyPlan) {
        guard let next = plan.applied(to: text) else { reset(.ownPostedKey); return }
        text = next
        lastKey = .other
    }

    func returnFacts(inputMethodActive: Bool) -> LuskoWriterReturnPolicy.Facts {
        LuskoWriterReturnPolicy.Facts(shadowValid: isValid,
                                      imeComposing: inputMethodActive,
                                      completionMenuVisible: lastKey == .menuKey)
    }
}

/// One keyboard or mouse event, reduced to what the shadow needs.
struct LuskoWriterKeyEvent: Equatable {
    /// `focusChanged`: the focused window or element moved without a key or a click (a new document made by a menu, a script or
    /// the app itself): whatever was typed before belongs to another field.
    enum Kind: Equatable { case keyDown, mouseDown, focusChanged }
    var kind: Kind = .keyDown
    var keyCode = 0
    var characters = ""
    var command = false
    var control = false
    /// `OwnKeyEvent.isPosted`: this process (or its snippet marker) posted the event.
    var postedByUs = false
    var shift = false
    var option = false

    /// A plain key press: none of Cmd, Ctrl, Shift or Option.
    var isUnmodified: Bool { !command && !control && !shift && !option }
}

/// Everything the brain needs to know about the moment, resolved by the tap before the call.
struct LuskoWriterInputContext: Equatable {
    /// Strike installed, master switch on, not paused. False means the tap does nothing at all.
    var active = true
    /// The mode `LuskoWriterAppRules.resolve` gave the frontmost app.
    var mode: LuskoWriterMode = .automatic
    var secureInput = false
    /// A non-ASCII-capable keyboard input source is selected (an IME may be composing, §5.6: unknown = pass).
    var inputMethodActive = false
    /// Strike posted keys itself a moment ago, so a posted key now is ours and not a snippet expansion.
    var inSelfPostWindow = false
}

struct LuskoWriterInputOutcome: Equatable {
    /// A character went into the buffer.
    var buffered = false
    /// First typing in an app whose mode is not Off: the engine may be started now (§3.2).
    var wantsPrewarm = false
    /// Set on a Return in a buffering mode: the facts and the text at that moment (WPW-5 decides what to do).
    var returnFacts: LuskoWriterReturnPolicy.Facts?
    var returnText = ""
}

enum LuskoWriterInput {
    /// Whether Strike wants its tap in the event chain at all: installed, switched on and not paused. The service
    /// adds the session and Accessibility conditions through `SessionActivitySupport.tapShouldRun`. Off or paused
    /// means no tap exists, so nothing is read, buffered or held.
    static func tapWanted(installed: Bool, masterEnabled: Bool, paused: Bool) -> Bool {
        installed && masterEnabled && !paused
    }

    /// Whether a mode keeps a shadow buffer. Manual does not (it reads the field when asked); Off never.
    static func buffers(_ mode: LuskoWriterMode) -> Bool {
        switch mode {
        case .automatic, .sentenceEnd, .endingOnly: return true
        case .manual, .off: return false
        }
    }

    @discardableResult
    static func handle(_ event: LuskoWriterKeyEvent, context: LuskoWriterInputContext,
                       shadow: inout LuskoWriterShadow) -> LuskoWriterInputOutcome {
        var outcome = LuskoWriterInputOutcome()
        // Strike off or paused: the tap sees events but remembers nothing.
        guard context.active else { shadow.reset(.disabled); return outcome }

        if event.kind == .mouseDown {
            shadow.reset(.click)
            return outcome
        }
        if event.kind == .focusChanged {
            shadow.reset(.focusChanged)
            return outcome
        }

        if event.postedByUs {
            // Our own typing right after a write is expected; anything else (a snippet expansion) makes the
            // buffer unknowable (§4.3).
            if !context.inSelfPostWindow { shadow.reset(.ownPostedKey) }
            return outcome
        }

        // Password fields: typing there stays exactly as typed and nothing of it is remembered.
        if context.secureInput { shadow.reset(.secureInput); return outcome }

        let isReturn = LuskoWriterKeyCode.isReturn(event.keyCode)
        guard buffers(context.mode) else {
            shadow.reset(.disabled)
            outcome.wantsPrewarm = context.mode != .off && !isReturn && isTextKey(event)
            return outcome
        }

        if isReturn {
            // Facts first: the Return itself is what resets the line.
            outcome.returnFacts = shadow.returnFacts(inputMethodActive: context.inputMethodActive)
            outcome.returnText = shadow.text
            shadow.reset(.returnDelivered)
            return outcome
        }
        if context.inputMethodActive { shadow.reset(.inputMethod); return outcome }
        if event.command || event.control { shadow.reset(.commandChord); return outcome }

        switch event.keyCode {
        case LuskoWriterKeyCode.delete:
            shadow.backspace()
            return outcome
        case LuskoWriterKeyCode.forwardDelete:
            shadow.reset(.forwardDelete)
            return outcome
        case LuskoWriterKeyCode.tab:
            shadow.reset(.tab)
            return outcome
        case LuskoWriterKeyCode.escape:
            shadow.reset(.escape)
            return outcome
        case let code where LuskoWriterKeyCode.navigation.contains(code):
            shadow.reset(.navigation)
            if LuskoWriterKeyCode.menuKeys.contains(code) { shadow.noteMenuKey() }
            return outcome
        default:
            break
        }

        guard isTextKey(event) else {
            if !event.characters.isEmpty { shadow.reset(.nonTextKey) }
            return outcome
        }
        shadow.append(event.characters)
        outcome.buffered = true
        outcome.wantsPrewarm = true
        return outcome
    }

    /// Characters a key produced that are real text: not empty, and not control or private-use scalars (function
    /// keys report U+F700..U+F8FF).
    static func isTextKey(_ event: LuskoWriterKeyEvent) -> Bool {
        guard !event.characters.isEmpty, !event.command, !event.control else { return false }
        return event.characters.unicodeScalars.allSatisfy { scalar in
            let v = scalar.value
            if v < 0x20 || v == 0x7F { return false }
            if (0xE000...0xF8FF).contains(v) { return false }
            return true
        }
    }
}
