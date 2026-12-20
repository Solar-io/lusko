// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-C. The first-run seed, and the preference keys the portal owns.
//
// Ported from `WebAppsConfigSection` in the pre-fork
// `LuskoModules/WebPortal/WebAppConfig.swift`. What changed is the "first run"
// test, and the change is worth stating rather than hiding:
//
//   The old code seeded when the `webApps` SECTION was absent from the config
//   file, which is a different question from "the list is empty".
//   `LuskoConfigDocument` cannot answer the old question — it decodes an absent
//   key and an empty array to the same `[]`, and omits an empty list on write
//   so a file somebody typed stays short (`LuskoConfigDocument.document`). So
//   the one-shot is a preference key instead.
//
//   The property that matters is preserved: seeded ONCE, and after that the
//   user's config wins INCLUDING having deleted the seed. What is lost is that
//   a user who resets Lusko's preferences domain gets the seed back. The old
//   spelling had the mirror-image weakness (delete the file, get it back), so
//   this is a different edge, not a worse one.

import Foundation

/// Every `UserDefaults` key the web portal owns, spelled once.
///
/// Namespaced `mixer.webPortal.` for the same reason
/// `LuskoStatusItemPlan.autosavePrefix` is `mixer.status`: these sit in the
/// app's own domain alongside ~700 upstream keys, and a collision would be
/// silent.
enum LuskoWebPortalKeys {
    static let prefix = "mixer.webPortal"

    /// `[String]` of seed ids already offered on this install. Written BEFORE
    /// the record is appended, so a deleted seed stays deleted.
    static let seededRecords = "\(prefix).seededRecords"

    /// Release-build opt-in for the Web Inspector (ARCH §7.3).
    static let inspectorEnabled = "\(prefix).inspectorEnabled"

    static func selectedEnvironment(_ recordID: String) -> String {
        "\(prefix).\(recordID).selectedEnvironment"
    }

    /// Cold-restore snapshot, per record per environment.
    static func snapshot(_ recordID: String, environment: String) -> String {
        "\(prefix).\(recordID).snapshot.\(environment)"
    }
}

enum LuskoWebSeed {
    /// Web apps offered on first run. None ship: the app carries no one's pages,
    /// and people add their own in settings or in the config file. Pages a
    /// person already has stay in their config; this list only decides what is
    /// offered to an install that has not been offered it yet.
    static var all: [LuskoWebAppRecord] { [] }

    /// The ids already offered on this install.
    static func offeredSeedIDs(defaults: UserDefaults) -> [String] {
        if let ledger = defaults.stringArray(forKey: LuskoWebPortalKeys.seededRecords) {
            return ledger
        }
        return []
    }

    /// Offers every seed this install has not been offered yet.
    ///
    /// Returns the ids appended to `document` (empty = nothing to persist).
    /// The id goes into the ledger BEFORE the record is appended, and whether
    /// or not the append happens, so a seed that is skipped or later deleted
    /// is never offered again. `defaults` is injected so a test drives the real
    /// function against a scratch domain.
    @discardableResult
    static func seedMissing(into document: inout LuskoConfigDocument,
                            defaults: UserDefaults) -> [String] {
        var ledger = offeredSeedIDs(defaults: defaults)
        var appended: [String] = []

        for seed in all where !ledger.contains(seed.id) {
            ledger.append(seed.id)
            defaults.set(ledger, forKey: LuskoWebPortalKeys.seededRecords)

            // The user (or a hand edit) already has this app.
            if document.webApps.contains(where: { $0.id == seed.id }) { continue }
            if document.webApps.contains(where: { duplicatesByAddress($0, of: seed) }) { continue }

            document.webApps.append(seed)
            appended.append(seed.id)
        }

        return appended
    }

    /// True when any environment of `record` points at the same host+path as
    /// any environment of `seed` (the user added the app by hand under another id).
    static func duplicatesByAddress(_ record: LuskoWebAppRecord,
                                    of seed: LuskoWebAppRecord) -> Bool {
        let wanted = Set(seed.environments.map { addressKey($0.url) })
        return record.environments.contains { wanted.contains(addressKey($0.url)) }
    }

    private static func addressKey(_ url: URL) -> String {
        var path = url.path
        while path.hasSuffix("/") { path.removeLast() }
        return "\((url.host() ?? "").lowercased())\(path.lowercased())"
    }
}
