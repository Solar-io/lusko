// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The videos kept after their editor closed: the list under Recent captures, and the setting with the same list on
// the editor's settings pages. APP-ONLY.

import AppKit
import SwiftUI

@MainActor
final class LuskoKeptEditsModel: ObservableObject {
    static let shared = LuskoKeptEditsModel()

    @Published private(set) var videos: [RecorderTakeStore.KeptTake] = []
    private var refresh = 0

    /// Lets what has expired go, then lists what is left.
    func reload() {
        refresh &+= 1
        let current = refresh
        Task { @MainActor in
            await ScreenRecorderService.shared.sweepTakes().value
            let found = await Task.detached(priority: .utility) { await RecorderTakeStore.shared.keptTakes() }.value
            if current == refresh { videos = found }
        }
    }

    func open(_ video: RecorderTakeStore.KeptTake) {
        let owners: [AppFeature] = video.take.isImported
            ? [.editFile, .mediaTools, .screenRecorder] : [.screenRecorder, .editFile, .mediaTools]
        RecentCaptureService.shared.hideHistoryWindow()
        guard let owner = owners.first(where: \.isAvailable),
              ScreenRecorderService.shared.openEditor(with: video.take, owner: owner)
        else { NSSound.beep(); return }
        videos.removeAll { $0.take.id == video.take.id }
    }

    func delete(_ video: RecorderTakeStore.KeptTake) {
        RecorderTakeStore.shared.delete(video.take)
        videos.removeAll { $0.take.id == video.take.id }
    }

    /// How many listed videos a new setting would delete at once.
    func lost(retention: LuskoEditRetention?, limit: Int64?, now: Date = Date()) -> Int {
        let expired = Set(videos.filter {
            LuskoKeptEditPolicy.isExpired(lastUsed: $0.lastUsed, retention: retention, now: now)
        }.map(\.take.id))
        let left = videos.filter { !expired.contains($0.take.id) }
            .map { (id: $0.take.id, lastUsed: $0.lastUsed, bytes: $0.bytes) }
        return expired.count + LuskoKeptEditPolicy.overLimit(left, retention: retention, limit: limit).count
    }
}

/// One row per video, with Open and Delete now.
struct LuskoKeptEditRows: View {
    @ObservedObject private var model = LuskoKeptEditsModel.shared
    @ObservedObject private var l10n = L10n.shared
    @State private var deleting: RecorderTakeStore.KeptTake?

    private var words: LuskoKeptEditStrings { .for(l10n.language) }

    var body: some View {
        ForEach(model.videos, id: \.take.id) { video in
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(video.take.originalName ?? words.recording)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("\(video.lastUsed.formatted(date: .abbreviated, time: .shortened)) · \(ByteCountFormatter.string(fromByteCount: video.bytes, countStyle: .file))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(words.open) { model.open(video) }
                    .frame(minHeight: 28)
                Button(words.deleteNow, role: .destructive) { deleting = video }
                    .frame(minHeight: 28)
            }
        }
        .confirmationDialog(words.deleteTitle,
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { video in
            Button(words.deleteNow, role: .destructive) { model.delete(video) }
            Button(words.cancel, role: .cancel) {}
        } message: { _ in
            Text(words.deleteMessage)
        }
    }
}

/// The group above the captures in Recent captures. Nothing when nothing is kept.
struct LuskoKeptEditsRecentGroup: View {
    @ObservedObject private var model = LuskoKeptEditsModel.shared
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !model.videos.isEmpty {
                Text(LuskoKeptEditStrings.for(l10n.language).listTitle)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) { LuskoKeptEditRows() }
                        .font(.system(size: 11))
                        .controlSize(.small)
                }
                .frame(height: min(CGFloat(model.videos.count) * 40, 140))
            }
        }
        .onAppear { model.reload() }
    }
}

/// The setting and the list, as sections of a settings form.
struct LuskoKeptEditsSettingsSections: View {
    @ObservedObject private var model = LuskoKeptEditsModel.shared
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(LuskoKeptEditDefaults.retentionKey) private var retentionRaw = ""
    @AppStorage(LuskoKeptEditDefaults.limitKey) private var limit = LuskoKeptEditDefaults.defaultLimit
    /// A change that would delete videos, waiting for a yes.
    @State private var pending: Change?

    private struct Change {
        let retention: String
        let limit: Int
        let lost: Int
    }

    private var words: LuskoKeptEditStrings { .for(l10n.language) }

    var body: some View {
        Section {
            Picker(words.setting, selection: Binding(get: { retentionRaw }, set: { request($0, limit) })) {
                if LuskoEditRetention(rawValue: retentionRaw) == nil { Text(words.notChosen).tag(retentionRaw) }
                ForEach(LuskoEditRetention.allCases, id: \.self) { Text(words.name($0)).tag($0.rawValue) }
            }
            Picker(words.limit, selection: Binding(get: { limit }, set: { request(retentionRaw, $0) })) {
                ForEach(LuskoKeptEditDefaults.limits, id: \.self) { value in
                    Text(value == 0 ? words.noLimit : "\(value) GB").tag(value)
                }
            }
        } footer: {
            Text(words.note)
        }
        .confirmationDialog(String(format: words.shrinkTitle, pending?.lost ?? 0),
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible, presenting: pending) { change in
            Button(words.shrinkConfirm, role: .destructive) { apply(change.retention, change.limit) }
            Button(words.cancel, role: .cancel) {}
        } message: { _ in
            Text(words.shrinkMessage)
        }
        Section(words.listTitle) {
            if model.videos.isEmpty {
                Text(words.empty).foregroundStyle(.secondary)
            } else {
                LuskoKeptEditRows()
            }
        }
        .onAppear { model.reload() }
    }

    private func request(_ retention: String, _ newLimit: Int) {
        let lost = model.lost(retention: LuskoEditRetention(rawValue: retention),
                              limit: LuskoKeptEditDefaults.bytes(forLimit: newLimit))
        if lost > 0 {
            pending = Change(retention: retention, limit: newLimit, lost: lost)
        } else {
            apply(retention, newLimit)
        }
    }

    private func apply(_ retention: String, _ newLimit: Int) {
        retentionRaw = retention
        limit = newLimit
        model.reload()
    }
}
