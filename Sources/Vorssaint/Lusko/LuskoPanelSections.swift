// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-D. THE PANEL SECTION TABLE, as data.
//
// Upstream's `PanelSectionID` used to be `enum PanelSectionID: String,
// CaseIterable` and is now a `RawRepresentable` struct, so a Lusko feature can
// contribute a section to the menu panel — which a parameterised enum case
// cannot do, because the enum's RAW VALUES ARE PERSISTED in the user's saved
// section order and collapsed set (`UI/MenuPanel/PanelLayout.swift`).
//
// THE WHOLE POINT OF THIS FILE IS THAT IT IMPORTS ONLY FOUNDATION.
//
// `PanelLayout.swift` imports SwiftUI, so it is not in `build.sh`'s
// `TEST_SOURCES` and no unit test can link it. Everything about a panel
// section that can be decided without drawing it therefore lives HERE, where
// the test binary picks it up through the `Sources/Vorssaint/Lusko/*.swift`
// glob and drives the SHIPPED functions rather than a copy of them. The
// SwiftUI half — the view a section renders — is `Lusko/Bridge/LuskoPanelSurface.swift`,
// behind a second protocol, for the same reason `LuskoSettingsSurface` is
// split out from `LuskoFeatureKind`.
//
// NAMING, AND A COLLISION THAT WOULD BE EASY TO WALK INTO
//
// `PanelSectionID` ALREADY HAS AN ID SPELLED `"mixer"`. It is upstream's own
// VOLUME LUSKO section — per-app audio volume, `s.mixerSection`, gated on
// `AppFeature.mixer` — and it predates this fork. It is not ours and it must
// never be repurposed or shadowed. So every section this file contributes is
// namespaced `mixer.panel/<id>`, and the `/` is load-bearing: upstream's ids
// are all Swift identifiers, so none of them can ever contain one.
// `LuskoPanelIntegrity` asserts exactly that, which turns "we picked a
// different word" into a mechanical guarantee.

import Foundation

// MARK: - One section

/// A menu panel section contributed by a Lusko feature.
///
/// One per feature that declares `panelSectionID` in its descriptor. It is a
/// CLAIM in the same sense as `settingsPageID`: declaring it obliges the
/// feature to conform to `LuskoPanelSurface`, and `--config-validate` fails in
/// the real binary when it does not. A nil nobody checks is how a section
/// ships dead.
struct LuskoPanelSection: Hashable, Sendable, Identifiable {
    /// The owning `AppFeature` raw value. The section lives and dies with it:
    /// uninstalling the feature from the hub takes the section out of the
    /// panel, the section navigation and both layout editors.
    let featureID: String

    /// The feature's own name for this section. Stable and persisted — it is
    /// half of the `PanelSectionID` raw value that lands in the user's saved
    /// order, so renaming it moves the section back to the end of that order.
    let panelSectionID: String

    let title: String
    let summary: String
    let symbolName: String

    /// The `PanelSectionID` raw value. THIS is the persisted string.
    var id: String { LuskoPanelSections.sectionID(for: panelSectionID) }

    /// The `UserDefaults` key behind the section's show/hide switch.
    ///
    /// Namespaced away from upstream's `panelShow*` / `monitorShow*` keys so a
    /// Lusko section can never inherit or clobber an upstream section's
    /// remembered visibility.
    var visibilityKey: String { "mixer.panelShow.\(panelSectionID)" }
}

// MARK: - The table

enum LuskoPanelSections {
    /// Every Lusko section id starts with this. See the header for why the `/`
    /// matters rather than being decoration.
    static let sectionIDPrefix = "mixer.panel/"

    static func sectionID(for panelSectionID: String) -> String {
        "\(sectionIDPrefix)\(panelSectionID)"
    }

    /// The inverse. Returns nil for anything that is not ours — which is what
    /// makes it safe to call on every section id upstream has, including on
    /// their `"mixer"`.
    static func panelSectionID(fromSectionID sectionID: String) -> String? {
        guard sectionID.hasPrefix(sectionIDPrefix) else { return nil }
        let body = String(sectionID.dropFirst(sectionIDPrefix.count))
        return body.isEmpty ? nil : body
    }

    static func isMixerSection(_ sectionID: String) -> Bool {
        panelSectionID(fromSectionID: sectionID) != nil
    }

    /// Every section Lusko contributes right now, in registration order.
    ///
    /// Built from `LuskoRegistry.all`, which is STATIC — it does not consult
    /// availability. That is deliberate and it is the data-integrity property
    /// this package exists to protect: a section whose feature is currently
    /// uninstalled must still RESOLVE, so its place in the saved order is kept
    /// for when the feature comes back. Whether it is drawn is a separate
    /// question, answered by `featureIDs(forSectionID:)` through upstream's own
    /// `isAvailable` gate.
    static func sections(in registry: [any LuskoFeatureKind.Type] = LuskoRegistry.all)
        -> [LuskoPanelSection] {
        registry.compactMap { kind in
            guard let panelSectionID = kind.descriptor.panelSectionID else { return nil }
            return LuskoPanelSection(featureID: kind.descriptor.id,
                                     panelSectionID: panelSectionID,
                                     title: kind.descriptor.title,
                                     summary: kind.descriptor.summary,
                                     symbolName: kind.descriptor.symbolName)
        }
    }

    static var all: [LuskoPanelSection] { sections() }

    /// The `PanelSectionID` raw values Lusko contributes, in registration
    /// order. `PanelSectionID.allCases` appends these after upstream's, so a
    /// Lusko section lands at the END of a saved order that predates it
    /// instead of displacing anything the user arranged.
    static var sectionIDs: [String] { all.map(\.id) }

    static func section(forSectionID sectionID: String) -> LuskoPanelSection? {
        all.first { $0.id == sectionID }
    }

    // MARK: - The pinned upstream contract
    //
    // These two literals are the ONLY place anything compares what
    // `PanelSectionID` actually says against what it is supposed to say, and
    // the comparison runs in `--config-validate` (the real binary) because
    // `PanelSectionID` lives in a SwiftUI file no unit test can link.
    //
    // Without them, renaming one of upstream's `static let` raw values — or
    // losing a canonical-place rule in a rebase conflict — orphans that part
    // of every user's saved layout and NOTHING notices: the app compiles, the
    // suite is green, and a section quietly moves to the end of the panel.

    /// Upstream's eleven panel section ids, in canonical order, spelled
    /// exactly as the `String`-backed enum's synthesised raw values spelled
    /// them before `PanelSectionID` became a struct. PERSISTED IDENTITY: add
    /// to this list when upstream adds a section; never rewrite an entry to
    /// match a rename, because a rename IS the bug.
    static let upstreamSectionIDs = ["keepAwake", "brightness", "mixer", "system", "network",
                                     "disk", "power", "fanControl", "utilities", "controls",
                                     "toggles"]

    /// Upstream's canonical-place rules, pinned. `PanelSectionID.canonicalInsertAfter`
    /// must carry all of these; it may carry more (upstream adding a section
    /// adds one) but losing one sends that section to the end of every saved
    /// order that predates it.
    static let upstreamInsertAfter = ["disk": "network",
                                      "controls": "utilities",
                                      "brightness": "keepAwake"]

    // MARK: - The adapter's answers
    //
    // Each of these is the body of exactly one `default:` arm in one of
    // upstream's per-section switches. They are delegations, never logic.

    static func title(forSectionID sectionID: String) -> String {
        section(forSectionID: sectionID)?.title ?? unclaimed(sectionID).title
    }

    static func summary(forSectionID sectionID: String) -> String {
        section(forSectionID: sectionID)?.summary ?? unclaimed(sectionID).summary
    }

    static func symbolName(forSectionID sectionID: String) -> String {
        section(forSectionID: sectionID)?.symbolName ?? unclaimed(sectionID).symbolName
    }

    static func visibilityKey(forSectionID sectionID: String) -> String {
        section(forSectionID: sectionID)?.visibilityKey ?? unclaimed(sectionID).visibilityKey
    }

    /// The feature ids that keep a section alive. One for a Lusko section;
    /// NONE for a section we do not claim, which means an unclaimed section is
    /// gated off rather than rendering over the top of whatever upstream meant
    /// to draw there.
    static func featureIDs(forSectionID sectionID: String) -> [String] {
        guard let section = section(forSectionID: sectionID) else {
            _ = unclaimed(sectionID)
            return []
        }
        return [section.featureID]
    }

    // MARK: - The unclaimed recorder
    //
    // Giving upstream's per-section switches a `default:` is what makes a
    // Lusko section possible at all. The price is the same one the adapter
    // pays in `LuskoRegistry`: the compiler stops demanding an arm for THEIR
    // eleven sections too, so an arm lost in a rebase conflict falls silently
    // into this table.
    //
    // Two of the five switches (`visibilityKey`, `featureGate`) return values
    // with no possible sentinel — any string is a legitimate defaults key, and
    // an empty gate is a legitimate answer. So, exactly as in `LuskoRegistry`,
    // the FALL-THROUGH ITSELF is recorded rather than inferred from what came
    // back, which catches all five uniformly.

    /// Appears in an unclaimed section's title and summary. One grep-able
    /// token so a screenshot, a log line and a test all recognise it.
    static let unclaimedMarker = "MIXER-UNCLAIMED-SECTION"

    /// The SF Symbol nothing upstream uses. Shared with `LuskoRegistry` on
    /// purpose: it means the same thing.
    static var unclaimedSymbolName: String { LuskoRegistry.unclaimedSymbolName }

    private static let unclaimedLock = NSLock()
    private nonisolated(unsafe) static var observedUnclaimed: Set<String> = []

    /// Every section id that has reached the unclaimed placeholder in this
    /// process. Diagnostic only, bounded by the number of panel sections, and
    /// read by `LuskoPanelIntegrity` and `--config-validate`.
    static var unclaimedLookups: Set<String> {
        unclaimedLock.lock()
        defer { unclaimedLock.unlock() }
        return observedUnclaimed
    }

    /// For a test that deliberately provokes a lookup and then wants a clean
    /// slate. Never called by the app.
    static func resetUnclaimedLookups() {
        unclaimedLock.lock()
        observedUnclaimed.removeAll()
        unclaimedLock.unlock()
    }

    /// What our `default:` arms answer for a section this table does not
    /// claim. Deliberately hideous: this state is a BUG — one of upstream's
    /// per-section switches has lost its arm — and a tasteful placeholder
    /// would let it ship.
    static func unclaimed(_ sectionID: String) -> LuskoPanelSection {
        unclaimedLock.lock()
        observedUnclaimed.insert(sectionID)
        unclaimedLock.unlock()
        return LuskoPanelSection(
            featureID: "",
            panelSectionID: "unclaimed.\(sectionID)",
            title: "\(unclaimedMarker): \(sectionID)",
            summary: "\(unclaimedMarker): \"\(sectionID)\" is not a Lusko panel section, "
                + "but it reached Lusko's default switch arm — which means one of "
                + "upstream's own per-section switches in PanelLayout.swift has lost "
                + "its arm for it, probably in a rebase conflict. Restore that arm. "
                + "See LuskoPanelSections.",
            symbolName: unclaimedSymbolName)
    }
}

// MARK: - Integrity

/// The guard that pays for the `default:` arms in `PanelLayout.swift`, and the
/// guard on the collision described in this file's header.
///
/// Two callers, deliberately different in reach, and the difference is stated
/// rather than hidden: a unit test drives it with synthetic inputs (so the
/// CHECK itself is proven to discriminate), and `--config-validate` drives it
/// in the real binary with `PanelSectionID.allCases` and the SwiftUI bridge
/// (so the REAL table is proven coherent). Neither alone is enough.
enum LuskoPanelIntegrity {
    static let scope = "MixerPanelSections"

    /// - Parameters:
    ///   - allSectionRawValues: every `PanelSectionID.allCases` raw value, in
    ///     order. The caller supplies it because `PanelSectionID` lives in a
    ///     SwiftUI file this one cannot see.
    ///   - luskoSections: `LuskoPanelSections.all`.
    ///   - observedUnclaimed: ids that reached the unclaimed placeholder while
    ///     the caller was sweeping upstream's switches.
    ///   - providesPanelSurface: given a FEATURE id, does the SwiftUI bridge
    ///     return a view for it? Pass nil when the caller cannot link the
    ///     bridge — and then that check is reported UNCHECKED, never as
    ///     passing.
    static func check(allSectionRawValues: [String],
                      luskoSections: [LuskoPanelSection],
                      observedUnclaimed: Set<String> = [],
                      insertAfter: [String: String]? = nil,
                      pinnedUpstreamIDs: [String]? = nil,
                      providesPanelSurface: ((String) -> Bool)?) -> [LuskoConfigProblem] {
        var found: [LuskoConfigProblem] = []
        let luskoIDs = luskoSections.map(\.id)
        let luskoIDSet = Set(luskoIDs)
        let upstreamIDs = allSectionRawValues.filter { !luskoIDSet.contains($0) }

        // 0. The persisted identities themselves. A renamed raw value orphans
        //    that section in every saved layout and is otherwise invisible.
        //    Missing is an ERROR; extra is a WARNING, because upstream adding
        //    a section is a normal rebase event and renaming one is not.
        if let pinnedUpstreamIDs {
            let present = Set(upstreamIDs)
            for id in pinnedUpstreamIDs where !present.contains(id) {
                found.append(LuskoConfigProblem(
                    scope: scope, severity: .error,
                    detail: "The panel section id \"\(id)\" is pinned in "
                        + "LuskoPanelSections.upstreamSectionIDs but PanelSectionID no "
                        + "longer offers it. If it was RENAMED, every saved layout "
                        + "containing it has been orphaned — restore the raw value. If "
                        + "upstream really removed the section, drop it from the pin "
                        + "deliberately."))
            }
            let pinned = Set(pinnedUpstreamIDs)
            for id in upstreamIDs where !pinned.contains(id) {
                found.append(LuskoConfigProblem(
                    scope: scope, severity: .warning,
                    detail: "PanelSectionID offers \"\(id)\", which is not pinned in "
                        + "LuskoPanelSections.upstreamSectionIDs. Upstream has added a "
                        + "panel section; append it to the pin."))
            }
        }

        // 0b. And the canonical-place rules, which decide where a section a
        //     saved order predates lands. Losing one sends it to the end.
        if let insertAfter {
            for (id, anchor) in LuskoPanelSections.upstreamInsertAfter.sorted(by: { $0.key < $1.key })
            where insertAfter[id] != anchor {
                found.append(LuskoConfigProblem(
                    scope: scope, severity: .error,
                    detail: "PanelSectionID.canonicalInsertAfter no longer places "
                        + "\"\(id)\" after \"\(anchor)\". Without that rule, a saved "
                        + "order written before \"\(id)\" existed puts it at the END of "
                        + "the panel instead of its canonical place."))
            }
        }

        // 1. The namespace has to be real. Upstream's ids are Swift
        //    identifiers; the moment one is not, `mixer.panel/` stops being a
        //    guarantee and becomes a hope.
        for id in upstreamIDs where id.contains("/") {
            found.append(LuskoConfigProblem(
                scope: scope, severity: .error,
                detail: "The panel section id \"\(id)\" is not a Lusko section but "
                    + "contains \"/\", which is what namespaces Lusko's sections apart "
                    + "from upstream's. Lusko's prefix is no longer collision-proof; "
                    + "pick a different one in LuskoPanelSections.sectionIDPrefix."))
        }

        // 2. Every Lusko section must actually be in `allCases`, or it can
        //    never appear in the panel, the navigation or the layout editor —
        //    correct code that nothing can reach.
        let known = Set(allSectionRawValues)
        for id in luskoIDs where !known.contains(id) {
            found.append(LuskoConfigProblem(
                scope: scope, severity: .error,
                detail: "Lusko contributes the panel section \"\(id)\", but it is not "
                    + "in PanelSectionID.allCases, so it can never be shown. "
                    + "PanelSectionID.allCases must append LuskoPanelSections.sectionIDs."))
        }

        // 3. Two Lusko features must not name the same section: the second one
        //    is unreachable and the two share one visibility key.
        var seen: Set<String> = []
        for section in luskoSections where !seen.insert(section.id).inserted {
            found.append(LuskoConfigProblem(
                scope: scope, severity: .error,
                detail: "Two Lusko features contribute the panel section \"\(section.id)\". "
                    + "The second one is unreachable and they share a visibility key."))
        }

        // 4. No upstream section may resolve through our default arms. This is
        //    the cost of removing the compiler's exhaustiveness check on the
        //    five per-section switches, and this is what pays for it.
        for id in observedUnclaimed.sorted() {
            found.append(LuskoConfigProblem(
                scope: scope, severity: .error,
                detail: "The panel section \"\(id)\" is resolving through Lusko's "
                    + "default switch arm. One of upstream's own per-section switches "
                    + "in PanelLayout.swift has lost its arm for it — almost certainly "
                    + "a rebase conflict resolved the wrong way. Restore the arm."))
        }

        // 5. A feature that CLAIMS a section must actually draw one.
        for section in luskoSections {
            guard let providesPanelSurface else {
                found.append(LuskoConfigProblem(
                    scope: scope, severity: .warning,
                    detail: "UNCHECKED: \"\(section.featureID)\" declares the panel "
                        + "section \"\(section.panelSectionID)\", but this caller cannot "
                        + "link the SwiftUI bridge and so cannot confirm a view exists "
                        + "for it. Run `--config-validate` in the real app to check it."))
                continue
            }
            if !providesPanelSurface(section.featureID) {
                found.append(LuskoConfigProblem(
                    scope: scope, severity: .error,
                    detail: "\"\(section.featureID)\" declares the panel section "
                        + "\"\(section.panelSectionID)\", but the Lusko panel bridge "
                        + "returns no view for it. Its tab would open an empty pane. "
                        + "Either conform it to LuskoPanelSurface or drop "
                        + "panelSectionID from its descriptor."))
            }
        }

        return found
    }
}
