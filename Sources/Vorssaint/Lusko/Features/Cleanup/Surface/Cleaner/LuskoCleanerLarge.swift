// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner's window, Large and old files: a map where a bigger box is a bigger file and a stronger colour is a longer time
// untouched, then the same files as a list. Clicking a box ticks the file, in both.

import SwiftUI

struct LuskoCleanerLarge: View {
    let words: LuskoCleanerJobWords
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var nav: LuskoCleanerNav
    @Environment(\.cleanerText) private var text

    var body: some View {
        let s = text.s
        let all = store.jobs[.large]?.items ?? []
        let shown = all.filter { nav.largeFilter.matches($0) }.sorted { $0.bytes > $1.bytes }
        let going = all.filter(\.ticked)
        LuskoCleanerPage {
            LuskoCleanerTitle(words, s)
        } top: {
            LuskoCleanerTotal(bytes: LuskoCleanerFacts.sum(all), line: text.count(\.largeHeader, all.count))
        } tools: {
            LuskoCleanerSegments(options: LuskoCleanerLargeFilter.allCases, selection: nav.largeFilter, label: s.show) {
                switch $0 {
                case .all: return s.all
                case .huge: return s.huge
                case .old: return s.old
                }
            } pick: { nav.largeFilter = $0 }
        } content: {
            LuskoCleanerScroll(spacing: 0) {
                if shown.isEmpty {
                    Text(verbatim: s.noMatch).font(.system(size: 14)).foregroundStyle(LuskoTheme.muted).padding(.vertical, 8)
                } else {
                    LuskoCleanerMap(items: shown)
                    legend.padding(.horizontal, 2).padding(.top, 11).padding(.bottom, 14)
                    LuskoCleanerRows(data: shown) { row($0) }
                }
                VStack(alignment: .leading, spacing: 6) {
                    LuskoCleanerListNotes(job: .large)
                    LuskoCleanerFine(s.datesNote + " " + text.old.leftOut).padding(.horizontal, 2)
                }
                .padding(.top, 14)
            }
        } bar: {
            LuskoCleanerPickBar(.large, count: going.isEmpty ? nil : words.count(going.count), bytes: LuskoCleanerFacts.sum(going))
        }
    }

    private var legend: some View {
        let s = text.s
        return LuskoCleanerFlow(spacing: 18, lineSpacing: 6) {
            Text(verbatim: s.untouchedFor).font(.system(size: 13, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
            ForEach(Array([s.under6, s.to12, s.to24, s.over24].enumerated()), id: \.offset) { step, name in
                HStack(spacing: 7) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous).fill(LuskoCleanerInk.ages[step]).frame(width: 14, height: 14)
                    Text(verbatim: name).font(.system(size: 13)).foregroundStyle(LuskoTheme.ink2)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func row(_ item: LuskoCleanerItem) -> some View {
        let days = item.date.map { LuskoCleanerFacts.days(since: $0) }
        let age = days.map { text.fill(text.s.untouched, text.shortAge(days: $0)) } ?? ""
        return LuskoCleanerRow(title: item.title, detail: LuskoCleanerFinder.folder(item), bytes: item.bytes, on: item.ticked,
                               canTick: item.canTick, marks: item.marks, path: item.path, spoken: age,
                               tick: { store.setTicked($0, ids: [item.id], in: .large) }) {
            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(LuskoCleanerInk.ages[LuskoCleanerFacts.ageStep(days: days ?? 0)])
                .frame(width: 6, height: 36)
            LuskoCleanerExtension(name: item.title)
        } extra: {
            Text(verbatim: age).font(.system(size: 13)).foregroundStyle(LuskoTheme.ink2).monospacedDigit().lineLimit(1).fixedSize()
                .accessibilityHidden(true)
        }
    }
}

// MARK: - The map

private struct LuskoCleanerMap: View {
    let items: [LuskoCleanerItem]
    @EnvironmentObject private var store: LuskoCleanerStore
    @Environment(\.cleanerText) private var text

    var body: some View {
        GeometryReader { space in
            let boxes = LuskoCleanerFacts.boxes(items.map(\.bytes), in: space.size)
            ZStack(alignment: .topLeading) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    let box = boxes[index]
                    LuskoCleanerBox(item: item, size: box.size) { store.setTicked($0, ids: [item.id], in: .large) }
                        .frame(width: box.width, height: box.height)
                        .offset(x: box.minX, y: box.minY)
                }
            }
        }
        .frame(height: 262)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text.s.large)
    }
}

private struct LuskoCleanerBox: View {
    let item: LuskoCleanerItem
    let size: CGSize
    let tick: (Bool) -> Void
    @Environment(\.cleanerText) private var text
    @State private var hovered = false
    @FocusState private var focused: Bool

    /// How much of the name, size and age fits.
    private var fit: (lines: Int, age: Bool) {
        let room = size.height - 22
        guard size.width >= 62 else { return (0, false) }
        let wanted = min(2, Int((Double(item.title.count) * 7.6 / Double(size.width - 24)).rounded(.up)))
        let lines = room >= CGFloat(wanted) * 17 + 17 ? wanted : room >= 34 ? 1 : 0
        return (lines, lines > 0 && size.width >= 78 && room >= CGFloat(lines) * 17 + 34)
    }

    var body: some View {
        let days = item.date.map { LuskoCleanerFacts.days(since: $0) }
        let step = LuskoCleanerFacts.ageStep(days: days ?? 0)
        let age = days.map { text.shortAge(days: $0) }
        let fit = fit
        let shape = RoundedRectangle(cornerRadius: min(9, min(size.width, size.height) / 3), style: .continuous)
        Button { tick(!item.ticked) } label: {
            shape.fill(LuskoCleanerInk.ages[step])
                .brightness(hovered ? 0.03 : 0)
                .overlay(alignment: .topLeading) {
                    if fit.lines > 0 {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: item.title).font(.system(size: 13, weight: .semibold)).lineLimit(fit.lines)
                                .truncationMode(.tail)
                            Text(verbatim: text.size(item.bytes)).monospacedDigit().lineLimit(1)
                            if fit.age, let age { Text(verbatim: age).monospacedDigit().lineLimit(1) }
                        }
                        .font(.system(size: 13)).multilineTextAlignment(.leading)
                        .foregroundStyle(LuskoCleanerInk.ageTexts[step])
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                }
                .overlay { shape.strokeBorder(LuskoTheme.ink, lineWidth: 3).opacity(item.ticked ? 1 : 0) }
                .overlay(alignment: .bottomTrailing) {
                    if item.ticked, size.width > 40, size.height > 40 {
                        Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(LuskoTheme.window)
                            .frame(width: 22, height: 22).background(Circle().fill(LuskoTheme.ink)).padding(8)
                    }
                }
                // Inside the box and in its text's color: the usual ring would lie under the boxes beside it.
                .overlay {
                    shape.inset(by: min(5, min(size.width, size.height) / 5))
                        .strokeBorder(LuskoCleanerInk.ageTexts[step], lineWidth: 2).opacity(focused ? 1 : 0)
                }
                .clipShape(shape)
                .padding(1.5)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .focused($focused)
        .onHover { hovered = $0 }
        .help([item.title, text.size(item.bytes), age.map { text.fill(text.s.untouched, $0) } ?? ""]
            .filter { !$0.isEmpty }.joined(separator: ", "))
        .cleanerTickable(item.ticked, label: "\(item.title), \(text.size(item.bytes)), \(age ?? "")", toggle: tick)
    }
}
