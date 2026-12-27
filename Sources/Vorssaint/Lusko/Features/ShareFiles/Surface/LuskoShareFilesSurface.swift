// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Share Files: where its views meet the app - the popover, the settings page and the Shelf. APP-ONLY.

import AppKit
import SwiftUI

extension LuskoShareFilesFeature: LuskoSettingsSurface {
    @MainActor
    static func settingsView(instanceID: String) -> AnyView { AnyView(LuskoShareSettingsPage()) }
}

/// Its menu bar icon opens the popover itself (`LuskoShareMenuBar`), so this body is only for a place that asks for a
/// section by its id.
extension LuskoShareFilesFeature: LuskoPanelSurface {
    @MainActor
    static func panelBody(panelSectionID: String) -> AnyView { AnyView(LuskoSharePopover(close: {})) }
}

/// The popover with the live service behind it.
struct LuskoSharePopover: View {
    @ObservedObject private var service = LuskoShareService.shared
    @ObservedObject private var l10n = L10n.shared
    let close: () -> Void

    var body: some View {
        LuskoSharePanel(
            state: LuskoSharePanelState(setup: service.setup, accounts: service.accounts, chosen: service.chosenAccount,
                                        expiry: service.expiry, uploads: service.uploads, shares: service.shares,
                                        notice: service.notice, now: Date()),
            words: LuskoShareStrings(language: LuskoLocale.language), actions: .live)
    }
}

extension LuskoShareActions {
    @MainActor
    static var live: LuskoShareActions {
        let service = LuskoShareService.shared
        return LuskoShareActions(
            drop: { LuskoShareFlow.start($0) },
            chooseFiles: { LuskoShareFlow.chooseFiles() },
            fix: { LuskoShareFlow.fix($0) },
            chooseAccount: { service.choose(account: $0) },
            chooseExpiry: { service.choose(expiry: $0) },
            openSettings: { LuskoShareFlow.openSettings() },
            dismissNotice: { service.dismissNotice() },
            cancel: { service.cancel($0) },
            retry: { service.retry($0) },
            copy: { service.copyLink($0) },
            shorten: { service.getShortLink($0) },
            setExpiry: { service.setExpiry($0, $1) },
            stop: { service.stopSharing($0) },
            forget: { service.forget($0) })
    }
}

// MARK: - The settings page

struct LuskoShareSettingsPage: View {
    @ObservedObject private var service = LuskoShareService.shared
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(LuskoShareDefaults.zipKey) private var zip = false
    @AppStorage(LuskoShareDefaults.shortLinksKey) private var shortLinks = true
    @State private var buckets = LuskoShareBuckets.idle

    var body: some View {
        LuskoShareSettings(
            state: LuskoSharePanelState(setup: service.setup, accounts: service.accounts, chosen: service.chosenAccount,
                                        expiry: service.expiry, uploads: service.uploads, shares: service.shares,
                                        notice: service.notice, now: Date()),
            words: LuskoShareStrings(language: LuskoLocale.language), actions: .live,
            buckets: buckets, shortLinkHost: service.shortLinkHost, showsIcon: LuskoMenuPlacement.mode(for: LuskoShareFilesFeature.id) == .ownIcon,
            showsShelf: AppFeature.shelf.isAvailable,
            zip: $zip, shortLinks: $shortLinks,
            loadBuckets: loadBuckets,
            chooseBucket: { bucket in
                if let id = service.chosenAccount?.id { service.setBucket(bucket, for: id) }
            })
            .onAppear {
                service.refresh()
                service.markNoticeSeen()
                loadBuckets()
            }
            .onChange(of: service.chosenAccount?.id) { loadBuckets() }
            // An account added in Cloud Mount meanwhile.
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in service.refresh() }
            .onChange(of: shortLinks) { service.refresh() }
    }

    private func loadBuckets() {
        guard let account = service.chosenAccount, account.provider == .s3 else {
            buckets = .idle
            return
        }
        buckets = .loading
        service.loadBuckets(account.id) { result in
            guard service.chosenAccount?.id == account.id else { return }
            switch result {
            case .success(let names): buckets = .loaded(names)
            case .failure(let error): buckets = .failed(LuskoShareStrings.current.error(error))
            }
        }
    }
}

// MARK: - The Shelf

/// The Shelf's own button and menu item. Each is one line in the Shelf's files; nothing shows while the tool is off.
enum LuskoShareShelf {
    @MainActor
    static func addItem(to menu: NSMenu, for urls: [URL]) {
        guard AppFeature.shareFiles.isAvailable, !urls.isEmpty else { return }
        let item = LuskoShareShelfMenuItem(title: LuskoShareStrings.current.shelfItem, action: #selector(LuskoShareShelfMenuItem.share),
                                           keyEquivalent: "")
        item.target = item
        item.urls = urls
        item.toolTip = LuskoShareStrings.current.shelfHelp
        menu.addItem(item)
    }
}

private final class LuskoShareShelfMenuItem: NSMenuItem {
    var urls: [URL] = []

    @objc func share() { MainActor.assumeIsolated { LuskoShareFlow.start(urls) } }
}

/// Shares what is selected on the Shelf, or all of it, like the Shelf's own share button beside it.
struct LuskoShareShelfButton<Face: View>: View {
    let isEnabled: Bool
    let urls: () -> [URL]
    @ViewBuilder let face: (_ hovered: Bool) -> Face
    @State private var hovering = false

    var body: some View {
        if AppFeature.shareFiles.isAvailable {
            let hovered = hovering && isEnabled
            Button { LuskoShareFlow.start(urls()) } label: { face(hovered) }
                .buttonStyle(.plain)
                .foregroundStyle(hovered ? Color.accentColor : Color.secondary)
                .opacity(isEnabled ? 1 : 0.4)
                .onHover { hovering = $0 }
                .disabled(!isEnabled)
                .help(LuskoShareStrings.current.shelfHelp)
                .accessibilityLabel(LuskoShareStrings.current.shelfItem)
        }
    }
}
