// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner's window, Junk: the kinds on the left, each with its size, and the files of the one that is open on the right.
// Also the Trash, which stands alone because emptying it is the only thing here that cannot be undone.

import SwiftUI

struct LuskoCleanerJunk: View {
    let words: LuskoCleanerJobWords
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var nav: LuskoCleanerNav
    @Environment(\.cleanerText) private var text

    var body: some View {
        let s = text.s
        let items = store.jobs[.junk]?.items ?? []
        let groups = Dictionary(grouping: items, by: \.section)
        let sections = (LuskoCleanerFacts.safeSections + [LuskoCleanerFacts.otherCaches]).filter { groups[$0] != nil }
        let open = nav.junkSection.flatMap { sections.contains($0) ? $0 : nil } ?? sections.first ?? ""
        let most = max(1, groups.values.map { LuskoCleanerFacts.sum($0) }.max() ?? 1)
        let going = items.filter(\.ticked)
        LuskoCleanerPage {
            LuskoCleanerTitle(words, s)
        } top: {
            LuskoCleanerTotal(bytes: LuskoCleanerFacts.sum(going), line: s.junkHeader)
        } content: {
            LuskoCleanerColumns {
                LuskoCleanerScrolling(indicators: false) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(sections, id: \.self) { section in
                            if section == LuskoCleanerFacts.otherCaches {
                                LuskoCleanerSection(title: s.offUntil).padding(.top, 5)
                            }
                            LuskoCleanerKindCard(section: section, items: groups[section] ?? [], most: most, open: section == open)
                        }
                        LuskoCleanerListNotes(job: .junk)
                    }
                    // Room for the outline and shadow of a card, which the scroll view would cut off.
                    .padding(.horizontal, 2).padding(.top, 2).padding(.bottom, 6)
                }
                .padding(.horizontal, -2).padding(.top, -2)
            } detail: {
                files(open, groups[open] ?? [])
            }
        } bar: {
            LuskoCleanerPickBar(.junk, count: going.isEmpty ? nil : words.count(going.count), bytes: LuskoCleanerFacts.sum(going))
        }
    }

    private func files(_ section: String, _ items: [LuskoCleanerItem]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: LuskoCleanerJobWords.junk(section, text.s).name).font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(LuskoTheme.ink).cleanerHeading()
                Text(verbatim: text.pair(words.count(items.count), text.size(LuskoCleanerFacts.sum(items))))
                    .font(.system(size: 13)).foregroundStyle(LuskoTheme.muted).monospacedDigit()
            }
            .padding(.horizontal, 16).padding(.vertical, 13)
            LuskoCleanerRule()
            LuskoCleanerScrolling {
                LazyVStack(spacing: 0) {
                    ForEach(items) { item in
                        LuskoCleanerRow(title: item.title, detail: item.path.map(LuskoCleanerFinder.short) ?? item.detail,
                                        bytes: item.bytes, on: item.ticked, canTick: item.canTick, marks: item.marks,
                                        path: item.path,
                                        tick: { store.setTicked($0, ids: [item.id], in: .junk) }) {
                            EmptyView()
                        } extra: {
                            EmptyView()
                        }
                        .overlay(alignment: .top) { if item.id != items.first?.id { LuskoCleanerRule() } }
                    }
                }
            }
            .id(section)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: LuskoTheme.cardRadius, style: .continuous))
        .cleanerCard()
    }
}

/// A list on the left that chooses what stands on the right. Each side scrolls by itself.
struct LuskoCleanerColumns<List: View, Detail: View>: View {
    @ViewBuilder let list: () -> List
    @ViewBuilder let detail: () -> Detail
    @Environment(\.cleanerNarrow) private var narrow

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            list().frame(width: narrow ? 264 : 330).focusSection()
            detail().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).focusSection()
        }
        .padding(.horizontal, narrow ? 22 : 32).padding(.bottom, 18)
    }
}

/// One kind of junk: tick all of it, or open it.
private struct LuskoCleanerKindCard: View {
    let section: String
    let items: [LuskoCleanerItem]
    let most: Int64
    let open: Bool
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var nav: LuskoCleanerNav
    @Environment(\.cleanerText) private var text

    var body: some View {
        let words = LuskoCleanerJobWords.junk(section, text.s)
        let ticked = items.filter(\.ticked).count
        let bytes = LuskoCleanerFacts.sum(items)
        let mixed = ticked > 0 && ticked < items.count
        let all = text.fill(text.s.tickAllOf, words.name)
        HStack(alignment: .top, spacing: 13) {
            // Half ticked: the next click ticks the rest.
            LuskoCleanerCheckbox(on: ticked == items.count, mixed: mixed, label: mixed
                ? text.pair(all, text.fill(text.s.progressOf, text.number(ticked), text.number(items.count))) : all) {
                store.setTicked($0, ids: Set(items.map(\.id)), in: .junk)
            }
            Button { nav.junkSection = section } label: {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        // One long word gets a little smaller before it would break in two.
                        ViewThatFits(in: .horizontal) {
                            Text(verbatim: words.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                            Text(verbatim: words.name).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                            Text(verbatim: words.name).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(verbatim: text.size(bytes)).font(.system(size: 17, weight: .semibold)).monospacedDigit().fixedSize()
                    }
                    .foregroundStyle(LuskoTheme.ink)
                    .frame(minHeight: 23)
                    GeometryReader { space in
                        Capsule(style: .circular).fill(LuskoTheme.sunk).overlay(alignment: .leading) {
                            Capsule(style: .circular)
                                .fill(section == LuskoCleanerFacts.otherCaches ? LuskoTheme.seriesAmber : LuskoCleanerInk.okFill)
                                .frame(width: max(3, space.size.width * Double(bytes) / Double(most)))
                        }
                    }
                    .frame(height: 7).padding(.top, 6).padding(.bottom, 5)
                    Text(verbatim: words.line).font(.system(size: 13)).foregroundStyle(LuskoTheme.muted)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .cleanerFocusRing(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .accessibilityLabel("\(words.name), \(text.size(bytes)), \(words.line)")
            .accessibilityAddTraits(open ? .isSelected : [])
        }
        .padding(.horizontal, 15).padding(.vertical, 9)
        .contentShape(Rectangle())
        .onTapGesture { nav.junkSection = section }
        .cleanerCard()
        .cleanerSelected(open)
    }
}

// MARK: - Trash

struct LuskoCleanerTrash: View {
    let words: LuskoCleanerJobWords
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var nav: LuskoCleanerNav
    @Environment(\.cleanerText) private var text

    var body: some View {
        let s = text.s
        let all = LuskoCleanerFacts.bytes(.trash, store.jobs)
        let mine = min(all, store.passes.reduce(Int64(0)) { $0 + $1.bytes })
        LuskoCleanerPage {
            LuskoCleanerTitle(words, s)
        } top: {
            LuskoCleanerTotal(bytes: all, line: s.trashHeader)
        } content: {
            LuskoCleanerScroll {
                // One bar in one color would only repeat the number above it.
                if mine > 0 {
                    LuskoCleanerMeter(parts: [
                        .init(id: s.lastCleanup, bytes: mine, fill: LuskoTheme.seriesAmber, key: text.fill(s.trashUndo, text.size(mine))),
                        .init(id: s.everythingElse, bytes: all - mine, fill: LuskoTheme.seriesCoral)
                    ], height: 34, label: text.size(all))
                        .padding(.horizontal, 26).padding(.top, 30).padding(.bottom, 26)
                        .cleanerCard()
                }
                VStack(spacing: 14) {
                    LuskoCleanerNote(symbol: "exclamationmark.triangle", sentence: s.trashWarn, tone: .bad)
                    LuskoCleanerNote(symbol: "folder", sentence: s.trashLook) {
                        LuskoCleanerButton(s.openInFinder, size: .small) { LuskoCleanerFinder.openTrash() }
                    }
                }
            }
        } bar: {
            Spacer()
            LuskoCleanerButton(s.emptyTrash, kind: .danger) { nav.review(.trash, store: store) }
        }
    }
}
