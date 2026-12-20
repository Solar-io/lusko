// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-D. The Lusko Config menu panel section — the first live consumer of the
// panel bridge, and the reason `PanelSectionID` was opened up at all.
//
// Everything on it is read out of the LIVE store at render time, exactly as
// the Settings page is, so the two can never disagree. It is deliberately
// short: the panel is 308 points wide and hangs off the menu bar, so it
// answers "is my config file OK, and is Lusko watching it?" and hands anything
// longer to the Settings page.
//
// NO SECTION HEADER IS DRAWN HERE. `LuskoRegistry.panelView` wraps this body
// in upstream's `PanelSection`, which is what gives it the collapsible header,
// the persisted collapsed state and the same behaviour every other section in
// the panel has.

import AppKit
import SwiftUI

extension LuskoConfigFeature: LuskoPanelSurface {
    @MainActor
    static func panelBody(panelSectionID: String) -> AnyView {
        AnyView(LuskoConfigPanelSection())
    }
}

struct LuskoConfigPanelSection: View {
    /// Re-render trigger. Same reason as `LuskoConfigSettings`: the store is a
    /// plain object because it is compiled into the test binary, so the
    /// notification carries the change rather than `@Published`.
    @State private var revision = 0
    @State private var reloadedAt: Date?

    private var service: LuskoConfigService { LuskoConfigService.shared }
    private var store: LuskoConfigStore { service.store }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            statusRow
            if store.isWriteBlocked { writeBlocked }
            problems
            actions
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onReceive(NotificationCenter.default.publisher(
            for: LuskoConfigService.didChangeExternally)) { _ in
            revision += 1
        }
    }

    // MARK: Rows

    private var errorCount: Int { store.problems.filter { $0.severity == .error }.count }
    private var warningCount: Int { store.problems.filter { $0.severity == .warning }.count }

    private var statusRow: some View {
        HStack(spacing: 8) {
            Image(systemName: statusSymbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(statusTint)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(statusTitle)
                    .font(.system(size: 12, weight: .semibold))
                Text(service.isWatching
                        ? LuskoStrings.panelWatching
                        : LuskoStrings.panelNotWatching)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    private var statusTitle: String {
        if store.isWriteBlocked { return LuskoStrings.panelWriteBlockedTitle }
        if errorCount > 0 { return LuskoStrings.configProblemCount(errorCount) }
        if warningCount > 0 { return LuskoStrings.configProblemCount(warningCount) }
        return LuskoStrings.panelHealthy
    }

    private var statusSymbol: String {
        if store.isWriteBlocked || errorCount > 0 { return "exclamationmark.triangle.fill" }
        if warningCount > 0 { return "exclamationmark.circle.fill" }
        return "checkmark.seal.fill"
    }

    private var statusTint: Color {
        if store.isWriteBlocked || errorCount > 0 { return .red }
        if warningCount > 0 { return .orange }
        return .green
    }

    private var writeBlocked: some View {
        Text(LuskoStrings.configWriteBlocked)
            .font(.system(size: 10.5))
            .foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var problems: some View {
        // The cap is stated rather than silent: a truncated list that does not
        // say it is truncated reads as "that is all of them".
        let shown = Array(store.problems.prefix(3))
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(shown) { problem in
                    Text(problem.line)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(problem.severity == .error ? LuskoTheme.bad : LuskoTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if store.problems.count > shown.count {
                    Text(LuskoStrings.panelMoreProblems(store.problems.count - shown.count))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 6) {
            Button(LuskoStrings.configReloadButton) {
                service.reload()
                revision += 1
                reloadedAt = Date()
            }
            Button(LuskoStrings.configRevealButton) {
                NSWorkspace.shared.activateFileViewerSelecting([store.fileURL])
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 11))
        .buttonStyle(.bordered)
        .controlSize(.small)
    }
}
