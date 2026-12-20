// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q6 and R13 (docs/lusko/WPQ-CLIPBOARD.md §8.1, §12.2, §12.3; docs/lusko/WPR-CLIPBOARD-PANEL.md §7 R13, S17, G62 to G64). The Settings page: tabs in the app's own
// segments over the app's own grouped form, as Filer's page has them. General opens first and leads with what is missing, because that is what the person came for. AI starts as one switch;
// what it needs appears only once it is on. APP-ONLY.
//
// The form reads plain values and calls `LuskoClipSettingsActions`, so it can be drawn without the live service. Every AI change goes through `LuskoConfigStore.mutate`
// and an immediate save, like the providers section beside it, and a key never passes through here. The settings of Clipboard History shown here are that feature's own keys, read and
// written as its page does. The sections other packages own are in `LuskoClipSettingsSections.swift`.

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// What the page does that a form cannot: `LuskoClipService` is the real one.
@MainActor
protocol LuskoClipSettingsActions: AnyObject {
    func openWindow()
    func openClipboardSettings()
    /// The panel, with its question up: the one Clear there is (§6.3).
    func askToClearHistory()
    /// The history's own retention changed here.
    func retentionChanged()
    func removeFormatting(completion: @escaping (Int) -> Void)
    func eraseEverything(completion: @escaping (Int) -> Void)
    func exportCollections(to url: URL, completion: @escaping (Bool) -> Void)
    func importCollections(from url: URL, completion: @escaping (LuskoClipImportedCollections?) -> Void)
    func aiSettingsChanged()
}

/// §8.1: our switches and our consent, in config.json. Providers, models and keys are Organizer's, read here and edited in the section below.
@MainActor
final class LuskoClipAISettingsModel: ObservableObject {
    @Published private(set) var ai = LuskoClipAIConfig()
    @Published private(set) var providers: [LuskoAIProviderConfig] = []
    /// Whether Strike's model, the one built-in choice, can answer now. Re-read each time the page loads or reloads.
    @Published private(set) var strikeAvailability = LuskoAIStrikeAvailability.ready
    @Published private(set) var unreadable = false
    @Published private(set) var saveFailed = false

    private let store: LuskoConfigStore
    private let changed: () -> Void
    private let strikeStatus: @MainActor () -> LuskoAIStrikeAvailability

    init(store: LuskoConfigStore = .shared, strikeStatus: @escaping @MainActor () -> LuskoAIStrikeAvailability = { LuskoWriterService.shared.strikeAvailability },
         changed: @escaping () -> Void = {}) {
        self.store = store
        self.strikeStatus = strikeStatus
        self.changed = changed
        reload()
        NotificationCenter.default.addObserver(forName: LuskoConfigService.didChangeExternally, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    func reload() {
        switch store.document.clipboardOrganizerEntry {
        case .config(let config)?: ai = config.ai; unreadable = false
        case .invalid?: unreadable = true
        case nil: ai = LuskoClipAIConfig(); unreadable = false
        }
        providers = store.document.sharedAI.providers
        strikeAvailability = strikeStatus()
    }

    /// Organizer's providers, then Strike's model.
    var choices: [LuskoAIProviderConfig] { LuskoClipAIConfig.choices(from: providers) }
    var strikeChosen: Bool { ai.provider == LuskoAIProviderConfig.strikeID }

    func commit(_ change: (inout LuskoClipAIConfig) -> Void) {
        guard !unreadable else { return }
        var config = store.document.clipboardOrganizer ?? LuskoClipOrganizerConfig()
        change(&config.ai)
        store.mutate { $0.clipboardOrganizerEntry = .config(config) }
        switch store.saveNow() {
        case .failed, .conflict: saveFailed = true
        default: saveFailed = false
        }
        reload()
        changed()
    }

    var chosen: LuskoAIProviderConfig? { choices.first { $0.id == ai.provider } }

    /// Ours, for this provider, at the address it has now. A local provider needs none (§8.1).
    var hasConsent: Bool {
        guard let chosen else { return false }
        if chosen.isLocal { return true }
        return ai.consent?.provider == chosen.id && ai.consent?.endpoint == chosen.endpointKey
    }

    /// We agreed once, and the address has moved since.
    var consentWasVoided: Bool {
        guard let chosen, !chosen.isLocal, let consent = ai.consent, consent.provider == chosen.id else { return false }
        return consent.endpoint != chosen.endpointKey
    }

    var destination: String {
        chosen.map { $0.endpointKey.split(separator: "|").last.map(String.init) ?? $0.title } ?? ""
    }
}

struct LuskoClipSettingsPage: View {
    @ObservedObject private var service = LuskoClipService.shared
    @ObservedObject private var history = ClipboardHistoryService.shared
    @AppStorage(LuskoClipDefaults.opensWithShortcutKey) private var opensWithShortcut = true
    @AppStorage(DefaultsKey.clipboardHistoryEnabled) private var captureOn = false
    @AppStorage(DefaultsKey.clipboardHistoryShortcutEnabled) private var shortcutOn = true

    private var missing: [LuskoClipDependency.Missing] {
        LuskoClipDependency.missing(historyInstalled: AppFeature.clipboardHistory.isAvailable, captureOn: captureOn, shortcutOn: shortcutOn,
                                    shortcutRegistered: !history.shortcutRegistrationFailed, opensWithShortcut: opensWithShortcut)
    }

    private var failure: String? {
        if case .failed(let why) = service.phase { return why }
        return nil
    }

    var body: some View {
        LuskoClipSettingsForm(failure: failure, opening: service.phase == .opening, running: service.phase == .running, status: service.status, missing: missing,
                              actions: service, ai: LuskoClipAISettingsModel(changed: { service.aiSettingsChanged() })) { changed in
            LuskoAIProvidersSection(listOnly: true, onChange: changed)
        }
        .onAppear { service.refreshStatus() }
    }
}

struct LuskoClipSettingsForm<Providers: View>: View {
    let failure: String?
    let opening: Bool
    let running: Bool
    let status: LuskoClipStatus
    let missing: [LuskoClipDependency.Missing]
    let actions: LuskoClipSettingsActions
    @StateObject private var ai: LuskoClipAISettingsModel
    /// The provider list, told how to say it changed.
    let providers: (@escaping () -> Void) -> Providers

    @AppStorage(LuskoClipDefaults.opensWithShortcutKey) private var opensWithShortcut = true
    @AppStorage(LuskoClipDefaults.keepRichTextKey) private var keepRichText = true
    @AppStorage(LuskoClipDefaults.cleanLinksKey) private var cleanLinks = true
    @AppStorage(LuskoClipDefaults.historyLimitKey) private var historyLimit = LuskoClipDefaults.defaultHistoryLimit
    @AppStorage(LuskoClipDefaults.maxRichBytesKey) private var maxRichBytes = Int(LuskoClipRetention.defaultMaxRichBytes)
    @AppStorage(LuskoClipDefaults.maxImageBytesKey) private var maxImageBytes = Int(LuskoClipRetention.defaultMaxImageBytes)
    @AppStorage(LuskoClipAppearance.viewLockKey) private var viewLock = LuskoClipViewLock.automatic.rawValue
    @AppStorage(LuskoClipAppearance.textScaleKey) private var textScale = 1.0
    @AppStorage(DefaultsKey.clipboardHistoryEnabled) private var captureOn = false
    @AppStorage(DefaultsKey.clipboardHistoryShortcutEnabled) private var shortcutOn = true
    @AppStorage(DefaultsKey.clipboardHistoryRetentionDays) private var retentionDays = 0
    @AppStorage(DefaultsKey.clipboardHistoryFilterSensitiveText) private var skipSensitive = false
    @ObservedObject private var navigation = LuskoClipSettingsNavigation.shared
    @State private var tab = LuskoClipSettingsTab.general
    @State private var confirmErase = false
    @State private var erased: Int?
    @State private var confirmRemoveFormatting = false
    @State private var formattingRemoved: Int?
    @State private var collectionsNote: String?
    @State private var consenting = false

    init(failure: String?, opening: Bool, running: Bool, status: LuskoClipStatus, missing: [LuskoClipDependency.Missing], actions: LuskoClipSettingsActions,
         ai: @autoclosure @escaping () -> LuskoClipAISettingsModel, @ViewBuilder providers: @escaping (@escaping () -> Void) -> Providers) {
        self.failure = failure
        self.opening = opening
        self.running = running
        self.status = status
        self.missing = missing
        self.actions = actions
        _ai = StateObject(wrappedValue: ai())
        self.providers = providers
    }

    var body: some View {
        VStack(spacing: 0) {
            LuskoClipSettingsTabRow(tab: $tab)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            Divider()
            Form { page }
                .formStyle(.grouped)
                // Each tab starts at its top.
                .id(tab)
        }
        .onReceive(navigation.$requested) { requested in
            guard let requested else { return }
            tab = requested
            navigation.requested = nil
        }
        .alert(LuskoClipStrings.removeFormattingTitle, isPresented: $confirmRemoveFormatting) {
            Button(LuskoClipStrings.removeFormattingConfirm, role: .destructive) { actions.removeFormatting { formattingRemoved = $0 } }
            Button(LuskoClipStrings.cancel, role: .cancel) {}
        } message: {
            Text(LuskoClipStrings.removeFormattingBody(payloads: status.richRows))
        }
        .alert(LuskoClipStrings.eraseTitle, isPresented: $confirmErase) {
            Button(LuskoClipStrings.erase, role: .destructive) { actions.eraseEverything { erased = $0 } }
            Button(LuskoClipStrings.cancel, role: .cancel) {}
        } message: {
            Text(LuskoClipStrings.eraseBody(items: status.items, collections: status.collections))
        }
    }

    @ViewBuilder
    private var page: some View {
        switch tab {
        case .general:
            windowSection
            LuskoClipDoubleTapSection()
            pastingSection
        case .appearance:
            panelSection
            LuskoClipCodeAppearanceSection()
        case .colors:
            LuskoClipColorFormatsSection()
        case .history:
            storedSection
            budgetsSection
            clearSection
        case .shortcuts:
            shortcutSections
        case .exclusions:
            privacySection
            appsSection
            LuskoClipExcludedSitesSection()
        case .collections:
            collectionsSection
        case .ai:
            aiSection
            if ai.ai.enabled, !ai.unreadable { providers { ai.reload() } }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Window

    private var windowSection: some View {
        Section {
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(LuskoClipTheme.amber)
            } else if opening {
                Text(LuskoClipStrings.storeOpening).foregroundStyle(.secondary)
            }
            ForEach(missing, id: \.self) { item in
                HStack {
                    Label(LuskoClipStrings.missingLine(item), systemImage: "exclamationmark.circle").foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    if item != .historyNotInstalled, item != .opensWithShortcutOff {
                        Button(LuskoClipStrings.openClipboardSettings) { actions.openClipboardSettings() }.controlSize(.small)
                    }
                }
            }
            LabeledContent(LuskoClipStrings.title) {
                Button(LuskoClipStrings.open) { actions.openWindow() }.disabled(!running)
            }
            Toggle(LuskoClipStrings.opensWithShortcut, isOn: $opensWithShortcut)
            note(LuskoClipStrings.opensWithShortcutNote)
        }
    }

    // MARK: Appearance

    private var panelSection: some View {
        Section(LuskoClipStrings.settingsPanel) {
            Picker(LuskoClipStrings.viewLock, selection: $viewLock) {
                ForEach(LuskoClipViewLock.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
            }
            .pickerStyle(.segmented)
            note(LuskoClipStrings.viewLockNote)
            let scale = LuskoClipAppearance.textScale(raw: textScale)
            LabeledContent(LuskoClipStrings.textSize) {
                HStack(spacing: 10) {
                    Slider(value: Binding(get: { scale }, set: { textScale = LuskoClipAppearance.textScale(raw: $0) }),
                           in: LuskoClipAppearance.textScales[0]...LuskoClipAppearance.textScales[LuskoClipAppearance.textScales.count - 1], step: 0.1)
                        .labelsHidden()
                        .frame(maxWidth: 220)
                        .accessibilityLabel(LuskoClipStrings.textSize)
                        .accessibilityValue(LuskoClipStrings.textSizePercent(scale))
                    Text(LuskoClipStrings.textSizePercent(scale))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 40, alignment: .trailing)
                }
            }
            note(LuskoClipStrings.textSizeNote)
        }
    }

    // MARK: History

    /// Upstream's retention, where the feature's own limit is, because together they say how long a row lasts (G64). The same key and the same choices as Clipboard settings.
    private var storedSection: some View {
        let retention = FeatureStrings.clipboardRetention(L10n.shared.language)
        return Section {
            LabeledContent(LuskoClipStrings.historyItems, value: status.inHistory.formatted())
            LabeledContent(LuskoClipStrings.databaseSize, value: ByteCountFormatter.string(fromByteCount: status.bytes, countStyle: .file))
            Picker(LuskoClipStrings.limitLabel, selection: $historyLimit) {
                ForEach(LuskoClipDefaults.historyLimits, id: \.self) { Text($0.formatted()).tag($0) }
            }
            note(LuskoClipStrings.limitNote)
            Picker(retention.title, selection: $retentionDays) {
                ForEach(Defaults.allowedClipboardHistoryRetentionDays, id: \.self) { Text(retention.label(days: $0)).tag($0) }
            }
            .onChange(of: retentionDays) { _, _ in actions.retentionChanged() }
            note(LuskoClipStrings.retentionNote)
            note(LuskoClipStrings.storedLocally)
            HStack {
                note(LuskoClipStrings.moreInClipboardSettings)
                Spacer(minLength: 8)
                Button(LuskoClipStrings.openClipboardSettings) { actions.openClipboardSettings() }.controlSize(.small)
            }
        }
    }

    private var budgetsSection: some View {
        Section(LuskoClipStrings.settingsStorage) {
            Picker(LuskoClipStrings.imageBudgetLabel, selection: $maxImageBytes) {
                ForEach(LuskoClipDefaults.imageBudgets, id: \.self) { Text(ByteCountFormatter.string(fromByteCount: $0, countStyle: .binary)).tag(Int($0)) }
            }
            note(LuskoClipStrings.imageBudgetNote)
            Picker(LuskoClipStrings.richBudgetLabel, selection: $maxRichBytes) {
                ForEach(LuskoClipDefaults.richBudgets, id: \.self) { Text(ByteCountFormatter.string(fromByteCount: $0, countStyle: .binary)).tag(Int($0)) }
            }
            note(LuskoClipStrings.richBudgetNote)
        }
    }

    private var clearSection: some View {
        Section(LuskoClipStrings.settingsClear) {
            Button(LuskoClipStrings.clearHistoryButton) { actions.askToClearHistory() }.disabled(!running)
            note(LuskoClipStrings.clearHistoryNote)
            Button(LuskoClipStrings.removeFormatting, role: .destructive) { confirmRemoveFormatting = true }.disabled(!running)
            if let count = formattingRemoved { note(LuskoClipStrings.formattingRemovedNote(count)) }
            Button(LuskoClipStrings.eraseEverything, role: .destructive) { confirmErase = true }.disabled(!running)
            note(LuskoClipStrings.uninstallNote)
            if erased != nil { note(LuskoClipStrings.removedNote) }
        }
    }

    // MARK: Pasting

    private var pastingSection: some View {
        Section(LuskoClipStrings.settingsPasting) {
            Toggle(LuskoClipStrings.keepFormatting, isOn: $keepRichText)
            note(LuskoClipStrings.keepFormattingNote)
            Toggle(LuskoClipStrings.cleanLinks, isOn: $cleanLinks)
            note(LuskoClipStrings.cleanLinksNote)
        }
    }

    // MARK: Shortcuts

    /// The one key that can be changed, then the ones that cannot (G61). The list is the same table `LuskoClipKeys` is tested against, so it cannot promise a key that does nothing.
    @ViewBuilder
    private var shortcutSections: some View {
        Section(LuskoClipStrings.settingsOpenShortcut) {
            ShortcutPreferenceRow(role: .clipboard, isEnabled: captureOn && shortcutOn, additionalConflict: WindowLayoutService.shared.shortcutConflictTitle) {
                ClipboardHistoryService.shared.syncHotkey()
            }
            note(LuskoClipStrings.openShortcutNote)
        }
        ForEach(LuskoClipShortcuts.groups, id: \.title) { group in
            Section(group.title) {
                ForEach(group.lines, id: \.title) { line in
                    LabeledContent(line.title) {
                        Text(LuskoClipShortcuts.shown(line)).foregroundStyle(.secondary)
                    }
                }
            }
        }
        Section { note(LuskoClipStrings.shortcutsFixedNote) }
    }

    // MARK: Exclusions

    private var privacySection: some View {
        let clipboard = FeatureStrings.clipboard(L10n.shared.language)
        return Section(LuskoClipStrings.settingsPrivacy) {
            note(LuskoClipStrings.secretsNote)
            Toggle(clipboard.skipSensitive, isOn: $skipSensitive).disabled(!captureOn)
            note(clipboard.skipSensitiveCaption)
        }
    }

    private var appsSection: some View {
        Section(LuskoClipStrings.settingsExcludedApps) {
            ClipboardIgnoredAppsList().disabled(!captureOn)
        }
    }

    // MARK: AI

    private var aiSection: some View {
        Section(LuskoClipStrings.settingsAI) {
            if ai.unreadable {
                Label(LuskoClipStrings.aiConfigUnreadable, systemImage: "exclamationmark.triangle").foregroundStyle(LuskoClipTheme.amber)
            } else {
                Toggle(LuskoClipStrings.aiToggle, isOn: Binding(get: { ai.ai.enabled }, set: { value in ai.commit { $0.enabled = value } }))
                note(ai.ai.enabled ? LuskoClipStrings.aiOnNote : LuskoClipStrings.aiOffNote)
                if ai.ai.enabled {
                    providerChoice
                    Toggle(LuskoClipStrings.aiBackground, isOn: Binding(get: { ai.ai.background }, set: { value in ai.commit { $0.background = value } }))
                    note(LuskoClipStrings.aiBackgroundNote)
                    Toggle(LuskoClipStrings.aiAutoFile, isOn: Binding(get: { ai.ai.autoFile }, set: { value in ai.commit { $0.autoFile = value } }))
                    note(LuskoClipStrings.aiAutoFileNote)
                    if ai.ai.autoFile {
                        Picker(LuskoClipStrings.aiConfidence, selection: Binding(get: { ai.ai.minConfidence }, set: { value in ai.commit { $0.minConfidence = value } })) {
                            ForEach(Self.confidenceChoices(including: ai.ai.minConfidence), id: \.self) { Text($0, format: .percent.precision(.fractionLength(0))).tag($0) }
                        }
                    }
                    Picker(LuskoClipStrings.aiMaxChars, selection: Binding(get: { ai.ai.maxCharsPerItem }, set: { value in ai.commit { $0.maxCharsPerItem = value } })) {
                        ForEach(Self.choices([500, 1_000, 2_000, 5_000, 10_000], including: ai.ai.maxCharsPerItem), id: \.self) { Text(LuskoClipStrings.aiCharacters($0)).tag($0) }
                    }
                    Picker(LuskoClipStrings.aiDailyCap, selection: Binding(get: { ai.ai.dailyItemCap }, set: { value in ai.commit { $0.dailyItemCap = value } })) {
                        ForEach(Self.choices([50, 100, 200, 500, 1_000, 5_000], including: ai.ai.dailyItemCap), id: \.self) { Text($0.formatted()).tag($0) }
                    }
                    note(LuskoClipStrings.aiProvidersNote)
                }
                if ai.saveFailed { Text(LuskoClipStrings.aiSaveFailed).font(.caption).foregroundStyle(LuskoClipTheme.amber) }
            }
        }
    }

    /// A value set by hand in config.json stays selectable.
    private static func choices(_ list: [Int], including value: Int) -> [Int] { list.contains(value) ? list : (list + [value]).sorted() }

    private static func confidenceChoices(including value: Double) -> [Double] {
        let list = [0.7, 0.8, 0.9, 0.95]
        return list.contains(value) ? list : (list + [value]).sorted()
    }

    @ViewBuilder
    private var providerChoice: some View {
        Picker(LuskoClipStrings.aiProvider, selection: Binding(get: { ai.ai.provider ?? "" }, set: { value in ai.commit { $0.provider = value.isEmpty ? nil : value } })) {
            Text(LuskoClipStrings.aiNoProvider).tag("")
            ForEach(ai.choices) { Text($0.title).tag($0.id) }
        }
        if ai.strikeChosen, !ai.strikeAvailability.isReady {
            Label(ai.strikeAvailability.message, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(LuskoClipTheme.amber)
        }
        if let provider = ai.chosen {
            if provider.kind == .strike {
                note(LuskoClipStrings.aiStrikeNote(readsPictures: LuskoWriterStrikeBridge.shared.chosenModelReadsPictures))
            } else if provider.isLocal {
                note(LuskoClipStrings.aiLocalNote)
            } else if ai.hasConsent {
                HStack {
                    Label(LuskoClipStrings.aiConsented(ai.destination), systemImage: "checkmark.shield").font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Button(LuskoClipStrings.aiRevoke) { ai.commit { $0.revokeConsent() } }.controlSize(.small)
                }
            } else {
                if ai.consentWasVoided { note(LuskoClipStrings.aiConsentVoid) }
                Button(LuskoClipStrings.aiConsentButton) { consenting = true }
                    .confirmationDialog(LuskoClipStrings.aiConsentTitle, isPresented: $consenting) {
                        Button(LuskoClipStrings.aiAgree) { ai.commit { $0.recordConsent(for: provider) } }
                        Button(LuskoClipStrings.cancel, role: .cancel) {}
                    } message: {
                        Text(provider.kind == .claudeCLI ? LuskoClipStrings.aiConsentClaudeBody
                             : LuskoClipStrings.aiConsentBody(provider: provider.title, destination: ai.destination))
                    }
            }
        }
    }

    // MARK: Collections

    private var collectionsSection: some View {
        Section(LuskoClipStrings.settingsCollections) {
            HStack {
                Button(LuskoClipStrings.exportCollections) { chooseExport() }.disabled(!running)
                Button(LuskoClipStrings.importCollections) { chooseImport() }.disabled(!running)
            }
            note(collectionsNote ?? LuskoClipStrings.collectionsNote)
        }
    }

    private func chooseExport() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = LuskoClipStrings.exportFileName
        panel.allowedContentTypes = [.json]
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated {
                actions.exportCollections(to: url) { worked in
                    collectionsNote = worked ? LuskoClipStrings.exported(url.lastPathComponent) : LuskoClipStrings.exportFailed
                }
            }
        }
    }

    private func chooseImport() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated {
                actions.importCollections(from: url) { result in
                    collectionsNote = result.map(LuskoClipStrings.imported) ?? LuskoClipStrings.importFailed
                }
            }
        }
    }
}

/// The tabs. Eight names need more room than the Settings window leaves the page at its usual width, and a page wider than its column is cut on both sides under the sidebar, so the
/// segments shrink and then give way to a menu, as the Dynamic Island's do.
private struct LuskoClipSettingsTabRow: View {
    @Binding var tab: LuskoClipSettingsTab

    var body: some View {
        ViewThatFits(in: .horizontal) {
            LuskoClipSettingsSegments(tab: $tab, size: .regular)
            LuskoClipSettingsSegments(tab: $tab, size: .small)
            Picker(LuskoClipStrings.title, selection: $tab) {
                ForEach(LuskoClipSettingsTab.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
        }
    }
}

/// The system's segments, each as wide as its word. SwiftUI's segmented picker makes all of them as wide as the longest, which takes 664 points at the small size where these take 512.
private struct LuskoClipSettingsSegments: NSViewRepresentable {
    @Binding var tab: LuskoClipSettingsTab
    let size: NSControl.ControlSize

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(labels: LuskoClipSettingsTab.allCases.map(\.title), trackingMode: .selectOne, target: context.coordinator, action: #selector(Coordinator.changed(_:)))
        control.segmentDistribution = .fit
        control.controlSize = size
        control.font = .systemFont(ofSize: NSFont.systemFontSize(for: size))
        control.setContentHuggingPriority(.required, for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        control.setAccessibilityLabel(LuskoClipStrings.title)
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.tab = $tab
        control.selectedSegment = LuskoClipSettingsTab.allCases.firstIndex(of: tab) ?? 0
    }

    final class Coordinator: NSObject {
        var tab: Binding<LuskoClipSettingsTab>?

        @objc func changed(_ control: NSSegmentedControl) {
            tab?.wrappedValue = LuskoClipSettingsTab.allCases[control.selectedSegment]
        }
    }
}

/// How something outside the page opens it on one tab: the ⋯ menu's All Shortcuts, and a color's Customize Formats.
@MainActor
final class LuskoClipSettingsNavigation: ObservableObject {
    static let shared = LuskoClipSettingsNavigation()
    @Published var requested: LuskoClipSettingsTab?
}

/// The small panel section (§12.3): how much is here, the one button that matters, and the review queue when anything is waiting.
struct LuskoClipPanelSection: View {
    @ObservedObject private var service = LuskoClipService.shared

    private var failure: String? {
        if case .failed(let why) = service.phase { return why }
        return nil
    }

    var body: some View {
        LuskoClipPanelBody(items: service.status.inHistory, review: service.status.reviewItems, running: service.phase == .running, failure: failure,
                           open: { service.showWindow(trigger: "panel") }, openReview: { service.openReview(trigger: "panel") })
            .onAppear { service.refreshStatus() }
    }
}

struct LuskoClipPanelBody: View {
    let items: Int
    let review: Int
    let running: Bool
    let failure: String?
    let open: () -> Void
    let openReview: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(LuskoClipStrings.itemCount(items)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            Button(action: open) {
                Label(LuskoClipStrings.open, systemImage: "list.bullet.clipboard").frame(maxWidth: .infinity)
            }
            .disabled(!running)
            if review > 0 {
                Button(action: openReview) {
                    Label(LuskoClipStrings.readyToReviewCount(review), systemImage: "tray.full").frame(maxWidth: .infinity)
                }
                .disabled(!running)
            }
            if let failure {
                Text(failure).font(.caption).foregroundStyle(LuskoClipTheme.amber).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
