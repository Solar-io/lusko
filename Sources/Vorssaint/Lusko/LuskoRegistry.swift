// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// THE ONE ARRAY. The only file in the tree that lists Lusko's features, and
// the only thing a new feature has to be added to besides upstream's enum.
//
// WHY AN EXPLICIT ARRAY AND NOT AUTO-DISCOVERY
//
// Swift in a statically linked binary has no conformance enumeration. It can
// be faked with `objc_copyClassList` plus a conformance check, and it is a bad
// trade: it costs launch time, it is invisible to the compiler, and a feature
// that fails to register fails SILENTLY AT RUNTIME instead of loudly at build
// time. One line in a greppable array is better. This paragraph is the reason,
// written down so nobody re-proposes it as an improvement.
//
// WHAT THE `default:` ARMS COST US, AND THE GUARD THAT PAYS FOR IT
//
// Giving upstream's per-feature switches a `default:` is what makes a Lusko
// feature cost one appended enum line instead of seven edits. The price is
// that the compiler stops demanding an arm for THEIR features too: if an
// upstream arm is lost during a rebase conflict, that feature quietly falls
// into this table and renders a placeholder instead of failing to build.
//
// So the placeholder is deliberately LOUD — see `unclaimedDescriptor` — and
// `LuskoRegistryIntegrity` turns "an upstream case resolved through our
// default" into a named test failure. That guard is not optional; it is the
// other half of the adapter.

import Foundation

enum LuskoRegistry {
    /// Every Lusko feature. One line each. Append; never reorder for taste.
    static let all: [any LuskoFeatureKind.Type] = [
        LuskoConfigFeature.self,
        LuskoWebPortalFeature.self,
        LuskoCameraMicFeature.self,
        LuskoFloatFeature.self,
        LuskoCapturePlusFeature.self,
        LuskoCloudMountFeature.self,
        LuskoFlashFeature.self,
        LuskoRenamerFeature.self,
        LuskoDiskUsageFeature.self,
        LuskoDLFeature.self,
        LuskoMeasureFeature.self,
        LuskoRulesFeature.self,
        LuskoWriterFeature.self,
        LuskoPlayerFeature.self,
        LuskoClipFeature.self,
        LuskoProcessesFeature.self,
        LuskoDictationFeature.self,
        LuskoJigglerFeature.self,
        LuskoOTPFeature.self,
        LuskoDeskSetupsFeature.self,
        LuskoAskAIFeature.self,
        LuskoTimeZonesFeature.self,
        LuskoNowPlayingFeature.self,
        LuskoEditFileFeature.self,
        LuskoConvertFeature.self,
        LuskoShareFilesFeature.self,
        LuskoJotCalcFeature.self,
        LuskoShareShieldFeature.self,
        LuskoMeetingNotesFeature.self,
        LuskoNoticedFeature.self,
    ]

    /// The raw values this table claims. Anything else that reaches our
    /// `default:` arms is an upstream feature that lost its own arm.
    static let claimedIDs: Set<String> = Set(all.map { $0.descriptor.id })

    static func kind(forID id: String) -> (any LuskoFeatureKind.Type)? {
        all.first { $0.descriptor.id == id }
    }

    static func descriptor(forID id: String) -> LuskoFeatureDescriptor? {
        kind(forID: id)?.descriptor
    }

    // MARK: - The adapter's answers
    //
    // Each of these is the body of exactly one `default:` arm in one of
    // upstream's switches. They are delegations, never logic: the moment one
    // of them grows an `if`, the thing it is deciding belongs in the
    // descriptor instead.

    static func descriptor(for feature: AppFeature) -> LuskoFeatureDescriptor {
        descriptor(forID: feature.rawValue) ?? unclaimedDescriptor(for: feature.rawValue)
    }

    /// The SF Symbol nothing upstream uses, so its appearance anywhere is
    /// proof that a feature fell through to us. Checked against the tree:
    /// `git grep questionmark.square.dashed` returns only this file.
    static let unclaimedSymbolName = "questionmark.square.dashed"

    /// Appears in the placeholder's title and summary. A single grep-able
    /// token, so a screenshot, a log line and a test can all recognise it.
    static let unclaimedMarker = "MIXER-UNCLAIMED"

    private static let unclaimedLock = NSLock()
    private static var observedUnclaimed: Set<String> = []

    /// Every id that has reached `unclaimedDescriptor` in this process.
    ///
    /// WHY A RECORDER AND NOT JUST THE SENTINEL VALUES: three of upstream's
    /// seven per-feature switches return a CLOSED enum of legitimate values
    /// (`FeatureGroup`, `AppPermission`, `FeatureEnergyProfile`). There is no
    /// value we could return from those that is distinguishable from a real
    /// answer, so a missing arm in `energyProfile` cannot be detected by
    /// inspecting what came back. Recording the lookup itself catches all
    /// seven uniformly.
    ///
    /// It is diagnostic only, bounded by the size of `AppFeature.allCases`,
    /// and read by `LuskoRegistryIntegrity` and `--config-validate`.
    static var unclaimedLookups: Set<String> {
        unclaimedLock.lock()
        defer { unclaimedLock.unlock() }
        return observedUnclaimed
    }

    /// For tests that deliberately provoke a lookup and then want a clean
    /// slate. Never called by the app.
    static func resetUnclaimedLookups() {
        unclaimedLock.lock()
        observedUnclaimed.removeAll()
        unclaimedLock.unlock()
    }

    /// What our `default:` arms answer for a feature this table does not
    /// claim. It is intentionally hideous and self-describing: this state is a
    /// BUG — an upstream switch arm has gone missing — and a tasteful
    /// placeholder would let it ship.
    static func unclaimedDescriptor(for id: String) -> LuskoFeatureDescriptor {
        unclaimedLock.lock()
        observedUnclaimed.insert(id)
        unclaimedLock.unlock()
        return LuskoFeatureDescriptor(
            id: id,
            group: .tools,
            symbolName: unclaimedSymbolName,
            title: "\(unclaimedMarker): \(id)",
            summary: "\(unclaimedMarker): \"\(id)\" is not a Lusko feature, but it "
                + "reached Lusko's default switch arm — which means one of upstream's "
                + "own per-feature switches has lost its arm for it, probably in a "
                + "rebase conflict. Restore that arm. See LuskoRegistry.",
            availableByDefault: false)
    }

    /// `FeatureRuntime.bindings` merges this in.
    ///
    /// Built from `all`, so a registered feature cannot forget to bind. Every
    /// entry is a closure over a STATIC function, so merely building this
    /// dictionary instantiates nothing — upstream's own contract
    /// (`App/FeatureRuntime.swift:6-11`), kept deliberately.
    static var bindings: [AppFeature: () -> Void] {
        var built: [AppFeature: () -> Void] = [:]
        for kind in all {
            guard let feature = AppFeature(rawValue: kind.descriptor.id) else { continue }
            built[feature] = { kind.sync() }
        }
        return built
    }

    /// Registered defaults for our features.
    ///
    /// Registered AFTER `AppFeature.availabilityDefaults` in `Defaults.register()`,
    /// which is what lets a Lusko feature ship uninstalled without editing
    /// upstream's `availabilityDefaults` (a later registration of the same key
    /// replaces the earlier one in the registration domain).
    static var defaults: [String: Any] {
        var built: [String: Any] = [:]
        for kind in all {
            built[kind.descriptor.availabilityKey] = kind.descriptor.availableByDefault
        }
        return built
    }

    /// Registered defaults for Lusko's own PREFERENCES (not availability):
    /// Float's hotkey roles plus Measure's keys. `Defaults.registeredDefaults`
    /// merges this in, which is what puts every key here into SettingsBackup
    /// (`SettingsBackupSupport.exportKeys()` starts from the registered keys).
    /// A Lusko feature whose preferences should travel with a backup adds its
    /// dictionary here; nothing else in upstream changes.
    static var preferenceDefaults: [String: Any] {
        LuskoFloatHotkeys.defaults.merging(LuskoMeasureDefaults.registered) { _, measure in measure }
            .merging(LuskoRulesDefaults.registered) { _, rules in rules }
            .merging(LuskoOrganizerDefaults.registered) { _, organizer in organizer }
            .merging(LuskoWriterDefaults.registered()) { _, writer in writer }
            .merging(LuskoUpdateSupport.registered) { _, update in update }
            .merging(LuskoPlayerDefaults.registered) { _, player in player }  // LUSKO: WP-P pill toggle
            .merging(LuskoClipDefaults.registered) { _, clip in clip }
            .merging(LuskoProcessesDefaults.registered) { _, processes in processes }
            .merging(LuskoDictationDefaults.registered) { _, dictation in dictation }
            .merging(LuskoJigglerDefaults.registered) { _, jiggler in jiggler }
            .merging(LuskoDeskSetupsDefaults.registered) { _, desk in desk }
            .merging(LuskoOTPDefaults.registered) { _, otp in otp }
            .merging(LuskoAskAIDefaults.registered) { _, askAI in askAI }  // LUSKO: Ask AI shortcut and translate language
            .merging(LuskoTimeZonesDefaults.registered) { _, zones in zones }  // LUSKO: Time Zones cities, hours, menu bar and shortcut
            .merging(LuskoNowPlayingDefaults.registered) { _, nowPlaying in nowPlaying }
            .merging(LuskoEditFileDefaults.registered) { _, editFile in editFile }
            .merging(LuskoConvertDefaults.registered) { _, convert in convert }
            .merging(LuskoShareDefaults.registered) { _, share in share }  // LUSKO: Share Files expiry, zip and account
            .merging(LuskoJotCalcDefaults.registered) { _, jotCalc in jotCalc }  // LUSKO: JotCalc live rates, on unless switched off
            .merging(LuskoKeptEditDefaults.registered) { _, kept in kept }
            .merging(LuskoShareShieldDefaults.registered) { _, shield in shield }  // LUSKO: Share shield's choices and shortcut
            .merging(LuskoMeetingDefaults.registered) { _, meeting in meeting }  // LUSKO: Meeting Notes shortcut, language, audio
            .merging(LuskoNoticedDefaults.registered) { _, noticed in noticed }  // LUSKO: apps Lusko noticed never looks at
            .merging(LuskoNeverLearn.registered) { _, never in never }  // LUSKO: apps Lusko never learns from
            .merging(LuskoNavDefaults.registered) { _, nav in nav }  // LUSKO: IA restructure (favorites, monitor tabs)
            .merging(LuskoNightlyBackupDefaults.registered) { _, backup in backup }  // LUSKO: nightly local backup switch and retention
            .merging(LuskoThemeSelection.registered) { _, theme in theme }  // LUSKO: light and dark themes, command bar appearance
    }

    /// The Lusko features a CLEAN INSTALL starts with.
    ///
    /// Upstream shapes a clean install from the Essential preset and writes
    /// `false` for every case that preset does not name
    /// (`FeaturePreset.prepareFirstRunAvailability`). That loop runs before
    /// any user interaction and it cannot know about us, so without unioning
    /// this in, every Lusko feature is switched OFF on a clean install and its
    /// settings page never appears — correct code that nothing can reach.
    ///
    /// This was found by running the installed app, not by reading it. A unit
    /// test cannot see it: the loop is in `AppDelegate`'s launch path.
    static var firstRunInstalled: Set<AppFeature> {
        var features: Set<AppFeature> = []
        for kind in all where kind.descriptor.availableByDefault {
            guard let feature = AppFeature(rawValue: kind.descriptor.id) else { continue }
            features.insert(feature)
        }
        return features
    }

    /// Capture+ drives upstream's Screenshot tool, which the Essential preset does
    /// not install: without this, installing Capture+ from the hub leaves every
    /// capture refused with "The Screenshot tool is not installed in Lusko." So
    /// the tool is installed, through the hub's own path, the first time a
    /// capture needs it and Capture+ is installed.
    static func needsScreenshotTool(capturePlusInstalled: Bool, screenshotInstalled: Bool) -> Bool {
        capturePlusInstalled && !screenshotInstalled
    }

    /// The Settings page a Lusko feature's hub row points at.
    /// `.features` — the hub itself — is upstream's own honest fallback for a
    /// feature with no configuration surface, and it is ours too.
    static func settingsDestination(for feature: AppFeature) -> FeatureSettingsDestination {
        guard let pageID = descriptor(forID: feature.rawValue)?.settingsPageID else {
            return FeatureSettingsDestination(.features)
        }
        return FeatureSettingsDestination(.mixer(pageID))
    }

    /// Which Lusko feature keeps a given Lusko settings page alive.
    ///
    /// This is what makes uninstalling from the hub actually REMOVE the page
    /// from the sidebar (`UI/Settings/SettingsView.swift:143-147` filters on
    /// it), rather than leaving a row that opens an empty view.
    static func features(forSettingsPageID pageID: String) -> [AppFeature] {
        let owner = splitPageID(pageID).feature
        return all.compactMap { kind in
            guard kind.descriptor.settingsPageID == owner,
                  let feature = AppFeature(rawValue: kind.descriptor.id) else { return nil }
            return feature
        }
    }

    /// A page id is `<featureID>` or `<featureID>/<instanceID>`.
    ///
    /// Same `/` separator, and the same reason, as
    /// `LuskoStatusItemPlan.slotID`: feature ids contain dots, so a dot cannot
    /// be the separator. It lives here rather than in the SwiftUI bridge so it
    /// can be tested without an application.
    static func splitPageID(_ pageID: String) -> (feature: String, instance: String) {
        guard let separator = pageID.firstIndex(of: "/") else {
            return (pageID, LuskoFeatureInstance.soleID)
        }
        return (String(pageID[pageID.startIndex..<separator]),
                String(pageID[pageID.index(after: separator)...]))
    }

    /// A settings PAGE id → the feature that owns it, plus the instance.
    ///
    /// A page id is the descriptor's `settingsPageID`, which is NOT always the
    /// feature id (`luskoConfig` owns page `config`). Looking a page id up as
    /// a feature id is the bug that rendered "This Lusko page has no view" for
    /// Lusko Config. Resolution is by declared page id first; a feature that
    /// declares no page id of its own still answers to its feature id.
    static func resolveSettingsPage(_ pageID: String)
        -> (featureID: String, instance: String)? {
        let split = splitPageID(pageID)
        if let kind = all.first(where: { $0.descriptor.settingsPageID == split.feature }) {
            return (kind.descriptor.id, split.instance)
        }
        if let kind = all.first(where: { $0.descriptor.id == split.feature }) {
            return (kind.descriptor.id, split.instance)
        }
        return nil
    }

    /// Title of our Settings sidebar section (`settingsSections()`).
    static let settingsSectionTitle = "Lusko"

    /// Every Lusko feature that declares a settings page, in registration
    /// order. The sidebar and the command bar both read this.
    static var settingsPages: [(pageID: String, descriptor: LuskoFeatureDescriptor)] {
        all.compactMap { kind in
            guard let pageID = kind.descriptor.settingsPageID else { return nil }
            return (pageID, kind.descriptor)
        }
    }

    // MARK: - Instances

    /// Every live instance of every available Lusko feature, flattened.
    static func instances(isAvailable: (String) -> Bool)
        -> [(featureID: String, instance: LuskoFeatureInstance)] {
        var flattened: [(String, LuskoFeatureInstance)] = []
        for kind in all where isAvailable(kind.descriptor.id) {
            for instance in kind.instances() {
                flattened.append((kind.descriptor.id, instance))
            }
        }
        return flattened
    }
}

// MARK: - Integrity

/// What one `AppFeature` case answers, gathered from upstream's own switches.
///
/// The caller supplies these rather than this file reading them, for one
/// reason: the test binary links `Core/FeatureCatalog.swift` but NOT
/// `UI/Settings/FeatureHubSettings.swift` or `Core/FeaturePresets.swift`, so a
/// unit test can only ask four of the seven questions. `--config-validate`
/// runs inside the real app, where all seven are linked, and asks all of them.
/// Same check, two callers, different coverage — and the difference is stated
/// rather than hidden.
struct LuskoFeatureAnswers {
    var featureID: String
    var symbolName: String?
    var title: String?
    var summary: String?
    var energyName: String?

    init(featureID: String,
         symbolName: String? = nil,
         title: String? = nil,
         summary: String? = nil,
         energyName: String? = nil) {
        self.featureID = featureID
        self.symbolName = symbolName
        self.title = title
        self.summary = summary
        self.energyName = energyName
    }

    /// True when any answer carries the unclaimed sentinel.
    var looksUnclaimed: Bool {
        if symbolName == LuskoRegistry.unclaimedSymbolName { return true }
        for text in [title, summary, energyName] {
            if text?.contains(LuskoRegistry.unclaimedMarker) == true { return true }
        }
        return false
    }
}

enum LuskoRegistryIntegrity {
    static let scope = "MixerRegistry"

    /// The §1.6 guard, in full.
    ///
    /// - Parameters:
    ///   - answers: one entry per `AppFeature.allCases`, carrying whichever of
    ///     upstream's per-feature answers the caller is able to ask for.
    ///   - claimed: `LuskoRegistry.claimedIDs`.
    ///   - observedUnclaimed: ids that actually reached
    ///     `LuskoRegistry.unclaimedDescriptor` while `answers` was being
    ///     gathered. This is what catches a missing arm in a switch whose
    ///     return type has no sentinel value — `group`, `permissions` and
    ///     `energyProfile` all return closed enums of legitimate values.
    ///   - providesSettingsSurface: given a settings PAGE id (the descriptor's
    ///     `settingsPageID`, which need not equal the feature id), does the
    ///     SwiftUI bridge actually return a view for it? Pass `nil` when the caller
    ///     cannot link the bridge — and then that check is reported as
    ///     UNCHECKED rather than as passing.
    static func check(answers: [LuskoFeatureAnswers],
                      claimed: Set<String>,
                      declaredSettingsPages: [String: String?],
                      observedUnclaimed: Set<String> = [],
                      providesSettingsSurface: ((String) -> Bool)?) -> [LuskoConfigProblem] {
        var found: [LuskoConfigProblem] = []
        let known = Set(answers.map(\.featureID))

        // 1. Our table must not name a feature that does not exist. A typo in
        //    a raw value produces a feature nobody can ever install, with no
        //    error anywhere.
        for id in claimed.sorted() where !known.contains(id) {
            found.append(LuskoConfigProblem(
                scope: scope, severity: .error,
                detail: "LuskoRegistry claims \"\(id)\" but AppFeature has no case with "
                    + "that raw value. The feature would never appear in the hub. "
                    + "Add the case, or fix the id in its descriptor."))
        }

        // 2. No upstream case may resolve through our default arm. This is the
        //    cost of removing the compiler's exhaustiveness check, and this is
        //    the guard that pays for it.
        for answer in answers where !claimed.contains(answer.featureID) {
            guard answer.looksUnclaimed
                    || observedUnclaimed.contains(answer.featureID) else { continue }
            found.append(LuskoConfigProblem(
                scope: scope, severity: .error,
                detail: "Upstream feature \"\(answer.featureID)\" is resolving through "
                    + "Lusko's default switch arm. One of upstream's own per-feature "
                    + "switches has lost its arm for it — almost certainly a rebase "
                    + "conflict resolved the wrong way. Restore the arm."))
        }

        // 3. Duplicate ids: the second one is unreachable.
        var seen: Set<String> = []
        for id in claimed.sorted() {
            if !seen.insert(id).inserted {
                found.append(LuskoConfigProblem(
                    scope: scope, severity: .error,
                    detail: "Two Lusko features share the id \"\(id)\"."))
            }
        }

        // 4. A feature that CLAIMS a settings page must actually have one.
        //    This is the guard against the failure this project has shipped
        //    three times: code that is correct and that nothing can reach.
        for (id, pageID) in declaredSettingsPages.sorted(by: { $0.key < $1.key }) {
            guard let pageID else { continue }
            guard let providesSettingsSurface else {
                found.append(LuskoConfigProblem(
                    scope: scope, severity: .warning,
                    detail: "UNCHECKED: \"\(id)\" declares the settings page "
                        + "\"\(pageID)\", but this caller cannot link the SwiftUI "
                        + "bridge and so cannot confirm a view exists for it. Run "
                        + "`--config-validate` in the real app to check it."))
                continue
            }
            if !providesSettingsSurface(pageID) {
                found.append(LuskoConfigProblem(
                    scope: scope, severity: .error,
                    detail: "\"\(id)\" declares the settings page \"\(pageID)\", but "
                        + "the Lusko surface bridge returns no view for it. Its hub row "
                        + "would open an empty page. Either add the view or drop "
                        + "settingsPageID from its descriptor."))
            }
        }

        return found
    }
}
