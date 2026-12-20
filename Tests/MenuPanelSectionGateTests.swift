// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// A tab leaves the panel and the Dynamic Island once none of its gate
/// features is installed, so a row whose feature the gate leaves out is
/// unreachable when that feature is the only one installed. The sections and
/// rows are the production enums, generated from source.
enum MenuPanelSectionGateContract {
    static func run(_ suite: TestSuite) {
        func expectGate(_ section: PanelSectionID, keeps features: [AppFeature], _ rows: String) {
            let missing = features.filter { !section.featureGate.contains($0) }.map(\.rawValue)
            suite.expect(missing.isEmpty,
                         "every \(rows) row keeps the \(section.rawValue) tab available, missing \(missing)")
        }
        expectGate(.controls, keeps: ControlPanelItem.allCases.map(\.feature), "control")
        expectGate(.utilities, keeps: UtilityPanelItem.allCases.map(\.feature), "utility")
        expectGate(.toggles, keeps: QuickToggleAction.allCases.map(\.feature), "quick toggle")
        expectGate(.system, keeps: [.connectedDevices], "connected devices")
        // LUSKO: IA track C. A Lusko dropdown row is shown while its item's
        // primary feature is installed; the section it opens must be available
        // then too, or the row drills into an empty card.
        for item in LuskoNavCatalog.all {
            guard let raw = LuskoMenuRows.panelSectionID(for: item.id),
                  let section = PanelSectionID(rawValue: raw),
                  let feature = AppFeature(rawValue: item.primary) else { continue }
            expectGate(section, keeps: [feature], "\(item.id) dropdown")
        }
        suite.expect(LuskoMenuRows.panelSectionID(for: "keepAwake") == "keepAwake"
                        && LuskoMenuRows.panelSectionID(for: "audioPriority") == "mixer",
                     "the dropdown's upstream drill-ins are checked above")
    }
}
