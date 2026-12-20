// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The real permissions and output ports for Dictation. APP-ONLY.
//
// Pasting reuses upstream's `TransientPaste` (the Command-V post that waits for the held hotkey modifiers to come up):
// "paste" puts the words on the clipboard for the paste and puts the clipboard back afterwards; "paste and copy"
// leaves them there. Accessibility is only checked here, never asked for: the settings page has the button.

import AppKit
import ApplicationServices
import AVFoundation
import Speech

@MainActor
final class LuskoDictationSystemPermissions: LuskoDictationPermissions {
    func microphone() -> LuskoDictationPermissionState {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return .ready
        case .notDetermined: return .needsPrompt
        default: return .denied
        }
    }

    /// macOS 26's speech engine runs on this Mac with no permission (Filer's spike, 2026-11-01). Before that the
    /// recognizer needs Speech Recognition allowed.
    func speech() -> LuskoDictationPermissionState {
        if #available(macOS 26.0, *) { return .ready }
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return .ready
        case .notDetermined: return .needsPrompt
        default: return .denied
        }
    }

    func requestMicrophone(_ done: @escaping @MainActor (Bool) -> Void) {
        Permissions.shared.requestMicrophone { granted in MainActor.assumeIsolated { done(granted) } }
    }

    func requestSpeech(_ done: @escaping @MainActor (Bool) -> Void) {
        SFSpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async { MainActor.assumeIsolated { done(status == .authorized) } }
        }
    }

    var canPaste: Bool { AXIsProcessTrusted() }
}

@MainActor
final class LuskoDictationSystemOutput: LuskoDictationOutput {
    func copy(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    func paste(_ text: String, keepOnClipboard: Bool) -> Bool {
        if keepOnClipboard {
            copy(text)
            return TransientPaste.shared.pasteCurrentContents()
        }
        return TransientPaste.shared.paste(text)
    }
}
