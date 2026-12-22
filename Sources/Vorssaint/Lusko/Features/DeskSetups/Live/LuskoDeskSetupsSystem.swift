// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Reading the monitors, apps and windows. APP-ONLY. Window reads go through Accessibility with a short timeout
// and run off the main thread, so one hung app cannot freeze Lusko.

import AppKit

/// One running app, captured on the main thread for the reader.
struct LuskoDeskApp: Sendable {
    let pid: pid_t
    let bundleID: String
    let name: String
    let launchTime: TimeInterval
    let isHidden: Bool
    let isLaunching: Bool
}

struct LuskoDeskReading {
    var windows: [LuskoDeskLiveWindow] = []
    var elements: [WindowLayoutWindowKey: AXUIElement] = [:]
    var minimized: Set<WindowLayoutWindowKey> = []
    var appsElsewhere: Set<String> = []
}

enum LuskoDeskSystem {
    /// Regular apps other than Lusko.
    @MainActor
    static func apps() -> [LuskoDeskApp] {
        let own = ProcessInfo.processInfo.processIdentifier
        return NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, !app.isTerminated, app.processIdentifier != own,
                  let bundleID = app.bundleIdentifier, bundleID != Bundle.main.bundleIdentifier else { return nil }
            return LuskoDeskApp(pid: app.processIdentifier, bundleID: bundleID,
                                name: app.localizedName ?? bundleID,
                                launchTime: app.launchDate?.timeIntervalSinceReferenceDate ?? 0,
                                isHidden: app.isHidden, isLaunching: !app.isFinishedLaunching)
        }
    }

    @MainActor
    static func monitors() -> [LuskoDeskMonitor] {
        let primaryHeight = Double(NSScreen.screens.first?.frame.height ?? 0)
        func topLeft(_ rect: NSRect) -> LuskoDeskRect {
            LuskoDeskRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
        }
        return NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue(),
                  let id = CFUUIDCreateString(nil, uuid) as String? else { return nil }
            return LuskoDeskMonitor(id: id, name: screen.localizedName, frame: topLeft(screen.frame),
                                    usable: topLeft(screen.visibleFrame))
        }
    }

    /// The ordinary windows of `apps`. `visibleOnly` is what saving remembers: what is on screen now.
    /// Otherwise minimized windows and those of hidden apps count too, so they can be brought back.
    static func read(_ apps: [LuskoDeskApp], visibleOnly: Bool, visibleSpaces: Set<UInt64>?) -> LuskoDeskReading {
        let onScreen = windowIDs(.optionOnScreenOnly)
        var reading = LuskoDeskReading()
        var owners: [pid_t: String] = [:]
        for app in apps {
            owners[app.pid] = app.bundleID
            if visibleOnly, app.isHidden { continue }
            let axApp = AXUIElementCreateApplication(app.pid)
            AXUIElementSetMessagingTimeout(axApp, 0.35)
            var raw: CFTypeRef?
            guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &raw) == .success,
                  let windows = raw as? [AXUIElement] else { continue }
            for window in windows {
                AXUIElementSetMessagingTimeout(window, 0.35)
                guard string(window, kAXRoleAttribute) == (kAXWindowRole as String), isOrdinary(window),
                      let windowID = AXWindowResolver.windowID(for: window) else { continue }
                let isMinimized = bool(window, kAXMinimizedAttribute)
                if visibleOnly, isMinimized || !onScreen.contains(windowID) { continue }
                let isFullScreen = bool(window, "AXFullScreen")
                guard let frame = frame(window), isMinimized || (frame.width > 80 && frame.height > 80) else { continue }
                var settable = DarwinBoolean(false)
                guard AXUIElementIsAttributeSettable(window, kAXPositionAttribute as CFString, &settable) == .success,
                      settable.boolValue || isFullScreen else { continue }
                let key = WindowLayoutWindowKey(processID: app.pid, processLaunchTime: app.launchTime,
                                                windowID: windowID)
                reading.windows.append(LuskoDeskLiveWindow(key: key, app: app.bundleID, appName: app.name,
                                                           title: string(window, kAXTitleAttribute) ?? "",
                                                           frame: frame, isFullScreen: isFullScreen))
                reading.elements[key] = window
                if isMinimized { reading.minimized.insert(key) }
            }
        }
        if !visibleOnly, let visibleSpaces {
            let listed = Set(reading.windows.map(\.key.windowID))
            for (windowID, pid) in normalWindows() where !listed.contains(windowID) {
                guard let bundleID = owners[pid],
                      SpaceWindowBridge.isParkedOnHiddenSpace(windowID, visibleSpaces: visibleSpaces) else { continue }
                reading.appsElsewhere.insert(bundleID)
            }
        }
        return reading
    }

    /// A document or app window, not a sheet, palette or dialog. A hidden app's windows read as dialogs; those
    /// have a minimize button, real dialogs do not.
    private static func isOrdinary(_ window: AXUIElement) -> Bool {
        switch string(window, kAXSubroleAttribute) {
        case "AXStandardWindow", "AXFullScreenWindow": return true
        case "AXDialog":
            var button: CFTypeRef?
            return AXUIElementCopyAttributeValue(window, kAXMinimizeButtonAttribute as CFString, &button) == .success
        default: return false
        }
    }

    private static func windowList(_ option: CGWindowListOption) -> [[String: Any]] {
        CGWindowListCopyWindowInfo([option, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    }

    private static func windowIDs(_ option: CGWindowListOption) -> Set<CGWindowID> {
        Set(windowList(option).compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value })
    }

    /// Window id and owner of every app window the window server knows, on any desktop.
    private static func normalWindows() -> [(CGWindowID, pid_t)] {
        windowList(.optionAll).compactMap { info in
            guard (info[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let id = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let width = (bounds["Width"] as? NSNumber)?.doubleValue, width > 80,
                  let height = (bounds["Height"] as? NSNumber)?.doubleValue, height > 80 else { return nil }
            return (id, pid)
        }
    }

    static func frame(_ window: AXUIElement) -> LuskoDeskRect? {
        var positionValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &positionValue) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let positionValue, let sizeValue,
              CFGetTypeID(positionValue) == AXValueGetTypeID(), CFGetTypeID(sizeValue) == AXValueGetTypeID(),
              AXValueGetValue(positionValue as! AXValue, .cgPoint, &point),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size) else { return nil }
        return LuskoDeskRect(x: point.x, y: point.y, width: size.width, height: size.height)
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private static func bool(_ element: AXUIElement, _ attribute: String) -> Bool {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return false }
        return (value as? NSNumber)?.boolValue ?? false
    }
}
