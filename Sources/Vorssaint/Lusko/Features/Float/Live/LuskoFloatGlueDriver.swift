// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F v2 W3. The Accessibility side of the glue (docs/lusko/WPF-FLOAT-V2.md
// §3.3): read and write the real window's frame, and hear when it moves.
// APP-ONLY, side effects only; every decision is in `LuskoFloatGlue`.
//
// Public API only: AXUIElement, AXObserver, AXValue. No `_AXUIElementGetWindow`.

import AppKit
import ApplicationServices

@MainActor
final class LuskoFloatGlueDriver {
    let pid: pid_t
    private(set) var window: AXUIElement
    private var observer: AXObserver?

    /// The window moved, resized or was destroyed. Read the CURRENT state; the
    /// notification carries no payload worth trusting.
    var onChange: (() -> Void)?
    /// The window minimized, restored, or went away: a state change, not a frame.
    var onStateChange: (() -> Void)?

    /// Whether Accessibility says the axis can be written at all. Read once.
    let positionSettable: Bool
    let sizeSettable: Bool

    /// AX calls to a hung app block until the messaging timeout. Short, so a
    /// slow source cannot freeze the float's drag.
    private static let messagingTimeout: Float = 0.25

    init?(pid: pid_t, windowID: CGWindowID, title: String) {
        guard LuskoFloatProbe.accessibilityGranted,
              let window = LuskoFloatProbe.axWindow(pid: pid, windowID: windowID, title: title)
        else { return nil }
        self.pid = pid
        self.window = window
        AXUIElementSetMessagingTimeout(window, Self.messagingTimeout)
        positionSettable = Self.isSettable(window, kAXPositionAttribute)
        sizeSettable = Self.isSettable(window, kAXSizeAttribute)
        startObserving()
    }

    /// `invalidate()` is the teardown; the observer's refcon is unretained, so it
    /// must run before this object goes away.
    func invalidate() {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
        onChange = nil
        onStateChange = nil
    }

    // MARK: Reading

    var frame: CGRect? { LuskoFloatProbe.axFrame(of: window) }

    var isMinimized: Bool? { Self.bool(window, kAXMinimizedAttribute) }

    /// `AXFullScreen` is a documented attribute string on windows; the SDK
    /// headers carry no constant for it.
    var isFullScreen: Bool? { Self.bool(window, "AXFullScreen") }

    private static func bool(_ element: AXUIElement, _ attribute: String) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success
        else { return nil }
        return value as? Bool
    }

    private static func isSettable(_ element: AXUIElement, _ attribute: String) -> Bool {
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(element, attribute as CFString, &settable) == .success
        else { return false }
        return settable.boolValue
    }

    // MARK: Writing

    struct WriteResult {
        var positionError: AXError?
        var sizeError: AXError?
    }

    /// Writes `target`, size first so a growing window is not clamped by its old
    /// size at the new origin. Only an axis that differs from `current` is
    /// written. The caller reads the window back; an error here is a hint, the
    /// read-back is the verdict (apps accept a write and then ignore it).
    @discardableResult
    func write(_ target: CGRect, current: CGRect?, writePosition: Bool = true, writeSize: Bool = true) -> WriteResult {
        var result = WriteResult()
        if writeSize, current.map({ !LuskoFloatGlue.isSameSize($0, target) }) ?? true {
            var size = target.size
            if let value = AXValueCreate(.cgSize, &size) {
                result.sizeError = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value)
            }
        }
        if writePosition, current.map({ !LuskoFloatGlue.isSamePosition($0, target) }) ?? true {
            var origin = target.origin
            if let value = AXValueCreate(.cgPoint, &origin) {
                result.positionError = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
            }
        }
        return result
    }

    // MARK: Observing

    private static let frameNotifications = [kAXMovedNotification, kAXResizedNotification]
    private static let stateNotifications = [kAXUIElementDestroyedNotification,
                                             kAXWindowMiniaturizedNotification,
                                             kAXWindowDeminiaturizedNotification]

    private func startObserving() {
        var created: AXObserver?
        let callback: AXObserverCallback = { _, _, notification, refcon in
            guard let refcon else { return }
            let driver = Unmanaged<LuskoFloatGlueDriver>.fromOpaque(refcon).takeUnretainedValue()
            let name = notification as String
            MainActor.assumeIsolated {
                if name == kAXMovedNotification || name == kAXResizedNotification {
                    driver.onChange?()
                } else {
                    driver.onStateChange?()
                }
            }
        }
        guard AXObserverCreate(pid, callback, &created) == .success, let created else { return }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for name in Self.frameNotifications + Self.stateNotifications {
            // A window may refuse some notifications; the 1 Hz poll covers a miss.
            _ = AXObserverAddNotification(created, window, name as CFString, refcon)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
        observer = created
    }
}
