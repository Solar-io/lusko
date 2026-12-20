// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The `LuskoSettingsSurface` and `LuskoPanelSurface` conformances for One-time codes: the claims in its descriptor
// made good. APP-ONLY (the test glob does not descend into `Surface/`).
//
// Both surfaces draw through ONE backend: `LuskoOTPSessionBackend` over the Live service's `LuskoOTPSession`
// (Track A) and `LuskoOTPImport` / `LuskoOTPQRScanner` (Track C). There is no other backend in the app: the preview
// fake the renderer draws with lives in `Tools/lusko-otp-render/`, outside `APP_SOURCES`, so a release build cannot
// reach it.

import AppKit
import LocalAuthentication
import SwiftUI

extension LuskoOTPFeature: LuskoSettingsSurface {
    @MainActor
    static func settingsView(instanceID: String) -> AnyView {
        AnyView(LuskoOTPSettingsPage(model: LuskoOTPSettingsModel(backend: LuskoOTPSurfaceWiring.backend),
                                     navigation: LuskoOTPSurfaceWiring.navigation))
    }
}

extension LuskoOTPFeature: LuskoPanelSurface {
    @MainActor
    static func panelBody(panelSectionID: String) -> AnyView {
        AnyView(LuskoOTPPanel(model: LuskoOTPPanelModel(backend: LuskoOTPSurfaceWiring.backend),
                              navigation: LuskoOTPSurfaceWiring.navigation))
    }
}

/// Where the surfaces get their backend and their ways out to the rest of the app.
@MainActor
enum LuskoOTPSurfaceWiring {
    static let backend: LuskoOTPBackend = {
        let service = LuskoOTPService.shared
        // Belt and braces with the panel model's own hold: a prompt the session puts up keeps the panel open too.
        service.session.authenticationHold = { holding in
            if holding { LuskoMenuBarPanelHold.begin() } else { LuskoMenuBarPanelHold.end() }
        }
        return LuskoOTPSessionBackend(session: service.session, hooks: LuskoOTPSessionBackend.Hooks(
            panelDidAppear: { service.panelDidAppear() },
            panelDidDisappear: { service.panelDidDisappear() },
            copy: { service.copy(rowID: $0) },
            unavailableReason: unavailableReason,
            scan: scan,
            clearPastedLink: clearPastedLink,
            clipboardText: clipboardText))
    }()

    static let navigation = LuskoOTPNavigation(
        openSettings: { _ = LuskoNavRoute.openPage(forItemID: LuskoOTPPlacement.itemID) },
        openSettingsToAdd: {
            LuskoOTPSettingsRequest.shared.requestAddSheet()
            _ = LuskoNavRoute.openPage(forItemID: LuskoOTPPlacement.itemID)
        },
        openScreenRecordingSettings: { Permissions.shared.openScreenRecordingSettings() })

    /// The same probe the authenticator runs before a prompt, without the prompt. Only "no passcode" is a reason.
    private static func unavailableReason() -> String? {
        var error: NSError?
        guard !LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return nil }
        if case .unavailable(let reason) = LuskoOTPLiveAuthenticator.unavailable(error) { return reason }
        return nil
    }

    private static let scanner = LuskoOTPQRScanner()

    private static func scan() async -> LuskoOTPScanResult {
        await withCheckedContinuation { continuation in
            scanner.scan { result in
                switch result {
                case .scanned(let outcome): continuation.resume(returning: LuskoOTPScanResult(outcome))
                case .permissionNeeded: continuation.resume(returning: .needsScreenRecording)
                case .captureFailed: continuation.resume(returning: .captureFailed)
                case .cancelled: continuation.resume(returning: .cancelled)
                }
            }
        }
    }

    /// The clipboard's text, read on the pasteboard lane. The caller keeps it only when it is a setup link.
    private static func clipboardText() async -> String? {
        await withCheckedContinuation { continuation in
            GeneralPasteboardAccess.shared.async {
                continuation.resume(returning: NSPasteboard.general.string(forType: .string))
            }
        }
    }

    /// WPO-OTP §6.2: after a pasted link is imported, take it off the clipboard if it is still there, unchanged.
    /// On the pasteboard lane, never the main thread; the text is compared and dropped, never kept or logged.
    private static func clearPastedLink(_ text: String) {
        let pasted = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pasted.isEmpty else { return }
        GeneralPasteboardAccess.shared.async {
            let board = NSPasteboard.general
            let count = board.changeCount
            guard board.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) == pasted,
                  board.changeCount == count else { return }
            board.clearContents()
        }
    }
}
