// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-L2. AppleScript for modules (APP-ONLY; dictionary in `Resources/Lusko.sdef`, "Lusko Modules
// Suite"). Both commands are list/open only, so neither is gated by Capture+'s "Allow scripts"
// toggle. State-changing actions stay on their own suites.

import AppKit

@objc(LuskoModulesListCommand)
final class LuskoModulesListCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? {
        MainActor.assumeIsolated {
            LuskoModulesReply.list(LuskoOpenController.shared.modules())
        }
    }
}

/// `toggle feature "keepAwake"` / `"micMute"`. State-changing, so AppleScript only (never a URL), and
/// limited to the closed `LuskoToggleFeature` list. Refuses a feature that is not installed.
@objc(LuskoToggleFeatureCommand)
final class LuskoToggleFeatureCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? {
        guard let text = directParameter as? String, let toggle = LuskoToggleFeature(name: text) else {
            scriptErrorNumber = 1
            scriptErrorString = "Unknown feature. Use keepAwake or micMute."
            return nil
        }
        return MainActor.assumeIsolated { () -> Any? in
            guard AppFeature(rawValue: toggle.appFeatureID)?.isAvailable == true else {
                scriptErrorNumber = 1
                scriptErrorString = "\(toggle.rawValue) is not installed in Lusko."
                return nil
            }
            switch toggle {
            case .keepAwake:
                let manager = KeepAwakeManager.shared
                let requested = !manager.isActive
                manager.toggle()
                return toggle.reply(requestedOn: requested)
            case .micMute:
                let service = MicMuteService.shared
                let requested = !service.isMuted
                service.setMuted(requested)
                return toggle.reply(requestedOn: requested)
            }
        }
    }
}

@objc(LuskoModulesOpenCommand)
final class LuskoModulesOpenCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? {
        guard let text = directParameter as? String, let address = LuskoModuleAddress(text: text) else {
            scriptErrorNumber = 1
            scriptErrorString = "Not a module address. Use <kind>/<id>, such as web/web.solve."
            return nil
        }
        return MainActor.assumeIsolated { () -> Any? in
            switch LuskoOpenController.shared.open(address) {
            case .opened: return address.text
            case .dropped:
                scriptErrorNumber = 1
                scriptErrorString = "Too many opens; try again in a moment."
                return nil
            case .unknown:
                scriptErrorNumber = 1
                scriptErrorString = "No available module named \(address.text)."
                return nil
            }
        }
    }
}

// MARK: Actions (Raycast "Downloader", "Measure", "Clipboard (Lusko)")
// AppleScript only: no mixer:// link exists for any of these, so a web page cannot trigger them.

/// `download url "<url>" [format mp3]`. The link is validated by LuskoDLInput; the format is the
/// closed list in LuskoDLScriptRequest. Refuses when the Downloader is off.
@objc(LuskoDownloadURLCommand)
final class LuskoDownloadURLCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? {
        let link = directParameter as? String ?? ""
        let format = evaluatedArguments?["format"] as? String
        return MainActor.assumeIsolated { () -> Any? in
            guard LuskoDLService.shared.isInstalled else {
                scriptErrorNumber = 1
                scriptErrorString = "The Downloader is not installed or is turned off in Lusko."
                return nil
            }
            switch LuskoDLScriptRequest.resolve(url: link, format: format) {
            case .failure(let failure):
                scriptErrorNumber = 1
                scriptErrorString = failure.message
                return nil
            case .success(let request):
                if let rejection = LuskoDLService.shared.add(urlText: request.url.absoluteString, format: request.format) {
                    scriptErrorNumber = 1
                    scriptErrorString = rejection.message
                    return nil
                }
                return request.url.absoluteString
            }
        }
    }
}

/// `start measuring`: opens the Measure overlay unless one is already open.
@objc(LuskoStartMeasuringCommand)
final class LuskoStartMeasuringCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? {
        MainActor.assumeIsolated { () -> Any? in
            guard LuskoMeasureService.shared.isInstalled else {
                scriptErrorNumber = 1
                scriptErrorString = "Measure is not installed in Lusko."
                return nil
            }
            LuskoMeasureService.shared.startIfIdle()
            return "measuring"
        }
    }
}

/// `show clipboard`: opens Lusko's clipboard history window.
@objc(LuskoShowClipboardCommand)
final class LuskoShowClipboardCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? {
        MainActor.assumeIsolated { () -> Any? in
            guard AppFeature.clipboardHistory.isAvailable else {
                scriptErrorNumber = 1
                scriptErrorString = "Clipboard history is not installed in Lusko."
                return nil
            }
            ClipboardHistoryService.shared.showHistoryWindow()
            return "clipboard"
        }
    }
}
