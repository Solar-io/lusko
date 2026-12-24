// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Lusko noticed: keys into lines. A line ends with Return, Tab or a switch of app. A click or an arrow key throws it
// away, because what is on screen can no longer be known. It lives in memory only. Pure. TEST-LINKED.

import Carbon.HIToolbox
import Foundation

struct LuskoNoticedLine {
    enum Input: Equatable {
        case text(String)
        case backspace
        case end
        case discard
        case ignore

        /// Whether to ask if the focused field is a password field. Every key that adds to the line or ends it: focus
        /// can move there mid-line with no click, Tab or Return, and a switch of app then ends the line unasked.
        var asksAboutField: Bool {
            switch self {
            case .text, .end: return true
            case .backspace, .discard, .ignore: return false
            }
        }
    }

    /// What one key press means. `characters` is what the key types; `own` says Lusko posted it, and `snippetTyping`
    /// that it is Lusko putting text in.
    static func input(keyCode: Int, characters: String, command: Bool, control: Bool, option: Bool,
                      own: Bool, snippetTyping: Bool) -> Input {
        // A snippet or other text Lusko put in: what is on screen is no longer what was typed.
        if snippetTyping { return .discard }
        if own { return .ignore }
        if command || control {
            // Command-Tab is a switch of app, which ends the line.
            return command && keyCode == kVK_Tab ? .ignore : .discard
        }
        switch keyCode {
        case kVK_Return, kVK_ANSI_KeypadEnter, kVK_Tab: return .end
        case kVK_Delete: return option ? .discard : .backspace
        case kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow, kVK_Escape,
             kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown, kVK_ForwardDelete:
            return .discard
        default:
            // Function keys and the like report private-use or control characters.
            let typed = characters.unicodeScalars.filter {
                !CharacterSet.controlCharacters.contains($0) && !(0xF700...0xF8FF).contains($0.value)
            }
            return typed.isEmpty ? .ignore : .text(String(String.UnicodeScalarView(typed)))
        }
    }

    private(set) var buffer = ""
    private var app: String?
    private var tooLong = false

    /// Returns the finished line and the app it was typed in. `blocked` (secure input, an excluded app) keeps nothing.
    mutating func take(_ input: Input, app: String?, blocked: Bool) -> (text: String, app: String?)? {
        if blocked {
            clear()
            return nil
        }
        if app != self.app, !buffer.isEmpty { clear() }
        self.app = app
        switch input {
        case .text(let typed):
            if !tooLong { buffer += typed }
            if buffer.count > LuskoNoticedRules.maximumLength {
                buffer = ""
                tooLong = true
            }
        case .backspace:
            if !buffer.isEmpty { buffer.removeLast() }
        case .end:
            return finish()
        case .discard:
            clear()
        case .ignore:
            break
        }
        return nil
    }

    /// The line is over: the end key, or the app is being left.
    mutating func finish() -> (text: String, app: String?)? {
        defer { clear() }
        return buffer.isEmpty || tooLong ? nil : (buffer, app)
    }

    mutating func clear() {
        buffer = ""
        app = nil
        tooLong = false
    }
}

/// The apps that had the screen since the clipboard was last looked at: any of them may be the one that copied.
struct LuskoNoticedFrontApps {
    private var apps: Set<String> = []

    mutating func activated(_ app: String?) {
        if let app { apps.insert(app) }
    }

    /// Everything that was front since the last call. The one in front now stays for the next: it is the app being
    /// left if another comes forward before the next look.
    mutating func take(front: String?) -> Set<String> {
        activated(front)
        defer { apps = front.map { [$0] } ?? [] }
        return apps
    }
}
