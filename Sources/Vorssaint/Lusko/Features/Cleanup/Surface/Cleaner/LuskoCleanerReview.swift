// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner's window, the last look before anything goes, the same for every job. It shows exactly what will be removed;
// only that is handed to the store. Going to the Trash is the ordinary style. Anything that cannot come back is red, says
// so, and never offers Return as a shortcut.

import SwiftUI

/// One line of a review: a file, or everything one removed app left.
struct LuskoCleanerReviewRow: Identifiable, Equatable {
    let id: String
    var title: String
    var detail: String
    var items: [LuskoCleanerItem]

    var bytes: Int64 { LuskoCleanerFacts.sum(items) }
    var ticked: Bool { items.allSatisfy(\.ticked) }

    /// Biggest first. Leftovers are one line per app, as on their screen.
    static func rows(_ job: LuskoCleanerJob, _ items: [LuskoCleanerItem], text: LuskoCleanerText) -> [LuskoCleanerReviewRow] {
        let rows: [LuskoCleanerReviewRow]
        if job == .leftovers {
            rows = LuskoCleanerFacts.groups(items).map { group in
                .init(id: group.id, title: group.items.first?.title ?? group.id,
                      detail: group.items.map(\.detail).joined(separator: ", "), items: group.items)
            }
        } else {
            rows = items.map { item in
                var detail = job == .junk ? item.path.map(LuskoCleanerFinder.short) ?? item.detail
                    : job == .browsers ? item.detail : LuskoCleanerFinder.folder(item)
                if job == .docker {
                    let image = LuskoCleanerImageName(item.title)
                    let age = item.date.map { text.fill(text.s.ageOld, text.longAge(days: LuskoCleanerFacts.days(since: $0))) }
                    return .init(id: item.id, title: image.name,
                                 detail: [image.number, age ?? ""].filter { !$0.isEmpty }.joined(separator: ", "), items: [item])
                }
                if job == .backups, let date = item.date { detail = text.fill(text.s.lastBackup, text.day(date)) }
                if job == .screenshots || job == .photos, let date = item.date {
                    detail = text.pair(detail, text.date(date, "MMMd"))
                }
                return .init(id: item.id, title: item.title, detail: detail, items: [item])
            }
        }
        return rows.sorted { $0.bytes > $1.bytes }
    }
}

struct LuskoCleanerReview: View {
    let job: LuskoCleanerJob
    let words: LuskoCleanerJobWords
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var nav: LuskoCleanerNav
    @Environment(\.cleanerText) private var text
    @Environment(\.cleanerGuests) private var guests

    var body: some View {
        let s = text.s
        let items = nav.reviewed(job, store: store)
        let going = items.filter(\.ticked)
        let bytes = LuskoCleanerFacts.sum(going)
        let permanent = items.contains(where: \.permanent)
        LuskoCleanerPage {
            if job == .trash {
                LuskoCleanerTitle(words, s)
            } else {
                LuskoCleanerBack(name: words.name) { nav.back(job) }
            }
        } top: {
            if permanent {
                LuskoCleanerHeadline(text.fill(s.eraseQuestion, amount(going, bytes)))
                LuskoCleanerPara(words.erase ?? s.eraseText)
            } else {
                LuskoCleanerBigSize(bytes: bytes).padding(.top, 4)
                LuskoCleanerPara(question(going), lead: true)
            }
        } content: {
            LuskoCleanerScroll {
                if job == .trash {
                    LuskoCleanerTrashWarnings()
                } else {
                    LuskoCleanerTwo {
                        rows(items)
                    } side: {
                        notes(going, permanent: permanent)
                    }
                }
            }
        } bar: {
            Text(verbatim: job == .trash ? "" : s.untickKeep).font(.system(size: 14)).foregroundStyle(LuskoTheme.ink2)
                .frame(maxWidth: .infinity, alignment: .leading)
            LuskoCleanerButton(permanent ? s.keepEverything : s.back) { nav.back(job) }
                .keyboardShortcut(.cancelAction)
            LuskoCleanerButton(permanent ? text.fill(s.eraseButton, amount(going, bytes)) : text.old.confirmButton,
                               kind: permanent ? .danger : .primary) { nav.clean(job, store: store) }
                .disabled(going.isEmpty)
        }
    }

    /// The Trash goes by its size. Images and browser data go by how many: their size is not the point, or not known.
    private func amount(_ going: [LuskoCleanerItem], _ bytes: Int64) -> String {
        job == .trash ? text.size(bytes) : words.count(going.count)
    }

    private func question(_ going: [LuskoCleanerItem]) -> String {
        job == .leftovers ? text.count(\.moveLeftovers, LuskoCleanerFacts.groups(going).count)
            : text.fill(text.s.moveQuestion, words.count(going.count))
    }

    private func rows(_ items: [LuskoCleanerItem]) -> some View {
        LuskoCleanerRows(data: LuskoCleanerReviewRow.rows(job, items, text: text)) { row in
            LuskoCleanerRow(title: row.title, detail: row.detail, bytes: row.bytes, on: row.ticked,
                            canTick: row.items.allSatisfy { $0.canTick || $0.ticked }, faded: !row.ticked,
                            marks: row.items.first?.marks.subtracting([.suggestedKeep]) ?? [],
                            tick: { store.setTicked($0, ids: Set(row.items.map(\.id)), in: job) }) {
                lead(row)
            } extra: {
                EmptyView()
            }
        }
    }

    @ViewBuilder
    private func lead(_ row: LuskoCleanerReviewRow) -> some View {
        switch job {
        case .photos, .screenshots:
            LuskoCleanerPicture(path: row.items.first?.path).frame(width: 58, height: 43)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        case .large, .duplicates, .installers: LuskoCleanerExtension(name: row.title)
        default: EmptyView()
        }
    }

    @ViewBuilder
    private func notes(_ going: [LuskoCleanerItem], permanent: Bool) -> some View {
        let s = text.s
        let synced = going.filter { $0.marks.contains(.synced) }.count
        if synced > 0 { LuskoCleanerNote(symbol: "cloud", sentence: text.count(\.syncedNote, synced), tone: .warn) }
        if permanent {
            LuskoCleanerNote(symbol: "checkmark.shield", sentence: "**\(s.leaves)**\n\(words.leaves)")
        } else {
            switch job {
            case .backups: LuskoCleanerNote(symbol: "exclamationmark.triangle", sentence: s.backupNote, tone: .warn)
            case .leftovers: LuskoCleanerNote(symbol: "exclamationmark.triangle", sentence: s.leftoverNote, tone: .warn)
            case .duplicates: LuskoCleanerNote(symbol: "checkmark.shield", sentence: s.copyStays)
            case .photos: LuskoCleanerNote(symbol: "checkmark.shield", sentence: s.photoStays)
            default: EmptyView()
            }
            LuskoCleanerNote(symbol: "arrow.uturn.backward", sentence: s.undoNote)
            LuskoCleanerNote(symbol: "trash", sentence: text.old.spaceNote)
        }
        // Last: a note that waits unseen until a browser opens must not push the others down.
        if let note = guests.jobs(job, text)?.note { note(going) }
    }
}

/// What emptying the Trash takes with it: Undo for every cleanup still in it.
private struct LuskoCleanerTrashWarnings: View {
    @EnvironmentObject private var store: LuskoCleanerStore
    @Environment(\.cleanerText) private var text

    var body: some View {
        let s = text.s
        VStack(spacing: 14) {
            if !store.passes.isEmpty {
                let bytes = store.passes.reduce(Int64(0)) { $0 + $1.bytes }
                let items = text.count(\.nItems, store.passes.reduce(0) { $0 + $1.count })
                LuskoCleanerNote(symbol: "arrow.uturn.backward",
                                 sentence: "**\(text.count(\.undoStops, store.passes.count))** "
                                     + text.fill(s.undoStopsText, items, text.size(bytes)), tone: .bad)
            }
            LuskoCleanerNote(symbol: "folder", sentence: s.notSure) {
                LuskoCleanerButton(s.openInFinder, size: .small) { LuskoCleanerFinder.openTrash() }
            }
        }
    }
}

/// The way back, where the screen's name was.
struct LuskoCleanerBack: View {
    let name: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold))
                Text(verbatim: name).font(.system(size: 16, weight: .semibold))
            }
            .foregroundStyle(LuskoTheme.accentInk).frame(minHeight: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cleanerFocusRing(RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

/// Rows with notes beside them, or above them where the window is narrow.
struct LuskoCleanerTwo<Main: View, Side: View>: View {
    /// False where the side is settings rather than something to read first.
    var sideFirst = true
    @ViewBuilder let main: () -> Main
    @ViewBuilder let side: () -> Side
    @Environment(\.cleanerNarrow) private var narrow

    var body: some View {
        if narrow {
            VStack(alignment: .leading, spacing: 14) {
                if sideFirst { side() }
                main()
                if !sideFirst { side() }
            }
        } else {
            HStack(alignment: .top, spacing: 16) {
                main().frame(maxWidth: .infinity)
                VStack(spacing: 14) { side() }.frame(width: 300)
            }
        }
    }
}
