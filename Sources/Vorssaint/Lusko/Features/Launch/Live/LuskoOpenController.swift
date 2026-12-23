// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-L2. The app side of `mixer://open/<kind>/<id>`, the AppleScript `open module` command and
// the launcher bundles. APP-ONLY (the test binary does not glob `Live/`).
//
// OPEN-ONLY AND IDEMPOTENT. Resolution is against the live registry; an unknown or unavailable
// module is refused and nothing is installed or enabled on demand. A tool shows (never toggles
// off), a web app opens its panel or brings it forward.

import AppKit
import Foundation
import SwiftUI
import os

@MainActor
final class LuskoOpenController {
    static let shared = LuskoOpenController()

    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Lusko", category: "open-link")
    private var gate = LuskoOpenGate()
    private var toolPanels: [String: LuskoWebMenuBarPanel] = [:]

    // MARK: Catalog

    static func availability(_ featureID: String) -> Bool {
        AppFeature(rawValue: featureID)?.isAvailable ?? false
    }

    /// Every module that can be opened now.
    func modules() -> [LuskoModule] {
        let web = LuskoWebPortalService.shared.orderedSessions.map {
            LuskoModules.WebApp(id: $0.record.id, title: $0.record.displayName, symbolName: $0.record.symbolName)
        }
        let pages = LuskoRegistry.settingsPages.map {
            LuskoModules.SettingsPage(pageID: $0.pageID, featureID: $0.descriptor.id,
                                      title: $0.descriptor.title, symbolName: $0.descriptor.symbolName)
        }
        return LuskoModules.allAddressable(webApps: web, tools: LuskoMenuBarTools.catalog(),
                                           settingsPages: pages, isFeatureAvailable: Self.availability)
    }

    // MARK: Entry points

    /// `application(_:open:)` hands every `open` link here.
    func handle(urls: [URL]) {
        for url in urls {
            switch LuskoOpenLink.parse(url.absoluteString) {
            case .failure(let reason):
                log.notice("refused mixer://open link: \(String(describing: reason), privacy: .public)")
            case .success(let address):
                _ = open(address)
            }
        }
    }

    enum Outcome: Equatable {
        case opened
        case dropped(LuskoOpenGate.Reason)
        case unknown
    }

    @discardableResult
    func open(_ address: LuskoModuleAddress) -> Outcome {
        switch gate.evaluate(address, at: Date()) {
        case .dropped(let reason):
            log.notice("dropped open \(address.text, privacy: .public): \(String(describing: reason), privacy: .public)")
            return .dropped(reason)
        case .allow: break
        }
        // The standalone Organizer is part of Filer now; its old addresses still work while Filer is installed.
        if let legacy = LuskoLegacyAddresses.resolve(address) {
            guard Self.availability("folderRules") else {
                log.notice("refused open \(address.text, privacy: .public): Filer is not installed")
                return .unknown
            }
            switch legacy {
            case .organizerWindow: FilerFeature.openWindow(); return .opened
            case .redirect(let target): return open(target)
            }
        }
        // IA track B: an app item opens through `LuskoAppLaunch` (its window, its existing window or its
        // action), whatever shape the menu bar tool catalog gives it. Addresses themselves are unchanged.
        switch LuskoOpenRoute.resolve(address, launchApp: LuskoAppLaunch.open, modules: modules) {
        case .app:
            return .opened
        case .module(let module):
            perform(module)
            return .opened
        case .unknown:
            log.notice("refused open \(address.text, privacy: .public): not an available module")
            return .unknown
        }
    }

    // MARK: Effects

    private func perform(_ module: LuskoModule) {
        switch module.address.kind {
        case .web:
            // A site opens in its panel, under its own icon or Lusko's (WEB-PORTAL-REDESIGN §0).
            LuskoWebPanels.show(module.address.id)
        case .tool:
            showTool(id: module.address.id)
        case .settings:
            SettingsRouter.shared.request(FeatureSettingsDestination(.mixer(module.address.id)))
            appDelegate()?.openSettingsWindow()
        }
    }

    private func showTool(id: String) {
        guard let tool = LuskoMenuBarTools.catalog().first(where: { $0.id == id }) else { return }
        // Processes is a window (a table of a thousand rows does not fit a small panel); its address opens that.
        if id == LuskoProcessesFeature.descriptor.id { LuskoProcessesFeatureWindow.open(); return }
        // Share Files has one popover, under its icon.
        if id == LuskoShareFilesFeature.id { LuskoShareMenuBar.shared.open(); return }
        switch tool.behavior {
        case .scratchpad:
            ScratchpadService.shared.show()
        // LUSKO: an app opens its window; a plain utility has no window, so its page.
        case .openApp(let itemID):
            if !LuskoAppLaunch.open(itemID) { LuskoMenuBarApps.openSettings(for: tool) }
        case .toggle:
            LuskoMenuBarApps.openSettings(for: tool)
        case .panelSection(let featureID, let panelSectionID):
            if let existing = toolPanels[id], existing.isVisible {
                NSApp.activate(ignoringOtherApps: true)
                existing.makeKeyAndOrderFront(nil)
                return
            }
            guard let surface = LuskoRegistry.panelSurface(forID: featureID) else { return }
            let size = CGSize(width: 380, height: 520)
            let screen = NSScreen.main ?? NSScreen.screens.first
            let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
            let frame = CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
                               width: size.width, height: size.height)
            let body = ScrollView {
                surface.panelBody(panelSectionID: panelSectionID)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            let panel = LuskoWebMenuBarPanel(content: NSHostingView(rootView: body), frame: frame)
            panel.onEscape = { [weak self, weak panel] in
                panel?.orderOut(nil)
                self?.toolPanels[id] = nil
            }
            toolPanels[id] = panel
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        }
    }
}

/// Where `application(_:open:)` sends `mixer://` links. The dispatch table itself is the pure
/// `LuskoURLRoute`.
@MainActor
enum LuskoURLDispatcher {
    static func handle(urls: [URL]) {
        let links = urls.filter { LuskoURLScheme.accepts($0.scheme) }
        let downloads = links.filter { LuskoURLRoute.classify($0) == .download }
        if !downloads.isEmpty { LuskoDLIntakeController.shared.handle(urls: downloads) }
        let opens = links.filter { LuskoURLRoute.classify($0) == .open }
        if !opens.isEmpty { LuskoOpenController.shared.handle(urls: opens) }
    }
}
