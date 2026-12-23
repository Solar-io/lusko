// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Edit File's own window, where a file is dropped or chosen, and its one settings page. APP-ONLY.

import SwiftUI

extension LuskoEditFileFeature: LuskoAppSurface, LuskoSettingsSurface {
    @MainActor
    static func appView() -> AnyView { AnyView(LuskoEditFileDropView()) }

    @MainActor
    static func settingsView(instanceID: String) -> AnyView { AnyView(LuskoEditFileSettingsPage()) }
}

// MARK: - The way in

struct LuskoEditFileDropView: View {
    @ObservedObject private var service = LuskoEditFileService.shared
    @ObservedObject private var l10n = L10n.shared
    @State private var targeted = false

    private var words: LuskoEditFileStrings { LuskoEditFileStrings(language: l10n.language) }

    var body: some View {
        Group {
            if let choice = service.combining {
                LuskoEditFileCombineView(choice: choice, words: words)
            } else {
                start
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onDisappear {
            service.forgetRefusal()
            service.forgetCombining()
        }
    }

    private var start: some View {
        VStack(spacing: 14) {
            dropArea
            VStack(alignment: .leading, spacing: 8) {
                ability("photo", words.pictures, words.dropPictures)
                ability("film", words.videos, words.dropVideos)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 20)
        .padding(.top, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .dropDestination(for: URL.self) { urls, _ in
            service.open(urls)
            return true
        } isTargeted: { targeted = $0 }
    }

    private var dropArea: some View {
        let shape = RoundedRectangle(cornerRadius: LuskoTheme.cardRadius, style: .continuous)
        return VStack(spacing: 14) {
            Spacer(minLength: 0)
            Image(systemName: "photo.on.rectangle")
                .font(.system(size: 34, weight: .regular))
                .foregroundStyle(targeted ? LuskoTheme.accentInk : LuskoTheme.ink2)
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                Text(words.dropTitle)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(LuskoTheme.ink)
                Text(words.neverChanged)
                    .font(.system(size: 13))
                    .foregroundStyle(LuskoTheme.ink2)
            }
            Button(service.opening > 0 ? words.opening : words.chooseFile) { service.chooseFiles() }
                .buttonStyle(LuskoEditFileButtonStyle(kind: .primary, height: 44, fills: false, padding: 24))
                .disabled(service.opening > 0)
            Button { service.chooseToCombine() } label: { Label(words.combine, systemImage: "square.grid.2x2") }
                .buttonStyle(LuskoEditFileButtonStyle(kind: .plain, height: 40, fills: false, padding: 18))
                .disabled(service.opening > 0)
            if let refusal = service.refusal {
                Label(refusal, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12.5))
                    .foregroundStyle(LuskoTheme.ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 24)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(shape.fill(targeted ? LuskoTheme.accentSoft : LuskoTheme.surface))
        .overlay(shape.strokeBorder(targeted ? LuskoTheme.accent : LuskoTheme.line,
                                    style: StrokeStyle(lineWidth: targeted ? 2 : 1.5, dash: [7, 5])))
        .contentShape(shape)
    }

    private func ability(_ symbol: String, _ title: String, _ what: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(LuskoTheme.ink2)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                .frame(width: 62, alignment: .leading)
            Text(what).font(.system(size: 13)).foregroundStyle(LuskoTheme.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Settings

struct LuskoEditFileSettingsPage: View {
    @ObservedObject private var l10n = L10n.shared
    @State private var options = LuskoEditFileDefaults.load()
    @State private var forgotten = false

    private var words: LuskoEditFileStrings { LuskoEditFileStrings(language: l10n.language) }

    private var place: Binding<LuskoEditFilePlace> {
        Binding(get: { options.place }, set: { place in
            if place == .folder, options.folder.isEmpty { chooseFolder() } else { update { $0.place = place } }
        })
    }

    var body: some View {
        Form {
            Section {
                Picker(words.saveTo, selection: place) {
                    ForEach(LuskoEditFilePlace.allCases, id: \.self) { Text(words.name($0)).tag($0) }
                }
                if options.place == .folder {
                    LabeledContent(words.folder) {
                        HStack(spacing: 8) {
                            Text((options.folder as NSString).abbreviatingWithTildeInPath)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .foregroundStyle(LuskoTheme.ink2)
                                .help(options.folder)
                            Button(words.choose, action: chooseFolder)
                        }
                    }
                }
                Picker(words.fileType, selection: Binding(get: { options.format }, set: { value in update { $0.format = value } })) {
                    ForEach(LuskoEditFileStartingFormat.allCases, id: \.self) { Text(words.name($0)).tag($0) }
                }
            } header: {
                Text(words.copiesSection)
            } footer: {
                Text(words.copiesNote)
            }
            LuskoKeptEditsSettingsSections()
            Section {
                // Turning it off forgets what is kept: nobody who says no expects old pictures to stay.
                Toggle(words.rememberEdits, isOn: Binding(get: { options.remember }, set: { on in
                    update { $0.remember = on }
                    if !on { forget() }
                }))
                LabeledContent(words.savedEdits) {
                    Button(forgotten ? words.forgotten : words.forgetEdits, action: forget).disabled(forgotten)
                }
            } header: {
                Text(words.continueSection)
            } footer: {
                Text(words.rememberNote)
            }
            Section(words.finderSection) {
                Text(words.finderNote).foregroundStyle(LuskoTheme.ink2)
            }
        }
        .formStyle(.mixer)
        .onAppear { options = LuskoEditFileDefaults.load() }
    }

    private func update(_ change: (inout LuskoEditFileOptions) -> Void) {
        change(&options)
        LuskoEditFileDefaults.save(options)
    }

    private func forget() {
        LuskoEditFileHistory.standard.forgetAll()
        forgotten = true
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = words.choose.replacingOccurrences(of: " …", with: "").replacingOccurrences(of: "…", with: "")
        if !options.folder.isEmpty { panel.directoryURL = URL(fileURLWithPath: options.folder, isDirectory: true) }
        panel.beginOnKeyWindow { response in
            guard response == .OK, let url = panel.url else { return }
            update {
                $0.place = .folder
                $0.folder = url.path
            }
        }
    }
}
