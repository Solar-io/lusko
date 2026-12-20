// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Filer as a Lusko feature: registration (descriptor, defaults, menu bar tool). The pause CLI and the runtime paths went with the rules engine (Slice 12).

import Foundation

enum LuskoRulesFeatureTests {
    static func run(_ suite: TestSuite) {
        suite.run("RulesFeature.descriptorShapeAndUninstalledDefault") { descriptor(suite) }
        suite.run("RulesFeature.menuBarToolAndPanelSection") { menuBar(suite) }
        suite.run("RulesFeature.preferencesAreRegisteredAndBackedUp") { preferences(suite) }
    }

    private static func descriptor(_ suite: TestSuite) {
        let n = "RulesFeature.descriptorShapeAndUninstalledDefault"
        let d = LuskoRulesFeature.descriptor
        suite.expect(d.id == "folderRules" && d.settingsPageID == "folderRules" && d.panelSectionID == "folderRules" && !d.isInstanced,
                     "\(n): id, page and panel section")
        suite.expect(d.permissions == [.filesAndFolders] && d.enabledKeys == ["mixer.rules.enabled"] && d.symbolName == "folder.badge.gearshape"
                        && d.group == .clipboardFiles, "\(n): permission, master switch, symbol, group")
        suite.expect(d.title == "Filer", "\(n): users see \"Filer\": \(d.title)")
        suite.expect(!d.availableByDefault && LuskoRegistry.defaults["featureAvailable.folderRules"] as? Bool == false
                        && !LuskoRegistry.firstRunInstalled.contains(.folderRules), "\(n): ships uninstalled, including on a clean install")
        suite.expect(AppFeature.folderRules.rawValue == "folderRules" && LuskoRegistry.kind(forID: "folderRules") != nil
                        && LuskoRegistry.settingsDestination(for: .folderRules).page == .mixer("folderRules"), "\(n): registered and routed to its page")
    }

    private static func menuBar(_ suite: TestSuite) {
        let n = "RulesFeature.menuBarToolAndPanelSection"
        let tool = LuskoMenuBarTools.catalog().first { $0.id == "folderRules" }
        suite.expect(tool?.title == "Filer" && tool?.featureID == "folderRules" && tool?.behavior == .openApp(itemID: "folderRules"),
                     "\(n): a menu bar tool for free: \(String(describing: tool))")
        suite.expect(LuskoPanelSections.section(forSectionID: "mixer.panel/folderRules")?.featureID == "folderRules", "\(n): the panel section resolves")
    }

    private static func preferences(_ suite: TestSuite) {
        let n = "RulesFeature.preferencesAreRegisteredAndBackedUp"
        let r = LuskoRulesDefaults.registered
        suite.expect(r.count == 2 && r["mixer.rules.enabled"] as? Bool == true && r["mixer.rules.notify"] as? Bool == true, "\(n): two Bool defaults, on: \(r)")
        let all = Defaults.registeredDefaults
        suite.expect(all["mixer.rules.enabled"] as? Bool == true && all["mixer.rules.notify"] as? Bool == true, "\(n): they reach Defaults.registeredDefaults, so SettingsBackup carries them")
        suite.expect(LuskoRulesDefaults.allKeys.allSatisfy { $0.hasPrefix("mixer.rules.") }, "\(n): namespaced")
    }
}
