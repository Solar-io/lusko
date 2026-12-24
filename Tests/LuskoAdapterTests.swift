// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Tests for the adapter: the descriptor table, the integrity guard that pays
// for the `default:` arms, and the status item plan.
//
// THESE DRIVE THE SHIPPED PATH. `Core/FeatureCatalog.swift` is in `build.sh`'s
// `TEST_SOURCES` (it was there before this work package), so
// `AppFeature.luskoConfig.symbolName` below goes through the real enum, the
// real switch and the real `default:` arm. It is not a copy of the type lifted
// out as text, which is what `Tests/generate_sources.py` does elsewhere in this
// tree and what would make these assertions worthless.
//
// Expected values are HARDCODED, never read back out of the descriptor. An
// assertion written as `== LuskoConfigFeature.descriptor.symbolName` passes
// whatever the descriptor says and therefore pins nothing.

import Foundation

// MARK: - Fixtures

/// An instanced feature, for the parts of the plan a single-instance feature
/// cannot discriminate. It is INPUT to the shipped functions, not a copy of
/// them.
enum LuskoTestInstancedFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "test.instanced",
        group: .tools,
        symbolName: "square.stack",
        title: "Instanced Test Feature",
        summary: "Two instances, both wanting a menu bar item.",
        isInstanced: true)

    static func instances() -> [LuskoFeatureInstance] {
        [LuskoFeatureInstance(id: "alpha", title: "Alpha",
                              symbolName: "a.circle", wantsStatusItem: true),
         LuskoFeatureInstance(id: "beta.two", title: "Beta",
                              symbolName: "b.circle", wantsStatusItem: true),
         LuskoFeatureInstance(id: "gamma", title: "Gamma",
                              symbolName: "g.circle", wantsStatusItem: false)]
    }
}

enum LuskoAdapterTests {
    static func run(_ suite: TestSuite) {
        descriptorTable(suite)
        registryWiring(suite)
        integrityGuard(suite)
        statusItemPlan(suite)
        webAppRecords(suite)
        presetPolicy(suite)
        cameraMicDescriptor(suite)
        LuskoCameraMicTests.run(suite)
        LuskoCameraMicAudioTests.run(suite)
        LuskoCameraMicColorTests.run(suite)
        LuskoCameraMicPinTests.run(suite)
    }

    // MARK: The descriptor table, read back through UPSTREAM's switches

    private static func descriptorTable(_ suite: TestSuite) {
        let feature = AppFeature.luskoConfig

        suite.expect(feature.rawValue == "mixerConfig",
                     "the raw value is the persisted identity: got \(feature.rawValue)")
        suite.expect(feature.availabilityKey == "featureAvailable.mixerConfig",
                     "the hub's install flag is spelled upstream's way: "
                        + "got \(feature.availabilityKey)")

        // Each of these goes through a `default:` arm in one of upstream's
        // exhaustive switches. Deleting that arm's delegation breaks exactly
        // the line below it.
        suite.expect(feature.group == .tools,
                     "group resolves through LuskoRegistry: got \(feature.group)")
        suite.expect(feature.symbolName == "doc.badge.gearshape",
                     "symbolName resolves through LuskoRegistry: got \(feature.symbolName)")
        suite.expect(feature.enabledKeys.isEmpty,
                     "mixerConfig works on demand, so it has no enable key: "
                        + "got \(feature.enabledKeys)")
        suite.expect(feature.permissions.isEmpty,
                     "mixerConfig needs no system permission: got \(feature.permissions)")

        // And the settings destination, which is a seventh switch the plan's
        // §1.5 table does not list.
        let destination = feature.settingsDestination
        suite.expect(destination.page == .mixer("config"),
                     "the hub row points at SettingsPage.mixer(\"config\"): "
                        + "got \(destination.page)")
        suite.expect(destination.sectionAnchor == nil,
                     "a Lusko page is the whole destination, so there is no anchor")
        suite.expect(feature.hasNavigableSettingsDestination,
                     "the hub row must show a working chevron, not one that goes nowhere")

        // The page stays alive only while the feature is installed. This is
        // what makes the sidebar row disappear on uninstall.
        suite.expect(FeatureVisibilitySupport.features(for: .mixer("config")) == [.luskoConfig],
                     "the mixer page is gated by exactly its own feature: "
                        + "got \(FeatureVisibilitySupport.features(for: .mixer("config")))")
        suite.expect(!FeatureVisibilitySupport.isPageVisible(.mixer("config"),
                                                             isAvailable: { _ in false }),
                     "an uninstalled Lusko feature takes its settings page with it")
        suite.expect(FeatureVisibilitySupport.isPageVisible(.mixer("config"),
                                                            isAvailable: { _ in true }),
                     "an installed Lusko feature's settings page is visible")
        // A page id nothing claims gates on nothing, and upstream's rule
        // (`gate.isEmpty || …`) therefore calls it visible — the same answer
        // it gives General and About. Pinned here as a KNOWN LIMIT rather than
        // worked around: changing `isPageVisible` would be an edit to their
        // logic, which plan §2.4 forbids. It is harmless in practice because
        // the only thing that puts rows in the sidebar is
        // `LuskoRegistry.settingsSections()`, and that emits claimed pages
        // only — asserted on the next line.
        suite.expect(FeatureVisibilitySupport.isPageVisible(.mixer("no-such-page"),
                                                            isAvailable: { _ in true }),
                     "an unclaimed Lusko page gates on nothing, like General and About")
        suite.expect(!LuskoRegistry.settingsPages.contains { $0.pageID == "no-such-page" },
                     "and no sidebar row is ever produced for it")
    }

    // MARK: Registry wiring

    private static func registryWiring(_ suite: TestSuite) {
        suite.expect(LuskoRegistry.all.count == 30,
                     "thirty registered features (Organizer is part of Filer): got \(LuskoRegistry.all.count)")
        suite.expect(LuskoRegistry.claimedIDs == ["askAI", "cameraMic", "capturePlus", "clipboardOrganizer", "cloudMount", "convert", "deskSetups", "dictation", "diskUsage", "downloader", "editFile", "flash", "float", "folderRules", "jiggler", "jotCalc", "measure", "meetingNotes", "mixerConfig", "noticed", "nowPlaying", "otp", "player", "processes", "renamer", "shareFiles", "shareShield", "timeZones", "webPortal", "writer"],
                     "claimed ids: got \(LuskoRegistry.claimedIDs.sorted())")

        // The mirror of upstream's own stability contract
        // (`Tests/FeatureCatalogTests.swift`), for our half of the enum. These
        // raw values are persisted inside `featureAvailable.<id>`, so they can
        // be added to and never renamed.
        suite.expect(AppFeature.allCases.map(\.rawValue)
                        .filter { LuskoRegistry.claimedIDs.contains($0) }
                        == ["mixerConfig", "webPortal", "cameraMic", "float", "capturePlus", "cloudMount", "flash", "downloader", "measure", "folderRules", "writer", "player", "clipboardOrganizer", "processes", "dictation", "jiggler", "deskSetups", "renamer", "diskUsage", "otp", "askAI", "timeZones", "nowPlaying", "editFile", "convert", "shareFiles", "jotCalc", "shareShield", "meetingNotes", "noticed"],
                     "Lusko's feature ids are stable: got "
                        + "\(AppFeature.allCases.map(\.rawValue).filter { LuskoRegistry.claimedIDs.contains($0) })")
        suite.expect(AppFeature.allCases.count == 108,
                     "79 upstream features plus 30 Lusko features: got \(AppFeature.allCases.count)")

        // Every claimed id must be a real AppFeature case, or the feature is
        // invisible with nothing to say why.
        for id in LuskoRegistry.claimedIDs {
            suite.expect(AppFeature(rawValue: id) != nil,
                         "LuskoRegistry claims \"\(id)\" and AppFeature has that case")
        }

        let bindings = LuskoRegistry.bindings
        suite.expect(bindings.count == LuskoRegistry.all.count,
                     "every registered feature gets a binding: \(bindings.count) "
                        + "for \(LuskoRegistry.all.count) features")
        suite.expect(bindings[.luskoConfig] != nil,
                     "mixerConfig has a FeatureRuntime binding")
        suite.expect(bindings[.switcher] == nil,
                     "LuskoRegistry does not bind upstream features")

        let defaults = LuskoRegistry.defaults
        suite.expect(defaults["featureAvailable.mixerConfig"] as? Bool == true,
                     "mixerConfig ships installed: got "
                        + "\(String(describing: defaults["featureAvailable.mixerConfig"]))")
        suite.expect(defaults.count == 30,
                     "one registered default per feature: got \(defaults.count)")

        suite.expect(LuskoRegistry.settingsPages.map(\.pageID) == ["config", "webPortal", "cameraMic", "float", "capturePlus", "cloudMount", "flash", "renamer", "diskUsage", "downloader", "measure", "folderRules", "writer", "player", "clipboardOrganizer", "processes", "dictation", "jiggler", "otp", "deskSetups", "askAI", "timeZones", "nowPlaying", "editFile", "convert", "shareFiles", "jotCalc", "shareShield", "meetingNotes", "noticed"],
                     "one Lusko settings page per feature that claims one: got "
                        + "\(LuskoRegistry.settingsPages.map(\.pageID))")

        // A CLEAN INSTALL must keep our features. Upstream shapes one from the
        // Essential preset and writes `false` for every case that preset does
        // not name; the preset cannot name ours. Run the REAL seeding function
        // against a scratch domain and read the result back.
        suite.expect(LuskoRegistry.firstRunInstalled == [.diskUsage, .luskoConfig, .processes, .renamer, .webPortal],
                     "diskUsage, mixerConfig, processes, renamer and webPortal are in the first-run set, and cameraMic "
                        + "(availableByDefault: false) is NOT: got "
                        + "\(LuskoRegistry.firstRunInstalled)")
        // The namespace prefix matters: upstream's `PreferenceNamespaceTests`
        // refuses any test suite name that `build.sh`'s cleanup does not sweep.
        let domain = "com.vorssaint.tests.mixer-first-run.\(UUID().uuidString)"
        if let scratch = UserDefaults(suiteName: domain) {
            FeaturePreset.prepareFirstRunAvailability(in: scratch)
            suite.expect(scratch.bool(forKey: "featureAvailable.mixerConfig"),
                         "a clean install leaves mixerConfig INSTALLED — without this "
                            + "the feature is correct and unreachable")
            // The same call must still uninstall what Essential leaves out, or
            // the assertion above would pass for the wrong reason.
            suite.expect(!scratch.bool(forKey: "featureAvailable.switcher"),
                         "and still uninstalls what the Essential preset omits")
            suite.expect(scratch.bool(forKey: "featureAvailable.mixer"),
                         "and still installs what it includes")
            scratch.removePersistentDomain(forName: domain)
        } else {
            suite.expect(false, "a scratch defaults domain could be created")
        }

        // Page ids split on "/", not ".", because feature ids contain dots.
        let split = LuskoRegistry.splitPageID("web.thunk/work")
        suite.expect(split.feature == "web.thunk" && split.instance == "work",
                     "a page id splits into feature and instance: got \(split)")
        let sole = LuskoRegistry.splitPageID("mixerConfig")
        suite.expect(sole.feature == "mixerConfig" && sole.instance == "main",
                     "a bare page id means the sole instance: got \(sole)")

        // PAGE id -> feature. `luskoConfig` declares page "config"; resolving
        // the page id as if it were a feature id rendered "This Lusko page has
        // no view" for Lusko Config in the shipped app.
        let configPage = LuskoRegistry.resolveSettingsPage("config")
        suite.expect(configPage?.featureID == "mixerConfig" && configPage?.instance == "main",
                     "RESOLVE-PAGE: page \"config\" resolves to feature mixerConfig: got \(String(describing: configPage))")
        suite.expect(LuskoRegistry.resolveSettingsPage("folderRules")?.featureID == "folderRules",
                     "RESOLVE-PAGE: a page id equal to its feature id still resolves")
        suite.expect(LuskoRegistry.resolveSettingsPage("webPortal/work")?.instance == "work",
                     "RESOLVE-PAGE: the instance suffix survives resolution")
        suite.expect(LuskoRegistry.resolveSettingsPage("nonexistent") == nil,
                     "RESOLVE-PAGE: an unknown page id does not resolve")
        suite.expect(LuskoRegistry.features(forSettingsPageID: "config").map(\.rawValue) == ["mixerConfig"],
                     "RESOLVE-PAGE: the sidebar visibility lookup finds mixerConfig for page config")
        // Every declared page id must resolve back to the feature that declared it.
        var pageCount = 0
        for kind in LuskoRegistry.all {
            guard let page = kind.descriptor.settingsPageID else { continue }
            pageCount += 1
            suite.expect(LuskoRegistry.resolveSettingsPage(page)?.featureID == kind.descriptor.id,
                         "RESOLVE-PAGE: declared page \"\(page)\" resolves to \(kind.descriptor.id)")
        }
        suite.expect(pageCount > 0, "RESOLVE-PAGE: at least one page was checked")
    }

    // MARK: The guard that pays for the `default:` arms

    private static func integrityGuard(_ suite: TestSuite) {
        // THE SWEEP. Six of upstream's seven per-feature switches are linked
        // into this binary (`Core/FeatureCatalog.swift`,
        // `Core/FeaturePresets.swift` and `UI/Settings/FeatureVisibilitySupport.swift`
        // are all in `build.sh`'s TEST_SOURCES). Every one is called for every
        // case, because four of them return a closed enum of legitimate values
        // and so cannot report a missing arm through what they return — the
        // detection is the side effect, a fall-through landing in
        // `LuskoRegistry.unclaimedLookups`.
        //
        // The seventh and eighth (`hubTitle`, `hubDescription`) live in
        // SwiftUI and are asked by `--config-validate` in the real app.
        LuskoRegistry.resetUnclaimedLookups()
        let realAnswers = AppFeature.allCases.map { feature -> LuskoFeatureAnswers in
            _ = feature.group
            _ = feature.enabledKeys
            _ = feature.permissions
            _ = feature.settingsDestination
            return LuskoFeatureAnswers(featureID: feature.rawValue,
                                       symbolName: feature.symbolName,
                                       energyName: feature.energyProfile.rawValue)
        }
        let observed = LuskoRegistry.unclaimedLookups
        suite.expect(realAnswers.count == AppFeature.allCases.count
                        && realAnswers.count > 60,
                     "the check ran over the whole catalog, not an empty list: "
                        + "\(realAnswers.count) features")
        suite.expect(observed.isEmpty,
                     "NO upstream feature fell through to Lusko's default arms — if "
                        + "this fails, one of their switches has lost an arm: "
                        + "got \(observed.sorted())")

        var declared: [String: String?] = [:]
        for kind in LuskoRegistry.all { declared[kind.descriptor.id] = kind.descriptor.settingsPageID }

        let clean = LuskoRegistryIntegrity.check(answers: realAnswers,
                                                 claimed: LuskoRegistry.claimedIDs,
                                                 declaredSettingsPages: declared,
                                                 observedUnclaimed: observed,
                                                 providesSettingsSurface: { _ in true })
        suite.expect(clean.isEmpty,
                     "a healthy tree produces no integrity findings: got "
                        + clean.map(\.line).joined(separator: " | "))

        // The recorder is what catches a missing arm in a switch whose return
        // type has no sentinel. Proven here against a value that is otherwise
        // perfectly legitimate: `.idle` is a real energy profile.
        let recorded = LuskoRegistryIntegrity.check(
            answers: realAnswers.map { answer in
                answer.featureID == "keepAwake"
                    // Exactly what a LOST `energyProfile` arm returns: `.idle`
                    // is a real, legitimate profile, so nothing about the
                    // value itself is suspicious.
                    ? LuskoFeatureAnswers(featureID: "keepAwake",
                                          symbolName: "moon.zzz.fill",
                                          energyName: "idle")
                    : answer
            },
            claimed: LuskoRegistry.claimedIDs,
            declaredSettingsPages: [:],
            observedUnclaimed: ["keepAwake"],
            providesSettingsSurface: { _ in true })
        suite.expect(recorded.count == 1 && recorded[0].detail.contains("\"keepAwake\""),
                     "a fall-through with an entirely plausible return value is still "
                        + "caught, because the LOOKUP was recorded: got "
                        + recorded.map(\.line).joined(separator: " | "))

        // The surface question is asked by PAGE id. A bridge that only knows
        // feature ids (the bug) must be reported for luskoConfig/config.
        let featureIDs = Set(LuskoRegistry.all.map { $0.descriptor.id })
        let blind = LuskoRegistryIntegrity.check(answers: realAnswers,
                                                 claimed: LuskoRegistry.claimedIDs,
                                                 declaredSettingsPages: declared,
                                                 providesSettingsSurface: { featureIDs.contains($0) })
        suite.expect(blind.count == 1 && blind[0].severity == .error
                        && blind[0].detail.contains("\"mixerConfig\"")
                        && blind[0].detail.contains("\"config\""),
                     "PAGE-ID-CHECK: a declared page id that does not resolve by PAGE id is an error: got "
                        + blind.map(\.line).joined(separator: " | "))
        let pageAware = LuskoRegistryIntegrity.check(
            answers: realAnswers, claimed: LuskoRegistry.claimedIDs,
            declaredSettingsPages: declared,
            providesSettingsSurface: { LuskoRegistry.resolveSettingsPage($0) != nil })
        suite.expect(pageAware.isEmpty,
                     "PAGE-ID-CHECK: resolving by page id satisfies every declared page: got "
                        + pageAware.map(\.line).joined(separator: " | "))

        // Not being able to ask is reported as UNCHECKED, not as a pass.
        let unchecked = LuskoRegistryIntegrity.check(answers: realAnswers,
                                                     claimed: LuskoRegistry.claimedIDs,
                                                     declaredSettingsPages: declared,
                                                     providesSettingsSurface: nil)
        suite.expect(unchecked.count == 30
                        && unchecked.allSatisfy { $0.severity == .warning
                                                    && $0.detail.contains("UNCHECKED") },
                     "a caller that cannot link the bridge says so, for ALL of the features "
                        + "that declare a page: got "
                        + unchecked.map(\.line).joined(separator: " | "))

        // An upstream feature that lost its own switch arm falls into our
        // table. This is the §1.6 failure mode, and it must be an ERROR.
        var wounded = realAnswers
        let switcherIndex = wounded.firstIndex { $0.featureID == "switcher" }!
        wounded[switcherIndex] = LuskoFeatureAnswers(
            featureID: "switcher",
            symbolName: LuskoRegistry.unclaimedSymbolName)
        let fellThrough = LuskoRegistryIntegrity.check(answers: wounded,
                                                       claimed: LuskoRegistry.claimedIDs,
                                                       declaredSettingsPages: declared,
                                                       providesSettingsSurface: { _ in true })
        suite.expect(fellThrough.count == 1
                        && fellThrough[0].severity == .error
                        && fellThrough[0].detail.contains("\"switcher\""),
                     "an upstream case resolving through our default is an error naming it: "
                        + "got " + fellThrough.map(\.line).joined(separator: " | "))

        // The same, detected through a TITLE rather than a symbol — which is
        // the only way `--config-validate` can catch a missing `hubTitle` arm.
        var woundedTitle = realAnswers
        let notchIndex = woundedTitle.firstIndex { $0.featureID == "notch" }!
        woundedTitle[notchIndex] = LuskoFeatureAnswers(
            featureID: "notch",
            symbolName: "macbook",
            title: LuskoRegistry.unclaimedDescriptor(for: "notch").title)
        let titleFellThrough = LuskoRegistryIntegrity.check(
            answers: woundedTitle,
            claimed: LuskoRegistry.claimedIDs,
            declaredSettingsPages: declared,
            providesSettingsSurface: { _ in true })
        suite.expect(titleFellThrough.count == 1
                        && titleFellThrough[0].detail.contains("\"notch\""),
                     "a missing hubTitle arm is caught by the title, not just the symbol: "
                        + "got " + titleFellThrough.map(\.line).joined(separator: " | "))

        // A typo in a descriptor's id produces a feature nobody can install.
        let ghost = LuskoRegistryIntegrity.check(answers: realAnswers,
                                                 claimed: ["mixerConfigg"],
                                                 declaredSettingsPages: ["mixerConfigg": "config"],
                                                 providesSettingsSurface: { _ in true })
        suite.expect(ghost.contains { $0.severity == .error
                                        && $0.detail.contains("mixerConfigg") },
                     "a registry id with no AppFeature case is an error: got "
                        + ghost.map(\.line).joined(separator: " | "))

        // THE UNREACHABLE-FEATURE GUARD. A feature that declares a settings
        // page the bridge cannot produce is shipped and dead.
        let dead = LuskoRegistryIntegrity.check(answers: realAnswers,
                                                claimed: LuskoRegistry.claimedIDs,
                                                declaredSettingsPages: declared,
                                                providesSettingsSurface: { _ in false })
        suite.expect(dead.count == 30
                        && dead.allSatisfy { $0.severity == .error
                                               && $0.detail.contains("returns no view") },
                     "a declared settings page with no view is an error, for each "
                        + "feature that declares one: got "
                        + dead.map(\.line).joined(separator: " | "))

        // A feature that declares NO page is not expected to have a view.
        let noPage = LuskoRegistryIntegrity.check(answers: realAnswers,
                                                  claimed: LuskoRegistry.claimedIDs,
                                                  declaredSettingsPages: ["mixerConfig": nil],
                                                  providesSettingsSurface: { _ in false })
        suite.expect(noPage.isEmpty,
                     "a feature with no declared page is not asked for a view: got "
                        + noPage.map(\.line).joined(separator: " | "))
    }

    // MARK: The status item plan (WP-D's interface)

    private static func statusItemPlan(_ suite: TestSuite) {
        // Round trip through an identifier whose BOTH halves contain dots.
        // A dot-joined scheme cannot survive this, which is the whole reason
        // the separator is "/".
        let slot = LuskoStatusItemSlot(featureID: "web.thunk", instanceID: "env.work",
                                       title: "thunk", symbolName: "note.text")
        suite.expect(slot.id == "web.thunk/env.work", "slot id: got \(slot.id)")
        suite.expect(slot.autosaveName == "mixer.status.web.thunk/env.work",
                     "autosave name: got \(slot.autosaveName)")
        suite.expect(slot.buttonIdentifier == slot.autosaveName,
                     "the button identifier is the autosave name")
        let parsed = LuskoStatusItemPlan.parse(buttonIdentifier: slot.buttonIdentifier)
        suite.expect(parsed?.feature == "web.thunk" && parsed?.instance == "env.work",
                     "a click traces back to its instance: got \(String(describing: parsed))")

        // Anything not ours must be refused, because this is called on every
        // status item click including upstream's own.
        suite.expect(LuskoStatusItemPlan.parse(buttonIdentifier: "vorssaint.metric.cpu") == nil,
                     "an upstream metric identifier is not ours")
        suite.expect(LuskoStatusItemPlan.parse(buttonIdentifier: "mixer.status.noslash") == nil,
                     "an identifier with no instance half is rejected")
        suite.expect(LuskoStatusItemPlan.parse(buttonIdentifier: "mixer.status./beta") == nil,
                     "an empty feature half is rejected")
        suite.expect(LuskoStatusItemPlan.parse(buttonIdentifier: "mixer.status.alpha/") == nil,
                     "an empty instance half is rejected")

        // Availability gates the whole feature, and `wantsStatusItem` gates
        // each instance. The fixture has three instances, two of which want an
        // item, so both gates discriminate.
        let registry: [any LuskoFeatureKind.Type] = [LuskoTestInstancedFeature.self]
        let on = LuskoStatusItemPlan.wanted(in: registry, isAvailable: { _ in true })
        suite.expect(on.map(\.id) == ["test.instanced/alpha", "test.instanced/beta.two"],
                     "only the instances that want an item get one, in order: "
                        + "got \(on.map(\.id))")
        let off = LuskoStatusItemPlan.wanted(in: registry, isAvailable: { _ in false })
        suite.expect(off.isEmpty,
                     "uninstalling the feature removes every one of its items: "
                        + "got \(off.map(\.id))")

        // A single-instance feature contributes nothing unless it asks.
        let single = LuskoStatusItemPlan.wanted(in: [LuskoConfigFeature.self],
                                                isAvailable: { _ in true })
        suite.expect(single.isEmpty,
                     "mixerConfig wants no menu bar item: got \(single.map(\.id))")

        // The reconcile diff: one to remove, one to create, one to keep.
        let diff = LuskoStatusItemPlan.reconcile(
            existing: ["test.instanced/alpha", "test.instanced/stale"],
            wanted: on)
        suite.expect(diff.remove == ["test.instanced/stale"], "stale removed: got \(diff.remove)")
        suite.expect(diff.create.map(\.id) == ["test.instanced/beta.two"],
                     "new created: got \(diff.create.map(\.id))")
        suite.expect(diff.update.map(\.id) == ["test.instanced/alpha"],
                     "existing updated in place: got \(diff.update.map(\.id))")
    }

    // MARK: The web app record (WP-C's interface)

    private static func webAppRecords(_ suite: TestSuite) {
        let thunk = LuskoWebAppRecord(
            id: "web.thunk",
            displayName: "thunk",
            symbolName: "note.text",
            environments: [
                LuskoWebEnvironment(id: "work", name: "Work",
                                    url: URL(string: "https://example.test/thunk/")!),
                LuskoWebEnvironment(id: "home", name: "Home",
                                    url: URL(string: "https://host.example.ts.net:5553/")!),
            ],
            defaultEnvironmentID: "work",
            showInMenuBar: true)

        suite.expect(thunk.problems.isEmpty,
                     "a well-formed record has no problems: got "
                        + thunk.problems.map(\.line).joined(separator: " | "))
        suite.expect(thunk.environments[0].allowedHosts == ["*.example.test"],
                     "allowedHosts defaults to the URL's domain and subdomains: "
                        + "got \(thunk.environments[0].allowedHosts)")

        // selected → declared default → first, and the middle step is the one
        // that is easy to get wrong.
        suite.expect(thunk.environment(selected: "home")?.id == "home",
                     "an explicit selection wins")
        suite.expect(thunk.environment(selected: nil)?.id == "work",
                     "with nothing selected the DECLARED default wins, not the first: "
                        + "got \(String(describing: thunk.environment(selected: nil)?.id))")
        suite.expect(thunk.environment(selected: "gone")?.id == "work",
                     "an unknown selection falls back to the declared default")

        // The record becomes exactly one instance, and carries its own menu
        // bar intent.
        suite.expect(thunk.instance.id == "web.thunk"
                        && thunk.instance.wantsStatusItem,
                     "showInMenuBar becomes wantsStatusItem: got \(thunk.instance)")
        var quiet = thunk
        quiet.showInMenuBar = false
        suite.expect(!quiet.instance.wantsStatusItem,
                     "and false stays false")

        // Validation that names what is broken.
        var broken = thunk
        broken.defaultEnvironmentID = "nope"
        suite.expect(broken.problems.contains { $0.severity == .warning
                                                  && $0.detail.contains("nope") },
                     "a missing default environment is named: got "
                        + broken.problems.map(\.line).joined(separator: " | "))

        var duplicated = thunk
        duplicated.environments.append(
            LuskoWebEnvironment(id: "work", name: "Work again",
                                url: URL(string: "https://example.invalid/")!))
        suite.expect(duplicated.problems.contains { $0.severity == .error
                                                      && $0.detail.contains("\"work\"") },
                     "a duplicate environment id is an error: got "
                        + duplicated.problems.map(\.line).joined(separator: " | "))

        var slashed = thunk
        slashed.id = "web/thunk"
        suite.expect(slashed.problems.contains { $0.detail.contains("separator") },
                     "an id containing the instance separator is rejected: got "
                        + slashed.problems.map(\.line).joined(separator: " | "))

        var empty = thunk
        empty.environments = []
        suite.expect(empty.problems.contains { $0.detail.contains("No environments") },
                     "a record with no environments is an error")

        var zoomed = thunk
        zoomed.zoom = 9
        suite.expect(zoomed.problems.contains { $0.detail.contains("9.0") },
                     "an out-of-range zoom is named with its value: got "
                        + zoomed.problems.map(\.line).joined(separator: " | "))

        var insecure = thunk
        insecure.environments[1].allowsInsecureTLS = true
        suite.expect(insecure.problems.contains { $0.severity == .warning
                                                    && $0.detail.contains("allowsInsecureTLS") },
                     "an insecure environment warns but does not fail")

        // The user agent's on-disk spelling is part of the file's contract.
        suite.expect(encodedUserAgent(.safari) == "\"safari\"",
                     "safari encodes as a tag: got \(encodedUserAgent(.safari))")
        suite.expect(encodedUserAgent(.custom("Bot/1")) == "\"custom:Bot\\/1\"",
                     "a custom agent encodes with its prefix: got \(encodedUserAgent(.custom("Bot/1")))")
    }

    private static func encodedUserAgent(_ choice: LuskoUserAgentChoice) -> String {
        guard let data = try? JSONEncoder().encode(choice) else { return "<encode failed>" }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: A preset may not uninstall a Lusko feature

    /// solar.io's rule, verbatim: "Our features cannot be disabled from the main
    /// UI. We will still want to turn our things on/off." Both halves are
    /// asserted here, because either one alone passes for the wrong reason: an
    /// exemption that pinned our features permanently ON would satisfy the
    /// first, and a policy that broke presets outright would satisfy it too.
    ///
    /// What this drives is the SHIPPED decision function — the one
    /// `FeatureRuntime.apply(_:)` calls. `App/FeatureRuntime.swift` itself is
    /// not in `build.sh`'s TEST_SOURCES (it is the AppKit launch path) and its
    /// write loop is deliberately NOT re-implemented here. The join is exact
    /// and worth stating: `replaceAvailable` writes `selected.contains(feature)`
    /// to every case's availability key, so membership of the returned set IS
    /// the value written.
    private static func presetPolicy(_ suite: TestSuite) {
        let domain = "com.vorssaint.tests.mixer-preset.\(UUID().uuidString)"
        guard let scratch = UserDefaults(suiteName: domain) else {
            suite.expect(false, "a scratch defaults domain could be created")
            return
        }
        defer { scratch.removePersistentDomain(forName: domain) }

        // The state a person chose by hand: our feature installed, and an
        // upstream feature the Essential preset does not name installed too.
        scratch.set(true, forKey: "featureAvailable.mixerConfig")
        scratch.set(true, forKey: "featureAvailable.switcher")

        // The REAL preset, read out of upstream's own table.
        let selected = LuskoPresetPolicy.selection(
            for: FeaturePreset.essential.features, in: scratch)

        suite.expect(selected.contains(.luskoConfig),
                     "pressing a preset leaves an INSTALLED Lusko feature installed: got "
                        + "\(selected.contains(.luskoConfig))")
        suite.expect(!selected.contains(.switcher),
                     "...while the preset STILL uninstalls the upstream feature it omits "
                        + "— without this half the test would pass if presets stopped working")
        suite.expect(selected.contains(.keepAwake),
                     "...and still installs the upstream features it names")

        // The other direction. Pinning ours permanently on is not what was
        // asked for: a Lusko feature the user removed must stay removed.
        scratch.set(false, forKey: "featureAvailable.mixerConfig")
        let afterUninstall = LuskoPresetPolicy.selection(
            for: FeaturePreset.essential.features, in: scratch)
        suite.expect(!afterUninstall.contains(.luskoConfig),
                     "a preset does not reinstall a Lusko feature the user uninstalled")
        suite.expect(!afterUninstall.contains(.switcher),
                     "and the upstream half is unchanged by our exemption")

        // The policy is built from the registry, not from one hardcoded case.
        // Spelled as raw values so reverting U1 (M-E26) is a NAMED failure,
        // not a build error in this file.
        suite.expect(Set(LuskoPresetPolicy.registeredFeatures().map(\.rawValue))
                        == ["mixerConfig", "webPortal", "cameraMic", "float", "capturePlus", "cloudMount", "flash", "downloader", "measure", "folderRules", "writer", "player", "clipboardOrganizer", "processes", "dictation", "jiggler", "deskSetups", "renamer", "diskUsage", "otp", "askAI", "timeZones", "nowPlaying", "editFile", "convert", "shareFiles", "jotCalc", "shareShield", "meetingNotes", "noticed"],
                     "the policy covers every registered Lusko feature: got "
                        + "\(LuskoPresetPolicy.registeredFeatures())")
    }
}

// MARK: - WP-E: Camera & Mic, read back through UPSTREAM's switches (T22)

extension LuskoAdapterTests {
    /// Every value is hardcoded. `AppFeature.cameraMic.*` goes through the real
    /// enum and the real `default:` arms into `LuskoRegistry`, so a descriptor
    /// edit breaks the named line (mutation M-E23).
    ///
    /// The case is looked up by raw value rather than named as
    /// `AppFeature.cameraMic`, so reverting U1 (M-E26) is a NAMED failure here
    /// and in `LuskoRegistryIntegrity` check 1, not a build error.
    static func cameraMicDescriptor(_ suite: TestSuite) {
        guard let feature = AppFeature(rawValue: "cameraMic") else {
            suite.expect(false, "AppFeature has a cameraMic case (U1): it does not")
            return
        }
        suite.expect(feature.rawValue == "cameraMic",
                     "cameraMic's raw value is its persisted identity: got \(feature.rawValue)")
        suite.expect(feature.availabilityKey == "featureAvailable.cameraMic",
                     "cameraMic's install flag is spelled upstream's way: got \(feature.availabilityKey)")
        suite.expect(feature.symbolName == "web.camera.fill",
                     "cameraMic's symbolName resolves through LuskoRegistry: got \(feature.symbolName)")
        suite.expect(feature.group == .tools,
                     "cameraMic sits in the Tools hub section: got \(feature.group)")
        // Q6 option (c), owner-confirmed 2026-10-10: permissions behind ONE
        // enable key, read through upstream's real `activeFeatures(using:)`.
        suite.expect(feature.enabledKeys == ["mixer.cameraMic.captureEnabled"],
                     "Q6(c): cameraMic has exactly one enable key, mixer.cameraMic.captureEnabled: "
                        + "got \(feature.enabledKeys)")
        suite.expect(feature.permissions == [.camera, .microphone],
                     "Q6(c): cameraMic declares camera and microphone: got \(feature.permissions)")
        func users(_ permission: AppPermission, on: Set<String>) -> Bool {
            AppFeature.activeFeatures(using: permission,
                                      isAvailable: { _ in true },
                                      boolFor: { on.contains($0) },
                                      stringFor: { _ in nil }).contains(feature)
        }
        suite.expect(!users(.camera, on: []) && !users(.microphone, on: []),
                     "Q6(c): installed with capture OFF, cameraMic is not an active camera or "
                        + "microphone user")
        suite.expect(users(.camera, on: ["mixer.cameraMic.captureEnabled"])
                        && users(.microphone, on: ["mixer.cameraMic.captureEnabled"]),
                     "Q6(c): with capture ON, cameraMic is an active camera and microphone user")
        suite.expect(feature.settingsDestination.page == .mixer("cameraMic"),
                     "the hub row points at SettingsPage.mixer(\"cameraMic\") — the page id "
                        + "MUST equal the feature id: got \(feature.settingsDestination.page)")

        let defaults = LuskoRegistry.defaults
        suite.expect(defaults["featureAvailable.cameraMic"] as? Bool == false,
                     "cameraMic ships UNINSTALLED: got "
                        + "\(String(describing: defaults["featureAvailable.cameraMic"]))")
        suite.expect(!LuskoRegistry.firstRunInstalled.contains(feature),
                     "a clean install does not install cameraMic")

        suite.expect(LuskoCameraMicFeature.descriptor.panelSectionID == "cameraMic",
                     "one Camera & Mic panel section (Q5): got "
                        + "\(LuskoCameraMicFeature.descriptor.panelSectionID ?? "nil")")
        suite.expect(!LuskoCameraMicFeature.descriptor.isInstanced,
                     "cameraMic is single-instance")
    }
}
