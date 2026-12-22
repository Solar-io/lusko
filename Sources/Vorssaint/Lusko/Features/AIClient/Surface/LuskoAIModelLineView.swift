// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What a tool's page shows in place of its own provider controls (docs/lusko/PLAN-CENTRAL-AI-MODELS.md §3.4): the "Model: ..." line and one large button
// that opens Lusko settings, AI Models. APP-ONLY. The words are `LuskoAIModelLine`'s; the model is chosen on that page and nowhere else.

import SwiftUI

struct LuskoAIModelLineView: View {
    let tool: LuskoAITool
    var identifier = "ai.model"
    @State private var central = LuskoConfigStore.shared.effectiveCentralAI

    var body: some View {
        let chosen = LuskoAIModelLine.hasModel(tool: tool, central: central)
        VStack(alignment: .leading, spacing: 8) {
            Text(LuskoAIModelLine.text(tool: tool, central: central))
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("\(identifier).line")
            Button { LuskoAIModelsRoute.open() } label: {
                Text(chosen ? LuskoAIModelLine.changeButton : LuskoAIModelLine.addButton)
                    .frame(maxWidth: .infinity, minHeight: 28)
            }
            .controlSize(.large)
            .accessibilityIdentifier("\(identifier).change")
            .accessibilityHint(String(format: LuskoToolWords.text("Opens %@"), LuskoAIModelLine.place))
            Text(String(format: LuskoToolWords.text("Models, keys and who may send to them are set in %@."), LuskoAIModelLine.place))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .onReceive(NotificationCenter.default.publisher(for: LuskoAICentralStore.didCommit)) { _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: LuskoConfigService.didChangeExternally)) { _ in reload() }
        .onAppear { reload() }
    }

    private func reload() { central = LuskoConfigStore.shared.effectiveCentralAI }
}
