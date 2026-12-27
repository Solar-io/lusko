// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-D. Tests for the menu panel section: the saved-layout decode, the section
// table, and the integrity guard that pays for the `default:` arms in
// `PanelLayout.swift`.
//
// WHAT THESE CAN AND CANNOT SEE, stated up front because it decides how to
// read every assertion below.
//
// `UI/MenuPanel/PanelLayout.swift` imports SwiftUI and is NOT in `build.sh`'s
// `TEST_SOURCES`, so `PanelSectionID` itself is not linked here and no test in
// this file can touch it. That is exactly why the decode was moved into
// `Lusko/LuskoPanelOrder.swift` — these tests drive THE SHIPPED FUNCTION that
// `PanelLayout.order` calls, not a copy of the algorithm lifted out as text.
//
// The half that needs `PanelSectionID` — that upstream's eleven ids are really
// spelled the way the literals below say, and that the real `allCases` really
// contains Lusko's sections — is checked by `--config-validate` in the REAL
// binary, through `LuskoConfigValidate.panelProblems()`. Two callers,
// different reach, and the difference is named rather than hidden.
//
// Expected values are HARDCODED. An assertion written in terms of the constant
// it pins passes whatever that constant becomes and therefore pins nothing.

import AppKit
import Foundation

// MARK: - Fixtures

/// A feature that contributes a panel section. INPUT to the shipped functions,
/// never a copy of them.
enum LuskoTestPanelFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "test.panel",
        group: .tools,
        symbolName: "rectangle.3.group",
        title: "Panel Test Feature",
        summary: "Contributes one menu panel section.",
        settingsPageID: nil,
        panelSectionID: "probe")
}

/// A second feature naming the SAME section, for the duplicate check.
enum LuskoTestPanelTwinFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "test.panel.twin",
        group: .tools,
        symbolName: "rectangle.3.group.fill",
        title: "Panel Twin",
        summary: "Names the same section as LuskoTestPanelFeature.",
        panelSectionID: "probe")
}

/// A feature with no panel section at all.
enum LuskoTestNoPanelFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "test.nopanel",
        group: .tools,
        symbolName: "nosign",
        title: "No Panel",
        summary: "Contributes nothing to the panel.")
}

enum LuskoPanelTests {
    /// Upstream's eleven section ids, in canonical order, spelled EXACTLY as
    /// the enum's synthesised raw values spelled them. These literals are the
    /// persisted contract: `PanelSectionID`'s `static let`s must agree with
    /// them, and `--config-validate` is what proves they do in the real
    /// binary. Written out rather than read from anywhere so that a rename on
    /// either side is a failure and not a silent agreement.
    static let upstreamIDs = ["keepAwake", "brightness", "mixer", "system", "network",
                              "disk", "power", "fanControl", "utilities", "controls", "toggles"]

    static let insertAfter = ["disk": "network", "controls": "utilities",
                              "brightness": "keepAwake"]

    /// The literals above are written out independently of the pin in
    /// `LuskoPanelSections`, and this is what makes the independence worth
    /// something: if the pin drifts, the pin's own users stop meaning what
    /// this file says they mean.
    static func pinAgreesWithTheseLiterals(_ suite: TestSuite) {
        suite.expect(LuskoPanelSections.upstreamSectionIDs == upstreamIDs,
                     "the pinned upstream section ids are these eleven, in this order: "
                        + "got \(LuskoPanelSections.upstreamSectionIDs)")
        suite.expect(LuskoPanelSections.upstreamInsertAfter == insertAfter,
                     "and the pinned canonical-place rules are these three: got "
                        + "\(LuskoPanelSections.upstreamInsertAfter)")
    }

    static func run(_ suite: TestSuite) {
        pinAgreesWithTheseLiterals(suite)
        savedOrderSurvivesTheMigration(suite)
        collapsedSetSurvivesTheMigration(suite)
        luskoSectionsInTheOrder(suite)
        theSectionTable(suite)
        theUnclaimedRecorder(suite)
        integrityGuard(suite)
        theLiveRegistry(suite)
        clicksThatPutThePanelAway(suite)
    }

    /// The panel stayed on top of Lusko's own windows.
    private static func clicksThatPutThePanelAway(_ suite: TestSuite) {
        suite.expect(LuskoPanelDismiss.clickCloses(styleMask: [.titled, .closable, .resizable], isPanel: false),
                     "a click in one of Lusko's windows closes the panel")
        suite.expect(!LuskoPanelDismiss.clickCloses(styleMask: [.borderless], isPanel: false)
                        && !LuskoPanelDismiss.clickCloses(styleMask: [.titled], isPanel: true),
                     "menus, popovers, status items, alerts and pickers leave the panel alone")
    }

    // MARK: - The crux: a layout saved by the enum decodes intact

    private static func savedOrderSurvivesTheMigration(_ suite: TestSuite) {
        // A real saved order, in the format the ENUM wrote: comma-joined raw
        // values, no spaces. Reordered from canonical, because a decode that
        // only works on the canonical order proves nothing.
        let saved = "system,network,disk,power,keepAwake,brightness,mixer,fanControl," +
            "utilities,controls,toggles"
        let decoded = LuskoPanelOrder.resolve(saved: saved, canonical: upstreamIDs,
                                              insertAfter: insertAfter)
        suite.expect(decoded == ["system", "network", "disk", "power", "keepAwake",
                                 "brightness", "mixer", "fanControl", "utilities",
                                 "controls", "toggles"],
                     "an order saved under the enum decodes byte-for-byte intact: got \(decoded)")
        suite.expect(LuskoPanelOrder.encode(decoded) == saved,
                     "and it re-encodes to the same string it came from: "
                        + "got \(LuskoPanelOrder.encode(decoded))")

        // Empty is what a clean install has.
        let clean = LuskoPanelOrder.resolve(saved: "", canonical: upstreamIDs,
                                            insertAfter: insertAfter)
        suite.expect(clean == ["keepAwake", "brightness", "mixer", "system", "network",
                               "disk", "power", "fanControl", "utilities", "controls",
                               "toggles"],
                     "an empty saved order is the canonical order: got \(clean)")

        // An order from BEFORE brightness existed (upstream 3.1.13 added it).
        // It must slot in after keepAwake, not at the end, or a user who has
        // arranged their panel finds a new tab in the wrong place.
        let old = "keepAwake,mixer,system,network,power,fanControl,utilities,controls,toggles"
        let upgraded = LuskoPanelOrder.resolve(saved: old, canonical: upstreamIDs,
                                               insertAfter: insertAfter)
        suite.expect(upgraded == ["keepAwake", "brightness", "mixer", "system", "network",
                                  "disk", "power", "fanControl", "utilities", "controls",
                                  "toggles"],
                     "a section missing from a saved order slots into its canonical "
                        + "place, not the end: got \(upgraded)")
        suite.expect(upgraded.count == 11,
                     "and nothing is lost or duplicated doing it: got \(upgraded.count)")

        // Without the rule, the same id goes to the end. This is what the
        // three entries in `canonicalInsertAfter` are worth, measured rather
        // than asserted.
        let unruled = LuskoPanelOrder.resolve(saved: old, canonical: upstreamIDs,
                                              insertAfter: [:])
        suite.expect(Array(unruled.suffix(2)) == ["brightness", "disk"],
                     "without a canonical-place rule the missing sections pile up at the "
                        + "end, which is what the rule exists to prevent: got \(unruled)")

        // An id nobody claims — a future version's section, or a typo — is
        // dropped, and everything around it is untouched.
        let withStranger = LuskoPanelOrder.resolve(
            saved: "system,somethingFromTheFuture,network,disk",
            canonical: upstreamIDs, insertAfter: insertAfter)
        suite.expect(!withStranger.contains("somethingFromTheFuture"),
                     "an unknown id is dropped rather than becoming a nameless tab")
        suite.expect(Array(withStranger.prefix(3)) == ["system", "network", "disk"],
                     "and the ids around it keep their saved order: got \(withStranger)")
        suite.expect(withStranger.count == 11,
                     "the rest of the sections are still all there: got \(withStranger.count)")

        // A section that USED to exist and does not any more: same handling,
        // and it is the case a removed Lusko feature produces.
        let removed = LuskoPanelOrder.resolve(saved: "system,retiredSection,toggles",
                                              canonical: upstreamIDs, insertAfter: insertAfter)
        suite.expect(removed.first == "system" && removed[1] == "toggles",
                     "a section that no longer exists is dropped and the order closes "
                        + "up behind it: got \(removed)")

        // A duplicate collapses to its FIRST appearance. Two tabs with one id
        // would fight over `ForEach`'s identity.
        let duplicated = LuskoPanelOrder.resolve(saved: "toggles,system,toggles,network",
                                                 canonical: upstreamIDs, insertAfter: insertAfter)
        suite.expect(Array(duplicated.prefix(3)) == ["toggles", "system", "network"],
                     "a duplicate collapses to its first appearance: got \(duplicated)")
        suite.expect(duplicated.filter { $0 == "toggles" }.count == 1,
                     "exactly once: got \(duplicated)")

        // Every canonical id, exactly once, whatever went in.
        for saved in ["", "toggles", "system,network", "a,b,c",
                      "toggles,toggles,toggles", ",,,", "system,,network"] {
            let result = LuskoPanelOrder.resolve(saved: saved, canonical: upstreamIDs,
                                                 insertAfter: insertAfter)
            suite.expect(Set(result) == Set(upstreamIDs) && result.count == 11,
                         "every section survives any saved order (\"\(saved)\"): got \(result)")
        }
    }

    // MARK: - The collapsed set

    private static func collapsedSetSurvivesTheMigration(_ suite: TestSuite) {
        let collapsed = LuskoPanelOrder.collapsed(from: "disk,power,system")
        suite.expect(collapsed == ["disk", "power", "system"],
                     "a collapsed set saved under the enum decodes intact: got \(collapsed)")
        suite.expect(LuskoPanelOrder.collapsed(from: "").isEmpty,
                     "no collapsed sections is an empty set, not a set containing \"\"")

        // Sorted on the way out, so the stored bytes are stable across runs.
        suite.expect(LuskoPanelOrder.encodeCollapsed(["power", "disk", "system"])
                        == "disk,power,system",
                     "the collapsed set is written sorted: got "
                        + LuskoPanelOrder.encodeCollapsed(["power", "disk", "system"]))

        // UNLIKE the saved order, the collapsed set is NOT filtered against
        // the known ids — so a section that is briefly uninstalled does not
        // forget it was collapsed. This asymmetry is deliberate; a set
        // membership test simply never matches a stale id, while a stale id in
        // the ORDER would become a nameless tab.
        let withStranger = LuskoPanelOrder.collapsed(from: "disk,mixer.panel/gone")
        suite.expect(withStranger.contains("mixer.panel/gone"),
                     "an id the collapsed set does not recognise is kept, not dropped: "
                        + "got \(withStranger)")
        suite.expect(LuskoPanelOrder.encodeCollapsed(withStranger) == "disk,mixer.panel/gone",
                     "and survives a round trip: got "
                        + LuskoPanelOrder.encodeCollapsed(withStranger))
    }

    // MARK: - A Lusko section inside a saved order

    private static func luskoSectionsInTheOrder(_ suite: TestSuite) {
        let luskoID = "mixer.panel/config"
        let canonical = upstreamIDs + [luskoID]

        // solar.io's saved order predates every Lusko section. His arrangement must
        // be untouched and the new section must arrive at the end.
        let saved = "toggles,system,network,disk,power,keepAwake,brightness,mixer," +
            "fanControl,utilities,controls"
        let decoded = LuskoPanelOrder.resolve(saved: saved, canonical: canonical,
                                              insertAfter: insertAfter)
        suite.expect(Array(decoded.prefix(11)) == saved.split(separator: ",").map(String.init),
                     "a saved order that predates every Lusko section is preserved "
                        + "exactly: got \(decoded)")
        suite.expect(decoded.last == luskoID,
                     "and the Lusko section arrives at the end: got \(decoded.last ?? "nil")")
        suite.expect(decoded.count == 12, "twelve sections, not eleven: got \(decoded.count)")

        // Once the user has dragged it, its position is kept like any other.
        let dragged = "keepAwake,\(luskoID),brightness,mixer,system,network,disk,power," +
            "fanControl,utilities,controls,toggles"
        let kept = LuskoPanelOrder.resolve(saved: dragged, canonical: canonical,
                                           insertAfter: insertAfter)
        suite.expect(kept[1] == luskoID,
                     "a dragged Lusko section keeps the position it was dragged to: "
                        + "got \(kept)")
        suite.expect(LuskoPanelOrder.encode(kept) == dragged,
                     "and re-encodes unchanged, which is what surviving a relaunch means: "
                        + "got \(LuskoPanelOrder.encode(kept))")

        // A section id that upstream could never produce: theirs are Swift
        // identifiers. This is the collision guarantee, exercised.
        suite.expect(luskoID.contains("/") && !upstreamIDs.contains(where: { $0.contains("/") }),
                     "Lusko's ids carry a character none of upstream's can")
    }

    // MARK: - The section table

    private static func theSectionTable(_ suite: TestSuite) {
        suite.expect(LuskoPanelSections.sectionIDPrefix == "mixer.panel/",
                     "the namespace is exactly this, because it is persisted: got "
                        + LuskoPanelSections.sectionIDPrefix)
        suite.expect(LuskoPanelSections.sectionID(for: "config") == "mixer.panel/config",
                     "a section id is the prefix plus the feature's own name: got "
                        + LuskoPanelSections.sectionID(for: "config"))
        suite.expect(LuskoPanelSections.panelSectionID(fromSectionID: "mixer.panel/config")
                        == "config",
                     "and splits back")

        // THE NAME COLLISION. `"mixer"` is UPSTREAM's volume mixer section. It
        // predates this fork, it is not ours, and nothing here may claim it.
        suite.expect(LuskoPanelSections.panelSectionID(fromSectionID: "mixer") == nil,
                     "upstream's own \"mixer\" section — their per-app VOLUME mixer — is "
                        + "not a Lusko section and must never be claimed as one")
        suite.expect(!LuskoPanelSections.isMixerSection("mixer"),
                     "isMixerSection agrees")
        for id in upstreamIDs {
            suite.expect(!LuskoPanelSections.isMixerSection(id),
                         "no upstream section id parses as a Lusko one: \(id)")
        }
        suite.expect(upstreamIDs.count == 11,
                     "and that loop ran over all eleven, not an empty list: "
                        + "got \(upstreamIDs.count)")
        suite.expect(LuskoPanelSections.panelSectionID(fromSectionID: "mixer.panel/") == nil,
                     "the prefix on its own is not a section")

        // The table, driven with a registry supplied as INPUT so the assertion
        // does not depend on what happens to be registered today.
        let sections = LuskoPanelSections.sections(in: [LuskoTestPanelFeature.self,
                                                        LuskoTestNoPanelFeature.self])
        suite.expect(sections.count == 1,
                     "only a feature that declares panelSectionID contributes a section: "
                        + "got \(sections.count)")
        guard let probe = sections.first else {
            suite.expect(false, "no section to inspect")
            return
        }
        suite.expect(probe.id == "mixer.panel/probe", "the persisted id: got \(probe.id)")
        suite.expect(probe.featureID == "test.panel",
                     "the owning feature: got \(probe.featureID)")
        suite.expect(probe.title == "Panel Test Feature", "the title: got \(probe.title)")
        suite.expect(probe.symbolName == "rectangle.3.group",
                     "the symbol: got \(probe.symbolName)")
        suite.expect(probe.visibilityKey == "mixer.panelShow.probe",
                     "the visibility key is namespaced away from upstream's "
                        + "panelShow*/monitorShow* keys: got \(probe.visibilityKey)")

        // The availability question the whole package turns on: this table is
        // STATIC. A section whose feature is uninstalled must still RESOLVE,
        // or its place in the saved order is lost the moment somebody toggles
        // the hub. Whether it is DRAWN is a separate gate — `featureIDs`,
        // read through upstream's `isAvailable`.
        suite.expect(LuskoPanelSections.featureIDs(forSectionID: "mixer.panel/probe") == [],
                     "featureIDs answers from the live table, and this probe is not in it")
    }

    // MARK: - The unclaimed recorder

    private static func theUnclaimedRecorder(_ suite: TestSuite) {
        LuskoPanelSections.resetUnclaimedLookups()
        suite.expect(LuskoPanelSections.unclaimedLookups.isEmpty,
                     "the recorder starts clean")

        // Simulating an upstream `default:` arm that should never have been
        // reached: `"system"` is theirs, so if it ever arrives here, one of
        // their per-section switches has lost its arm.
        let title = LuskoPanelSections.title(forSectionID: "system")
        suite.expect(title.contains("MIXER-UNCLAIMED-SECTION"),
                     "an unclaimed section gets a LOUD title, because a tasteful "
                        + "placeholder would let the bug ship: got \(title)")
        suite.expect(LuskoPanelSections.symbolName(forSectionID: "system")
                        == "questionmark.square.dashed",
                     "and a symbol nothing upstream uses: got "
                        + LuskoPanelSections.symbolName(forSectionID: "system"))
        suite.expect(LuskoPanelSections.unclaimedLookups.contains("system"),
                     "and the lookup itself is recorded: got "
                        + "\(LuskoPanelSections.unclaimedLookups)")

        // TWO of the five switches return values with no possible sentinel:
        // any string is a legitimate defaults key, and an empty feature gate
        // is a legitimate answer. Recording the FALL-THROUGH is what catches
        // them, so each is checked separately rather than assumed.
        LuskoPanelSections.resetUnclaimedLookups()
        _ = LuskoPanelSections.visibilityKey(forSectionID: "power")
        suite.expect(LuskoPanelSections.unclaimedLookups == ["power"],
                     "visibilityKey has no sentinel value, so the lookup is what is "
                        + "recorded: got \(LuskoPanelSections.unclaimedLookups)")

        LuskoPanelSections.resetUnclaimedLookups()
        let gate = LuskoPanelSections.featureIDs(forSectionID: "disk")
        suite.expect(gate.isEmpty, "an unclaimed section is gated off: got \(gate)")
        suite.expect(LuskoPanelSections.unclaimedLookups == ["disk"],
                     "an empty gate is a legitimate answer too, so the lookup is what "
                        + "is recorded: got \(LuskoPanelSections.unclaimedLookups)")

        LuskoPanelSections.resetUnclaimedLookups()
    }

    // MARK: - The integrity guard

    private static func integrityGuard(_ suite: TestSuite) {
        let luskoSections = LuskoPanelSections.sections(in: [LuskoTestPanelFeature.self])
        let allIDs = upstreamIDs + ["mixer.panel/probe"]

        // A coherent table with a real surface: no errors at all.
        let clean = LuskoPanelIntegrity.check(allSectionRawValues: allIDs,
                                              luskoSections: luskoSections,
                                              providesPanelSurface: { _ in true })
        suite.expect(clean.isEmpty,
                     "a coherent panel table with a real surface reports nothing: "
                        + "got \(clean.map(\.line))")

        // The surface claim. This is the "shipped and dead" guard, and the two
        // answers must DISCRIMINATE — the line above already proved `true` is
        // silent, so this one proves `false` is not.
        let noSurface = LuskoPanelIntegrity.check(allSectionRawValues: allIDs,
                                                  luskoSections: luskoSections,
                                                  providesPanelSurface: { _ in false })
        suite.expect(noSurface.contains { $0.severity == .error
                        && $0.detail.contains("returns no view for it") },
                     "a feature that declares a panel section it cannot draw is an "
                        + "error: got \(noSurface.map(\.line))")

        // A caller that cannot link SwiftUI reports UNCHECKED, never a pass.
        let unchecked = LuskoPanelIntegrity.check(allSectionRawValues: allIDs,
                                                  luskoSections: luskoSections,
                                                  providesPanelSurface: nil)
        suite.expect(unchecked.count == 1 && unchecked[0].severity == .warning
                        && unchecked[0].detail.hasPrefix("UNCHECKED:"),
                     "a caller that cannot link the bridge says so instead of passing: "
                        + "got \(unchecked.map(\.line))")

        // The namespace guarantee. If an upstream id ever contained a "/",
        // `mixer.panel/` would stop being collision-proof, and that has to be
        // an error rather than a comment in a file.
        let slashed = LuskoPanelIntegrity.check(
            allSectionRawValues: allIDs + ["their/section"],
            luskoSections: luskoSections,
            providesPanelSurface: { _ in true })
        suite.expect(slashed.contains { $0.severity == .error
                        && $0.detail.contains("no longer collision-proof") },
                     "an upstream id containing \"/\" breaks the namespace and is "
                        + "reported: got \(slashed.map(\.line))")

        // A contributed section that is not in `allCases` can never be shown.
        let orphaned = LuskoPanelIntegrity.check(allSectionRawValues: upstreamIDs,
                                                 luskoSections: luskoSections,
                                                 providesPanelSurface: { _ in true })
        suite.expect(orphaned.contains { $0.severity == .error
                        && $0.detail.contains("can never be shown") },
                     "a Lusko section missing from PanelSectionID.allCases is an error: "
                        + "got \(orphaned.map(\.line))")

        // Two features naming the same section: the second is unreachable and
        // they share a visibility key.
        let twins = LuskoPanelSections.sections(in: [LuskoTestPanelFeature.self,
                                                     LuskoTestPanelTwinFeature.self])
        suite.expect(twins.count == 2, "both fixtures contribute: got \(twins.count)")
        let duplicated = LuskoPanelIntegrity.check(allSectionRawValues: allIDs,
                                                   luskoSections: twins,
                                                   providesPanelSurface: { _ in true })
        suite.expect(duplicated.contains { $0.severity == .error
                        && $0.detail.contains("Two Lusko features contribute") },
                     "two features naming one section is an error: "
                        + "got \(duplicated.map(\.line))")

        // THE PINNED IDENTITIES. Renaming one of upstream's raw values
        // orphans that section in every saved layout, and nothing else in the
        // tree compares what PanelSectionID says against what it should say.
        let renamed = upstreamIDs.map { $0 == "keepAwake" ? "keepawake" : $0 }
        let renameCaught = LuskoPanelIntegrity.check(
            allSectionRawValues: renamed + ["mixer.panel/probe"],
            luskoSections: luskoSections,
            insertAfter: insertAfter,
            pinnedUpstreamIDs: LuskoPanelSections.upstreamSectionIDs,
            providesPanelSurface: { _ in true })
        suite.expect(renameCaught.contains { $0.severity == .error
                        && $0.detail.contains("\"keepAwake\" is pinned") },
                     "a renamed upstream section id is an error, because every saved "
                        + "layout containing it is orphaned: got \(renameCaught.map(\.line))")
        suite.expect(renameCaught.contains { $0.severity == .warning
                        && $0.detail.contains("\"keepawake\", which is not pinned") },
                     "and the id that appeared instead is reported too: "
                        + "got \(renameCaught.map(\.line))")

        // An upstream ADDITION is a warning, not an error: it is a normal
        // rebase event and must not make the command unusable.
        let added = LuskoPanelIntegrity.check(
            allSectionRawValues: upstreamIDs + ["somethingNew", "mixer.panel/probe"],
            luskoSections: luskoSections,
            insertAfter: insertAfter,
            pinnedUpstreamIDs: LuskoPanelSections.upstreamSectionIDs,
            providesPanelSurface: { _ in true })
        suite.expect(added.allSatisfy { $0.severity == .warning } && added.count == 1,
                     "upstream adding a section warns and does not fail: "
                        + "got \(added.map(\.line))")

        // A LOST canonical-place rule. It looks like nothing — the app builds,
        // every section is present — and it moves a section to the end of
        // every saved order written before that section existed.
        let lostRule = LuskoPanelIntegrity.check(
            allSectionRawValues: allIDs,
            luskoSections: luskoSections,
            insertAfter: ["disk": "network", "controls": "utilities"],
            pinnedUpstreamIDs: LuskoPanelSections.upstreamSectionIDs,
            providesPanelSurface: { _ in true })
        suite.expect(lostRule.contains { $0.severity == .error
                        && $0.detail.contains("\"brightness\" after \"keepAwake\"") },
                     "a lost canonical-place rule is an error: got \(lostRule.map(\.line))")
        let keptRules = LuskoPanelIntegrity.check(
            allSectionRawValues: allIDs,
            luskoSections: luskoSections,
            insertAfter: LuskoPanelSections.upstreamInsertAfter,
            pinnedUpstreamIDs: LuskoPanelSections.upstreamSectionIDs,
            providesPanelSurface: { _ in true })
        suite.expect(keptRules.isEmpty,
                     "and the intact rules report nothing, so the two answers "
                        + "discriminate: got \(keptRules.map(\.line))")

        // And the reason the `default:` arms are affordable at all: an
        // upstream section that fell through to us is named.
        let fellThrough = LuskoPanelIntegrity.check(allSectionRawValues: allIDs,
                                                    luskoSections: luskoSections,
                                                    observedUnclaimed: ["fanControl"],
                                                    providesPanelSurface: { _ in true })
        suite.expect(fellThrough.contains { $0.severity == .error
                        && $0.detail.contains("\"fanControl\" is resolving through") },
                     "an upstream section resolving through Lusko's default arm is an "
                        + "error naming it: got \(fellThrough.map(\.line))")
    }

    // MARK: - What is actually registered

    private static func theLiveRegistry(_ suite: TestSuite) {
        // The consumer. Without at least one real section the whole panel path
        // is correct code nothing calls, so this is a reachability assertion,
        // not a formality.
        suite.expect(LuskoConfigFeature.descriptor.panelSectionID == "config",
                     "mixerConfig contributes a panel section: got "
                        + "\(LuskoConfigFeature.descriptor.panelSectionID ?? "nil")")

        let live = LuskoPanelSections.all
        suite.expect(live.count == 17,
                     "exactly seventeen Lusko panel sections are registered (Organizer is part of Filer; Strike's section is WPW-8; the Clipboard Organizer's is WP-Q; Processes' is the Processes module; the Jiggler's is the Jiggler; Desk setups' is Desk setups; Time Zones' is Time Zones; Share Files' is Share Files; Lusko noticed's is Lusko noticed): got \(live.count)")
        suite.expect(LuskoPanelSections.sectionIDs == ["mixer.panel/config", "mixer.panel/cameraMic", "mixer.panel/float",
                                                       "mixer.panel/cloudMount", "mixer.panel/downloader", "mixer.panel/measure", "mixer.panel/folderRules", "mixer.panel/writer", "mixer.panel/clipboardOrganizer", "mixer.panel/processes", "mixer.panel/jiggler", "mixer.panel/otp", "mixer.panel/deskSetups", "mixer.panel/timeZones", "mixer.panel/shareFiles", "mixer.panel/shareShield", "mixer.panel/noticed"],
                     "and its persisted id is this: got \(LuskoPanelSections.sectionIDs)")
        suite.expect(LuskoPanelSections.section(forSectionID: "mixer.panel/config")?.featureID
                        == "mixerConfig",
                     "owned by the mixerConfig feature")
        suite.expect(LuskoPanelSections.visibilityKey(forSectionID: "mixer.panel/config")
                        == "mixer.panelShow.config",
                     "with this visibility key: got "
                        + LuskoPanelSections.visibilityKey(forSectionID: "mixer.panel/config"))
        suite.expect(LuskoPanelSections.featureIDs(forSectionID: "mixer.panel/config")
                        == ["mixerConfig"],
                     "gated on exactly its own feature, so uninstalling from the hub "
                        + "takes the tab with it: got "
                        + "\(LuskoPanelSections.featureIDs(forSectionID: "mixer.panel/config"))")
        suite.expect(AppFeature(rawValue: "mixerConfig") != nil,
                     "and that feature id is a real AppFeature case, or the gate would "
                        + "be empty and the section permanently hidden")

        // The recorder must be clean after all of the above: nothing in the
        // live registry may resolve through the unclaimed placeholder.
        LuskoPanelSections.resetUnclaimedLookups()
        for id in LuskoPanelSections.sectionIDs {
            _ = LuskoPanelSections.title(forSectionID: id)
            _ = LuskoPanelSections.symbolName(forSectionID: id)
            _ = LuskoPanelSections.visibilityKey(forSectionID: id)
            _ = LuskoPanelSections.summary(forSectionID: id)
            _ = LuskoPanelSections.featureIDs(forSectionID: id)
        }
        suite.expect(LuskoPanelSections.sectionIDs.count == 17,
                     "that sweep ran over a non-empty list: got "
                        + "\(LuskoPanelSections.sectionIDs.count)")
        suite.expect(LuskoPanelSections.unclaimedLookups.isEmpty,
                     "no registered Lusko section falls through its own table: got "
                        + "\(LuskoPanelSections.unclaimedLookups)")
    }
}
