// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The docked scratchpad's own parts: the sheet that comes out of the screen's
// edge, its stacked tabs, the grip that sets its width, and the "Where it
// opens" rows on the Scratchpad settings page. Not compiled by the test runner
// (`Surface/`); the rules are in `../LuskoPadDock.swift`.

import AppKit
import SwiftUI

/// The pad's outline. Docked, it runs on past the screen's edge, so only the
/// two inner corners are round and no line is drawn along the edge itself.
struct LuskoPadSheetShape: InsettableShape {
    static let radius: CGFloat = 14
    var side = LuskoPadDock.off
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        var sheet = rect
        if side != .off { sheet.size.width += Self.radius }
        if side == .left { sheet.origin.x -= Self.radius }
        return RoundedRectangle(cornerRadius: Self.radius, style: .continuous).inset(by: inset).path(in: sheet)
    }

    func inset(by amount: CGFloat) -> LuskoPadSheetShape {
        var copy = self
        copy.inset += amount
        return copy
    }
}

// MARK: - Header and tabs

/// The docked pad's top: one bar of actions, then every note as a full-width
/// tab. A strip along the top shows two notes at this width; a stack shows
/// them all, with room for a long name.
struct LuskoPadDockedTop: View {
    let side: LuskoPadDock
    let padColor: LuskoPadColor
    @Binding var storedPadColor: String
    let padHeight: CGFloat
    let onRename: (ScratchpadPad) -> Void
    let onClose: (ScratchpadPad) -> Void

    @ObservedObject private var service = ScratchpadService.shared
    @ObservedObject private var l10n = L10n.shared
    @State private var hoveredPadID: UUID?
    @State private var hoversNew = false

    private var text: ScratchpadFeatureStrings { FeatureStrings.scratchpad(l10n.language) }

    var body: some View {
        VStack(spacing: 0) {
            actions
            tabs
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
        }
    }

    private var actions: some View {
        HStack(spacing: 2) {
            newButton
            Spacer(minLength: 8)
            LuskoPadColorButton(selection: $storedPadColor, tint: padColor.chromeMuted)
            barButton(service.isPinned ? "pin.fill" : "pin",
                      service.isPinned ? text.closeOnClickOutside : text.keepOpen,
                      tint: service.isPinned ? LuskoTheme.accent : padColor.chromeMuted) { service.togglePin() }
            barButton(side == .left ? "arrow.left.to.line" : "arrow.right.to.line",
                      LuskoToolWords.text("Hide"), tint: padColor.chromeMuted) { service.hide() }
        }
        .padding(.leading, 14)
        .padding(.trailing, 12)
        .frame(height: 46)
    }

    private var newButton: some View {
        Button {
            service.createPad(defaultName: text.pageTitle)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "plus").font(.system(size: 12, weight: .semibold))
                Text(text.newPad).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(padColor.chromeInk.opacity(hoversNew && service.canCreatePad ? 0.06 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(padColor.chromeInk)
        .opacity(service.canCreatePad ? 1 : 0.45)
        .disabled(!service.canCreatePad)
        .onHover { hoversNew = $0 }
        .help(service.canCreatePad
            ? text.newPad
            : String(format: text.padLimitFormat, ScratchpadDocument.maximumPadCount))
    }

    private func barButton(_ symbol: String, _ label: String, tint: Color,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(tint)
        .help(label)
        .accessibilityLabel(label)
    }

    /// The tabs sit in a well of the paper's own ink; the open note's tab is
    /// cut from the page below it.
    private var tabs: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    ForEach(service.pads) { pad in
                        row(pad).id(pad.id)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            // The half row at the bottom says there is more; a scroller would cost a narrow pad its width.
            .scrollIndicators(.never)
            .onAppear { reveal(service.selectedPadID, proxy) }
            .onChange(of: service.selectedPadID) { _, selected in
                withAnimation(scrollRevealAnimation(.easeOut(duration: 0.15))) { reveal(selected, proxy) }
            }
        }
        .frame(height: LuskoPadTabStack.height(count: service.pads.count, padHeight: padHeight))
        .padding(4)
        .background {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(padColor.chromeInk.opacity(0.06))
        }
    }

    private func reveal(_ id: UUID?, _ proxy: ScrollViewProxy) {
        guard let id else { return }
        proxy.scrollTo(id)
    }

    private func row(_ pad: ScratchpadPad) -> some View {
        let selected = service.selectedPadID == pad.id
        let hovered = hoveredPadID == pad.id
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return Button {
            service.selectPad(pad.id)
        } label: {
            // The opening words give way first: a long name has the row to itself.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    name(of: pad, selected: selected).fixedSize()
                    Text(LuskoPadTabStack.opening(of: pad.text))
                        .font(.system(size: 12))
                        .foregroundStyle(padColor.chromeMuted)
                        .frame(minWidth: 0, idealWidth: 64, maxWidth: .infinity, alignment: .leading)
                        .accessibilityHidden(true)
                }
                name(of: pad, selected: selected)
            }
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.leading, 11)
            // The close button's place is kept, so a name never moves under the pointer.
            .padding(.trailing, service.canClosePad ? 32 : 11)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background {
                shape.fill(selected ? pageFill : padColor.chromeInk.opacity(hovered ? 0.06 : 0))
                    .overlay { if selected { shape.strokeBorder(padColor.chromeInk.opacity(0.10), lineWidth: 1) } }
                    .padding(.vertical, 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(pad.name)
        .accessibilityLabel(pad.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .overlay(alignment: .trailing) {
            if service.canClosePad, selected || hovered { closeButton(pad) }
        }
        .frame(height: LuskoPadTabStack.rowHeight)
        .onHover { inside in
            if inside { hoveredPadID = pad.id } else if hoveredPadID == pad.id { hoveredPadID = nil }
        }
        .contextMenu {
            Button(text.renamePad) { onRename(pad) }
            Button(text.closePad, role: .destructive) { onClose(pad) }
                .disabled(!service.canClosePad)
        }
    }

    private func name(of pad: ScratchpadPad, selected: Bool) -> some View {
        Text(pad.name)
            .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
            .foregroundStyle(padColor.chromeInk)
    }

    private var pageFill: Color { padColor.fill.map { Color($0) } ?? LuskoTheme.surface }

    private func closeButton(_ pad: ScratchpadPad) -> some View {
        Button { onClose(pad) } label: {
            Image(systemName: "xmark")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(padColor.chromeMuted)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.trailing, 2)
        .help(text.closePad)
        .accessibilityLabel(text.closePad)
    }
}

// MARK: - Width

/// The inner edge of the docked pad, dragged to set its width. The small mark
/// says it can be; the whole height takes the drag.
struct LuskoPadDockGrip: View {
    let side: LuskoPadDock
    let ink: Color

    var body: some View {
        Capsule()
            .fill(ink.opacity(0.22))
            .frame(width: 4, height: 36)
            .padding(.horizontal, 4)
            .frame(maxHeight: .infinity)
            .overlay(GripArea(side: side))
            .accessibilityHidden(true)
            .frame(maxWidth: .infinity, alignment: side == .left ? .trailing : .leading)
    }

    private struct GripArea: NSViewRepresentable {
        let side: LuskoPadDock

        func makeNSView(context: Context) -> GripView { GripView() }
        func updateNSView(_ nsView: GripView, context: Context) {}
    }

    private final class GripView: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            let startWidth = window.frame.width
            let startX = NSEvent.mouseLocation.x
            while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
                let ends = next.type == .leftMouseUp
                ScratchpadService.shared.setDockedWidth(startWidth: startWidth,
                                                        pointerDelta: NSEvent.mouseLocation.x - startX,
                                                        finished: ends)
                if ends { break }
            }
        }
    }
}

// MARK: - Settings

/// Where the pad opens now, for a view that has to follow the choice.
struct LuskoPadPlaceReader: DynamicProperty {
    @AppStorage(DefaultsKey.luskoScratchpadDock) private var dock = LuskoPadDock.defaultsValue
    @AppStorage(DefaultsKey.luskoScratchpadStandalone) private var standalone = false

    var islandShowsPad: Bool { NotchSupport.routesScratchpad() }
    var place: LuskoPadPlace {
        .current(dock: LuskoPadDock.sanitized(dock), standalone: standalone, islandShowsPad: islandShowsPad)
    }
}

/// Settings > Scratchpad: where the pad opens, drawn as the screen it opens on,
/// and what the pointer does at the edge once it is docked there.
struct LuskoPadPlaceRows: View {
    @ObservedObject private var l10n = L10n.shared
    private let reader = LuskoPadPlaceReader()
    @AppStorage(DefaultsKey.luskoScratchpadDockEdge) private var edge = LuskoPadEdgeOpening.defaultsValue
    @AppStorage(DefaultsKey.luskoScratchpadDockWidth) private var width = 0.0

    private var islandShowsPad: Bool { reader.islandShowsPad }
    private var place: LuskoPadPlace { reader.place }
    private func word(_ english: String) -> String { LuskoToolWords.text(english, language: l10n.language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(word("Where it opens"))
            HStack(spacing: 10) {
                ForEach(LuskoPadPlace.choices(islandShowsPad: islandShowsPad), id: \.self) { choice in
                    LuskoPadPlaceTile(place: choice, title: title(of: choice), isCurrent: choice == place) {
                        choice.store(islandShowsPad: islandShowsPad, in: .standard)
                        ScratchpadService.shared.syncWithPreferences()
                    }
                }
            }
            if let caption { captionText(caption) }
        }
        if place.dock != .off {
            Picker(word("Pointer at the screen edge"), selection: $edge) {
                Text(word("With Command held")).tag(LuskoPadEdgeOpening.command.rawValue)
                Text(word("On its own, after a pause")).tag(LuskoPadEdgeOpening.hover.rawValue)
                Text(word("Off")).tag(LuskoPadEdgeOpening.off.rawValue)
            }
            .onChange(of: edge) { _, _ in ScratchpadService.shared.syncWithPreferences() }
            captionText(edgeCaption)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(word("Width"))
                    Spacer()
                    Text("\(Int(shownWidth))").foregroundStyle(.secondary).monospacedDigit()
                }
                Slider(value: Binding(get: { shownWidth }, set: {
                    width = $0
                    ScratchpadService.shared.placeDockedPanel()
                }), in: Double(LuskoPadDockLayout.widthRange.lowerBound)...Double(LuskoPadDockLayout.widthRange.upperBound),
                       step: 20)
                .accessibilityLabel(word("Width"))
                captionText(word("You can also drag the inner edge of the pad."))
            }
        }
    }

    private var shownWidth: Double {
        Double(LuskoPadDockLayout.width(saved: width, visibleFrame: CGRect(x: 0, y: 0, width: 4000, height: 2000)))
    }

    private func captionText(_ caption: String) -> some View {
        Text(caption).font(.caption).foregroundStyle(.secondary)
    }

    private func title(of place: LuskoPadPlace) -> String {
        switch place {
        case .island: return word("Dynamic Island")
        case .window: return word("Window")
        case .left: return word("Left edge")
        case .right: return word("Right edge")
        }
    }

    private var caption: String? {
        switch place {
        case .island, .window: return nil
        case .left, .right: return word("The pad stays hidden at the side of the screen. The shortcut below slides it out and puts it away.")
        }
    }

    private var edgeCaption: String {
        switch LuskoPadEdgeOpening.sanitized(edge) {
        case .command:
            return word(place == .left
                ? "Hold Command and push the pointer against the left edge of the screen. Do it again to put the pad away."
                : "Hold Command and push the pointer against the right edge of the screen. Do it again to put the pad away.")
        case .hover:
            return word("Rest the pointer against the edge for a moment. With Command held the pad opens at once.")
        case .off:
            return word("Only the shortcut, the menu and the Open button bring the pad out.")
        }
    }
}

/// One choice: a small screen with the pad where it would be.
private struct LuskoPadPlaceTile: View {
    let place: LuskoPadPlace
    let title: String
    let isCurrent: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                screen
                Text(title)
                    .font(.system(size: 11.5, weight: isCurrent ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? LuskoTheme.ink : LuskoTheme.ink2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(title)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    private var screen: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return shape
            .fill(LuskoTheme.sunk)
            .overlay(alignment: alignment) { pad }
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(isCurrent ? LuskoTheme.accent : (isHovered ? LuskoTheme.muted : LuskoTheme.line),
                                   lineWidth: isCurrent ? 2 : 1)
            }
            .frame(height: 58)
            .frame(maxWidth: 120)
    }

    private var alignment: Alignment {
        switch place {
        case .island: return .top
        case .window: return .center
        case .left: return .leading
        case .right: return .trailing
        }
    }

    @ViewBuilder private var pad: some View {
        let fill = isCurrent ? LuskoTheme.accent : LuskoTheme.muted.opacity(0.55)
        switch place {
        case .island:
            UnevenRoundedRectangle(bottomLeadingRadius: 6, bottomTrailingRadius: 6, style: .continuous)
                .fill(fill).frame(width: 40, height: 22)
        case .window:
            RoundedRectangle(cornerRadius: 4, style: .continuous).fill(fill).frame(width: 26, height: 32)
        case .left:
            UnevenRoundedRectangle(bottomTrailingRadius: 4, topTrailingRadius: 4, style: .continuous)
                .fill(fill).frame(width: 22).padding(.vertical, 6)
        case .right:
            UnevenRoundedRectangle(topLeadingRadius: 4, bottomLeadingRadius: 4, style: .continuous)
                .fill(fill).frame(width: 22).padding(.vertical, 6)
        }
    }
}
