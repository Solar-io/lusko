// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The providers section of Filer's settings and First Run: the AI master switch, the provider
// list with its key field (write-only), consent, the pictures opt-in, "Test", "Fetch models" and "Find
// Claude Code". APP-ONLY, not unit tested (the screen was locked): the logic it calls (gate, consent binding,
// key manager, providers) is covered by the `lusko-ai-client` suite.
//
// Every change goes through `LuskoConfigStore.mutate` + an immediate save. A key is never written to
// config.json: it goes to the Keychain through `LuskoAIKeyManager` and the page keeps only a hint.

import AppKit
import SwiftUI

/// Where a providers section reads and writes the AI block: Filer's (`filer.ai`). Organizer's old `organizer.ai` is no longer edited.
enum LuskoAIProvidersStorage { case filer }

@MainActor
final class LuskoAIProvidersModel: ObservableObject {
    @Published private(set) var ai = LuskoAIConfig()
    @Published private(set) var unreadable: String?
    @Published var note: String?
    @Published var testResults: [String: String] = [:]
    @Published var fetchedModels: [String: [String]] = [:]
    /// Whether Strike's model, the built-in on-device choice, can answer now. Re-read each time the section loads or reloads.
    @Published private(set) var strikeAvailability = LuskoAIStrikeAvailability.ready
    private let strikeStatus: @MainActor () -> LuskoAIStrikeAvailability

    private let store = LuskoConfigStore.shared
    let keys = LuskoAIKeyManager(store: LuskoKeychainAIKeyStore(service: LuskoAIKeychainSpec.service(developerBuild: AppInfo.isDeveloperBuild)))

    let storage: LuskoAIProvidersStorage

    init(storage: LuskoAIProvidersStorage = .filer, strikeStatus: @escaping @MainActor () -> LuskoAIStrikeAvailability = { LuskoWriterService.shared.strikeAvailability }) {
        self.storage = storage
        self.strikeStatus = strikeStatus
        reload()
        NotificationCenter.default.addObserver(forName: LuskoConfigService.didChangeExternally, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    func reload() {
        strikeAvailability = strikeStatus()
        switch store.document.filerEntry {
        case .invalid(_, let why)?: unreadable = why
        default: ai = store.document.sharedAI; unreadable = nil
        }
    }

    func commit(_ change: (inout LuskoAIConfig) -> Void) {
        guard unreadable == nil else { return }
        // From the carried-over list, so an edit before Filer has started keeps Organizer's providers.
        var filer = store.document.filerWithLegacyProviders ?? FilerConfig()
        change(&filer.ai)
        store.mutate { $0.filerEntry = .config(filer) }
        switch store.saveNow() {
        case .failed(let why): note = "Could not save config.json: \(why)"
        case .conflict: note = "config.json changed on disk; reload before editing."
        default: note = nil
        }
        reload()
        FilerService.shared.configChanged()
    }

    func update(_ id: String, _ change: (inout LuskoAIProviderConfig) -> Void) {
        commit { ai in
            guard let i = ai.providers.firstIndex(where: { $0.id == id }) else { return }
            change(&ai.providers[i])
        }
    }

    func add(_ preset: LuskoAIProviderPreset) {
        commit { ai in
            let made = preset.makeConfig(takenIDs: Set(ai.providers.map(\.id)))
            ai.providers.append(made)
            if ai.textProvider == nil { ai.textProvider = made.id }
            if ai.visionProvider == nil, made.models["vision"] != nil { ai.visionProvider = made.id }
        }
    }

    func remove(_ id: String) {
        try? keys.save("", providerID: id)
        commit { ai in
            ai.providers.removeAll { $0.id == id }
            if ai.textProvider == id { ai.textProvider = nil }
            if ai.visionProvider == id { ai.visionProvider = nil }
        }
    }

    func saveKey(_ key: String, for id: String) {
        do { try keys.save(key, providerID: id); note = nil } catch { note = "Could not save the key in the Keychain (error \((error as? LuskoKeychainError)?.status ?? 0))." }
        objectWillChange.send()
        // Filer resolved its provider when the config last changed; a key lives in the Keychain, not the config, so tell it.
        FilerService.shared.configChanged()
    }

    private func gate() -> LuskoAIGate { LuskoAIGate(keys: keys.store, strikeEngine: LuskoWriterStrikeBridge.shared) }

    func test(_ provider: LuskoAIProviderConfig) {
        testResults[provider.id] = LuskoAIStrings.testing
        let diagnostics = gate().diagnosticProvider(provider)
        Task {
            let result = await diagnostics.test()
            switch result {
            case .success(let text): testResults[provider.id] = "OK: " + text
            case .failure(let error): testResults[provider.id] = LuskoAIStrings.message(for: error)
            }
        }
    }

    func fetchModels(_ provider: LuskoAIProviderConfig) {
        let diagnostics = gate().diagnosticProvider(provider)
        Task {
            do { fetchedModels[provider.id] = try await diagnostics.listModels() }
            catch let error as LuskoAIError { testResults[provider.id] = LuskoAIStrings.message(for: error) }
            catch { testResults[provider.id] = error.localizedDescription }
        }
    }

    /// "Find Claude Code": look in the usual places, or ask. Location is resolved only when this is clicked.
    func findClaude(_ provider: LuskoAIProviderConfig) {
        var path = LuskoClaudeLocator.locate(userPath: provider.claudePath)
        if path == nil {
            let panel = NSOpenPanel()
            panel.message = "Choose the claude program"
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = false
            panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory() + "/.local/bin")
            if panel.runModal() == .OK { path = panel.url?.path }
        }
        guard let path else { testResults[provider.id] = LuskoAIStrings.claudeNotFound; return }
        update(provider.id) { $0.setClaudePath(path) }
        let env = LuskoClaudeCLI.environment(from: ProcessInfo.processInfo.environment, home: NSHomeDirectory())
        Task {
            switch await LuskoClaudeCLI.probe(path: path, environment: env) {
            case .success(let info):
                if let missing = info.missingFlags.first { testResults[provider.id] = LuskoAIStrings.claudeTooOld(version: info.version, missing: missing) }
                else { testResults[provider.id] = "Found Claude Code \(info.version) at \(path)" }
            case .failure(let error): testResults[provider.id] = LuskoAIStrings.message(for: error)
            }
        }
    }
}

struct LuskoAIProvidersSection: View {
    /// The Clipboard Organizer embeds the list of providers (WPQ-CLIPBOARD §8.1) and nothing that is Filer's own: the switch, the two provider choices, the
    /// agreement to send files and the pictures opt-in stay out, because the page around it has its own switch and its own agreement.
    /// The list is the one Filer uses (`filer.ai.providers`): the app keeps a single list of providers.
    private let listOnly: Bool
    /// A provider added, edited or removed: the page around it reads the list again.
    private let onChange: (() -> Void)?
    @StateObject private var model: LuskoAIProvidersModel
    @State private var keyDrafts: [String: String] = [:]
    @State private var consenting: String?

    init(storage: LuskoAIProvidersStorage = .filer, listOnly: Bool = false, onChange: (() -> Void)? = nil) {
        self.listOnly = listOnly
        self.onChange = onChange
        _model = StateObject(wrappedValue: LuskoAIProvidersModel(storage: storage))
    }

    var body: some View {
        Section(listOnly ? "Providers" : "AI") {
            if model.unreadable != nil {
                Label("The filer section of config.json cannot be read, so Filer is held until it is fixed.", systemImage: "xmark.octagon.fill").foregroundStyle(.red)
            } else {
                let ai = model.ai
                if !listOnly {
                    Toggle("Use AI", isOn: Binding(get: { ai.enabled }, set: { value in model.commit { $0.enabled = value } }))
                        .accessibilityLabel("Use AI")
                    Text(ai.enabled ? "AI is on. Files go only to a provider you have agreed to." : FilerStrings.aiOff)
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !listOnly, ai.providers.count > 0 {
                    Picker("Text provider", selection: Binding(get: { ai.textProvider ?? "" }, set: { value in model.commit { $0.textProvider = value.isEmpty ? nil : value } })) {
                        Text("None").tag("")
                        ForEach(ai.providers) { Text($0.title).tag($0.id) }
                    }
                    // Strike's model is offered for pictures only while the model chosen in Strike can read them (asked each time this is drawn).
                    let strikeSees = LuskoWriterStrikeBridge.shared.chosenModelReadsPictures
                    Picker("Picture provider", selection: Binding(get: { ai.visionProvider ?? "" }, set: { value in model.commit { $0.visionProvider = value.isEmpty ? nil : value } })) {
                        Text("None").tag("")
                        ForEach(ai.providers.filter { $0.kind != .strike || strikeSees || $0.id == ai.visionProvider }) { Text($0.title).tag($0.id) }
                    }
                }
                ForEach(ai.providers) { provider in providerRow(provider) }
                Menu("Add provider") {
                    ForEach(LuskoAIProviderPreset.offered(existing: ai.providers), id: \.self) { preset in Button(preset.title) { model.add(preset) } }
                }
                if let note = model.note { Text(note).font(.caption).foregroundStyle(.orange) }
            }
        }
        .onChange(of: model.ai) { _, _ in onChange?() }
    }

    /// Strike's model has nothing to set: no address, key, model name or agreement. It says whether it can answer, and why not.
    @ViewBuilder
    private func strikeRows() -> some View {
        Text(FilerStrings.strikeNote(readsPictures: LuskoWriterStrikeBridge.shared.chosenModelReadsPictures)).font(.caption).foregroundStyle(.secondary)
        if !model.strikeAvailability.isReady {
            Label(model.strikeAvailability.message, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
        }
    }

    @ViewBuilder
    private func providerRow(_ provider: LuskoAIProviderConfig) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(provider.title).font(.headline)
                Text(provider.isLocal ? "this Mac" : "cloud").font(.caption2).padding(.horizontal, 6).padding(.vertical, 1)
                    .background(provider.isLocal ? Color.green.opacity(0.2) : Color.orange.opacity(0.2), in: Capsule())
                Spacer()
                Button("Remove", role: .destructive) { model.remove(provider.id) }.buttonStyle(.borderless)
            }
            if provider.kind == .strike {
                strikeRows()
            } else if provider.kind == .claudeCLI {
                HStack {
                    Text(provider.claudePath ?? "Not located yet").font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Find Claude Code") { model.findClaude(provider) }
                }
            } else {
                // Each field sits in a LabeledContent so its title stays a label: a Lusko card form
                // (`.formStyle(.mixer)`) draws a bare TextField's title only as a placeholder.
                LabeledContent("Address") {
                    TextField("Address", text: Binding(get: { provider.baseURL ?? "" }, set: { value in model.update(provider.id) { $0.setBaseURL(value.isEmpty ? nil : value) } }),
                              prompt: Text(LuskoAIEndpoints.defaultBaseURL(for: provider.kind) ?? "https://…"))
                        .labelsHidden()
                        .accessibilityLabel("Address")
                }
            }
            if provider.kind != .strike { HStack {
                LabeledContent("Text model") {
                    TextField("Text model", text: Binding(get: { provider.models["text"] ?? "" }, set: { value in model.update(provider.id) { $0.models["text"] = value.isEmpty ? nil : value } }))
                        .labelsHidden()
                        .accessibilityLabel("Text model")
                }
                LabeledContent("Picture model") {
                    TextField("Picture model", text: Binding(get: { provider.models["vision"] ?? "" }, set: { value in model.update(provider.id) { $0.models["vision"] = value.isEmpty ? nil : value } }))
                        .labelsHidden()
                        .accessibilityLabel("Picture model")
                }
                if let found = model.fetchedModels[provider.id], !found.isEmpty {
                    Menu("Models") { ForEach(found, id: \.self) { name in Button(name) { model.update(provider.id) { $0.models["text"] = name } } } }
                } else {
                    Button("Fetch models") { model.fetchModels(provider) }
                }
            } }
            if provider.kind != .claudeCLI, provider.kind != .strike {
                HStack {
                    LabeledContent(provider.isLocal ? "API key (optional)" : "API key") {
                        SecureField(provider.isLocal ? "API key (optional)" : "API key", text: Binding(get: { keyDrafts[provider.id] ?? "" }, set: { keyDrafts[provider.id] = $0 }))
                            .labelsHidden()
                            .accessibilityLabel("API key")
                    }
                    Button("Save key") { model.saveKey(keyDrafts[provider.id] ?? "", for: provider.id); keyDrafts[provider.id] = "" }
                        .disabled((keyDrafts[provider.id] ?? "").isEmpty)
                }
                if let hint = model.keys.hint(providerID: provider.id) { Text(hint).font(.caption).foregroundStyle(.secondary) }
            }
            if !listOnly, !provider.isLocal {
                if provider.hasValidConsent {
                    HStack {
                        Label("You agreed to send files to \(provider.endpointKey.split(separator: "|").last.map(String.init) ?? provider.title)", systemImage: "checkmark.shield")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Revoke") { model.update(provider.id) { $0.revokeConsent() } }
                    }
                    Toggle("Send pictures too", isOn: Binding(get: { provider.sendImages }, set: { value in model.update(provider.id) { $0.sendImages = value } }))
                } else {
                    Button("Agree to send files…") { consenting = provider.id }
                        .confirmationDialog(LuskoAIStrings.consentTitle, isPresented: Binding(get: { consenting == provider.id }, set: { if !$0 { consenting = nil } })) {
                            Button("Agree") { model.update(provider.id) { $0.recordConsent() }; consenting = nil }
                            Button("Cancel", role: .cancel) { consenting = nil }
                        } message: {
                            Text(provider.kind == .claudeCLI ? LuskoAIStrings.claudeConsentBody
                                 : LuskoAIStrings.consentBody(provider: provider.title, destination: provider.endpointKey.split(separator: "|").last.map(String.init) ?? ""))
                        }
                }
            }
            HStack {
                Button("Test") { model.test(provider) }
                if let result = model.testResults[provider.id] { Text(result).font(.caption).foregroundStyle(.secondary).lineLimit(3) }
            }
        }
        .padding(.vertical, 4)
    }
}
