// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Lusko Config page. The human half of the failure channel.
//
// Everything on it is READ OUT OF THE LIVE STORE at render time — no cached
// snapshot, no separate model that can drift. Press Reload, edit the file in
// another window, and this page changes, because it is showing the same object
// the rest of the app is using.

import AppKit
import SwiftUI

extension LuskoConfigFeature: LuskoSettingsSurface {
    @MainActor
    static func settingsView(instanceID: String) -> AnyView {
        AnyView(LuskoConfigSettings())
    }
}

struct LuskoConfigSettings: View {
    /// Re-render trigger. The store is a plain object rather than an
    /// `ObservableObject` because it is compiled into the test binary, which
    /// does not link Combine's SwiftUI half; the notification carries the
    /// change instead.
    @State private var revision = 0
    @State private var lastAction: String?

    private var service: LuskoConfigService { LuskoConfigService.shared }
    private var store: LuskoConfigStore { service.store }

    var body: some View {
        LuskoUtilityColumn {
            fileSection
            if store.isWriteBlocked { writeBlockedSection }
            problemsSection
            webAppsSection
            statusItemsSection
            LuskoRaycastSettingsCard()
        }
        .onReceive(NotificationCenter.default.publisher(
            for: LuskoConfigService.didChangeExternally)) { _ in
            revision += 1
            lastAction = "Applied an edit made outside Lusko."
        }
    }

    // MARK: Sections

    private var fileSection: some View {
        LuskoColumnSection(LuskoStrings.configFileSection) {
            // Selectable so the path can be copied into a terminal, which is
            // the first thing anyone wants from this page.
            Text(store.fileURL.path)
                .font(.system(.callout, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button(LuskoStrings.configRevealButton) {
                    revealInFinder()
                }
                Button(LuskoStrings.configReloadButton) {
                    service.reload()
                    revision += 1
                    lastAction = "Reloaded from disk."
                }
            }

            Label(service.isWatching
                    ? "Watching this file. Edits apply without a relaunch."
                    : "Not watching. Install this feature in the Features hub to "
                        + "apply external edits live.",
                  systemImage: service.isWatching ? "eye.fill" : "eye.slash")
                .font(.caption)
                .foregroundStyle(service.isWatching ? LuskoTheme.ok : LuskoTheme.muted)

            Text(LuskoStrings.configValidateHint)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let lastAction {
                Text(lastAction)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var writeBlockedSection: some View {
        LuskoColumnCard {
            Label(LuskoStrings.configWriteBlocked, systemImage: "hand.raised.fill")
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var problemsSection: some View {
        LuskoColumnSection(LuskoStrings.configProblemsSection) {
            let problems = store.problems
            if problems.isEmpty {
                Label(LuskoStrings.configNoProblems, systemImage: "checkmark.circle.fill")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                Text(LuskoStrings.configProblemCount(problems.count))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(problems) { problem in
                    HStack(alignment: .top, spacing: 9) {
                        Image(systemName: problem.severity == .error
                                ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(problem.severity == .error ? LuskoTheme.bad : LuskoTheme.warn)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(problem.scope)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Text(problem.detail)
                                .font(.callout)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    private var webAppsSection: some View {
        LuskoColumnSection(LuskoStrings.configWebAppsSection) {
            let records = store.document.webApps
            if records.isEmpty {
                Text(LuskoStrings.configNoWebApps)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(records) { record in
                    VStack(alignment: .leading, spacing: 2) {
                        Label(record.displayName, systemImage: record.symbolName)
                        Text(record.environments
                                .map { "\($0.id) → \($0.url.absoluteString)" }
                                .joined(separator: "\n"))
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private var statusItemsSection: some View {
        LuskoColumnSection(LuskoStrings.configStatusItemsSection) {
            let slots = LuskoStatusItemPlan.wanted()
            if slots.isEmpty {
                Text(LuskoStrings.configNoStatusItems)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(slots) { slot in
                    VStack(alignment: .leading, spacing: 2) {
                        Label(slot.title, systemImage: slot.symbolName)
                        Text(slot.autosaveName)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: Actions

    /// Selects the file when it exists, and its folder when it does not — a
    /// first run has no file yet, and opening nothing at all would look like a
    /// broken button.
    private func revealInFinder() {
        let manager = FileManager.default
        if manager.fileExists(atPath: store.fileURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([store.fileURL])
        } else {
            let directory = store.fileURL.deletingLastPathComponent()
            try? manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                         attributes: [.posixPermissions: 0o700])
            NSWorkspace.shared.open(directory)
        }
        lastAction = "Opened \(store.fileURL.lastPathComponent) in the Finder."
    }
}
