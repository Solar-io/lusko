// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io

import Foundation

/// Capture+ drives upstream's Screenshot tool, so a capture installs the tool
/// through the hub's own path when Capture+ is installed and the tool is not.
/// App-only: `FeatureRuntime` is not in the test binary; the decision itself,
/// `LuskoRegistry.needsScreenshotTool`, is.
enum LuskoScreenshotTool {
    static var ready: Bool {
        if LuskoRegistry.needsScreenshotTool(capturePlusInstalled: AppFeature.capturePlus.isAvailable,
                                             screenshotInstalled: AppFeature.screenshot.isAvailable) {
            FeatureRuntime.shared.setAvailable([.screenshot], true)
        }
        return AppFeature.screenshot.isAvailable
    }
}
