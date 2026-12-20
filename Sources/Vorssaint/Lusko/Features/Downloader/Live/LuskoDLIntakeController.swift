// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, D6. The app side of `mixer://download` (docs/lusko/WPI-DOWNLOADER.md "D6 built"): takes the
// URLs AppDelegate hands over, runs them through the pure parser and gate, and either queues them
// or asks the owner first. APP-ONLY (the test binary does not glob `Live/`).
//
// While a confirmation is on screen, further requests join the same batch instead of stacking
// alerts, so a page that fires 200 links is answered by one question. The batch is capped.

import AppKit
import Foundation
import os

@MainActor
final class LuskoDLIntakeController {
    static let shared = LuskoDLIntakeController()
    static let maxPending = 50

    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Lusko", category: "downloader-intake")
    private var gate = LuskoDLIntakeGate()
    private var pending: [LuskoDLIntakeRequest] = []
    private var pendingBurst = false
    private var presenting = false

    private var tokenStore: LuskoDLIntakeTokenStore {
        let variant = LuskoCloudVariant.forBundleIdentifier(Bundle.main.bundleIdentifier)
        return LuskoDLIntakeTokenStore(path: LuskoDLIntakeTokenStore.path(variant: variant, home: NSHomeDirectory()))
    }

    /// The token the owner pastes into the extension (Settings hookup, see the spec).
    func pairingToken() -> String { tokenStore.load() }
    func resetPairingToken() -> String { tokenStore.regenerate() }

    /// Called from `application(_:open:)` with every `mixer://` URL.
    func handle(urls: [URL]) {
        guard LuskoDLService.shared.isInstalled else {
            log.notice("ignored mixer:// link: Downloader is not installed")
            return
        }
        let stored = tokenStore.load()
        for url in urls {
            switch LuskoDLIntake.parse(url.absoluteString) {
            case .failure(let reason):
                log.notice("refused mixer:// link: \(String(describing: reason), privacy: .public)")
            case .success(let request):
                let valid = LuskoDLIntakeToken.matches(supplied: request.token, stored: stored)
                switch gate.evaluate(tokenValid: valid, at: Date()) {
                case .accept:
                    log.notice("accepted from paired extension: \(request.url.host ?? "?", privacy: .public)")
                    queue(request)
                case .confirm(let reason):
                    log.notice("needs confirmation (\(String(describing: reason), privacy: .public)): \(request.url.host ?? "?", privacy: .public)")
                    if reason == .burst { pendingBurst = true }
                    if pending.count < Self.maxPending { pending.append(request) }
                }
            }
        }
        presentIfNeeded()
    }

    private func queue(_ request: LuskoDLIntakeRequest) {
        LuskoDLService.shared.add(urlText: request.url.absoluteString)
    }

    private func presentIfNeeded() {
        guard !pending.isEmpty, !presenting else { return }
        presenting = true
        // One turn later, so requests delivered in the same burst land in the same batch.
        DispatchQueue.main.async { [weak self] in self?.present() }
    }

    private func present() {
        let batch = pending
        let burst = pendingBurst
        pending = []
        pendingBurst = false
        guard !batch.isEmpty else { presenting = false; return }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = batch.count > 1 || burst ? LuskoDLIntakeStrings.confirmBurstTitle : LuskoDLIntakeStrings.confirmTitle
        alert.informativeText = (burst ? LuskoDLIntakeStrings.confirmBurst : LuskoDLIntakeStrings.confirmUnpaired)
            + "\n\n" + LuskoDLIntakeSummary.lines(for: batch) + "\n\n" + LuskoDLIntakeStrings.confirmFootnote
        alert.addButton(withTitle: LuskoDLIntakeStrings.cancel)      // first = default (Return)
        alert.addButton(withTitle: LuskoDLIntakeStrings.download)
        NSApp.activate(ignoringOtherApps: true)
        log.notice("confirmation shown for \(batch.count) request(s)")
        let answer = alert.runModal()
        if answer == .alertSecondButtonReturn {
            log.notice("owner confirmed \(batch.count) request(s)")
            batch.forEach(queue)
        } else {
            log.notice("owner cancelled \(batch.count) request(s)")
        }
        presenting = false
        presentIfNeeded()   // anything that arrived while the alert was up
    }
}
