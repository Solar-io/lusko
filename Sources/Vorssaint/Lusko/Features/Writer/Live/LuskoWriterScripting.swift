// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-6 (docs/lusko/WPW-WRITER.md §8 sdef; dictionary in `Resources/Lusko.sdef`, "Lusko Strike Suite"). APP-ONLY.
// Strike's AppleScript commands. The verbs keep the plan's `writer` names; everything a person sees says Strike.
//
//   writer fix              one Manual pass on whatever is in front (the same code as the hotkey). Raycast's
//                           "Strike: Fix Text" calls this after Raycast has closed.
//   writer pause [minutes]  pause for N minutes (60 by default), the same stored deadline the tap reads.
//   writer resume
//   writer status           JSON: enabled, paused, engine state, frontmost mode. NEVER any text.
//   writer check text "<s>" the shipped pipeline on a string: no Accessibility, no clipboard, no frontmost app.
//
// State-changing commands are AppleScript only, never a mixer:// link, so a web page cannot trigger them. Every failure
// is an AppleScript error (number 1) with a plain sentence. What each reply contains is built by pure, tested code in
// `LuskoWriterScriptReply` and `LuskoWriterManualOutcome`.

import AppKit

private extension NSScriptCommand {
    func strikeFail(_ message: String) {
        scriptErrorNumber = 1
        scriptErrorString = message
    }

    /// Replies later, from the main thread: a refusal that is known at once is still answered on the next turn of the
    /// run loop, after `performDefaultImplementation` has returned.
    func strikeReply(_ result: Result<String, LuskoWriterScriptError>) {
        DispatchQueue.main.async {
            switch result {
            case .success(let text): self.resumeExecution(withResult: text)
            case .failure(let error):
                self.strikeFail(error.message)
                self.resumeExecution(withResult: nil)
            }
        }
    }
}

@MainActor
private func strikeInstalledOrMessage() -> String? {
    AppFeature.writer.isAvailable ? nil : "Strike is not installed in Lusko."
}

@objc(LuskoWriterFixCommand)
final class LuskoWriterFixCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? {
        if let message = MainActor.assumeIsolated({ strikeInstalledOrMessage() }) {
            strikeFail(message)
            return nil
        }
        suspendExecution()
        MainActor.assumeIsolated {
            LuskoWriterService.shared.fixFrontmost { outcome in
                if let json = outcome.json {
                    self.strikeReply(.success(json))
                } else {
                    self.strikeReply(.failure(LuskoWriterScriptError(outcome.errorMessage ?? "Strike could not fix the text.")))
                }
            }
        }
        return nil
    }
}

@objc(LuskoWriterPauseCommand)
final class LuskoWriterPauseCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? {
        if let message = MainActor.assumeIsolated({ strikeInstalledOrMessage() }) {
            strikeFail(message)
            return nil
        }
        switch LuskoWriterScriptReply.pauseMinutes(directParameter) {
        case .failure(let error):
            strikeFail(error.message)
            return nil
        case .success(let minutes):
            return MainActor.assumeIsolated { () -> Any? in
                let until = LuskoWriterService.shared.pause(minutes: minutes)
                return LuskoWriterScriptReply.pauseReply(until: until, minutes: LuskoWriterPause.clampMinutes(minutes))
            }
        }
    }
}

@objc(LuskoWriterResumeCommand)
final class LuskoWriterResumeCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? {
        if let message = MainActor.assumeIsolated({ strikeInstalledOrMessage() }) {
            strikeFail(message)
            return nil
        }
        MainActor.assumeIsolated { LuskoWriterService.shared.resume() }
        return LuskoWriterScriptReply.resumeReply
    }
}

@objc(LuskoWriterStatusCommand)
final class LuskoWriterStatusCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? {
        MainActor.assumeIsolated {
            var status = LuskoWriterService.shared.scriptStatus()
            if !AppFeature.writer.isAvailable { status.installed = false }
            return LuskoWriterScriptReply.statusJSON(status)
        }
    }
}

@objc(LuskoWriterCheckTextCommand)
final class LuskoWriterCheckTextCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? {
        if let message = MainActor.assumeIsolated({ strikeInstalledOrMessage() }) {
            strikeFail(message)
            return nil
        }
        let input = LuskoWriterScriptReply.checkInput(directParameter)
        guard case .text(let text) = input else {
            strikeFail(LuskoWriterScriptReply.checkInputError(input) ?? "Give the text to check.")
            return nil
        }
        let (settings, engine) = MainActor.assumeIsolated { () -> (LuskoWriterSettings, LuskoWriterEngineProcess?) in
            (LuskoWriterSettings.load(), LuskoWriterService.shared.engineForManual)
        }
        suspendExecution()
        // Off the main thread: spell checking hops back to it per call, and a cold engine start is waited for here.
        DispatchQueue.global(qos: .userInitiated).async {
            var active: LuskoWriterCompleting?
            if let engine, engine.isAvailable {
                active = engine.isReady || engine.startAndWait(timeout: 10) != nil ? engine : nil
            }
            let result = LuskoWriterScriptReply.check(text, settings: settings, spell: LuskoWriterMainThreadSpellChecker(), engine: active,
                                                       dictionary: LuskoWriterService.shared.dictionary.snapshot)
            self.strikeReply(.success(LuskoWriterScriptReply.checkJSON(result)))
        }
        return nil
    }
}
