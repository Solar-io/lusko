// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// IA track B: the SwiftUI half of an app that opens in its own window, alongside `LuskoSettingsSurface`,
// and the one place every app item in the catalog is registered with `LuskoAppLaunch`.
//
// An app's page used to be one long Settings page. It now splits: `appView()` is the app and goes to the
// window; `settingsView(instanceID:)` is the real settings and stays on the Settings page. Window sizes,
// frame names and the "a window never owns a session" rule are the pure `LuskoAppWindowRules`.
//
// Each app's handler is one of three kinds (`LuskoAppOpenPlan`): its own `LuskoAppWindow`, a window or
// panel it already had, or an action with no window (Measure, Float, Capture+). The plan's table and the
// switch below are checked against the catalog by `LuskoAppWindowTests` and by `registerAll`'s own assert.

import AppKit
import SwiftUI

/// Implemented by a Lusko feature whose app opens in a window of its own.
protocol LuskoAppSurface {
    @MainActor
    static func appView() -> AnyView
}

extension LuskoRegistry {
    static func appSurface(forID id: String) -> (any LuskoAppSurface.Type)? {
        kind(forID: id) as? any LuskoAppSurface.Type
    }
}

@MainActor
enum LuskoAppWindows {
    /// Registers a handler for every app item. Called once at launch. Returns the ids it registered, so a
    /// caller can compare them with the catalog.
    @discardableResult
    static func registerAll() -> [String] {
        LuskoAppWindow.openItemPage = openSettingsPage(forItem:)
        var registered: [String] = []
        for (id, kind) in LuskoAppOpenPlan.kinds.sorted(by: { $0.key < $1.key }) {
            guard let action = action(id: id, kind: kind) else {
                assertionFailure("no open handler for app item \(id)")
                continue
            }
            LuskoAppLaunch.register(id, action)
            registered.append(id)
        }
        let apps = Set(LuskoNavCatalog.all.filter(\.isApp).map(\.id))
        assert(Set(registered) == apps, "an app item has no open handler, or a handler has no item")
        return registered
    }

    // MARK: Handlers

    private static func action(id: String, kind: LuskoAppOpenPlan.Kind) -> LuskoAppLaunch.Action? {
        let available: () -> Bool = { LuskoOpenController.availability(id) }
        switch kind {
        case .ownWindow:
            guard let spec = windowSpec(id: id) else { return nil }
            return LuskoAppLaunch.Action(opening: .window, isAvailable: available) {
                onMain { if !openInCleaner(id) { LuskoAppWindow.controller(for: spec).show() } }
            }
        case .existingWindow:
            guard let open = existingWindow(id: id) else { return nil }
            return LuskoAppLaunch.Action(opening: .window, isAvailable: available) { onMain(open) }
        case .action:
            guard let run = overlayAction(id: id) else { return nil }
            return LuskoAppLaunch.Action(opening: .overlay, isAvailable: available) { onMain(run) }
        }
    }

    /// Cleaner and the Uninstaller are one window. With Cleaner turned off, the Uninstaller has a window of its own.
    private static func openInCleaner(_ id: String) -> Bool {
        guard AppFeature.cleaner.isAvailable else { return false }
        switch id {
        case "cleaner": LuskoCleanerWindow.shared.show()
        case "uninstaller": LuskoCleanerWindow.shared.open(.uninstall(nil))
        default: return false
        }
        return true
    }

    private static func windowSpec(id: String) -> LuskoAppWindowSpec? {
        guard let rule = LuskoAppWindowRules.rule(for: id), let content = content(id: id) else { return nil }
        // No begin/end: no app window owns a service (see `LuskoAppWindowRules.serviceHooks`).
        return LuskoAppWindowSpec(id: id, title: rule.title, defaultSize: rule.defaultSize,
                                  minimumSize: rule.minimumSize, frameName: rule.frameName, content: content)
    }

    /// The window body. Lusko apps come from their `LuskoAppSurface`; the upstream ones host their page.
    private static func content(id: String) -> (@MainActor () -> AnyView)? {
        switch id {
        case "mediaTools": return { AnyView(MediaSettings()) }
        case "cleaner": return { LuskoCleanerWindow.shared.spec.content() }
        case "uninstaller": return { AnyView(UninstallerView()) }
        case "homebrew": return { AnyView(HomebrewSettings()) }
        case "appUpdates": return { AnyView(AppUpdatesSettings()) }
        case "colorPicker": return { AnyView(LuskoColorPickerView()) }
        default:
            guard let surface = LuskoRegistry.appSurface(forID: id) else { return nil }
            return { surface.appView() }
        }
    }

    private static func existingWindow(id: String) -> (@MainActor () -> Void)? {
        switch id {
        case "folderRules": return { FilerFeature.openWindow() }
        case "writer": return { LuskoWriterFeature.openWindow() }
        case "scratchpad": return { ScratchpadService.shared.show() }
        case "clipboardOrganizer": return { _ = LuskoClipService.shared.showWindow(trigger: "open") }
        case "clipboardHistory": return { ClipboardHistoryService.shared.showHistoryWindow(preferNotch: false) }
        default: return nil
        }
    }

    private static func overlayAction(id: String) -> (@MainActor () -> Void)? {
        switch id {
        case "measure": return { LuskoMeasureService.shared.startIfIdle() }
        case "float": return { LuskoFloatPickerWindow.show() }
        case "dictation": return { LuskoDictationService.shared.startToggled() }
        case "capturePlus": return { startCapturePlus() }
        case "askAI": return { LuskoAskAIService.shared.startFromMenu() }
        case "meetingNotes": return { LuskoMeetingService.shared.toggle() }
        default: return nil
        }
    }

    /// Capture+ Start. Without the Screenshot tool the capture service returns without a word, so say so,
    /// offer to add it, and capture once it is added.
    private static func startCapturePlus() {
        switch LuskoCaptureStart.plan(screenshotInstalled: AppFeature.screenshot.isAvailable) {
        case .capture:
            ScreenshotService.shared.capture()
        case .offerScreenshot:
            let alert = NSAlert()
            alert.messageText = LuskoCaptureStart.alertTitle
            alert.informativeText = LuskoCaptureStart.alertBody
            alert.addButton(withTitle: LuskoCaptureStart.addButton)
            alert.addButton(withTitle: LuskoCaptureStart.cancelButton)
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            FeatureRuntime.shared.setAvailable([.screenshot], true)
            ScreenshotService.shared.capture()
        }
    }

    /// Runs on the main actor, now when already there.
    private nonisolated static func onMain(_ work: @escaping @MainActor () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated(work)
        } else {
            DispatchQueue.main.async { MainActor.assumeIsolated(work) }
        }
    }

    // MARK: Gear

    /// The gear in an app window: Lusko's window, at that app's page in the sidebar.
    private static func openSettingsPage(forItem id: String) {
        if !LuskoNavRoute.openPage(forItemID: id) {
            (NSApp.delegate as? AppDelegate)?.openSettingsWindow()
        }
    }
}
