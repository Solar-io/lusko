// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer became part of Filer: `AppFeature.aiOrganizer` and its page, panel section and menu bar tool are gone.
// An install that saved any of them keeps its place. Foundation-only, so the shipped code is what the tests drive,
// and idempotent: it runs at every launch and only writes when something still names the old feature.
//
// - the hub install flag: a person who had installed Organizer gets Filer installed, which now carries it;
// - the saved panel order and collapsed set: the old section's slot becomes Filer's;
// - the menu bar icon list: `tool:aiOrganizer` becomes `tool:folderRules`.
//
// The `mixer.organizer.*` preferences and the Organizer config are untouched: they never depended on the feature id.

import Foundation

enum LuskoOrganizerFilerMigration {
    static let oldFeatureID = "aiOrganizer"
    static let filerFeatureID = "folderRules"

    static func run(in defaults: UserDefaults) {
        migrateInstallFlag(in: defaults)
        migrateList(forKey: DefaultsKey.panelSectionOrder, old: "mixer.panel/\(oldFeatureID)", new: "mixer.panel/\(filerFeatureID)",
                    separator: LuskoPanelOrder.separator, in: defaults)
        migrateList(forKey: DefaultsKey.panelCollapsedSections, old: "mixer.panel/\(oldFeatureID)", new: "mixer.panel/\(filerFeatureID)",
                    separator: LuskoPanelOrder.separator, in: defaults)
        migrateMenuBarApps(in: defaults)
    }

    private static func migrateInstallFlag(in defaults: UserDefaults) {
        let oldKey = DefaultsKey.featureAvailable(oldFeatureID)
        guard let old = defaults.object(forKey: oldKey) as? Bool else {
            defaults.removeObject(forKey: oldKey)
            return
        }
        if old { defaults.set(true, forKey: DefaultsKey.featureAvailable(filerFeatureID)) }
        defaults.removeObject(forKey: oldKey)
    }

    /// Replaces `old` with `new` in a separator-joined string, keeping the slot, and drops it when `new` is already there.
    static func replacing(old: String, with new: String, in saved: String, separator: String) -> String {
        var seen = Set<String>()
        var out: [String] = []
        for item in saved.split(separator: Character(separator)).map(String.init) {
            let mapped = item == old ? new : item
            if seen.insert(mapped).inserted { out.append(mapped) }
        }
        return out.joined(separator: separator)
    }

    private static func migrateList(forKey key: String, old: String, new: String, separator: String, in defaults: UserDefaults) {
        guard let saved = defaults.string(forKey: key), saved.contains(old) else { return }
        defaults.set(replacing(old: old, with: new, in: saved, separator: separator), forKey: key)
    }

    private static func migrateMenuBarApps(in defaults: UserDefaults) {
        let old = LuskoMenuBarTools.entry(forToolID: oldFeatureID)
        let new = LuskoMenuBarTools.entry(forToolID: filerFeatureID)
        guard let saved = defaults.stringArray(forKey: DefaultsKey.luskoMenuBarApps), saved.contains(old) else { return }
        var seen = Set<String>()
        var out: [String] = []
        for item in saved {
            let mapped = item == old ? new : item
            if seen.insert(mapped).inserted { out.append(mapped) }
        }
        defaults.set(out, forKey: DefaultsKey.luskoMenuBarApps)
    }
}
