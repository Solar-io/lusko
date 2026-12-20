// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F. One-shot capture for frozen mode and picker thumbnails
// (docs/lusko/WPF-FLOAT.md §4.2). APP-ONLY.
//
// Nothing here writes a file. The picture lives in memory only.

import CoreGraphics
import Foundation
import ScreenCaptureKit

/// What the picker and the controllers know about one window.
struct LuskoFloatWindowInfo: Identifiable {
    let scWindow: SCWindow
    let candidate: LuskoFloatCandidate
    let facts: LuskoFloatWindowFacts
    let appName: String
    let pid: pid_t
    let isOnScreen: Bool

    var id: UInt32 { candidate.windowID }
}

enum LuskoFloatCapture {
    /// All windows worth offering, on-screen first. `onScreenWindowsOnly: false`
    /// is required to see other Spaces; it is also the call that fails when
    /// Screen Recording is missing, so the picker and the permission state share
    /// one code path.
    static func windows(backingScale: (CGRect) -> (scale: CGFloat, displayID: UInt32, mirroring: Bool))
        async throws -> [LuskoFloatWindowInfo] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        let infos: [LuskoFloatWindowInfo] = content.windows.compactMap { window in
            guard window.windowLayer == 0,
                  let app = window.owningApplication,
                  window.frame.width >= 1, window.frame.height >= 1 else { return nil }
            let title = window.title ?? ""
            // Untitled off-screen windows are helper surfaces, not something a
            // person would pick.
            guard !title.isEmpty || window.isOnScreen else { return nil }
            let placement = backingScale(window.frame)
            let candidate = LuskoFloatCandidate(windowID: window.windowID,
                                                bundleID: app.bundleIdentifier,
                                                title: title, frame: window.frame,
                                                displayID: placement.displayID)
            let facts = LuskoFloatWindowFacts(ownerPID: app.processID,
                                              bundleID: app.bundleIdentifier,
                                              title: title, windowLayer: window.windowLayer,
                                              size: window.frame.size,
                                              displayIsMirroring: placement.mirroring)
            return LuskoFloatWindowInfo(scWindow: window, candidate: candidate, facts: facts,
                                        appName: app.applicationName, pid: app.processID,
                                        isOnScreen: window.isOnScreen)
        }
        return infos.sorted { lhs, rhs in
            if lhs.isOnScreen != rhs.isOnScreen { return lhs.isOnScreen }
            return lhs.appName.localizedCaseInsensitiveCompare(rhs.appName) == .orderedAscending
        }
    }

    /// The shared filter (§4.2). A WINDOW filter, not a display filter: it
    /// captures the window's content rather than its place on screen, so a
    /// covered window still delivers, and our own overlay can never appear in
    /// the capture.
    static func configuration(width: Int, height: Int, rate: LuskoFloatRate?) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.width = max(1, width)
        configuration.height = max(1, height)
        configuration.showsCursor = false
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.colorSpaceName = CGColorSpace.sRGB
        configuration.captureResolution = .best
        configuration.scalesToFit = true
        configuration.preservesAspectRatio = true
        configuration.ignoreShadowsSingleWindow = true
        configuration.queueDepth = 5
        if let rate {
            configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(rate.framesPerSecond))
        }
        return configuration
    }

    /// One frame. macOS 14 (`SCScreenshotManager`).
    @available(macOS 14, *)
    static func still(of window: SCWindow, width: Int, height: Int) async throws -> CGImage {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = configuration(width: width, height: height, rate: nil)
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }
}
