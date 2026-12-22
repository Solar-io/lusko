// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Central AI models, Tracks C1 and C2 (docs/lusko/PLAN-CENTRAL-AI-MODELS.md §4): Filer and the Clipboard Organizer ask the gate about the CENTRAL section,
// not their own legacy keys. Runs inside `--test-suite=lusko-ai-client`. No network: the gate is asked with an in-memory key store. Each check reads
// the live `LuskoConfigStore` the way the app does (`FilerConfig.gateAI`, `LuskoClipAIConfig.centralGate`), so pointing either back at the legacy keys fails
// the "centralChangesWin" and "heldSection" checks. Expected answers are hard-coded and are the A2 parity answers.

import Foundation

enum LuskoAICentralWiringTests {
    static func run(_ suite: TestSuite) {
        suite.run("AICentralWiring.C1C2_gateParity_fixture") {
            parity(suite, name: "fixture", text: LuskoAICentralFixtures.legacy, expected: [
                "allowed|ollama|openAICompatible|llama3.1:8b|images=true",
                "allowed|openai|openAICompatible|gpt-4.1-mini|images=true",
                "allowed|strike|strike|strike|images=true",
            ])
        }
        suite.run("AICentralWiring.C1C2_gateParity_switchedOff") {
            parity(suite, name: "switchedOff", text: LuskoAICentralFixtures.switchedOff, expected: [
                "blocked|notEnabled",
                "blocked|notEnabled",
                "blocked|policyBlocked|You have not agreed to send files to \"openai\" yet.",
            ])
        }
        suite.run("AICentralWiring.C1C2_gateParity_noClipboardProvider") {
            parity(suite, name: "noClipboardProvider", text: LuskoAICentralFixtures.noClipboardProvider, expected: [
                "allowed|ollama|openAICompatible|llama3.1:8b|images=true",
                "blocked|unsupported|No provider is chosen for vision. Pick one in the provider settings.",
                "blocked|unsupported|No provider is chosen for text. Pick one in the provider settings.",
            ])
        }
        suite.run("AICentralWiring.C1C2_centralChangesWin") { centralChangesWin(suite) }
        suite.run("AICentralWiring.C1C2_consentStaysWithItsTool") { consentStaysWithItsTool(suite) }
        suite.run("AICentralWiring.C1C2_heldSectionClosesBothGates") { heldSection(suite) }
        suite.run("AICentralWiring.C1C2_toolSwitchesAndLimitsStayOnTheTool") { limitsStayLocal(suite) }
        suite.run("AICentralWiring.C1C2_modelLine") { modelLine(suite) }
    }

    /// A store over a temp config.json holding `text`. The first launch migrates it, as the app does.
    private static func store(_ text: String, in directory: URL) -> LuskoConfigStore {
        let file = directory.appendingPathComponent("config.json")
        try? Data(text.utf8).write(to: file)
        return LuskoConfigStore(fileURL: file, autosaveDelay: 3600, dictationCleanupOn: { true })
    }

    private static func filerGate(_ store: LuskoConfigStore) -> LuskoAIConfig {
        (store.document.filer ?? FilerConfig()).gateAI(from: store)
    }

    private static func clipGate(_ store: LuskoConfigStore) -> LuskoAIConfig {
        (store.document.clipboardOrganizer?.ai ?? LuskoClipAIConfig()).centralGate(from: store, limits: store.document.sharedAI)
    }

    private static func parity(_ suite: TestSuite, name: String, text: String, expected: [String]) {
        let n = "AICentralWiring.parity[\(name)]"
        let directory = LuskoAICentralFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let live = store(text, in: directory)
        suite.expect(live.document.aiEntry?.config != nil, "\(n): the central section is there")
        let keys = LuskoAICentralFixtures.keysForOpenAI()
        let answers = [
            LuskoAICentralFixtures.answer(filerGate(live), .text, keys: keys),
            LuskoAICentralFixtures.answer(filerGate(live), .vision, keys: keys),
            LuskoAICentralFixtures.answer(clipGate(live), .text, keys: keys),
        ]
        for (index, want) in expected.enumerated() {
            suite.expect(answers[index] == want, "\(n)[\(index)]: answer is \(answers[index]), recorded \(want)")
        }
    }

    /// The point of the change: a model chosen in the central section is what runs, whatever the frozen legacy keys still say.
    private static func centralChangesWin(_ suite: TestSuite) {
        let n = "AICentralWiring.centralWins"
        let directory = LuskoAICentralFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let live = store(LuskoAICentralFixtures.legacy, in: directory)
        let keys = LuskoAICentralFixtures.keysForOpenAI()
        // Legacy keys: Filer's text is "ollama", Clipboard's is "strike". Move both in the central section only.
        let outcome = LuskoAICentralStore.commit(live, keys: keys) { central in
            central.setSelection(tool: .filer, text: "claude")
            central.setSelection(tool: .clipboardOrganizer, text: "ollama")
        }
        suite.expect(outcome == .committed, "\(n): the central change is written")
        suite.expect(live.document.filer?.ai.textProvider == "ollama", "\(n): the frozen filer.ai.textProvider still says ollama")
        suite.expect(live.document.clipboardOrganizer?.ai.provider == "strike", "\(n): the frozen clipboardOrganizer.ai.provider still says strike")
        suite.expect(filerGate(live).textProvider == "claude", "\(n): Filer's gate follows the central choice, got \(String(describing: filerGate(live).textProvider))")
        suite.expect(clipGate(live).textProvider == "ollama", "\(n): Clipboard's gate follows the central choice, got \(String(describing: clipGate(live).textProvider))")
        suite.expect(LuskoAICentralFixtures.answer(clipGate(live), .text, keys: keys) == "allowed|ollama|openAICompatible|llama3.1:8b|images=true",
                     "\(n): Clipboard now runs on Ollama")
    }

    /// One tool's agreement never opens another tool, and a revoke in the central section closes only that tool.
    private static func consentStaysWithItsTool(_ suite: TestSuite) {
        let n = "AICentralWiring.consent"
        let directory = LuskoAICentralFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let live = store(LuskoAICentralFixtures.legacy, in: directory)
        let keys = LuskoAICentralFixtures.keysForOpenAI()
        // Filer agreed to OpenAI. Put Clipboard on OpenAI too, with no agreement of its own: it must stay blocked.
        _ = LuskoAICentralStore.commit(live, keys: keys) { $0.setSelection(tool: .clipboardOrganizer, text: "openai"); $0.revokeConsent(tool: .clipboardOrganizer, providerID: "openai") }
        suite.expect(LuskoAICentralFixtures.answer(clipGate(live), .text, keys: keys).hasPrefix("blocked|policyBlocked"),
                     "\(n): Filer's agreement to OpenAI does not open Clipboard")
        suite.expect(LuskoAICentralFixtures.answer(filerGate(live), .vision, keys: keys).hasPrefix("allowed|openai"), "\(n): Filer still has its own agreement")
        // Clipboard agrees. Filer revokes. Clipboard keeps working, Filer's pictures stop.
        _ = LuskoAICentralStore.commit(live, keys: keys) { $0.recordConsent(tool: .clipboardOrganizer, providerID: "openai"); $0.revokeConsent(tool: .filer, providerID: "openai") }
        suite.expect(LuskoAICentralFixtures.answer(clipGate(live), .text, keys: keys).hasPrefix("allowed|openai"), "\(n): Clipboard's own agreement opens Clipboard")
        suite.expect(LuskoAICentralFixtures.answer(filerGate(live), .vision, keys: keys).hasPrefix("blocked|policyBlocked"), "\(n): revoking Filer's agreement closes Filer")
        suite.expect(clipGate(live).providers.contains { $0.id == "openai" && $0.sendImages } == false, "\(n): Clipboard never sends pictures")
    }

    /// An unreadable `ai` key holds every AI tool, even where the legacy keys say yes.
    private static func heldSection(_ suite: TestSuite) {
        let n = "AICentralWiring.held"
        let directory = LuskoAICentralFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let broken = """
        { "ai": "not an object",
          "filer": { "ai": { "enabled": true, "textProvider": "ollama",
            "providers": [ { "id": "ollama", "kind": "openAICompatible", "baseURL": "http://localhost:11434/v1", "models": { "text": "m" } } ] } },
          "clipboardOrganizer": { "ai": { "enabled": true, "provider": "strike" } } }
        """
        let live = store(broken, in: directory)
        let keys = LuskoInMemoryAIKeyStore()
        suite.expect(live.effectiveCentralAI == nil, "\(n): the section is unreadable")
        suite.expect(LuskoAICentralFixtures.answer(filerGate(live), .text, keys: keys) == "blocked|notEnabled", "\(n): Filer is held")
        suite.expect(LuskoAICentralFixtures.answer(clipGate(live), .text, keys: keys) == "blocked|notEnabled", "\(n): Clipboard is held")
    }

    /// The switch, privacy and batch size are each tool's own and stay where they were.
    private static func limitsStayLocal(_ suite: TestSuite) {
        let n = "AICentralWiring.limits"
        let directory = LuskoAICentralFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let live = store(LuskoAICentralFixtures.legacy, in: directory)
        var filer = live.document.filer ?? FilerConfig()
        filer.ai.batch.filesPerRequest = 7
        filer.ai.enabled = false
        suite.expect(filer.gateAI(from: live).batch.filesPerRequest == 7, "\(n): Filer's batch size is Filer's")
        suite.expect(filer.gateAI(from: live).enabled == false, "\(n): Filer's own switch decides, not the central section")
        var clip = LuskoClipAIConfig()
        clip.enabled = false
        suite.expect(clip.centralGate(from: live, limits: filer.ai).enabled == false, "\(n): Clipboard's own switch decides")
        suite.expect(clip.centralGate(from: live, limits: filer.ai).batch.filesPerRequest == 7, "\(n): Clipboard's batch size is the one in Filer's limits")
        let refined = filer.readingModels(from: live)
        suite.expect(refined.ai.providers.map(\.id) == ["ollama", "openai", "claude", "strike"], "\(n): the page and Workbench list the central providers, got \(refined.ai.providers.map(\.id))")
        suite.expect(refined.folders == filer.folders && refined.rules == filer.rules, "\(n): nothing but `ai` is replaced")
    }

    private static func modelLine(_ suite: TestSuite) {
        let n = "AICentralWiring.modelLine"
        let directory = LuskoAICentralFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let live = store(LuskoAICentralFixtures.legacy, in: directory)
        let central = live.effectiveCentralAI
        suite.expect(LuskoAIModelLine.text(tool: .filer, central: central) == "Model: Ollama, llama3.1:8b", "\(n): Filer follows the default, got \(LuskoAIModelLine.text(tool: .filer, central: central))")
        suite.expect(LuskoAIModelLine.text(tool: .clipboardOrganizer, central: central) == "Model: on-device model (stays on this Mac)", "\(n): Clipboard is pinned on-device")
        suite.expect(LuskoAIModelLine.hasModel(tool: .filer, central: central), "\(n): Filer has a model, so the button says Change")
        var none = LuskoAICentralConfig()
        none.setDefaults(text: nil, pictures: nil)
        suite.expect(LuskoAIModelLine.text(tool: .filer, central: none) == "Model: none chosen", "\(n): nothing chosen is said")
        suite.expect(!LuskoAIModelLine.hasModel(tool: .filer, central: none), "\(n): nothing chosen, so the button says Add")
        suite.expect(LuskoAIModelLine.text(tool: .filer, central: nil).hasPrefix("Model: cannot be read"), "\(n): an unreadable section is said")
        none.setSelection(tool: .filer, text: "gone")
        suite.expect(LuskoAIModelLine.text(tool: .filer, central: none) == "Model: \"gone\" is not in AI Models", "\(n): a model that was removed is said")
    }
}
