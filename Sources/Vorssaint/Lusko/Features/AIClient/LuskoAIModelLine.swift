// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The one "Model: ..." line a tool's page shows now that models are chosen in Lusko settings, AI Models (docs/lusko/PLAN-CENTRAL-AI-MODELS.md §3.4).
// PURE, TEST-LINKED. It says what the tool will use right now: its own row, else the default, resolved through the same function the gate uses.

import Foundation

enum LuskoAIModelLine {
    /// The model the tool resolves to: its own row's text, else the default (`LuskoAICentral.defaultText`). nil = none chosen.
    static func chosenID(tool: LuskoAITool, central: LuskoAICentralConfig) -> String? {
        let id = central.tools[tool]?.text ?? LuskoAICentral.defaultText(for: tool, central: central)
        return id == LuskoAICentralConfig.noModel ? nil : id
    }

    /// "Model: Ollama, llama3.1:8b". A nil `central` is a section that cannot be read.
    static func text(tool: LuskoAITool, central: LuskoAICentralConfig?) -> String {
        guard let central else { return LuskoToolWords.text("Model: cannot be read. The ai section of config.json needs fixing.") }
        guard let id = chosenID(tool: tool, central: central) else { return LuskoToolWords.text("Model: none chosen") }
        if id == LuskoAICentralConfig.builtInID { return LuskoToolWords.text("Model: on-device model (stays on this Mac)") }
        guard let provider = central.provider(id: id) else { return String(format: LuskoToolWords.text("Model: \"%@\" is not in AI Models"), id) }
        if let model = provider.models["text"], !model.isEmpty { return String(format: LuskoToolWords.text("Model: %@, %@"), LuskoToolWords.text(provider.title), model) }
        return String(format: LuskoToolWords.text("Model: %@"), LuskoToolWords.text(provider.title))
    }

    /// Whether there is a model to name, so a page can say "Add a model" instead of "Change model".
    static func hasModel(tool: LuskoAITool, central: LuskoAICentralConfig?) -> Bool {
        guard let central, let id = chosenID(tool: tool, central: central) else { return false }
        return central.resolves(id)
    }

    static var changeButton: String { LuskoToolWords.text("Change model") }
    static var addButton: String { LuskoToolWords.text("Add a model") }
    /// Where the button lands, for the words that point at it.
    static var place: String { LuskoToolWords.text("Lusko settings, AI Models") }
}
