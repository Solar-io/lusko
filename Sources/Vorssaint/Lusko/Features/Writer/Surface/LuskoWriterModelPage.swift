// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-3, WPW-8 (docs/lusko/WPW-WRITER.md §3.2, §8). The Strike window's Language Model page: a card per model with what is on disk and
// Download, Resume, Cancel or Remove; when the model unloads; and the engine's state. It drives WPW-2's downloader and engine objects
// through `LuskoWriterService`; nothing here touches the network on its own. What each card says comes from `LuskoWriterModelStatus`.
//
// The cards are `LuskoOnDeviceModelCards`, which Lusko settings › AI Models also draws (docs/lusko/PLAN-CENTRAL-AI-MODELS.md §3.3, Track B).
// Removing a model asks in place, on its card, so neither page opens an alert for it.

import SwiftUI

struct LuskoWriterModelPage: View {
    @ObservedObject private var service = LuskoWriterService.shared
    @AppStorage(LuskoWriterDefaults.unloadAfterKey) private var unloadAfter = LuskoWriterDefaults.defaultUnloadAfter

    var body: some View {
        LuskoWriterPageColumn {
            LuskoWriterSection(title: LuskoWriterStrings.modelHeader) {
                LuskoOnDeviceModelCards()
                LuskoWriterCaption(LuskoWriterStrings.modelPickDetail).padding(.horizontal, 2)
            }
            LuskoWriterGroup {
                LuskoWriterRow(title: LuskoWriterStrings.appsUnloadLabel, detail: LuskoWriterStrings.unloadDetail(rssBytes: service.engineMemoryBytes, modelBytes: service.manifest.totalBytes)) {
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
        .onReceive(Timer.publish(every: 3, on: .main, in: .common).autoconnect()) { _ in service.refreshEngine() }
    }
}

/// The on-device models side by side: what each is, what is on disk, and the one thing to do with it. Choosing a card makes it the model
/// every tool on the on-device model uses. Shared by Strike's Language model page and Lusko settings › AI Models.
struct LuskoOnDeviceModelCards: View {
    @ObservedObject private var service = LuskoWriterService.shared
    @AppStorage(LuskoWriterDefaults.modelIDKey) private var modelID = LuskoWriterModelManifest.defaultID
    /// The card whose Remove was pressed once: it asks on the card before anything is deleted.
    @State private var removing: String?

    private var cards: [LuskoWriterModelCard] {
        LuskoWriterModelStatus.cards(selectedID: LuskoWriterModelManifest.with(id: modelID).id, states: service.modelStates,
                                     downloadingID: service.downloadingModelID, fraction: service.progress?.fraction ?? 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                ForEach(cards) { card($0) }
            }
            if let message = service.downloadMessage { LuskoWriterWarningText(message).padding(.horizontal, 2).textSelection(.enabled) }
        }
        .onAppear { service.sync() }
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
            if removing == card.id {
                VStack(alignment: .leading, spacing: 6) {
                    Text(LuskoWriterStrings.modelRemoveTitle(card.name)).font(.strikeCaption.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    LuskoWriterCaption(LuskoWriterStrings.modelRemoveBody)
                    actions {
                        Button(LuskoWriterStrings.modelRemove, role: .destructive) {
                            removing = nil
                            service.removeModel(manifest)
                        }
                        Button(LuskoWriterStrings.modelCancel) { removing = nil }
                    }
                }
            } else if card.isDownloading {
                HStack(spacing: 8) {
                    ProgressView(value: card.fraction).controlSize(.small)
                    Button(LuskoWriterStrings.modelCancel) { service.cancelDownload() }
                }
                .frame(minHeight: 24)
            } else {
                actions {
                    if card.showsDownload { Button(LuskoWriterStrings.modelDownload) { service.startDownload(manifest) } }
                    if card.showsResume { Button(LuskoWriterStrings.modelResume) { service.startDownload(manifest) } }
                    if card.showsRemove {
                        Button(LuskoWriterStrings.modelRemove, role: .destructive) { removing = card.id }
                    }
                }
                .frame(minHeight: 24)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 136, alignment: .topLeading)
        .background(LuskoWriterInk.group, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(card.isSelected ? Color.accentColor : LuskoWriterInk.separator, lineWidth: card.isSelected ? 2 : 0.5))
        .contentShape(Rectangle())
        .onTapGesture { if !service.isDownloading { modelID = card.id } }
    }

    /// A card's buttons side by side when they fit, else one under the other: three cards share the narrowest window, where side by side
    /// "Resume" and "Remove" were cut to "Resu…" and "Remo…".
    private func actions<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { content() }
            VStack(alignment: .leading, spacing: 6) { content() }
        }
    }
}
