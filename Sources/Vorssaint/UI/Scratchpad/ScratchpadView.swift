// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

/// The scratchpad card: a slim header, named tabs, the plain-text editor and a
/// quiet footer with an on-demand formatted preview and file actions.
struct ScratchpadView: View {
    @ObservedObject private var service = ScratchpadService.shared
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(DefaultsKey.scratchpadBackgroundOpacity) private var backgroundOpacity = 0.0
    @AppStorage(DefaultsKey.luskoScratchpadColor) private var storedPadColor = LuskoPadColor.defaultsValue  // LUSKO: colour presets
    @AppStorage(DefaultsKey.scratchpadTextSize) private var storedTextSize = ScratchpadSupport.defaultTextSize
    @AppStorage(DefaultsKey.scratchpadFontFamily) private var storedFontFamily = ScratchpadFont.systemFamily
    @AppStorage(DefaultsKey.scratchpadFontWeight) private var storedFontWeight = ScratchpadFont.defaultWeight.rawValue
    @AppStorage(DefaultsKey.luskoScratchpadTextFormat) private var storedFormat = ScratchpadTextFormat.defaultsValue  // LUSKO: rich text
    @Environment(\.colorScheme) private var colorScheme
    @State private var copied = false
    @State private var dialog: ScratchpadDialog?
    @State private var renameDraft = ""

    @State private var hoveredPadID: UUID?
    @State private var padHeight: CGFloat = 0  // LUSKO: how many docked tabs show before they scroll

    private struct PadHeightKey: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
    }

    private var text: ScratchpadFeatureStrings { FeatureStrings.scratchpad(l10n.language) }
    private var isEmpty: Bool { service.isEmpty }
    private var isRich: Bool { ScratchpadTextFormat.sanitized(storedFormat) == .rich }
    /// The palette surface the pad's colour puts text on: a dark fill, or the
    /// system look in the dark appearance, takes the dark shades.
    private var richSurface: ScratchpadRichSurface {
        padColor.fill.map(ScratchpadRichSurface.surface(forFill:)) ?? (colorScheme == .dark ? .dark : .light)
    }
    private var padColor: LuskoPadColor { LuskoPadColor.sanitized(storedPadColor) }  // LUSKO: pad colour preset
    private var textSize: CGFloat { CGFloat(ScratchpadSupport.sanitizedTextSize(storedTextSize)) }
    private var typeface: ScratchpadFont { ScratchpadFont(storedFamily: storedFontFamily, storedWeight: storedFontWeight) }

    var body: some View {
        // LUSKO: apps design (docs/design/apps, Scratchpad), the window is a sheet of paper: one top bar
        // with the pads as tabs, the text, and one quiet bottom bar with the marks and the word count.
        // The old header, tab row, marks toggle and footer are folded into those two bars; every action stays.
        VStack(spacing: 0) {
            if service.dockSide == .off { topBar } else { dockedTop }  // LUSKO: docked, the tabs stack
            if service.saveFailed {
                Label(text.saveFailed, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 11)).foregroundStyle(LuskoTheme.warn)  // LUSKO: warm warning
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24).padding(.vertical, 6)
            }
            editor
            bottomBar
        }
        .frame(minWidth: 280, minHeight: 220)
        .background {
            LuskoPadBackground(color: padColor,  // LUSKO: colour presets; Default is Lusko's own surface
                               sliderOpacity: ScratchpadSupport.sanitizedBackgroundOpacity(backgroundOpacity),
                               dockSide: service.dockSide)
        }
        // LUSKO: docked, the sheet runs on past the screen's edge
        .clipShape(LuskoPadSheetShape(side: service.dockSide))
        .overlay(
            LuskoPadSheetShape(side: service.dockSide)
                .strokeBorder(padColor.textColor.map { Color($0).opacity(0.14) } ?? LuskoTheme.line, lineWidth: 1)  // LUSKO: pad colour border
        )
        .luskoChrome()  // LUSKO: amber controls, resolved inside the pad's own appearance
        .luskoPadAppearance(padColor)  // LUSKO: light/dark chrome for the chosen fill
        .overlay {
            if service.dockSide == .off {
                ScratchpadResizeOverlay()
            } else {  // LUSKO: docked, only the inner edge moves
                LuskoPadDockGrip(side: service.dockSide, ink: padColor.chromeInk)
            }
        }
        .background { GeometryReader { Color.clear.preference(key: PadHeightKey.self, value: $0.size.height) } }
        .onPreferenceChange(PadHeightKey.self) { padHeight = $0 }
        .alert(dialogTitle, isPresented: dialogIsPresented) {
            switch dialog {
            case .rename(let pad):
                TextField(pad.name, text: $renameDraft)
                Button(text.cancel, role: .cancel) { dismissDialog() }
                Button(text.saveName) {
                    service.renamePad(pad.id, to: renameDraft)
                    dismissDialog()
                }
            case .close(let pad):
                Button(text.cancel, role: .cancel) { dismissDialog() }
                Button(text.closePad, role: .destructive) {
                    _ = service.closePad(pad.id)
                    dismissDialog()
                }
            case nil:
                EmptyView()
            }
        } message: {
            if case .close(let pad) = dialog {
                Text(String(format: text.deletePadMessageFormat, pad.name))
            }
        }
        .onChange(of: service.keyboardCloseSelectedPadSerial) { _, _ in
            guard let selectedPad else { return }
            requestClose(selectedPad)
        }
    }

    // LUSKO: apps design, the pad's one bar: the pads as tabs and +, an empty stretch that moves the
    // panel, then colour, pin and close. The pad is a borderless panel with no traffic lights of its
    // own, so close stays a button at the end of the bar where it was.
    private var topBar: some View {
        VStack(spacing: 0) {
            grip  // LUSKO: a place to grab that the tabs can never take
            barRow
        }
    }

    /// The whole width above the tabs moves the panel. With many notes the
    /// tabs fill the bar, and the gap beside + is all that was left to grab.
    private var grip: some View {
        Capsule()
            .fill(padColor.chromeInk.opacity(0.22))
            .frame(width: 36, height: 4)
            .padding(.top, 8)  // past the 6 pt resize edge
            .frame(maxWidth: .infinity)
            .frame(height: 18, alignment: .top)
            .contentShape(Rectangle())
            .overlay(ScratchpadDragHandle())
            .accessibilityHidden(true)
    }

    private var barRow: some View {
        HStack(spacing: 2) {
            LuskoPadPlaceButton(padColor: padColor)  // LUSKO: docks the pad at a side of the screen
            tabStrip
                .layoutPriority(1)

            Button {
                service.createPad(defaultName: text.pageTitle)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(padColor.chromeMuted)
            .disabled(!service.canCreatePad)
            .help(service.canCreatePad
                ? text.newPad
                : String(format: text.padLimitFormat, ScratchpadDocument.maximumPadCount))
            .accessibilityLabel(text.newPad)

            Color.clear
                .frame(minWidth: 48, maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .overlay(ScratchpadDragHandle())

            LuskoPadColorButton(selection: $storedPadColor, tint: padColor.chromeMuted)
            Button {
                service.togglePin()
            } label: {
                Image(systemName: service.isPinned ? "pin.fill" : "pin")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(service.isPinned ? LuskoTheme.accent : padColor.chromeMuted)
            .help(service.isPinned ? text.closeOnClickOutside : text.keepOpen)
            .accessibilityLabel(service.isPinned ? text.closeOnClickOutside : text.keepOpen)
            Button {
                ScratchpadService.shared.hide()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(padColor.chromeMuted)
            .help(l10n.s.menuClose)
            .accessibilityLabel(l10n.s.menuClose)
        }
        .padding(.leading, 7)  // LUSKO: past the 6 pt resize edge; the icon mirrors the close button
        .padding(.trailing, 10)
        .frame(height: 36)
    }

    private var dockedTop: some View {
        LuskoPadDockedTop(side: service.dockSide, padColor: padColor, storedPadColor: $storedPadColor,
                          padHeight: padHeight, onRename: presentRename, onClose: requestClose)
    }

    /// The tabs at their own width while they fit, so the rest of the bar can
    /// move the panel; scrolling once there are more than the bar holds.
    private var tabStrip: some View {
        ViewThatFits(in: .horizontal) {
            tabRow()
            LuskoPadTabScroller(selected: service.selectedPadID) { tabRow(room: $0) }  // LUSKO: fits beside the place icon
        }
    }

    private func tabRow(room: CGFloat = 0) -> some View {
        HStack(spacing: 2) {
            ForEach(service.pads) { pad in
                tabButton(pad, room: room)
                    .id(pad.id)
            }
        }
        .padding(.vertical, 3)
    }

    private func tabButton(_ pad: ScratchpadPad, room: CGFloat) -> some View {
        let selected = service.selectedPadID == pad.id
        let isHovered = hoveredPadID == pad.id
        let isTight = !LuskoPadTabFit.showsClose(room: room)  // LUSKO: the narrowest pad shows the name alone
        let showClose = service.canClosePad && !isTight && (isHovered || selected)
        return Button {
            service.selectPad(pad.id)
        } label: {
            HStack(spacing: 4) {
                Text(pad.name)
                    .font(.system(size: 12, weight: selected ? .semibold : .medium))  // LUSKO: apps design tab
                    .lineLimit(1)
                    .truncationMode(isTight ? .middle : .tail)  // LUSKO: "Scratchpad 12" keeps its number
                if showClose {
                    Button {
                        requestClose(pad)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(padColor.chromeMuted)  // LUSKO: the paper's own ink
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(text.closePad)
                    .accessibilityLabel(text.closePad)
                }
            }
                .padding(.leading, isTight ? 8 : 10)
                .padding(.trailing, showClose ? 3 : (isTight ? 8 : 10))
                .frame(minWidth: 46, maxWidth: LuskoPadTabFit.width(room: room))  // LUSKO: never wider than the strip
                .fixedSize(horizontal: true, vertical: false)  // LUSKO: each tab at its own width, not an equal share
                .frame(height: 26)
                .foregroundStyle(selected ? padColor.chromeInk : padColor.chromeMuted)  // LUSKO: ink on paper
                .background {
                    // LUSKO: a wash of the paper's own ink, not a blue tint
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(padColor.chromeInk.opacity(selected ? 0.09 : (isHovered ? 0.05 : 0)))
                }
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                hoveredPadID = pad.id
            } else if hoveredPadID == pad.id {
                hoveredPadID = nil
            }
        }
        .contextMenu {
            Button(text.renamePad) { presentRename(pad) }
            Button(text.closePad, role: .destructive) { requestClose(pad) }
                .disabled(!service.canClosePad)
        }
        .accessibilityLabel(pad.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var selectedPad: ScratchpadPad? {
        service.pads.first(where: { $0.id == service.selectedPadID })
    }

    private var dialogTitle: String {
        switch dialog {
        case .rename: return text.renamePad
        case .close: return text.closePad
        case nil: return ""
        }
    }

    private var dialogIsPresented: Binding<Bool> {
        Binding(
            get: { dialog != nil },
            set: { if !$0 { dismissDialog() } }
        )
    }

    private func presentRename(_ pad: ScratchpadPad) {
        renameDraft = pad.name
        dialog = .rename(pad)
        service.setModalInteractionActive(true)
    }

    private func requestClose(_ pad: ScratchpadPad) {
        guard service.canClosePad else { return }
        if !ScratchpadSupport.requiresCloseConfirmation(pad) {
            _ = service.closePad(pad.id)
        } else {
            dialog = .close(pad)
            service.setModalInteractionActive(true)
        }
    }

    private func dismissDialog() {
        dialog = nil
        service.setModalInteractionActive(false)
    }

    /// The editor's text inset, shared with the placeholder overlay below
    /// so the two cannot be moved independently.
    private static let editorInset = NSSize(width: 24, height: 6)  // LUSKO: apps design, a page's margins

    private var editor: some View {
        ZStack {
            editorBody
                .opacity(service.isPreviewing ? 0 : 1)
                .allowsHitTesting(!service.isPreviewing)
                .accessibilityHidden(service.isPreviewing)
                .overlay(alignment: .topLeading) {
                    if isEmpty, !service.isPreviewing {
                        // NSTextView has no placeholder of its own; this sits at
                        // the exact spot of the first line and never takes clicks.
                        Text(text.placeholder)
                            .font(typeface.swiftUIFont(size: textSize))
                            .foregroundStyle(padColor.chromeMuted)  // LUSKO: the paper's own muted ink
                            .padding(.leading,
                                     Self.editorInset.width + PlainTextEditor.lineFragmentPadding)
                            .padding(.top, Self.editorInset.height)
                            .allowsHitTesting(false)
                    }
                }

            if service.isPreviewing {
                MarkdownPreview(blocks: ScratchpadSupport.markdownPreview(service.text),
                                baseSize: textSize,
                                typeface: typeface,
                                taskStates: (done: text.taskDone, notDone: text.taskNotDone),
                                onToggleTask: { service.toggleTask(box: $0) })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    /// The editor for the chosen text format. Markdown keeps today's editor;
    /// rich text is the default.
    @ViewBuilder private var editorBody: some View {
        if isRich {
            RichTextEditor(rich: $service.rich,
                           fontSize: textSize,
                           typeface: typeface,
                           ink: LuskoPadColor.editorText,
                           surface: richSurface,
                           textContainerInset: Self.editorInset,
                           usesFindBar: true,
                           isActive: true,
                           appearance: padColor.forcesDarkAppearance.map { NSAppearance(named: $0 ? .darkAqua : .aqua) } ?? nil,
                           onCreate: { ScratchpadService.shared.registerRichView($0) })
                .onAppear { service.textFormatDidChange() }
        } else {
            PlainTextEditor(text: $service.text,
                            fontSize: textSize,
                            typeface: typeface,  // solar.io 12/10: user's font; default System Light (Regular read as bold)
                            textColor: LuskoPadColor.editorText,  // LUSKO: warm ink, cream in the dark
                            textContainerInset: Self.editorInset,
                            usesFindBar: true,
                            completesTaskBoxes: true,
                            continuesLists: true,
                            onCommandReturn: { service.togglePreview() },
                            isActive: !service.isPreviewing,
                            onCreate: { ScratchpadService.shared.registerTextView($0) })
                .luskoAppearance(padColor)  // LUSKO: caret, selection and text follow the chosen fill
        }
    }

    // LUSKO: apps design, one quiet bar on a wash of the paper's ink: the marks always to hand (they
    // were behind a toggle), the word count, preview and copy, and the rest of the pad's actions in
    // "…" (rename and close the pad, export, clear). Rich text has more marks than fit beside the
    // count, so they get a row of their own above it.
    private var bottomBar: some View {
        VStack(spacing: 6) {
            if isRich {
                ScratchpadFormatBar(style: .pad, luskoTint: padColor.chromeInk.opacity(0.78), surface: richSurface)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(4)
                    .frame(height: 38)
                    .background {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(padColor.chromeInk.opacity(0.06))
                    }
            }
            actionBar
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 14)
    }

    private var actionBar: some View {
        HStack(spacing: 2) {
            if isRich {
                Spacer(minLength: 0)
            } else if service.isPreviewing {
                Spacer(minLength: 0)
            } else {
                ScratchpadFormatBar(style: .pad, luskoTint: padColor.chromeInk.opacity(0.78), surface: richSurface)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !isEmpty {
                Text(LuskoPadWords.label(isRich ? service.rich.string : service.text))
                    .font(.system(size: 11.5))
                    .foregroundStyle(padColor.chromeMuted)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 6)
            }
            Group {
                if !isRich {
                    footerButton(service.isPreviewing ? "pencil" : "eye",
                                 service.isPreviewing ? text.editText : text.previewFormatting,
                                 tint: service.isPreviewing ? LuskoTheme.accent : nil) {
                        service.togglePreview()
                    }
                }
                footerButton(copied ? "checkmark" : "doc.on.doc",
                             copied ? text.copied : text.copyAll,
                             tint: copied ? LuskoTheme.ok : nil) {
                    service.copyAll()
                    withAnimation(.easeOut(duration: 0.15)) { copied = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                        withAnimation(.easeOut(duration: 0.2)) { copied = false }
                    }
                }
            }
            .disabled(isEmpty)
            .opacity(isEmpty ? 0.5 : 1)

            Menu {
                if let selectedPad {
                    Button(text.renamePad) { presentRename(selectedPad) }
                    Button(text.closePad, role: .destructive) { requestClose(selectedPad) }
                        .disabled(!service.canClosePad)
                    Divider()
                }
                Button(text.exportAction) {
                    service.exportText(suggestedName:
                        ScratchpadSupport.exportFileName(title: service.selectedPadName, date: Date()))
                }
                .disabled(isEmpty)
                Button(text.copyAsMarkdown) { service.copyAsMarkdown() }
                    .disabled(isEmpty)
                Button(text.clearAction, role: .destructive) { service.clear() }
                    .disabled(isEmpty)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            // A borderless Menu takes every point its row can spare on macOS
            // 15 (issue #569). Pinned to its label, the marks get the rest.
            .fixedSize()
            .foregroundStyle(padColor.chromeMuted)
            .tint(padColor.chromeMuted)
            .help(text.padActions)
            .accessibilityLabel(text.padActions)
        }
        .padding(4)
        .frame(height: 38)
        .background {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(padColor.chromeInk.opacity(0.06))
        }
    }

    private func footerButton(_ symbol: String,
                              _ label: String,
                              tint: Color? = nil,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(tint ?? padColor.chromeMuted)  // LUSKO: the paper's own ink
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

private enum ScratchpadDialog {
    case rename(ScratchpadPad)
    case close(ScratchpadPad)
}

/// A transparent strip over the header that moves the whole panel when
/// dragged; everything below it stays free for text selection.
private struct ScratchpadDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> DragHandleView {
        DragHandleView()
    }

    func updateNSView(_ nsView: DragHandleView, context: Context) {}

    final class DragHandleView: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

/// An invisible border overlay that gives the borderless panel generous resize
/// hitboxes on all four edges and corners, keeps the resize cursors visible,
/// and enforces the minimum pad size during interactive dragging.
private struct ScratchpadResizeOverlay: NSViewRepresentable {
    func makeNSView(context: Context) -> ResizeBorderOverlayView {
        ResizeBorderOverlayView()
    }

    func updateNSView(_ nsView: ResizeBorderOverlayView, context: Context) {}

    final class ResizeBorderOverlayView: NSView {
        private let borderThickness: CGFloat = 6
        private let cornerSize: CGFloat = 12

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            guard bounds.width > cornerSize * 2, bounds.height > cornerSize * 2 else { return }

            let bottomLeft = NSRect(x: 0, y: 0, width: cornerSize, height: cornerSize)
            let bottomRight = NSRect(x: bounds.maxX - cornerSize, y: 0, width: cornerSize, height: cornerSize)
            let topLeft = NSRect(x: 0, y: bounds.maxY - cornerSize, width: cornerSize, height: cornerSize)
            let topRight = NSRect(x: bounds.maxX - cornerSize, y: bounds.maxY - cornerSize, width: cornerSize, height: cornerSize)

            let left = NSRect(x: 0, y: cornerSize, width: borderThickness, height: bounds.height - cornerSize * 2)
            let right = NSRect(x: bounds.maxX - borderThickness, y: cornerSize, width: borderThickness, height: bounds.height - cornerSize * 2)
            let bottom = NSRect(x: cornerSize, y: 0, width: bounds.width - cornerSize * 2, height: borderThickness)
            let top = NSRect(x: cornerSize, y: bounds.maxY - borderThickness, width: bounds.width - cornerSize * 2, height: borderThickness)

            addCursorRect(left, cursor: .resizeLeftRight)
            addCursorRect(right, cursor: .resizeLeftRight)
            addCursorRect(top, cursor: .resizeUpDown)
            addCursorRect(bottom, cursor: .resizeUpDown)

            addCursorRect(topLeft, cursor: .resizeLeftRight)
            addCursorRect(topRight, cursor: .resizeLeftRight)
            addCursorRect(bottomLeft, cursor: .resizeLeftRight)
            addCursorRect(bottomRight, cursor: .resizeLeftRight)
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            let local = superview != nil ? convert(point, from: superview) : convert(point, from: nil)
            guard bounds.contains(local) else { return nil }

            let isLeft = local.x <= borderThickness
            let isRight = local.x >= bounds.width - borderThickness
            let isBottom = local.y <= borderThickness
            let isTop = local.y >= bounds.height - borderThickness

            let isCornerLeft = local.x <= cornerSize
            let isCornerRight = local.x >= bounds.width - cornerSize
            let isCornerBottom = local.y <= cornerSize
            let isCornerTop = local.y >= bounds.height - cornerSize

            let isCorner = (isCornerLeft && (isCornerTop || isCornerBottom))
                || (isCornerRight && (isCornerTop || isCornerBottom))

            if isLeft || isRight || isBottom || isTop || isCorner {
                return self
            }
            return nil
        }

        private enum ResizeEdge {
            case left, right, top, bottom, topLeft, topRight, bottomLeft, bottomRight
        }

        private func resizeEdge(at point: NSPoint) -> ResizeEdge? {
            let isLeft = point.x <= borderThickness
            let isRight = point.x >= bounds.width - borderThickness
            let isBottom = point.y <= borderThickness
            let isTop = point.y >= bounds.height - borderThickness

            let isCornerLeft = point.x <= cornerSize
            let isCornerRight = point.x >= bounds.width - cornerSize
            let isCornerBottom = point.y <= cornerSize
            let isCornerTop = point.y >= bounds.height - cornerSize

            if isCornerLeft && isCornerTop { return .topLeft }
            if isCornerRight && isCornerTop { return .topRight }
            if isCornerLeft && isCornerBottom { return .bottomLeft }
            if isCornerRight && isCornerBottom { return .bottomRight }

            if isLeft { return .left }
            if isRight { return .right }
            if isTop { return .top }
            if isBottom { return .bottom }

            return nil
        }

        override func mouseDown(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            guard let window, let edge = resizeEdge(at: point) else {
                super.mouseDown(with: event)
                return
            }

            let initialFrame = window.frame
            let initialMouse = NSEvent.mouseLocation
            let minWidth: CGFloat = 280
            let minHeight: CGFloat = 220

            while true {
                guard let nextEvent = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) else { break }
                if nextEvent.type == .leftMouseUp { break }

                let currentMouse = NSEvent.mouseLocation
                let deltaX = currentMouse.x - initialMouse.x
                let deltaY = currentMouse.y - initialMouse.y

                var newFrame = initialFrame

                switch edge {
                case .left:
                    let clampedDeltaX = min(deltaX, initialFrame.width - minWidth)
                    newFrame.origin.x = initialFrame.origin.x + clampedDeltaX
                    newFrame.size.width = initialFrame.width - clampedDeltaX

                case .right:
                    newFrame.size.width = max(minWidth, initialFrame.width + deltaX)

                case .top:
                    newFrame.size.height = max(minHeight, initialFrame.height + deltaY)

                case .bottom:
                    let clampedDeltaY = min(deltaY, initialFrame.height - minHeight)
                    newFrame.origin.y = initialFrame.origin.y + clampedDeltaY
                    newFrame.size.height = initialFrame.height - clampedDeltaY

                case .topLeft:
                    let clampedDeltaX = min(deltaX, initialFrame.width - minWidth)
                    newFrame.origin.x = initialFrame.origin.x + clampedDeltaX
                    newFrame.size.width = initialFrame.width - clampedDeltaX
                    newFrame.size.height = max(minHeight, initialFrame.height + deltaY)

                case .topRight:
                    newFrame.size.width = max(minWidth, initialFrame.width + deltaX)
                    newFrame.size.height = max(minHeight, initialFrame.height + deltaY)

                case .bottomLeft:
                    let clampedDeltaX = min(deltaX, initialFrame.width - minWidth)
                    let clampedDeltaY = min(deltaY, initialFrame.height - minHeight)
                    newFrame.origin.x = initialFrame.origin.x + clampedDeltaX
                    newFrame.size.width = initialFrame.width - clampedDeltaX
                    newFrame.origin.y = initialFrame.origin.y + clampedDeltaY
                    newFrame.size.height = initialFrame.height - clampedDeltaY

                case .bottomRight:
                    let clampedDeltaY = min(deltaY, initialFrame.height - minHeight)
                    newFrame.size.width = max(minWidth, initialFrame.width + deltaX)
                    newFrame.origin.y = initialFrame.origin.y + clampedDeltaY
                    newFrame.size.height = initialFrame.height - clampedDeltaY
                }

                window.setFrame(newFrame, display: true, animate: false)
            }
            ScratchpadService.shared.savePanelSize()  // LUSKO: this loop gets no live-resize callback
        }
    }
}

/// A selectable native preview. NSTextView keeps Markdown links interactive in
/// the nonactivating scratchpad panel, where SwiftUI's Text link handling does
/// not receive clicks reliably.
/// Shared with the island's page, which shows the same formatted reading.
struct MarkdownPreview: NSViewRepresentable {
    let blocks: [ScratchpadMarkdownBlock]
    var baseSize: CGFloat = PlainTextEditor.defaultFontSize
    /// The user's chosen font; bold, italic and code spans are built on top of it.
    var typeface = ScratchpadFont()
    /// How a task's checkbox tells VoiceOver it is done or not.
    let taskStates: (done: String, notDone: String)
    /// Called with the text offset of the box whose checkbox is clicked; the
    /// owner edits the text, and the preview follows from it.
    var onToggleTask: ((Int) -> Void)?

    func makeNSView(context: Context) -> NSScrollView {
        // The same text view `scrollableTextView()` makes, as the subclass that
        // answers a click on a checkbox and points its cursor at it.
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let textView = TaskPreviewTextView(frame: NSRect(origin: .zero, size: scroll.contentSize))
        textView.minSize = NSSize(width: 0, height: scroll.contentSize.height)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: scroll.contentSize.width, height: CGFloat.greatestFiniteMagnitude)
        scroll.documentView = textView
        textView.onToggleTask = onToggleTask
        textView.delegate = context.coordinator
        textView.drawsBackground = false
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.textContainerInset = NSSize(width: 7, height: 2)
        textView.linkTextAttributes = [.foregroundColor: NSColor.controlAccentColor]
        context.coordinator.show(blocks, base: baseSize, typeface: typeface, taskStates: taskStates, in: textView)
        return scroll
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let textView = nsView.documentView as? NSTextView else { return }
        context.coordinator.onToggleTask = onToggleTask
        (textView as? TaskPreviewTextView)?.onToggleTask = onToggleTask
        context.coordinator.show(blocks, base: baseSize, typeface: typeface, taskStates: taskStates, in: textView)
    }

    func makeCoordinator() -> Coordinator {
        let coordinator = Coordinator()
        coordinator.onToggleTask = onToggleTask
        return coordinator
    }

    /// Where a list item's text starts, which is where the items nested under
    /// it start. `indented` marks an item placed by paragraph indents, a task
    /// or an item under one, rather than by the leading spaces bullets use.
    private struct ListLevel {
        let column: CGFloat
        let indented: Bool
    }

    private static func rendered(_ blocks: [ScratchpadMarkdownBlock],
                                 base: CGFloat,
                                 typeface: ScratchpadFont,
                                 taskStates: (done: String, notDone: String)) -> NSAttributedString {
        let result = NSMutableAttributedString()
        // The latest item at each depth of the list being drawn.
        var levels: [ListLevel] = []
        for (index, block) in blocks.enumerated() {
            if index > 0 {
                let sameContainer = block.containerID != nil
                    && block.containerID == blocks[index - 1].containerID
                result.append(NSAttributedString(string: sameContainer ? "\n" : "\n\n"))
                if !sameContainer { levels = [] }
            }
            result.append(rendered(block, base: base, typeface: typeface, taskStates: taskStates, levels: &levels))
        }
        return result
    }

    private static func rendered(_ block: ScratchpadMarkdownBlock,
                                 base: CGFloat,
                                 typeface: ScratchpadFont,
                                 taskStates: (done: String, notDone: String),
                                 levels: inout [ListLevel]) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 2
        var font = typeface.nsFont(size: base)  // matches the editor
        var color = NSColor.labelColor
        var prefix = ""
        var marker = ""
        var listDepth = 0
        var checkbox: (checked: Bool, box: Int)?
        let boxSize = base + 3
        var text = block.text
        text.presentationIntent = nil

        switch block.kind {
        case .heading(let level):
            // Steps above the body rather than fixed points, so the
            // document keeps its shape at whatever size the pad is set to.
            let size: CGFloat = base + (level == 1 ? 5 : (level == 2 ? 3 : 1))
            font = typeface.nsFont(size: size, weight: .semibold)
        case .unorderedListItem(let depth):
            listDepth = depth
            marker = "• "
        case .taskListItem(let depth, let checked, let box):
            listDepth = depth
            checkbox = (checked, box)
            if checked { color = .secondaryLabelColor }
        case .orderedListItem(let ordinal, let depth):
            listDepth = depth
            marker = "\(ordinal). "
        case .quote(let depth):
            prefix = String(repeating: "  ", count: depth - 1) + "▏ "
            color = .secondaryLabelColor
        case .code:
            // A point under the body, as inline code is, since monospace
            // reads larger than the system face at the same size.
            font = .monospacedSystemFont(ofSize: base - 1, weight: .regular)
        case .thematicBreak:
            text = AttributedString(String(repeating: "─", count: 24))
            color = .secondaryLabelColor
        case .paragraph:
            break
        }

        // A list inside a quote keeps the quote's bar and colour ahead of
        // its own marker.
        let quote = block.quoteDepth > 0 ? String(repeating: "  ", count: block.quoteDepth - 1) + "▏ " : ""
        if block.quoteDepth > 0 { color = .secondaryLabelColor }
        var quoteGap: CGFloat = 0
        if listDepth > 0 {
            func width(_ string: String) -> CGFloat { (string as NSString).size(withAttributes: [.font: font]).width }
            // The items above this one. A list can open below depth 1, as
            // `- - [ ] a` does; the levels it skips hold no text, so each
            // takes two spaces, as bullets do, and the item still lands at
            // its own depth for its siblings to find.
            levels = Array(levels.prefix(listDepth - 1))
            while levels.count < listDepth - 1 {
                let above = levels.last ?? ListLevel(column: width(quote), indented: false)
                levels.append(ListLevel(column: above.column + width("  "), indented: above.indented))
            }
            let parent = levels.last
            if checkbox != nil || parent?.indented == true {
                // As in Notes, a task's circle, or an item under a task, sits
                // under its parent's text, and a task's wrapped lines hang
                // under its own text rather than under the circle. A quote's
                // bar can be wider than a parent's marker, and then the item
                // starts after the bar.
                let lead = max(parent?.column ?? 0, width(quote))
                let column = lead + (checkbox != nil ? boxSize + width(" ") : width(marker))
                if quote.isEmpty { paragraph.firstLineHeadIndent = lead } else { quoteGap = lead - width(quote) }
                paragraph.headIndent = checkbox != nil ? column : lead
                prefix = quote + marker
                levels.append(ListLevel(column: column, indented: true))
            } else {
                prefix = quote + String(repeating: "  ", count: listDepth - 1) + marker
                levels.append(ListLevel(column: width(prefix), indented: false))
            }
        }

        let result = NSMutableAttributedString()
        if !prefix.isEmpty {
            result.append(NSAttributedString(string: prefix, attributes: [
                .font: font,
                .foregroundColor: NSColor.secondaryLabelColor,
                .paragraphStyle: paragraph
            ]))
            // The quote's bar stays at the line's start, so a nested item
            // in a quote reaches its column by widening the space after it.
            if quoteGap > 0 {
                result.addAttribute(.kern, value: quoteGap,
                                    range: NSRange(location: (quote as NSString).length - 1, length: 1))
            }
        }

        let content = NSMutableAttributedString(attributedString: NSAttributedString(text))
        let fullRange = NSRange(location: 0, length: content.length)
        content.removeAttribute(NSAttributedString.Key("NSPresentationIntent"), range: fullRange)
        content.addAttributes([
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ], range: fullRange)
        if block.kind == .code {
            content.addAttribute(.backgroundColor,
                                 value: NSColor.labelColor.withAlphaComponent(0.07),
                                 range: fullRange)
        }
        if let checkbox {
            // The glyph is a link, so a click on it reaches the coordinator.
            let attachment = TaskBoxAttachment(checked: checkbox.checked, size: boxSize,
                                               description: checkbox.checked ? taskStates.done : taskStates.notDone)
            let box = NSMutableAttributedString(attachment: attachment)
            box.append(NSAttributedString(string: " "))
            box.addAttributes([
                .font: font,
                .paragraphStyle: paragraph,
                .link: URL(string: "\(ScratchpadSupport.taskScheme)://\(checkbox.box)") as Any
            ], range: NSRange(location: 0, length: box.length))
            result.append(box)
            if case .taskListItem(_, true, _) = block.kind {
                content.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: fullRange)
            }
        }
        applyInlineFormatting(to: content, baseFont: font)
        result.append(content)
        return result
    }

    private static func applyInlineFormatting(to content: NSMutableAttributedString,
                                              baseFont: NSFont) {
        let fullRange = NSRange(location: 0, length: content.length)
        var intents: [(InlinePresentationIntent, NSRange)] = []
        content.enumerateAttribute(.inlinePresentationIntent, in: fullRange) { value, range, _ in
            guard let rawValue = (value as? NSNumber)?.uintValue else { return }
            intents.append((InlinePresentationIntent(rawValue: rawValue), range))
        }

        for (intent, range) in intents {
            var font = intent.contains(.code)
                ? NSFont.monospacedSystemFont(ofSize: max(9, baseFont.pointSize - 1), weight: .regular)
                : baseFont
            if intent.contains(.stronglyEmphasized) {
                font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
            }
            if intent.contains(.emphasized) {
                font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
            }
            content.addAttribute(.font, value: font, range: range)
            if intent.contains(.code) {
                content.addAttribute(.backgroundColor,
                                     value: NSColor.labelColor.withAlphaComponent(0.07),
                                     range: range)
            }
            if intent.contains(.strikethrough) {
                content.addAttribute(.strikethroughStyle,
                                     value: NSUnderlineStyle.single.rawValue,
                                     range: range)
            }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var onToggleTask: ((Int) -> Void)?
        /// What the reading was last drawn from. Every render makes new
        /// checkbox attachments, and two attachments never compare equal, so
        /// the drawn text cannot tell an unchanged reading from a new one;
        /// replacing it on every view update would drop its selection.
        private var shown: (blocks: [ScratchpadMarkdownBlock], base: CGFloat, typeface: ScratchpadFont,
                            done: String, notDone: String)?

        func show(_ blocks: [ScratchpadMarkdownBlock], base: CGFloat, typeface: ScratchpadFont,
                  taskStates: (done: String, notDone: String), in textView: NSTextView) {
            if let shown, shown.blocks == blocks, shown.base == base, shown.typeface == typeface,
               shown.done == taskStates.done, shown.notDone == taskStates.notDone { return }
            shown = (blocks, base, typeface, taskStates.done, taskStates.notDone)
            textView.textStorage?.setAttributedString(
                MarkdownPreview.rendered(blocks, base: base, typeface: typeface, taskStates: taskStates))
        }

        func textView(_ textView: NSTextView,
                      clickedOnLink link: Any,
                      at charIndex: Int) -> Bool {
            guard let url = link as? URL else { return false }
            if url.scheme == ScratchpadSupport.taskScheme {
                if let box = url.host.flatMap(Int.init) { onToggleTask?(box) }
                return true
            }
            return NSWorkspace.shared.open(url)
        }
    }
}

/// A task's checkbox as Notes draws its checklist: an empty ring, filled
/// with the accent colour and a check once the task is done. The system
/// colours resolve as the box is drawn, so it follows the light or dark
/// appearance, and `description` names which of the two it is.
final class TaskBoxAttachment: NSTextAttachment {
    let checked: Bool

    init(checked: Bool, size: CGFloat, description: String) {
        self.checked = checked
        super.init(data: nil, ofType: nil)
        // A palette lays a colour's alpha over the ring's own, which leaves
        // tertiary label at a faint 7%; hierarchical draws it as Notes does.
        let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: .regular)
            .applying(checked
                ? NSImage.SymbolConfiguration(paletteColors: [.white, .controlAccentColor])
                : NSImage.SymbolConfiguration(hierarchicalColor: .tertiaryLabelColor))
        let symbol = NSImage(systemSymbolName: checked ? "checkmark.circle.fill" : "circle",
                             accessibilityDescription: description)?
            .withSymbolConfiguration(configuration)
        symbol?.isTemplate = false
        image = symbol
        bounds = CGRect(x: 0, y: -(size * 0.2), width: size, height: size)
    }

    required init?(coder: NSCoder) { nil }
}

/// The preview's text view: a click on a checkbox toggles its task, and the
/// pointer over one becomes a hand, as over any button of the island.
final class TaskPreviewTextView: NSTextView {
    var onToggleTask: ((Int) -> Void)?
    private var pointerArea: NSTrackingArea?
    /// Kept while their boxes stay, so the one VoiceOver is on lives on.
    private var boxElements: [Int: BoxElement] = [:]
    /// A link element of the text view asks the view for its children to
    /// answer its own attributes, so that inner call gets the plain list.
    private var listingChildren = false

    /// A task's checkbox as VoiceOver meets it: named by its task, valued by
    /// whether it is done, and pressed as a click on it is.
    private final class BoxElement: NSAccessibilityElement {
        weak var view: TaskPreviewTextView?
        var box = 0
        var character = 0

        init(view: TaskPreviewTextView) {
            self.view = view
            super.init()
            setAccessibilityRole(.checkBox)
            setAccessibilityParent(view)
            setAccessibilityElement(true)
        }

        override func accessibilityFrame() -> NSRect {
            view?.firstRect(forCharacterRange: NSRange(location: character, length: 1), actualRange: nil) ?? .zero
        }

        override func accessibilityPerformPress() -> Bool {
            guard let toggle = view?.onToggleTask else { return false }
            toggle(box)
            return true
        }
    }

    /// The text view offers a box only as a link named by the attachment's
    /// object replacement character, so the box's link leaves the children
    /// and the box stands there as a checkbox of its own.
    override func accessibilityChildren() -> [Any]? {
        let children = super.accessibilityChildren() ?? []
        guard !listingChildren, let storage = textStorage else { return children }
        listingChildren = true
        defer { listingChildren = false }
        let text = storage.string as NSString
        var boxes: [BoxElement] = []
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard let attachment = value as? TaskBoxAttachment,
                  let url = storage.attribute(.link, at: range.location, effectiveRange: nil) as? URL,
                  url.scheme == ScratchpadSupport.taskScheme, let box = url.host.flatMap(Int.init) else { return }
            let element = boxElements[box] ?? BoxElement(view: self)
            let line = text.paragraphRange(for: range)
            let task = NSRange(location: range.upperBound, length: line.upperBound - range.upperBound)
            element.box = box
            element.character = range.location
            element.setAccessibilityLabel(text.substring(with: task).trimmingCharacters(in: .whitespacesAndNewlines))
            element.setAccessibilityValue(attachment.checked ? 1 : 0)
            element.setAccessibilityValueDescription(attachment.image?.accessibilityDescription)
            boxes.append(element)
        }
        boxElements = Dictionary(boxes.map { ($0.box, $0) }, uniquingKeysWith: { first, _ in first })
        return children.filter {
            ($0 as? NSAccessibilityElement)?.accessibilityURL()?.scheme != ScratchpadSupport.taskScheme
        } + boxes
    }

    /// The text offset of the box whose checkbox is under `point`.
    private func taskBox(at point: NSPoint) -> Int? {
        guard let layout = layoutManager, let container = textContainer, let storage = textStorage,
              storage.length > 0 else { return nil }
        let origin = textContainerOrigin
        let inContainer = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        let glyph = layout.glyphIndex(for: inContainer, in: container, fractionOfDistanceThroughGlyph: nil)
        guard glyph < layout.numberOfGlyphs,
              layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).contains(inContainer)
        else { return nil }
        let character = layout.characterIndexForGlyph(at: glyph)
        guard let url = storage.attribute(.link, at: character, effectiveRange: nil) as? URL,
              url.scheme == ScratchpadSupport.taskScheme else { return nil }
        return url.host.flatMap(Int.init)
    }

    override func mouseDown(with event: NSEvent) {
        if let box = taskBox(at: convert(event.locationInWindow, from: nil)) {
            onToggleTask?(box)
        } else {
            super.mouseDown(with: event)
        }
    }

    /// NSTextView puts its text cursor back on every move over selectable
    /// text, past any cursor rect, so the pointer is set here instead, as the
    /// pointer moves and when it enters.
    private func pointer(for event: NSEvent) -> Bool {
        guard taskBox(at: convert(event.locationInWindow, from: nil)) != nil else { return false }
        NSCursor.pointingHand.set()
        return true
    }

    override func cursorUpdate(with event: NSEvent) {
        if !pointer(for: event) { super.cursorUpdate(with: event) }
    }

    override func mouseMoved(with event: NSEvent) {
        if !pointer(for: event) { super.mouseMoved(with: event) }
    }

    /// AppKit asks again whenever the view's geometry changes, so the area
    /// added last time goes before the next one, or they pile up and each
    /// pointer move runs the hit test once per area.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pointerArea { removeTrackingArea(pointerArea) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        pointerArea = area
    }
}
