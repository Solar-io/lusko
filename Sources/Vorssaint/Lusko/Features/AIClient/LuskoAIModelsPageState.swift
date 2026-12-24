// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What Lusko settings › AI Models shows (docs/lusko/PLAN-CENTRAL-AI-MODELS.md §3.3, Track B), worked out from the central section alone. PURE,
// TEST-LINKED (`--test-suite=lusko-ai-models`). The page (Surface/LuskoAIModelsPage.swift) only draws this and writes through
// `LuskoAICentralStore.commit` and the section's mutators.
//
// Agreement states are read from `LuskoAICentral.gateConfig`, the exact input the AI gate reads, so the page can never say "agreed" where the
// gate would block, or the reverse.

import Foundation

/// One choice in a model picker. A tool's row stores nil for "follow the default" and "" for "no model, on purpose" (Track A's contract).
enum LuskoAIModelPick: Hashable, Sendable {
    case followDefault
    case none
    case model(String)

    /// A tool row's stored value as a choice.
    init(row stored: String?) {
        switch stored {
        case nil: self = .followDefault
        case LuskoAICentralConfig.noModel?: self = .none
        case let id?: self = .model(id)
        }
    }

    /// A default's stored value as a choice. A default has no "follow the default", so nil and "" are both none.
    init(default stored: String?) {
        if let stored, stored != LuskoAICentralConfig.noModel { self = .model(stored) } else { self = .none }
    }

    /// What a tool row stores for this choice.
    var rowValue: String? {
        switch self {
        case .followDefault: return nil
        case .none: return LuskoAICentralConfig.noModel
        case .model(let id): return id
        }
    }

    /// What a default stores for this choice.
    var defaultValue: String? {
        if case .model(let id) = self { return id }
        return nil
    }
}

struct LuskoAIModelOption: Identifiable, Equatable, Sendable {
    let pick: LuskoAIModelPick
    let title: String
    var id: LuskoAIModelPick { pick }
}

enum LuskoAIAgreementState: Equatable, Sendable {
    /// This tool agreed to send to this destination, and the destination has not moved since.
    case agreed
    /// No agreement yet.
    case needed
    /// This tool agreed once, and the address has changed since, so the gate treats it as no agreement.
    case voided
}

/// One remote model a tool is set to use, and where its agreement stands.
struct LuskoAIAgreementLine: Equatable, Sendable, Identifiable {
    let providerID: String
    let providerTitle: String
    /// Where its data goes: a host, or "Anthropic, through Claude Code".
    let destination: String
    let isClaudeCode: Bool
    let state: LuskoAIAgreementState
    /// Filer's picture model is this one, so the "Send pictures too" switch belongs to this line.
    let carriesPictures: Bool
    /// The agreement includes pictures (Filer only).
    let sendsPictures: Bool
    var id: String { providerID }
}

enum LuskoAIToolIssue: Hashable, Sendable {
    /// The row or the default names a model that is not in the list.
    case missingModel(String)
    /// Set to a remote model this tool has not agreed to (or whose address moved since).
    case needsAgreement(destination: String)
    /// Set to the on-device model, which cannot answer now.
    case onDeviceUnavailable(LuskoAIStrikeAvailability)
}

/// One row of the Used-by table.
struct LuskoAIToolRowState: Equatable, Sendable, Identifiable {
    let tool: LuskoAITool
    let text: LuskoAIModelPick
    /// Filer only.
    let pictures: LuskoAIModelPick?
    let textOptions: [LuskoAIModelOption]
    let pictureOptions: [LuskoAIModelOption]
    let agreements: [LuskoAIAgreementLine]
    let issues: [LuskoAIToolIssue]
    var id: LuskoAITool { tool }
}

enum LuskoAIModelsPageState {
    /// The page's route under the gear (`.mixer(pageID)`). No leading `_` although it exists only in the nav: the tool pages' "Change model"
    /// button (Filer, Clipboard Organizer) opens `.mixer("aiModels")`, and `LuskoNavRoute.view(pageID:)` answers it before the registry.
    static let pageID = "aiModels"

    /// The Additional applications feature each tool is installed as. The Used-by table lists a tool only while it is installed.
    static func featureID(for tool: LuskoAITool) -> String {
        switch tool {
        case .filer: return "folderRules"
        case .clipboardOrganizer: return "clipboardOrganizer"
        case .dictation: return "dictation"
        case .strike: return "writer"
        case .askAI: return "askAI"
        case .meetingNotes: return "meetingNotes"
        }
    }

    /// Where a provider sends data, for a person: the host (and a port that is not the scheme's usual one), or Claude Code's destination.
    static func destination(of provider: LuskoAIProviderConfig, words: LuskoAIModelsStrings) -> String {
        if provider.kind == .claudeCLI { return words.claudeDestination }
        let key = provider.endpointKey
        guard let place = key.split(separator: "|", maxSplits: 1).last.map(String.init),
              let url = URL(string: place), let host = url.host else { return provider.title }
        let usual = (url.scheme == "http" && url.port == 80) || (url.scheme == "https" && url.port == 443) || url.port == nil
        return usual ? host : "\(host):\(url.port ?? 0)"
    }

    /// Where a provider runs, for its tag.
    enum Place: Equatable, Sendable { case thisMac, privateNetwork, cloud }

    /// Where a model runs, read from its host alone: an address the gate refuses (say http:// to another computer) still names where it
    /// points, so it is not called "Cloud" by mistake. nil when no host can be read from the address, and the page shows no tag.
    static func place(of provider: LuskoAIProviderConfig) -> Place? {
        switch provider.kind {
        case .strike: return .thisMac
        case .claudeCLI: return .cloud
        case .openAICompatible, .anthropic, .gemini:
            let address = (provider.baseURL?.isEmpty == false ? provider.baseURL : nil) ?? LuskoAIEndpoints.defaultBaseURL(for: provider.kind)
            guard let address, let host = LuskoAIEndpoints.normalizedHost(address) else { return nil }
            if LuskoAIEndpoints.isLoopbackHost(host) { return .thisMac }
            if LuskoAIEndpoints.isPrivateNetworkHost(host) { return .privateNetwork }
            return .cloud
        }
    }

    /// The name of a model id: the on-device model, a stored provider's title, or the id itself marked as missing.
    static func title(of id: String, central: LuskoAICentralConfig, words: LuskoAIModelsStrings) -> String {
        if id == LuskoAICentralConfig.builtInID { return words.onDeviceName }
        if let provider = central.provider(id: id) { return provider.title }
        return words.format(words.missingFormat, id)
    }

    private static func title(of pick: LuskoAIModelPick, central: LuskoAICentralConfig, words: LuskoAIModelsStrings) -> String {
        switch pick {
        case .none, .followDefault: return words.none
        case .model(let id): return title(of: id, central: central, words: words)
        }
    }

    /// None, the on-device model (when offered), then every stored model. A current choice that is missing from the list is kept as an option,
    /// so the picker still shows what is set and the person can move off it.
    private static func modelOptions(central: LuskoAICentralConfig, words: LuskoAIModelsStrings, offerOnDevice: Bool,
                                     current: LuskoAIModelPick) -> [LuskoAIModelOption] {
        var options = [LuskoAIModelOption(pick: .none, title: words.none)]
        if offerOnDevice || current == .model(LuskoAICentralConfig.builtInID) {
            options.append(LuskoAIModelOption(pick: .model(LuskoAICentralConfig.builtInID), title: words.onDeviceName))
        }
        options += central.providers.map { LuskoAIModelOption(pick: .model($0.id), title: $0.config.title) }
        if case .model(let id) = current, !options.contains(where: { $0.pick == current }) {
            options.append(LuskoAIModelOption(pick: .model(id), title: words.format(words.missingFormat, id)))
        }
        return options
    }

    /// The default text model's choices. The on-device model can always write text.
    static func defaultTextOptions(central: LuskoAICentralConfig, words: LuskoAIModelsStrings) -> [LuskoAIModelOption] {
        modelOptions(central: central, words: words, offerOnDevice: true, current: LuskoAIModelPick(default: central.defaults.text))
    }

    /// The default picture model's choices. The on-device model is offered only while the chosen on-device model reads pictures (as before).
    static func defaultPictureOptions(central: LuskoAICentralConfig, words: LuskoAIModelsStrings, onDeviceReadsPictures: Bool) -> [LuskoAIModelOption] {
        modelOptions(central: central, words: words, offerOnDevice: onDeviceReadsPictures, current: LuskoAIModelPick(default: central.defaults.pictures))
    }

    /// One Used-by row. `onDevice` is whether the on-device model can answer now; `onDeviceReadsPictures` whether the chosen one reads pictures.
    static func toolRow(_ tool: LuskoAITool, central: LuskoAICentralConfig, words: LuskoAIModelsStrings,
                        onDevice: LuskoAIStrikeAvailability, onDeviceReadsPictures: Bool) -> LuskoAIToolRowState {
        let row = central.tools[tool]
        let text = LuskoAIModelPick(row: row?.text)
        let pictures: LuskoAIModelPick? = tool == .filer ? LuskoAIModelPick(row: row?.pictures) : nil

        let defaultText = LuskoAICentral.defaultText(for: tool, central: central)
        let defaultTextTitle = title(of: LuskoAIModelPick(default: defaultText), central: central, words: words)
        var textOptions = [LuskoAIModelOption(pick: .followDefault, title: words.format(words.defaultFormat, defaultTextTitle))]
        textOptions += modelOptions(central: central, words: words, offerOnDevice: true, current: text)
        // Strike's checks run on every sentence: a model that starts a process per call (Claude Code) cannot answer in time, so it is not offered.
        if tool == .strike {
            let unsupported = Set(central.providers.filter { $0.config.kind == .claudeCLI }.map(\.id))
            textOptions.removeAll { option in
                if case .model(let id) = option.pick { return unsupported.contains(id) && text != option.pick }
                return false
            }
        }

        var pictureOptions: [LuskoAIModelOption] = []
        if let pictures {
            let defaultPicturesTitle = title(of: LuskoAIModelPick(default: central.defaults.pictures), central: central, words: words)
            pictureOptions = [LuskoAIModelOption(pick: .followDefault, title: words.format(words.defaultFormat, defaultPicturesTitle))]
            pictureOptions += modelOptions(central: central, words: words, offerOnDevice: onDeviceReadsPictures, current: pictures)
        }

        // What the gate will use, with this tool's agreements on each provider.
        let gate = LuskoAICentral.gateConfig(tool: tool, toolEnabled: true, central: central)
        let used = [gate.textProvider, gate.visionProvider].compactMap { $0 }.filter { !$0.isEmpty }
        var issues: [LuskoAIToolIssue] = []
        var agreements: [LuskoAIAgreementLine] = []
        for id in used where !central.resolves(id) {
            if !issues.contains(.missingModel(id)) { issues.append(.missingModel(id)) }
        }
        var seen = Set<String>()
        for id in used where seen.insert(id).inserted {
            // Strike asks for its agreement even for a model on this Mac (`hasStrikeAgreement`); every other tool exempts a local one.
            guard let provider = gate.providers.first(where: { $0.id == id }),
                  tool == .strike ? provider.kind != .strike : !provider.isLocal else { continue }
            let consented = row?.consents.contains { $0.provider == id } ?? false
            let agreed = tool == .strike ? provider.hasStrikeAgreement : provider.hasValidConsent
            let state: LuskoAIAgreementState = agreed ? .agreed : (consented ? .voided : .needed)
            let line = LuskoAIAgreementLine(
                providerID: id, providerTitle: provider.title, destination: destination(of: provider, words: words),
                isClaudeCode: provider.kind == .claudeCLI, state: state,
                carriesPictures: tool == .filer && gate.visionProvider == id,
                sendsPictures: tool == .filer && state == .agreed && provider.sendImages)
            agreements.append(line)
            if state != .agreed { issues.append(.needsAgreement(destination: line.destination)) }
        }
        if used.contains(LuskoAICentralConfig.builtInID), !onDevice.isReady {
            // Strike's own typing works on rules alone while its switch is off, so only a missing model is news on its row.
            if tool != .strike || onDevice == .notDownloaded || onDevice == .noHelper { issues.append(.onDeviceUnavailable(onDevice)) }
        }
        return LuskoAIToolRowState(tool: tool, text: text, pictures: pictures, textOptions: textOptions, pictureOptions: pictureOptions,
                                   agreements: agreements, issues: issues)
    }

    /// The Used-by rows, for installed tools only, in the table's order.
    static func toolRows(central: LuskoAICentralConfig, words: LuskoAIModelsStrings, installed: (LuskoAITool) -> Bool,
                         onDevice: LuskoAIStrikeAvailability, onDeviceReadsPictures: Bool) -> [LuskoAIToolRowState] {
        LuskoAITool.allCases.filter(installed).map {
            toolRow($0, central: central, words: words, onDevice: onDevice, onDeviceReadsPictures: onDeviceReadsPictures)
        }
    }

    /// What needs the person, for the line at the top: issues of tools whose own AI switch is on. A tool that is off sends nothing, so its
    /// missing agreement is not news.
    static func attention(rows: [LuskoAIToolRowState], toolOn: (LuskoAITool) -> Bool) -> [(tool: LuskoAITool, issue: LuskoAIToolIssue)] {
        rows.filter { toolOn($0.tool) }.flatMap { row in row.issues.map { (tool: row.tool, issue: $0) } }
    }

    /// The sentence for one issue.
    static func sentence(for issue: LuskoAIToolIssue, toolName: String, words: LuskoAIModelsStrings) -> String {
        switch issue {
        case .missingModel(let id): return words.format(words.issueMissingFormat, toolName, id)
        case .needsAgreement(let destination): return words.format(words.issueAgreementFormat, toolName, destination)
        case .onDeviceUnavailable(let state): return words.format(words.issueOnDeviceFormat, toolName, words.availability(state))
        }
    }

    /// The line at the top: all set, or how many tools need the person.
    static func headline(attentionTools: Int, words: LuskoAIModelsStrings) -> String {
        switch attentionTools {
        case 0: return words.allSet
        case 1: return words.needsYouOne
        default: return words.format(words.needsYouFormat, attentionTools)
        }
    }

    /// The id a new preset gets: unique among stored models, and never the built-in on-device id.
    static func takenIDs(_ central: LuskoAICentralConfig) -> Set<String> {
        Set(central.providers.map(\.id)).union([LuskoAICentralConfig.builtInID])
    }

    /// The presets "Add model" offers, grouped as the menu shows them. The on-device model is built in, so it is never offered.
    static let thisMacPresets: [LuskoAIProviderPreset] = [.ollama, .lmStudio, .vllm]
    static let anyServerPresets: [LuskoAIProviderPreset] = [.custom]
    static let cloudPresets: [LuskoAIProviderPreset] = [.openAI, .openRouter, .anthropic, .gemini, .claudeCode]

    static func presetTitle(_ preset: LuskoAIProviderPreset, words: LuskoAIModelsStrings) -> String {
        switch preset {
        case .ollama: return words.format(words.presetThisMacFormat, "Ollama")
        case .lmStudio: return words.format(words.presetThisMacFormat, "LM Studio")
        case .vllm: return words.format(words.presetThisMacFormat, "vLLM")
        case .custom: return words.presetCompatible
        case .claudeCode: return words.presetClaude
        default: return preset.title
        }
    }

    /// Applies a removal the way the page does: the model and every agreement to it go, and a default or a tool row that named it falls back
    /// (a default to none, a row to the default). Nothing can be sent anywhere new by this: a remote default still needs each tool's agreement.
    static func remove(_ id: String, from central: inout LuskoAICentralConfig) {
        central.removeProvider(id: id)
        let text = central.defaults.text == id ? nil : central.defaults.text
        let pictures = central.defaults.pictures == id ? nil : central.defaults.pictures
        if text != central.defaults.text || pictures != central.defaults.pictures { central.setDefaults(text: text, pictures: pictures) }
        for tool in LuskoAITool.allCases {
            guard let row = central.tools[tool], row.text == id || row.pictures == id else { continue }
            central.setSelection(tool: tool, text: row.text == id ? nil : row.text, pictures: row.pictures == id ? nil : row.pictures)
        }
    }

    /// Applies an added preset the way the page does: stored with a unique id; it becomes the default text model when there is none, and the
    /// default picture model when there is none and it names a picture model. Returns the new id.
    @discardableResult
    static func add(_ preset: LuskoAIProviderPreset, to central: inout LuskoAICentralConfig) -> String? {
        guard preset != .strike else { return nil }
        let made = preset.makeConfig(takenIDs: takenIDs(central))
        central.setProvider(made)
        let text = central.defaults.text ?? made.id
        let pictures = central.defaults.pictures ?? (made.models["vision"] != nil ? made.id : nil)
        if text != central.defaults.text || pictures != central.defaults.pictures { central.setDefaults(text: text, pictures: pictures) }
        return made.id
    }
}
