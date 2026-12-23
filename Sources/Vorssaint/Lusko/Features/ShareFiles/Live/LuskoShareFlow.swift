// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The ways into a share from outside its popover. APP-ONLY.
//
// `start` is for what the person did in Lusko: a drop on the icon, the Shelf, Choose Files. It uploads at once.
// `requested` is for the Finder menu item, which any app can call, so it asks first (`LuskoShareQuestion` says why).
// Both say what is missing instead of failing: the tool may be off, or no cloud connected yet.

import AppKit

@MainActor
enum LuskoShareFlow {
    private static let questions = LuskoShareQuestionPanel()

    private static let requests: LuskoShareRequests = LuskoShareRequests(.init(
        isInstalled: { LuskoShareService.shared.isInstalled },
        offerToTurnOn: { offerToTurnOn($0) },
        account: {
            let service = LuskoShareService.shared
            service.refresh()
            return service.setup == .ready ? service.chosenAccount : nil
        },
        showSetup: { LuskoShareMenuBar.shared.open() },
        show: { questions.show($0) { answered($0, share: $1) } },
        refuse: { LuskoShareService.shared.turnAway($0) },
        share: { LuskoShareService.shared.share($0.map(\.url), identities: $0.map(\.identity), accountID: $1) }))

    static func requested(_ urls: [URL]) { requests.receive(urls) }

    private static func answered(_ id: Int, share: Bool) { requests.answer(id, share: share) }

    static func start(_ urls: [URL]) {
        let service = LuskoShareService.shared
        service.refresh()
        guard !service.isInstalled || service.setup == .ready else {
            LuskoShareMenuBar.shared.open()
            return
        }
        service.share(urls)
    }

    static func openSettings() {
        LuskoShareMenuBar.shared.close()
        _ = LuskoNavRoute.openPage(forItemID: LuskoShareFilesFeature.id)
    }

    static func chooseFiles() {
        LuskoShareMenuBar.shared.close()
        let words = LuskoShareStrings.current
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = words.chooseFilesPrompt
        panel.message = words.whatHappens
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { response in
            guard response == .OK, !panel.urls.isEmpty else { return }
            start(panel.urls)
        }
    }

    /// The button on a "what is missing" card.
    static func fix(_ setup: LuskoShareSetup) {
        switch setup {
        case .ready, .cannotRun: return
        case .chooseBucket: openSettings()
        case .cloudMountOff, .noAccount, .noneCanShare:
            LuskoShareMenuBar.shared.close()
            if setup == .cloudMountOff, let item = LuskoNavCatalog.item(forID: LuskoCloudMountFeature.descriptor.id) {
                LuskoNavFeatures.install(item)
            }
            LuskoCloudMountPanelSection.openSettingsPage()
        }
    }

    /// Finder shows the menu item whether the tool is on or not, so using it while off explains and offers.
    private static func offerToTurnOn(_ done: @escaping (Bool) -> Void) {
        let service = LuskoShareService.shared, words = LuskoShareStrings.current
        service.refresh()
        let before = NSWorkspace.shared.frontmostApplication
        let alert = NSAlert()
        alert.messageText = words.offTitle
        alert.informativeText = words.offDetail(canShare: service.setup == .ready)
        alert.addButton(withTitle: words.offButton)
        alert.addButton(withTitle: words.notNow)
        NSApp.activate(ignoringOtherApps: true)
        let turnOn = alert.runModal() == .alertFirstButtonReturn
        before?.activate()
        guard turnOn else { return done(false) }
        FeatureRuntime.shared.setAvailable([.shareFiles], true)
        // The icon is made a turn later, and a missing account is explained under it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { done(true) }
    }
}
