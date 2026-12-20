// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

/// Answers the quit Apple event (System Settings' "Quit & Reopen", AppleScript
/// `quit`) so an open sheet cannot cancel it. See `ExternalQuitSupport` for why.
///
/// The quit itself is still `NSApp.terminate`, so `applicationShouldTerminate`
/// keeps its holds: the input-source restore and the uploads/downloads prompts.
final class ExternalQuitHandler: NSObject {
    static let shared = ExternalQuitHandler()

    func install() {
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleQuit(_:withReplyEvent:)),
            forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEQuitApplication))
    }

    @objc private func handleQuit(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        for (parent, sheet) in ExternalQuitSupport.sheetsToEnd(in: NSApp.windows, attachedSheet: { $0.attachedSheet }) {
            parent.endSheet(sheet, returnCode: .cancel)
            sheet.orderOut(nil)
        }
        NSApp.terminate(nil)
    }
}
