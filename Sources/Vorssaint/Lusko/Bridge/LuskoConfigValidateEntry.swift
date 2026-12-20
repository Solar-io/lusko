// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// `Vorssaint --config-validate`.
//
// Same shape as upstream's `--selftest` / `--sensors` / `--uninstall`
// (`Sources/Vorssaint/main.swift:17-25`): a `runAndExit()` called before
// `NSApplication` is ever built, so it is a command-line tool that happens to
// live inside an app bundle.
//
// It does two jobs, and the second is the one a unit test cannot do:
//
//   1. Load and validate `config.json`, exactly as the app does, including the
//      quarantine behaviour — so running it on a broken file is also the way
//      to trigger the rescue.
//   2. Run `LuskoRegistryIntegrity` against the REAL, fully linked registry:
//      all seven of upstream's per-feature answers, and the SwiftUI surface
//      bridge. The test binary links four of those seven and no SwiftUI, so
//      this is the only place the check runs complete.
//
// Exit code 0 means the file is usable and the registry is coherent. 1 means
// it is not. A warning does not fail.

import AppKit

enum LuskoConfigValidate {
    static func runAndExit() -> Never {
        // A real store, at the real path, with the real behaviour. Not a
        // parse-only copy of it: a copy could not tell you that your broken
        // file was moved aside, which is the single most useful thing this
        // command reports.
        let store = LuskoConfigStore.shared

        var problems = store.problems
        problems.append(contentsOf: registryProblems())
        problems.append(contentsOf: panelProblems())
        // WP-E: Camera & Mic's own `extras["cameraMic"]` warnings (§4.9).
        problems.append(contentsOf: LuskoCameraMicConfig(document: store.document).problems())
        // WP-G: Capture+'s `extras["capturePlus"]` (destinations, share gate).
        problems.append(contentsOf: LuskoCapturePlusConfig(document: store.document).problems(resolves: { local in
            // Exactly the lookup a Send does: bookmark first, then the path.
            if case .folder = LuskoFolderResolver.live.resolve(local) { return true }
            return false
        }))

        let rendered = LuskoValidationReport.render(
            configPath: store.fileURL.path,
            writeBlocked: store.isWriteBlocked,
            preservedAt: store.preservedAt?.path,
            problems: problems,
            webApps: store.document.webApps,
            statusItems: LuskoStatusItemPlan.wanted(),
            registryFeatureCount: LuskoRegistry.all.count,
            panelSections: LuskoPanelSections.all,
            allPanelSectionIDs: PanelSectionID.allCases.map(\.rawValue),
            panelSavedOrder: UserDefaults.standard.string(forKey: DefaultsKey.panelSectionOrder) ?? "",
            panelResolvedOrder: PanelLayout.order.map(\.rawValue),
            panelCollapsed: PanelSectionID.allCases
                .filter(PanelLayout.isCollapsed).map(\.rawValue))

        for line in rendered.lines { print(line) }
        // WP-Q: the Clipboard Organizer's status, counts only (docs/lusko/WPQ-CLIPBOARD.md §13.3). Read straight from the file, so this never creates,
        // moves or migrates a database.
        print("\(LuskoClipStatus.read().line) installed=\(AppFeature.clipboardOrganizer.isAvailable ? "yes" : "no")")
        // WP-Q Q5: `--config-validate --clip-ai-run` also makes ONE run of the clipboard AI against the real store and the real config, through the real
        // gate, and prints counts only. It exists so the live check can drive phase F with a fake server on this Mac and no pasteboard.
        if CommandLine.arguments.contains("--clip-ai-run") { print(LuskoClipAIRun.line()) }
        // Filer on Strike's model: one Workbench run over the named files, printing where each would go. Nothing moves; a scratch library is used.
        if CommandLine.arguments.contains(FilerAIRun.flag) { for line in FilerAIRun.lines(arguments: CommandLine.arguments) { print(line) } }
        exit(rendered.exitCode)
    }

    /// Every one of upstream's per-feature switches, asked for every feature.
    ///
    /// If an upstream arm has gone missing, exactly one of these answers comes
    /// back carrying the unclaimed sentinel, and the check turns that into an
    /// error naming the feature.
    static func registryProblems() -> [LuskoConfigProblem] {
        let strings = L10n.shared.s
        let hub = FeatureStrings.hub(L10n.shared.language)

        // Clear the recorder first, so what it holds afterwards was caused by
        // the sweep below and not by something the app did on the way here.
        LuskoRegistry.resetUnclaimedLookups()

        let answers = AppFeature.allCases.map { feature in
            // Every one of upstream's seven per-feature switches, asked for
            // every case. Four of them cannot report a missing arm through
            // their return value, so the point of calling them is the side
            // effect: a fall-through lands in `unclaimedLookups`.
            _ = feature.group
            _ = feature.enabledKeys
            _ = feature.permissions
            _ = feature.settingsDestination
            return LuskoFeatureAnswers(featureID: feature.rawValue,
                                       symbolName: feature.symbolName,
                                       title: feature.hubTitle(strings, hub: hub),
                                       summary: feature.hubDescription(hub),
                                       energyName: feature.energyProfile.rawValue)
        }

        var declared: [String: String?] = [:]
        for kind in LuskoRegistry.all {
            declared[kind.descriptor.id] = kind.descriptor.settingsPageID
        }
        return LuskoRegistryIntegrity.check(
            answers: answers,
            claimed: LuskoRegistry.claimedIDs,
            declaredSettingsPages: declared,
            observedUnclaimed: LuskoRegistry.unclaimedLookups,
            providesSettingsSurface: { LuskoRegistry.providesSettingsSurface($0) })
    }

    /// WP-D. The same shape, one layer over: four of `PanelSectionID`'s five
    /// per-section switches, asked for every section.
    ///
    /// FOUR, not five, and the missing one is stated rather than glossed:
    /// `description(_:)` is a `private extension` inside
    /// `UI/Settings/PanelLayoutEditor.swift` and is not callable from here. A
    /// lost arm there shows as a wrong caption on one row of the panel layout
    /// editor, which is the least load-bearing of the five and the only one a
    /// human sees immediately.
    ///
    /// This is the ONLY place the panel check runs complete. A unit test
    /// cannot link `PanelSectionID` at all (`PanelLayout.swift` imports
    /// SwiftUI and is not in `build.sh`'s `TEST_SOURCES`), so a unit test
    /// proves the CHECK discriminates and this proves the REAL table is
    /// coherent. Neither alone is enough, and saying which is which is the
    /// point.
    static func panelProblems() -> [LuskoConfigProblem] {
        let strings = L10n.shared.s

        // Clear the recorder first, so what it holds afterwards was caused by
        // the sweep below and not by something the app did on the way here.
        LuskoPanelSections.resetUnclaimedLookups()

        let sections = PanelSectionID.allCases
        for section in sections {
            // Two of the five (`visibilityKey`, `featureGate`) cannot report a
            // missing arm through their return value — any string is a
            // legitimate defaults key and an empty gate is a legitimate
            // answer — so the point of calling them is the side effect: a
            // fall-through lands in `unclaimedLookups`.
            _ = section.title(strings)
            _ = section.symbolName
            _ = section.visibilityKey
            _ = section.featureGate
        }

        return LuskoPanelIntegrity.check(
            allSectionRawValues: sections.map(\.rawValue),
            luskoSections: LuskoPanelSections.all,
            observedUnclaimed: LuskoPanelSections.unclaimedLookups,
            insertAfter: PanelSectionID.canonicalInsertAfter,
            pinnedUpstreamIDs: LuskoPanelSections.upstreamSectionIDs,
            providesPanelSurface: { LuskoRegistry.providesPanelSurface($0) })
    }
}
