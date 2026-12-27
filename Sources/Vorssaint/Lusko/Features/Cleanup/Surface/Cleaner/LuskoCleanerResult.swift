// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner's window, what a cleanup did, the same for every job: how much, what stayed and why, Undo, what it means for
// the disk, and the next thing worth doing. Also the Undo screen, which lists every cleanup that can still be put back.

import SwiftUI

struct LuskoCleanerResult: View {
    let job: LuskoCleanerJob
    let words: LuskoCleanerJobWords
    let result: LuskoCleanerPassResult
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var nav: LuskoCleanerNav
    @Environment(\.cleanerText) private var text

    /// The pass this result made. There is none when nothing can come back.
    private var pass: LuskoCleanerPass? {
        store.passes.first.flatMap { $0.job == job && $0.count == result.removed && $0.bytes == result.bytes ? $0 : nil }
    }

    var body: some View {
        let s = text.s
        let permanent = job == .trash || job == .docker || job == .browsers
        let whole = result.left.isEmpty
        LuskoCleanerPage {
            LuskoCleanerTitle(words, s, tagged: false)
        } top: {
            EmptyView()
        } content: {
            LuskoCleanerScroll(spacing: 22) {
                LuskoCleanerDoneHead(bytes: result.bytes, title: title, line: line(permanent),
                                     symbol: whole ? "checkmark" : "exclamationmark.triangle", tone: whole ? .ok : .warn)
                LuskoCleanerLeftBehind(title: LuskoCleanerText.heading(text.old.notMoved), left: left)
                if !permanent {
                    LuskoCleanerFlow(spacing: 10, lineSpacing: 10) {
                        if let pass {
                            LuskoCleanerButton(s.undo, symbol: "arrow.uturn.backward") {
                                store.undo(pass.id)
                                nav.go(.undo, store: store)
                            }
                        }
                        LuskoCleanerButton(s.emptyToFree, symbol: "trash") { nav.go(.job(.trash), store: store) }
                    }
                    if job == .junk { LuskoCleanerFine(text.old.administratorNote) }
                }
                if let afterwards = words.afterwards, result.removed > 0 { LuskoCleanerNote(symbol: "info.circle", sentence: afterwards) }
                // Docker's space is its own, and what has no size frees nothing to draw.
                if job != .docker, !permanent || result.bytes > 0 {
                    LuskoCleanerGain(freed: permanent ? result.bytes : nil,
                                     trash: permanent ? 0 : nav.trash(after: result, store: store))
                }
                LuskoCleanerNextUp(job: job)
            }
        }
    }

    private func line(_ permanent: Bool) -> String {
        if result.removed == 0, !result.left.isEmpty { return "" }
        let done = !permanent ? text.fill(text.s.moved, words.count(result.removed)) : result.bytes > 0 || result.removed == 0 ? text.s.freeAgain : ""
        let stayed = result.left.isEmpty ? "" : text.count(\.stayed, result.left.count)
        return [done, stayed].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// In place of a size: what was erased where nothing has one (cookies, Firefox's history), or that everything stayed.
    private var title: String? {
        if result.removed == 0, !result.left.isEmpty { return text.count(\.stayed, result.left.count) }
        return result.bytes == 0 && result.removed > 0 ? text.fill(text.newer.erased, words.count(result.removed)) : nil
    }

    /// The Trash is a folder called ".Trash", which is nobody's name for it.
    private var left: [LuskoCleanerPassResult.Left] {
        job == .trash ? result.left.map { .init(title: words.name, reason: $0.reason) } : result.left
    }
}

struct LuskoCleanerDoneHead: View {
    let bytes: Int64
    /// In place of the size, where there is none.
    var title: String?
    let line: String
    var symbol = "checkmark"
    var tone = LuskoCleanerTone.ok
    @Environment(\.cleanerText) private var text

    var body: some View {
        HStack(spacing: 20) {
            LuskoCleanerSeal(symbol: symbol, tone: tone)
            VStack(alignment: .leading, spacing: 0) {
                if let title { LuskoCleanerHeadline(title) } else { LuskoCleanerBigSize(bytes: bytes) }
                if !line.isEmpty { LuskoCleanerPara(line, lead: true) }
            }
        }
        .accessibilityElement(children: .combine)
        .task {
            // The screen changed by itself, so VoiceOver hears how it ended, once the button's own words are out.
            try? await Task.sleep(for: .milliseconds(500))
            AccessibilityNotification.Announcement([title ?? text.size(bytes), line].filter { !$0.isEmpty }.joined(separator: ", ")).post()
        }
    }
}

/// What was left alone, and why.
struct LuskoCleanerLeftBehind: View {
    let title: String
    let left: [LuskoCleanerPassResult.Left]
    @Environment(\.cleanerText) private var text

    private struct Row: Identifiable { let id: Int; let left: LuskoCleanerPassResult.Left }

    var body: some View {
        if !left.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                LuskoCleanerSection(title: title, detail: text.number(left.count))
                LuskoCleanerRows(data: left.enumerated().map { Row(id: $0, left: $1) }) { row in
                    HStack(spacing: 13) {
                        LuskoCleanerIcon(name: "exclamationmark.triangle", size: 19).foregroundStyle(LuskoTheme.warn)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: row.left.title).font(.system(size: 14, weight: .medium))
                                .foregroundStyle(LuskoTheme.ink).lineLimit(1).truncationMode(.middle)
                            Text(verbatim: row.left.reason).font(.system(size: 12.5)).foregroundStyle(LuskoTheme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 9).frame(minHeight: 56)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// What it means for the disk: freed now, or free once the Trash is empty.
struct LuskoCleanerGain: View {
    /// What was erased, or nil when it went to the Trash.
    let freed: Int64?
    let trash: Int64
    @EnvironmentObject private var store: LuskoCleanerStore
    @Environment(\.cleanerText) private var text

    var body: some View {
        let part = freed ?? trash
        // A few megabytes change nothing in these numbers, so nothing is drawn.
        if let disk = store.disk, text.size(disk.free + part) != text.size(disk.free) {
            let s = text.s
            // Freed space is already counted as free; what is in the Trash is not.
            let before = freed == nil ? disk.free : max(0, disk.free - part)
            let used = max(0, disk.total - before - part)
            let title = freed == nil ? text.fill(s.freeOnceEmpty, text.size(disk.free + part)) : text.fill(s.freeAmount, text.size(disk.free))
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(verbatim: title).font(.system(size: 17, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                    Text(verbatim: freed == nil ? text.fill(s.freeNow, text.size(disk.free)) : text.fill(s.upFrom, text.size(before)))
                        .font(.system(size: 14)).foregroundStyle(LuskoTheme.ink2)
                }
                .monospacedDigit()
                LuskoCleanerMeter(parts: [
                    .init(id: s.inUse, bytes: used, fill: LuskoCleanerInk.used),
                    .init(id: freed == nil ? s.inTrash : s.justFreed, bytes: part,
                          fill: freed == nil ? LuskoTheme.seriesCoral : LuskoCleanerInk.okFill),
                    .init(id: freed == nil ? s.free : s.freeBefore, bytes: before, fill: LuskoTheme.sunk, hatched: true)
                ], label: title)
            }
            .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 16)
            .cleanerCard()
        }
    }
}

// MARK: - Undo

struct LuskoCleanerUndo: View {
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var nav: LuskoCleanerNav
    @Environment(\.cleanerText) private var text
    @Environment(\.cleanerGuests) private var guests

    var body: some View {
        let s = text.s
        LuskoCleanerPage {
            LuskoCleanerTitle(name: s.undo, symbol: "arrow.uturn.backward")
        } top: {
            if store.undoResult == nil {
                LuskoCleanerHeadline(store.passes.isEmpty ? s.undoNone : s.undoTitle)
                LuskoCleanerPara(store.passes.isEmpty ? s.undoNoneText : s.undoText)
            }
        } content: {
            LuskoCleanerScroll(spacing: 22) {
                if let result = store.undoResult { report(result) }
                if !store.passes.isEmpty { passes }
                if store.undoResult != nil || store.passes.isEmpty {
                    LuskoCleanerButton(s.backToOverview) { nav.go(.overview, store: store) }
                }
            }
        }
    }

    @ViewBuilder
    private func report(_ result: LuskoCleanupUndoResult) -> some View {
        let whole = result.kept.isEmpty
        LuskoCleanerDoneHead(bytes: result.restored.reduce(0) { $0 + $1.bytes },
                             line: text.count(\.backAgain, result.restored.count),
                             symbol: whole ? "arrow.uturn.backward" : "exclamationmark.triangle", tone: whole ? .ok : .warn)
        LuskoCleanerLeftBehind(title: LuskoCleanerText.heading(text.old.notRestored), left: result.kept.map {
            .init(title: ($0.entry.from as NSString).lastPathComponent, reason: Self.reason($0.reason, text))
        })
    }

    private var passes: some View {
        VStack(alignment: .leading, spacing: 8) {
            if store.undoResult != nil { LuskoCleanerSection(title: text.s.earlierCleanups) }
            LuskoCleanerRows(data: store.passes) { pass in
                let words = guests.words(pass.job, text, screenshotDays: 1)
                HStack(spacing: 13) {
                    LuskoCleanerIcon(name: words?.symbol ?? "trash", size: 20).foregroundStyle(LuskoTheme.muted)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: words?.name ?? pass.job.rawValue).font(.system(size: 14, weight: .medium))
                            .foregroundStyle(LuskoTheme.ink)
                        Text(verbatim: text.pair(text.nearDay(pass.date), text.time(pass.date))).font(.system(size: 12.5))
                            .foregroundStyle(LuskoTheme.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(verbatim: text.count(\.nItems, pass.count)).font(.system(size: 13)).foregroundStyle(LuskoTheme.ink2)
                    Text(verbatim: text.size(pass.bytes)).font(.system(size: 14, weight: .medium))
                        .foregroundStyle(LuskoTheme.ink).frame(minWidth: 74, alignment: .trailing)
                    LuskoCleanerButton(text.s.undo, size: .small) { store.undo(pass.id) }
                        .accessibilityLabel("\(text.s.undo), \(words?.name ?? ""), \(text.size(pass.bytes))")
                }
                .monospacedDigit()
                .padding(.horizontal, 14).padding(.vertical, 9).frame(minHeight: 60)
            }
        }
    }

    static func reason(_ reason: LuskoCleanupUndoReason, _ text: LuskoCleanerText) -> String {
        let old = text.old
        switch reason {
        case .occupied: return old.undoOccupied
        case let .folderGone(folder): return text.fill(old.undoFolderGoneFormat, LuskoCleanerFinder.short(folder))
        case .emptied: return old.undoEmptied
        case .replaced: return old.undoReplaced
        case .blocked: return old.undoBlocked
        case .failed: return old.undoFailed
        }
    }
}
