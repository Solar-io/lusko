// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Capture+ mode palette lists all four modes (solar.io, 2026-12-12: with Screen
// recording and Copy text from screen uninstalled he saw only 1 and 4, and
// nothing said the other two existed). A mode whose feature is not installed
// keeps its slot, dimmed, with a small Add button. Its number key does not
// select it. Add installs it through the Additional applications page's own
// path and the open chooser switches to it, unless the mode could not work
// yet (a permission it needs is missing, or this Mac cannot run it); then the
// chooser closes and that page opens on the mode instead.
//
// TEST-LINKED: Foundation only, plus the test-linked feature and nav catalogs.

import Foundation

enum LuskoCaptureModes {
    enum State: Equatable {
        case ready
        case notInstalled
    }

    struct Entry: Equatable {
        let tool: ScreenCaptureTool
        let state: State
    }

    /// Every mode in key order. A mode this chooser offers is ready; one whose
    /// feature is not installed is listed dimmed. An installed mode the chooser
    /// leaves out on purpose (a selection over a running recording offers only
    /// its own tool) is not listed at all, because Add could not help there.
    static func paletteEntries(offered: [ScreenCaptureTool], listsNotInstalled: Bool = true,
                               isInstalled: (AppFeature) -> Bool = { $0.isAvailable }) -> [Entry] {
        ScreenCaptureTool.allCases.compactMap { tool in
            if offered.contains(tool) { return Entry(tool: tool, state: .ready) }
            guard listsNotInstalled else { return nil }
            return isInstalled(tool.feature) ? nil : Entry(tool: tool, state: .notInstalled)
        }
    }

    /// Whether the palette shows `tool` dimmed, with Add.
    static func isListedNotInstalled(_ tool: ScreenCaptureTool, offered: [ScreenCaptureTool],
                                     isInstalled: (AppFeature) -> Bool = { $0.isAvailable }) -> Bool {
        paletteEntries(offered: offered, isInstalled: isInstalled)
            .contains(Entry(tool: tool, state: .notInstalled))
    }

    // MARK: Add

    enum AddRoute: Equatable {
        /// Install it now and switch the open chooser to it.
        case installHere
        /// Close the chooser and open Additional applications on it.
        case openAdditionalApplications
    }

    /// What must already be granted for a mode's first capture to succeed.
    /// The chooser is only up once screen capture is allowed. Recording also
    /// needs Accessibility before it starts (`ScreenRecorderService.prepareForSelection`);
    /// its sound permissions are asked only when a track is switched on, so
    /// they do not hold Add back.
    static func permissionsToStart(_ tool: ScreenCaptureTool) -> [AppPermission] {
        switch tool {
        case .screenshot, .text: return [.screenRecording]
        case .recording: return [.screenRecording, .accessibility]
        case .color: return []
        }
    }

    /// Installing never needs a restart, so the only reasons to leave the
    /// chooser are a missing permission (the capture would end in a prompt)
    /// and a Mac that cannot run the mode (the page says why).
    static func addRoute(for tool: ScreenCaptureTool, isHardwareSupported: Bool,
                         isGranted: (AppPermission) -> Bool) -> AddRoute {
        guard isHardwareSupported, permissionsToStart(tool).allSatisfy(isGranted) else {
            return .openAdditionalApplications
        }
        return .installHere
    }

    /// The Additional applications row for a mode. Each mode is one
    /// single-feature row there, so its Install installs exactly that feature.
    static func navItemID(for tool: ScreenCaptureTool) -> String {
        LuskoNavCatalog.item(forFeature: tool.feature.rawValue)?.id ?? tool.feature.rawValue
    }

    /// What Add does, through one door.
    static func add(_ tool: ScreenCaptureTool, route: AddRoute, to installer: LuskoCaptureModeInstalling) {
        switch route {
        case .installHere:
            installer.install(navItemID: navItemID(for: tool))
        case .openAdditionalApplications:
            installer.showInAdditionalApplications(featureID: tool.feature.rawValue)
        }
    }

    /// The modes an open chooser offers once `adding` is installed: every mode
    /// it offered plus that one, in key order. Nil for any other change (a mode
    /// gone, or more than the one asked for); the chooser then closes, as it
    /// always has when availability moves under it.
    static func toolsAfterAdding(_ adding: ScreenCaptureTool, active: [ScreenCaptureTool],
                                 available: [ScreenCaptureTool]) -> [ScreenCaptureTool]? {
        guard !active.contains(adding), available.contains(adding),
              Set(available) == Set(active).union([adding]) else { return nil }
        return ScreenCaptureTool.allCases.filter(available.contains)
    }
}

/// Where Add sends a mode: the Additional applications page's install, or
/// that page itself.
protocol LuskoCaptureModeInstalling: AnyObject {
    func install(navItemID: String)
    func showInAdditionalApplications(featureID: String)
}
