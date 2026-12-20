// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G6 (matrix row C4). Window capture with or without the system drop
// shadow (docs/lusko/WPG-SHOTTR.md section 23). APP-ONLY.
//
// `ScreenshotCaptureEngine.captureWindow` calls `capture` first. With the mode at
// `system` (the default), with Capture+ not installed, or when ScreenCaptureKit
// cannot take the picture, this returns nil and upstream captures the window
// exactly as it always did. With `with` or `without`, the window is taken straight
// from ScreenCaptureKit with `ignoreShadowsSingleWindow` set accordingly; public
// API only, the same call the recorder and Float already make.
//
// WHAT IT GIVES UP. Upstream's route also composes a sheet or dialog the app has
// stacked on the window, and prefers the window server's own buffer. A shadow mode
// other than `system` takes the window alone through ScreenCaptureKit instead. That
// is the price of a mode upstream cannot express, and why `system` is the default.

import ScreenCaptureKit

enum LuskoWindowShadowHook {
    /// A mode asked for by one scripted capture (`shadow` on `capture window`). Set
    /// and cleared by `LuskoCaptureAutomation` around its window grab; nil means the
    /// Capture+ setting decides.
    @MainActor static var override: LuskoWindowShadow?

    static func capture(_ windowID: CGWindowID, scale: CGFloat) async -> (image: CGImage, scale: CGFloat)? {
        let mode: LuskoWindowShadow? = await MainActor.run {
            let service = LuskoCapturePlusService.shared
            guard service.isInstalled else { return nil }
            return override ?? service.config.windowShadow
        }
        guard let ignoresShadow = mode?.ignoresShadow, let mode else { return nil }
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let window = content.windows.first(where: { $0.windowID == windowID }) else { return nil }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        // With the shadow, the filter reports how big the picture will be; without
        // it the frame is exact and the report is not needed.
        let reported: CGRect? = ignoresShadow ? nil : SCShareableContent.info(for: filter).contentRect
        let size = mode.captureSize(frame: window.frame.size, contentRect: reported, scale: scale)
        let configuration = SCStreamConfiguration()
        configuration.width = size.width
        configuration.height = size.height
        configuration.captureResolution = .best
        configuration.showsCursor = false
        configuration.colorSpaceName = CGColorSpace.sRGB
        configuration.ignoreShadowsSingleWindow = ignoresShadow
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        else { return nil }
        return (image, scale)
    }
}
