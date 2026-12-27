// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner's window, three jobs that are easiest to judge as cards: screenshots as a contact sheet by month, iPhone backups
// as one large card each, and leftovers as one card per app that is gone.

import SwiftUI

// MARK: - Screenshots

/// How long a screenshot must sit unopened, or no screenshots at all.
struct LuskoCleanerScreenshotAge: View {
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var nav: LuskoCleanerNav
    @EnvironmentObject private var settings: LuskoCleanerSettings
    @Environment(\.cleanerText) private var text

    var body: some View {
        LuskoCleanerPick(options: CleanerPolicy.screenshotAgeChoices + [0], selection: settings.options.screenshotDays,
                         label: text.s.notOpenedFor) { $0 == 0 ? text.s.off : text.count(\.nDays, $0) } pick: { days in
            settings.change(options: { $0.screenshotDays = days })
            // The list on the screen is for the age it was scanned with.
            if days > 0, store.jobs[.screenshots]?.phase != .notScanned { nav.scan([.screenshots], store: store) }
        }
    }
}

struct LuskoCleanerScreenshotsOff: View {
    @Environment(\.cleanerText) private var text

    var body: some View {
        LuskoCleanerPage {
            LuskoCleanerTitle(name: text.s.screenshots, symbol: "dot.viewfinder")
        } top: {
            LuskoCleanerHeadline(text.s.waOff)
        } content: {
            LuskoCleanerScroll {
                LuskoCleanerSetting(title: text.s.listScreenshots, detail: text.s.listScreenshotsText) {
                    LuskoCleanerScreenshotAge()
                }
                .cleanerCard()
            }
        }
    }
}

struct LuskoCleanerScreenshots: View {
    let words: LuskoCleanerJobWords
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var settings: LuskoCleanerSettings
    @Environment(\.cleanerText) private var text

    var body: some View {
        let s = text.s
        let items = store.jobs[.screenshots]?.items ?? []
        let months = LuskoCleanerFacts.groups(items).sorted { $0.id > $1.id }
        let going = items.filter(\.ticked)
        LuskoCleanerPage {
            LuskoCleanerTitle(words, s)
        } top: {
            LuskoCleanerTotal(bytes: LuskoCleanerFacts.sum(items),
                              line: text.fill(s.screenshotsHeader, words.count(items.count),
                                              text.count(\.nDays, settings.options.screenshotDays)))
        } tools: {
            HStack(spacing: 10) {
                Text(verbatim: s.notOpenedFor).font(.system(size: 14)).foregroundStyle(LuskoTheme.ink2).lineLimit(1).fixedSize()
                    .accessibilityHidden(true)
                LuskoCleanerScreenshotAge()
            }
        } content: {
            LuskoCleanerScroll(spacing: 20) {
                ForEach(months) { sheet($0) }
                LuskoCleanerListNotes(job: .screenshots)
            }
        } bar: {
            LuskoCleanerPickBar(.screenshots, count: going.isEmpty ? nil : words.count(going.count), bytes: LuskoCleanerFacts.sum(going))
        }
    }

    private func sheet(_ month: LuskoCleanerGroup) -> some View {
        let all = month.items.allSatisfy(\.ticked)
        return VStack(alignment: .leading, spacing: 10) {
            LuskoCleanerSection(title: text.month(month.id),
                                detail: text.pair(text.number(month.items.count), text.size(LuskoCleanerFacts.sum(month.items)))) {
                LuskoCleanerLink(all ? text.s.untickMonth : text.s.tickMonth) {
                    store.setTicked(!all, ids: Set(month.items.map(\.id)), in: .screenshots)
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 142), spacing: 12)], spacing: 12) {
                ForEach(month.items) { LuskoCleanerScreenshot(item: $0) }
            }
        }
    }
}

private struct LuskoCleanerScreenshot: View {
    let item: LuskoCleanerItem
    @EnvironmentObject private var store: LuskoCleanerStore
    @Environment(\.cleanerText) private var text

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let day = item.date.map { text.date($0, "MMMd") } ?? ""
        Button { toggle(!item.ticked) } label: {
            VStack(spacing: 5) {
                LuskoCleanerPicture(path: item.path, side: 420)
                    .aspectRatio(16 / 10, contentMode: .fit)
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(LuskoTheme.line, lineWidth: 1))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LuskoTheme.accent, lineWidth: 3)
                        .padding(-4).opacity(item.ticked ? 1 : 0))
                    .overlay(alignment: .topLeading) {
                        LuskoCleanerTick(on: item.ticked, side: 24, radius: 8, ground: Color(white: 1, opacity: 0.92),
                                         edge: Color(white: 0.1, opacity: 0.35)).padding(8)
                    }
                HStack {
                    Text(verbatim: day)
                    Spacer(minLength: 4)
                    Text(verbatim: text.size(item.bytes))
                }
                .font(.system(size: 12)).foregroundStyle(LuskoTheme.muted).monospacedDigit().lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cleanerFocusRing(shape)
        .help(item.path.map { ($0 as NSString).lastPathComponent } ?? item.title)
        .cleanerTickable(item.ticked, label: "\(item.title), \(day), \(text.size(item.bytes))", toggle: toggle)
        .contextMenu { if let path = item.path { Button(text.s.showInFinder) { LuskoCleanerFinder.show(path) } } }
    }

    private func toggle(_ on: Bool) { store.setTicked(on, ids: [item.id], in: .screenshots) }
}

// MARK: - iPhone backups

struct LuskoCleanerBackups: View {
    let words: LuskoCleanerJobWords
    @EnvironmentObject private var store: LuskoCleanerStore
    @Environment(\.cleanerText) private var text

    var body: some View {
        let items = store.jobs[.backups]?.items ?? []
        let going = items.filter(\.ticked)
        LuskoCleanerPage {
            LuskoCleanerTitle(words, text.s)
        } top: {
            LuskoCleanerTotal(bytes: LuskoCleanerFacts.sum(items), line: text.fill(text.s.backupsHeader, words.count(items.count)))
        } content: {
            LuskoCleanerScroll {
                LuskoCleanerTiles(items, across: 3, spacing: 16) { LuskoCleanerBackup(item: $0) }
                LuskoCleanerListNotes(job: .backups)
            }
        } bar: {
            LuskoCleanerPickBar(.backups, count: going.isEmpty ? nil : words.count(going.count), bytes: LuskoCleanerFacts.sum(going))
        }
    }
}

private struct LuskoCleanerBackup: View {
    let item: LuskoCleanerItem
    @EnvironmentObject private var store: LuskoCleanerStore
    @Environment(\.cleanerText) private var text
    @Environment(\.cleanerNarrow) private var narrow

    var body: some View {
        let s = text.s
        let age = item.date.map { text.fill(s.ageOld, text.longAge(days: LuskoCleanerFacts.days(since: $0))) }
        VStack(alignment: .leading, spacing: 0) {
            LuskoCleanerDevice(pad: item.title.localizedCaseInsensitiveContains("ipad")).frame(height: 118, alignment: .bottomLeading)
            Text(verbatim: item.title).font(.system(size: 18, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                .lineLimit(1).truncationMode(.middle).padding(.top, 18)
            LuskoCleanerBigSize(bytes: item.bytes, size: 42).padding(.top, 4)
            if let age, let date = item.date {
                Text(verbatim: age).font(.system(size: 14, weight: .semibold)).foregroundStyle(LuskoTheme.ink).padding(.top, 4)
                Text(verbatim: text.fill(s.lastBackup, (narrow ? text.date(date, "yMMMd") : text.day(date))
                    .replacingOccurrences(of: " ", with: "\u{a0}"))).font(.system(size: 14)).foregroundStyle(LuskoTheme.ink2)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 1)
            }
            Spacer(minLength: 18)
            LuskoCleanerRule()
            HStack(spacing: 11) {
                LuskoCleanerCheckbox(on: item.ticked, label: "\(item.title), \(text.size(item.bytes)), \(age ?? "")") { toggle($0) }
                Text(verbatim: item.ticked ? s.goes : s.stays).font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(LuskoTheme.ink).fixedSize(horizontal: false, vertical: true).accessibilityHidden(true)
            }
            .padding(.top, 14)
        }
        .monospacedDigit()
        .padding(.horizontal, 20).padding(.top, 22).padding(.bottom, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cleanerCard()
        .cleanerSelected(item.ticked)
        .contentShape(Rectangle())
        .onTapGesture { toggle(!item.ticked) }
    }

    private func toggle(_ on: Bool) { store.setTicked(on, ids: [item.id], in: .backups) }
}

/// The outline of an iPhone or an iPad.
private struct LuskoCleanerDevice: View {
    let pad: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: pad ? 10 : 12, style: .continuous).fill(LuskoTheme.sunk)
            .overlay(RoundedRectangle(cornerRadius: pad ? 10 : 12, style: .continuous).strokeBorder(LuskoTheme.ink2, lineWidth: 2.4))
            .overlay(alignment: .top) {
                Capsule().fill(LuskoTheme.ink2).frame(width: pad ? 4 : 18, height: pad ? 4 : 5).padding(.top, 7)
            }
            .overlay(alignment: .bottom) {
                Capsule().fill(LuskoTheme.ink2).frame(width: pad ? 24 : 18, height: 2.4).padding(.bottom, 7)
            }
            .frame(width: pad ? 87 : 59, height: 117)
            .accessibilityHidden(true)
    }
}

// MARK: - App leftovers

struct LuskoCleanerLeftovers: View {
    let words: LuskoCleanerJobWords
    @EnvironmentObject private var store: LuskoCleanerStore
    @Environment(\.cleanerText) private var text

    var body: some View {
        let s = text.s
        let items = store.jobs[.leftovers]?.items ?? []
        let apps = LuskoCleanerFacts.groups(items).sorted { LuskoCleanerFacts.sum($0.items) > LuskoCleanerFacts.sum($1.items) }
        let going = apps.filter { $0.going > 0 }
        let all = items.allSatisfy(\.ticked)
        LuskoCleanerPage {
            LuskoCleanerTitle(words, s)
        } top: {
            LuskoCleanerTotal(bytes: LuskoCleanerFacts.sum(items), line: text.count(\.leftoversHeader, apps.count))
        } tools: {
            LuskoCleanerButton(all ? s.untickAll : s.tickAll) { store.setTicked(!all, ids: Set(items.map(\.id)), in: .leftovers) }
        } content: {
            LuskoCleanerScroll(spacing: 14) {
                LuskoCleanerNote(symbol: "magnifyingglass", sentence: s.leftoversNote)
                LuskoCleanerTiles(apps, across: 2, spacing: 14) { LuskoCleanerGoneApp(app: $0) }
                LuskoCleanerListNotes(job: .leftovers)
            }
        } bar: {
            LuskoCleanerPickBar(.leftovers, count: going.isEmpty ? nil : text.count(\.nApps, going.count),
                                bytes: LuskoCleanerFacts.sum(items.filter(\.ticked)))
        }
    }
}

private struct LuskoCleanerGoneApp: View {
    let app: LuskoCleanerGroup
    @EnvironmentObject private var store: LuskoCleanerStore
    @Environment(\.cleanerText) private var text

    var body: some View {
        let on = app.going == app.items.count
        let name = app.items.first?.title ?? app.id
        let bytes = LuskoCleanerFacts.sum(app.items)
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 13) {
                LuskoCleanerCheckbox(on: on, mixed: app.going > 0 && !on, label: "\(name), \(text.size(bytes))") { toggle($0) }
                Text(verbatim: String(name.prefix(1)).uppercased()).font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(LuskoTheme.muted).frame(width: 42, height: 42)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(LuskoTheme.well))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(LuskoTheme.line, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: name).font(.system(size: 16, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                    if app.id != name {
                        Text(verbatim: app.id).font(.system(size: 12.5)).foregroundStyle(LuskoTheme.muted).truncationMode(.middle)
                    }
                }
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: text.size(bytes)).font(.system(size: 20, weight: .medium)).foregroundStyle(LuskoTheme.ink).fixedSize()
            }
            VStack(spacing: 0) {
                ForEach(app.items) { item in
                    HStack(spacing: 8) {
                        Text(verbatim: item.detail).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                        Text(verbatim: text.size(item.bytes)).fixedSize()
                    }
                    .font(.system(size: 13)).foregroundStyle(LuskoTheme.ink2)
                    .frame(minHeight: 27)
                    .overlay(alignment: .top) { LuskoCleanerRule() }
                    .help(item.path.map(LuskoCleanerFinder.short) ?? "")
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .monospacedDigit()
        .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cleanerCard()
        .cleanerSelected(on)
        .contentShape(Rectangle())
        .onTapGesture { toggle(!on) }
        .contextMenu {
            if let path = app.items.first?.path { Button(text.s.showInFinder) { LuskoCleanerFinder.show(path) } }
        }
    }

    private func toggle(_ on: Bool) { store.setTicked(on, ids: Set(app.items.map(\.id)), in: .leftovers) }
}

/// Cards in rows, each row as tall as its tallest card.
struct LuskoCleanerTiles<Element: Identifiable, Card: View>: View {
    let elements: [Element]
    let across: Int
    let spacing: CGFloat
    let card: (Element) -> Card

    init(_ elements: [Element], across: Int, spacing: CGFloat, @ViewBuilder card: @escaping (Element) -> Card) {
        self.elements = elements
        self.across = across
        self.spacing = spacing
        self.card = card
    }

    var body: some View {
        LazyVStack(spacing: spacing) {
            ForEach(Array(stride(from: 0, to: elements.count, by: across)), id: \.self) { start in
                HStack(alignment: .top, spacing: spacing) {
                    ForEach(0..<across, id: \.self) { column in
                        if start + column < elements.count { card(elements[start + column]) } else { Color.clear.frame(height: 1) }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
