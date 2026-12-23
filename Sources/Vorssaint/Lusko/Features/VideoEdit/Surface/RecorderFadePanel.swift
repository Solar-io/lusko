// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The side panel's fades from and to black.

import SwiftUI

struct RecorderFadePanel: View {
    @ObservedObject var model: RecorderEditorModel
    @ObservedObject private var l10n = L10n.shared

    private var strings: LuskoTimelineStrings { LuskoTimelineStrings.for(l10n.language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(strings.fades)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color(white: 0.62))
                .textCase(.uppercase)
                .kerning(0.4)
            row(strings.fadeFromBlack, \.openingFade)
            row(strings.fadeToBlack, \.closingFade)
        }
    }

    private func row(_ title: String, _ path: WritableKeyPath<RecorderEditDocument, Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11))
            Picker(title, selection: Binding(get: { model.document[keyPath: path] },
                                             set: { value in
                                                 var next = model.document
                                                 next[keyPath: path] = value
                                                 model.document = next
                                             })) {
                Text(strings.fadeOff).tag(0.0)
                ForEach([0.5, 1.0, 2.0], id: \.self) { seconds in
                    Text("\(seconds.formatted(.number.locale(Locale(identifier: l10n.language.rawValue)))) s").tag(seconds)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.large)
        }
    }
}
