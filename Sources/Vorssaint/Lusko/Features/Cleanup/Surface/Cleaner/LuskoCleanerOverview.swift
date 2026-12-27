// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner's window, the first screen: how full the disk is, what is safe to clean right now, and what is worth a look,
// biggest first. Before a scan it is an invitation; while scanning the same page fills in.

import SwiftUI

struct LuskoCleanerOverview: View {
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var nav: LuskoCleanerNav
    @EnvironmentObject private var settings: LuskoCleanerSettings
    @Environment(\.cleanerText) private var text
    @Environment(\.cleanerNarrow) private var narrow
    @Environment(\.cleanerGuests) private var guests

    private var shown: [LuskoCleanerJob] { settings.listed(guests.shown(text)) }

    var body: some View {
        let shown = shown
        let scanning = LuskoCleanerFacts.scanning(store.jobs, jobs: shown)
        let safe = LuskoCleanerFacts.sum(LuskoCleanerFacts.safeJunk(store.jobs))
        let look = LuskoCleanerFacts.lookTotal(store.jobs, jobs: shown)
        if !scanning.isEmpty {
            found(shown, safe: safe, look: look, scanning: scanning)
        } else if shown.allSatisfy({ (store.jobs[$0]?.phase ?? .notScanned) == .notScanned }) {
            before
        } else if LuskoCleanerFacts.junkLeft(store.jobs) + look < 1_000_000, !shown.contains(where: { store.jobs[$0]?.phase == .needsAccess }) {
            tidy
        } else {
            found(shown, safe: safe, look: look, scanning: [])
        }
    }

    private var title: some View { LuskoCleanerTitle(name: text.s.overview, symbol: "square.grid.2x2") }

    private var scanAgain: some View {
        LuskoCleanerButton(text.s.scanAgain, size: .small) { nav.scan(settings.scanned(shown), store: store) }
    }

    // MARK: Before a scan

    private var before: some View {
        LuskoCleanerPage {
            title
        } top: {
            LuskoCleanerHeadline(text.s.startTitle)
        } content: {
            LuskoCleanerScroll {
                start
                cells
                VStack(spacing: 0) {
                    LuskoCleanerSetting(title: text.s.lookFiles, detail: text.s.lookFilesText + " " + text.s.lookFilesAsk) {
                        LuskoCleanerSwitch(on: settings.options.looksInFiles, label: text.s.lookFiles) { on in
                            settings.change(options: { $0.looksInFiles = on })
                        }
                    }
                }
                .cleanerCard()
                LuskoCleanerScheduleLine()
            }
        }
    }

    private var start: some View {
        HStack(spacing: 28) {
            if let disk = store.disk {
                VStack(alignment: .leading, spacing: 0) {
                    LuskoCleanerBigSize(bytes: disk.free, size: 60)
                    let low = LuskoCleanerDisk(total: disk.total, free: disk.free).isLow
                    LuskoCleanerSentence(text.fill(text.s.freeOf, text.size(disk.total)) + (low ? " **\(text.s.isLow)**" : ""))
                        .font(.system(size: 16)).foregroundStyle(LuskoTheme.ink2).padding(.top, 4)
                }
                .accessibilityElement(children: .combine)
            }
            Spacer(minLength: 0)
            VStack(spacing: 9) {
                LuskoCleanerButton(text.s.scanMac, kind: .primary, size: .large) {
                    nav.scan(settings.scanned(shown), store: store)
                }
                Text(verbatim: text.s.reviewFirst).font(.system(size: 13.5)).foregroundStyle(LuskoTheme.muted)
            }
        }
        .padding(28)
        .cleanerCard()
    }

    private var cells: some View {
        let s = text.s
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: narrow ? 2 : 4),
                         spacing: 12) {
            cell(LuskoCleanerIcon.broom, s.junk, s.junkCell)
            cell("externaldrive", s.yourFiles, s.filesCell)
            cell("puzzlepiece.extension", s.apps, s.appsCell)
            cell("iphone", s.backups, s.backupsCell)
        }
    }

    private func cell(_ symbol: String, _ name: String, _ line: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            LuskoCleanerIcon(name: symbol, size: 24).foregroundStyle(LuskoTheme.accentInk)
            Text(verbatim: name).font(.system(size: 14, weight: .semibold)).foregroundStyle(LuskoTheme.ink).padding(.top, 8)
            Text(verbatim: line).font(.system(size: 13)).foregroundStyle(LuskoTheme.muted).padding(.top, 2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.vertical, 15)
        .frame(maxWidth: .infinity, minHeight: 124, maxHeight: .infinity, alignment: .topLeading)
        .cleanerCard()
        .accessibilityElement(children: .combine)
    }

    // MARK: Nothing found

    private var tidy: some View {
        LuskoCleanerPage {
            title
        } top: {
            LuskoCleanerHeadline(text.s.tidy)
        } tools: {
            scanAgain
        } content: {
            LuskoCleanerScroll {
                LuskoCleanerDiskCard(disk: LuskoCleanerFacts.disk(store.disk, [:], jobs: []))
                LuskoCleanerScheduleLine()
            }
        }
    }

    // MARK: Results, or on the way there

    private func found(_ shown: [LuskoCleanerJob], safe: Int64, look: Int64, scanning: [LuskoCleanerJob]) -> some View {
        LuskoCleanerPage {
            title
        } top: {
            LuskoCleanerHeadline(headline(safe: safe, look: look, scanning: !scanning.isEmpty))
        } tools: {
            if scanning.isEmpty { scanAgain }
        } content: {
            LuskoCleanerScroll {
                LuskoCleanerDiskCard(disk: LuskoCleanerFacts.disk(store.disk, store.jobs, jobs: shown))
                HStack(alignment: .top, spacing: 16) {
                    Group {
                        if !scanning.isEmpty {
                            LuskoCleanerFoundCard(found: safe + look, scanning: scanning, of: shown.count)
                        } else if safe > 0 {
                            LuskoCleanerSafeCard(items: LuskoCleanerFacts.safeJunk(store.jobs))
                        } else if LuskoCleanerFacts.junkLeft(store.jobs) > 0 {
                            LuskoCleanerOtherCard(bytes: LuskoCleanerFacts.junkLeft(store.jobs))
                        } else {
                            LuskoCleanerCleanCard()
                        }
                    }
                    .frame(width: narrow ? 250 : 284)
                    // As tall as what it says: beside a long list its button must not end up below the window.
                    .fixedSize(horizontal: false, vertical: true)
                    LuskoCleanerRank(jobs: shown, scanning: scanning)
                }
                .fixedSize(horizontal: false, vertical: true)
                LuskoCleanerScheduleLine()
            }
        }
    }

    private func headline(safe: Int64, look: Int64, scanning: Bool) -> String {
        let s = text.s
        if scanning { return s.looking }
        if safe == 0 {
            let other = LuskoCleanerFacts.junkLeft(store.jobs)
            if other == 0 { return text.fill(s.headlineLook, text.size(look)) }
            return look == 0 ? text.fill(s.headlineOther, text.size(other))
                : text.fill(s.headlineOtherLook, text.size(other), text.size(look))
        }
        return look == 0 ? text.fill(s.headlineSafe, text.size(safe)) : text.fill(s.headline, text.size(safe), text.size(look))
    }
}

// MARK: - The disk

struct LuskoCleanerDiskCard: View {
    let disk: LuskoCleanerDisk?
    @Environment(\.cleanerText) private var text

    /// What Finder calls the startup disk.
    static let name = (try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeLocalizedNameKey]))?
        .volumeLocalizedName ?? "Macintosh HD"

    var body: some View {
        if let disk {
            let s = text.s
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(verbatim: text.fill(s.freeAmount, text.size(disk.free))).font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(LuskoTheme.ink)
                    Text(verbatim: text.fill(s.diskOf, text.size(disk.total), Self.name)).font(.system(size: 14))
                        .foregroundStyle(LuskoTheme.ink2).lineLimit(1)
                    if disk.isLow { LuskoCleanerTag(title: s.tagLow, tone: .bad) }
                }
                .monospacedDigit()
                LuskoCleanerMeter(parts: [
                    .init(id: s.inUse, bytes: disk.used, fill: LuskoCleanerInk.used),
                    .init(id: s.worthLook, bytes: disk.look, fill: LuskoTheme.seriesAmber),
                    .init(id: s.inTrash, bytes: disk.trash, fill: LuskoTheme.seriesCoral),
                    .init(id: s.safeToClean, bytes: disk.safe, fill: LuskoCleanerInk.okFill),
                    .init(id: s.free, bytes: disk.free, fill: LuskoTheme.sunk, hatched: true)
                ], label: text.fill(s.freeAmount, text.size(disk.free)))
            }
            .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cleanerCard()
        }
    }
}

// MARK: - The card on the left

/// What is safe, by category, and the main button.
private struct LuskoCleanerSafeCard: View {
    let items: [LuskoCleanerItem]
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var nav: LuskoCleanerNav
    @Environment(\.cleanerText) private var text
    @Environment(\.cleanerNarrow) private var narrow

    var body: some View {
        let s = text.s
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text(verbatim: s.junk).font(.system(size: 14, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                LuskoCleanerTag(title: s.tagSafe, tone: .ok)
            }
            LuskoCleanerBigSize(bytes: LuskoCleanerFacts.sum(items), size: 60).padding(.top, 8)
            Text(verbatim: s.appsRebuild).font(.system(size: 14)).foregroundStyle(LuskoTheme.ink2).padding(.top, 2)
            // In a small window the button comes first, so it is on the screen without scrolling.
            if narrow { main.padding(.top, 14) }
            VStack(spacing: 0) {
                ForEach(LuskoCleanerFacts.safeSections, id: \.self) { section in
                    let rows = items.filter { $0.section == section }
                    if !rows.isEmpty {
                        HStack(spacing: 8) {
                            Text(verbatim: LuskoCleanerJobWords.junk(section, s).name).lineLimit(1)
                            Spacer(minLength: 0)
                            Text(verbatim: text.size(LuskoCleanerFacts.sum(rows))).fontWeight(.semibold)
                        }
                        .font(.system(size: 13.5)).foregroundStyle(LuskoTheme.ink).monospacedDigit()
                        .frame(minHeight: 31)
                        .overlay(alignment: .top) { Rectangle().fill(LuskoTheme.ok.opacity(0.24)).frame(height: 1) }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .padding(.top, 13)
            Spacer(minLength: narrow ? 0 : 16)
            if !narrow { main }
            LuskoCleanerLink(s.seeEvery) { nav.go(.job(.junk), store: store) }
                .frame(maxWidth: .infinity).padding(.top, 12)
        }
        .padding(20)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: LuskoTheme.cardRadius, style: .continuous).fill(LuskoCleanerInk.okSoft))
        .overlay(RoundedRectangle(cornerRadius: LuskoTheme.cardRadius, style: .continuous)
            .strokeBorder(LuskoTheme.ok.opacity(0.35), lineWidth: 1))
    }

    private var main: some View {
        LuskoCleanerButton(text.s.reviewAndClean, kind: .primary, fills: true) {
            nav.review(.junk, only: Set(items.filter(\.ticked).map(\.id)), store: store)
        }
        .disabled(!items.contains(where: \.ticked))
    }
}

/// While scanning: what has turned up, and how far it is.
private struct LuskoCleanerFoundCard: View {
    let found: Int64
    let scanning: [LuskoCleanerJob]
    let of: Int
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var settings: LuskoCleanerSettings
    @Environment(\.cleanerText) private var text
    @Environment(\.cleanerGuests) private var guests

    var body: some View {
        let s = text.s
        let all = max(of, scanning.count)
        let done = all - scanning.count
        let now = scanning.first.flatMap { guests.words($0, text, screenshotDays: settings.options.screenshotDays)?.name }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                LuskoCleanerSpinner()
                Text(verbatim: s.foundSoFar).font(.system(size: 14, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
            }
            LuskoCleanerBigSize(bytes: found, size: 60).padding(.top, 8)
            Text(verbatim: text.fill(s.checking, now ?? "")).font(.system(size: 14)).foregroundStyle(LuskoTheme.ink2)
                .padding(.top, 2)
            LuskoCleanerProgress(part: (Double(done) + 0.5) / Double(max(1, all))).padding(.top, 18).padding(.bottom, 10)
            LuskoCleanerFine(text.fill(s.stepOf, text.number(min(all, done + 1)), text.number(all)))
            Spacer(minLength: 18)
            LuskoCleanerButton(s.cancelScan, fills: true) { store.stop() }
        }
        .padding(20)
        .frame(maxHeight: .infinity, alignment: .top)
        .cleanerCard()
    }
}

/// The safe part is gone, and the other caches are still there.
private struct LuskoCleanerOtherCard: View {
    let bytes: Int64
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var nav: LuskoCleanerNav
    @Environment(\.cleanerText) private var text

    var body: some View {
        let s = text.s
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: s.junk).font(.system(size: 14, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
            LuskoCleanerBigSize(bytes: bytes, size: 60).padding(.top, 8)
            Text(verbatim: s.other).font(.system(size: 14, weight: .semibold)).foregroundStyle(LuskoTheme.ink).padding(.top, 2)
            LuskoCleanerPara(s.otherText)
            Spacer(minLength: 18)
            LuskoCleanerButton(s.seeEvery, fills: true) { nav.go(.job(.junk), store: store) }
        }
        .padding(20)
        .frame(maxHeight: .infinity, alignment: .top)
        .cleanerCard()
    }
}

/// Junk is gone.
private struct LuskoCleanerCleanCard: View {
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var nav: LuskoCleanerNav
    @Environment(\.cleanerText) private var text

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: text.s.junk).font(.system(size: 14, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
            LuskoCleanerSeal(symbol: "checkmark", ground: LuskoTheme.surface).padding(.top, 20).padding(.bottom, 4)
            LuskoCleanerPara(text.s.allClean, lead: true)
            LuskoCleanerPara(text.s.buildsUp)
            Spacer(minLength: 18)
            LuskoCleanerButton(text.s.onSchedule, fills: true) { nav.go(.schedule, store: store) }
        }
        .padding(20)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: LuskoTheme.cardRadius, style: .continuous).fill(LuskoCleanerInk.okSoft))
        .overlay(RoundedRectangle(cornerRadius: LuskoTheme.cardRadius, style: .continuous)
            .strokeBorder(LuskoTheme.ok.opacity(0.35), lineWidth: 1))
    }
}

// MARK: - Worth a look

private struct LuskoCleanerRank: View {
    let jobs: [LuskoCleanerJob]
    let scanning: [LuskoCleanerJob]
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var nav: LuskoCleanerNav
    @EnvironmentObject private var settings: LuskoCleanerSettings
    @Environment(\.cleanerText) private var text
    @Environment(\.cleanerNarrow) private var narrow
    @Environment(\.cleanerGuests) private var guests

    var body: some View {
        let rows = LuskoCleanerFacts.looked.filter(jobs.contains)
        let sizes = Dictionary(uniqueKeysWithValues: rows.map { ($0, LuskoCleanerFacts.bytes($0, store.jobs)) })
        // While scanning the scale starts at a twentieth of the disk, so an early small number does not fill its bar.
        let least = scanning.isEmpty ? 1 : max(1, (store.disk?.total ?? 0) / 20)
        let most = max(least, sizes.values.max() ?? 1)
        // Rows only change places once every number is in.
        let ordered = scanning.isEmpty ? rows.enumerated().sorted {
            (sizes[$0.element] ?? 0, -$0.offset) > (sizes[$1.element] ?? 0, -$1.offset)
        }.map(\.element) : rows
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: scanning.isEmpty ? text.s.biggestFirst : text.s.filling)
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(LuskoTheme.ink).cleanerHeading()
                .padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 9)
            ForEach(ordered, id: \.self) { job in
                row(job, sizes[job] ?? 0, most)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.bottom, 6)
        .cleanerCard()
    }

    @ViewBuilder
    private func row(_ job: LuskoCleanerJob, _ bytes: Int64, _ most: Int64) -> some View {
        if let words = guests.words(job, text, screenshotDays: settings.options.screenshotDays) {
            let state = store.jobs[job] ?? LuskoCleanerJobState()
            let ready = LuskoCleanerFacts.isReady(job, store.jobs)
            let part = ready && bytes > 0 ? max(0.012, Double(bytes) / Double(most)) : 0
            let ink = words.risk == .permanent ? LuskoTheme.seriesCoral : LuskoTheme.seriesAmber
            let line = line(job, state, words)
            LuskoCleanerRankRow(label: [words.name, ready && bytes > 0 ? text.size(bytes) : "", line].filter { !$0.isEmpty }.joined(separator: ", ")) {
                nav.go(.job(job), store: store)
            } content: {
                LuskoCleanerIcon(name: words.symbol, size: 20).foregroundStyle(LuskoTheme.muted).frame(width: 24)
                if narrow {
                    VStack(alignment: .leading, spacing: 5) {
                        name(words.name, line)
                        bar(part, ink, 6)
                    }
                } else {
                    name(words.name, line).frame(width: 196, alignment: .leading)
                    bar(part, ink, 14)
                }
                ZStack(alignment: .trailing) {
                    Color.clear
                    if ready, bytes > 0 {
                        Text(verbatim: text.size(bytes)).font(.system(size: 16, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(LuskoTheme.ink).lineLimit(1).fixedSize()
                    } else if ready, !state.items.isEmpty {
                        Text(verbatim: text.number(state.items.count)).font(.system(size: 16, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(LuskoTheme.ink).lineLimit(1).fixedSize()
                    } else if ready {
                        Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(LuskoTheme.ok)
                    } else if job == scanning.first {
                        LuskoCleanerSpinner()
                    }
                }
                .frame(width: 76, alignment: .trailing)
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(LuskoTheme.muted).frame(width: 16)
            }
        }
    }

    private func name(_ name: String, _ line: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: name).font(.system(size: 14, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
            Text(verbatim: line).font(.system(size: 12.5)).foregroundStyle(LuskoTheme.muted).monospacedDigit()
        }
        .lineLimit(1)
    }

    private func bar(_ part: Double, _ ink: Color, _ height: CGFloat) -> some View {
        GeometryReader { space in
            RoundedRectangle(cornerRadius: min(5, height / 2), style: .continuous).fill(LuskoTheme.sunk)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: min(5, height / 2), style: .continuous).fill(ink)
                        .frame(width: part > 0 ? max(3, space.size.width * part) : 0)
                }
        }
        .frame(height: height)
    }

    private func line(_ job: LuskoCleanerJob, _ state: LuskoCleanerJobState, _ words: LuskoCleanerJobWords) -> String {
        switch state.phase {
        case .ready, .cleaning: return state.items.isEmpty ? text.s.nothingLeft : words.say(state.items)
        case .scanning: return job == scanning.first ? text.s.lookingNow : text.s.waiting
        case .notScanned: return text.s.notScanned
        case .needsAccess: return text.s.needsAccess
        case let .unavailable(reason): return reason
        }
    }
}

private struct LuskoCleanerRankRow<Content: View>: View {
    let label: String
    let action: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) { content() }
                .padding(.leading, 18).padding(.trailing, 16).padding(.vertical, 3)
                .frame(minHeight: 48)
                .background(hovered ? LuskoTheme.well.opacity(0.45) : .clear)
                .overlay(alignment: .top) { Rectangle().fill(LuskoTheme.hairline).frame(height: 1) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cleanerFocusRing(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .onHover { hovered = $0 }
        .accessibilityLabel(label)
    }
}

// MARK: - The schedule in one line

struct LuskoCleanerScheduleLine: View {
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var nav: LuskoCleanerNav
    @EnvironmentObject private var settings: LuskoCleanerSettings
    @Environment(\.cleanerText) private var text

    var body: some View {
        let schedule = settings.schedule
        let s = text.s
        HStack(spacing: 12) {
            LuskoCleanerIcon(name: "clock", size: 20).foregroundStyle(LuskoTheme.muted)
            LuskoCleanerSentence(schedule.frequency == .off ? s.autoOff
                : text.fill(s.autoRuns, text.runs(weekly: schedule.frequency == .weekly, weekday: schedule.weekday,
                                                  hour: schedule.hour, minute: schedule.minute))
                    + (schedule.lastRun == nil ? "" : " " + text.fill(s.lastFreed, text.size(schedule.lastFreed))))
                .font(.system(size: 14)).foregroundStyle(LuskoTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            LuskoCleanerButton(s.change, size: .small) { nav.go(.schedule, store: store) }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .cleanerCard()
    }
}

// MARK: - One setting

/// A setting's name and what it does, with its control on the right.
struct LuskoCleanerSetting<Control: View>: View {
    let title: String
    var detail = ""
    var tag: String?
    @ViewBuilder let control: () -> Control

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 8) {
                    Text(verbatim: title).font(.system(size: 15, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if let tag { LuskoCleanerTag(title: tag, tone: .warn) }
                }
                if !detail.isEmpty {
                    Text(verbatim: detail).font(.system(size: 13.5)).foregroundStyle(LuskoTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control()
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
    }
}

struct LuskoCleanerRule: View {
    var body: some View { Rectangle().fill(LuskoTheme.hairline).frame(height: 1) }
}
