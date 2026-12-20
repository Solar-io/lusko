// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, D3. The `LuskoSettingsSurface` and `LuskoPanelSurface` conformances that make the
// descriptor's `settingsPageID` and `panelSectionID` claims good, and the live wiring between the
// presentational views (`LuskoDLViews.swift`) and `LuskoDLService`. APP-ONLY, like every
// `Surface/` directory: `--config-validate` fails in the real app, naming "downloader", if either
// conformance goes missing.

import AppKit
import SwiftUI

extension LuskoDLFeature: LuskoSettingsSurface {
    @MainActor
    static func settingsView(instanceID: String) -> AnyView {
        AnyView(LuskoDLSettingsPage())
    }
}

/// IA track B: the add bar and the queue go to the Downloader window; Settings keeps the settings.
extension LuskoDLFeature: LuskoAppSurface {
    @MainActor
    static func appView() -> AnyView {
        AnyView(LuskoDLAppPage())
    }
}

extension LuskoDLFeature: LuskoPanelSurface {
    @MainActor
    static func panelBody(panelSectionID: String) -> AnyView {
        AnyView(LuskoDLPanelSection())
    }
}

struct LuskoDLAppPage: View {
    @ObservedObject private var service = LuskoDLService.shared

    var body: some View {
        let _ = service.settingsRevision
        let _ = service.engineInfo
        // App windows (docs/design/apps): the transfer list. The same page, settings and actions as before.
        LuskoDLWindowView(page: service.page(), settings: service.settings, actions: LuskoDLLiveActions.make())
    }
}

struct LuskoDLSettingsPage: View {
    @ObservedObject private var service = LuskoDLService.shared
    @StateObject private var integrations = LuskoDLIntegrationsModel(backend: LuskoDLLiveActions.integrationsBackend())

    var body: some View {
        let _ = service.settingsRevision
        let _ = service.engineInfo
        let _ = service.signInHint
        LuskoDLPageView(page: service.page(), settings: service.settings, engine: service.engineSection(),
                        actions: LuskoDLLiveActions.make(), integrations: integrations, part: .settings)
    }
}

struct LuskoDLPanelSection: View {
    @ObservedObject private var service = LuskoDLService.shared

    var body: some View {
        let _ = service.settingsRevision
        let _ = service.engineInfo
        LuskoDLPanelView(page: service.page(), settings: service.settings, actions: LuskoDLLiveActions.make())
    }
}

@MainActor
enum LuskoDLLiveActions {
    static func make() -> LuskoDLActions {
        let service = LuskoDLService.shared
        var actions = LuskoDLActions()
        actions.add = { service.add(urlText: $0) }
        actions.perform = { service.perform($0, id: $1) }
        actions.setFormat = { service.setFormat($0) }
        actions.change = { service.change($0) }
        actions.checkEngine = { service.checkEngineNow() }
        actions.signIn = { LuskoDLWebSession.shared.openSignIn(url: $0) }
        actions.signInHint = { service.signInHint }
        actions.chooseFolder = chooseFolder
        actions.openFolder = {
            let path = service.settings.resolvedDestination(home: service.home)
            try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
            NSWorkspace.shared.open(URL(fileURLWithPath: path, isDirectory: true))
        }
        actions.clearFinished = { service.clearFinished() }
        actions.openSettings = openSettingsPage
        return actions
    }

    /// Token file, UserDefaults, pasteboard and the clipboard controller, for the Settings sections.
    static func integrationsBackend() -> LuskoDLIntegrationsModel.Backend {
        LuskoDLIntegrationsModel.Backend(
            loadToken: { LuskoDLIntakeController.shared.pairingToken() },
            resetToken: { LuskoDLIntakeController.shared.resetPairingToken() },
            copy: { text in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            },
            loadClipboard: { LuskoDLClipboardStore.settings },
            saveClipboard: { LuskoDLClipboardStore.settings = $0 },
            syncClipboard: { LuskoDLClipboardController.shared.sync() })
    }

    /// Local folders only (owner decision 2026-10-17).
    static func chooseFolder() {
        let service = LuskoDLService.shared
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = LuskoDLStrings.chooseFolderPrompt
        panel.message = LuskoDLStrings.chooseFolderMessage
        panel.directoryURL = URL(fileURLWithPath: service.settings.resolvedDestination(home: service.home),
                                 isDirectory: true)
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url, url.isFileURL else { return }
        service.setDestination(path: url.standardizedFileURL.path)
    }

    static func openSettingsPage() {
        SettingsRouter.shared.request(FeatureSettingsDestination(.mixer(LuskoDLFeature.descriptor.id)),
                                      targetFeature: .downloader, sidebarFeature: nil)
        (NSApp.delegate as? AppDelegate)?.openSettingsWindow()
    }
}
