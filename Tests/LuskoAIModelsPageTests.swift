// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Lusko settings › AI Models, Track B (docs/lusko/PLAN-CENTRAL-AI-MODELS.md §3.3). `--test-suite=lusko-ai-models`. Drives the shipped page state
// (`LuskoAIModelsPageState`) and the same commit path the page uses (`LuskoAICentralStore.commit` + `saveNow`) over a real config.json in a
// temporary folder. Expected values are written out by hand. No network and no Keychain: nothing here sends or stores a key.

import Foundation

enum LuskoAIModelsPageTests {
    static func run(_ suite: TestSuite) {
        suite.run("AIModels.picks") { picks(suite) }
        suite.run("AIModels.usedByRows") { usedBy(suite) }
        suite.run("AIModels.agreementFollowsTheGate") { agreementFollowsGate(suite) }
        suite.run("AIModels.missingAndOnDevice") { missingAndOnDevice(suite) }
        suite.run("AIModels.options") { options(suite) }
        suite.run("AIModels.strikeCanPickAnyModelWithItsOwnAgreement") { strikePicks(suite) }
        suite.run("AIModels.attention") { attention(suite) }
        suite.run("AIModels.addAndRemove") { addAndRemove(suite) }
        suite.run("AIModels.persistsThroughRelaunch") { persists(suite) }
        suite.run("AIModels.search") { search(suite) }
    }

    static let en = LuskoAIModelsStrings.en

    /// Ollama on this Mac, OpenAI in the cloud, Claude Code. Defaults: Ollama for text, OpenAI for pictures. Filer agreed to OpenAI with pictures;
    /// Clipboard is pinned to OpenAI with no agreement of its own; Dictation is pinned to the on-device model.
    static var central: String { """
    {
      "providers": [
        { "id": "ollama", "kind": "openAICompatible", "displayName": "Ollama", "baseURL": "http://localhost:11434/v1",
          "models": { "text": "llama3.1:8b", "vision": "llava:7b" } },
        { "id": "openai", "kind": "openAICompatible", "displayName": "OpenAI", "baseURL": "\(LuskoAIEndpoints.openAI)",
          "models": { "text": "gpt-4.1-mini", "vision": "gpt-4.1-mini" } },
        { "id": "claude", "kind": "claudeCLI", "displayName": "Claude Code", "models": { "text": "haiku" } }
      ],
      "defaults": { "text": "ollama", "pictures": "openai" },
      "tools": {
        "filer": { "consents": [ { "provider": "openai", "endpoint": "\(LuskoAICentralFixtures.openAIEndpoint)", "at": "2026-12-01T10:00:00Z",
                                   "sendImages": true } ] },
        "clipboardOrganizer": { "text": "openai" },
        "dictation": { "text": "strike" }
      }
    }
    """ }

    static func decode(_ text: String) -> LuskoAICentralConfig? {
        try? JSONDecoder().decode(LuskoAICentralConfig.self, from: Data(text.utf8))
    }

    static func row(_ tool: LuskoAITool, _ central: LuskoAICentralConfig, onDevice: LuskoAIStrikeAvailability = .ready,
                    readsPictures: Bool = false) -> LuskoAIToolRowState {
        LuskoAIModelsPageState.toolRow(tool, central: central, words: en, onDevice: onDevice, onDeviceReadsPictures: readsPictures)
    }

    // MARK: Picks

    private static func picks(_ suite: TestSuite) {
        let n = "AIModels.picks"
        suite.expect(LuskoAIModelPick(row: nil) == .followDefault && LuskoAIModelPick(row: "") == .none && LuskoAIModelPick(row: "ollama") == .model("ollama"),
                     "\(n): a row's nil follows the default, \"\" is none, an id is that model")
        suite.expect(LuskoAIModelPick.followDefault.rowValue == nil && LuskoAIModelPick.none.rowValue == "" && LuskoAIModelPick.model("x").rowValue == "x",
                     "\(n): each choice stores what Track A reads")
        suite.expect(LuskoAIModelPick(default: nil) == .none && LuskoAIModelPick(default: "") == .none && LuskoAIModelPick.none.defaultValue == nil
                        && LuskoAIModelPick.model("openai").defaultValue == "openai",
                     "\(n): a default has no follow-the-default; none stores nil")
    }

    // MARK: Used by

    private static func usedBy(_ suite: TestSuite) {
        let n = "AIModels.usedBy"
        guard let central = decode(central) else { return suite.expect(false, "\(n): fixture decodes") }

        let filer = row(.filer, central)
        suite.expect(filer.text == .followDefault && filer.pictures == .followDefault, "\(n): Filer follows both defaults")
        suite.expect(filer.textOptions.first?.title == "Default (Ollama)" && filer.pictureOptions.first?.title == "Default (OpenAI)",
                     "\(n): Filer's pickers name the default they follow (got \(filer.textOptions.first?.title ?? "-"), \(filer.pictureOptions.first?.title ?? "-"))")
        suite.expect(filer.agreements == [LuskoAIAgreementLine(providerID: "openai", providerTitle: "OpenAI", destination: "api.openai.com",
                                                               isClaudeCode: false, state: .agreed, carriesPictures: true, sendsPictures: true)],
                     "\(n): Filer's one remote model (pictures) is agreed, with pictures (got \(filer.agreements))")
        suite.expect(filer.issues.isEmpty, "\(n): Filer needs nothing (got \(filer.issues))")

        let clipboard = row(.clipboardOrganizer, central)
        suite.expect(clipboard.text == .model("openai") && clipboard.pictures == nil, "\(n): Clipboard is pinned to OpenAI and has no picture choice")
        suite.expect(clipboard.agreements.map(\.state) == [.needed], "\(n): Filer's agreement does not open Clipboard (got \(clipboard.agreements))")
        suite.expect(clipboard.issues == [.needsAgreement(destination: "api.openai.com")], "\(n): Clipboard needs its own agreement (got \(clipboard.issues))")
        suite.expect(clipboard.textOptions.map(\.title) == ["Default (Ollama)", "None", "On-device model", "Ollama", "OpenAI", "Claude Code"],
                     "\(n): a tool's choices are Default, None, the on-device model, then every model (got \(clipboard.textOptions.map(\.title)))")

        let dictation = row(.dictation, central)
        suite.expect(dictation.text == .model("strike") && dictation.agreements.isEmpty && dictation.issues.isEmpty,
                     "\(n): Dictation on the on-device model needs no agreement")

        let strike = row(.strike, central)
        suite.expect(strike.text == .followDefault && strike.agreements.isEmpty && strike.issues.isEmpty
                        && strike.textOptions.first?.title == "Default (On-device model)",
                     "\(n): Strike's row follows its own default, the on-device model, and needs nothing")

        let installed: Set<LuskoAITool> = [.filer, .dictation]
        let rows = LuskoAIModelsPageState.toolRows(central: central, words: en, installed: { installed.contains($0) }, onDevice: .ready,
                                                   onDeviceReadsPictures: false)
        suite.expect(rows.map(\.tool) == [.filer, .dictation], "\(n): rows only for installed tools, in order (got \(rows.map(\.tool)))")

        var claudeCentral = central
        claudeCentral.setSelection(tool: .clipboardOrganizer, text: "claude")
        let claude = row(.clipboardOrganizer, claudeCentral)
        suite.expect(claude.agreements.first?.isClaudeCode == true && claude.agreements.first?.destination == "Anthropic, through Claude Code"
                        && claude.agreements.first?.state == .needed,
                     "\(n): Claude Code is remote and names Anthropic (got \(claude.agreements))")
    }

    /// The page reads agreements from the gate's input, so a change of address shows "needs agreement" exactly when the gate blocks.
    private static func agreementFollowsGate(_ suite: TestSuite) {
        let n = "AIModels.agreementFollowsTheGate"
        guard var central = decode(central), var openAI = central.provider(id: "openai") else { return suite.expect(false, "\(n): fixture decodes") }
        var clipboardAgreed = central
        clipboardAgreed.recordConsent(tool: .clipboardOrganizer, providerID: "openai", at: Date(timeIntervalSince1970: 1_766_000_000))
        suite.expect(row(.clipboardOrganizer, clipboardAgreed).agreements.map(\.state) == [.agreed] && row(.clipboardOrganizer, clipboardAgreed).issues.isEmpty,
                     "\(n): Agree on Clipboard's row opens Clipboard")
        clipboardAgreed.revokeConsent(tool: .clipboardOrganizer, providerID: "openai")
        suite.expect(row(.clipboardOrganizer, clipboardAgreed).agreements.map(\.state) == [.needed], "\(n): Revoke closes it again")

        openAI.setBaseURL("https://api.example.com/v1")
        central.setProvider(openAI)
        let filer = row(.filer, central)
        suite.expect(filer.agreements.map(\.state) == [.needed] && filer.agreements.first?.destination == "api.example.com",
                     "\(n): a new address drops Filer's agreement, and the row says so (got \(filer.agreements))")

        // A hand-written agreement for an old address: the gate ignores it, and the row says it changed.
        let voidedText = Self.central.replacingOccurrences(of: LuskoAICentralFixtures.openAIEndpoint, with: "openAICompatible|https://old.example.com:443")
        guard let voided = decode(voidedText) else { return suite.expect(false, "\(n): voided fixture decodes") }
        let line = row(.filer, voided).agreements.first
        suite.expect(line?.state == .voided && line?.sendsPictures == false, "\(n): an agreement for an old address is void (got \(String(describing: line)))")
        suite.expect(LuskoAICentral.gateConfig(tool: .filer, toolEnabled: true, central: voided).provider(id: "openai")?.hasValidConsent == false,
                     "\(n): and the gate agrees")
    }

    private static func missingAndOnDevice(_ suite: TestSuite) {
        let n = "AIModels.missingAndOnDevice"
        let text = Self.central.replacingOccurrences(of: "\"dictation\": { \"text\": \"strike\" }", with: "\"dictation\": { \"text\": \"gone\" }")
        guard let central = decode(text), let ready = decode(Self.central) else { return suite.expect(false, "\(n): fixtures decode") }
        let dictation = row(.dictation, central)
        suite.expect(dictation.issues == [.missingModel("gone")], "\(n): a row naming a removed model says so (got \(dictation.issues))")
        suite.expect(dictation.textOptions.contains { $0.pick == .model("gone") && $0.title == "gone (not in your models)" },
                     "\(n): the picker keeps the missing choice so it shows what is set")

        suite.expect(row(.dictation, ready, onDevice: .notDownloaded).issues == [.onDeviceUnavailable(.notDownloaded)],
                     "\(n): Dictation on a model that is not downloaded says so")
        suite.expect(row(.strike, ready, onDevice: .off).issues.isEmpty, "\(n): Strike switched off is not news on Strike's own row")
        suite.expect(row(.strike, ready, onDevice: .notDownloaded).issues == [.onDeviceUnavailable(.notDownloaded)],
                     "\(n): Strike with no model downloaded is")
        suite.expect(LuskoAIModelsPageState.sentence(for: .onDeviceUnavailable(.notDownloaded), toolName: "Dictation", words: en)
                        == "Dictation uses the on-device model. No on-device model is downloaded yet. Download one above.",
                     "\(n): the sentence names the tool and the reason")
    }

    /// Track F: Strike's row is no longer fixed. A model other than the on-device one needs Strike's own agreement, even a model on this Mac, and
    /// no other tool's agreement counts.
    private static func strikePicks(_ suite: TestSuite) {
        let n = "AIModels.strikePicks"
        guard var central = decode(central) else { return suite.expect(false, "\(n): fixture decodes") }
        let titles = row(.strike, central).textOptions.map(\.title)
        suite.expect(titles == ["Default (On-device model)", "None", "On-device model", "Ollama", "OpenAI"],
                     "\(n): Strike is offered the on-device model and every model except Claude Code (got \(titles))")

        central.setSelection(tool: .strike, text: "ollama")
        var picked = row(.strike, central)
        suite.expect(picked.text == .model("ollama"), "\(n): Strike can be set to Ollama (got \(picked.text))")
        suite.expect(picked.agreements.map(\.state) == [.needed] && picked.agreements.first?.destination == "localhost:11434"
                        && picked.issues == [.needsAgreement(destination: "localhost:11434")],
                     "\(n): a model on this Mac still needs Strike's agreement (got \(picked.agreements), \(picked.issues))")
        let dictation = row(.dictation, central)
        suite.expect(dictation.agreements.isEmpty, "\(n): the same model needs none for Dictation, as before (got \(dictation.agreements))")

        central.setSelection(tool: .strike, text: "openai")
        picked = row(.strike, central)
        suite.expect(row(.filer, central).agreements.map(\.state) == [.agreed] && picked.agreements.map(\.state) == [.needed],
                     "\(n): Filer agreed to OpenAI, Strike did not, so Strike still asks (got \(picked.agreements.map(\.state)))")

        central.recordConsent(tool: .strike, providerID: "openai")
        picked = row(.strike, central)
        suite.expect(picked.agreements.map(\.state) == [.agreed] && picked.issues.isEmpty, "\(n): after Strike's own agreement it is agreed (got \(picked.agreements))")

        central.setProvider(LuskoAIProviderConfig(id: "openai", kind: .openAICompatible, displayName: "OpenAI", baseURL: "https://api.example.test/v1"))
        suite.expect(row(.strike, central).agreements.map(\.state) == [.needed],
                     "\(n): a changed address voids Strike's agreement (got \(row(.strike, central).agreements.map(\.state)))")
    }

    private static func options(_ suite: TestSuite) {
        let n = "AIModels.options"
        guard let central = decode(central) else { return suite.expect(false, "\(n): fixture decodes") }
        suite.expect(LuskoAIModelsPageState.defaultTextOptions(central: central, words: en).map(\.title) == ["None", "On-device model", "Ollama", "OpenAI", "Claude Code"],
                     "\(n): the default text model can be any model or none")
        let blind = LuskoAIModelsPageState.defaultPictureOptions(central: central, words: en, onDeviceReadsPictures: false).map(\.pick)
        let sees = LuskoAIModelsPageState.defaultPictureOptions(central: central, words: en, onDeviceReadsPictures: true).map(\.pick)
        suite.expect(!blind.contains(.model("strike")) && sees.contains(.model("strike")),
                     "\(n): the on-device model is offered for pictures only while it reads them")
        suite.expect(row(.filer, central).pictureOptions.contains { $0.pick == .model("strike") } == false
                        && row(.filer, central, readsPictures: true).pictureOptions.contains { $0.pick == .model("strike") },
                     "\(n): the same rule on Filer's picture choice")

        let place = LuskoAIModelsPageState.place
        suite.expect(place(central.provider(id: "ollama")!) == .thisMac && place(central.provider(id: "openai")!) == .cloud
                        && place(central.provider(id: "claude")!) == .cloud
                        && place(LuskoAIProviderConfig(id: "box", kind: .openAICompatible, baseURL: "https://box.example.ts.net/v1")) == .privateNetwork,
                     "\(n): tags: this Mac, private network, cloud")
        suite.expect(place(LuskoAIProviderConfig(id: "lan", kind: .openAICompatible, baseURL: "http://192.168.1.20:1234/v1")) == .privateNetwork
                        && place(LuskoAIProviderConfig(id: "typo", kind: .openAICompatible, baseURL: "qwen2.5-7b-instruct")) == nil
                        && place(LuskoAIProviderConfig(id: "anthropic", kind: .anthropic)) == .cloud,
                     "\(n): a refused LAN address is still the private network, an unreadable one has no tag, a default address is read")
        suite.expect(LuskoAIModelsPageState.destination(of: central.provider(id: "ollama")!, words: en) == "localhost:11434",
                     "\(n): a port that is not the usual one is shown")
    }

    private static func attention(_ suite: TestSuite) {
        let n = "AIModels.attention"
        guard let central = decode(central) else { return suite.expect(false, "\(n): fixture decodes") }
        let rows = LuskoAIModelsPageState.toolRows(central: central, words: en, installed: { _ in true }, onDevice: .notDownloaded,
                                                   onDeviceReadsPictures: false)
        let all = LuskoAIModelsPageState.attention(rows: rows, toolOn: { _ in true })
        suite.expect(all.map(\.tool) == [.clipboardOrganizer, .dictation, .strike], "\(n): every tool that needs you, in order (got \(all.map(\.tool)))")
        let clipboardOff = LuskoAIModelsPageState.attention(rows: rows, toolOn: { $0 != .clipboardOrganizer })
        suite.expect(!clipboardOff.contains { $0.tool == .clipboardOrganizer }, "\(n): a tool whose AI is off is not news")
        suite.expect(LuskoAIModelsPageState.headline(attentionTools: 0, words: en) == "Every tool that uses AI has a model it may use."
                        && LuskoAIModelsPageState.headline(attentionTools: 1, words: en) == "1 tool needs you."
                        && LuskoAIModelsPageState.headline(attentionTools: 3, words: en) == "3 tools need you.",
                     "\(n): the headline counts tools")
    }

    private static func addAndRemove(_ suite: TestSuite) {
        let n = "AIModels.addAndRemove"
        var empty = LuskoAICentralConfig()
        let first = LuskoAIModelsPageState.add(.ollama, to: &empty)
        let second = LuskoAIModelsPageState.add(.ollama, to: &empty)
        suite.expect(first == "ollama" && second == "ollama2", "\(n): a second Ollama gets its own id (got \(String(describing: first)), \(String(describing: second)))")
        suite.expect(empty.defaults.text == "ollama" && empty.defaults.pictures == nil,
                     "\(n): the first model becomes the default text model; with no picture model it is not the picture default")
        suite.expect(LuskoAIModelsPageState.add(.strike, to: &empty) == nil && !empty.providers.contains { $0.id == "strike" },
                     "\(n): the on-device model is built in and never stored")

        let compatible = LuskoAIModelsPageState.add(.custom, to: &empty).flatMap { empty.provider(id: $0) }
        suite.expect(compatible?.baseURL == "http://localhost:11434/v1" && compatible?.keyIsOptional == true,
                     "\(n): OpenAI-compatible starts at Ollama's address with an optional key")
        suite.expect(LuskoAIModelsPageState.presetTitle(.custom, words: en) == "OpenAI-compatible (local or cloud)…"
                        && LuskoAIModelsPageState.presetTitle(.ollama, words: .de) == "Ollama (dieser Mac)",
                     "\(n): preset names")
        let offered = LuskoAIModelsPageState.thisMacPresets + LuskoAIModelsPageState.anyServerPresets + LuskoAIModelsPageState.cloudPresets
        suite.expect(Set(offered) == Set(LuskoAIProviderPreset.allCases).subtracting([.strike]) && offered.count == LuskoAIProviderPreset.allCases.count - 1,
                     "\(n): Add model offers every preset once, and not the built-in model")

        guard var central = decode(central) else { return suite.expect(false, "\(n): fixture decodes") }
        LuskoAIModelsPageState.remove("openai", from: &central)
        suite.expect(central.provider(id: "openai") == nil && central.defaults.pictures == nil && central.defaults.text == "ollama",
                     "\(n): removing OpenAI removes it and clears the default that named it")
        suite.expect(central.tools[.clipboardOrganizer]?.text == nil && central.tools[.filer] == nil,
                     "\(n): Clipboard falls back to the default and Filer's agreement goes")
        suite.expect(central.problems().filter { $0.severity == .error }.isEmpty, "\(n): nothing is left naming it (got \(central.problems()))")
        let json = (try? String(data: JSONEncoder().encode(central), encoding: .utf8)) ?? nil
        suite.expect(json?.contains("openai") == false, "\(n): OpenAI is gone from the section (got \(json ?? "-"))")
    }

    /// Every edit the page makes, written the way the page writes it, read back by a new store over the same file: what a relaunch reads.
    private static func persists(_ suite: TestSuite) {
        let n = "AIModels.persists"
        let directory = LuskoAICentralFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("config.json")

        let store = LuskoConfigStore(fileURL: file, autosaveDelay: 3600, dictationCleanupOn: { false })
        let keys = LuskoInMemoryAIKeyStore()
        func write(_ body: (inout LuskoAICentralConfig) -> Void) {
            suite.expect(LuskoAICentralStore.commit(store, keys: keys, body) == .committed, "\(n): the commit is accepted")
            let saved = store.saveNow()
            suite.expect(saved == .written, "\(n): config.json is written (got \(saved))")
        }
        var ollama: String?, openAI: String?
        write { ollama = LuskoAIModelsPageState.add(.ollama, to: &$0) }
        write { openAI = LuskoAIModelsPageState.add(.openAI, to: &$0) }
        guard let ollama, let openAI, var local = store.effectiveCentralAI?.provider(id: ollama),
              var cloud = store.effectiveCentralAI?.provider(id: openAI) else { return suite.expect(false, "\(n): both models were added") }
        local.models["text"] = "llama3.1:8b"
        local.displayName = "Ollama on this Mac"
        cloud.models["text"] = "gpt-4.1-mini"
        write { $0.setProvider(local) }
        write { $0.setProvider(cloud) }
        write { $0.setDefaults(text: ollama, pictures: nil) }
        write { $0.setSelection(tool: .clipboardOrganizer, text: openAI) }
        write { $0.setSelection(tool: .dictation, text: LuskoAICentralConfig.builtInID) }
        write { $0.recordConsent(tool: .clipboardOrganizer, providerID: openAI, at: Date(timeIntervalSince1970: 1_766_300_000)) }

        let relaunched = LuskoConfigStore(fileURL: file, autosaveDelay: 3600, dictationCleanupOn: { false })
        guard let back = relaunched.effectiveCentralAI else { return suite.expect(false, "\(n): the section reads back") }
        suite.expect(back == store.effectiveCentralAI, "\(n): a relaunch reads exactly what was written")
        suite.expect(back.provider(id: ollama)?.models["text"] == "llama3.1:8b" && back.provider(id: ollama)?.title == "Ollama on this Mac"
                        && back.provider(id: openAI)?.baseURL == LuskoAIEndpoints.openAI,
                     "\(n): names, addresses and model names persist")
        suite.expect(back.defaults.text == ollama && back.tools[.clipboardOrganizer]?.text == openAI && back.tools[.dictation]?.text == "strike",
                     "\(n): defaults and each tool's choice persist")
        suite.expect(row(.clipboardOrganizer, back).agreements.map(\.state) == [.agreed], "\(n): Clipboard's agreement persists")

        // A removal whose key cannot be deleted is refused whole: the model, its agreement and the file stay as they were.
        try? keys.write("sk-test-1234", providerID: openAI)
        let failing = LuskoAICentralFailingDeleteStore()
        try? failing.write("sk-test-1234", providerID: openAI)
        let bytesBefore = try? Data(contentsOf: file), documentBefore = store.document
        let refused = LuskoAICentralStore.commit(store, keys: failing) { LuskoAIModelsPageState.remove(openAI, from: &$0) }
        suite.expect(refused == .keyNotCleared(providerID: openAI), "\(n): a key that cannot be deleted refuses the removal (got \(refused))")
        suite.expect(store.document == documentBefore && store.effectiveCentralAI?.provider(id: openAI) != nil,
                     "\(n): after a refused removal the model and its agreement are still there")
        suite.expect((try? Data(contentsOf: file)) == bytesBefore, "\(n): after a refused removal config.json is untouched")
        suite.expect(failing.inner.snapshot[openAI] == "sk-test-1234", "\(n): after a refused removal its key is still there")

        write { LuskoAIModelsPageState.remove(openAI, from: &$0) }
        let afterRemove = LuskoConfigStore(fileURL: file, autosaveDelay: 3600, dictationCleanupOn: { false }).effectiveCentralAI
        suite.expect(afterRemove?.provider(id: openAI) == nil && afterRemove?.tools[.clipboardOrganizer]?.consents.isEmpty != false,
                     "\(n): a removal persists, with its agreement")
        suite.expect(keys.snapshot[openAI] == nil, "\(n): removing a model deletes its saved key")
        let bytes = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        suite.expect(bytes.contains("\"ai\"") && !bytes.lowercased().contains("key\""), "\(n): config.json holds the section and no key field")
    }

    private static func search(_ suite: TestSuite) {
        let n = "AIModels.search"
        // The words for trouble lead to Settings > Advanced, where backup, reset and uninstall are.
        let advanced = LuskoSearchTerms.attach([
            SettingsSearchItem(id: .page(.advanced), destination: FeatureSettingsDestination(.advanced), title: "Advanced",
                               icon: "wrench.and.screwdriver"),
        ])
        for query in ["backup", "export", "reset", "uninstall"] {
            let groups = SettingsSearchSupport.groupedMatchingItems(query: query, items: advanced, isAvailable: { _ in true })
            suite.expect(groups.map(\.pageItem.title) == ["Advanced"], "\(n): \(query) finds Advanced")
        }
        // The tool pages' "Change model" button (Filer, Clipboard Organizer track) opens `.mixer("aiModels")`.
        suite.expect(LuskoAIModelsPageState.pageID == "aiModels", "\(n): the page answers the id the tool pages open")
        let original = L10n.shared.language
        defer { L10n.shared.language = original }
        for language in [AppLanguage.enUS, .de] {
            L10n.shared.language = language
            let title = LuskoAIModelsStrings.for(language).pageTitle
            let indexed = LuskoSearchTerms.attach([
                SettingsSearchItem(id: .page(.mixer(LuskoAIModelsPageState.pageID)),
                                   destination: FeatureSettingsDestination(.mixer(LuskoAIModelsPageState.pageID)), title: title, icon: "cpu"),
            ])
            func found(_ query: String) -> [String] {
                SettingsSearchSupport.groupedMatchingItems(query: query, items: indexed, isAvailable: { _ in true }).flatMap {
                    ($0.parentMatches ? [$0.pageItem.title] : []) + $0.suggestions.map(\.title)
                }
            }
            for query in ["ollama", "OpenAI", "lm studio", "api key", title] {
                suite.expect(found(query) == [title], "\(n): \"\(query)\" finds \(title) once in \(language) (got \(found(query)))")
            }
        }
        suite.expect(LuskoSettingsStrings.for(.de).captionAIModels != LuskoSettingsStrings.for(.enUS).captionAIModels
                        && LuskoAIModelsStrings.for(.de).pageTitle == "KI-Modelle" && LuskoAIModelsStrings.for(.fr).pageTitle == "AI Models",
                     "\(n): German has its own words; another language gets the English")
    }
}
