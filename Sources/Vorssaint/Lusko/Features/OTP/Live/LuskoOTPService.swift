// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One-time codes: the live half. APP-ONLY. Every decision is `LuskoOTPSession`'s (test-linked); this owns what the
// session cannot: the real Keychain store, the Touch ID gate, the pasteboard, the system notifications that relock,
// and the one-second ticker that runs only while the panel is visible.
//
// For the panel and the Settings page (Track B):
//   * `panelDidAppear()` / `panelDidDisappear()` from the panel body's onAppear / onDisappear. The ticker, the key
//     reads and the unlock prompt all hang from these.
//   * `unlock()` when the panel shows its lock state (the prompt starts automatically on open).
//   * observe `revision` (or the object) to redraw; `session.rows()`, `session.panelState` say what to draw.
//   * `copy(rowID:)` on a click. `session.authenticationHold` is set here to `LuskoOTPPanelHold` when it exists.
//   * Settings goes through `session` (`listAccounts`, `add`, `update`, `delete`, `saveOrder`, `changeLock`), which
//     authenticates inside the call when the action needs it.

import AppKit
import Combine
import Foundation

extension LuskoOTPFeature {
    /// Module off (uninstalled): stop the ticker, relock, drop every key from memory and take back our pasteboard
    /// copy. NEVER deletes Keychain items (WPO-OTP D8).
    static func sync() {
        MainActor.assumeIsolated { LuskoOTPService.shared.sync() }
    }
}

@MainActor
final class LuskoOTPService: ObservableObject {
    static let shared = LuskoOTPService()

    let session: LuskoOTPSession
    private let copier: LuskoOTPCopier
    @Published private(set) var revision = 0

    private var ticker: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []

    private init() {
        let copier = LuskoOTPCopier()
        self.copier = copier
        let store = LuskoKeychainOTPStore(service: LuskoOTPKeychainSpec.service(developerBuild: AppInfo.isDeveloperBuild))
        // The session's relock callback runs on whatever thread called it; every caller is on the main thread.
        session = LuskoOTPSession(store: store, authenticator: LuskoOTPLiveAuthenticator(),
                                  orderFile: .standard, settings: { LuskoOTPLockSettings.read() },
                                  relocked: { MainActor.assumeIsolated { copier.clearIfOurs() } })
        if AppFeature.otp.isAvailable { installObservers() }
    }

    func sync() {
        if AppFeature.otp.isAvailable {
            installObservers()
            // Its own menu bar icon, once, the first time it is installed (WPO-OTP §8.3).
            LuskoOTPPlacement.placeOnFirstInstall(isInstalled: true)
        } else {
            removeObservers()
            panelDidDisappear()
            session.handle(.moduleDisabled)
            copier.clearIfOurs()
            changed()
        }
    }

    // MARK: Panel

    func panelDidAppear() {
        guard AppFeature.otp.isAvailable else { return }
        session.panelOpened()
        startTicker()
        changed()
    }

    func panelDidDisappear() {
        stopTicker()
        session.panelClosed()
        changed()
    }

    @discardableResult
    func unlock() async -> LuskoOTPAuthResult {
        let result = await session.unlock()
        changed()
        return result
    }

    /// Copies the row's current code. False when it cannot be (locked, key missing).
    @discardableResult
    func copy(rowID: String) -> Bool {
        guard let code = session.codeToCopy(id: rowID) else { return false }
        copier.copy(code: code)
        return true
    }

    private func changed() { revision &+= 1 }

    // MARK: Ticker

    private func startTicker() {
        guard ticker == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.session.tick()
                self?.changed()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }

    // MARK: Relock events (§5.3)

    private func installObservers() {
        guard workspaceObservers.isEmpty, distributedObservers.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        let map: [(Notification.Name, LuskoOTPLockEvent)] = [
            (NSWorkspace.willSleepNotification, .sleep),
            (NSWorkspace.screensDidSleepNotification, .sleep),
            (NSWorkspace.sessionDidResignActiveNotification, .sessionResigned),
        ]
        for (name, event) in map {
            workspaceObservers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.relock(on: event) }
            })
        }
        let distributed = DistributedNotificationCenter.default()
        let named: [(String, LuskoOTPLockEvent)] = [
            ("com.apple.screenIsLocked", .screenLocked),
            ("com.apple.screensaver.didstart", .screensaver),
        ]
        for (name, event) in named {
            distributedObservers.append(distributed.addObserver(forName: Notification.Name(name), object: nil,
                                                                queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.relock(on: event) }
            })
        }
    }

    private func removeObservers() {
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        for observer in distributedObservers { DistributedNotificationCenter.default().removeObserver(observer) }
        workspaceObservers = []
        distributedObservers = []
    }

    private func relock(on event: LuskoOTPLockEvent) {
        session.handle(event)
        changed()
    }
}
