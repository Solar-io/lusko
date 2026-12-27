// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner's window, the two jobs where one of each always stays. Duplicates: the files on the left, the copies of the open
// one side by side on the right, each saying whether it stays. Similar photos: the photos themselves, big enough to judge.

import SwiftUI

struct LuskoCleanerDuplicates: View {
    let words: LuskoCleanerJobWords
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var nav: LuskoCleanerNav
    @Environment(\.cleanerText) private var text

    var body: some View {
        let s = text.s
        let items = store.jobs[.duplicates]?.items ?? []
        let groups = LuskoCleanerFacts.groups(items).sorted { $0.extra > $1.extra }
        let open = groups.first { $0.id == nav.duplicateGroup } ?? groups.first
        let going = items.filter(\.ticked)
        LuskoCleanerPage {
            LuskoCleanerTitle(words, s)
        } top: {
            LuskoCleanerTotal(bytes: LuskoCleanerFacts.bytes(.duplicates, store.jobs), line: text.count(\.duplicatesHeader, groups.count))
        } tools: {
            LuskoCleanerButton(s.tickEvery) { nav.tickExtras(groups, in: .duplicates, store: store) }
        } content: {
            LuskoCleanerColumns {
                VStack(alignment: .leading, spacing: 10) {
                    LuskoCleanerScrolling {
                        LazyVStack(spacing: 0) {
                            ForEach(groups) { group in
                                LuskoCleanerSetRow(group: group, open: group.id == open?.id) { nav.duplicateGroup = group.id }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: LuskoTheme.cardRadius, style: .continuous))
                    .cleanerCard()
                    LuskoCleanerListNotes(job: .duplicates)
                }
            } detail: {
                if let open { copies(open) }
            }
        } bar: {
            LuskoCleanerPickBar(.duplicates, count: going.isEmpty ? nil : words.count(going.count), bytes: LuskoCleanerFacts.sum(going))
        }
    }

    private func copies(_ group: LuskoCleanerGroup) -> some View {
        LuskoCleanerScrolling(indicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: group.items.first?.title ?? "").font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(LuskoTheme.ink).lineLimit(2).truncationMode(.middle).cleanerHeading()
                        Text(verbatim: text.fill(text.s.each, text.count(\.identical, group.items.count),
                                                 text.size(group.items.first?.bytes ?? 0)))
                            .font(.system(size: 13.5)).foregroundStyle(LuskoTheme.muted).monospacedDigit()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    LuskoCleanerButton(text.s.tickExtras, size: .small) {
                        nav.tickExtras([group], in: .duplicates, store: store)
                    }
                }
                .padding(.horizontal, 2).padding(.vertical, 4)
                ForEach(group.items) { LuskoCleanerCopyCard(item: $0) }
            }
            .padding(.horizontal, 2).padding(.top, 2).padding(.bottom, 8)
        }
        .padding(.horizontal, -2).padding(.top, -2)
    }
}

private struct LuskoCleanerSetRow: View {
    let group: LuskoCleanerGroup
    let open: Bool
    let action: () -> Void
    @Environment(\.cleanerText) private var text
    @State private var hovered = false

    var body: some View {
        let title = group.items.first?.title ?? ""
        let count = group.going > 0 ? text.fill(text.s.goOf, text.number(group.going), text.number(group.items.count))
            : text.count(\.nCopies, group.items.count)
        Button(action: action) {
            HStack(spacing: 12) {
                LuskoCleanerExtension(name: title)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: title).font(.system(size: 14, weight: .medium)).foregroundStyle(LuskoTheme.ink)
                        .lineLimit(1).truncationMode(.middle)
                    Text(verbatim: count).font(.system(size: 12.5, weight: group.going > 0 ? .semibold : .regular))
                        .foregroundStyle(group.going > 0 ? LuskoTheme.accentInk : LuskoTheme.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: text.size(group.extra)).font(.system(size: 14, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                    .fixedSize()
            }
            .monospacedDigit()
            .padding(.horizontal, 14).padding(.vertical, 9)
            .frame(minHeight: 60)
            .background(open ? LuskoTheme.accentSoft : hovered ? LuskoTheme.well.opacity(0.45) : .clear)
            .overlay(alignment: .bottom) { LuskoCleanerRule() }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cleanerFocusRing(RoundedRectangle(cornerRadius: 11, style: .continuous).inset(by: 6))  // The card cuts off what stands outside it.
        .onHover { hovered = $0 }
        .accessibilityLabel("\(title), \(count), \(text.size(group.extra))")
        .accessibilityAddTraits(open ? .isSelected : [])
    }
}

/// One copy: where it is, and whether it stays or goes.
private struct LuskoCleanerCopyCard: View {
    let item: LuskoCleanerItem
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var nav: LuskoCleanerNav
    @Environment(\.cleanerText) private var text

    var body: some View {
        let s = text.s
        let folder = LuskoCleanerFinder.folder(item)
        let shape = RoundedRectangle(cornerRadius: LuskoTheme.cardRadius, style: .continuous)
        HStack(spacing: 14) {
            LuskoCleanerCheckbox(on: item.ticked, label: "\(folder), \(item.ticked ? s.goes : s.stays)") { toggle($0) }
                .disabled(!item.canTick)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: folder == "~" ? s.home : (folder as NSString).lastPathComponent)
                    .font(.system(size: 17, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                Text(verbatim: item.path.map(LuskoCleanerFinder.short) ?? item.detail).font(.system(size: 13))
                    .foregroundStyle(LuskoTheme.muted).fixedSize(horizontal: false, vertical: true)
                if !item.marks.isEmpty {
                    HStack(spacing: 6) { LuskoCleanerMarks(marks: item.marks, kept: true) }.padding(.top, 5)
                }
                if !item.canTick {
                    Text(verbatim: text.old.lastCopyNote).font(.system(size: 13)).foregroundStyle(LuskoTheme.muted)
                        .fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: item.ticked ? s.goes : s.stays).font(.system(size: 14, weight: .semibold))
                .foregroundStyle(item.ticked ? LuskoTheme.accentInk : LuskoTheme.ok).lineLimit(1).fixedSize()
                .accessibilityHidden(true)
        }
        .padding(16).padding(.leading, 6)
        .background(alignment: .leading) {
            Rectangle().fill(item.ticked ? LuskoTheme.accent : LuskoCleanerInk.okFill).frame(width: 6)
        }
        .background(item.ticked ? LuskoTheme.accentSoft : .clear)
        .clipShape(shape)
        .cleanerCard()
        .contentShape(shape)
        .onTapGesture { toggle(!item.ticked) }
        .contextMenu { if let path = item.path { Button(s.showInFinder) { LuskoCleanerFinder.show(path) } } }
    }

    private func toggle(_ on: Bool) { nav.tick(on, item, store: store, lastStays: text.old.lastCopyNote) }
}

// MARK: - Similar photos

struct LuskoCleanerPhotos: View {
    let words: LuskoCleanerJobWords
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var nav: LuskoCleanerNav
    @Environment(\.cleanerText) private var text

    var body: some View {
        let s = text.s
        let items = store.jobs[.photos]?.items ?? []
        let groups = LuskoCleanerFacts.groups(items)
        let going = items.filter(\.ticked)
        LuskoCleanerPage {
            LuskoCleanerTitle(words, s)
        } top: {
            LuskoCleanerTotal(bytes: LuskoCleanerFacts.bytes(.photos, store.jobs), line: text.count(\.photosHeader, groups.count))
        } content: {
            LuskoCleanerScroll(spacing: 14) {
                ForEach(groups) { burst($0) }
                LuskoCleanerListNotes(job: .photos)
            }
        } bar: {
            LuskoCleanerPickBar(.photos, count: going.isEmpty ? nil : words.count(going.count), bytes: LuskoCleanerFacts.sum(going))
        }
        .sheet(item: $nav.viewing) { LuskoCleanerLargePhoto(item: $0, close: { nav.viewing = nil }).environment(\.cleanerText, text) }
    }

    private func burst(_ group: LuskoCleanerGroup) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                if let date = group.items.compactMap(\.date).min() {
                    Text(verbatim: text.date(date, "MMMMdjm")).font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(LuskoTheme.ink).cleanerHeading()
                }
                Text(verbatim: [text.count(\.nPhotos, group.items.count), span(group.span)].compactMap { $0 }.joined(separator: " "))
                    .font(.system(size: 13.5)).foregroundStyle(LuskoTheme.muted)
                Spacer(minLength: 0)
                LuskoCleanerButton(text.s.keepSuggested, size: .small) { nav.tickExtras([group], in: .photos, store: store) }
            }
            .monospacedDigit().lineLimit(1)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
                ForEach(group.items) { LuskoCleanerPhoto(item: $0) }
            }
        }
        .padding(16)
        .cleanerCard()
    }

    private func span(_ seconds: TimeInterval?) -> String? {
        guard let seconds else { return nil }
        return seconds < 60 ? text.count(\.withinSeconds, max(1, Int(seconds.rounded(.up))))
            : text.count(\.withinMinutes, Int((seconds / 60).rounded(.up)))
    }
}

private struct LuskoCleanerPhoto: View {
    let item: LuskoCleanerItem
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var nav: LuskoCleanerNav
    @Environment(\.cleanerText) private var text

    var body: some View {
        let s = text.s
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(alignment: .leading, spacing: 5) {
            Button { toggle(!item.ticked) } label: {
                LuskoCleanerPicture(path: item.path)
                    .saturation(item.ticked ? 0.15 : 1)
                    .overlay(Color.black.opacity(item.ticked ? 0.28 : 0))
                    .aspectRatio(4 / 3, contentMode: .fit)
                    .clipShape(shape)
                    .overlay(alignment: .topLeading) {
                        HStack(spacing: 6) {
                            Image(systemName: item.ticked ? "trash" : "checkmark").font(.system(size: 12, weight: .semibold))
                            Text(verbatim: item.ticked ? s.trash : s.stays).font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundStyle(item.ticked ? LuskoTheme.onAccent : LuskoTheme.ok)
                        .padding(.leading, 9).padding(.trailing, 11).frame(height: 28)
                        .background(Capsule(style: .circular).fill(item.ticked ? LuskoTheme.accent : LuskoTheme.surface))
                        .padding(9)
                    }
                    .contentShape(shape)
            }
            .buttonStyle(.plain)
            .cleanerFocusRing(shape)
            .cleanerTickable(item.ticked, label: "\(item.title), \(text.size(item.bytes)), \(item.ticked ? s.goes : s.stays)", toggle: toggle)
            .contextMenu {
                Button(s.viewLarge) { nav.viewing = item }
                if let path = item.path { Button(s.showInFinder) { LuskoCleanerFinder.show(path) } }
            }
            // Its own button, over the tile: looking never ticks.
            .overlay(alignment: .topTrailing) {
                Button { nav.viewing = item } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LuskoTheme.ink).frame(width: 28, height: 28)
                        .background(Circle().fill(LuskoTheme.surface)).padding(9).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(s.viewLarge)
                .accessibilityLabel("\(s.viewLarge), \(item.title)")
            }
            HStack(spacing: 6) {
                Text(verbatim: text.size(item.bytes)).font(.system(size: 13)).foregroundStyle(LuskoTheme.ink2).monospacedDigit()
                Spacer(minLength: 0)
                if item.marks.contains(.suggestedKeep) { LuskoCleanerTag(title: s.tagSuggested, tone: .ok) }
                LuskoCleanerMarks(marks: item.marks)
            }
            .frame(minHeight: 28)
        }
    }

    private func toggle(_ on: Bool) { nav.tick(on, item, store: store, lastStays: text.old.lastCopyNote) }
}

/// One photo, big enough to read, with nothing that changes a tick.
private struct LuskoCleanerLargePhoto: View {
    let item: LuskoCleanerItem
    let close: () -> Void
    @Environment(\.cleanerText) private var text
    @State private var image: CGImage?

    var body: some View {
        VStack(spacing: 12) {
            Group {
                if let image {
                    Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFit()
                } else {
                    Image(systemName: "photo").font(.system(size: 40)).foregroundStyle(LuskoTheme.muted)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 12) {
                Text(verbatim: "\(item.title) · \(text.size(item.bytes))").font(.system(size: 13.5)).foregroundStyle(LuskoTheme.ink2)
                Spacer(minLength: 0)
                LuskoCleanerButton(text.s.closePicture, size: .small) { close() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .frame(width: 900, height: 640)
        .background(LuskoTheme.surface)
        .task { image = await Self.load(item.path) }
    }

    private static func load(_ path: String?) async -> CGImage? {
        guard let path else { return nil }
        return await withCheckedContinuation { done in
            Thread.detachNewThread {
                LuskoCleanupThreads.forbidDownloads()
                done.resume(returning: LuskoSimilarPhotos.thumbnail(path, side: 2400))
            }
        }
    }
}
