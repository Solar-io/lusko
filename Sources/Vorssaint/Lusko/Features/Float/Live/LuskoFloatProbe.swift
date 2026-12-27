// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F. Permission and window-list probes (docs/lusko/WPF-FLOAT.md §4.4.1,
// §4.10). APP-ONLY.
//
// Public API only: CGPreflightScreenCaptureAccess, CGWindowListCopyWindowInfo
// and the Accessibility API. No CGS / SLS / SkyLight symbol, and no
// `_AXUIElementGetWindow`.

import AppKit
import ApplicationServices
import CoreGraphics

enum LuskoFloatProbe {
    /// Float needs `SCScreenshotManager` (frozen mode), which is macOS 14.
    static var isSupported: Bool {
        if #available(macOS 14, *) { return true }
        return false
    }

    /// Asked BEFORE any capture call. A speculative capture "to see if it works"
    /// would raise the system prompt at a moment the user did not choose.
    static var screenRecordingGranted: Bool { CGPreflightScreenCaptureAccess() }

    static var accessibilityGranted: Bool { AXIsProcessTrusted() }

    /// The Grant button. Opens the right pane; the system prompt is only ever
    /// raised from an explicit click.
    static func openScreenRecordingSettings() {
        _ = CGRequestScreenCaptureAccess()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Window list

    /// Is the window in the on-screen list for the ACTIVE Space? A window on
    /// another Space (and a minimized or hidden one) is not composited, so it
    /// drops out of this list while its frames keep arriving tagged complete
    /// (§4.10). If the list cannot be read the answer is `true`, never a
    /// false alarm.
    static func isOnActiveSpace(_ windowID: CGWindowID) -> Bool {
        guard let list = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
        ) as? [[String: Any]] else { return true }
        return list.contains { ($0[kCGWindowNumber as String] as? CGWindowID) == windowID }
    }

    /// Does the window still exist anywhere (any Space, minimized or not)?
    static func windowExists(_ windowID: CGWindowID) -> Bool {
        guard let list = CGWindowListCopyWindowInfo(
            [.optionAll], kCGNullWindowID
        ) as? [[String: Any]] else { return true }
        return list.contains { ($0[kCGWindowNumber as String] as? CGWindowID) == windowID }
    }

    // MARK: Accessibility (optional)

    /// The system prompt for Accessibility. Only ever called from an explicit
    /// user click on a float (a click that needs it), never speculatively.
    static func requestAccessibility() {
        // macOS 27.3 shows no prompt for the request below; the shared path opens the page and the steps.
        if PermissionGuideSupport.usesProtectionOverride { return Permissions.shared.requestAccessibility() }
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    /// Is the source window minimized? Answerable only with Accessibility; with
    /// it unavailable the answer is nil and the caller treats an off-screen
    /// window as "not on this Space".
    static func isMinimized(pid: pid_t, windowID: CGWindowID, title: String) -> Bool? {
        guard accessibilityGranted, let window = axWindow(pid: pid, windowID: windowID, title: title) else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &value) == .success
        else { return nil }
        return (value as? Bool)
    }

    /// Raises the source window for real. Requests Accessibility lazily: this
    /// is the only caller that ever prompts for it.
    @discardableResult
    static func raise(pid: pid_t, windowID: CGWindowID, title: String) -> Bool {
        if !accessibilityGranted {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
            return false
        }
        NSRunningApplication(processIdentifier: pid)?.activate()
        guard let window = axWindow(pid: pid, windowID: windowID, title: title) else { return false }
        var minimized: CFTypeRef?
        if AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &minimized) == .success,
           (minimized as? Bool) == true {
            AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        return AXUIElementPerformAction(window, kAXRaiseAction as CFString) == .success
    }

    /// The window's current bounds (CG top-left global, the space AX reports
    /// in) from the window list, on any Space and minimized or not.
    static func currentFrame(of windowID: CGWindowID) -> CGRect? {
        guard let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]],
              let entry = list.first(where: { ($0[kCGWindowNumber as String] as? CGWindowID) == windowID }),
              let bounds = entry[kCGWindowBounds as String] as? NSDictionary
        else { return nil }
        return CGRect(dictionaryRepresentation: bounds)
    }

    /// The Accessibility window for `windowID`. Matched by frame, with the title
    /// as a tie-break (`LuskoFloatAXMatch`): title alone picks the wrong window
    /// when an app has several of the same name.
    static func axWindow(pid: pid_t, windowID: CGWindowID, title: String) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return nil }
        let candidates = windows.map { window in
            LuskoFloatAXMatch.Candidate(frame: axFrame(of: window), title: axTitle(of: window))
        }
        guard let index = LuskoFloatAXMatch.pick(frame: currentFrame(of: windowID), title: title,
                                                 candidates: candidates) else { return nil }
        return windows[index]
    }

    static func axTitle(of window: AXUIElement) -> String? {
        var name: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &name) == .success
        else { return nil }
        return name as? String
    }

    static func axFrame(of window: AXUIElement) -> CGRect? {
        var positionValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &positionValue) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let positionValue, let sizeValue,
              CFGetTypeID(positionValue) == AXValueGetTypeID(), CFGetTypeID(sizeValue) == AXValueGetTypeID()
        else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue as! AXValue, .cgPoint, &origin),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }
}
