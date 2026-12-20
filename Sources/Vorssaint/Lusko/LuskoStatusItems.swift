// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-A → WP-D. The menu bar registry, as DATA.
//
// This file computes the WANTED set of status items and the identity strings
// each one needs. It deliberately owns no `NSStatusItem` and imports no AppKit:
// WP-D wires the reconcile, and the part that decides WHAT should exist is
// pure, so it can be tested without a menu bar and without a UI grant — which
// matters here, because on macOS 26 a status item is hosted OUT OF PROCESS by
// ControlCenter and probing the app's own pid for one is a false negative.

import Foundation

/// One menu bar item that should exist right now.
struct LuskoStatusItemSlot: Hashable, Sendable, Identifiable {
    let featureID: String
    let instanceID: String
    let title: String
    let symbolName: String

    /// `<featureID>/<instanceID>`.
    var id: String { LuskoStatusItemPlan.slotID(feature: featureID, instance: instanceID) }

    /// What `NSStatusItem.autosaveName` gets. macOS keys the item's remembered
    /// position in the menu bar off this string, so it must be stable across
    /// launches and unique per instance — upstream does the same for its
    /// per-metric items (`App/StatusItemController.swift:651`).
    var autosaveName: String { "\(LuskoStatusItemPlan.autosavePrefix).\(id)" }

    /// What `NSStatusItem.button?.identifier` gets, so a click can be traced
    /// back to the instance that owns it without a second lookup table keyed by
    /// object identity (`StatusItemController.swift:668, :685-690`).
    var buttonIdentifier: String { autosaveName }
}

/// The wanted set, and the string surgery that makes a click traceable.
enum LuskoStatusItemPlan {
    /// Namespaced away from upstream's `metricAutosavePrefix` so an upstream
    /// item and a Lusko item can never collide on a remembered position.
    static let autosavePrefix = "mixer.status"

    /// Feature and instance are joined with `/`, NOT with `.`.
    ///
    /// That is not cosmetic. Feature ids and instance ids both contain dots in
    /// practice (`web.notes`, and an environment id a user typed), so a
    /// dot-joined identifier cannot be split back into its two halves. `/` is
    /// not legal in either id, so the split is unambiguous.
    static func slotID(feature: String, instance: String) -> String {
        "\(feature)/\(instance)"
    }

    /// The inverse of `buttonIdentifier`. Returns nil for anything that is not
    /// ours, which is what makes it safe to call on every status item click.
    static func parse(buttonIdentifier: String) -> (feature: String, instance: String)? {
        let prefix = "\(autosavePrefix)."
        guard buttonIdentifier.hasPrefix(prefix) else { return nil }
        let body = String(buttonIdentifier.dropFirst(prefix.count))
        guard let separator = body.firstIndex(of: "/") else { return nil }
        let feature = String(body[body.startIndex..<separator])
        let instance = String(body[body.index(after: separator)...])
        guard !feature.isEmpty, !instance.isEmpty else { return nil }
        return (feature, instance)
    }

    /// Every status item Lusko wants right now.
    ///
    /// `isAvailable` is injected rather than read from `UserDefaults` so this
    /// is testable without touching a real preferences domain, and so WP-D can
    /// drive it from `FeatureRuntime` without this file knowing about the
    /// runtime at all.
    ///
    /// An UNAVAILABLE feature contributes nothing — uninstalling from the hub
    /// must take the menu bar item with it, which is upstream's promise and
    /// therefore ours.
    static func wanted(in registry: [any LuskoFeatureKind.Type] = LuskoRegistry.all,
                       isAvailable: (String) -> Bool,
                       instances: (any LuskoFeatureKind.Type) -> [LuskoFeatureInstance] = { $0.instances() })
        -> [LuskoStatusItemSlot] {
        var slots: [LuskoStatusItemSlot] = []
        for kind in registry where isAvailable(kind.descriptor.id) {
            for instance in instances(kind) where instance.wantsStatusItem {
                slots.append(LuskoStatusItemSlot(featureID: kind.descriptor.id,
                                                 instanceID: instance.id,
                                                 title: instance.title,
                                                 symbolName: instance.symbolName))
            }
        }
        return slots
    }

    /// Convenience over the real availability layer.
    static func wanted(defaults: UserDefaults = .standard) -> [LuskoStatusItemSlot] {
        wanted(isAvailable: { defaults.bool(forKey: DefaultsKey.featureAvailable($0)) })
    }

    /// The reconcile WP-D performs, expressed as a diff so the decision is
    /// testable separately from the AppKit calls that carry it out.
    ///
    /// Shape copied from upstream (`StatusItemController.swift:536-559`):
    /// compute wanted, remove everything not in it, then create-or-update.
    struct Reconciliation: Equatable {
        /// Slot ids to remove, in a stable order.
        var remove: [String]
        /// Slots to create.
        var create: [LuskoStatusItemSlot]
        /// Slots that already exist and only need their title/symbol refreshed.
        var update: [LuskoStatusItemSlot]
    }

    static func reconcile(existing: Set<String>,
                          wanted: [LuskoStatusItemSlot]) -> Reconciliation {
        let wantedIDs = Set(wanted.map(\.id))
        return Reconciliation(
            remove: existing.subtracting(wantedIDs).sorted(),
            create: wanted.filter { !existing.contains($0.id) },
            update: wanted.filter { existing.contains($0.id) }
        )
    }
}
