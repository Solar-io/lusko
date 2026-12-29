// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Workbench's two side panes (docs/lusko/WPN-FILER-REBUILD.md §0.8). APP-ONLY. Left, everything a run is set up with: every model and budget is a control here,
// and each limit is a number he can change, up to its real ceiling. Right, what happened: the record, the exact request with its pictures, the exact reply with
// what the checks said, tokens and time.

import AppKit
import SwiftUI

// MARK: - setup

struct FilerBenchSetupPane: View {
    @ObservedObject var bench: FilerWorkbenchModel
    @ObservedObject var service: FilerService
    @Binding var editingPrompt: Bool
    @State private var moreReading = false
    @State private var moreOrganizing = false

    private enum Source: Equatable { case folder, files }

    private var source: Source { sourceChoice ?? (bench.setup.folder.isEmpty && !bench.setup.files.isEmpty ? .files : .folder) }
    @State private var sourceChoice: Source?

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    filesBlock
                    outputBlock
                    promptBlock
                    modelsBlock
                    numbersBlock(LuskoToolWords.text("Reading depth"), section: .reading, more: .readingMore, open: $moreReading, lead: AnyView(depthControl))
                    numbersBlock(LuskoToolWords.text("Organizing"), section: .organizing, more: .organizingMore, open: $moreOrganizing, lead: AnyView(EmptyView()))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
            }
            estimateFoot
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(LuskoToolWords.text("Setup"))
        .accessibilityIdentifier(FilerIdentifiers.benchSetup)
    }

    private func block<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            FilerInspectorLabel(title)
            content()
        }
    }

    private func chooseChip(symbol: String, text: String, placeholder: Bool, identifier: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            FilerChip(symbol: symbol, text: text, dimmed: placeholder, wide: true)
        }
        .buttonStyle(.plain)
        .help(text)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).filerLines(16, size: 12).foregroundStyle(FilerTheme.t3).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: files and output

    private var filesBlock: some View {
        block(LuskoToolWords.text("Files")) {
            FilerSegmented(items: [.init(value: Source.folder, label: LuskoToolWords.text("A folder"), identifier: "filer.bench.source.folder"), .init(value: Source.files, label: LuskoToolWords.text("Some files"), identifier: "filer.bench.source.files")],
                           selected: source, label: LuskoToolWords.text("What to read"), pad: 10) { sourceChoice = $0 }
            if source == .folder {
                chooseChip(symbol: "folder", text: bench.setup.folder.isEmpty ? FilerStrings.chooseEllipsis : bench.setup.folder, placeholder: bench.setup.folder.isEmpty,
                           identifier: FilerIdentifiers.benchSource, label: LuskoToolWords.text("Folder to read")) {
                    FilerFolderPanel.choose(message: LuskoToolWords.text("Choose a folder to read. Nothing in it moves."), service: service) { bench.chooseFolder($0) }
                }
            } else {
                chooseChip(symbol: "doc.on.doc", text: bench.setup.files.isEmpty ? FilerStrings.chooseEllipsis : FilerBenchLook.plural(bench.setup.files.count, "file"), placeholder: bench.setup.files.isEmpty,
                           identifier: FilerIdentifiers.benchChooseFiles, label: LuskoToolWords.text("Files to read"), action: chooseFiles)
            }
            if bench.setup.hasSource {
                note(bench.setup.folder.isEmpty ? LuskoToolWords.text("As chosen.") : String(format: LuskoToolWords.text("%@, every level."), "\(FilerBenchLook.plural(bench.fileList.count, "file"))"))
            }
        }
    }

    private func chooseFiles() {
        if !service.devChosenFiles.isEmpty { bench.chooseFiles(service.devChosenFiles); return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = LuskoToolWords.text("Choose")
        panel.message = LuskoToolWords.text("Choose sample files to read. Nothing moves.")
        let take: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK else { return }
            let paths = panel.urls.map(\.path)
            Task { @MainActor in bench.chooseFiles(paths) }
        }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: take) } else { panel.begin(completionHandler: take) }
    }

    private var outputBlock: some View {
        block(LuskoToolWords.text("Output")) {
            chooseChip(symbol: "folder", text: bench.setup.output.isEmpty ? FilerStrings.chooseEllipsis : bench.setup.output, placeholder: bench.setup.output.isEmpty,
                       identifier: FilerIdentifiers.benchOutput, label: LuskoToolWords.text("Output folder")) {
                FilerFolderPanel.choose(message: LuskoToolWords.text("Choose the output folder. Only its folder names are read; nothing is written."), service: service) { bench.chooseOutput($0) }
            }
            if !bench.outputNote.isEmpty { note(bench.outputNote) }
        }
    }

    // MARK: template and prompt

    private var templateName: String { bench.templates.first { $0.id == bench.setup.templateID }.map { LuskoToolWords.shownName($0.name) } ?? LuskoToolWords.text("None") }

    private var promptWords: String {
        guard let n = bench.setup.promptVersion else { return LuskoToolWords.text("Edited prompt") }
        return String(format: LuskoToolWords.text("Version %@"), "\(n)")
    }

    private var promptBlock: some View {
        block(LuskoToolWords.text("Prompt")) {
            FilerMenuChip(text: String(format: LuskoToolWords.text("Template: %@"), "\(templateName)"), identifier: FilerIdentifiers.benchTemplate, label: LuskoToolWords.text("Template")) {
                ForEach(bench.templates) { template in
                    Button(LuskoToolWords.shownName(template.name)) { bench.load(template: template.id) }
                }
            }
            HStack(spacing: 6) {
                FilerMenuChip(text: promptWords, identifier: FilerIdentifiers.benchPromptVersion, label: LuskoToolWords.text("Prompt version")) {
                    ForEach(bench.promptVersions.reversed(), id: \.n) { version in
                        Button(version.note.isEmpty ? String(format: LuskoToolWords.text("Version %@"), "\(version.n)") : String(format: LuskoToolWords.text("Version %@: %@"), "\(version.n)", LuskoToolWords.shownName(version.note))) { bench.chooseVersion(version.n) }
                    }
                }
                if bench.promptIsEdited { FilerStatusTag(text: LuskoToolWords.text("EDITED"), tone: .accent) }
                Button(LuskoToolWords.text("Edit")) { editingPrompt = true }
                    .buttonStyle(FilerPillButtonStyle(small: true))
                    .keyboardShortcut("e", modifiers: .command)
                    .help(LuskoToolWords.text("Change the prompt for the next run, without leaving this page."))
                    .accessibilityIdentifier(FilerIdentifiers.benchEditPrompt)
            }
            if bench.ruleCount > 0 {
                toggleRow(String(format: LuskoToolWords.text("Send my %@"), "\(FilerBenchLook.plural(bench.ruleCount, "rule"))"), on: bench.setup.ruleIDs != [], identifier: "filer.bench.rules") { bench.setRules(on: bench.setup.ruleIDs == []) }
            }
        }
    }

    // MARK: models

    private var providerName: String { bench.providerList.first { $0.id == bench.setup.providerID }.map { LuskoToolWords.text($0.title) } ?? LuskoToolWords.text("None") }

    private var modelsBlock: some View {
        block(LuskoToolWords.text("Models")) {
            FilerMenuChip(text: providerName, identifier: FilerIdentifiers.benchProvider, label: LuskoToolWords.text("Provider")) {
                ForEach(bench.providerList) { provider in
                    Button(LuskoToolWords.text(provider.title)) { bench.chooseProvider(provider.id) }
                }
            }
            FilerBenchModelRow(label: LuskoToolWords.text("Reading"), job: "read", bench: bench, value: Binding(get: { bench.setup.readModel }, set: { bench.setup.readModel = $0 }))
            FilerBenchModelRow(label: LuskoToolWords.text("Pictures"), job: "pictures", bench: bench, value: Binding(get: { bench.setup.pictureModel }, set: { bench.setup.pictureModel = $0 }))
            FilerBenchModelRow(label: LuskoToolWords.text("Organizing"), job: "organize", bench: bench, value: Binding(get: { bench.setup.organizeModel }, set: { bench.setup.organizeModel = $0 }))
            VStack(spacing: 6) {
                toggleRow(LuskoToolWords.text("Names and dates only"), on: bench.setup.read.namesOnly, identifier: "filer.bench.namesOnly") { bench.setup.read.namesOnly.toggle() }
                if bench.setup.read.namesOnly {
                    note(LuskoToolWords.text("Nothing in any file is read or sent. The model sees each file's name, created and modified dates, and size."))
                }
                toggleRow(LuskoToolWords.text("Send pictures"), on: bench.setup.sendPictures && bench.mayUsePictures, enabled: bench.mayUsePictures, identifier: "filer.bench.pictures") { bench.setup.sendPictures.toggle() }
                toggleRow(LuskoToolWords.text("Send location"), on: bench.setup.read.sendLocation, identifier: "filer.bench.location") { bench.setup.read.sendLocation.toggle() }
                toggleRow(LuskoToolWords.text("Listen to speech in videos"), on: bench.setup.read.speech, identifier: "filer.bench.speech") { bench.setup.read.speech.toggle() }
                toggleRow(LuskoToolWords.text("Pick frames where the picture changes"), on: bench.setup.read.sceneFrames, identifier: "filer.bench.scenes") { bench.setup.read.sceneFrames.toggle() }
                toggleRow(LuskoToolWords.text("Web search and fetch"), on: bench.setup.read.webTools && bench.setup.organize.webTools, identifier: "filer.bench.web") {
                    let next = !(bench.setup.read.webTools && bench.setup.organize.webTools)
                    bench.setup.read.webTools = next
                    bench.setup.organize.webTools = next
                }
            }
            .padding(.top, 3)
            if !bench.mayUsePictures, !bench.setup.providerID.isEmpty {
                note(LuskoToolWords.text("This provider has no picture consent. Turn it on in Lusko settings, AI Models."))
            }
        }
        .onAppear { bench.loadModels() }
        .onChange(of: bench.setup.providerID) { _, _ in bench.loadModels() }
    }

    private func toggleRow(_ label: String, on: Bool, enabled: Bool = true, identifier: String, action: @escaping () -> Void) -> some View {
        HStack {
            Text(label).font(.system(size: 12)).foregroundStyle(enabled ? FilerTheme.t2 : FilerTheme.t3)
            Spacer(minLength: 0)
            FilerSwitch(on: on, label: label, identifier: identifier, action: action).disabled(!enabled).opacity(enabled ? 1 : 0.5)
        }
    }

    // MARK: numbers

    private var depthControl: some View {
        HStack(spacing: 6) {
            FilerSegmented(items: FilerDeepReadSettings.presetNames.map { .init(value: $0, label: LuskoToolWords.text($0.prefix(1).uppercased() + $0.dropFirst()), identifier: FilerIdentifiers.benchDepth + ".\($0)") },
                           selected: bench.setup.read.presetName, label: LuskoToolWords.text("Reading depth"), pad: 9) { bench.applyDepth($0) }
            if bench.setup.read.presetName == FilerDeepReadSettings.customPreset { FilerStatusTag(text: LuskoToolWords.text("CUSTOM")) }
        }
    }

    private func numbersBlock(_ title: String, section: FilerBenchNumber.Section, more: FilerBenchNumber.Section, open: Binding<Bool>, lead: AnyView) -> some View {
        block(title) {
            lead
            ForEach(FilerBenchNumber.numbers(section)) { number in FilerNumberRow(number: number, value: number.get(bench.setup)) { bench.setNumber(number, $0) } }
            Button {
                open.wrappedValue.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: open.wrappedValue ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold)).frame(width: 10)
                    Text(LuskoToolWords.text("More")).font(.system(size: 12))
                }
                .foregroundStyle(FilerTheme.t2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(format: LuskoToolWords.text("More %@ settings"), "\(title.lowercased())"))
            .accessibilityValue(open.wrappedValue ? LuskoToolWords.sense("Open", "state") : LuskoToolWords.text("Closed"))
            .accessibilityIdentifier("filer.bench.more.\(title.lowercased())")
            if open.wrappedValue {
                ForEach(FilerBenchNumber.numbers(more)) { number in FilerNumberRow(number: number, value: number.get(bench.setup)) { bench.setNumber(number, $0) } }
            }
        }
    }

    // MARK: the foot

    private var estimateFoot: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let blocked = bench.blocked, !bench.isRunning {
                Text(blocked).font(.system(size: 12)).filerLines(16, size: 12).foregroundStyle(FilerTheme.t2).fixedSize(horizontal: false, vertical: true)
                if bench.blockedByProvider {
                    Button(LuskoToolWords.text("Open AI Models")) { LuskoAIModelsRoute.open() }
                        .buttonStyle(FilerLinkButtonStyle())
                        .accessibilityIdentifier("filer.bench.openSettings")
                }
            } else {
                Text(bench.estimate.line)
                    .font(.system(size: 12))
                    .filerLines(16, size: 12)
                    .monospacedDigit()
                    .foregroundStyle(FilerTheme.t2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(FilerIdentifiers.benchEstimate)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rectangle().fill(FilerTheme.hair).frame(height: 1) }
    }
}

private struct FilerBenchModelRow: View {
    let label: String
    let job: String
    @ObservedObject var bench: FilerWorkbenchModel
    @Binding var value: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text(label).font(.system(size: 12)).foregroundStyle(FilerTheme.t2).frame(width: 66, alignment: .leading)
            HStack(spacing: 0) {
                TextField("", text: $value)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .focused($focused)
                    .padding(.leading, 8)
                    .accessibilityLabel(String(format: LuskoToolWords.text("Model for %@"), "\(label.lowercased())"))
                    .accessibilityIdentifier(FilerIdentifiers.benchModel(job))
                if !bench.knownModels.isEmpty {
                    Menu {
                        ForEach(bench.knownModels, id: \.self) { name in Button(name) { value = name } }
                    } label: {
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(FilerTheme.t3).frame(width: 20, height: 24).contentShape(Rectangle())
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel(String(format: LuskoToolWords.text("Choose a model for %@"), "\(label.lowercased())"))
                }
            }
            .frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(FilerTheme.ctl))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(focused ? FilerTheme.acc : .clear, lineWidth: 1))
        }
    }
}

/// A budget, typed. It says its reason on hover and takes any value up to its real ceiling. Workbench and Templates share it.
struct FilerNumberRow: View {
    let number: FilerBenchNumber
    let value: Int
    let commit: (Int) -> Void
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text(number.label).font(.system(size: 12)).foregroundStyle(FilerTheme.t2).lineLimit(1).help(number.help)
            Spacer(minLength: 0)
            TextField("", text: $draft)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .focused($focused)
                .padding(.horizontal, 7)
                .frame(width: 76, height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(FilerTheme.ctl))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(focused ? FilerTheme.acc : .clear, lineWidth: 1))
                .onSubmit(save)
                .onChange(of: focused) { _, now in if !now { save() } }
                .onAppear(perform: load)
                .onChange(of: value) { _, _ in if !focused { load() } }
                .help(number.help)
                .accessibilityLabel(number.label)
                .accessibilityIdentifier(FilerIdentifiers.benchNumber(number.id))
        }
    }

    private func load() { draft = value.formatted() }

    private func save() {
        let digits = draft.filter(\.isNumber)
        if let typed = Int(digits), typed != value { commit(typed) }
        load()
    }
}

// MARK: - detail

struct FilerBenchDetailPane: View {
    @ObservedObject var bench: FilerWorkbenchModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                FilerSegmented(items: FilerWorkbenchModel.Detail.allCases.map { .init(value: $0, label: $0.label, identifier: FilerIdentifiers.benchTab($0.rawValue)) }, selected: bench.detail, label: LuskoToolWords.text("Detail"), pad: 11) { bench.detail = $0 }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 8)
            Rectangle().fill(FilerTheme.hair).frame(height: 1)
            Group {
                switch bench.detail {
                case .record: FilerBenchRecordTab(bench: bench)
                case .request: FilerBenchCallTab(bench: bench, reply: false)
                case .reply: FilerBenchCallTab(bench: bench, reply: true)
                case .cost: FilerBenchCostTab(bench: bench)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(LuskoToolWords.text("Details"))
        .accessibilityIdentifier(FilerIdentifiers.benchDetail)
    }
}

private struct FilerBenchEmptyLine: View {
    let text: String

    var body: some View {
        Text(text).font(.system(size: 12.5)).foregroundStyle(FilerTheme.t2).multilineTextAlignment(.center).frame(maxWidth: .infinity, maxHeight: .infinity).padding(.horizontal, 20)
    }
}

private struct FilerBenchRecordTab: View {
    @ObservedObject var bench: FilerWorkbenchModel

    var body: some View {
        if let row = bench.selectedRow {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.name).font(.system(size: 13, weight: .semibold)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        if row.isRenamed {
                            Text(String(format: LuskoToolWords.text("Would become %@"), "\(row.newName)")).font(.system(size: 12)).foregroundStyle(FilerTheme.t2).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if row.planned {
                        section(LuskoToolWords.text("Why")) {
                            if let problem = row.problem { FilerInlineNotice(text: problem) }
                            Text(row.why.isEmpty ? LuskoToolWords.text("No reason was given.") : row.why).font(.system(size: 12.5)).filerLines(17, size: 12.5).foregroundStyle(row.why.isEmpty ? FilerTheme.t3 : FilerTheme.t1).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if let record = bench.record {
                        section(LuskoToolWords.text("What Filer read")) {
                            Text(recordWords(record)).font(.system(size: 12.5)).filerLines(17, size: 12.5).foregroundStyle(record.text.isEmpty ? FilerTheme.t3 : FilerTheme.t1).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                        if !record.date.isEmpty {
                            section(LuskoToolWords.text("Best date")) {
                                Text(record.dateFrom.isEmpty ? record.date : String(format: LuskoToolWords.text("%@, from %@"), "\(record.date)", "\(record.dateFrom)")).font(.system(size: 12.5)).monospacedDigit().textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        if !record.attention.isEmpty {
                            section(LuskoToolWords.text("Worth attention")) {
                                ForEach(Array(record.attention.enumerated()), id: \.offset) { _, item in
                                    Text(item).font(.system(size: 12.5)).filerLines(17, size: 12.5).foregroundStyle(FilerTheme.warn).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        if !record.facts.isEmpty {
                            section(LuskoToolWords.text("Facts sent")) {
                                Text(record.facts).font(.system(size: 12)).filerLines(16, size: 12).foregroundStyle(FilerTheme.t2).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    } else if !bench.isRunning {
                        Text(row.readWords).font(.system(size: 12.5)).foregroundStyle(FilerTheme.t2)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            FilerBenchEmptyLine(text: LuskoToolWords.text("Select a file to see what Filer read."))
        }
    }

    private func recordWords(_ record: FilerRecord) -> String {
        if !record.text.isEmpty { return record.text }
        return record.readNote.isEmpty ? LuskoToolWords.text("Only the name went to the model.") : LuskoToolWords.stored(record.readNote)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            FilerInspectorLabel(title)
            content()
        }
    }
}

/// The Request and Reply tabs: the calls this file or run made, one chosen, and that call exactly as it went or came back. The text is read when a call is opened, because
/// one request can be hundreds of kilobytes.
private struct FilerBenchCallTab: View {
    @ObservedObject var bench: FilerWorkbenchModel
    let reply: Bool
    @State private var shownID: Int64?
    @State private var text = ""

    private func stageWord(_ call: FilerCallRow) -> String {
        switch call.stage {
        case "read": return LuskoToolWords.text("Read")
        case "organize": return LuskoToolWords.text("Organize")
        case "repair": return LuskoToolWords.text("Repair")
        default: return call.stage
        }
    }

    private func isCurrent(_ call: FilerCallRow) -> Bool { call.id == bench.shownCall?.id }

    var body: some View {
        if let call = bench.shownCall {
            VStack(alignment: .leading, spacing: 0) {
                let offered = bench.offeredCalls
                if offered.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(offered, id: \.id) { item in
                                Button {
                                    bench.selectedCallID = item.id
                                } label: {
                                    Text(item.runID == bench.run?.id ? stageWord(item) : String(format: LuskoToolWords.text("%@, run %@"), "\(stageWord(item))", "\(item.runID ?? 0)"))
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(isCurrent(item) ? FilerTheme.acct : FilerTheme.t2)
                                        .padding(.horizontal, 8)
                                        .frame(height: 22)
                                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(isCurrent(item) ? FilerTheme.sel : FilerTheme.ctl))
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 12)
                    }
                    .padding(.top, 8)
                }
                HStack(spacing: 8) {
                    Text(summary(call)).font(.system(size: 12)).monospacedDigit().foregroundStyle(FilerTheme.t3).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                    Button(LuskoToolWords.text("Copy")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                    }
                    .buttonStyle(FilerLinkButtonStyle())
                    .accessibilityIdentifier("filer.bench.copy")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                if reply {
                    FilerBenchChecks(bench: bench, call: call)
                } else if !call.pictures.isEmpty {
                    FilerBenchPictures(bench: bench, names: call.pictures)
                }
                FilerCodeTextView(text: shownID == call.id ? text : "", identifier: reply ? "filer.bench.reply" : "filer.bench.request")
            }
            .task(id: call.id) {
                guard let full = await bench.fullCall(call.id) else { return }
                text = words(full)
                shownID = call.id
            }
        } else {
            FilerBenchEmptyLine(text: emptyWords)
        }
    }

    private var emptyWords: String {
        if bench.isRunning { return LuskoToolWords.text("The run is still going.") }
        if bench.selectedRow != nil { return LuskoToolWords.text("No kept call for this file. It was read in a run that is no longer kept.") }
        return bench.run == nil ? LuskoToolWords.text("Nothing has run yet.") : LuskoToolWords.text("No call was kept for this run.")
    }

    private func words(_ call: FilerCallRow) -> String {
        if reply { return call.reply.isEmpty ? (call.error.isEmpty ? LuskoToolWords.text("(no reply)") : String(format: LuskoToolWords.text("(no reply: %@)"), "\(call.error)")) : call.reply }
        return FilerCallView(request: call.request).shown
    }

    private func summary(_ call: FilerCallRow) -> String {
        var parts = [call.model]
        if let tokens = call.tokensIn { parts.append("\(tokens.formatted()) in") }
        if let tokens = call.tokensOut { parts.append("\(tokens.formatted()) out") }
        parts.append(FilerBenchLook.duration(call.elapsed))
        return parts.joined(separator: " · ")
    }
}

/// What the validator said about this row: the part of a reply a person cannot read off the reply.
private struct FilerBenchChecks: View {
    @ObservedObject var bench: FilerWorkbenchModel
    let call: FilerCallRow

    var body: some View {
        if let row = bench.selectedRow, row.planned, call.stage != "read" {
            Group {
                if let problem = row.problem {
                    FilerInlineNotice(text: String(format: LuskoToolWords.text("Refused: %@"), "\(problem)"))
                } else {
                    Text(row.doing == .place ? LuskoToolWords.text("Passed the checks: the place, every folder name and the file name are usable.") : LuskoToolWords.text("This answer leaves the file for you."))
                        .font(.system(size: 12))
                        .filerLines(16, size: 12)
                        .foregroundStyle(FilerTheme.t2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
        }
    }
}

private struct FilerBenchPictures: View {
    @ObservedObject var bench: FilerWorkbenchModel
    let names: [String]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(names, id: \.self) { name in
                    if let image = bench.picture(name) { FilerBenchPictureTile(image: image) }
                }
            }
            .padding(.horizontal, 12)
        }
        .padding(.bottom, 6)
    }
}

/// A picture exactly as it was sent. Click it to see it large enough to read.
private struct FilerBenchPictureTile: View {
    let image: NSImage
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 72, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(FilerTheme.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(LuskoToolWords.text("Show this picture larger"))
        .accessibilityLabel(LuskoToolWords.text("A picture sent with this request"))
        .popover(isPresented: $open, arrowEdge: .leading) {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).frame(maxWidth: 560, maxHeight: 560).padding(8)
        }
    }
}

private struct FilerBenchCostTab: View {
    @ObservedObject var bench: FilerWorkbenchModel

    private var tools: [String] {
        bench.calls.flatMap { call -> [String] in
            guard let value = try? JSONDecoder().decode(LuskoJSONValue.self, from: Data(call.tools.utf8)) else { return [] }
            return (value.arrayValue ?? []).compactMap { $0["name"]?.stringValue }
        }
    }

    var body: some View {
        if bench.run == nil {
            FilerBenchEmptyLine(text: LuskoToolWords.text("Nothing has run yet."))
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let call = bench.selectedRow.flatMap({ row in bench.fileCalls.first { $0.stage == "read" && $0.runID == bench.run?.id && $0.fileIDs.contains(String(row.id)) } }) {
                        VStack(alignment: .leading, spacing: 4) {
                            FilerInspectorLabel(LuskoToolWords.text("This file's read"))
                            HStack(spacing: 16) {
                                FilerBenchFact(label: LuskoToolWords.text("Tokens in"), value: (call.tokensIn ?? 0).formatted())
                                FilerBenchFact(label: LuskoToolWords.text("Tokens out"), value: (call.tokensOut ?? 0).formatted())
                                FilerBenchFact(label: LuskoToolWords.text("Time"), value: FilerBenchLook.duration(call.elapsed))
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        FilerInspectorLabel(LuskoToolWords.text("This run, by pass"))
                        ForEach(FilerPassTotals.all(bench.calls)) { pass in
                            HStack(spacing: 8) {
                                Text(pass.title).font(.system(size: 12.5)).frame(width: 74, alignment: .leading)
                                Text(FilerBenchLook.plural(pass.requests, "request")).font(.system(size: 12)).monospacedDigit().foregroundStyle(FilerTheme.t2)
                                Spacer(minLength: 0)
                                Text(String(format: LuskoToolWords.text("%@ in, %@ out"), pass.tokensIn.formatted(), pass.tokensOut.formatted()) + "").font(.system(size: 12)).monospacedDigit().foregroundStyle(FilerTheme.t2)
                                Text(FilerBenchLook.duration(pass.seconds)).font(.system(size: 12)).monospacedDigit().foregroundStyle(FilerTheme.t3)
                            }
                        }
                        if FilerPassTotals.all(bench.calls).isEmpty {
                            Text(LuskoToolWords.text("No request was made.")).font(.system(size: 12.5)).foregroundStyle(FilerTheme.t3)
                        }
                    }
                    if !tools.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            FilerInspectorLabel(LuskoToolWords.text("Web tools used"))
                            Text(FilerBenchLook.plural(tools.count, "time")).font(.system(size: 12.5)).monospacedDigit()
                        }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        FilerInspectorLabel(LuskoToolWords.text("Every call")).padding(.bottom, 2)
                        ForEach(bench.calls, id: \.id) { call in
                            Button { bench.open(call: call) } label: {
                                HStack(spacing: 8) {
                                    Text(call.stage.prefix(1).uppercased() + call.stage.dropFirst()).font(.system(size: 12))
                                    Text(call.fileIDs.count == 1 ? (bench.rows.first { String($0.id) == call.fileIDs[0] }?.name ?? "") : FilerBenchLook.plural(call.fileIDs.count, "file"))
                                        .font(.system(size: 12)).foregroundStyle(FilerTheme.t2).lineLimit(1).truncationMode(.middle)
                                    Spacer(minLength: 0)
                                    Text((call.tokensIn ?? 0).formatted()).font(.system(size: 12)).monospacedDigit().foregroundStyle(FilerTheme.t3)
                                }
                                .frame(height: 20)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
