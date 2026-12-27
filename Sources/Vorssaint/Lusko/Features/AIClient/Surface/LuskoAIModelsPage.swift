// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Lusko settings › AI Models (docs/lusko/PLAN-CENTRAL-AI-MODELS.md §3.3, Track B). One page, edited in place: no sheet, no second window,
// and the only modal is the consent confirmation (solar.io, 2026-12-20). APP-ONLY: what it shows is worked out in `LuskoAIModelsPageState`
// (`--test-suite=lusko-ai-models`), and every write goes through `LuskoAICentralStore.commit` and the section's mutators, which hold the
// consent rules. A key is never written to config.json: it goes to the Keychain (`LuskoAIKeyManager`) and the page keeps only a hint.
//
// Top to bottom: a line that says whether anything needs the person; Used by (each installed tool's model and its own agreement), because
// that is what a tool page's "Change in Lusko settings" lands on; the defaults those rows follow; the models list; the on-device model.
//
// A tool page opens it at its row with `LuskoAIModelsRoute.open(tool:)`.

import AppKit
import SwiftUI

// MARK: - Route

/// Opens AI Models, optionally with one tool's Used-by row in view. The target of each tool page's "Change in Lusko settings".
enum LuskoAIModelsRoute {
    static var pageID: String { LuskoNavRoute.aiModelsPageID }
    static var destination: FeatureSettingsDestination { FeatureSettingsDestination(.mixer(LuskoNavRoute.aiModelsPageID)) }

    @MainActor
    static func open(tool: LuskoAITool? = nil) {
        LuskoAIModelsFocus.shared.request(tool)
        SettingsRouter.shared.request(destination)
        (NSApp.delegate as? AppDelegate)?.openSettingsWindow()
    }
}

/// The row a route asked to show. The page scrolls to it once and clears it.
@MainActor
final class LuskoAIModelsFocus: ObservableObject {
    static let shared = LuskoAIModelsFocus()
    @Published private(set) var tool: LuskoAITool?
    @Published private(set) var revision = 0

    func request(_ tool: LuskoAITool?) {
        self.tool = tool
        revision += 1
    }

    func consume() { tool = nil }
}

// MARK: - Model

@MainActor
final class LuskoAIModelsModel: ObservableObject {
    /// Posted after every change this page makes, so a tool that resolves its model can resolve it again.
    static let didChange = Notification.Name("cloud.noet.lusko.ai-models-changed")

    struct TestResult: Equatable {
        let text: String
        let ok: Bool
    }

    /// nil while the `ai` section cannot be read (every AI tool is held).
    @Published private(set) var central: LuskoAICentralConfig?
    @Published private(set) var unreadableReason: String?
    @Published var note: String?
    /// A note about one model (its key was cleared, kept or could not be saved), shown in that model's editor where the change was made,
    /// not at the top of the page.
    @Published var modelNotes: [String: String] = [:]
    @Published var results: [String: TestResult] = [:]
    @Published var fetched: [String: [String]] = [:]
    @Published private(set) var onDevice = LuskoAIStrikeAvailability.ready
    @Published private(set) var onDeviceReadsPictures = false
    /// Bumped when a key is saved or removed: the hints are read from the Keychain, not from published state.
    @Published private(set) var keyRevision = 0
    /// The model just added, so the page can bring it into view.
    @Published var justAdded: String?

    let keys = LuskoAIKeyManager(store: LuskoKeychainAIKeyStore(service: LuskoAIKeychainSpec.service(developerBuild: AppInfo.isDeveloperBuild)))
    private let store: LuskoConfigStore
    private var observer: NSObjectProtocol?

    init(store: LuskoConfigStore = .shared) {
        self.store = store
        reload()
        observer = NotificationCenter.default.addObserver(forName: LuskoConfigService.didChangeExternally, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    private var words: LuskoAIModelsStrings { .current }

    func reload() {
        central = store.effectiveCentralAI
        if case .invalid(_, let reason)? = store.document.aiEntry { unreadableReason = reason } else { unreadableReason = nil }
        onDevice = LuskoWriterService.shared.strikeAvailability
        onDeviceReadsPictures = LuskoWriterStrikeBridge.shared.chosenModelReadsPictures
    }

    // MARK: Reading

    func isInstalled(_ tool: LuskoAITool) -> Bool {
        AppFeature(rawValue: LuskoAIModelsPageState.featureID(for: tool))?.isAvailable ?? false
    }

    /// The tool's own AI switch. Strike has none: it is on while it is installed (its own typing switch is on its page).
    func isOn(_ tool: LuskoAITool) -> Bool {
        switch tool {
        case .filer: return store.document.filer?.ai.enabled ?? false
        case .clipboardOrganizer: return store.document.clipboardOrganizer?.ai.enabled ?? false
        case .dictation: return UserDefaults.standard.bool(forKey: LuskoDictationDefaults.cleanupKey)
        case .strike: return true
        case .askAI, .meetingNotes: return true
        }
    }

    func toolName(_ tool: LuskoAITool) -> String {
        LuskoNavCatalog.item(forID: LuskoAIModelsPageState.featureID(for: tool))?.title ?? tool.rawValue
    }

    func rows(_ central: LuskoAICentralConfig) -> [LuskoAIToolRowState] {
        LuskoAIModelsPageState.toolRows(central: central, words: words, installed: isInstalled,
                                        onDevice: onDevice, onDeviceReadsPictures: onDeviceReadsPictures)
    }

    func keyHint(_ provider: LuskoAIProviderConfig) -> String? {
        _ = keyRevision
        guard let key = (try? keys.store.read(providerID: provider.id)) ?? nil, !key.isEmpty else { return nil }
        return words.format(words.keySavedFormat, String(key.suffix(4)))
    }

    /// Set when the saved key was saved for another address than the one configured now: Lusko holds it back until the key is entered again.
    func keyHeldNote(_ provider: LuskoAIProviderConfig) -> String? {
        _ = keyRevision
        guard LuskoAIKeyBinding.isHeld(provider, keys: keys.store) else { return nil }
        return words.format(words.keyHeldFormat, provider.title)
    }

    // MARK: Writing (only through the central store's commit and the section's mutators)

    /// The page's one write path. Every edit (add, update, remove, defaults, a tool's choice, agreement) goes through the fail-closed
    /// commit, which deletes the Keychain key of a model that was removed or moved to another address BEFORE it keeps the change, and
    /// changes nothing when a delete fails. Returns whether the change was kept; the reason it was not is in `note`.
    @discardableResult
    private func commit(_ body: (inout LuskoAICentralConfig) -> Void) -> Bool {
        guard unreadableReason == nil else { return false }
        let titles = Dictionary((central?.providers ?? []).map { ($0.id, $0.config.title) }, uniquingKeysWith: { first, _ in first })
        let kept: Bool
        switch LuskoAICentralStore.commit(store, keys: keys.store, body) {
        case .committed:
            kept = true
            switch store.saveNow() {
            case .failed(let why): note = words.format(words.saveFailedFormat, why)
            case .conflict: note = words.saveConflict; store.reload()
            case .blocked: note = words.saveBlocked
            case .written, .unchanged: note = nil
            }
        case .heldInvalidSection: kept = false; note = words.unreadable
        case .refusedUnreadableSetup: kept = false; note = words.refusedNote
        case .keyNotCleared(let id): kept = false; modelNotes[id] = words.format(words.keyNotClearedFormat, titles[id] ?? id)
        }
        // A kept change may have deleted keys, so the hints are read again.
        if kept { keyRevision += 1 }
        reload()
        announce()
        return kept
    }

    private func announce() {
        NotificationCenter.default.post(name: Self.didChange, object: nil)
        // The tools resolve their model when told; a key lives in the Keychain, not in the file, so a key change needs this too.
        if isInstalled(.filer) { FilerService.shared.configChanged() }
        if isInstalled(.clipboardOrganizer) { LuskoClipService.shared.aiSettingsChanged() }
    }

    func add(_ preset: LuskoAIProviderPreset) {
        var added: String?
        commit { added = LuskoAIModelsPageState.add(preset, to: &$0) }
        justAdded = added
    }

    /// Edits a stored model. A change of address, kind or Claude Code location drops every tool's agreement for it (`setProvider`) and,
    /// in `commit`, its saved key: a key belongs to the address it was entered for.
    func update(_ id: String, _ change: (inout LuskoAIProviderConfig) -> Void) {
        guard var provider = central?.provider(id: id) else { return }
        let before = provider
        change(&provider)
        guard provider != before else { return }
        let hadKey = keys.hasKey(providerID: id)
        guard commit({ $0.setProvider(provider) }) else { return }
        results[id] = nil
        modelNotes[id] = hadKey && provider.endpointKey != before.endpointKey ? words.format(words.keyClearedFormat, provider.title) : nil
    }

    /// Removes a model. Its saved key is deleted by `commit` first; if that fails, the model stays and the page says why.
    func remove(_ id: String) {
        guard commit({ LuskoAIModelsPageState.remove(id, from: &$0) }) else { return }
        results[id] = nil
        fetched[id] = nil
        modelNotes[id] = nil
    }

    func setDefaults(text: LuskoAIModelPick, pictures: LuskoAIModelPick) {
        commit { $0.setDefaults(text: text.defaultValue, pictures: pictures.defaultValue) }
    }

    func select(_ tool: LuskoAITool, text: LuskoAIModelPick, pictures: LuskoAIModelPick?) {
        commit { $0.setSelection(tool: tool, text: text.rowValue, pictures: pictures?.rowValue) }
    }

    func agree(_ tool: LuskoAITool, providerID: String, sendPictures: Bool = false) {
        commit { $0.recordConsent(tool: tool, providerID: providerID, sendImages: sendPictures) }
    }

    func revoke(_ tool: LuskoAITool, providerID: String) {
        commit { $0.revokeConsent(tool: tool, providerID: providerID) }
    }

    func saveKey(_ key: String, for id: String) {
        do {
            // The live config, not the page's copy: the address the key is bound to is the one a request will use.
            guard let provider = store.effectiveCentralAI?.provider(id: id) else {
                modelNotes[id] = words.format(words.keyNoModelFormat, central?.provider(id: id)?.title ?? id)
                reload()
                return
            }
            try keys.save(key, for: provider)
            modelNotes[id] = nil
        } catch {
            modelNotes[id] = words.format(words.keyFailedFormat, Int((error as? LuskoKeychainError)?.status ?? 0))
        }
        results[id] = nil
        keyRevision += 1
        announce()
    }

    private func gate() -> LuskoAIGate { LuskoAIGate(keys: keys.store, strikeEngine: LuskoWriterStrikeBridge.shared) }

    func test(_ provider: LuskoAIProviderConfig) {
        results[provider.id] = TestResult(text: words.testing, ok: true)
        let diagnostics = gate().diagnosticProvider(provider)
        let words = words
        Task {
            switch await diagnostics.test() {
            case .success(let text): results[provider.id] = TestResult(text: words.format(words.testOKFormat, text), ok: true)
            case .failure(let error): results[provider.id] = TestResult(text: LuskoAIStrings.message(for: error), ok: false)
            }
        }
    }

    func fetchModels(_ provider: LuskoAIProviderConfig) {
        let diagnostics = gate().diagnosticProvider(provider)
        Task {
            do { fetched[provider.id] = try await diagnostics.listModels() }
            catch let error as LuskoAIError { results[provider.id] = TestResult(text: LuskoAIStrings.message(for: error), ok: false) }
            catch { results[provider.id] = TestResult(text: error.localizedDescription, ok: false) }
        }
    }

    /// "Find Claude Code": the usual places, or the location typed above. Nothing opens a file chooser: a location that cannot be found is
    /// typed into the field in place.
    func findClaude(_ provider: LuskoAIProviderConfig) {
        guard let path = LuskoClaudeLocator.locate(userPath: provider.claudePath) else {
            results[provider.id] = TestResult(text: words.claudeNotFound, ok: false)
            return
        }
        if path != provider.claudePath { update(provider.id) { $0.setClaudePath(path) } }
        let env = LuskoClaudeCLI.environment(from: ProcessInfo.processInfo.environment, home: NSHomeDirectory())
        let words = words
        Task {
            switch await LuskoClaudeCLI.probe(path: path, environment: env) {
            case .success(let info):
                if let missing = info.missingFlags.first {
                    results[provider.id] = TestResult(text: LuskoAIStrings.claudeTooOld(version: info.version, missing: missing), ok: false)
                } else {
                    results[provider.id] = TestResult(text: words.format(words.claudeFoundFormat, info.version), ok: true)
                }
            case .failure(let error): results[provider.id] = TestResult(text: LuskoAIStrings.message(for: error), ok: false)
            }
        }
    }
}

// MARK: - Page

struct LuskoAIModelsPage: View {
    @StateObject private var model = LuskoAIModelsModel()
    @ObservedObject private var focus = LuskoAIModelsFocus.shared
    @ObservedObject private var features = FeatureRuntime.shared
    @ObservedObject private var writer = LuskoWriterService.shared
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(LuskoWriterDefaults.unloadAfterKey) private var unloadAfter = LuskoWriterDefaults.defaultUnloadAfter
    @AppStorage(LuskoWriterDefaults.modelIDKey) private var onDeviceModelID = LuskoWriterModelManifest.defaultID
    @State private var highlighted: LuskoAITool?

    private var words: LuskoAIModelsStrings { .for(l10n.language) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    hero
                    if let central = model.central {
                        let rows = model.rows(central)
                        status(rows: rows, proxy: proxy)
                        usedBy(rows: rows, central: central)
                        defaults(central)
                        models(central, proxy: proxy)
                    } else {
                        unreadable
                    }
                    onDeviceSection
                }
                .padding(.horizontal, 24)
                .padding(.top, 4)
                .padding(.bottom, 28)
                .frame(maxWidth: LuskoTheme.utilityColumnWidth + 48)
                .frame(maxWidth: .infinity)
            }
            .onAppear {
                model.reload()
                scrollToFocus(proxy)
            }
            .onChange(of: focus.revision) { _, _ in scrollToFocus(proxy) }
            .onChange(of: model.justAdded) { _, id in
                guard let id else { return }
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(Self.modelAnchor(id), anchor: .center) }
                model.justAdded = nil
            }
            // A download or a change of the chosen on-device model changes what it can do.
            .onChange(of: writer.modelStates) { _, _ in model.reload() }
            .onChange(of: onDeviceModelID) { _, _ in model.reload() }
            .onChange(of: features.revision) { _, _ in model.reload() }
            .onReceive(Timer.publish(every: 3, on: .main, in: .common).autoconnect()) { _ in writer.refreshEngine() }
        }
    }

    static func toolAnchor(_ tool: LuskoAITool) -> String { "ai-models.tool.\(tool.rawValue)" }
    static func modelAnchor(_ id: String) -> String { "ai-models.model.\(id)" }

    private func scrollToFocus(_ proxy: ScrollViewProxy) {
        guard let tool = focus.tool else { return }
        focus.consume()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(Self.toolAnchor(tool), anchor: .top) }
            highlight(tool)
        }
    }

    private func highlight(_ tool: LuskoAITool) {
        withAnimation(.easeOut(duration: 0.2)) { highlighted = tool }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            withAnimation(.easeOut(duration: 0.4)) { if highlighted == tool { highlighted = nil } }
        }
    }

    // MARK: Top

    private var hero: some View {
        HStack(spacing: 14) {
            LuskoCircledGlyph(symbolName: "cpu", size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(words.pageTitle)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(LuskoTheme.ink)
                Text(words.pageCaption)
                    .font(.system(size: 12.5))
                    .foregroundStyle(LuskoTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 6)
    }

    private func status(rows: [LuskoAIToolRowState], proxy: ScrollViewProxy) -> some View {
        let issues = LuskoAIModelsPageState.attention(rows: rows, toolOn: model.isOn)
        let tools = Set(issues.map(\.tool)).count
        // With no model anywhere there is nothing any tool "may use", whatever their switches say.
        let noModel = (model.central?.providers.isEmpty ?? true) && !model.onDevice.isReady
        let fine = tools == 0 && !noModel
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: fine ? "checkmark.circle" : "exclamationmark.circle")
                    .font(.system(size: 15))
                    .foregroundStyle(fine ? LuskoTheme.ok : LuskoTheme.warn)
                    .accessibilityHidden(true)
                Text(noModel ? LuskoToolWords.text("No model is set up yet. Add one, or download the on-device model.")
                     : LuskoAIModelsPageState.headline(attentionTools: tools, words: words))
                    .font(.system(size: 13, weight: fine ? .regular : .semibold))
                    .foregroundStyle(LuskoTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            ForEach(Array(issues.enumerated()), id: \.offset) { _, entry in
                LuskoHairline(inset: 14)
                HStack(spacing: 10) {
                    Text(LuskoAIModelsPageState.sentence(for: entry.issue, toolName: model.toolName(entry.tool), words: words))
                        .font(.system(size: 12.5))
                        .foregroundStyle(LuskoTheme.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button(words.show) {
                        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(Self.toolAnchor(entry.tool), anchor: .top) }
                        highlight(entry.tool)
                    }
                    .buttonStyle(LuskoAIButtonStyle())
                }
                .padding(.leading, 39)
                .padding(.trailing, 14)
                .padding(.vertical, 8)
            }
            if let note = model.note {
                LuskoHairline(inset: 14)
                Label(note, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12.5))
                    .foregroundStyle(LuskoTheme.warn)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
            }
        }
        .luskoCardBackground()
    }

    private var unreadable: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(words.unreadable, systemImage: "xmark.octagon")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(LuskoTheme.bad)
                .fixedSize(horizontal: false, vertical: true)
            if let reason = model.unreadableReason {
                Text(reason)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(LuskoTheme.ink2)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(words.unreadableHint)
                .font(.system(size: 12.5))
                .foregroundStyle(LuskoTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .luskoCardBackground()
    }

    // MARK: Used by

    private func usedBy(rows: [LuskoAIToolRowState], central: LuskoAICentralConfig) -> some View {
        LuskoAIModelsGroup(words.usedByHeader, footer: words.usedByFooter) {
            if rows.isEmpty {
                Text(words.noToolsInstalled)
                    .font(.system(size: 12.5))
                    .foregroundStyle(LuskoTheme.muted)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 { LuskoHairline(inset: 14) }
                LuskoAIToolRowView(row: row, name: model.toolName(row.tool), isOn: model.isOn(row.tool), words: words, model: model)
                    .background(highlighted == row.tool ? LuskoTheme.accentSoft : Color.clear)
                    .id(Self.toolAnchor(row.tool))
            }
        }
    }

    // MARK: Defaults

    private func defaults(_ central: LuskoAICentralConfig) -> some View {
        let text = LuskoAIModelPick(default: central.defaults.text)
        let pictures = LuskoAIModelPick(default: central.defaults.pictures)
        return LuskoAIModelsGroup(words.defaultsHeader, footer: words.defaultsFooter) {
            LuskoAILabeledRow(words.textModel) {
                LuskoAIModelMenu(title: words.textModel, selection: text,
                                 options: LuskoAIModelsPageState.defaultTextOptions(central: central, words: words)) {
                    model.setDefaults(text: $0, pictures: pictures)
                }
            }
            LuskoHairline(inset: 14)
            LuskoAILabeledRow(words.pictureModel) {
                LuskoAIModelMenu(title: words.pictureModel, selection: pictures,
                                 options: LuskoAIModelsPageState.defaultPictureOptions(central: central, words: words,
                                                                                       onDeviceReadsPictures: model.onDeviceReadsPictures)) {
                    model.setDefaults(text: text, pictures: $0)
                }
            }
        }
    }

    // MARK: Models

    private func models(_ central: LuskoAICentralConfig, proxy: ScrollViewProxy) -> some View {
        LuskoAIModelsGroup(words.modelsHeader, footer: words.modelsFooter) {
            if central.providers.isEmpty {
                Text(words.noModels)
                    .font(.system(size: 12.5))
                    .foregroundStyle(LuskoTheme.muted)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                LuskoHairline(inset: 14)
            }
            ForEach(central.providers) { stored in
                LuskoAIModelEditor(provider: stored.config, words: words, model: model)
                    .id(Self.modelAnchor(stored.id))
                LuskoHairline(inset: 14)
            }
            addModelRow
        }
    }

    private var addModelRow: some View {
        Menu {
            Section(words.menuThisMac) {
                ForEach(LuskoAIModelsPageState.thisMacPresets, id: \.self) { preset in
                    Button(LuskoAIModelsPageState.presetTitle(preset, words: words)) { model.add(preset) }
                }
            }
            Section(words.menuAnyServer) {
                ForEach(LuskoAIModelsPageState.anyServerPresets, id: \.self) { preset in
                    Button(LuskoAIModelsPageState.presetTitle(preset, words: words)) { model.add(preset) }
                }
            }
            Section(words.menuCloud) {
                ForEach(LuskoAIModelsPageState.cloudPresets, id: \.self) { preset in
                    Button(LuskoAIModelsPageState.presetTitle(preset, words: words)) { model.add(preset) }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .semibold))
                Text(words.addModel)
                    .font(.system(size: 13, weight: .medium))
                Spacer(minLength: 0)
            }
            .foregroundStyle(LuskoTheme.accentInk)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityLabel(words.addModel)
    }

    // MARK: On-device model

    private var onDeviceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(words.onDeviceName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(LuskoTheme.ink)
                .padding(.horizontal, 4)
            LuskoOnDeviceModelCards()
            VStack(spacing: 0) {
                LuskoAILabeledRow(words.unloadAfter, detail: words.unloadDetail(rssBytes: writer.engineMemoryBytes, modelBytes: writer.manifest.totalBytes)) {
                    Menu {
                        Picker(words.unloadAfter, selection: $unloadAfter) {
                            ForEach(LuskoWriterDefaults.unloadChoices, id: \.self) { Text(words.unloadChoice($0)).tag($0) }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    } label: {
                        LuskoAIMenuFace(title: words.unloadChoice(unloadAfter))
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .frame(width: LuskoAIModelsMetrics.menuWidth)
                    .accessibilityLabel(words.unloadAfter)
                    .accessibilityValue(words.unloadChoice(unloadAfter))
                }
                LuskoHairline(inset: 14)
                LuskoAILabeledRow(words.rightNow) {
                    Text(writer.engineText)
                        .font(.system(size: 12.5))
                        .foregroundStyle(LuskoTheme.ink2)
                        .multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .luskoCardBackground()
            .padding(.top, 2)
            // What the model can do right now, then what it never does: two lines, so the warning does not run into the promise.
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: model.onDevice.isReady ? "checkmark.circle" : "exclamationmark.triangle")
                    .foregroundStyle(model.onDevice.isReady ? LuskoTheme.ok : LuskoTheme.warn)
                    .accessibilityHidden(true)
                Text(words.availability(model.onDevice))
                    .foregroundStyle(model.onDevice.isReady ? LuskoTheme.ink2 : LuskoTheme.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 12))
            .padding(.horizontal, 4)
            Text(words.onDeviceFooter)
                .font(.system(size: 12))
                .foregroundStyle(LuskoTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
    }
}

// MARK: - Used-by row

private struct LuskoAIToolRowView: View {
    let row: LuskoAIToolRowState
    let name: String
    let isOn: Bool
    let words: LuskoAIModelsStrings
    @ObservedObject var model: LuskoAIModelsModel
    @State private var consenting: String?

    private var purpose: String {
        switch row.tool {
        case .filer: return words.filerPurpose
        case .clipboardOrganizer: return words.clipboardPurpose
        case .dictation: return words.dictationPurpose
        case .askAI: return words.askAIPurpose
        case .meetingNotes: return words.meetingPurpose
        case .strike: return words.strikePurpose
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 16) {
                    identity
                    Spacer(minLength: 8)
                    choices
                }
                VStack(alignment: .leading, spacing: 10) {
                    identity
                    choices
                }
            }
            if row.tool == .strike {
                Text(words.strikeWhy)
                    .font(.system(size: 12))
                    .foregroundStyle(LuskoTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !isOn {
                Text(words.format(words.toolOffFormat, name))
                    .font(.system(size: 12))
                    .foregroundStyle(LuskoTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(row.issues.filter(isLocalIssue), id: \.self) { issue in
                Label(LuskoAIModelsPageState.sentence(for: issue, toolName: name, words: words), systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12))
                    .foregroundStyle(LuskoTheme.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !row.agreements.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(row.agreements.enumerated()), id: \.element.id) { index, line in
                        if index > 0 { LuskoHairline(inset: 12) }
                        agreement(line)
                    }
                }
                .background(RoundedRectangle(cornerRadius: LuskoTheme.rowRadius, style: .continuous).fill(LuskoTheme.sunk))
                .overlay(RoundedRectangle(cornerRadius: LuskoTheme.rowRadius, style: .continuous).strokeBorder(LuskoTheme.hairline, lineWidth: 1))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Agreement issues are drawn by the agreement box; the rest are said on the row.
    private func isLocalIssue(_ issue: LuskoAIToolIssue) -> Bool {
        if case .needsAgreement = issue { return false }
        return true
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 7) {
                Text(name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(LuskoTheme.ink)
                if !isOn { LuskoNavTag(text: words.toolOff, tone: .muted) }
            }
            Text(purpose)
                .font(.system(size: 12))
                .foregroundStyle(LuskoTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minWidth: 150, alignment: .leading)
    }

    @ViewBuilder
    private var choices: some View {
        VStack(alignment: .trailing, spacing: 8) {
            choice(label: row.pictures == nil ? nil : words.textLabel, title: words.format("%@ · %@", name, words.textLabel),
                   selection: row.text, options: row.textOptions) { model.select(row.tool, text: $0, pictures: row.pictures) }
            if let pictures = row.pictures {
                choice(label: words.picturesLabel, title: words.format("%@ · %@", name, words.picturesLabel),
                       selection: pictures, options: row.pictureOptions) { model.select(row.tool, text: row.text, pictures: $0) }
            }
        }
    }

    private func choice(label: String?, title: String, selection: LuskoAIModelPick, options: [LuskoAIModelOption],
                        set: @escaping (LuskoAIModelPick) -> Void) -> some View {
        HStack(spacing: 10) {
            if let label {
                Text(label)
                    .font(.system(size: 12.5))
                    .foregroundStyle(LuskoTheme.muted)
            }
            LuskoAIModelMenu(title: title, selection: selection, options: options, set: set)
        }
    }

    private func agreedText(_ line: LuskoAIAgreementLine) -> String {
        switch row.tool {
        case .filer: return words.format(words.filerAgreedFormat, line.destination)
        case .clipboardOrganizer: return words.format(words.clipboardAgreedFormat, line.destination)
        case .dictation: return words.format(words.dictationAgreedFormat, line.destination)
        case .askAI: return words.format(words.askAIAgreedFormat, line.destination)
        case .meetingNotes: return words.format(words.meetingAgreedFormat, line.destination)
        case .strike: return words.format(words.strikeAgreedFormat, line.destination)
        }
    }

    private var agreeButton: String {
        switch row.tool {
        case .filer: return words.filerAgree
        case .clipboardOrganizer: return words.clipboardAgree
        case .dictation: return words.dictationAgree
        case .askAI: return words.askAIAgree
        case .meetingNotes: return words.meetingAgree
        case .strike: return words.strikeAgree
        }
    }

    private func consentTitle(_ line: LuskoAIAgreementLine) -> String {
        switch row.tool {
        case .filer: return words.format(words.filerConsentTitleFormat, line.providerTitle)
        case .clipboardOrganizer: return words.format(words.clipboardConsentTitleFormat, line.providerTitle)
        case .dictation: return words.format(words.dictationConsentTitleFormat, line.providerTitle)
        case .askAI: return words.format(words.askAIConsentTitleFormat, line.providerTitle)
        case .meetingNotes: return words.format(words.meetingConsentTitleFormat, line.providerTitle)
        case .strike: return words.format(words.strikeConsentTitleFormat, line.providerTitle)
        }
    }

    private func consentBody(_ line: LuskoAIAgreementLine) -> String {
        if line.isClaudeCode {
            let claude = words.format(words.claudeConsentBodyFormat, name)
            return row.tool == .meetingNotes ? "\(claude) \(LuskoMeetingStrings.current.modelLeaves)" : claude
        }
        switch row.tool {
        case .filer: return words.format(words.filerConsentBodyFormat, line.providerTitle, line.destination)
        case .clipboardOrganizer: return words.format(words.clipboardConsentBodyFormat, line.providerTitle, line.destination)
        case .dictation: return words.format(words.dictationConsentBodyFormat, line.providerTitle, line.destination)
        case .askAI: return words.format(words.askAIConsentBodyFormat, line.providerTitle, line.destination)
        case .meetingNotes: return words.format(words.meetingConsentBodyFormat, line.providerTitle, line.destination)
        case .strike: return words.format(words.strikeConsentBodyFormat, line.providerTitle, line.destination)
        }
    }

    @ViewBuilder
    private func agreementIcon(_ line: LuskoAIAgreementLine) -> some View {
        Image(systemName: line.state == .agreed ? "checkmark.shield" : "exclamationmark.shield")
            .font(.system(size: 14))
            .foregroundStyle(line.state == .agreed ? LuskoTheme.ok : LuskoTheme.warn)
            .accessibilityHidden(true)
    }

    private func agreementText(_ line: LuskoAIAgreementLine) -> some View {
        Text(line.state == .agreed ? agreedText(line)
             : words.format(line.state == .voided ? words.voidedFormat : words.neededFormat,
                            line.state == .voided ? line.providerTitle : line.destination))
            .font(.system(size: 12.5))
            .foregroundStyle(LuskoTheme.ink)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func agreementButton(_ line: LuskoAIAgreementLine) -> some View {
        if line.state == .agreed {
            Button(words.revoke) { model.revoke(row.tool, providerID: line.providerID) }
                .buttonStyle(LuskoAIButtonStyle())
        } else {
            Button(agreeButton) { consenting = line.providerID }
                .buttonStyle(LuskoAIButtonStyle(tone: .prominent))
        }
    }

    /// Revoke is short, so it always sits beside its sentence. The wide Agree button sits beside it only while the sentence fits on one
    /// line; otherwise it goes under the sentence, so a narrow window never squeezes the sentence into a three-line column.
    @ViewBuilder
    private func agreementLayout(_ line: LuskoAIAgreementLine) -> some View {
        if line.state == .agreed {
            agreementRow(line)
        } else {
            ViewThatFits(in: .horizontal) {
                agreementRow(line)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        agreementIcon(line)
                        agreementText(line)
                    }
                    agreementButton(line)
                        .padding(.leading, 24)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func agreementRow(_ line: LuskoAIAgreementLine) -> some View {
        HStack(alignment: .center, spacing: 10) {
            agreementIcon(line)
            agreementText(line)
            Spacer(minLength: 8)
            agreementButton(line)
        }
    }

    private func agreement(_ line: LuskoAIAgreementLine) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            agreementLayout(line)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .confirmationDialog(consentTitle(line),
                                    isPresented: Binding(get: { consenting == line.providerID }, set: { if !$0 { consenting = nil } })) {
                    Button(words.agree) {
                        model.agree(row.tool, providerID: line.providerID)
                        consenting = nil
                    }
                    Button(words.cancel, role: .cancel) { consenting = nil }
                } message: {
                    Text(consentBody(line))
                }
            if line.state == .agreed, line.carriesPictures {
                LuskoHairline(inset: 36)
                Toggle(isOn: Binding(get: { line.sendsPictures },
                                     set: { model.agree(row.tool, providerID: line.providerID, sendPictures: $0) })) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(words.sendPictures)
                            .font(.system(size: 12.5))
                            .foregroundStyle(LuskoTheme.ink)
                        Text(words.sendPicturesDetail)
                            .font(.system(size: 11.5))
                            .foregroundStyle(LuskoTheme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(LuskoSwitchStyle())
                .padding(.leading, 36)
                .padding(.trailing, 12)
                .padding(.vertical, 8)
                .accessibilityLabel(words.sendPictures)
            }
        }
    }
}

// MARK: - Model editor (one stored model, edited in place)

private struct LuskoAIModelEditor: View {
    let provider: LuskoAIProviderConfig
    let words: LuskoAIModelsStrings
    @ObservedObject var model: LuskoAIModelsModel
    @State private var keyDraft = ""
    @State private var confirmingRemove = false
    @FocusState private var keyFocused: Bool

    private var place: LuskoAIModelsPageState.Place? { LuskoAIModelsPageState.place(of: provider) }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            header
            if confirmingRemove {
                removeConfirmation
            }
            LuskoAIFieldRow(words.nameLabel) {
                LuskoAIDraftField(title: words.nameLabel, prompt: provider.id, value: provider.displayName ?? "") { value in
                    model.update(provider.id) { $0.displayName = value.isEmpty ? nil : value }
                }
            }
            if provider.kind == .claudeCLI {
                LuskoAIFieldRow(words.claudeLocation) {
                    HStack(spacing: 8) {
                        LuskoAIDraftField(title: words.claudeLocation, prompt: words.claudeAutomatic, value: provider.claudePath ?? "",
                                          monospaced: true) { value in
                            model.update(provider.id) { $0.setClaudePath(value.isEmpty ? nil : (value as NSString).expandingTildeInPath) }
                        }
                        Button(words.findClaude) { model.findClaude(provider) }
                            .buttonStyle(LuskoAIButtonStyle())
                    }
                }
            } else {
                LuskoAIFieldRow(words.addressLabel) {
                    LuskoAIDraftField(title: words.addressLabel, prompt: LuskoAIEndpoints.defaultBaseURL(for: provider.kind) ?? "https://…",
                                      value: provider.baseURL ?? "", monospaced: true) { value in
                        model.update(provider.id) { $0.setBaseURL(value.isEmpty ? nil : value) }
                    }
                }
                if let address = provider.baseURL, !address.isEmpty,
                   let problem = LuskoAIEndpoints.baseURLProblem(address, allowTailnetHTTP: provider.kind == .openAICompatible) {
                    LuskoAIFieldNote(text: problem, tone: .warn)
                }
            }
            LuskoAIFieldRow(words.textModel) {
                HStack(spacing: 8) {
                    LuskoAIDraftField(title: words.textModel, prompt: words.modelPlaceholder, value: provider.models["text"] ?? "",
                                      monospaced: true) { value in
                        model.update(provider.id) { $0.models["text"] = value.isEmpty ? nil : value }
                    }
                    fetchedMenu(capability: "text")
                }
            }
            LuskoAIFieldRow(words.pictureModel) {
                HStack(spacing: 8) {
                    LuskoAIDraftField(title: words.pictureModel, prompt: words.picturePlaceholder, value: provider.models["vision"] ?? "",
                                      monospaced: true) { value in
                        model.update(provider.id) { $0.models["vision"] = value.isEmpty ? nil : value }
                    }
                    if model.fetched[provider.id]?.isEmpty == false { fetchedMenu(capability: "vision") }
                }
            }
            if provider.kind == .claudeCLI {
                LuskoAIFieldNote(text: words.claudeLoginNote, tone: .muted)
            } else {
                keyRows
            }
            if let text = model.modelNotes[provider.id] {
                LuskoAIFieldNote(text: text, tone: .warn)
            }
            // A held key's warning is already on the key row, so a Test that failed for that reason does not repeat it.
            if let result = model.results[provider.id], result.ok || result.text != model.keyHeldNote(provider) {
                LuskoAIFieldNote(text: result.text, tone: result.ok ? .ok : .warn)
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(provider.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(LuskoTheme.ink)
                .lineLimit(1)
            switch place {
            case .thisMac: LuskoNavTag(text: words.tagThisMac, tone: .ok)
            case .privateNetwork: LuskoNavTag(text: words.tagPrivateNetwork, tone: .muted)
            case .cloud: LuskoNavTag(text: words.tagCloud, tone: .muted)
            case nil: EmptyView()
            }
            Spacer(minLength: 8)
            Button(words.test) { model.test(provider) }
                .buttonStyle(LuskoAIButtonStyle())
                .accessibilityLabel(words.format("%@ %@", words.test, provider.title))
            Button(words.remove) { withAnimation(.easeOut(duration: 0.15)) { confirmingRemove = true } }
                .buttonStyle(LuskoAIButtonStyle())
                .disabled(confirmingRemove)
                .accessibilityLabel(words.format("%@ %@", words.remove, provider.title))
        }
    }

    private var removeConfirmation: some View {
        HStack(spacing: 10) {
            Text(words.format(words.removeConfirmFormat, provider.title))
                .font(.system(size: 12.5))
                .foregroundStyle(LuskoTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(words.cancel) { withAnimation(.easeOut(duration: 0.15)) { confirmingRemove = false } }
                .buttonStyle(LuskoAIButtonStyle())
            Button(words.remove) { model.remove(provider.id) }
                .buttonStyle(LuskoAIButtonStyle(tone: .destructive))
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: LuskoTheme.rowRadius, style: .continuous).fill(LuskoTheme.sunk))
        .overlay(RoundedRectangle(cornerRadius: LuskoTheme.rowRadius, style: .continuous).strokeBorder(LuskoTheme.hairline, lineWidth: 1))
    }

    @ViewBuilder
    private func fetchedMenu(capability: String) -> some View {
        if let found = model.fetched[provider.id], !found.isEmpty {
            Menu {
                ForEach(found, id: \.self) { name in
                    Button(name) { model.update(provider.id) { $0.models[capability] = name } }
                }
            } label: {
                LuskoAIMenuFace(title: words.chooseModel)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(words.format("%@ · %@", words.chooseModel, capability == "text" ? words.textModel : words.pictureModel))
        } else if capability == "text", provider.kind != .claudeCLI {
            Button(words.fetchModels) { model.fetchModels(provider) }
                .buttonStyle(LuskoAIButtonStyle())
        }
    }

    @ViewBuilder
    private var keyRows: some View {
        let optional = provider.keyIsOptional
        LuskoAIFieldRow(optional ? words.apiKeyOptional : words.apiKey) {
            HStack(spacing: 8) {
                SecureField(optional ? words.apiKeyOptional : words.apiKey, text: $keyDraft, prompt: Text(words.keyPlaceholder))
                    .labelsHidden()
                    .font(.system(size: 12.5))
                    .focused($keyFocused)
                    .onSubmit(saveKey)
                    .modifier(LuskoAIWell(focused: keyFocused))
                    .accessibilityLabel(words.format("%@ · %@", provider.title, optional ? words.apiKeyOptional : words.apiKey))
                Button(words.saveKey, action: saveKey)
                    .buttonStyle(LuskoAIButtonStyle())
                    .disabled(keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        HStack(spacing: 10) {
            if let held = model.keyHeldNote(provider) {
                LuskoAIFieldNote(text: held, tone: .warn, indented: false)
                Button(words.removeKey) { model.saveKey("", for: provider.id) }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(LuskoTheme.accentInk)
                    .accessibilityLabel(words.format("%@ · %@", provider.title, words.removeKey))
            } else if let hint = model.keyHint(provider) {
                LuskoAIFieldNote(text: hint, tone: .ok, indented: false)
                Button(words.removeKey) { model.saveKey("", for: provider.id) }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(LuskoTheme.accentInk)
                    .accessibilityLabel(words.format("%@ · %@", provider.title, words.removeKey))
            } else {
                LuskoAIFieldNote(text: optional ? words.noKeyNeeded : words.noKeySaved, tone: .muted, indented: false)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, LuskoAIModelsMetrics.labelWidth + 12)
    }

    private func saveKey() {
        let key = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        model.saveKey(key, for: provider.id)
        keyDraft = ""
        // Off the field, so the system's password suggestions close and the saved-key line below is not covered.
        keyFocused = false
    }
}

// MARK: - Pieces

enum LuskoAIModelsMetrics {
    static let labelWidth: CGFloat = 116
    static let menuWidth: CGFloat = 226
    static let controlHeight: CGFloat = 30
}

/// A section: a heading above a card, a caption below (the look of `.formStyle(.mixer)`'s cards, drawn here so the page can scroll to a row).
private struct LuskoAIModelsGroup<Content: View>: View {
    let title: String
    let footer: String?
    @ViewBuilder var content: Content

    init(_ title: String, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(LuskoTheme.ink)
                .padding(.horizontal, 4)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content }
                .luskoCardBackground()
            if let footer {
                Text(footer)
                    .font(.system(size: 12))
                    .foregroundStyle(LuskoTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
    }
}

/// A row of a card: a label (and a line under it) on the left, the control on the right.
private struct LuskoAILabeledRow<Control: View>: View {
    let label: String
    var detail: String?
    @ViewBuilder var control: Control

    init(_ label: String, detail: String? = nil, @ViewBuilder control: () -> Control) {
        self.label = label
        self.detail = detail
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.system(size: 13))
                    .foregroundStyle(LuskoTheme.ink)
                if let detail {
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(LuskoTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            control
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 50)
    }
}

/// A field row inside a model: the label in a fixed column, the field filling the rest.
private struct LuskoAIFieldRow<Control: View>: View {
    let label: String
    @ViewBuilder var control: Control

    init(_ label: String, @ViewBuilder control: () -> Control) {
        self.label = label
        self.control = control()
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.system(size: 12.5))
                .foregroundStyle(LuskoTheme.ink2)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: LuskoAIModelsMetrics.labelWidth, alignment: .leading)
            control
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A line under a model's fields, lined up with the fields: a result, a hint, a problem.
private struct LuskoAIFieldNote: View {
    enum Tone { case ok, warn, muted }
    let text: String
    let tone: Tone
    /// Under the fields, past the label column. Off when the caller lines it up itself.
    var indented = true

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            if tone != .muted {
                Image(systemName: tone == .ok ? "checkmark.circle" : "exclamationmark.triangle")
                    .foregroundStyle(tone == .ok ? LuskoTheme.ok : LuskoTheme.warn)
                    .accessibilityHidden(true)
            }
            Text(text)
                .foregroundStyle(tone == .warn ? LuskoTheme.warn : LuskoTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 12))
        .frame(maxWidth: indented ? .infinity : nil, alignment: .leading)
        .padding(.leading, indented ? LuskoAIModelsMetrics.labelWidth + 12 : 0)
    }
}

/// A text field that saves when you press Return or leave it, not on every key: an address typed letter by letter would otherwise be saved
/// (and every tool's agreement for it dropped) at each intermediate value.
private struct LuskoAIDraftField: View {
    let title: String
    let prompt: String
    let value: String
    var monospaced = false
    let commit: (String) -> Void
    @State private var draft = ""
    @FocusState private var focused: Bool

    init(title: String, prompt: String, value: String, monospaced: Bool = false, commit: @escaping (String) -> Void) {
        self.title = title
        self.prompt = prompt
        self.value = value
        self.monospaced = monospaced
        self.commit = commit
        _draft = State(initialValue: value)
    }

    var body: some View {
        TextField(title, text: $draft, prompt: Text(prompt))
            .labelsHidden()
            .font(.system(size: 12.5, design: monospaced ? .monospaced : .default))
            .focused($focused)
            .onSubmit(finish)
            .onChange(of: focused) { _, now in if !now { finish() } }
            .onChange(of: value) { _, new in if !focused { draft = new } }
            .onDisappear(perform: finish)
            .modifier(LuskoAIWell(focused: focused))
            .accessibilityLabel(title)
    }

    private func finish() {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed != value { commit(trimmed) }
    }
}

/// A field drawn as a Lusko well with the amber focus ring, at the page's control height. The field owns its focus (the draft field saves
/// when it loses it), so the ring reads that focus instead of adding a second `.focused` binding.
private struct LuskoAIWell: ViewModifier {
    let focused: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        content
            .textFieldStyle(.plain)
            .focusEffectDisabled()
            .padding(.horizontal, 9)
            .frame(minHeight: LuskoAIModelsMetrics.controlHeight)
            .background(shape.fill(LuskoTheme.well))
            .overlay(shape.strokeBorder(LuskoTheme.hairline, lineWidth: 1))
            .overlay(shape.inset(by: -2.5).stroke(LuskoTheme.accent, lineWidth: 2).opacity(focused ? 1 : 0).allowsHitTesting(false))
    }
}

/// The face of a model menu: the chosen name and the up-down chevrons, in a well, as tall as the page's other controls.
private struct LuskoAIMenuFace: View {
    let title: String

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 12.5))
                .foregroundStyle(LuskoTheme.ink)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(LuskoTheme.muted)
        }
        .padding(.horizontal, 10)
        .frame(minHeight: LuskoAIModelsMetrics.controlHeight)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(LuskoTheme.well))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(LuskoTheme.line, lineWidth: 1))
        .contentShape(Rectangle())
    }
}

/// A model picker: the chosen model's name in a well; the menu checks the current choice.
private struct LuskoAIModelMenu: View {
    let title: String
    let selection: LuskoAIModelPick
    let options: [LuskoAIModelOption]
    let set: (LuskoAIModelPick) -> Void

    var body: some View {
        let current = options.first { $0.pick == selection }?.title ?? ""
        Menu {
            Picker(title, selection: Binding(get: { selection }, set: { if $0 != selection { set($0) } })) {
                ForEach(options) { Text($0.title).tag($0.pick) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            LuskoAIMenuFace(title: current)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .frame(width: LuskoAIModelsMetrics.menuWidth)
        .luskoFocusRing(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .accessibilityLabel(title)
        .accessibilityValue(current)
    }
}

/// The page's buttons: a capsule as tall as its fields. Prominent is the one thing to do (agree); destructive confirms a removal.
struct LuskoAIButtonStyle: PrimitiveButtonStyle {
    enum Tone { case normal, prominent, destructive }
    var tone: Tone = .normal

    func makeBody(configuration: Configuration) -> some View {
        Button(configuration)
            .buttonStyle(LuskoAIButtonFace(tone: tone))
            .luskoFocusRing(Capsule(style: .continuous))
    }
}

private struct LuskoAIButtonFace: ButtonStyle {
    let tone: LuskoAIButtonStyle.Tone
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let fill: Color = switch tone {
        case .normal: LuskoTheme.surface
        case .prominent: LuskoTheme.accent
        case .destructive: LuskoTheme.bad
        }
        let ink: Color = tone == .normal ? LuskoTheme.ink : LuskoTheme.onAccent
        return configuration.label
            .font(.system(size: 12.5, weight: .semibold))
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(height: LuskoAIModelsMetrics.controlHeight)
            .foregroundStyle(ink)
            .background(Capsule(style: .continuous).fill(fill))
            .overlay(Capsule(style: .continuous).strokeBorder(tone == .normal ? LuskoTheme.line : Color.clear, lineWidth: 1))
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
            .contentShape(Capsule())
            .fixedSize()
    }
}
