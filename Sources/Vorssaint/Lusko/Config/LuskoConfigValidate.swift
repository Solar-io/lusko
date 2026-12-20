// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// `--config-validate`, the part that can be tested.
//
// Upstream already has three of these (`--selftest`, `--sensors`,
// `--uninstall`, `Sources/Vorssaint/main.swift:17-25`), so ours is three lines
// in their file and follows their shape exactly.
//
// WHY AN ARGV ENTRY AT ALL, when there is a Settings page and a problem file:
// because the other two both require the app to be RUNNING and one of them
// requires eyes. This one answers "is my edit good?" from a shell, against a
// binary, with an exit code — which is the only form of that question a script
// or an agent can actually ask before restarting anything.

import Foundation

enum LuskoValidationReport {
    struct Rendered: Equatable {
        var lines: [String]
        var exitCode: Int32
    }

    /// Warnings do not fail. An error, or a blocked write, does.
    ///
    /// The split matters: `allowsInsecureTLS` on a tailnet host is a warning a
    /// user has deliberately accepted and must not make a validation command
    /// unusable, while "two web apps share an id" means part of the file is
    /// unreachable and that is a failure.
    static func render(configPath: String,
                       writeBlocked: Bool,
                       preservedAt: String?,
                       problems: [LuskoConfigProblem],
                       webApps: [LuskoWebAppRecord],
                       statusItems: [LuskoStatusItemSlot],
                       registryFeatureCount: Int,
                       panelSections: [LuskoPanelSection] = [],
                       allPanelSectionIDs: [String] = [],
                       panelSavedOrder: String? = nil,
                       panelResolvedOrder: [String] = [],
                       panelCollapsed: [String] = []) -> Rendered {
        var lines: [String] = []
        lines.append("config: \(configPath)")
        lines.append("exists: \(FileManager.default.fileExists(atPath: configPath))")
        lines.append("features registered: \(registryFeatureCount)")
        lines.append("web apps: \(webApps.count)")
        for app in webApps {
            let environments = app.environments
                .map { "\($0.id)=\($0.url.absoluteString)" }
                .joined(separator: " ")
            lines.append("  \(app.id): \(app.displayName) [\(environments)]")
        }
        // TWO numbers, deliberately, because they are not the same question
        // and collapsing them would hide a real gap.
        //
        //   `records asking` counts web-app records whose `showInMenuBar` is
        //   on. It is a property of the FILE.
        //
        //   `menu bar items wanted` is what the registry actually produces. It
        //   is a property of the CODE, and it stays 0 until a registered
        //   feature turns those records into instances — which is WP-C's
        //   package, not WP-A's.
        //
        // While the first is non-zero and the second is zero, the instanced
        // path is designed and tested but has no live producer. Printing both
        // is how that stays visible instead of looking like a bug later.
        let askingRecords = webApps.filter(\.showInMenuBar)
        lines.append("records asking for a menu bar item: \(askingRecords.count)")
        for record in askingRecords {
            lines.append("  \(record.id) would be \(LuskoStatusItemPlan.autosavePrefix)"
                + ".<feature>/\(record.id)")
        }
        lines.append("menu bar items wanted: \(statusItems.count)")
        for slot in statusItems {
            lines.append("  \(slot.id) autosave=\(slot.autosaveName)")
        }
        if !askingRecords.isEmpty && statusItems.isEmpty {
            lines.append("note: no registered feature turns web-app records into "
                + "instances yet, so no menu bar item is produced for them. That "
                + "arrives with the web portal feature (WP-C).")
        }

        // WP-D. Two numbers again, for the same reason as the menu bar pair
        // above: what Lusko CONTRIBUTES and what the panel actually OFFERS are
        // different questions, and a Lusko section missing from the second is
        // the "shipped and dead" failure this report exists to make visible.
        lines.append("panel sections contributed: \(panelSections.count)")
        for section in panelSections {
            lines.append("  \(section.id) feature=\(section.featureID) "
                + "visibility=\(section.visibilityKey)")
        }
        if !allPanelSectionIDs.isEmpty {
            lines.append("panel sections offered: \(allPanelSectionIDs.count) "
                + "[\(allPanelSectionIDs.joined(separator: " "))]")
        }
        // The saved layout, read back out of the real preferences domain by a
        // FRESH PROCESS. That is what "quit, relaunch, the order persisted"
        // actually means underneath the drag, and it is the half of WP-D's
        // evidence clause an agent with no Accessibility grant can still run.
        if let panelSavedOrder {
            lines.append("panel order stored: "
                + (panelSavedOrder.isEmpty ? "(none — clean install)" : panelSavedOrder))
        }
        if !panelResolvedOrder.isEmpty {
            lines.append("panel order resolved: \(panelResolvedOrder.joined(separator: ","))")
        }
        lines.append("panel collapsed: "
            + (panelCollapsed.isEmpty ? "(none)" : panelCollapsed.joined(separator: ",")))

        if writeBlocked {
            lines.append("WRITE BLOCKED: Lusko will not write this file. The original "
                + "could not be read and could not be moved aside.")
        }
        if let preservedAt {
            lines.append("preserved: the unreadable original is at \(preservedAt)")
        }

        let errors = problems.filter { $0.severity == .error }
        let warnings = problems.filter { $0.severity == .warning }
        lines.append("problems: \(errors.count) error(s), \(warnings.count) warning(s)")
        for problem in errors + warnings {
            lines.append("  \(problem.line)")
        }

        let failed = writeBlocked || !errors.isEmpty
        lines.append(failed ? "RESULT: FAIL" : "RESULT: OK")
        return Rendered(lines: lines, exitCode: failed ? 1 : 0)
    }
}
