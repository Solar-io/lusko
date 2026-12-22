// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// "Show in menu bar": Own icon / In Lusko menu / Off. Shows only the modes the
// item supports (`LuskoNavItem.supportedPlacements`) and draws nothing for an
// item that supports none. Reads and writes through `LuskoMenuPlacement`, and
// refreshes when defaults change, so every surface that shows it agrees.

import SwiftUI

enum LuskoMenuPlacementLabels {
    static func title(_ mode: LuskoMenuPlacementMode) -> String {
        let words = LuskoSettingsStrings.current
        switch mode {
        case .ownIcon: return words.ownIcon
        case .inMenu: return words.inLuskoMenu
        case .off: return words.off
        }
    }
}

struct LuskoMenuPlacementPicker: View {
    let itemID: String
    @ObservedObject private var l10n = L10n.shared
    @State private var mode: LuskoMenuPlacementMode

    init(itemID: String) {
        self.itemID = itemID
        _mode = State(initialValue: LuskoMenuPlacement.mode(for: itemID))
    }

    var body: some View {
        if let item = LuskoNavCatalog.item(forID: itemID), !item.supportedPlacements.isEmpty {
            // A feature this build cannot run shows nowhere, so the control says Off and is locked; the stored
            // choice is left alone for a build that can run it.
            let control = LuskoMenuPlacement.control(stored: mode, canRun: LuskoBuildAvailability.canRunHere(itemID))
            HStack {
                Text(LuskoSettingsStrings.for(l10n.language).showInMenuBar)
                Spacer(minLength: 12)
                LuskoSegmented(options: item.supportedPlacements,
                               selection: control.isEnabled ? binding(for: item) : .constant(control.mode),
                               title: LuskoMenuPlacementLabels.title)
                    .disabled(!control.isEnabled)
                    .help(control.isEnabled ? "" : LuskoSettingsStrings.for(l10n.language).notInThisBuild)
            }
            .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
                let current = LuskoMenuPlacement.mode(for: itemID)
                if current != mode { mode = current }
            }
            .accessibilityIdentifier("placement.\(itemID)")
        }
    }

    private func binding(for item: LuskoNavItem) -> Binding<LuskoMenuPlacementMode> {
        Binding(get: { mode },
                set: { newValue in
                    guard LuskoMenuPlacement.set(newValue, for: item.id) else { return }
                    mode = newValue
                })
    }
}
