// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Templates (docs/lusko/WPN-FILER-REBUILD.md §0.6). APP-ONLY. It draws `FilerTemplatesModel`. A template is what a folder runs with: the list on the left, one template on the
// right, and every number in it is the same control Workbench has. Every accepted edit is saved at once; nothing is read or moved from here.

import SwiftUI

struct FilerTemplatesView: View {
    @ObservedObject var templates: FilerTemplatesModel
    @ObservedObject var service: FilerService

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(FilerTheme.hair).frame(height: 1)
            HStack(spacing: 0) {
                list
                    .frame(width: 216)
                    .background(FilerTheme.pane)
                    .overlay(alignment: .trailing) { Rectangle().fill(FilerTheme.hair).frame(width: 1) }
                if let template = templates.selected {
                    FilerTemplateForm(template: template, templates: templates, service: service)
                        .id(template.id)
                        .frame(maxWidth: .infinity)
                } else {
                    Text("No template yet. Save one from Workbench.")
                        .font(.system(size: 13))
                        .foregroundStyle(FilerTheme.t2)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityIdentifier(FilerPage.templates.emptyID)
                }
            }
            FilerStatusLine(service: service)
        }
        .onDisappear { templates.clearNotice() }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(FilerPage.templates.title)
                .font(.system(size: 15, weight: .semibold))
                .accessibilityIdentifier(FilerIdentifiers.title)
            if let notice = templates.notice {
                FilerInlineNotice(text: notice, identifier: FilerIdentifiers.templatesNotice).lineLimit(2)
            } else {
                Text("What a folder runs with.")
                    .font(.system(size: 12))
                    .foregroundStyle(FilerTheme.t2)
                    .lineLimit(1)
                    .accessibilityIdentifier(FilerIdentifiers.subtitle)
            }
            Spacer(minLength: 8)
            Button("Duplicate") { templates.duplicateSelected() }
                .buttonStyle(FilerPillButtonStyle())
                .disabled(templates.selected == nil)
                .accessibilityIdentifier(FilerIdentifiers.templatesDuplicate)
            Button("Delete") { templates.deleteSelected() }
                .buttonStyle(FilerPillButtonStyle())
                .disabled(templates.selected == nil)
                .accessibilityIdentifier(FilerIdentifiers.templatesDelete)
            Button("Open in Workbench") { if let id = templates.selected?.id { service.openInWorkbench(template: id) } }
                .buttonStyle(FilerPillButtonStyle())
                .disabled(templates.selected == nil)
                .help("Loads this template into Workbench, to test it. Nothing moves.")
                .accessibilityIdentifier(FilerIdentifiers.templatesWorkbench)
        }
        .padding(.leading, 14)
        .padding(.trailing, 12)
        .frame(height: 52)
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(templates.templates) { template in
                    Button { templates.select(template.id) } label: { row(template) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(template.name)
                        .accessibilityAddTraits(template.id == templates.selected?.id ? .isSelected : [])
                        .accessibilityIdentifier(FilerIdentifiers.templateRow(template.id))
                }
            }
            .padding(8)
        }
        .accessibilityIdentifier(FilerIdentifiers.templatesList)
    }

    private func row(_ template: FilerTemplate) -> some View {
        let users = templates.folderNames(using: template.id)
        return VStack(alignment: .leading, spacing: 1) {
            Text(template.name).font(.system(size: 13, weight: .medium)).foregroundStyle(FilerTheme.t1).lineLimit(1).truncationMode(.tail)
            Text(users.isEmpty ? "No folder uses it" : users.joined(separator: ", ")).font(.system(size: 12)).foregroundStyle(FilerTheme.t3).lineLimit(1).truncationMode(.tail)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(template.id == templates.selected?.id ? FilerTheme.sel : .clear))
        .contentShape(Rectangle())
    }
}

/// One template, one section after another: what it sends, what it may do, where things go, who answers, how much it reads.
private struct FilerTemplateForm: View {
    let template: FilerTemplate
    @ObservedObject var templates: FilerTemplatesModel
    @ObservedObject var service: FilerService
    @State private var moreReading = false
    @State private var moreOrganizing = false

    /// The numbers are Workbench's own controls, which work on a setup.
    private var numbers: FilerWorkbenchSetup {
        var setup = FilerWorkbenchSetup()
        setup.read = template.read
        setup.organize = template.organize
        return setup
    }

    private func set(_ number: FilerBenchNumber, _ value: Int) {
        var setup = numbers
        number.apply(value, to: &setup)
        templates.update {
            $0.read = setup.read
            $0.organize = setup.organize
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                nameSection
                promptSection
                rulesSection
                actionsSection
                placesSection
                applySection
                modelsSection
                readingSection
                organizingSection
            }
            .padding(.bottom, 12)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(FilerIdentifiers.templatesForm)
    }

    private func section<Content: View>(_ title: String, _ note: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(FilerTheme.t2).frame(minHeight: 24, alignment: .leading)
                if let note {
                    Text(note).font(.system(size: 12)).filerLines(16, size: 12).foregroundStyle(FilerTheme.t3).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(width: 148, alignment: .leading)
            VStack(alignment: .leading, spacing: 7) { content() }
                .frame(maxWidth: 480, alignment: .leading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { Rectangle().fill(FilerTheme.hair).frame(height: 1) }
    }

    private func switchRow(_ label: String, on: Bool, identifier: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            FilerSwitch(on: on, label: label, identifier: identifier, action: action)
            Text(label).font(.system(size: 12.5)).foregroundStyle(FilerTheme.t1)
        }
    }

    private var nameSection: some View {
        section("Name") {
            FilerCommitField(value: template.name, label: "Template name", identifier: FilerIdentifiers.templatesName) { templates.setName($0) }
        }
    }

    // MARK: prompt and rules

    private var promptName: String { service.config.prompts.first { $0.id == template.prompt.id }?.name ?? template.prompt.id }

    private var promptSection: some View {
        section("Prompt", "A template that keeps to a version does not follow a new one.") {
            HStack(spacing: 8) {
                FilerMenuChip(text: promptName, identifier: FilerIdentifiers.templatesPrompt, label: "Prompt") {
                    ForEach(service.config.prompts) { prompt in
                        Button(prompt.name) { templates.update { $0.prompt = FilerTemplate.PromptRef(id: prompt.id) } }
                    }
                }
                .frame(maxWidth: 190)
                FilerMenuChip(text: template.prompt.version.map { "Keeps to version \($0)" } ?? "Follows the latest", identifier: FilerIdentifiers.templatesVersion, label: "Prompt version") {
                    Button("Follow the Latest") { templates.update { $0.prompt.version = nil } }
                    Divider()
                    ForEach(service.promptVersions(id: template.prompt.id).reversed(), id: \.n) { version in
                        Button(version.note.isEmpty ? "Version \(version.n)" : "Version \(version.n): \(version.note)") { templates.update { $0.prompt.version = version.n } }
                    }
                }
                .frame(maxWidth: 190)
            }
        }
    }

    private var rulesSection: some View {
        let all = service.config.rules
        return section("Rules", "A run with no rules still proposes for every file.") {
            switchRow("Every rule that is on", on: template.rules == nil, identifier: FilerIdentifiers.templatesAllRules) {
                templates.update { $0.rules = $0.rules == nil ? all.filter(\.on).map(\.id) : nil }
            }
            if let chosen = template.rules {
                if all.isEmpty {
                    Text("There are no rules yet.").font(.system(size: 12)).foregroundStyle(FilerTheme.t3)
                }
                ForEach(all) { rule in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        FilerCheckbox(on: chosen.contains(rule.id), label: rule.text, identifier: FilerIdentifiers.templatesRule(rule.id)) {
                            templates.update { template in
                                let current = template.rules ?? []
                                template.rules = current.contains(rule.id) ? current.filter { $0 != rule.id } : current + [rule.id]
                            }
                        }
                        Text(rule.text).font(.system(size: 12.5)).foregroundStyle(rule.on ? FilerTheme.t1 : FilerTheme.t3).lineLimit(2)
                    }
                }
            }
        }
    }

    // MARK: actions and places

    private var actionsSection: some View {
        section("Actions", "What the AI may do. Rules do not limit these.") {
            ForEach(Array(FilerActionRegistry.standard.kinds.enumerated()), id: \.offset) { _, kind in
                let on = template.actions.contains(kind.id)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    FilerCheckbox(on: on, label: kind.title, identifier: FilerIdentifiers.templatesAction(kind.id)) { templates.setKind(kind.id, on: !on) }
                    Text(kind.title).font(.system(size: 12.5, weight: .medium)).frame(width: 52, alignment: .leading)
                    Text(kind.note).font(.system(size: 12)).filerLines(16, size: 12).foregroundStyle(FilerTheme.t3).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !template.actions.contains(FilerFileAction.id) {
                FilerInlineNotice(text: "With File off, a file has nowhere to go, so every file waits for you.")
            }
            if template.actions.contains(FilerSyncNoteAction.id) {
                switchRow("In an Auto folder, make notes without asking", on: template.organize.autoNotes, identifier: FilerIdentifiers.templatesAutoNotes) { templates.update { $0.organize.autoNotes.toggle() } }
                if FilerService.syncAccount(config: service.config) == nil {
                    HStack(spacing: 8) {
                        Text("Filer is not signed in to the sync server yet, so notes wait.").font(.system(size: 12)).foregroundStyle(FilerTheme.t2)
                        Button("Open Filer Settings") { FilerFeature.openSettings(at: FilerNavigation.syncAnchor) }
                            .buttonStyle(FilerLinkButtonStyle())
                            .accessibilityIdentifier("filer.templates.openSettings")
                    }
                }
            }
        }
    }

    private var placesSection: some View {
        section("Places", "The only folders a run may put files in.") {
            if template.places.isEmpty {
                Text("No place yet. A run stops and asks for one.").font(.system(size: 12.5)).foregroundStyle(FilerTheme.t2).accessibilityIdentifier(FilerIdentifiers.templatesNoPlace)
            }
            ForEach(template.places, id: \.id) { place in
                HStack(spacing: 6) {
                    Text(place.id).font(.system(size: 12, design: .monospaced)).foregroundStyle(FilerTheme.t3).frame(width: 24, alignment: .leading)
                    FilerChip(symbol: "folder", text: place.path, wide: true)
                    Button {
                        templates.removePlace(place.id)
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .medium)).foregroundStyle(FilerTheme.t3).frame(width: 20, height: 24).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Remove this place")
                    .accessibilityLabel("Remove \(place.path)")
                    .accessibilityIdentifier(FilerIdentifiers.templatesPlaceRemove(place.id))
                }
            }
            Button("Add Place\u{2026}") {
                FilerFolderPanel.choose(message: "Choose a folder this template may put files in.", service: service) { templates.addPlace($0) }
            }
            .buttonStyle(FilerPillButtonStyle(small: true))
            .accessibilityIdentifier(FilerIdentifiers.templatesPlaceAdd)
            ForEach(templates.autoNotes(for: template), id: \.self) { note in FilerInlineNotice(text: note) }
        }
    }

    private var applySection: some View {
        section("When applied", "What Apply and Auto do with a file.") {
            FilerSegmented(items: [.init(value: "copy", label: "Copy", identifier: FilerIdentifiers.templatesApply("copy")), .init(value: "move", label: "Move", identifier: FilerIdentifiers.templatesApply("move"))],
                           selected: template.apply, label: "When applied", pad: 12) { word in templates.update { $0.apply = word } }
            Text(template.apply == "copy" ? "Copies each file to its place. The source stays as it is." : "Moves each file to its place.")
                .font(.system(size: 12)).foregroundStyle(FilerTheme.t2)
            switchRow("Write mapping.txt in the output folder", on: template.mapping, identifier: FilerIdentifiers.templatesMapping) { templates.update { $0.mapping.toggle() } }
        }
    }

    // MARK: models and budgets

    private var modelsSection: some View {
        let providers = service.config.ai.providers
        return section("Models", "Empty uses the provider's own model.") {
            FilerMenuChip(text: providers.first { $0.id == template.models.provider }?.title ?? "Filer's provider", identifier: FilerIdentifiers.templatesProvider, label: "Provider") {
                Button("Filer's Provider") { templates.update { $0.models.provider = "" } }
                ForEach(providers) { provider in
                    Button(provider.title) { templates.update { $0.models.provider = provider.id } }
                }
            }
            .frame(maxWidth: 240)
            modelField("Reading", template.models.read, "read") { value in templates.update { $0.models.read = value } }
            modelField("Pictures", template.models.readPictures, "pictures") { value in templates.update { $0.models.readPictures = value } }
            modelField("Organizing", template.models.organize, "organize") { value in templates.update { $0.models.organize = value } }
            switchRow("Send location", on: template.read.sendLocation, identifier: FilerIdentifiers.templatesLocation) { templates.update { $0.read.sendLocation.toggle() } }
            switchRow("Web search and fetch", on: template.read.webTools && template.organize.webTools, identifier: FilerIdentifiers.templatesWeb) {
                templates.update {
                    let next = !($0.read.webTools && $0.organize.webTools)
                    $0.read.webTools = next
                    $0.organize.webTools = next
                }
            }
        }
    }

    private func modelField(_ label: String, _ value: String, _ job: String, commit: @escaping (String) -> Void) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.system(size: 12)).foregroundStyle(FilerTheme.t2).frame(width: 70, alignment: .leading)
            FilerCommitField(value: value, label: "Model for \(label.lowercased())", identifier: FilerIdentifiers.templatesModel(job), commit: commit)
        }
    }

    private func numberRows(_ section: FilerBenchNumber.Section) -> some View {
        ForEach(FilerBenchNumber.numbers(section)) { number in
            FilerNumberRow(number: number, value: number.get(numbers)) { set(number, $0) }
        }
    }

    private func moreButton(_ title: String, open: Binding<Bool>) -> some View {
        Button {
            open.wrappedValue.toggle()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: open.wrappedValue ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold)).frame(width: 10)
                Text("More").font(.system(size: 12))
            }
            .foregroundStyle(FilerTheme.t2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("More \(title) settings")
        .accessibilityValue(open.wrappedValue ? "Open" : "Closed")
        .accessibilityIdentifier("filer.templates.more.\(title)")
    }

    private var readingSection: some View {
        section("Reading", "How much of each file goes to the model.") {
            HStack(spacing: 6) {
                FilerSegmented(items: FilerDeepReadSettings.presetNames.map { .init(value: $0, label: $0.prefix(1).uppercased() + $0.dropFirst(), identifier: FilerIdentifiers.templatesDepth($0)) },
                               selected: template.read.presetName, label: "Reading depth", pad: 10) { name in templates.update { $0.read = $0.read.applying(preset: name) } }
                if template.read.presetName == FilerDeepReadSettings.customPreset { FilerStatusTag(text: "CUSTOM") }
            }
            numberRows(.reading)
            switchRow("Listen to speech in videos", on: template.read.speech, identifier: FilerIdentifiers.templatesSpeech) { templates.update { $0.read.speech.toggle() } }
            switchRow("Pick frames where the picture changes", on: template.read.sceneFrames, identifier: FilerIdentifiers.templatesScenes) { templates.update { $0.read.sceneFrames.toggle() } }
            moreButton("reading", open: $moreReading)
            if moreReading {
                numberRows(.readingMore)
                HStack(spacing: 6) {
                    Text("Speech language").font(.system(size: 12)).foregroundStyle(FilerTheme.t2)
                    Spacer(minLength: 0)
                    FilerCommitField(value: template.read.speechLanguage, placeholder: "This Mac's own", label: "Speech language", identifier: FilerIdentifiers.templatesSpeechLanguage) { word in
                        templates.update { $0.read.speechLanguage = word.trimmingCharacters(in: .whitespacesAndNewlines) }
                    }
                    .frame(width: 120)
                }
                .help("The language spoken in a recording, as fr-FR or en-US.")
            }
        }
    }

    private var organizingSection: some View {
        section("Organizing", "What one pass over the set may use.") {
            FilerSegmented(items: [.init(value: FilerOrganizeSettings.everyLevel, label: "Every level", identifier: FilerIdentifiers.templatesScope(FilerOrganizeSettings.everyLevel)),
                                   .init(value: FilerOrganizeSettings.topLevel, label: "Top level only", identifier: FilerIdentifiers.templatesScope(FilerOrganizeSettings.topLevel))],
                           selected: template.organize.scope, label: "Which files a run covers", pad: 10) { word in templates.update { $0.organize.scope = word } }
            numberRows(.organizing)
            switchRow("Keep exact requests and replies for folder runs", on: template.organize.keepCalls, identifier: FilerIdentifiers.templatesKeepCalls) { templates.update { $0.organize.keepCalls.toggle() } }
            moreButton("organizing", open: $moreOrganizing)
            if moreOrganizing {
                numberRows(.organizingMore)
                switchRow("Merge folders that are the same thing in large sets", on: template.organize.tidyFolders, identifier: FilerIdentifiers.templatesTidy) { templates.update { $0.organize.tidyFolders.toggle() } }
            }
        }
    }
}

/// A text field that saves when it is left or Return is pressed, not on every key.
struct FilerCommitField: View {
    let value: String
    var placeholder = ""
    let label: String
    var identifier: String?
    let commit: (String) -> Void
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $draft, prompt: placeholder.isEmpty ? nil : Text(placeholder).foregroundStyle(FilerTheme.t3))
            .textFieldStyle(.plain)
            .font(.system(size: 12.5))
            .focused($focused)
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(FilerTheme.ctl))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(focused ? FilerTheme.acc : .clear, lineWidth: 1))
            .onAppear { draft = value }
            .onChange(of: value) { _, saved in if !focused { draft = saved } }
            .onChange(of: focused) { _, now in if !now, draft != value { commit(draft) } }
            .onSubmit { if draft != value { commit(draft) } }
            .accessibilityLabel(label)
            .accessibilityIdentifier(identifier ?? "")
    }
}
