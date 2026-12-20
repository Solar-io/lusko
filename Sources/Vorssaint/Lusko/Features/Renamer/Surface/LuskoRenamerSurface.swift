// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Renamer, the surfaces: the `LuskoSettingsSurface` claim made good, the app window (`LuskoAppSurface`) and its
// views. APP-ONLY (the test glob does not descend into `Surface/`), so the claim is checked where it can be:
// `--config-validate` in the real app.
//
// Layout: the list of items on the left shows each original name beside its new name, in red with the reason
// when a name cannot be used. The rules are on the right, one card per step. The footer holds the summary, Undo
// and Rename; Rename is off while any row has a problem.

import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension LuskoRenamerFeature: LuskoSettingsSurface {
    @MainActor
    static func settingsView(instanceID: String) -> AnyView {
        AnyView(LuskoRenamerSettingsPage())
    }
}

extension LuskoRenamerFeature: LuskoAppSurface {
    @MainActor
    static func appView() -> AnyView {
        AnyView(LuskoRenamerWindowView())
    }
}

/// Renamer has nothing to set outside its window: the page says how it treats your files. Open is in the page header.
struct LuskoRenamerSettingsPage: View {
    var body: some View {
        LuskoAppNotePage(note: LuskoRenamerStrings.settingsNote)
    }
}

// MARK: - Window

struct LuskoRenamerWindowView: View {
    @ObservedObject private var model = LuskoRenamerModel.shared
    @State private var targeted = false

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            HStack(spacing: 0) {
                list
                Divider()
                LuskoRenamerRulesPanel(rules: $model.rules)
                    .frame(width: 320)
            }
            Divider()
            footer
        }
        .background(LuskoTheme.window)
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            Self.load(providers) { model.add(urls: $0) }
            return true
        }
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            Button(LuskoRenamerStrings.addFiles) { pickFiles() }
                .accessibilityIdentifier("renamer.add.files")
            Button(LuskoRenamerStrings.addFolderContents) { pickFolder() }
                .accessibilityIdentifier("renamer.add.folder")
            Button(LuskoRenamerStrings.addFinderSelection) { model.addFinderSelection() }
                .accessibilityIdentifier("renamer.add.finder")
            Spacer()
            Button(LuskoRenamerStrings.clear) { model.clear() }
                .disabled(model.items.isEmpty)
                .accessibilityIdentifier("renamer.clear")
        }
        .padding(12)
    }

    private var list: some View {
        ZStack {
            if model.plan.entries.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "pencil.line").font(.system(size: 30)).foregroundStyle(LuskoTheme.muted)
                    Text(LuskoRenamerStrings.dropHint).font(.system(size: 14, weight: .semibold))
                    Text(LuskoRenamerStrings.dropHintDetail).font(.system(size: 12)).foregroundStyle(LuskoTheme.muted)
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text(LuskoRenamerStrings.colOriginal).frame(maxWidth: .infinity, alignment: .leading)
                            Text(LuskoRenamerStrings.colNew).frame(maxWidth: .infinity, alignment: .leading)
                            Spacer().frame(width: 24)
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(LuskoTheme.muted)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        ForEach(model.plan.entries, id: \.item.path) { entry in
                            LuskoRenamerRow(entry: entry) { model.remove(path: entry.item.path) }
                            Divider()
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if targeted {
                RoundedRectangle(cornerRadius: LuskoTheme.cardRadius)
                    .strokeBorder(LuskoTheme.accent, style: StrokeStyle(lineWidth: 2, dash: [6]))
                    .padding(6)
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let message = model.message {
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(model.messageIsError ? LuskoTheme.bad : LuskoTheme.ok)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("renamer.message")
            }
            HStack {
                Text(LuskoRenamerStrings.summaryLine(changed: model.plan.changedCount,
                                                     problems: model.plan.problemCount,
                                                     total: model.items.count))
                    .font(.system(size: 12))
                    .foregroundStyle(model.plan.problemCount > 0 ? LuskoTheme.bad : LuskoTheme.muted)
                    .accessibilityIdentifier("renamer.summary")
                Spacer()
                if let record = model.lastRecord {
                    Button(LuskoRenamerStrings.undoLast) { model.undo() }
                        .help(LuskoRenamerStrings.undoAvailable(record.count))
                        .disabled(model.isWorking)
                        .accessibilityIdentifier("renamer.undo")
                }
                Button(LuskoRenamerStrings.rename) { model.run() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.plan.canRun || model.isWorking)
                    .accessibilityIdentifier("renamer.run")
            }
        }
        .padding(12)
    }

    // MARK: Adding

    private func pickFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.message = LuskoRenamerStrings.pickerMessage
        if panel.runModal() == .OK { model.add(urls: panel.urls) }
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = LuskoRenamerStrings.folderPickerMessage
        if panel.runModal() == .OK, let url = panel.url { model.addContents(of: url) }
    }

    private static func load(_ providers: [NSItemProvider], done: @escaping @MainActor ([URL]) -> Void) {
        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    lock.lock(); urls.append(url); lock.unlock()
                }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            let found = urls
            MainActor.assumeIsolated { done(found) }
        }
    }
}

struct LuskoRenamerRow: View {
    let entry: LuskoRenamerEntry
    let remove: () -> Void

    var body: some View {
        let bad = !entry.problems.isEmpty
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: entry.item.path)).resizable().frame(width: 16, height: 16)
                    Text(entry.item.name).lineLimit(1).truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(entry.changed ? entry.newName : LuskoRenamerStrings.unchangedName)
                    .lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(bad ? LuskoTheme.bad : (entry.changed ? LuskoTheme.ink : LuskoTheme.muted))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: remove) { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(LuskoTheme.muted)
                    .help(LuskoRenamerStrings.remove)
                    .frame(width: 24)
            }
            ForEach(entry.problems, id: \.text) { problem in
                Text(problem.text).font(.system(size: 11)).foregroundStyle(LuskoTheme.bad)
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 12).padding(.vertical, 5)
        .background(bad ? LuskoTheme.bad.opacity(0.08) : Color.clear)
        .accessibilityIdentifier("renamer.row")
    }
}

// MARK: - Rules

struct LuskoRenamerRulesPanel: View {
    @Binding var rules: LuskoRenamerRules

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                card(LuskoRenamerStrings.secFind, enabled: $rules.findEnabled) {
                    TextField(LuskoRenamerStrings.findField, text: $rules.find)
                    TextField(LuskoRenamerStrings.replaceField, text: $rules.replace)
                    Toggle(LuskoRenamerStrings.regexToggle, isOn: $rules.useRegex)
                    Toggle(LuskoRenamerStrings.matchCaseToggle, isOn: $rules.matchCase)
                }
                card(LuskoRenamerStrings.secCase) {
                    Picker("", selection: $rules.caseMode) {
                        ForEach(LuskoRenamerCase.allCases, id: \.self) { Text(LuskoRenamerStrings.caseTitle($0)).tag($0) }
                    }
                    .labelsHidden()
                }
                card(LuskoRenamerStrings.secAdd) {
                    TextField(LuskoRenamerStrings.prefixField, text: $rules.prefix)
                    TextField(LuskoRenamerStrings.suffixField, text: $rules.suffix)
                }
                card(LuskoRenamerStrings.secNumber, enabled: $rules.numberingEnabled) {
                    Stepper("\(LuskoRenamerStrings.numberStart): \(rules.numberStart)", value: $rules.numberStart, in: -999_999...999_999)
                    Stepper("\(LuskoRenamerStrings.numberStep): \(rules.numberStep)", value: $rules.numberStep, in: -9_999...9_999)
                    Stepper("\(LuskoRenamerStrings.numberPadding): \(rules.numberPadding)", value: $rules.numberPadding, in: 1...12)
                    positionPicker($rules.numberPosition)
                    TextField(LuskoRenamerStrings.separator, text: $rules.numberSeparator)
                    Text(LuskoRenamerStrings.numberNote).font(.system(size: 11)).foregroundStyle(LuskoTheme.muted)
                }
                card(LuskoRenamerStrings.secDate, enabled: $rules.dateEnabled) {
                    Picker("", selection: $rules.dateSource) {
                        ForEach(LuskoRenamerDateSource.allCases, id: \.self) {
                            Text(LuskoRenamerStrings.dateSourceTitle($0)).tag($0)
                        }
                    }
                    .labelsHidden().pickerStyle(.segmented)
                    HStack {
                        TextField(LuskoRenamerStrings.dateFormat, text: $rules.dateFormat)
                        Menu {
                            ForEach(LuskoRenamerRules.dateFormatChoices, id: \.self) { format in
                                Button(format) { rules.dateFormat = format }
                            }
                        } label: { Image(systemName: "chevron.down") }
                        .menuStyle(.borderlessButton).fixedSize()
                    }
                    positionPicker($rules.datePosition)
                    TextField(LuskoRenamerStrings.separator, text: $rules.dateSeparator)
                }
                card(LuskoRenamerStrings.secOptions) {
                    Toggle(LuskoRenamerStrings.includeExtension, isOn: $rules.includeExtension)
                    Text(LuskoRenamerStrings.includeExtensionNote).font(.system(size: 11)).foregroundStyle(LuskoTheme.muted)
                }
            }
            .textFieldStyle(.roundedBorder)
            .padding(12)
        }
    }

    private func positionPicker(_ binding: Binding<LuskoRenamerPosition>) -> some View {
        Picker("", selection: binding) {
            ForEach(LuskoRenamerPosition.allCases, id: \.self) { Text(LuskoRenamerStrings.positionTitle($0)).tag($0) }
        }
        .labelsHidden()
    }

    private func card<Content: View>(_ title: String, enabled: Binding<Bool>? = nil,
                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let enabled {
                Toggle(title, isOn: enabled).font(.system(size: 13, weight: .semibold))
            } else {
                Text(title).font(.system(size: 13, weight: .semibold))
            }
            if enabled?.wrappedValue ?? true {
                content()
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: LuskoTheme.rowRadius).fill(LuskoTheme.surface))
        .overlay(RoundedRectangle(cornerRadius: LuskoTheme.rowRadius).strokeBorder(LuskoTheme.hairline))
    }
}
