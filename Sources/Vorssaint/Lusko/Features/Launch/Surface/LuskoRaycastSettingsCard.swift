// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The "Raycast" section on the Config page: extension status and Install / Reinstall / Remove. Not
// part of the test binary; the row logic is the pure `LuskoRaycastRowModel`.

import SwiftUI

struct LuskoRaycastSettingsCard: View {
    @ObservedObject private var raycast = LuskoRaycastInstaller.shared

    var body: some View {
        let model = LuskoRaycastRowModel(raycast.status)
        LuskoColumnSection("Raycast") {
            Text(LuskoFloatStrings.raycastStatus(raycast.status))
                .font(.callout)
                .foregroundStyle(model.severity == .error ? Color.red
                                 : model.severity == .warning ? Color.orange : Color.secondary)
                .textSelection(.enabled)
            HStack {
                Button(model.installTitle) { raycast.install() }
                    .disabled(!model.installEnabled)
                if model.showsRemove {
                    Button(LuskoFloatStrings.raycastRemove) { raycast.remove() }
                }
            }
            Text("The extension adds \"Open Lusko Module\", so any Lusko module opens from Raycast by name. No extra apps are installed.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { raycast.refresh() }
    }
}
