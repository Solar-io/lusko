// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-D. THE SAVED PANEL LAYOUT, decoded and encoded.
//
// This is the file the whole package exists for. a person may already have a saved
// section order and a saved collapsed set, keyed by `PanelSectionID` RAW
// VALUES, written by the app before `PanelSectionID` was a struct. Opening
// that type up is only acceptable if his layout survives it exactly, and
// "survives exactly" is a claim about a decode function — so the decode
// function has to be one a test can run.
//
// It could not be, before. `PanelLayout.order` lived in
// `UI/MenuPanel/PanelLayout.swift`, which imports SwiftUI and is therefore not
// in `build.sh`'s `TEST_SOURCES`; no unit test in this tree could execute a
// single line of it. The body moved here verbatim — Foundation only, picked up
// by the `Sources/Vorssaint/Lusko/*.swift` glob — and `PanelLayout.order` is
// now a call into it. So the tests below drive THE SHIPPED DECODE, not a copy
// of it lifted out as text.
//
// BEHAVIOUR IS UNCHANGED, AND THAT IS THE POINT
//
// The persisted FORMAT is unchanged too: a comma-joined list of raw values,
// exactly as the enum wrote it, with upstream's eleven ids keeping their exact
// spellings. There is no migration step, because there is nothing to migrate —
// the bytes mean the same thing on both sides of the change. Everything this
// file does, `PanelLayout.order` did before it:
//
//   * an id nobody claims is DROPPED (the enum's failable `init?(rawValue:)`
//     did this; the struct's failable init still does);
//   * a duplicate is collapsed to its first appearance;
//   * an id missing from the saved order is inserted at its canonical place,
//     so a section can never silently disappear.
//
// The three canonical-place rules used to be literal `if` arms in
// `PanelLayout.order` (disk after network, controls after utilities,
// brightness after keepAwake — the last added in upstream 3.1.13). They are
// now DATA, passed in from `PanelSectionID.canonicalInsertAfter`, which keeps
// upstream's facts in upstream's file and only the algorithm here.
//
// ON A REBASE: if upstream adds a fourth rule, the conflict lands in the small
// `canonicalInsertAfter` literal rather than in a twenty-line loop. Port it as
// a dictionary entry.

import Foundation

enum LuskoPanelOrder {
    /// The separator the saved order and the collapsed set are both joined
    /// with. Upstream's, unchanged; a section id may therefore never contain
    /// one, which is checked by `LuskoPanelIntegrity` for Lusko's own ids.
    static let separator = ","

    /// Decode a saved section order.
    ///
    /// - Parameters:
    ///   - saved: the raw `panelSectionOrder` string. Empty is normal — it is
    ///     what a clean install has.
    ///   - canonical: every id that currently exists, in canonical order
    ///     (`PanelSectionID.allCases`, which is upstream's eleven followed by
    ///     Lusko's).
    ///   - insertAfter: where a canonical id belongs when the saved order
    ///     predates it. `["disk": "network"]` means "insert disk immediately
    ///     after network if network is already placed".
    /// - Returns: the display order, containing every canonical id exactly
    ///   once and nothing else.
    static func resolve(saved: String,
                        canonical: [String],
                        insertAfter: [String: String] = [:]) -> [String] {
        let known = Set(canonical)
        var seen = Set<String>()
        var result: [String] = []

        // The saved order first, minus anything that is not a section any
        // more. A stale id is dropped rather than carried: it has no title, no
        // symbol and no view, so keeping it would put an unnamed tab in the
        // panel.
        for id in saved.split(separator: Character(separator)).map(String.init)
        where known.contains(id) && seen.insert(id).inserted {
            result.append(id)
        }

        // Then anything the saved order never mentioned, at its canonical
        // place. Walking `canonical` rather than the leftovers is what makes
        // the result deterministic when several are missing at once.
        for id in canonical where seen.insert(id).inserted {
            if let anchor = insertAfter[id], let index = result.firstIndex(of: anchor) {
                result.insert(id, at: index + 1)
            } else {
                result.append(id)
            }
        }
        return result
    }

    /// What `setOrder` writes. Separate from `resolve` so a round-trip is a
    /// real round-trip and not the same function twice.
    static func encode(_ ids: [String]) -> String {
        ids.joined(separator: separator)
    }

    /// Decode the saved collapsed set.
    ///
    /// NOT filtered against `canonical`, and deliberately so: an id that is
    /// not a section right now costs nothing here (a set membership test never
    /// matches it), while dropping it would forget that a section was
    /// collapsed if its feature is briefly uninstalled. The saved ORDER cannot
    /// afford the same generosity, because an unknown id there would become a
    /// nameless tab.
    static func collapsed(from saved: String) -> Set<String> {
        Set(saved.split(separator: Character(separator)).map(String.init))
    }

    /// What `setCollapsed` writes. Sorted, so the stored string is stable and
    /// two runs that collapse the same sections produce the same bytes.
    static func encodeCollapsed(_ ids: Set<String>) -> String {
        ids.sorted().joined(separator: separator)
    }
}
