// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F v2 W4 to W6. The side effects of the portal (docs/lusko/WPF-FLOAT-V2.md
// §3.3): raise and activate the real app, read the window stack, replay a
// click, forward a scroll. APP-ONLY; every decision is in `LuskoFloatPortal`
// and `LuskoFloatInputMap`.
//
// Public API only: AXUIElementPerformAction, NSRunningApplication, CGEvent,
// CGWindowListCopyWindowInfo. No SkyLight, no CGS.

import AppKit
import ApplicationServices

enum LuskoFloatPortalDriver {
    /// Cooperative activation, then the AX raise. Both, because activating an
    /// app does not necessarily put THIS window in front of its siblings.
    static func bringToFront(pid: pid_t, window: AXUIElement?) {
        if let window {
            if minimized(window) {
                AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            }
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        }
        guard let app = NSRunningApplication(processIdentifier: pid) else { return }
        // Lusko is an LSUIElement app with non-activating panels, so it usually
        // holds no activation to give. `ActivationHandoff` self-activates first.
        ActivationHandoff.yield(to: app)
        _ = app.activate(from: NSRunningApplication.current, options: [])
    }

    private static func minimized(_ window: AXUIElement) -> Bool {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &value) == .success
        else { return false }
        return (value as? Bool) ?? false
    }

    // MARK: Window stack

    /// On-screen windows, front to back, in CG top-left coordinates.
    static func windowStack() -> [LuskoFloatPortal.WindowEntry] {
        guard let list = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
        ) as? [[String: Any]] else { return [] }
        return list.compactMap { entry in
            guard let number = entry[kCGWindowNumber as String] as? UInt32,
                  let pid = entry[kCGWindowOwnerPID as String] as? Int32,
                  let bounds = (entry[kCGWindowBounds as String] as? NSDictionary)
                    .flatMap({ CGRect(dictionaryRepresentation: $0) })
            else { return nil }
            return LuskoFloatPortal.WindowEntry(
                id: number, pid: pid, bounds: bounds,
                layer: entry[kCGWindowLayer as String] as? Int ?? 0,
                alpha: entry[kCGWindowAlpha as String] as? Double ?? 1)
        }
    }

    // MARK: Click replay (W5)

    enum Button {
        case left
        case right
    }

    /// A full click at `point` (CG top-left global), through the HID tap, to
    /// whatever is under the pointer. The caller has already checked that it is
    /// the source window.
    static func postClick(at point: CGPoint, button: Button) {
        let (down, up, cgButton): (CGEventType, CGEventType, CGMouseButton) =
            button == .left ? (.leftMouseDown, .leftMouseUp, .left) : (.rightMouseDown, .rightMouseUp, .right)
        for type in [down, up] {
            guard let event = CGEvent(mouseEventSource: nil, mouseType: type,
                                      mouseCursorPosition: point, mouseButton: cgButton) else { continue }
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            event.post(tap: .cghidEventTap)
        }
    }

    // MARK: Scroll forwarding (W6, default off)

    /// Re-posts `original` to `pid` with its location moved to `point` (CG
    /// global) and its target window stamped (fields 91 and 92). Whether the app
    /// honours it while inactive is spike S10.
    @discardableResult
    static func postScroll(_ original: CGEvent, to pid: pid_t, at point: CGPoint, windowID: UInt32) -> Bool {
        guard let event = original.copy() else { return false }
        event.location = point
        event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(windowID))
        event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(windowID))
        event.postToPid(pid)
        return true
    }
}
