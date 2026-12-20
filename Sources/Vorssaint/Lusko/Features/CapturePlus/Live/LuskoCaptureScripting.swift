// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G4. AppleScript for Capture+ (APP-ONLY). The dictionary is the
// "Lusko Capture Suite" in `Resources/Lusko.sdef` (next to Float's); the same
// `Tools/lusko-scripting-bundle.sh` step ships it. Cocoa scripting finds these
// classes by the names the sdef gives under `<cocoa class=...>`.
//
// Each command is a thin shell: it reads its parameters, hands them to
// `LuskoCaptureAutomation`, and turns the result into a return value or an
// AppleScript error (number 1) with a plain sentence. The parsing, the gate and
// the reply text are in `LuskoCaptureCommand.swift`, which the unit tests cover.
//
// Every command is gated: Capture+ installed and "Allow scripts and Raycast"
// on, and a send also needs "Allow scripts to send". Both are off by default.

import AppKit

private extension NSScriptCommand {
    func fail(_ message: String) {
        scriptErrorNumber = 1
        scriptErrorString = message
    }

    /// Replies later, from a completion that runs on the main thread.
    func reply(_ result: Result<String, LuskoCommandError>) {
        // Hop to the next turn of the run loop: a refusal is answered before the
        // command has even returned from `performDefaultImplementation`.
        DispatchQueue.main.async {
            switch result {
            case .success(let text): self.resumeExecution(withResult: text)
            case .failure(let error):
                self.fail(error.message)
                self.resumeExecution(withResult: nil)
            }
        }
    }

    var arguments: LuskoCaptureAutomation.CaptureArguments {
        let args = evaluatedArguments ?? [:]
        return LuskoCaptureAutomation.CaptureArguments(
            delay: (args["delay"] as? NSNumber)?.intValue,
            actions: (args["then"] as? [Any])?.compactMap { $0 as? String },
            destination: args["destination"] as? String,
            windowID: (args["windowID"] as? NSNumber)?.intValue,
            app: args["app"] as? String,
            title: args["title"] as? String,
            shadow: args["shadow"] as? String,
            scroll: LuskoScrollRequest(automatic: (args["automatic"] as? NSNumber)?.boolValue,
                                       reverse: (args["reverse"] as? NSNumber)?.boolValue,
                                       heightCap: (args["heightCap"] as? NSNumber)?.intValue))
    }

    /// Runs a capture of `kind`. Scripting commands run on the main thread, and a
    /// command that has to wait suspends its execution until the reply.
    func runCapture(_ kind: LuskoCaptureKind) -> Any? {
        let arguments = self.arguments
        suspendExecution()
        MainActor.assumeIsolated {
            LuskoCaptureAutomation.shared.capture(kind: kind, arguments: arguments) { self.reply($0) }
        }
        return nil
    }

    func runNow(_ body: @MainActor () -> Result<String, LuskoCommandError>) -> Any? {
        switch MainActor.assumeIsolated(body) {
        case .success(let text): return text
        case .failure(let error):
            fail(error.message)
            return nil
        }
    }
}

@objc(LuskoCaptureAreaCommand)
final class LuskoCaptureAreaCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? { runCapture(.area) }
}

@objc(LuskoCaptureFullScreenCommand)
final class LuskoCaptureFullScreenCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? { runCapture(.fullScreen) }
}

@objc(LuskoCaptureWindowCommand)
final class LuskoCaptureWindowCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? { runCapture(.window) }
}

@objc(LuskoCaptureScrollingCommand)
final class LuskoCaptureScrollingCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? { runCapture(.scrolling) }
}

@objc(LuskoCaptureRepeatCommand)
final class LuskoCaptureRepeatCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? { runCapture(.repeatArea) }
}

@objc(LuskoCaptureSendLastCommand)
final class LuskoCaptureSendLastCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? {
        let destination = (evaluatedArguments ?? [:])["destination"] as? String
        suspendExecution()
        MainActor.assumeIsolated {
            LuskoCaptureAutomation.shared.sendLastCapture(destination: destination) { self.reply($0) }
        }
        return nil
    }
}

@objc(LuskoCaptureOpenImageCommand)
final class LuskoCaptureOpenImageCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? {
        let args = evaluatedArguments ?? [:]
        let path = directParameter as? String
        let clipboard = (args["clipboard"] as? NSNumber)?.boolValue ?? false
        let inspector = (args["inspector"] as? NSNumber)?.boolValue ?? false
        return runNow { LuskoCaptureAutomation.shared.openImage(path: path, clipboard: clipboard, inspector: inspector) }
    }
}

@objc(LuskoCaptureListDestinationsCommand)
final class LuskoCaptureListDestinationsCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? {
        runNow { LuskoCaptureAutomation.shared.listDestinations() }
    }
}

@objc(LuskoCaptureListCapturesCommand)
final class LuskoCaptureListCapturesCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? {
        let limit = ((evaluatedArguments ?? [:])["limit"] as? NSNumber)?.intValue
        return runNow { LuskoCaptureAutomation.shared.listCaptures(limit: limit) }
    }
}
