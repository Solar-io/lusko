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
            LuskoPadPlaceButton(padColor: padColor)
            // At the narrowest widths, and in longer languages, the plus stands alone.
            ViewThatFits(in: .horizontal) {
                newButton(showsName: true)
                newButton(showsName: false)
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            LuskoPadColorButton(selection: $storedPadColor, tint: padColor.chromeMuted)
            barButton(service.isPinned ? "pin.fill" : "pin",
                      service.isPinned ? text.closeOnClickOutside : text.keepOpen,
                      tint: service.isPinned ? LuskoTheme.accent : padColor.chromeMuted) { service.togglePin() }
            barButton(side == .left ? "arrow.left.to.line" : "arrow.right.to.line",
                      LuskoToolWords.text("Hide"), tint: padColor.chromeMuted) { service.hide() }
        }
        .padding(.leading, 12)  // Past the grip, which lies here on the right side of the screen.
        .padding(.trailing, 12)
        .frame(height: 46)
    }

    private func newButton(showsName: Bool) -> some View {
        Button {
            service.createPad(defaultName: text.pageTitle)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "plus").font(.system(size: 12, weight: .semibold))
                if showsName { Text(text.newPad).font(.system(size: 12.5, weight: .medium)).lineLimit(1) }
            }
            .padding(.horizontal, showsName ? 10 : 9)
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
        .accessibilityLabel(text.newPad)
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

// MARK: - The icon that moves the pad

/// The first thing at the pad's top left, floating and docked: opens the same
/// three places Settings draws, and one click moves the pad there.
struct LuskoPadPlaceButton: View {
    let padColor: LuskoPadColor

    @ObservedObject private var service = ScratchpadService.shared
    @ObservedObject private var l10n = L10n.shared
    @State private var isShowing = false
    @State private var isHovered = false

    private var place: LuskoPadPlace { .standing(at: service.dockSide) }

    var body: some View {
        let label = place.padIconLabel(language: l10n.language)
        Button { isShowing.toggle() } label: {
            Image(systemName: place.padIconName)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 30, height: 28)
                .background {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(padColor.chromeInk.opacity(isHovered || isShowing ? 0.08 : 0))
                }
                // The target is taller and wider than the drawing: nearly the bar's height.
                .frame(width: 34, height: 42)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isHovered || isShowing ? padColor.chromeInk : padColor.chromeMuted)
        .onHover { isHovered = $0 }
        // Not over its own open menu.
        .help(isShowing ? "" : label)
        .accessibilityLabel(label)
        .popover(isPresented: $isShowing, arrowEdge: .bottom) {
            LuskoPadPlaceMenu(current: place) { choice in
                isShowing = false
                guard choice != place else { return }
                // This icon goes with its bar as the pad moves, before it could say so itself.
                service.setModalInteractionActive(false)
                DispatchQueue.main.async { service.setPlace(choice) }
            }
            .presentationBackground(LuskoTheme.surface)
        }
        // As with the colour menu: losing focus to the popover is not a click outside.
        .onChange(of: isShowing) { _, showing in service.setModalInteractionActive(showing) }
    }
}

/// The places as they lie on the screen: left, floating, right.
struct LuskoPadPlaceMenu: View {
    let current: LuskoPadPlace
    let onPick: (LuskoPadPlace) -> Void

    @ObservedObject private var l10n = L10n.shared
    @FocusState private var focused: LuskoPadPlace?
    private func word(_ english: String) -> String { LuskoToolWords.text(english, language: l10n.language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(word("Where it opens"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(LuskoTheme.muted)
            HStack(spacing: 10) {
                ForEach(LuskoPadPlace.onThePad, id: \.self) { choice in
                    LuskoPadPlaceTile(place: choice, title: choice.title(language: l10n.language),
                                      isCurrent: choice == current) { onPick(choice) }
                        .frame(width: 92)
                        .focused($focused, equals: choice)
                }
            }
            // With keyboard navigation on, Tab starts from where the pad is. The
            // popover gives its first control the focus as it opens, so after that.
            .onAppear { DispatchQueue.main.async { focused = current } }
            if let hint {
                Text(hint)
                    .font(.system(size: 11))
                    .foregroundStyle(LuskoTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 296, alignment: .leading)
            }
        }
        .padding(14)
        .fixedSize()
        .luskoChrome()
    }

    /// How a pad put away at the edge comes back. Docking switches the shortcut
    /// on, so it is only missing for a docked pad whose user switched it off.
    private var hint: String? {
        guard current.dock == .off || UserDefaults.standard.bool(forKey: DefaultsKey.scratchpadShortcutEnabled) else { return nil }
        let shortcut = GlobalShortcut.saved(for: DefaultsKey.scratchpadShortcut, fallback: .scratchpadDefault)
        return String(format: word("At an edge, %@ slides the pad out and puts it away."), shortcut.displayString)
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
                    LuskoPadPlaceTile(place: choice, title: choice.title(language: l10n.language),
                                      isCurrent: choice == place) {
                        ScratchpadService.shared.setPlace(choice)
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
            .contentShape(.focusEffect, RoundedRectangle(cornerRadius: 11, style: .continuous).inset(by: -3))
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
