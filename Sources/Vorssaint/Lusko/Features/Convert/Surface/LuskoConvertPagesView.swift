// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// PDF pages in the Converter's window: the pages laid out to pick, move, turn and take out, and under them what they become.
// A click picks, a drag moves, and every button is about the picked pages, or all of them when none is. APP-ONLY.

import SwiftUI
import UniformTypeIdentifiers

struct LuskoConvertPagesView: View {
    let words: LuskoConvertStrings
    /// Files are held over the window.
    @Binding var targeted: Bool
    @ObservedObject private var desk = LuskoConvertPDFDesk.shared
    @ObservedObject private var service = LuskoConvertService.shared

    private var board: LuskoConvertPDFBoard { desk.board }
    private var chosen: Set<UUID> { Set(board.chosen.map(\.id)) }

    var body: some View {
        VStack(spacing: 12) {
            VStack(spacing: 0) {
                tools
                Rectangle().fill(LuskoTheme.hairline).frame(height: 1)
                LuskoConvertPageGrid(words: words, targeted: $targeted)
            }
            .luskoCardBackground(radius: LuskoTheme.cardRadius)
            .overlay {
                if targeted {
                    RoundedRectangle(cornerRadius: LuskoTheme.cardRadius, style: .continuous)
                        .strokeBorder(LuskoTheme.accent, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
            // A page is dragged, so the ground around it cannot move the window meanwhile. The title bar still does.
            .background(LuskoConvertWindowHold())
            .disabled(desk.isSaving)
            if case .asking(let bytes, let hasText) = desk.phase {
                question(bytes: bytes, hasText: hasText)
            } else {
                choices
                outcome
                buttons
            }
        }
        // Coming back from another app is when a PDF may have been changed there.
        .onAppear { desk.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in desk.refresh() }
    }

    // MARK: The pages' own tools

    private var tools: some View {
        let none = board.picked.isEmpty
        return HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 1) {
                Text(none ? words.pages(board.cards.count, files: board.sources.count)
                    : words.picked(board.picked.count, of: board.cards.count))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(LuskoTheme.ink)
                Text(desk.opening > 0 ? words.openingPDF : none ? words.pagesHint : words.pickedHint)
                    .font(.system(size: 12))
                    .foregroundStyle(LuskoTheme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(none ? words.pickAll : words.pickNone) { desk.change { none ? $0.pickAll() : $0.pickNone() } }
                .buttonStyle(LuskoEditFileButtonStyle(kind: .bare, height: 36, fills: false, padding: 10))
                .keyboardShortcut(key("a", none ? .command : [.command, .shift]))
                .disabled(board.isEmpty)
            tool("rotate.left", words.turnLeft(all: none)) { $0.turn(chosen, by: -90) }
                .keyboardShortcut(key("l", .command))
                .disabled(board.isEmpty)
            tool("rotate.right", words.turnRight(all: none)) { $0.turn(chosen, by: 90) }
                .keyboardShortcut(key("r", .command))
                .disabled(board.isEmpty)
            tool("trash", words.removePages) { $0.remove($0.picked) }
                .keyboardShortcut(key(.delete, []))
                .disabled(none)
            tool("arrow.uturn.backward", words.undo) { $0.undo() }
                .keyboardShortcut(key("z", .command))
                .disabled(!board.canUndo)
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.vertical, 6)
    }

    /// None while a size is being typed: the field needs these keys itself.
    private func key(_ key: KeyEquivalent, _ modifiers: EventModifiers) -> KeyboardShortcut? {
        service.isTypingSize ? nil : KeyboardShortcut(key, modifiers: modifiers)
    }

    private func tool(_ name: String, _ help: String, _ change: @escaping (inout LuskoConvertPDFBoard) -> Void) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.18)) { desk.change(change) }
        } label: { Image(systemName: name).font(.system(size: 14)) }
            .buttonStyle(LuskoEditFileButtonStyle(kind: .bare, height: 36, fills: false, padding: 10))
            .help(help)
            .accessibilityLabel(help)
    }

    // MARK: What comes out

    private var choices: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
            GridRow {
                Text(words.pagesBecome)
                LuskoSegmented(options: LuskoConvertPDFFormat.allCases, selection: $service.options.pages,
                               verticalPadding: 7) { $0.name }
            }
            if service.options.pages == .pdf { LuskoConvertSizeRows(words: words) }
            GridRow {
                Text(words.saveTo)
                LuskoConvertPlacePicker(words: words)
            }
        }
        .luskoConvertChoices()
        .disabled(desk.isSaving)
    }

    @ViewBuilder
    private var outcome: some View {
        switch desk.phase {
        case .idle, .asking: EmptyView()
        case .saving(let value):
            HStack(spacing: 10) {
                ProgressView(value: min(max(value, 0.02), 1)).frame(maxWidth: 260)
                Text(words.savingPages).font(.system(size: 12.5)).foregroundStyle(LuskoTheme.ink2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .saved(let urls, let text):
            HStack(spacing: 10) {
                note(text, "checkmark.circle.fill", LuskoTheme.ok)
                Button(words.showInFinder) { desk.show(urls) }
                    .buttonStyle(LuskoEditFileButtonStyle(kind: .plain, height: 36, fills: false, padding: 14))
            }
        case .failed(let text): note(text, "exclamationmark.triangle", LuskoTheme.ink)
        }
    }

    private func note(_ text: String, _ symbol: String, _ tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(tint).accessibilityHidden(true)
            Text(text).foregroundStyle(LuskoTheme.ink).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
        .font(.system(size: 12.5))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var buttons: some View {
        HStack(spacing: 10) {
            Button(words.addFiles) { service.chooseFiles() }
                .buttonStyle(LuskoEditFileButtonStyle(kind: .plain, height: 44, fills: false, padding: 18))
            Button(words.clear) { service.clearPages() }
                .buttonStyle(LuskoEditFileButtonStyle(kind: .bare, height: 44, fills: false, padding: 12))
                .disabled(desk.isSaving)
            Spacer(minLength: 0)
            if desk.isSaving {
                Button(words.cancel) { desk.cancel() }
                    .buttonStyle(LuskoEditFileButtonStyle(kind: .strong, height: 44, fills: false, padding: 28))
                    .keyboardShortcut(.cancelAction)
            } else {
                Button(words.savePages(chosen.count, as: service.options.pages)) { desk.save(service.options) }
                    .buttonStyle(LuskoEditFileButtonStyle(kind: .primary, height: 44, fills: false, padding: 24))
                    .keyboardShortcut(.defaultAction)
                    .disabled(desk.opening > 0 || board.isEmpty)
            }
        }
    }

    // MARK: Before text is lost

    private func question(bytes: Int, hasText: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(words.askTitle).font(.system(size: 14, weight: .semibold))
                Text(words.askBody(limit: desk.askedLimit, bytes: bytes, hasText: hasText))
                    .font(.system(size: 12.5))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(LuskoTheme.ink)
            HStack(spacing: 10) {
                Button(words.askNo) { desk.decline() }
                    .buttonStyle(LuskoEditFileButtonStyle(kind: .plain, height: 44))
                    .keyboardShortcut(.cancelAction)
                Button(words.askYes) { desk.agree() }
                    .buttonStyle(LuskoEditFileButtonStyle(kind: .strong, height: 44))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .luskoCardBackground(radius: LuskoTheme.cardRadius)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - The grid

private struct LuskoConvertPageGrid: View {
    let words: LuskoConvertStrings
    @Binding var targeted: Bool
    @ObservedObject private var desk = LuskoConvertPDFDesk.shared
    /// Where a drag would drop its pages.
    @State private var spot: Spot?

    struct Spot: Equatable {
        var target: UUID
        var side: LuskoConvertPDFBoard.Side
    }

    var body: some View {
        GeometryReader { room in
            // Pages sit edge to edge, their room inside them, so a drag always has one under it.
            // A scroll bar that always shows takes its room from them; without this it would stand outside the card.
            let bar = NSScroller.preferredScrollerStyle == .legacy
                ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
            let across = max(2, Int((room.size.width - bar) / 136))
            let width = (room.size.width - bar) / CGFloat(across)
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(width), spacing: 0), count: across), spacing: 0) {
                    ForEach(Array(desk.board.cards.enumerated()), id: \.element.id) { place, card in
                        LuskoConvertPageCell(card: card, number: place + 1, width: width, words: words, spot: spot)
                            .onDrop(of: PageDrop.types, delegate: PageDrop(card: card.id, width: width, spot: $spot, targeted: $targeted))
                    }
                }
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: room.size.height, alignment: .top)
                // Below the last page means after it.
                .background(Color.clear.contentShape(Rectangle())
                    .onDrop(of: PageDrop.types, delegate: PageDrop(card: desk.board.cards.last?.id, width: 0, spot: $spot,
                                                                   targeted: $targeted)))
            }
            .frame(width: room.size.width, height: room.size.height)
            .overlay {
                if desk.board.isEmpty {
                    Text(words.noPagesLeft).font(.system(size: 13)).foregroundStyle(LuskoTheme.ink2)
                }
            }
        }
    }

    /// Takes the pages of this grid, and files from anywhere: over the grid it is this that a drag meets, not the window's own.
    private struct PageDrop: DropDelegate {
        static let types: [UTType] = [LuskoConvertPageDrag.type, .fileURL]

        let card: UUID?
        let width: CGFloat
        @Binding var spot: Spot?
        @Binding var targeted: Bool

        private func hasFiles(_ info: DropInfo) -> Bool { info.hasItemsConforming(to: [.fileURL]) }

        private func hasPages(_ info: DropInfo) -> Bool {
            info.hasItemsConforming(to: [LuskoConvertPageDrag.type])
                && MainActor.assumeIsolated { !LuskoConvertPDFDesk.shared.dragging.isEmpty }
        }

        func validateDrop(info: DropInfo) -> Bool {
            hasFiles(info) || hasPages(info)
        }

        func dropEntered(info: DropInfo) { aim(info) }

        func dropUpdated(info: DropInfo) -> DropProposal? {
            aim(info)
            return DropProposal(operation: hasFiles(info) ? .copy : .move)
        }

        func dropExited(info: DropInfo) {
            targeted = false
            if spot?.target == card { spot = nil }
        }

        func performDrop(info: DropInfo) -> Bool {
            targeted = false
            if hasFiles(info) {
                LuskoShareDrop.read(info.itemProviders(for: [.fileURL])) { urls in
                    MainActor.assumeIsolated { LuskoConvertService.shared.add(urls) }
                }
                return true
            }
            guard hasPages(info) else { return false }
            return MainActor.assumeIsolated {
                let desk = LuskoConvertPDFDesk.shared
                let moving = desk.dragging, to = spot
                desk.dragging = []
                spot = nil
                guard let to else { return false }
                withAnimation(.easeOut(duration: 0.18)) { desk.change { $0.move(moving, to.side, width == 0 ? nil : to.target) } }
                return true
            }
        }

        private func aim(_ info: DropInfo) {
            // SwiftUI sends one more update after the drop: it must not light the card or draw the mark again.
            if hasFiles(info) {
                let held = NSEvent.pressedMouseButtons != 0
                if targeted != held { targeted = held }
                return
            }
            guard let card, hasPages(info) else { return }
            let new = Spot(target: card, side: info.location.x < width / 2 ? .before : .after)
            if spot != new { spot = new }
        }
    }
}

/// Stops its window from being moved by its background while it is on show.
private struct LuskoConvertWindowHold: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Hold() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class Hold: NSView {
        private weak var held: NSWindow?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            held?.isMovableByWindowBackground = true
            held = window
            held?.isMovableByWindowBackground = false
        }
    }
}

private struct LuskoConvertPageCell: View {
    let card: LuskoConvertPDFCard
    let number: Int
    let width: CGFloat
    let words: LuskoConvertStrings
    let spot: LuskoConvertPageGrid.Spot?
    @ObservedObject private var desk = LuskoConvertPDFDesk.shared
    @ObservedObject private var service = LuskoConvertService.shared
    @State private var picture: CGImage?
    @State private var hovering = false

    private static let pageHeight: CGFloat = 136
    private var picked: Bool { desk.board.picked.contains(card.id) }
    /// What the menu acts on: the picked pages if this is one of them, else just this one.
    private var these: Set<UUID> { picked ? desk.board.picked : [card.id] }
    private var name: String { words.pageOf(card.source.lastPathComponent, card.index + 1) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: LuskoTheme.groupRadius, style: .continuous)
        let moving = spot != nil && desk.dragging.contains(card.id)
        VStack(spacing: 6) {
            LuskoConvertPagePaper(card: card, picture: picture, room: CGSize(width: width - 32, height: Self.pageHeight))
                .frame(width: width - 32, height: Self.pageHeight)
            VStack(spacing: 1) {
                Text("\(number)").font(.system(size: 12.5, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(picked ? LuskoTheme.accentInk : LuskoTheme.ink)
                if desk.board.sources.count > 1 {
                    Text(card.source.deletingPathExtension().lastPathComponent)
                        .font(.system(size: 11))
                        .foregroundStyle(LuskoTheme.ink2)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
        .padding(.vertical, 10)
        .frame(width: width - 8)
        .background(shape.fill(picked ? LuskoTheme.accentSoft : hovering ? LuskoTheme.well : .clear))
        .overlay(shape.strokeBorder(picked ? LuskoTheme.accent : .clear, lineWidth: 2))
        .overlay(alignment: .topTrailing) { badge }
        .opacity(moving ? 0.35 : 1)
        .padding(.horizontal, 4)
        .padding(.vertical, 3)
        .overlay(alignment: spot?.side == .before ? .leading : .trailing) {
            if spot?.target == card.id, !desk.dragging.contains(card.id) {
                Capsule().fill(LuskoTheme.accent).frame(width: 4).padding(.vertical, 14)
                    .offset(x: spot?.side == .before ? -2 : 2)
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { pick() }
        .onDrag {
            desk.dragging = these
            return LuskoConvertPageDrag.provider(card.id)
        } preview: {
            LuskoConvertPagePaper(card: card, picture: picture, room: CGSize(width: 90, height: 110))
                .padding(8)
                .overlay(alignment: .topTrailing) {
                    if these.count > 1 {
                        Text("\(these.count)").font(.system(size: 12, weight: .bold)).monospacedDigit()
                            .foregroundStyle(LuskoTheme.onAccent)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Capsule().fill(LuskoTheme.accent))
                    }
                }
        }
        .contextMenu { menu }
        .help(name)
        .focusable(interactions: .activate)
        .luskoFocusRing(shape)
        .onKeyPress(.space) { pick(); return .handled }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue("\(number)")
        .accessibilityAddTraits(picked ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { pick() }
        .accessibilityAction(named: words.menuEarlier) { change { $0.step(these, .before) } }
        .accessibilityAction(named: words.menuLater) { change { $0.step(these, .after) } }
        .task(id: card.id) {
            guard picture == nil else { return }
            picture = await desk.pictures.picture(card.source, card.index)
        }
    }

    @ViewBuilder
    private var badge: some View {
        if picked || hovering {
            Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 18, weight: .medium))
                .symbolRenderingMode(.palette)
                .foregroundStyle(picked ? LuskoTheme.onAccent : LuskoTheme.ink2, LuskoTheme.accent)
                .padding(7)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var menu: some View {
        Button(words.menuTurnLeft) { change { $0.turn(these, by: -90) } }
        Button(words.menuTurnRight) { change { $0.turn(these, by: 90) } }
        Divider()
        Button(words.menuEarlier) { change { $0.step(these, .before) } }
        Button(words.menuLater) { change { $0.step(these, .after) } }
        Button(words.menuFirst) { change { $0.send(these, .before) } }
        Button(words.menuLast) { change { $0.send(these, .after) } }
        Divider()
        Button(words.menuRemove) { change { $0.remove(these) } }
    }

    private func pick() {
        // Out of the size field, so the keys are the pages' again.
        if service.isTypingSize { NSApp.keyWindow?.makeFirstResponder(nil) }
        let range = NSEvent.modifierFlags.contains(.shift)
        desk.change { range ? $0.extend(to: card.id) : $0.toggle(card.id) }
    }

    private func change(_ body: (inout LuskoConvertPDFBoard) -> Void) {
        withAnimation(.easeOut(duration: 0.18)) { desk.change(body) }
    }
}

/// A page as paper: as large as fits, turned as asked. The picture is drawn once, unturned.
private struct LuskoConvertPagePaper: View {
    let card: LuskoConvertPDFCard
    let picture: CGImage?
    let room: CGSize

    var body: some View {
        let shown = card.isSideways ? CGSize(width: card.size.height, height: card.size.width) : card.size
        let scale = min(room.width / max(shown.width, 1), room.height / max(shown.height, 1))
        ZStack {
            Color.white
            if let picture { Image(decorative: picture, scale: 1).resizable().interpolation(.high) }
        }
        .frame(width: card.size.width * scale, height: card.size.height * scale)
        .overlay(Rectangle().strokeBorder(LuskoTheme.line, lineWidth: 0.5))
        .rotationEffect(.degrees(Double(card.rotation)))
        .frame(width: shown.width * scale, height: shown.height * scale)
        .shadow(color: .black.opacity(0.14), radius: 3, y: 1)
    }
}
