// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-3, WPW-8 (docs/lusko/WPW-WRITER.md §3.2, §8). The Strike window's Language Model page: a card per model with what is on disk and
// Download, Resume, Cancel or Remove; when the model unloads; and the engine's state. It drives WPW-2's downloader and engine objects
// through `LuskoWriterService`; nothing here touches the network on its own. What each card says comes from `LuskoWriterModelStatus`.

import SwiftUI

struct LuskoWriterModelPage: View {
    @ObservedObject private var service = LuskoWriterService.shared
    @AppStorage(LuskoWriterDefaults.unloadAfterKey) private var unloadAfter = LuskoWriterDefaults.defaultUnloadAfter
    @AppStorage(LuskoWriterDefaults.modelIDKey) private var modelID = LuskoWriterModelManifest.defaultID
    @State private var removing: LuskoWriterModelCard?

    private var cards: [LuskoWriterModelCard] {
        LuskoWriterModelStatus.cards(selectedID: LuskoWriterModelManifest.with(id: modelID).id, states: service.modelStates,
                                     downloadingID: service.downloadingModelID, fraction: service.progress?.fraction ?? 0)
    }

    var body: some View {
        LuskoWriterPageColumn {
            LuskoWriterSection(title: LuskoWriterStrings.modelHeader) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(cards) { card($0) }
                }
                LuskoWriterCaption(LuskoWriterStrings.modelPickDetail).padding(.horizontal, 2)
                if let message = service.downloadMessage { LuskoWriterWarningText(message).padding(.horizontal, 2).textSelection(.enabled) }
            }
            LuskoWriterGroup {
                LuskoWriterRow(title: LuskoWriterStrings.appsUnloadLabel, detail: LuskoWriterStrings.unloadDetail) {
                    Picker(LuskoWriterStrings.appsUnloadLabel, selection: $unloadAfter) {
                        ForEach(LuskoWriterDefaults.unloadChoices, id: \.self) { Text(LuskoWriterStrings.appsUnloadChoice($0)).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 124)
                }
                LuskoWriterRowDivider()
                LuskoWriterRow(title: LuskoWriterStrings.engineHeader) {
                    Text(service.engineText).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                }
            }
            LuskoWriterCaption(LuskoWriterStrings.modelNote).padding(.horizontal, 2)
        }
        .onAppear { service.sync() }
        .alert(removing.map { LuskoWriterStrings.modelRemoveTitle($0.name) } ?? "", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button(LuskoWriterStrings.modelRemove, role: .destructive) {
                if let removing { service.removeModel(LuskoWriterModelManifest.with(id: removing.id)) }
            }
        } message: {
            Text(LuskoWriterStrings.modelRemoveBody)
        }
    }

    private func card(_ card: LuskoWriterModelCard) -> some View {
        let manifest = LuskoWriterModelManifest.with(id: card.id)
        // The tags sit under the name, not beside it: three cards share Strike's page on Lusko's narrowest window, and beside two
        // tags a name had no room left at all.
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Button { modelID = card.id } label: {
                    Image(systemName: card.isSelected ? "largecircle.fill.circle" : "circle")
                        .foregroundStyle(card.isSelected ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.plain)
                .disabled(service.isDownloading)
                .accessibilityLabel(card.name)
                .accessibilityAddTraits(card.isSelected ? .isSelected : [])
                Text(card.name).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 6) {
                LuskoWriterTag(title: card.tier)
                if card.isDefault { LuskoWriterTag(title: LuskoWriterStrings.modelDefaultTag) }
            }
            .padding(.bottom, 2)
            LuskoWriterCaption(card.meta)
            LuskoWriterCaption(card.status)
            Spacer(minLength: 8)
            HStack(spacing: 8) {
                if card.isDownloading {
                    ProgressView(value: card.fraction).controlSize(.small)
                    Button(LuskoWriterStrings.modelCancel) { service.cancelDownload() }.controlSize(.small)
                }
                if card.showsDownload { Button(LuskoWriterStrings.modelDownload) { service.startDownload(manifest) }.controlSize(.small) }
                if card.showsResume { Button(LuskoWriterStrings.modelResume) { service.startDownload(manifest) }.controlSize(.small) }
                if card.showsRemove {
                    Button(LuskoWriterStrings.modelRemove, role: .destructive) { removing = card }.controlSize(.small)
                }
            }
            .frame(minHeight: 22)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 136, alignment: .topLeading)
        .background(LuskoWriterInk.group, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(card.isSelected ? Color.accentColor : LuskoWriterInk.separator, lineWidth: card.isSelected ? 2 : 0.5))
        .contentShape(Rectangle())
        .onTapGesture { if !service.isDownloading { modelID = card.id } }
    }
}
