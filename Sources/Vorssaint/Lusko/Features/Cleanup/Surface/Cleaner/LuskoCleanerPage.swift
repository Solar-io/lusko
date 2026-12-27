// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner's window, the frame of one screen: its name, its number or its sentence, what can be done with the whole of
// it, the content, and the bar at the bottom where the one main button sits. Also the seam for screens built elsewhere.

import AppKit
import SwiftUI

// MARK: - Screens from elsewhere

/// A job whose list is drawn elsewhere. Scanning, review and result are the shared ones.
struct LuskoCleanerGuest {
    var words: LuskoCleanerJobWords
    /// The results: a whole screen, normally a `LuskoCleanerPage` with a `LuskoCleanerPickBar`.
    var list: @MainActor () -> AnyView
    /// Beside the rows of a review, first: something to do before these can go.
    var note: (@MainActor ([LuskoCleanerItem]) -> AnyView)?
}

/// The screens other parts of the app bring. A sidebar item whose screen is missing is not shown.
struct LuskoCleanerGuests {
    var jobs: @MainActor (LuskoCleanerJob, LuskoCleanerText) -> LuskoCleanerGuest? = { _, _ in nil }
    var uninstall: (@MainActor (URL?) -> AnyView)?
    var startup: (@MainActor () -> AnyView)?
    var diskUsage: (@MainActor () -> AnyView)?
}

private struct LuskoCleanerGuestsKey: EnvironmentKey {
    static let defaultValue = LuskoCleanerGuests()
}

extension EnvironmentValues {
    var cleanerGuests: LuskoCleanerGuests {
        get { self[LuskoCleanerGuestsKey.self] }
        set { self[LuskoCleanerGuestsKey.self] = newValue }
    }
}

extension LuskoCleanerGuests {
    @MainActor
    func words(_ job: LuskoCleanerJob, _ text: LuskoCleanerText, screenshotDays: Int) -> LuskoCleanerJobWords? {
        .of(job, text, screenshotDays: screenshotDays) ?? jobs(job, text)?.words
    }

    /// The jobs that have a screen, in the contract's order.
    @MainActor
    func shown(_ text: LuskoCleanerText) -> [LuskoCleanerJob] {
        LuskoCleanerJob.allCases.filter { words($0, text, screenshotDays: 1) != nil }
    }
}

// MARK: - The frame

struct LuskoCleanerTitle: View {
    let name: String
    let symbol: String
    var tag: (title: String, tone: LuskoCleanerTone)?

    var body: some View {
        HStack(spacing: 10) {
            LuskoCleanerIcon(name: symbol, size: 19)
            Text(verbatim: name).font(.system(size: 16, weight: .semibold)).cleanerHeading()
            if let tag { LuskoCleanerTag(title: tag.title, tone: tag.tone) }
        }
        .foregroundStyle(LuskoTheme.ink)
        .frame(minHeight: 26)
    }
}

extension LuskoCleanerTitle {
    init(_ words: LuskoCleanerJobWords, _ s: LuskoCleanerStrings, tagged: Bool = true) {
        name = words.name
        symbol = words.symbol
        switch words.risk {
        case .safe: tag = (s.tagSafe, .ok)
        case .look: tag = (s.tagLook, .warn)
        case .permanent: tag = (s.tagPermanent, .bad)
        }
        if !tagged { tag = nil }
    }
}

/// Title, content and an optional bottom bar. `Top` is what stands under the name: a number, a sentence or both.
struct LuskoCleanerPage<Name: View, Top: View, Tools: View, Content: View, Bar: View>: View {
    @ViewBuilder let name: () -> Name
    @ViewBuilder let top: () -> Top
    @ViewBuilder let tools: () -> Tools
    @ViewBuilder let content: () -> Content
    @ViewBuilder let bar: () -> Bar
    @Environment(\.cleanerNarrow) private var narrow

    init(@ViewBuilder name: @escaping () -> Name, @ViewBuilder top: @escaping () -> Top,
         @ViewBuilder tools: @escaping () -> Tools = { EmptyView() }, @ViewBuilder content: @escaping () -> Content,
         @ViewBuilder bar: @escaping () -> Bar = { EmptyView() }) {
        self.name = name
        self.top = top
        self.tools = tools
        self.content = content
        self.bar = bar
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                // The options button floats over this corner.
                name().padding(.trailing, 44)
                HStack(alignment: .bottom, spacing: 24) {
                    VStack(alignment: .leading, spacing: 0) { top() }.frame(maxWidth: .infinity, alignment: .leading)
                    tools()
                }
            }
            .padding(.horizontal, narrow ? 22 : 32).padding(.top, 24).padding(.bottom, 18)
            content().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).focusSection()
            if Bar.self != EmptyView.self {
                HStack(spacing: 12) { bar() }
                    .padding(.horizontal, narrow ? 22 : 32).padding(.vertical, 13)
                    .frame(maxWidth: .infinity)
                    .background(LuskoTheme.window)
                    .overlay(alignment: .top) { Rectangle().fill(LuskoTheme.hairline).frame(height: 1) }
                    .focusSection()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// The scrolling middle of a screen.
struct LuskoCleanerScroll<Content: View>: View {
    var spacing: CGFloat = 16
    @ViewBuilder let content: () -> Content
    @Environment(\.cleanerNarrow) private var narrow

    var body: some View {
        LuskoCleanerScrolling {
            LazyVStack(alignment: .leading, spacing: spacing) { content() }
                .padding(.horizontal, narrow ? 22 : 32).padding(.top, 2).padding(.bottom, 24)
        }
    }
}

/// The sentence at the top of a screen.
struct LuskoCleanerHeadline: View {
    let line: String
    init(_ line: String) { self.line = line }

    var body: some View {
        Text(verbatim: line).font(.system(size: 26, weight: .semibold)).tracking(-0.45)
            .foregroundStyle(LuskoTheme.ink).fixedSize(horizontal: false, vertical: true)
            .padding(.top, 6).cleanerHeading()
    }
}

struct LuskoCleanerPara: View {
    let line: String
    var lead = false
    init(_ line: String, lead: Bool = false) { self.line = line; self.lead = lead }

    var body: some View {
        LuskoCleanerSentence(line).font(.system(size: lead ? 17 : 15)).lineSpacing(3)
            .foregroundStyle(lead ? LuskoTheme.ink : LuskoTheme.ink2)
            .frame(maxWidth: 520, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            .padding(.top, 5)
    }
}

/// The big number of a job and the sentence that finishes it.
struct LuskoCleanerTotal: View {
    let bytes: Int64
    let line: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            LuskoCleanerBigSize(bytes: bytes).padding(.top, 4)
            LuskoCleanerPara(line)
        }
    }
}

// MARK: - The bottom bar of a list

/// How much is ticked, and the way to the review.
struct LuskoCleanerPickBar: View {
    let job: LuskoCleanerJob
    /// "12 items".
    let count: String?
    let bytes: Int64
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var nav: LuskoCleanerNav
    @Environment(\.cleanerText) private var text

    /// `count` is what is ticked, in the job's own noun; nil when nothing is.
    init(_ job: LuskoCleanerJob, count: String?, bytes: Int64) {
        self.job = job
        self.count = count
        self.bytes = bytes
    }

    var body: some View {
        LuskoCleanerSentence(count.map { text.ticked($0, bytes) } ?? text.s.nothingTicked)
            .font(.system(size: 14)).foregroundStyle(LuskoTheme.ink2).monospacedDigit()
            .frame(maxWidth: .infinity, alignment: .leading)
        LuskoCleanerButton(count == nil || bytes == 0 ? text.s.review : text.fill(text.s.reviewSize, text.size(bytes)), kind: .primary) {
            nav.review(job, store: store)
        }
        .disabled(count == nil)
    }
}

/// What the scan or the rules left out of a list.
struct LuskoCleanerListNotes: View {
    let job: LuskoCleanerJob
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var nav: LuskoCleanerNav
    @Environment(\.cleanerText) private var text

    var body: some View {
        let state = store.jobs[job]
        if let state, state.skippedByRules > 0 || !state.notes.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(state.notes, id: \.self) { LuskoCleanerFine($0) }
                if state.skippedByRules > 0 {
                    HStack(spacing: 8) {
                        LuskoCleanerFine(text.count(\.hiddenByRules, state.skippedByRules))
                        LuskoCleanerLink(text.s.seeRules, size: 13) { nav.go(.options, store: store) }
                    }
                }
            }
            .padding(.horizontal, 2)
        }
    }
}

// MARK: - Rows

/// The one row every list uses. The whole row ticks.
struct LuskoCleanerRow<Lead: View, Extra: View>: View {
    let title: String
    let detail: String
    let bytes: Int64
    let on: Bool
    var canTick = true
    /// Kept on the screen after being unticked in a review.
    var faded = false
    var marks: Set<LuskoCleanerItem.Mark> = []
    var path: String?
    /// Said after the rest, where `extra` shows more than a button.
    var spoken = ""
    let tick: (Bool) -> Void
    @ViewBuilder let lead: () -> Lead
    @ViewBuilder let extra: () -> Extra
    @Environment(\.cleanerText) private var text
    @State private var hovered = false

    /// Nothing where macOS gives no size: a browser's cookies, Firefox's history.
    private var size: String { bytes > 0 ? text.size(bytes) : "" }

    var body: some View {
        HStack(spacing: 13) {
            LuskoCleanerCheckbox(on: on, label: [title, size, detail, spoken].filter { !$0.isEmpty }.joined(separator: ", "),
                                 toggle: tick).disabled(!canTick)
            Group {
                lead()
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: title).font(.system(size: 14, weight: .medium)).foregroundStyle(LuskoTheme.ink)
                        .lineLimit(1).truncationMode(.middle)
                    if !detail.isEmpty {
                        Text(verbatim: detail).font(.system(size: 12.5)).foregroundStyle(LuskoTheme.muted)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(path ?? detail)
                .accessibilityHidden(true)
            }
            .opacity(faded ? 0.72 : 1)
            LuskoCleanerMarks(marks: marks)
            extra()
            if let path {
                LuskoCleanerRound(symbol: "folder", label: text.s.showInFinder) { LuskoCleanerFinder.show(path) }
            }
            Text(verbatim: size).font(.system(size: 14, weight: .medium)).monospacedDigit()
                .foregroundStyle(LuskoTheme.ink).frame(minWidth: 70, alignment: .trailing).fixedSize()
                .opacity(faded ? 0.72 : 1).accessibilityHidden(true)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .frame(minHeight: 56)
        .background(hovered && canTick ? LuskoTheme.well.opacity(0.45) : .clear)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onTapGesture { if canTick { tick(!on) } }
    }
}

struct LuskoCleanerMarks: View {
    let marks: Set<LuskoCleanerItem.Mark>
    /// The suggested copy is said in the group's own way.
    var kept = false
    @Environment(\.cleanerText) private var text

    var body: some View {
        let s = text.s
        if kept, marks.contains(.suggestedKeep) { LuskoCleanerTag(title: text.old.suggestedMark, tone: .ok) }
        if marks.contains(.synced) { LuskoCleanerTag(title: s.tagSynced, tone: .muted, help: text.old.syncedMark) }
        if marks.contains(.recentlyUsed) { LuskoCleanerTag(title: s.tagUsed, tone: .warn) }
        if marks.contains(.builtHere) { LuskoCleanerTag(title: s.tagBuilt, tone: .warn) }
        if marks.contains(.needsAdministrator) { LuskoCleanerTag(title: s.tagLocked, tone: .muted) }
    }
}

/// Rows on one card, with a line between them.
struct LuskoCleanerRows<Data: RandomAccessCollection, Row: View>: View where Data.Element: Identifiable {
    let data: Data
    @ViewBuilder let row: (Data.Element) -> Row

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(data) { element in
                row(element)
                    .overlay(alignment: .top) {
                        if element.id != data.first?.id { Rectangle().fill(LuskoTheme.hairline).frame(height: 1) }
                    }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: LuskoTheme.cardRadius, style: .continuous))
        .cleanerCard()
    }
}

enum LuskoCleanerFinder {
    static func show(_ path: String) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
    static func openTrash() { NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory() + "/.Trash")) }

    /// With the home folder as "~".
    static func short(_ path: String) -> String { (path as NSString).abbreviatingWithTildeInPath }
    /// The folder something is in.
    static func folder(_ item: LuskoCleanerItem) -> String {
        item.path.map { short(($0 as NSString).deletingLastPathComponent) } ?? item.detail
    }
}
