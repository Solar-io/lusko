// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner's window as the app opens it, at any of its places. Cleaner and the Uninstaller are one window: the menu, the
// Command Bar, the radial menu and Settings all lead here (LuskoAppSurface.swift).

import AppKit
import SwiftUI

/// Everything the window stands on. One for the app; a preview makes its own.
@MainActor
final class LuskoCleanerWindow {
    static let shared = LuskoCleanerWindow(store: .shared, nav: LuskoCleanerNav(), settings: LuskoCleanerSettings(),
                                           whatsApp: LuskoCleanerWhatsApp(), live: LuskoCleanerLive())

    let store: LuskoCleanerStore
    let nav: LuskoCleanerNav
    let settings: LuskoCleanerSettings
    let whatsApp: LuskoCleanerWhatsApp
    /// Screens built elsewhere: Startup, Disk Usage and the newer jobs put theirs here.
    var guests = LuskoCleanerWindow.ownGuests
    private let live: LuskoCleanerLive?

    init(store: LuskoCleanerStore, nav: LuskoCleanerNav, settings: LuskoCleanerSettings, whatsApp: LuskoCleanerWhatsApp,
         live: LuskoCleanerLive? = nil) {
        self.store = store
        self.nav = nav
        self.settings = settings
        self.whatsApp = whatsApp
        self.live = live
        live?.attach(settings: settings, whatsApp: whatsApp)
    }

    // MARK: Opening it

    func open(_ route: LuskoCleanerRoute = .overview) {
        nav.go(route, store: store)
        show()
    }

    /// From the menu bar: the review of the safe part of Junk.
    func reviewSafe() {
        let going = LuskoCleanerFacts.safeJunk(store.jobs).filter(\.ticked)
        nav.go(.job(.junk), store: store)
        nav.review(.junk, only: Set(going.map(\.id)), store: store)
        show()
    }

    func scan() {
        nav.go(.overview, store: store)
        nav.scan(settings.scanned(guests.shown(LuskoCleanerText(LuskoLocale.language))), store: store)
        show()
    }

    func act(_ act: LuskoCleanerPanel.Act) {
        switch act {
        case let .open(route): open(route)
        case .reviewSafe: reviewSafe()
        case .scan: scan()
        }
    }

    /// Brings the window up where it was left.
    func show() { LuskoAppWindow.controller(for: spec).show() }

    var spec: LuskoAppWindowSpec {
        // A frame of its own: the page this replaced was narrower than the window can be.
        LuskoAppWindowSpec(id: "cleaner", title: "Cleaner", defaultSize: LuskoCleanerShell.defaultSize,
                           minimumSize: LuskoCleanerShell.minimumSize, frameName: "LuskoCleanerWindow",
                           content: { [self] in AnyView(rooted(LuskoCleanerShell())) }, showsGear: false)
    }

    /// The menu bar panel, on the same data as the window.
    func panel() -> some View {
        rooted(LuskoCleanerPanel(name: L10n.shared.s.cleanerName) { [weak self] act in
            (NSApp.delegate as? AppDelegate)?.closePopover()
            QuickLauncherService.shared.hide()
            self?.act(act)
        })
    }

    func rooted(_ view: some View) -> some View {
        LuskoCleanerRoot(content: view, guests: guests, begin: { [weak live] in live?.refresh() })
            .environmentObject(store).environmentObject(nav).environmentObject(settings).environmentObject(whatsApp)
    }

    #if VORSSAINT_DEVELOPMENT
    private static var previewed: LuskoCleanerWindow?

    /// `live` is the window on this Mac's own settings; `panel-<state>` the menu bar panel, in a window of its own.
    static func preview(_ name: String) {
        guard name != "live" else { return shared.open() }
        let panel = name.hasPrefix("panel-")
        let made = LuskoCleanerPreview(panel ? String(name.dropFirst(6)) : name)
        let window = LuskoCleanerWindow(store: made.store, nav: made.nav, settings: made.settings, whatsApp: made.whatsApp)
        window.guests.jobs = { LuskoCleanerJobScreens.guest($0, $1) }
        previewed = window
        guard panel else { return window.show() }
        let size = CGSize(width: 340, height: 520)
        LuskoAppWindow.controller(for: LuskoAppWindowSpec(
            id: "cleaner.panel", title: "Cleaner", defaultSize: size, minimumSize: size, frameName: "LuskoCleanerPanelPreview",
            content: { AnyView(window.panel().padding(.top, 28)) }, showsGear: false)).show()
    }
    #endif

    // MARK: Screens the app already had

    private static var ownGuests: LuskoCleanerGuests {
        // Without the docker tool there is nothing to say about Docker, so its screen is not there.
        let docker = LuskoCleanerDocker.installed() != nil
        return LuskoCleanerGuests(jobs: { LuskoCleanerJobScreens.guest($0, $1, docker: docker) },
                                  uninstall: { app in AnyView(LuskoCleanerUninstall(app: app)) },
                                  startup: { AnyView(LuskoStartupScreen()) },
                                  diskUsage: { AnyView(LuskoCleanerDiskUsage()) })
    }
}

/// Puts the app's language around the screens, and changes it with the app.
private struct LuskoCleanerRoot<Content: View>: View {
    let content: Content
    let guests: LuskoCleanerGuests
    let begin: () -> Void
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var themes = LuskoThemeController.shared
    @ObservedObject private var features = FeatureRuntime.shared

    /// Uninstall is a tool of its own, and may be turned off.
    private var shown: LuskoCleanerGuests {
        var guests = guests
        if !AppFeature.uninstaller.isAvailable { guests.uninstall = nil }
        return guests
    }

    var body: some View {
        content
            .luskoFocusRingForKeyboard()
            .environment(\.cleanerText, LuskoCleanerText(l10n.language, locale: l10n.language.formattingLocale()))
            .environment(\.cleanerGuests, shown)
            .onAppear(perform: begin)
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in begin() }
    }
}

/// The Uninstaller's own screen. An app named on the way in is picked at once.
private struct LuskoCleanerUninstall: View {
    let app: URL?
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var nav: LuskoCleanerNav
    @ObservedObject private var uninstaller = AppUninstaller.shared

    var body: some View {
        UninstallerView(place: .cleaner(openTrash: { nav.go(.job(.trash), store: store) }))
            .onAppear { pick(app) }
            .onChange(of: app) { _, app in pick(app) }
            .onChange(of: uninstaller.phase) { _, phase in
                // The Trash holds more than it did when it was last measured.
                if case .done = phase, store.jobs[.trash]?.phase == .ready { store.scan([.trash]) }
            }
    }

    private func pick(_ app: URL?) { if let app { _ = uninstaller.select(appURL: app) } }
}
