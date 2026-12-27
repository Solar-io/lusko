// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Downloader window (Lusko app windows, docs/design/apps, "Downloader", option A: transfer list). APP-ONLY,
// PRESENTATIONAL: it takes a `LuskoDLPage` (decided by the pure `LuskoDLSurface`), the saved settings and the same
// bag of closures as the panel and the Settings page, and starts nothing.
//
// A tall, narrow window to keep beside your work. The paste bar is always at the top; a link you just copied is
// offered under it, never taken without a click. Below, the downloads in four groups: Downloading (a card each, with
// how much, how fast and how long), Waiting, Needs you (the reason in plain words and Try again) and Done. The total
// speed sits in the title bar; where files go sits in the footer.
//
// THE CLIPBOARD. The window looks at the pasteboard only while it is the key window, once a second, and reads the
// text only when the pasteboard's change count has moved (and, on macOS 15.4 and later, only when the person has not
// set Lusko to ask or deny). What it reads is shown, not acted on: nothing downloads until Download it is clicked.
// The opt-in background watcher (Settings → Clipboard) is separate and unchanged.

import AppKit
import SwiftUI

struct LuskoDLWindowView: View {
    let page: LuskoDLPage
    let settings: LuskoDLSettings
    var actions = LuskoDLActions()

    @State private var text: String
    @State private var message: String?
    @State private var offer: String?
    @State private var seenChangeCount: Int?
    @State private var dismissedChangeCount: Int?
    private let watchesClipboard: Bool

    @Environment(\.controlActiveState) private var activeState

    /// `seed` pre-fills the field and its message and `offerSeed` stands in for a just-copied link; only the
    /// fixture renderer passes them, and it turns the clipboard watch off.
    init(page: LuskoDLPage, settings: LuskoDLSettings, actions: LuskoDLActions = LuskoDLActions(),
         seed: (text: String, message: String?)? = nil, offerSeed: String? = nil, watchesClipboard: Bool = true) {
        self.page = page
        self.settings = settings
        self.actions = actions
        self.watchesClipboard = watchesClipboard
        _text = State(initialValue: seed?.text ?? "")
        _message = State(initialValue: seed?.message)
        _offer = State(initialValue: offerSeed)
    }

    private var ready: Bool { page.availability == .ready }

    var body: some View {
        VStack(spacing: 0) {
            LuskoDLWindowTitleBar(totalSpeed: page.totalSpeed)
            if ready {
                VStack(alignment: .leading, spacing: 10) {
                    LuskoDLPasteBar(text: $text, message: $message, settings: settings, canAdd: page.canAdd,
                                    actions: actions, submit: submit)
                    if let offer { offerCard(offer) }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 6)
                if page.rows.isEmpty {
                    emptyView
                } else {
                    list
                }
                if page.finishedCount > 0 { clearPastButton }
                LuskoDLWindowFooter(settings: settings, actions: actions)
            } else {
                engineMissing
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(LuskoTheme.window)
        .ignoresSafeArea(.container, edges: .top)
        .task(id: watchesClipboard && activeState == .key) {
            guard watchesClipboard, activeState == .key else { return }
            while !Task.isCancelled {
                lookAtClipboard()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onChange(of: page.links) { _, _ in
            // A link that just went into the list is no longer worth offering.
            if let current = offer, page.links.contains(current) { offer = nil }
        }
        .accessibilityIdentifier("downloader.window.content")
    }

    // MARK: Adding

    private func submit() {
        if let local = LuskoDLSurface.addMessage(for: text, submitted: true) {
            message = local
            return
        }
        if let rejection = actions.add(text) {
            message = rejection.message
            return
        }
        message = nil
        text = ""
    }

    private func lookAtClipboard() {
        let board = NSPasteboard.general
        let count = board.changeCount
        guard count != seenChangeCount else { return }
        seenChangeCount = count
        guard LuskoDLClipboardPeek.mayRead(board) else { offer = nil; return }
        offer = LuskoDLSurface.clipboardOffer(text: board.string(forType: .string), changeCount: count,
                                              dismissedChangeCount: dismissedChangeCount, links: page.links,
                                              fieldText: text)
    }

    private func offerCard(_ link: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.on.clipboard")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(LuskoTheme.muted)
                .accessibilityHidden(true)
            (Text("You copied a link: ").foregroundColor(LuskoTheme.ink2)
             + Text(LuskoDLSurface.displayURL(link)).fontWeight(.semibold).foregroundColor(LuskoTheme.ink))
                .font(.system(size: 12))
                .lineLimit(1)
                .truncationMode(.middle)
                .help(link)
            Spacer(minLength: 6)
            Button("Download it") {
                offer = nil
                if let rejection = actions.add(link) { message = rejection.message }
            }
            .buttonStyle(LuskoDLPillButtonStyle())
            .disabled(!page.canAdd)
            Button {
                dismissedChangeCount = seenChangeCount
                offer = nil
            } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
                    .frame(width: 20, height: 20).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(LuskoTheme.muted)
            .help("Not this one")
            .accessibilityLabel("Dismiss the copied link")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(LuskoTheme.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("downloader.window.offer")
    }

    // MARK: The list

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                ForEach(page.groups) { group in
                    section(group)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 18)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    @ViewBuilder private func section(_ group: LuskoDLGroup) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(group.kind.title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("\(group.rows.count)").font(.system(size: 12)).foregroundStyle(LuskoTheme.muted).monospacedDigit()
                Spacer(minLength: 6)
                trailingLink(group)
            }
            switch group.kind {
            case .downloading:
                VStack(spacing: 8) {
                    ForEach(group.rows) { row in
                        LuskoDLActiveCard(row: row, perform: { actions.perform($0, row.id) })
                    }
                }
            case .needsYou:
                VStack(spacing: 6) {
                    ForEach(group.rows) { row in
                        LuskoDLNeedsYouRow(row: row, perform: { actions.perform($0, row.id) })
                    }
                }
            case .waiting, .done:
                VStack(spacing: 0) {
                    ForEach(Array(group.rows.enumerated()), id: \.element.id) { index, row in
                        if index > 0 { Rectangle().fill(LuskoTheme.hairline).frame(height: 1) }
                        LuskoDLListRow(row: row, perform: { actions.perform($0, row.id) })
                    }
                }
                .luskoCardBackground(radius: 12)
            }
        }
    }

    @ViewBuilder private func trailingLink(_ group: LuskoDLGroup) -> some View {
        switch group.kind {
        case .downloading:
            let pausable = group.rows.filter { $0.actions.contains(.pause) }
            if pausable.count >= 2 {
                Button("Pause all") { for row in pausable { actions.perform(.pause, row.id) } }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(LuskoTheme.accentInk)
            }
        case .waiting, .needsYou, .done:
            EmptyView()
        }
    }

    /// Pinned under the list, so it is in reach however long "Needs you" and "Done" have grown. It only edits the
    /// list: queued, running and paused downloads stay, and no file is touched.
    private var clearPastButton: some View {
        Button(action: actions.clearFinished) {
            Label(LuskoDLStrings.clearPast, systemImage: "trash")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(LuskoTheme.ink)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .luskoCardBackground(radius: 10)
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(LuskoDLStrings.clearPastHelp)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .accessibilityIdentifier("downloader.window.clearPast")
    }

    private var emptyView: some View {
        VStack(spacing: 10) {
            Spacer(minLength: 0)
            Image(systemName: "arrow.down.circle")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(LuskoTheme.muted)
                .frame(width: 56, height: 56)
                .background(Circle().fill(LuskoTheme.well))
                .accessibilityHidden(true)
            Text(page.emptyMessage ?? LuskoDLStrings.emptyQueue)
                .font(.system(size: 13)).foregroundStyle(LuskoTheme.ink2)
                .multilineTextAlignment(.center)
            Spacer(minLength: 0)
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var engineMissing: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(LuskoTheme.warn)
                    .frame(width: 34, height: 34)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(LuskoTheme.well))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(LuskoDLStrings.engineMissingTitle)
                        .font(.system(size: 13.5, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                    Text(LuskoDLStrings.engineMissingDetail)
                        .font(.system(size: 12)).foregroundStyle(LuskoTheme.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .luskoCardBackground(radius: 12)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .padding(.top, 4)
        .padding(.bottom, 18)
        .accessibilityIdentifier("downloader.window.unavailable")
    }
}

/// Whether the window may read the pasteboard's text without asking. On macOS 15.4 and later a person can set an
/// app to ask or to be refused; the window then offers nothing rather than raise an alert. The Paste button, which
/// the person clicks, still works.
enum LuskoDLClipboardPeek {
    static func mayRead(_ board: NSPasteboard) -> Bool {
        if #available(macOS 15.4, *) {
            switch board.accessBehavior {
            case .ask, .alwaysDeny: return false
            default: return true
            }
        }
        return true
    }
}

// MARK: - Title bar

/// Beside the traffic lights and left of the window's gear: the app's tile and name, then the total speed.
struct LuskoDLWindowTitleBar: View {
    let totalSpeed: String?

    var body: some View {
        HStack(spacing: 8) {
            LuskoAppTile(symbolName: "arrow.down.circle")
            Text(LuskoDLStrings.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if let totalSpeed {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.down").font(.system(size: 10, weight: .bold))
                        .foregroundStyle(LuskoTheme.accentInk)
                    Text(totalSpeed).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                        .monospacedDigit()
                }
                .padding(.horizontal, 9)
                .frame(height: 22)
                .background(Capsule(style: .continuous).fill(LuskoTheme.well))
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Downloading at \(totalSpeed) in all")
            }
        }
        .padding(.leading, 82)
        .padding(.trailing, 44)
        .frame(height: 28)
        .padding(.bottom, 10)
    }
}

// MARK: - Paste bar

/// The link field, Paste, the format, the output options and Download, in one card.
struct LuskoDLPasteBar: View {
    @Binding var text: String
    @Binding var message: String?
    let settings: LuskoDLSettings
    let canAdd: Bool
    let actions: LuskoDLActions
    let submit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "link").font(.system(size: 12, weight: .medium)).foregroundStyle(LuskoTheme.muted)
                    .accessibilityHidden(true)
                TextField(LuskoDLStrings.addPlaceholder, text: $text, prompt: Text(LuskoDLStrings.addPlaceholder))
                    .labelsHidden()
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(LuskoTheme.ink)
                    .onSubmit(submit)
                    .onChange(of: text) { _, new in
                        // Clear a shown error as soon as the text becomes a usable link, never nag mid-typing.
                        if message != nil { message = LuskoDLSurface.addMessage(for: new, submitted: false) }
                    }
                    .accessibilityLabel(LuskoDLStrings.addPlaceholder)
                    .accessibilityIdentifier("downloader.window.field")
                    .frame(minWidth: 150)
                    .layoutPriority(1)
                Button {
                    if let pasted = NSPasteboard.general.string(forType: .string) {
                        text = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
                        message = LuskoDLSurface.addMessage(for: text, submitted: false)
                    }
                } label: {
                    Image(systemName: "doc.on.clipboard").font(.system(size: 12))
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(LuskoTheme.ink2)
                .help(LuskoDLStrings.pasteButton)
                .accessibilityLabel(LuskoDLStrings.pasteButton)
                Menu {
                    LuskoDLFormatItems(settings: settings, actions: actions)
                } label: {
                    HStack(spacing: 5) {
                        // "Best available" in a roomy window, "Best" when the field needs the width.
                        ViewThatFits(in: .horizontal) {
                            Text(settings.format.title).fixedSize()
                            Text(settings.format.shortTitle).fixedSize()
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 8.5, weight: .semibold))
                    }
                    .foregroundStyle(LuskoTheme.ink)
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(Capsule(style: .continuous).fill(LuskoTheme.well))
                    .contentShape(Capsule(style: .continuous))
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize(horizontal: false, vertical: true)
                .help(LuskoDLStrings.formatLabel + ": " + settings.format.title)
                .accessibilityLabel(LuskoDLStrings.formatLabel + ", " + settings.format.title)
                Menu {
                    LuskoDLOptionItems(settings: settings, actions: actions)
                } label: {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 11.5))
                        .foregroundStyle(LuskoTheme.ink2)
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(LuskoDLOptionStrings.optionsMenu)
                .accessibilityLabel(LuskoDLOptionStrings.optionsMenu)
                Button(LuskoDLStrings.addButton, action: submit)
                    .buttonStyle(LuskoDLPillButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("downloader.window.add")
            }
            .padding(.leading, 12)
            .padding(.trailing, 7)
            .padding(.vertical, 7)
            .luskoCardBackground(radius: 12)
            if let message {
                Label(message, systemImage: "exclamationmark.circle")
                    .font(.system(size: 11.5))
                    .foregroundStyle(LuskoTheme.bad)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .accessibilityElement(children: .combine)
            }
        }
        .disabled(!canAdd)
    }
}

/// A small capsule button: amber for Download, a quiet outline for the rest.
struct LuskoDLPillButtonStyle: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(!isEnabled ? LuskoTheme.muted
                             : (prominent ? LuskoTheme.onAccent(for: colorScheme) : LuskoTheme.ink))
            .padding(.horizontal, 12)
            .frame(height: 26)
            .background(Capsule(style: .continuous)
                .fill(prominent ? (isEnabled ? LuskoTheme.accent(for: colorScheme) : LuskoTheme.well) : LuskoTheme.surface))
            .overlay(Capsule(style: .continuous)
                .strokeBorder(prominent ? Color.clear : LuskoTheme.line, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.85 : 1)
            .contentShape(Capsule(style: .continuous))
            .fixedSize()
    }
}

// MARK: - Rows

/// The picture for a download: its thumbnail when one is on disk, otherwise a film or note glyph on the well.
struct LuskoDLThumb: View {
    let row: LuskoDLRow
    var width: CGFloat = 96

    var body: some View {
        let height = (width * 9 / 16).rounded()
        Group {
            if let file = row.thumbnailFile, let image = NSImage(contentsOfFile: file) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                LuskoTheme.well.overlay(
                    Image(systemName: row.isAudio ? "music.note" : "film")
                        .font(.system(size: height * 0.36, weight: .light))
                        .foregroundStyle(LuskoTheme.muted))
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// A small icon button for a row's action, with its spoken name.
struct LuskoDLWindowActionButton: View {
    let action: LuskoDLRowAction
    let rowTitle: String
    let perform: () -> Void

    var body: some View {
        Button(action: perform) {
            Image(systemName: action.symbolName)
                .font(.system(size: 10.5, weight: .semibold))
                .frame(width: 24, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(LuskoTheme.ink2)
        .help(action.title)
        .accessibilityLabel(action.title + ", " + rowTitle)
    }
}

/// One download that is moving: the picture, the title and where it is from, a bar, and either how much / how
/// fast / how long, or which step it is on.
struct LuskoDLActiveCard: View {
    let row: LuskoDLRow
    let perform: (LuskoDLRowAction) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            LuskoDLThumb(row: row)
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title)
                        .font(.system(size: 13, weight: row.titleIsURL ? .regular : .semibold))
                        .foregroundStyle(LuskoTheme.ink)
                        .lineLimit(row.titleIsURL ? 1 : 2)
                        .truncationMode(row.titleIsURL ? .middle : .tail)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(row.title)
                    if !row.source.isEmpty {
                        Text(row.source).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted).lineLimit(1)
                    }
                }
                LuskoDLBar(fraction: barFraction)
                    .padding(.top, 2)
                footer
            }
            VStack(spacing: 2) {
                ForEach(row.actions, id: \.self) { action in
                    LuskoDLWindowActionButton(action: action, rowTitle: row.title) { perform(action) }
                }
            }
        }
        .padding(12)
        .luskoCardBackground(radius: 12)
        .accessibilityElement(children: .contain)
    }

    /// The real fraction while bytes move; on a step (reading the page, merging) the bar marks the step reached.
    private var barFraction: Double {
        if let fraction = row.fraction { return fraction }
        if let index = row.stepIndex, row.steps.count > 1 { return Double(index) / Double(row.steps.count - 1) }
        return 0
    }

    @ViewBuilder private var footer: some View {
        if let index = row.stepIndex, !row.steps.isEmpty {
            LuskoDLStepLine(steps: row.steps, index: index)
        } else if row.amountLine != nil || row.rateLine != nil {
            // Side by side when they fit; in a narrow window the rate drops under the amount instead of truncating.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    amount
                    Spacer(minLength: 4)
                    rate
                }
                VStack(alignment: .leading, spacing: 2) {
                    amount
                    rate
                }
            }
        } else if let detail = row.detail {
            Text(detail).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted).lineLimit(1)
        }
    }

    @ViewBuilder private var amount: some View {
        if let amount = row.amountLine {
            Text(amount).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted).monospacedDigit()
                .lineLimit(1).fixedSize()
        }
    }

    @ViewBuilder private var rate: some View {
        if let rate = row.rateLine {
            Text(rate).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                .monospacedDigit().lineLimit(1).fixedSize()
        }
    }
}

/// The thin amber bar on the well.
struct LuskoDLBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { geo in
            Capsule(style: .continuous).fill(LuskoTheme.well)
                .overlay(alignment: .leading) {
                    Capsule(style: .continuous).fill(LuskoTheme.accent)
                        .frame(width: fraction > 0 ? max(6, geo.size.width * min(1, fraction)) : 0)
                        .animation(.easeOut(duration: 0.3), value: fraction)
                }
        }
        .frame(height: 5)
        .accessibilityHidden(true)
    }
}

/// "Reading the page — Downloading — Extracting the audio — Done", the current step in ink.
struct LuskoDLStepLine: View {
    let steps: [String]
    let index: Int

    var body: some View {
        ViewThatFits(in: .horizontal) {
            line(all: true)
            line(all: false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(steps.indices.contains(index) ? steps[index] : "")
    }

    /// All the steps, or (when the card is narrow) only the current one and what comes after it.
    private func line(all: Bool) -> some View {
        HStack(spacing: 6) {
            ForEach(Array(steps.enumerated()).filter { all || $0.offset >= index }, id: \.offset) { offset, step in
                if offset > (all ? 0 : index) {
                    Rectangle().fill(LuskoTheme.line).frame(width: 10, height: 1)
                }
                Text(step)
                    .font(.system(size: 11.5, weight: offset == index ? .semibold : .regular))
                    .foregroundStyle(offset == index ? LuskoTheme.ink : LuskoTheme.muted)
                    .lineLimit(1)
                    .fixedSize()
            }
            Spacer(minLength: 0)
        }
    }
}

/// One row in the Waiting or Done list: a dot, the title, a short note and its actions.
struct LuskoDLListRow: View {
    let row: LuskoDLRow
    let perform: (LuskoDLRowAction) -> Void

    var body: some View {
        HStack(spacing: 10) {
            dot
            Text(row.title)
                .font(.system(size: 12.5))
                .foregroundStyle(LuskoTheme.ink)
                .lineLimit(1)
                .truncationMode(row.titleIsURL ? .middle : .tail)
                .help(row.title)
            Spacer(minLength: 8)
            if let note {
                Text(note).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted).monospacedDigit()
                    .lineLimit(1).layoutPriority(-1)
            }
            HStack(spacing: 0) {
                ForEach(row.actions, id: \.self) { action in
                    LuskoDLWindowActionButton(action: action, rowTitle: row.title) { perform(action) }
                }
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 7)
        .accessibilityElement(children: .contain)
    }

    /// Waiting: what it waits for ("Waiting for a free slot", "Paused at 40%"). Done: the site and format.
    private var note: String? {
        switch row.group {
        case .done: return row.tag.tone == .positive ? (row.source.isEmpty ? nil : row.source) : row.tag.text
        default: return row.detail ?? (row.source.isEmpty ? nil : row.source)
        }
    }

    @ViewBuilder private var dot: some View {
        switch row.tag.tone {
        case .positive:
            Circle().fill(LuskoTheme.ok).frame(width: 7, height: 7).accessibilityHidden(true)
        case .caution:
            Circle().fill(LuskoTheme.warn).frame(width: 7, height: 7).accessibilityHidden(true)
        default:
            Circle().strokeBorder(LuskoTheme.muted, lineWidth: 1.2).frame(width: 7, height: 7).accessibilityHidden(true)
        }
    }
}

/// A failed download: the title, the reason in plain words, and Try again when trying again could work.
struct LuskoDLNeedsYouRow: View {
    let row: LuskoDLRow
    let perform: (LuskoDLRowAction) -> Void

    var body: some View {
        let lines = (row.detail ?? "").components(separatedBy: "\n")
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(LuskoTheme.bad).frame(width: 7, height: 7).padding(.top, 5).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                    .lineLimit(1).truncationMode(row.titleIsURL ? .middle : .tail)
                    .help(row.title)
                if let reason = lines.first, !reason.isEmpty {
                    Text(reason).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if lines.count > 1 {
                    Text(lines.dropFirst().joined(separator: " ")).font(.system(size: 11)).foregroundStyle(LuskoTheme.muted)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if row.actions.contains(.retry) {
                Button(LuskoDLRowAction.retry.title) { perform(.retry) }
                    .buttonStyle(LuskoDLPillButtonStyle())
                    .accessibilityLabel(LuskoDLRowAction.retry.title + ", " + row.title)
            }
            ForEach(row.actions.filter { $0 != .retry }, id: \.self) { action in
                LuskoDLWindowActionButton(action: action, rowTitle: row.title) { perform(action) }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(LuskoTheme.bad.opacity(0.09)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LuskoTheme.bad.opacity(0.22), lineWidth: 1))
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Footer

/// Where files go, and in what format. The folder opens the same choose / show menu as the panel.
struct LuskoDLWindowFooter: View {
    let settings: LuskoDLSettings
    let actions: LuskoDLActions

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(LuskoTheme.hairline).frame(height: 1)
            HStack(spacing: 6) {
                Menu {
                    Button(LuskoDLStrings.chooseFolder, action: actions.chooseFolder)
                    Button(LuskoDLStrings.actionTitle(.reveal), action: actions.openFolder)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "folder").font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted)
                        (Text("Saving to ").foregroundColor(LuskoTheme.muted)
                         + Text(LuskoDLSettings.folderName(settings.destination)).fontWeight(.semibold).foregroundColor(LuskoTheme.ink))
                            .font(.system(size: 11.5))
                            .lineLimit(1)
                    }
                    .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(LuskoDLStrings.saveToLabel + " " + settings.displayDestination)
                .accessibilityLabel(LuskoDLStrings.saveToLabel + " " + settings.displayDestination)
                Text("·").font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted).accessibilityHidden(true)
                Text(settings.format.title).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .frame(height: 34)
        }
    }
}
