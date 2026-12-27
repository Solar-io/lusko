// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner's window, one job from start to end: before a scan, scanning, its list, nothing found, no access, moving. Every
// job goes through this one view; only the list differs. The review and the result are in their own files.

import AppKit
import SwiftUI

struct LuskoCleanerJobScreen: View {
    let job: LuskoCleanerJob
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var nav: LuskoCleanerNav
    @EnvironmentObject private var settings: LuskoCleanerSettings
    @Environment(\.cleanerText) private var text
    @Environment(\.cleanerGuests) private var guests

    var body: some View {
        if job == .screenshots, settings.options.screenshotDays == 0 {
            LuskoCleanerScreenshotsOff()
        } else if let words = guests.words(job, text, screenshotDays: settings.options.screenshotDays) {
            let state = store.jobs[job] ?? LuskoCleanerJobState()
            switch state.phase {
            case .notScanned: LuskoCleanerBefore(job: job, words: words)
            case .scanning: LuskoCleanerRunning(job: job, words: words, progress: state.progress)
            case let .cleaning(done, count):
                LuskoCleanerWorking(words: words, done: done, of: count, permanent: state.items.contains(where: \.permanent))
            case .needsAccess:
                if job == .trash { LuskoCleanerLockedTrash(words: words, notes: state.notes) }
                else { LuskoCleanerLocked(job: job, words: words) }
            case let .unavailable(reason): LuskoCleanerUnavailable(job: job, words: words, reason: reason)
            case .ready:
                switch nav.step(job) {
                case .review: LuskoCleanerReview(job: job, words: words)
                case .result:
                    if let last = state.last { LuskoCleanerResult(job: job, words: words, result: last) } else { list(words, state) }
                case .list: list(words, state)
                }
            }
        }
    }

    @ViewBuilder
    private func list(_ words: LuskoCleanerJobWords, _ state: LuskoCleanerJobState) -> some View {
        if state.items.isEmpty {
            LuskoCleanerNothing(job: job, words: words)
        } else {
            switch job {
            case .junk: LuskoCleanerJunk(words: words)
            case .trash: LuskoCleanerTrash(words: words)
            case .large: LuskoCleanerLarge(words: words)
            case .duplicates: LuskoCleanerDuplicates(words: words)
            case .photos: LuskoCleanerPhotos(words: words)
            case .screenshots: LuskoCleanerScreenshots(words: words)
            case .backups: LuskoCleanerBackups(words: words)
            case .leftovers: LuskoCleanerLeftovers(words: words)
            case .installers, .projects, .docker, .browsers: guests.jobs(job, text)?.list()
            }
        }
    }
}

// MARK: - Before

private struct LuskoCleanerBefore: View {
    let job: LuskoCleanerJob
    let words: LuskoCleanerJobWords
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var nav: LuskoCleanerNav
    @EnvironmentObject private var settings: LuskoCleanerSettings
    @Environment(\.cleanerText) private var text
    @Environment(\.cleanerGuests) private var guests

    var body: some View {
        let s = text.s
        LuskoCleanerPage {
            LuskoCleanerTitle(words, s)
        } top: {
            LuskoCleanerHeadline(words.start)
        } content: {
            LuskoCleanerScroll(spacing: 22) {
                LuskoCleanerThree {
                    LuskoCleanerFact(symbol: "magnifyingglass", title: s.finds, line: words.finds)
                    LuskoCleanerFact(symbol: "checkmark.shield", title: s.leaves, line: words.leaves)
                    LuskoCleanerFact(symbol: "checkmark", title: s.ticks, line: words.ticks)
                }
                HStack(spacing: 18) {
                    LuskoCleanerButton(s.scan, kind: .primary, size: .large) {
                        // The job on the screen is scanned even where the full scan leaves it out.
                        nav.scan(settings.scanned(guests.shown(text)).union([job]), store: store)
                    }
                    LuskoCleanerFine(s.scanNote)
                }
            }
        }
    }
}

struct LuskoCleanerFact: View {
    let symbol: String
    let title: String
    let line: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            LuskoCleanerIcon(name: symbol, size: 24).foregroundStyle(LuskoTheme.accentInk)
            Text(verbatim: title).font(.system(size: 15, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                .padding(.top, 12).padding(.bottom, 5)
            Text(verbatim: line).font(.system(size: 14)).lineSpacing(2).foregroundStyle(LuskoTheme.ink2)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cleanerCard()
        .accessibilityElement(children: .combine)
    }
}

/// Three cards of one height, side by side.
struct LuskoCleanerThree<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(alignment: .top, spacing: 14) { content() }.fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Scanning

private struct LuskoCleanerRunning: View {
    let job: LuskoCleanerJob
    let words: LuskoCleanerJobWords
    let progress: LuskoCleanerJobState.Progress?
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var settings: LuskoCleanerSettings
    @Environment(\.cleanerText) private var text
    @Environment(\.cleanerGuests) private var guests

    var body: some View {
        let s = text.s
        let shown = guests.shown(text)
        let running = LuskoCleanerFacts.scanning(store.jobs, jobs: shown)
        // A job with something to count has started, whatever else is running.
        let first = running.first.flatMap { $0 == job || progress != nil ? nil : $0 }
        let ahead = first.flatMap { guests.words($0, text, screenshotDays: settings.options.screenshotDays)?.name }
        let keeps = [.large, .duplicates, .photos].contains(job)
        LuskoCleanerPage {
            LuskoCleanerTitle(words, s, tagged: false)
        } top: {
            LuskoCleanerHeadline(ahead == nil ? words.now : s.waitingTurn)
            LuskoCleanerPara([ahead.map { text.fill(s.checkingFirst, $0) } ?? counted, s.openReady]
                .filter { !$0.isEmpty }.joined(separator: " "))
        } tools: {
            LuskoCleanerButton(keeps ? s.stopHere : s.cancel) { store.stop() }
        } content: {
            LuskoCleanerScroll(spacing: 20) {
                LuskoCleanerProgress(part: part(ahead != nil, place: running.firstIndex(of: job) ?? 0))
                VStack(spacing: 10) {
                    ForEach(0..<4) { row in
                        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(LuskoTheme.sunk).frame(height: 56)
                            .opacity([1, 0.75, 0.5, 0.28][row])
                    }
                }
                .accessibilityHidden(true)
                if keeps { LuskoCleanerFine(s.stopKeeps) }
            }
        }
    }

    private var counted: String {
        guard let progress else { return "" }
        return progress.of.map { text.fill(text.s.comparedOf, text.number(progress.done), text.number($0)) }
            ?? text.count(\.filesChecked, progress.done)
    }

    private func part(_ waiting: Bool, place: Int) -> Double {
        if waiting { return 0.05 }
        guard let progress, let all = progress.of, all > 0 else { return progress == nil ? 0.35 : 0.6 }
        return max(0.05, Double(progress.done) / Double(all))
    }
}

private struct LuskoCleanerWorking: View {
    let words: LuskoCleanerJobWords
    let done: Int
    let of: Int
    let permanent: Bool
    @Environment(\.cleanerText) private var text

    var body: some View {
        let s = text.s
        LuskoCleanerPage {
            LuskoCleanerTitle(words, s, tagged: false)
        } top: {
            LuskoCleanerHeadline(permanent ? s.erasing : s.moving)
            LuskoCleanerPara(text.fill(s.progressOf, text.number(done), text.number(of)))
        } content: {
            LuskoCleanerScroll { LuskoCleanerProgress(part: of > 0 ? Double(done) / Double(of) : 0) }
        }
    }
}

// MARK: - Nothing, no access

private struct LuskoCleanerNothing: View {
    let job: LuskoCleanerJob
    let words: LuskoCleanerJobWords
    @Environment(\.cleanerText) private var text

    var body: some View {
        LuskoCleanerPage {
            LuskoCleanerTitle(words, text.s, tagged: false)
        } top: {
            LuskoCleanerHeadline(words.nothing)
        } content: {
            LuskoCleanerScroll {
                LuskoCleanerListNotes(job: job)
                LuskoCleanerNextUp(job: job)
            }
        }
    }
}

private struct LuskoCleanerLocked: View {
    let job: LuskoCleanerJob
    let words: LuskoCleanerJobWords
    @EnvironmentObject private var settings: LuskoCleanerSettings
    @Environment(\.cleanerText) private var text

    var body: some View {
        let s = text.s
        LuskoCleanerPage {
            LuskoCleanerTitle(words, s, tagged: false)
        } top: {
            LuskoCleanerHeadline(job == .backups ? s.lockedTitle : job == .browsers ? s.browsersLockedTitle : s.needsAccess)
        } content: {
            LuskoCleanerScroll {
                LuskoCleanerNote(symbol: "lock",
                                 sentence: job == .backups ? s.lockedNote : job == .browsers ? s.browsersLockedNote : s.fullDiskNeeded,
                                 tone: .warn) {
                    LuskoCleanerButton(s.allowAccess, size: .small) { settings.ask(.fullDisk) }
                }
                if job == .backups { LuskoCleanerFine(s.restScanned) }
            }
        }
    }
}

/// Lusko cannot look into the Trash, so it offers the two ways that need no permission.
private struct LuskoCleanerLockedTrash: View {
    let words: LuskoCleanerJobWords
    let notes: [String]
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var settings: LuskoCleanerSettings
    @Environment(\.cleanerText) private var text
    @State private var asking = false

    var body: some View {
        let s = text.s
        LuskoCleanerPage {
            LuskoCleanerTitle(words, s, tagged: false)
        } top: {
            LuskoCleanerHeadline(s.trashLockedTitle)
        } content: {
            LuskoCleanerScroll {
                LuskoCleanerNote(symbol: "lock", sentence: s.trashLockedNote, tone: .warn) {
                    LuskoCleanerButton(s.allowAccess, size: .small) { settings.ask(.fullDisk) }
                }
                ForEach(notes, id: \.self) { LuskoCleanerNote(symbol: "exclamationmark.triangle", sentence: $0, tone: .warn) }
                LuskoCleanerFlow(spacing: 10, lineSpacing: 10) {
                    LuskoCleanerButton(s.emptyUnseen, kind: .danger) { asking = true }
                    LuskoCleanerButton(s.openInFinder, symbol: "folder") {
                        NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory() + "/.Trash", isDirectory: true))
                    }
                }
            }
        }
        .alert(s.emptyUnseenQuestion, isPresented: $asking) {
            Button(s.emptyTrash, role: .destructive) { store.emptyTrashUnseen() }
            Button(s.cancel, role: .cancel) {}
        } message: {
            Text(verbatim: s.emptyUnseenText)
        }
    }
}

private struct LuskoCleanerUnavailable: View {
    let job: LuskoCleanerJob
    let words: LuskoCleanerJobWords
    let reason: String
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var nav: LuskoCleanerNav
    @Environment(\.cleanerText) private var text

    var body: some View {
        LuskoCleanerPage {
            LuskoCleanerTitle(words, text.s, tagged: false)
        } top: {
            LuskoCleanerHeadline(reason)
        } content: {
            LuskoCleanerScroll {
                LuskoCleanerButton(text.s.scanAgain) { nav.scan([job], store: store) }
                LuskoCleanerNextUp(job: job)
            }
        }
    }
}

// MARK: - The next job

/// Where to go from a job that is finished.
struct LuskoCleanerNextUp: View {
    let job: LuskoCleanerJob
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var nav: LuskoCleanerNav
    @EnvironmentObject private var settings: LuskoCleanerSettings
    @Environment(\.cleanerText) private var text
    @Environment(\.cleanerGuests) private var guests

    var body: some View {
        if let next = LuskoCleanerFacts.next(after: job, store.jobs, jobs: settings.listed(guests.shown(text))),
           let words = guests.words(next, text, screenshotDays: settings.options.screenshotDays) {
            let bytes = next == .junk ? LuskoCleanerFacts.sum(LuskoCleanerFacts.safeJunk(store.jobs))
                : LuskoCleanerFacts.bytes(next, store.jobs)
            HStack(spacing: 16) {
                LuskoCleanerIcon(name: words.symbol, size: 26).foregroundStyle(LuskoTheme.accentInk)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: text.fill(text.s.nextUp, words.name, text.size(bytes)))
                        .font(.system(size: 16, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                    Text(verbatim: words.say(store.jobs[next]?.items ?? [])).font(.system(size: 14))
                        .foregroundStyle(LuskoTheme.muted)
                }
                .monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .leading)
                LuskoCleanerButton(text.s.open) { nav.go(.job(next), store: store) }
            }
            .padding(.horizontal, 20).padding(.vertical, 18)
            .cleanerCard()
        }
    }
}
