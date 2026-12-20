// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Part of the same combined work as the rest of this tree, and therefore under
// the same licence. See LICENSE.
//
// Lusko's What's New: the LIVE half. Reads Contents/Resources/changelog.json,
// asks LuskoWhatsNewSupport (pure, tested) what this launch shows, opens the
// popup, and backs Settings > What's New. docs/lusko/WHATS-NEW.md.
//
// Upstream's own What's New (Core/ReleaseNotes.swift, UI/Onboarding/WhatsNew*)
// keys on the marketing version, which Lusko moves only when it rebases onto a
// new upstream release. It keeps working unchanged. One window per launch:
// `AppDelegate.presentUpdateIntros` asks this one first, and every upstream
// intro it holds back keeps its own queued state and opens on a later launch.

import AppKit
import SwiftUI

@MainActor
final class LuskoWhatsNewController: NSObject, NSWindowDelegate {
    static let shared = LuskoWhatsNewController()

    private var window: NSWindow?
    /// Set at launch, consumed by `presentIfPending`.
    private var pending: (releases: [LuskoRelease], record: Int)?
    /// The build to store when the open popup closes.
    private var recordOnClose: Int?

    // MARK: - Reading the bundle

    /// The bundled releases, newest first. Empty, never an error, when the
    /// file is missing or unreadable.
    static func bundledReleases(bundle: Bundle = .main) -> [LuskoRelease] {
        guard let url = bundle.url(forResource: LuskoWhatsNewSupport.resourceName,
                                   withExtension: LuskoWhatsNewSupport.resourceExtension) else { return [] }
        return LuskoWhatsNewSupport.parse(try? Data(contentsOf: url, options: .mappedIfSafe))
    }

    static var runningBuild: Int? {
        LuskoUpdateSupport.runningBuildNumber(infoDictionary: Bundle.main.infoDictionary)
    }

    static var runningLine: String {
        LuskoWhatsNewSupport.runningLine(appName: AppInfo.name, marketingVersion: AppInfo.version,
                                         build: runningBuild)
    }

    // MARK: - Launch

    /// Called once per launch, BEFORE onboarding can run, so that a clean
    /// install records its build while there is still no sign of earlier use.
    func prepareAtLaunch(defaults: UserDefaults = .standard) {
        let decision = LuskoWhatsNewSupport.launchDecision(
            runningBuild: Self.runningBuild,
            seenBuild: LuskoWhatsNewSupport.seenBuild(defaults),
            hasPriorUse: LuskoWhatsNewSupport.hasPriorUse(defaults),
            popupEnabled: defaults.bool(forKey: DefaultsKey.releaseNotesOnUpdate),
            releases: Self.bundledReleases())
        switch decision {
        case .nothing:
            pending = nil
        case .record(let build):
            pending = nil
            LuskoWhatsNewSupport.record(build, in: defaults)
        case .show(let releases, let build):
            // Not recorded yet: a launch that never gets as far as the window
            // (a crash, or a start that skips its windows) shows it next time.
            pending = (releases, build)
        }
    }

    /// Opens the popup if this launch has one. True when it opened, so the
    /// caller holds its own intros back for a later launch.
    @discardableResult
    func presentIfPending() -> Bool {
        guard let pending else { return false }
        self.pending = nil
        present(pending.releases, recordOnClose: pending.record)
        return true
    }

    // MARK: - The window

    func present(_ releases: [LuskoRelease], recordOnClose build: Int?) {
        guard !releases.isEmpty else { return }
        if let window {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        recordOnClose = build
        let visible = NSScreen.pointerVisibleFrame
        let host = NSHostingController(rootView: LuskoWhatsNewPopup(
            releases: releases,
            runningBuild: Self.runningBuild,
            icon: Image(nsImage: NSApp.applicationIconImage),
            maxHeight: max(360, visible.height - 80),
            onSeeAll: { [weak self] in self?.openSettingsPage() },
            onDone: { [weak self] in self?.window?.close() }))
        host.sizingOptions = .preferredContentSize
        let window = NSWindow(contentViewController: host)
        window.title = LuskoWhatsNewStrings.popupTitle
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.isMovableByWindowBackground = true
        window.level = .floating
        window.hidesOnDeactivate = false
        window.collectionBehavior.insert(.participatesInCycle)
        window.delegate = self
        self.window = window
        WindowActivationPolicy.retain()
        center(window, in: visible)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        // The hosting controller settles its size on the next pass.
        DispatchQueue.main.async { [weak self, weak window] in
            guard let window, window === self?.window else { return }
            self?.center(window, in: visible)
        }
    }

    private func center(_ window: NSWindow, in visible: CGRect) {
        let size = window.frame.size
        window.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2,
                                      y: visible.midY - size.height / 2 + visible.height * 0.06))
    }

    /// Settings > What's New, and the popup closes: it counts as read.
    /// Settings opens first. Closing the popup first let the app drop to
    /// menu-bar-only for a moment, and Settings then came up behind other
    /// apps' windows (seen in a VM run, 2026-11-02).
    private func openSettingsPage() {
        SettingsRouter.shared.request(FeatureSettingsDestination(.releaseNotes))
        appDelegate()?.openSettingsWindow()
        DispatchQueue.main.async { [weak self] in self?.window?.close() }
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === window else { return }
        if let build = recordOnClose {
            LuskoWhatsNewSupport.record(build, in: .standard)
        }
        recordOnClose = nil
        window = nil
        WindowActivationPolicy.release()
    }
}

// MARK: - Settings > What's New

/// What upstream's `.releaseNotes` page renders in Lusko (one `LUSKO:` arm in
/// SettingsView's page switch). Upstream's own notes page stays one click
/// away, in a sheet, exactly as upstream draws it.
struct LuskoWhatsNewSettings: View {
    @AppStorage(DefaultsKey.releaseNotesOnUpdate) private var showAfterUpdate = true
    @State private var showsUpstream = false
    private let releases = LuskoWhatsNewController.bundledReleases()

    var body: some View {
        LuskoWhatsNewPage(releases: releases,
                          runningBuild: LuskoWhatsNewController.runningBuild,
                          runningLine: LuskoWhatsNewController.runningLine,
                          showAfterUpdate: $showAfterUpdate,
                          upstreamVersion: AppInfo.version,
                          onShowUpstream: { showsUpstream = true })
            .sheet(isPresented: $showsUpstream) {
                VStack(spacing: 0) {
                    ReleaseNotesSettings()
                    Divider()
                    HStack {
                        Spacer()
                        Button(LuskoWhatsNewStrings.done) { showsUpstream = false }
                            .keyboardShortcut(.defaultAction)
                    }
                    .padding(14)
                }
                .frame(width: 560, height: 520)
            }
    }
}
