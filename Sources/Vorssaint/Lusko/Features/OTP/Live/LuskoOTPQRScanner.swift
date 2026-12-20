// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One-time codes: scan a setup QR code on screen (WPO-OTP §4.3, §6.2). App-only.
//
// This is NOT the screen-text tool. `ScreenCaptureService.route` sends decoded QR text to `ScreenTextService`, which
// copies the payload to the clipboard, and a setup QR carries the secret. This scanner runs its own region selection,
// decodes with `BarcodeDetector.decode` (which only returns strings), and hands the strings to `LuskoOTPImport`. The
// payload is never written to the pasteboard, logged or kept; the captured image is dropped as soon as it is decoded.

import AppKit
import CoreGraphics

@MainActor
final class LuskoOTPQRScanner {
    enum Result: Equatable {
        case scanned(LuskoOTPImport.ScanOutcome)
        /// Screen Recording is not granted; the system prompt was requested.
        case permissionNeeded
        case captureFailed
        case cancelled
    }

    private var selection: ScreenshotSelectionController?
    private var generation = UUID()

    var isScanning: Bool { selection != nil }

    /// Lets the user drag over a QR code. `completion` runs once, on the main actor.
    func scan(completion: @escaping @MainActor (Result) -> Void) {
        guard selection == nil, !ScreenshotSelectionController.isSessionOnScreen else {
            completion(.cancelled)
            return
        }
        // Asked of the system: nothing keeps a shared copy of the answer current.
        guard CGPreflightScreenCaptureAccess() else {
            Permissions.shared.requestScreenRecording()
            completion(.permissionNeeded)
            return
        }
        let controller = ScreenshotSelectionController(
            freeze: false, includePointer: false, showLastRegion: false, hideVorssaintWindows: true,
            purpose: LuskoOTPStrings.scanPurpose, mode: .geometry)
        let token = UUID()
        generation = token
        selection = controller
        controller.begin { [weak self] outcome in
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else { return }
                self.selection = nil
                guard case .region(let region) = outcome else {
                    if case .failed = outcome { completion(.captureFailed) } else { completion(.cancelled) }
                    return
                }
                let result = await Self.read(region)
                guard self.generation == token else { return }
                completion(result)
            }
        }
    }

    func cancel() {
        generation = UUID()
        let controller = selection
        selection = nil
        controller?.cancel()
    }

    private static func read(_ region: RecorderSupport.Region) async -> Result {
        guard let image = await ScreenshotCaptureEngine.captureDisplayRegion(
            displayID: region.displayID, pixelRect: region.pixelRect, includePointer: false,
            hideVorssaintWindows: true, protectedWindowIDs: []) else { return .captureFailed }
        let payloads = BarcodeDetector.decode(image).map(\.payload)
        return .scanned(LuskoOTPImport.interpret(payloads: payloads))
    }
}
