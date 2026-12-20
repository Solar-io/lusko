// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F additions. AppleScript for Float (APP-ONLY). The dictionary is
// `Resources/Lusko.sdef`; `Tools/lusko-scripting-bundle.sh` copies it into the
// staged bundle and adds `OSAScriptingDefinition` to the STAGED Info.plist, so
// no upstream file is edited. Cocoa scripting finds these classes by the names
// the sdef gives under `<cocoa class=...>`, hence the explicit `@objc(...)`.
//
// Each command is a thin shell over `LuskoFloatService`; which window or float
// is meant is decided by the pure `LuskoFloatControl`. A failure sets
// `scriptErrorNumber` so `osascript` exits non-zero and prints the sentence.

import AppKit

private extension NSScriptCommand {
    func fail(_ message: String) -> Any? {
        scriptErrorNumber = 1
        scriptErrorString = message
        return nil
    }

    /// Runs `body` on the main actor and returns its result. Scripting commands
    /// are performed on the main thread already.
    func onMain<T>(_ body: @MainActor () -> T) -> T {
        MainActor.assumeIsolated(body)
    }
}

@objc(LuskoFloatListCommand)
final class LuskoFloatListCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? {
        onMain {
            let service = LuskoFloatService.shared
            guard service.isActive else { return fail(LuskoFloatStrings.scriptNotActive) }
            return LuskoFloatReply.list(service.entries())
        }
    }
}

@objc(LuskoFloatWindowsCommand)
final class LuskoFloatWindowsCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? {
        suspendExecution()
        Task { @MainActor in
            switch await LuskoFloatService.shared.pinnableWindows() {
            case .success(let entries):
                self.resumeExecution(withResult: LuskoFloatReply.windows(entries))
            case .failure(let failure):
                _ = self.fail(failure.message)
                self.resumeExecution(withResult: nil)
            }
        }
        return nil
    }
}

@objc(LuskoFloatPinCommand)
final class LuskoFloatPinCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? {
        let args = evaluatedArguments ?? [:]
        let windowID = (args["windowID"] as? NSNumber).flatMap { UInt32(exactly: $0.int64Value) }
        let app = args["app"] as? String
        let title = args["title"] as? String
        let minutes = (args["unpinAfter"] as? NSNumber)?.intValue
        suspendExecution()
        Task { @MainActor in
            let service = LuskoFloatService.shared
            let result: LuskoFloatService.PinResult
            if let windowID {
                result = await service.pin(windowID: windowID)
            } else if let app, !app.isEmpty {
                result = await service.pin(app: app, title: title)
            } else {
                result = await service.pinFrontmost()
            }
            if let id = result.floatID {
                if let minutes { service.setAutoUnpin(id, minutes: minutes) }
                self.resumeExecution(withResult: id)
            } else if case .failed(let message) = result {
                _ = self.fail(message)
                self.resumeExecution(withResult: nil)
            }
        }
        return nil
    }
}

@objc(LuskoFloatReleaseCommand)
final class LuskoFloatReleaseCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? {
        onMain {
            let service = LuskoFloatService.shared
            guard service.isActive else { return fail(LuskoFloatStrings.scriptNotActive) }
            if let id = directParameter as? String, !id.isEmpty {
                guard service.records.contains(where: { $0.id == id }) else {
                    return fail(LuskoFloatStrings.scriptNoSuchFloat)
                }
                service.remove(id)
                return id
            }
            guard let released = service.releaseFrontmostOrNewest() else {
                return fail(LuskoFloatStrings.scriptNoSuchFloat)
            }
            return released
        }
    }
}

@objc(LuskoFloatReleaseAllCommand)
final class LuskoFloatReleaseAllCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? {
        onMain {
            let service = LuskoFloatService.shared
            guard service.isActive else { return fail(LuskoFloatStrings.scriptNotActive) }
            let count = service.records.count
            service.closeAll()
            return String(count)
        }
    }
}

@objc(LuskoFloatShowCommand)
final class LuskoFloatShowCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? {
        onMain {
            let service = LuskoFloatService.shared
            guard service.isActive else { return fail(LuskoFloatStrings.scriptNotActive) }
            guard let id = directParameter as? String, service.show(id) else {
                return fail(LuskoFloatStrings.scriptNoSuchFloat)
            }
            return id
        }
    }
}
