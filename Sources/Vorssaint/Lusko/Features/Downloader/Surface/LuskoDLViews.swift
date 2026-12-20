// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, D3. The Downloader's menu bar panel section and Settings page as PRESENTATIONAL views
// (docs/lusko/WPI-DOWNLOADER.md §5 D3). APP-ONLY.
//
// These take a `LuskoDLPage` (decided by the pure `LuskoDLSurface`), the saved settings and a bag
// of closures. They read no singleton and start nothing; the live wiring is `LuskoDLSurface.swift`.
//
// LOOK. The first thing read is the add field: this is a tool you reach for with a link on the
// clipboard. Under it, one card per download: title, site and format, an outline status tag in
// Cloud Mount's tones, a thin bar with percent, and one line saying what is happening or what
// went wrong. Actions are small icon buttons with tooltips and spoken labels. One radius (8) for
// every card. Empty is one plain line.

import AppKit
import SwiftUI

struct LuskoDLActions {
    var add: (String) -> LuskoDLRejection? = { _ in nil }
    var perform: (LuskoDLRowAction, UUID) -> Void = { _, _ in }
    var setFormat: (LuskoDLFormatChoice) -> Void = { _ in }
    /// D5: any other saved default (profile, subtitles, embeds, engine auto-update).
    var change: (LuskoDLSettingChange) -> Void = { _ in }
    var checkEngine: () -> Void = {}
    /// Page resolver: opens the downloader's own browser window on a url so a login can be made once.
    var signIn: (URL) -> Void = { _ in }
    /// Page resolver: set after an opted-in page showed no video (it may want a login).
    var signInHint: () -> String? = { nil }
    var chooseFolder: () -> Void = {}
    var openFolder: () -> Void = {}
    var clearFinished: () -> Void = {}
    var openSettings: () -> Void = {}
}

enum LuskoDLMetrics {
    static let radius: CGFloat = 8
    static let panelRowLimit = 5
}

// MARK: - Add bar

/// The link field, Paste, the format picker, the folder and Download. `compact` is the panel's
/// two-line layout; the Settings page lays the same pieces out on one line.
struct LuskoDLAddBar: View {
    let settings: LuskoDLSettings
    let canAdd: Bool
    let actions: LuskoDLActions
    var compact = true

    @State private var text: String
    @State private var message: String?
    @FocusState private var focused: Bool

    /// `seed` pre-fills the field and its message; only the fixture renderer passes one.
    init(settings: LuskoDLSettings, canAdd: Bool, actions: LuskoDLActions, compact: Bool = true,
         seed: (text: String, message: String?)? = nil) {
        self.settings = settings
        self.canAdd = canAdd
        self.actions = actions
        self.compact = compact
        _text = State(initialValue: seed?.text ?? "")
        _message = State(initialValue: seed?.message)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                field
                pasteButton
                if !compact { formatMenu; optionsMenu; folderMenu; addButton }
            }
            if let message {
                Label(message, systemImage: "exclamationmark.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(LuskoCloudPalette.color(.critical))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
            }
            if compact {
                HStack(spacing: 6) {
                    formatMenu
                    optionsMenu
                    folderMenu
                    Spacer(minLength: 4)
                    addButton
                }
            }
        }
        .disabled(!canAdd)
    }

    private var field: some View {
        TextField(LuskoDLStrings.addPlaceholder, text: $text, prompt: Text(LuskoDLStrings.addPlaceholder))
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .font(.system(size: compact ? 12 : 13))
            .focused($focused)
            .onSubmit(submit)
            .onChange(of: text) { _, new in
                // Clear a shown error as soon as the text becomes a usable link, never nag mid-typing.
                if message != nil { message = LuskoDLSurface.addMessage(for: new, submitted: false) }
            }
            .accessibilityLabel(LuskoDLStrings.addPlaceholder)
    }

    private var pasteButton: some View {
        Button {
            if let pasted = NSPasteboard.general.string(forType: .string) {
                text = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
                message = LuskoDLSurface.addMessage(for: text, submitted: false)
            }
        } label: {
            Image(systemName: "doc.on.clipboard")
                .font(.system(size: 12))
        }
        .help(LuskoDLStrings.pasteButton)
        .accessibilityLabel(LuskoDLStrings.pasteButton)
    }

    private var formatMenu: some View {
        Menu {
            LuskoDLFormatItems(settings: settings, actions: actions)
        } label: {
            Label(settings.format.shortTitle,
                  systemImage: settings.format.isAudioOnly ? "music.note" : "film")
                .font(.system(size: 11.5))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(LuskoDLStrings.formatLabel + ": " + settings.format.title)
        .accessibilityLabel(LuskoDLStrings.formatLabel + ", " + settings.format.title)
    }

    /// D5: the output profile and extras, as toggles that take effect for the next download.
    private var optionsMenu: some View {
        let form = LuskoDLProfileForm.make(settings: settings)
        return Menu {
            LuskoDLOptionItems(settings: settings, actions: actions)
        } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 11.5))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(LuskoDLOptionStrings.optionsMenu + (form.summary.isEmpty ? "" : ": " + form.summary))
        .accessibilityLabel(LuskoDLOptionStrings.optionsMenu + (form.summary.isEmpty ? "" : ", " + form.summary))
    }

    private var folderMenu: some View {
        Menu {
            Button(LuskoDLStrings.chooseFolder, action: actions.chooseFolder)
            Button(LuskoDLStrings.actionTitle(.reveal), action: actions.openFolder)
        } label: {
            Label(LuskoDLSettings.folderName(settings.destination), systemImage: "folder")
                .font(.system(size: 11.5))
                .lineLimit(1)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(LuskoDLStrings.saveToLabel + " " + settings.displayDestination)
        .accessibilityLabel(LuskoDLStrings.saveToLabel + " " + settings.displayDestination)
    }

    private var addButton: some View {
        Button(LuskoDLStrings.addButton, action: submit)
            .buttonStyle(.luskoProminent)
            .controlSize(compact ? .small : .regular)
    }

    private func submit() {
        if let local = LuskoDLSurface.addMessage(for: text, submitted: true) {
            message = local
            return
        }
        if let rejection = actions.add(text) {
            message = rejection.message
            return
        }
        message = nil
        text = ""
    }
}

/// The format choices: the panel's add bar and the Downloader window's paste bar open the same menu.
struct LuskoDLFormatItems: View {
    let settings: LuskoDLSettings
    let actions: LuskoDLActions

    var body: some View {
        Picker(LuskoDLStrings.formatLabel, selection: Binding(
            get: { settings.format }, set: { actions.setFormat($0) })) {
            ForEach([LuskoDLFormatChoice.best, .height2160, .height1440, .height1080, .height720, .height480],
                    id: \.storageValue) { Text($0.title).tag($0) }
            Divider()
            ForEach([LuskoDLFormatChoice.audioM4A, .audioMP3, .audioOpus], id: \.storageValue) { Text($0.title).tag($0) }
        }
        .pickerStyle(.inline)
        .labelsHidden()
    }
}

/// D5: the output profile and extras as toggles that take effect for the next download. Shared by the add bar
/// and the window's paste bar.
struct LuskoDLOptionItems: View {
    let settings: LuskoDLSettings
    let actions: LuskoDLActions

    var body: some View {
        let form = LuskoDLProfileForm.make(settings: settings)
        if form.showsCompatible {
            Toggle(LuskoDLOptionStrings.compatibleLabel, isOn: Binding(
                get: { form.compatibleMP4 }, set: { actions.change(.compatibleMP4($0)) }))
        }
        if form.showsAudioQuality {
            Picker(LuskoDLOptionStrings.audioQualityLabel, selection: Binding(
                get: { form.audioQuality }, set: { actions.change(.audioQuality($0)) })) {
                ForEach(LuskoDLAudioQuality.allCases, id: \.storageValue) {
                    Text(LuskoDLOptionStrings.audioQualityTitle($0)).tag($0)
                }
            }
            .pickerStyle(.inline)
        }
        if form.showsSubtitles {
            Toggle(LuskoDLOptionStrings.subtitlesLabel + (form.subtitlesEnabled ? " (" + form.languagesText + ")" : ""),
                   isOn: Binding(get: { form.subtitlesEnabled }, set: { actions.change(.subtitles($0)) }))
        }
        Toggle(LuskoDLOptionStrings.embedThumbnailLabel, isOn: Binding(
            get: { form.embedThumbnail }, set: { actions.change(.embedThumbnail($0)) }))
        Toggle(LuskoDLOptionStrings.embedMetadataLabel, isOn: Binding(
            get: { form.embedMetadata }, set: { actions.change(.embedMetadata($0)) }))
    }
}

// MARK: - Pieces

/// A glyph tile, or the thumbnail when one exists on disk.
struct LuskoDLTile: View {
    let row: LuskoDLRow
    var size: CGFloat = 30

    var body: some View {
        Group {
            if let file = row.thumbnailFile, let image = NSImage(contentsOfFile: file) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Color.accentColor.opacity(0.12)
                    .overlay(Image(systemName: row.isAudio ? "music.note" : "film")
                        .font(.system(size: size * 0.42, weight: .medium))
                        .foregroundStyle(Color.accentColor))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.25, style: .continuous))
        .accessibilityHidden(true)
    }
}

struct LuskoDLActionButton: View {
    let action: LuskoDLRowAction
    let rowTitle: String
    let perform: () -> Void

    var body: some View {
        Button(action: perform) {
            Image(systemName: action.symbolName)
                .font(.system(size: 10.5, weight: .semibold))
                .frame(width: 22, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .help(action.title)
        .accessibilityLabel(action.title + ", " + rowTitle)
    }
}

/// One download. `carded` draws its own rounded card (the panel); the Settings page sits rows in
/// the Form's own card.
struct LuskoDLRowView: View {
    let row: LuskoDLRow
    let perform: (LuskoDLRowAction) -> Void
    var carded = true

    var body: some View {
        let content = VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 9) {
                LuskoDLTile(row: row)
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.title)
                        .font(.system(size: 12, weight: row.titleIsURL ? .regular : .semibold))
                        .lineLimit(row.titleIsURL ? 1 : 2)
                        .truncationMode(row.titleIsURL ? .middle : .tail)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(row.title)
                    if !row.source.isEmpty {
                        Text(row.source)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                LuskoCloudTagView(tag: row.tag)
            }

            if row.showsProgress {
                HStack(spacing: 8) {
                    if let fraction = row.fraction {
                        ProgressView(value: fraction)
                            .progressViewStyle(.linear)
                            .tint(row.tag.tone == .caution ? LuskoCloudPalette.color(.caution) : Color.accentColor)
                    } else {
                        ProgressView()
                            .progressViewStyle(.linear)
                    }
                    if let percent = row.percentText {
                        Text(percent)
                            .font(.system(size: 10.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 30, alignment: .trailing)
                    }
                }
                .controlSize(.small)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(row.percentText ?? row.tag.text)
            }

            HStack(alignment: .center, spacing: 2) {
                if let detail = row.detail {
                    Text(detail)
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(row.detailTone == .neutral ? Color.secondary
                                                                    : LuskoCloudPalette.color(row.detailTone))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                ForEach(row.actions, id: \.self) { action in
                    LuskoDLActionButton(action: action, rowTitle: row.title) { perform(action) }
                }
            }
        }

        if carded {
            content
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(LuskoWash(0.035),
                            in: RoundedRectangle(cornerRadius: LuskoDLMetrics.radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: LuskoDLMetrics.radius, style: .continuous)
                    .strokeBorder(LuskoTheme.hairline, lineWidth: 1))
        } else {
            content.padding(.vertical, 3)
        }
    }
}

struct LuskoDLEngineMissingView: View {
    var compact = true

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: compact ? 12 : 15, weight: .medium))
                .foregroundStyle(LuskoCloudPalette.color(.caution))
                .frame(width: compact ? 16 : 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(LuskoDLStrings.engineMissingTitle)
                    .font(.system(size: compact ? 11.5 : 13, weight: .semibold))
                Text(LuskoDLStrings.engineMissingDetail)
                    .font(.system(size: compact ? 10.5 : 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Panel section

struct LuskoDLPanelView: View {
    let page: LuskoDLPage
    let settings: LuskoDLSettings
    var actions = LuskoDLActions()
    /// Fixture renderer only: pre-fills the add field.
    var seed: (text: String, message: String?)?

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if page.availability == .engineMissing {
                LuskoDLEngineMissingView()
            } else {
                LuskoDLAddBar(settings: settings, canAdd: page.canAdd, actions: actions, seed: seed)
            }

            if let empty = page.emptyMessage {
                Text(empty)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            if !page.rows.isEmpty {
                HStack(spacing: 6) {
                    Text(page.headline)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    if page.finishedCount > 0 {
                        Button(LuskoDLStrings.clearFinished, action: actions.clearFinished)
                            .buttonStyle(.borderless)
                            .font(.system(size: 11))
                    }
                }
                ForEach(page.rows.prefix(LuskoDLMetrics.panelRowLimit)) { row in
                    LuskoDLRowView(row: row, perform: { actions.perform($0, row.id) })
                }
                if page.rows.count > LuskoDLMetrics.panelRowLimit {
                    Button(LuskoDLStrings.moreInSettings(page.rows.count - LuskoDLMetrics.panelRowLimit),
                           action: actions.openSettings)
                        .buttonStyle(.borderless)
                        .font(.system(size: 11))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Settings page

struct LuskoDLPageView: View {
    let page: LuskoDLPage
    let settings: LuskoDLSettings
    var engine = LuskoDLEngineSection.make(info: .unknown, autoCheck: true, engineAvailable: false, now: Date())
    var actions = LuskoDLActions()
    var integrations = LuskoDLIntegrationsModel.preview(
        token: "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef", clipboardEnabled: false)

    /// `.app` is the Downloader window (add bar and queue), `.settings` the Settings page (defaults, output,
    /// sign-in, engine, integrations), `.whole` both in one form.
    var part: LuskoAppPart = .whole

    var body: some View {
        let form = LuskoDLProfileForm.make(settings: settings)
        Form {
            if part.showsApp {
            Section {
                if page.availability == .engineMissing {
                    LuskoDLEngineMissingView(compact: false).padding(.vertical, 2)
                } else {
                    LuskoDLAddBar(settings: settings, canAdd: page.canAdd, actions: actions, compact: false)
                        .padding(.vertical, 2)
                }
            }
            }

            if part.showsSettings {
            Section {
                Picker(LuskoDLStrings.formatLabel, selection: Binding(
                    get: { settings.format }, set: { actions.setFormat($0) })) {
                    ForEach([LuskoDLFormatChoice.best, .height2160, .height1440, .height1080, .height720, .height480],
                            id: \.storageValue) { Text($0.title).tag($0) }
                    Divider()
                    ForEach([LuskoDLFormatChoice.audioM4A, .audioMP3, .audioOpus], id: \.storageValue) { Text($0.title).tag($0) }
                }
                LabeledContent(LuskoDLStrings.saveToLabel) {
                    HStack(spacing: 8) {
                        Image(systemName: "folder").foregroundStyle(.secondary)
                        Text(settings.displayDestination)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(settings.displayDestination)
                        Button(LuskoDLStrings.chooseFolder, action: actions.chooseFolder)
                    }
                }
            } header: {
                Text(LuskoDLStrings.defaultsSection)
            } footer: {
                Text(LuskoDLStrings.defaultsFootnote)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section {
                if form.showsCompatible {
                    Toggle(isOn: Binding(get: { form.compatibleMP4 }, set: { actions.change(.compatibleMP4($0)) })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(LuskoDLOptionStrings.compatibleLabel)
                            Text(LuskoDLOptionStrings.compatibleHelp)
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                if form.showsAudioQuality {
                    Picker(LuskoDLOptionStrings.audioQualityLabel, selection: Binding(
                        get: { form.audioQuality }, set: { actions.change(.audioQuality($0)) })) {
                        ForEach(LuskoDLAudioQuality.allCases, id: \.storageValue) {
                            Text(LuskoDLOptionStrings.audioQualityTitle($0)).tag($0)
                        }
                    }
                    Text(LuskoDLOptionStrings.audioNote)
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                if form.showsSubtitles {
                    Toggle(LuskoDLOptionStrings.subtitlesLabel, isOn: Binding(
                        get: { form.subtitlesEnabled }, set: { actions.change(.subtitles($0)) }))
                    if form.showsLanguages {
                        LuskoDLLanguagesField(text: form.languagesText) { actions.change(.subtitleLanguages($0)) }
                    }
                }
                Toggle(LuskoDLOptionStrings.embedThumbnailLabel, isOn: Binding(
                    get: { form.embedThumbnail }, set: { actions.change(.embedThumbnail($0)) }))
                Toggle(LuskoDLOptionStrings.embedMetadataLabel, isOn: Binding(
                    get: { form.embedMetadata }, set: { actions.change(.embedMetadata($0)) }))
            } header: {
                Text(LuskoDLOptionStrings.outputSection)
            }

            Section {
                Picker(LuskoDLLoginStrings.label, selection: Binding(
                    get: { settings.loginBrowser }, set: { actions.change(.loginBrowser($0)) })) {
                    Text(LuskoDLLoginStrings.none).tag(LuskoDLBrowser?.none)
                    Divider()
                    ForEach(LuskoDLBrowser.allCases, id: \.storageValue) { Text($0.title).tag(LuskoDLBrowser?.some($0)) }
                }
            } header: {
                Text(LuskoDLLoginStrings.sectionTitle)
            } footer: {
                Text(LuskoDLLoginStrings.note)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section {
                HStack {
                    if let hint = actions.signInHint() {
                        Text(hint)
                            .font(.system(size: 11))
                            .foregroundStyle(LuskoCloudPalette.color(.critical))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button(LuskoDLPageStrings.signInButton) {
                        if let url = URL(string: LuskoDLPageStrings.signInStartURL) { actions.signIn(url) }
                    }
                }
            } header: {
                Text(LuskoDLPageStrings.signInSection)
            } footer: {
                Text(LuskoDLPageStrings.signInNote)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section {
                LabeledContent(LuskoDLUpdateStrings.versionLabel) { Text(engine.versionLine).monospacedDigit() }
                LabeledContent(LuskoDLUpdateStrings.lastCheckLabel) {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(engine.lastCheckLine)
                        if let result = engine.resultLine {
                            Text(result)
                                .font(.system(size: 11))
                                .foregroundStyle(engine.resultIsFailure ? LuskoCloudPalette.color(.critical) : Color.secondary)
                                .multilineTextAlignment(.trailing)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                Toggle(LuskoDLUpdateStrings.autoCheckLabel, isOn: Binding(
                    get: { engine.autoCheck }, set: { actions.change(.autoUpdateEngine($0)) }))
                HStack {
                    Spacer()
                    Button(engine.checkTitle, action: actions.checkEngine).disabled(!engine.canCheck)
                }
            } header: {
                Text(LuskoDLUpdateStrings.engineSection)
            } footer: {
                Text(LuskoDLUpdateStrings.autoCheckFootnote)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            LuskoDLIntegrationsSections(model: integrations)
            }

            if part.showsApp, !page.rows.isEmpty || page.emptyMessage != nil {
            Section {
                if let empty = page.emptyMessage {
                    Text(empty).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                ForEach(page.rows) { row in
                    LuskoDLRowView(row: row, perform: { actions.perform($0, row.id) }, carded: false)
                }
            } header: {
                HStack {
                    Text(page.headline.isEmpty ? LuskoDLStrings.queueSection
                                               : LuskoDLStrings.queueSection + ": " + page.headline)
                    Spacer()
                    if page.finishedCount > 0 {
                        Button(LuskoDLStrings.clearFinished, action: actions.clearFinished)
                            .buttonStyle(.borderless)
                            .font(.system(size: 11))
                    }
                }
            }
            }
        }
        .formStyle(.mixer)
    }
}

/// D5. A text field that applies its value when Return is pressed or focus leaves, not on every
/// keystroke (each application rewrites config.json), and says which codes it could not use.
struct LuskoDLLanguagesField: View {
    let text: String
    let commit: (String) -> Void

    @State private var draft: String
    @FocusState private var focused: Bool

    init(text: String, commit: @escaping (String) -> Void) {
        self.text = text
        self.commit = commit
        _draft = State(initialValue: text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            LabeledContent(LuskoDLOptionStrings.subtitleLanguagesLabel) {
                TextField(LuskoDLOptionStrings.subtitleLanguagesLabel, text: $draft,
                          prompt: Text(LuskoDLOptionStrings.subtitleLanguagesPlaceholder))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 200)
                    .focused($focused)
                    .onSubmit { commit(draft) }
                    .onChange(of: focused) { _, now in if !now { commit(draft) } }
                    .accessibilityLabel(LuskoDLOptionStrings.subtitleLanguagesLabel)
            }
            if let message = LuskoDLProfileForm.languageMessage(for: draft) {
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(LuskoCloudPalette.color(.critical))
            } else {
                Text(LuskoDLOptionStrings.subtitlesHelp)
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onChange(of: text) { _, new in if !focused { draft = new } }
    }
}

/// The "Browser extension" and "Clipboard" sections of the Settings page.
struct LuskoDLIntegrationsSections: View {
    @ObservedObject var model: LuskoDLIntegrationsModel

    var body: some View {
        Section {
            LabeledContent(LuskoDLIntegrationStrings.tokenLabel) {
                Text(model.displayToken)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            HStack {
                if model.justCopied {
                    Text(LuskoDLIntegrationStrings.copied)
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                Button(LuskoDLIntakeStrings.resetToken, action: model.resetToken)
                Button(LuskoDLIntakeStrings.copyToken, action: model.copyToken)
            }
        } header: {
            Text(LuskoDLIntegrationStrings.extensionSection)
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(LuskoDLIntakeStrings.pairingDetail)
                Text(LuskoDLIntegrationStrings.extensionFootnote)
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }

        Section {
            Toggle(LuskoDLIntakeStrings.clipboardToggle, isOn: Binding(
                get: { model.clipboardEnabled }, set: { model.setClipboardEnabled($0) }))
        } header: {
            Text(LuskoDLIntegrationStrings.clipboardSection)
        } footer: {
            Text(LuskoDLIntegrationStrings.clipboardFootnote)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
