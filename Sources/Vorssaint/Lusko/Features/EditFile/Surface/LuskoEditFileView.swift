// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Edit File's picture window. The picture takes the room; every function is a named row in one column beside it, and opens
// its few controls in place. What the copy will be, and the one amber button that saves it, stay at the bottom of that
// column. The canvas is the screenshot editor's own (`ScreenshotEditorView`, `luskoCanvasOnly`). APP-ONLY.

import SwiftUI

struct LuskoEditFileView: View {
    @ObservedObject var session: LuskoEditFileSession
    @ObservedObject var model: ScreenshotEditorModel
    let controller: ScreenshotEditorController
    @ObservedObject private var l10n = L10n.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scroll = LuskoEditFileScroll()
    @State private var shareAnchor = LuskoEditFileAnchor.Box()

    static let columnWidth: CGFloat = 320
    private var words: LuskoEditFileStrings { LuskoEditFileStrings(language: l10n.language) }

    var body: some View {
        VStack(spacing: 0) {
            topBar
                .zIndex(1)
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    ScreenshotEditorView(model: model, controller: controller, luskoCanvasOnly: true)
                        .allowsHitTesting(!session.isWorking)
                        .accessibilityLabel(session.source.lastPathComponent)
                        .overlay { LuskoEditFileBrushSize(brush: session.brush) }
                        .overlay { if session.isComparing, !session.showsOriginalInPlace { original } }
                        .overlay(alignment: .top) { if session.offer != nil { offer } }
                    footLine
                        .frame(height: 48)
                }
                .background(LuskoTheme.sunk, ignoresSafeAreaEdges: [])
                Rectangle().fill(LuskoTheme.hairline).frame(width: 1)
                column
                    .frame(width: Self.columnWidth)
            }
        }
        .background(LuskoTheme.window)
        .background(LuskoTallTitleBar())
        .luskoChrome()
        .ignoresSafeArea()
        .dropDestination(for: URL.self) { urls, _ in
            LuskoEditFileService.shared.open(urls)
            return true
        }
    }

    /// The picture as it was opened, when it is not the size of the one being edited: whole, as large as the window lets it
    /// be, where this one was.
    private var original: some View {
        GeometryReader { room in
            let picture = CGSize(width: session.opened.width, height: session.opened.height)
            let zoom = min(1, max(room.size.width - 28, 80) / picture.width, max(room.size.height - 28, 80) / picture.height)
            Image(decorative: session.opened, scale: 1)
                .resizable()
                .interpolation(.high)
                .frame(width: picture.width * zoom, height: picture.height * zoom)
                // The canvas's own, so nothing but the picture seems to change.
                .shadow(color: LuskoTheme.cardShadow.opacity(0.30), radius: 24, y: 10)
                .shadow(color: LuskoTheme.cardShadow.opacity(0.18), radius: 3, y: 1)
                .position(x: room.size.width / 2, y: room.size.height / 2)
        }
        .background(LuskoTheme.sunk)
        .clipped()
        .accessibilityHidden(true)
    }

    /// Asked over the picture, when the copy opened was saved with marks that can be moved again.
    private var offer: some View {
        VStack(spacing: 8) {
            Text(words.savedWithMarks)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(LuskoTheme.ink)
                .multilineTextAlignment(.center)
            HStack(spacing: 8) {
                Button(words.startFromThis) { session.startFromCopy() }
                    .buttonStyle(LuskoEditFileButtonStyle(kind: .plain, height: 40, fills: false))
                Button(words.keepEditing) { session.keepEditing() }
                    .buttonStyle(LuskoEditFileButtonStyle(kind: .strong, height: 40, fills: false))
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: LuskoTheme.cardRadius, style: .continuous).fill(LuskoTheme.surface))
        .overlay(RoundedRectangle(cornerRadius: LuskoTheme.cardRadius, style: .continuous).strokeBorder(LuskoTheme.line, lineWidth: 1))
        .shadow(color: LuskoTheme.cardShadow.opacity(0.3), radius: 16, y: 6)
        .padding(16)
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: 8) {
            Color.clear.frame(width: LuskoCaptureEditorLayout.lightsWidth - 8, height: 1)
            Text(session.source.lastPathComponent)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(LuskoTheme.ink)
                .lineLimit(1)
                .truncationMode(.middle)
            Text(verbatim: "\(model.baseImage.width) × \(model.baseImage.height)")
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(LuskoTheme.muted)
                .lineLimit(1)
                .fixedSize()
            Spacer(minLength: 12)
            Button { session.printPicture() } label: { Image(systemName: "printer") }
                .help(LuskoCaptureEditorStrings.withShortcut(words.printIt, "⌘P"))
                .accessibilityLabel(words.printIt)
            Button { if let anchor = shareAnchor.view { session.share(from: anchor) } } label: { Image(systemName: "square.and.arrow.up") }
                .background(LuskoEditFileAnchor(box: shareAnchor))
                .help(words.shareIt)
                .accessibilityLabel(words.shareIt)
            Button { session.startOver() } label: { Label(words.startOver, systemImage: "arrow.counterclockwise") }
                .disabled(!session.isChanged)
                .help(words.startOverHelp)
            Button { session.undo() } label: { Label(words.undo, systemImage: "arrow.uturn.backward") }
                .disabled(!model.canUndo)
                .help(LuskoCaptureEditorStrings.withShortcut(words.undo, "⌘Z"))
            Button { session.redo() } label: { Label(words.redo, systemImage: "arrow.uturn.forward") }
                .disabled(!model.canRedo)
                .help(LuskoCaptureEditorStrings.withShortcut(words.redo, "⇧⌘Z"))
        }
        .buttonStyle(LuskoEditFileButtonStyle(kind: .bare, height: 36, fills: false))
        .padding(.trailing, 12)
        .frame(height: LuskoCaptureEditorLayout.barHeight)
        .background(LuskoWindowDragArea())
        .overlay(alignment: .bottom) { Rectangle().fill(LuskoTheme.hairline).frame(height: 1) }
    }

    // MARK: Under the picture

    private var hint: String? {
        switch session.openTool {
        case .crop: return words.cropHint
        case .retouch: return words.eraseHint
        case .marks:
            guard model.tool != .select else { return nil }
            switch model.tool {
            case .text: return words.textHint
            case .pixelate: return words.blurHint
            case .freehand: return words.penHint
            case .counter: return words.numberHint
            case .sticker: return words.stickerHint
            case .spotlight: return words.spotlightHint
            case .redact: return words.coverHint
            default: return words.marksHint
            }
        default: return nil
        }
    }

    private var footLine: some View {
        HStack(spacing: 8) {
            HStack(spacing: 0) {
                zoomButton("minus", words.zoomOut) { model.adjustZoom(by: 0.8) }
                zoomButton("arrow.up.left.and.down.right.and.arrow.up.right.and.down.left", words.zoomFit) { model.zoomOverride = nil }
                zoomButton("plus", words.zoomIn) { model.adjustZoom(by: 1.25) }
            }
            .fixedSize()
            // The room between is shared with the button on the right, which has a shorter form for a narrow window.
            ZStack {
                Color.clear
                if session.isErasing {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(words.erasing).foregroundStyle(LuskoTheme.ink)
                        Button(words.cancel) { session.cancelErase() }
                            .buttonStyle(LuskoEditFileButtonStyle(kind: .plain, height: 36, fills: false))
                            .help(LuskoCaptureEditorStrings.withShortcut(words.cancel, "Esc"))
                    }
                } else if session.isComparing {
                    Text(words.originalShown).foregroundStyle(LuskoTheme.ink)
                } else if let notice = session.notice {
                    Label(notice, systemImage: "info.circle").foregroundStyle(LuskoTheme.ink)
                } else if let hint {
                    Text(hint).foregroundStyle(LuskoTheme.ink2)
                }
            }
            .font(.system(size: 12.5))
            .lineLimit(2)
            .minimumScaleFactor(0.85)
            .multilineTextAlignment(.center)
            .transition(.opacity)
            LuskoEditFileOriginalButton(session: session, model: model, words: words)
        }
        .padding(.horizontal, 10)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: session.notice)
    }

    private func zoomButton(_ symbol: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 36, height: 36)
        }
        .buttonStyle(LuskoEditFileButtonStyle(kind: .bare, height: 36, fills: false, padding: 0))
        .help(title)
        .accessibilityLabel(title)
    }

    // MARK: The column

    private var column: some View {
        VStack(spacing: 0) {
            ScrollViewReader { scroller in
                ScrollView {
                    // Tight enough that all nine fit beside the picture on a small screen.
                    VStack(spacing: 2) {
                        ForEach(LuskoEditFileTool.allCases, id: \.self) { tool in
                            LuskoEditFileRow(tool: tool, title: words.name(tool), isOpen: session.openTool == tool,
                                             isRunning: session.runningTool == tool, choose: { session.choose(tool) }) {
                                controls(for: tool)
                            }
                            .luskoRevealed(as: tool)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: session.openTool)
                }
                .scrollBounceBehavior(.basedOnSize)
                // macOS 26 draws scrolled rows on up into the title bar.
                .clipped()
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { scroll.room = $0 }
                .onAppear { (scroll.scroller, scroll.animates) = (scroller, !reduceMotion) }
                .onChange(of: session.openTool) { _, tool in if let tool { scroll.reveal(tool) } }
                .environment(\.luskoEditFileScroll, scroll)
            }
            if let phase = session.batch {
                LuskoEditFileBatchPanel(session: session, phase: phase, words: words)
            } else {
                LuskoEditFileCopyPanel(session: session, words: words)
            }
        }
    }

    @ViewBuilder
    private func controls(for tool: LuskoEditFileTool) -> some View {
        switch tool {
        case .crop: LuskoEditFileCropControls(session: session, model: model, words: words)
        case .turn: LuskoEditFileTurnControls(session: session, words: words)
        case .resize: LuskoEditFileResizeControls(session: session, model: model, words: words)
        case .light: LuskoEditFileLightControls(session: session, words: words)
        case .filters: LuskoEditFileFilterControls(session: session, words: words)
        case .retouch: LuskoEditFileRetouchControls(session: session, words: words)
        case .background: LuskoEditFileBackgroundControls(session: session, words: words, colors: FeatureStrings.screenshot(l10n.language))
        case .marks: LuskoEditFileMarkControls(session: session, model: model, words: words, colors: FeatureStrings.screenshot(l10n.language))
        case .improve: EmptyView()
        }
    }
}

// MARK: - A function

private struct LuskoEditFileRow<Controls: View>: View {
    let tool: LuskoEditFileTool
    let title: String
    let isOpen: Bool
    let isRunning: Bool
    let choose: () -> Void
    @ViewBuilder let controls: () -> Controls
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    private var symbol: String {
        switch tool {
        case .crop: return "crop"
        case .turn: return "rotate.right"
        case .resize: return "arrow.up.left.and.arrow.down.right"
        case .improve: return "wand.and.rays"
        case .light: return "sun.max"
        case .filters: return "camera.filters"
        case .retouch: return "bandage"
        case .background: return "person.and.background.dotted"
        case .marks: return "arrow.up.right"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Button(action: choose) {
                HStack(spacing: 12) {
                    Image(systemName: symbol)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(isOpen ? LuskoTheme.accentInk : LuskoTheme.ink2)
                        .frame(width: 22)
                    Text(title)
                        .font(.system(size: 13.5, weight: isOpen ? .semibold : .medium))
                        .foregroundStyle(LuskoTheme.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 4)
                    if isRunning {
                        ProgressView().controlSize(.small)
                    } else if !tool.isOneClick {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(LuskoTheme.muted)
                            .rotationEffect(.degrees(isOpen ? 90 : 0))
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 44)
                .background(RoundedRectangle(cornerRadius: LuskoTheme.groupRadius, style: .continuous)
                    .fill(hovering && !isOpen ? LuskoTheme.well : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .luskoFocusRing(RoundedRectangle(cornerRadius: LuskoTheme.groupRadius, style: .continuous))
            .onHover { hovering = $0 }
            .accessibilityLabel(title)
            .accessibilityAddTraits(isOpen ? .isSelected : [])
            if isOpen {
                controls()
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
                    .padding(.bottom, 12)
                    .transition(.opacity)
            }
        }
        .background {
            if isOpen {
                RoundedRectangle(cornerRadius: LuskoTheme.groupRadius, style: .continuous).fill(LuskoTheme.surface)
                    .overlay(RoundedRectangle(cornerRadius: LuskoTheme.groupRadius, style: .continuous)
                        .strokeBorder(LuskoTheme.hairline, lineWidth: 1))
            }
        }
    }
}

// MARK: - Controls

private struct LuskoEditFileCropControls: View {
    @ObservedObject var session: LuskoEditFileSession
    @ObservedObject var model: ScreenshotEditorModel
    let words: LuskoEditFileStrings

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LuskoEditFileGrid(columns: 3, items: LuskoEditFileCropShape.allCases) { shape in
                Button { session.cropShape = shape } label: { Text(words.name(shape)) }
                    .buttonStyle(LuskoEditFileButtonStyle(kind: .choice(session.cropShape == shape), height: 40, padding: 4))
            }
            HStack(spacing: 8) {
                Button(words.cancel) { session.cancelCrop() }
                    .buttonStyle(LuskoEditFileButtonStyle(kind: .plain))
                Button(words.cropApply) { session.applyCrop() }
                    .buttonStyle(LuskoEditFileButtonStyle(kind: .strong))
                    .disabled(session.pendingCrop == nil)
            }
            if let draft = session.pendingCrop {
                Text(verbatim: "\(Int(draft.width)) × \(Int(draft.height))")
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(LuskoTheme.muted)
                    .frame(maxWidth: .infinity)
            }
            Rectangle().fill(LuskoTheme.hairline).frame(height: 1).padding(.vertical, 4)
            LuskoEditFileLeanControls(session: session, words: words)
        }
    }
}

private struct LuskoEditFileTurnControls: View {
    @ObservedObject var session: LuskoEditFileSession
    let words: LuskoEditFileStrings

    private func symbol(_ turn: LuskoEditFileTurn) -> String {
        switch turn {
        case .left: return "rotate.left"
        case .right: return "rotate.right"
        case .flipSideways: return "arrow.left.and.right.righttriangle.left.righttriangle.right"
        case .flipUpDown: return "arrow.up.and.down.righttriangle.up.righttriangle.down"
        }
    }

    var body: some View {
        LuskoEditFileGrid(columns: 2, items: LuskoEditFileTurn.allCases) { turn in
            Button { session.turn(turn) } label: {
                VStack(spacing: 5) {
                    Image(systemName: symbol(turn)).font(.system(size: 16, weight: .medium))
                    Text(words.name(turn))
                }
            }
            .buttonStyle(LuskoEditFileButtonStyle(kind: .plain, height: 60))
        }
        .disabled(session.isWorking)
    }
}

private struct LuskoEditFileResizeControls: View {
    @ObservedObject var session: LuskoEditFileSession
    @ObservedObject var model: ScreenshotEditorModel
    let words: LuskoEditFileStrings
    @State private var width = ""
    @State private var height = ""
    @FocusState private var focus: Side?

    private enum Side { case width, height }

    private var typed: LuskoPixelSize? {
        guard let w = Int(width), let h = Int(height), w > 0, h > 0 else { return nil }
        return LuskoPixelSize(width: w, height: h)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LuskoEditFileGrid(columns: 3, items: [75.0, 50, 25]) { percent in
                let size = LuskoImageOps.resized(session.pixelSize, edit: .percent(percent), lockAspect: true)
                Button { session.resize(to: size, share: percent / 100) } label: {
                    VStack(spacing: 2) {
                        Text(words.percent(Int(percent))).font(.system(size: 13, weight: .semibold))
                        Text(verbatim: "\(size.width) × \(size.height)")
                            .font(.system(size: 10.5).monospacedDigit())
                            .foregroundStyle(LuskoTheme.muted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                .buttonStyle(LuskoEditFileButtonStyle(kind: .plain, height: 48, padding: 4))
            }
            Text(words.exactSize).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted)
            HStack(spacing: 6) {
                field($width, .width, words.width)
                Text(verbatim: "×").foregroundStyle(LuskoTheme.muted)
                field($height, .height, words.height)
                Button(words.resizeApply, action: apply)
                    .buttonStyle(LuskoEditFileButtonStyle(kind: .strong, height: 40))
                    .disabled(typed == nil || typed == session.pixelSize)
            }
        }
        .disabled(session.isWorking)
        .onAppear(perform: showSize)
        .onChange(of: session.pixelSize) { showSize() }
    }

    private func field(_ text: Binding<String>, _ side: Side, _ title: String) -> some View {
        TextField(title, text: text)
            .textFieldStyle(.plain)
            .labelsHidden()
            .font(.system(size: 13).monospacedDigit())
            .multilineTextAlignment(.center)
            .focused($focus, equals: side)
            .frame(height: 38)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: LuskoTheme.rowRadius, style: .continuous).fill(LuskoTheme.window))
            .overlay(RoundedRectangle(cornerRadius: LuskoTheme.rowRadius, style: .continuous)
                .strokeBorder(focus == side ? LuskoTheme.accent : LuskoTheme.line, lineWidth: focus == side ? 1.5 : 1))
            .onChange(of: text.wrappedValue) { follow(side) }
            .onSubmit(apply)
            .accessibilityLabel(title)
    }

    /// The side being typed leads and the other follows, so the picture never stretches.
    private func follow(_ side: Side) {
        guard focus == side, let value = Int(side == .width ? width : height), value > 0 else { return }
        let size = LuskoImageOps.resized(session.pixelSize, edit: side == .width ? .width(value) : .height(value), lockAspect: true)
        if side == .width { height = String(size.height) } else { width = String(size.width) }
    }

    private func apply() {
        guard let value = Int(focus == .height ? height : width), value > 0 else { return showSize() }
        // Worked out again, so a number past the limits becomes the largest size allowed.
        session.resize(to: LuskoImageOps.resized(session.pixelSize, edit: focus == .height ? .height(value) : .width(value), lockAspect: true))
        focus = nil
        showSize()
    }

    private func showSize() {
        width = String(session.pixelSize.width)
        height = String(session.pixelSize.height)
    }
}

// MARK: - The copy

private struct LuskoEditFileCopyPanel: View {
    @ObservedObject var session: LuskoEditFileSession
    let words: LuskoEditFileStrings
    @State private var more = false

    private static let extra = LuskoEditFileFormat.more(writable: LuskoEditFileFormat.writableTypes)
    /// What is behind More stays in sight while it is what will happen.
    private var isHeldOpen: Bool { session.limit != .none || !LuskoEditFileFormat.common.contains(session.format) }

    private var size: String {
        guard let bytes = session.copyBytes else { return "" }
        return words.about(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(words.fileType).font(.system(size: 12.5, weight: .medium)).foregroundStyle(LuskoTheme.ink)
                Spacer()
                Text(size).font(.system(size: 12).monospacedDigit()).foregroundStyle(LuskoTheme.muted)
            }
            types(LuskoEditFileFormat.common, columns: 3)
            if more || isHeldOpen {
                types(Self.extra, columns: max(1, Self.extra.count))
                HStack {
                    Text(words.sizeLimit).font(.system(size: 12.5, weight: .medium)).foregroundStyle(LuskoTheme.ink)
                    Spacer()
                    Picker(words.sizeLimit, selection: $session.limit) {
                        ForEach(LuskoEditFileLimit.allCases, id: \.self) { Text(words.name($0)).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .controlSize(.large)
                }
            }
            if !isHeldOpen {
                link(more ? words.fewerTypes : words.moreTypes) { more.toggle() }
            }
            if let fit = session.fitNote { note(fit) }
            Group {
                if session.isSeeThrough, !session.format.keepsSeeThrough {
                    note(words.savedWhite(session.format))
                } else if session.format.hasQuality {
                    VStack(spacing: 0) {
                        Slider(value: $session.quality, in: LuskoEditFilePicture.qualityRange)
                            .labelsHidden()
                            .accessibilityLabel(words.quality)
                        HStack {
                            Text(words.smallerFile)
                            Spacer()
                            Text(words.bestQuality)
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(LuskoTheme.muted)
                        .accessibilityHidden(true)
                    }
                } else {
                    note(words.note(session.format))
                }
            }
            .frame(height: 40)
            Button { session.save() } label: { Text(session.isSaving ? words.saving : words.saveCopy) }
                .buttonStyle(LuskoEditFileButtonStyle(kind: .primary, height: 46))
                .disabled(session.isSaving)
                .help(LuskoCaptureEditorStrings.withShortcut(words.saveCopy, "⌘S"))
            HStack(spacing: 6) {
                if let saved = session.saved {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(LuskoTheme.ok)
                    Text(verbatim: saved.lastPathComponent)
                        .foregroundStyle(LuskoTheme.ink)
                        .accessibilityLabel(words.saved(saved.lastPathComponent))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(saved.path)
                    Spacer(minLength: 4)
                    link(words.showInFinder) { NSWorkspace.shared.activateFileViewerSelecting([saved]) }
                } else {
                    Spacer()
                    link(words.chooseWhere) { session.saveElsewhere() }
                    Spacer()
                }
            }
            .font(.system(size: 12))
            .frame(height: 24)
            Button { session.chooseMore() } label: { Label(words.sameOnOthers, systemImage: "square.on.square") }
                .buttonStyle(LuskoEditFileButtonStyle(kind: .plain, height: 36))
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(LuskoTheme.surface, ignoresSafeAreaEdges: [])
        .overlay(alignment: .top) { Rectangle().fill(LuskoTheme.hairline).frame(height: 1) }
    }

    private func types(_ formats: [LuskoEditFileFormat], columns: Int) -> some View {
        LuskoEditFileGrid(columns: columns, items: formats) { format in
            Button { session.format = format } label: { Text(verbatim: format.name) }
                .buttonStyle(LuskoEditFileButtonStyle(kind: .choice(session.format == format), height: 36, padding: 4))
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(LuskoTheme.ink2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func link(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .fontWeight(.medium)
                .foregroundStyle(LuskoTheme.accentInk)
                .padding(.horizontal, 6)
                .frame(height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .luskoFocusRing(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .fixedSize()
    }
}

// MARK: - Pieces

/// The eight colours, for marks and for a plain background.
struct LuskoEditFilePalette: View {
    let chosen: ScreenshotSupport.ColorID?
    let words: LuskoEditFileStrings
    /// Their names, already in every language.
    let colors: ScreenshotFeatureStrings
    let choose: (ScreenshotSupport.ColorID) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(ScreenshotSupport.ColorID.allCases, id: \.self) { color in
                let selected = chosen == color
                Button { choose(color) } label: {
                    Circle()
                        .fill(Color(nsColor: ScreenshotRenderer.nsColor(color)))
                        .overlay(Circle().strokeBorder(LuskoTheme.line, lineWidth: 1))
                        .frame(width: 20, height: 20)
                        .padding(4)
                        .overlay(Circle().strokeBorder(selected ? LuskoTheme.accent : .clear, lineWidth: 2))
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .luskoFocusRing(Circle())
                .help(colors.watermarkColorName(color))
                .accessibilityLabel(colors.watermarkColorName(color))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.horizontal, -6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(words.color)
    }
}

/// Equal columns that share the width.
struct LuskoEditFileGrid<Item: Hashable, Cell: View>: View {
    let columns: Int
    let items: [Item]
    var spacing: CGFloat = 8
    @ViewBuilder let cell: (Item) -> Cell

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: spacing), count: columns), spacing: spacing) {
            ForEach(items, id: \.self) { cell($0) }
        }
    }
}

/// Edit File's buttons: one amber one that saves, soft amber for what finishes a function, and plain ones for the rest.
struct LuskoEditFileButtonStyle: ButtonStyle {
    enum Kind: Equatable {
        case primary, strong, plain, bare
        case choice(Bool)
    }

    let kind: Kind
    var height: CGFloat = 44
    var fills = true
    var padding: CGFloat = 12

    func makeBody(configuration: Configuration) -> some View {
        Face(style: self, configuration: configuration)
    }

    private struct Face: View {
        let style: LuskoEditFileButtonStyle
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        private var ink: Color {
            guard isEnabled else { return LuskoTheme.muted }
            switch style.kind {
            case .primary: return LuskoTheme.onAccent
            case .strong, .choice(true): return LuskoTheme.accentInk
            case .plain, .choice(false): return LuskoTheme.ink
            case .bare: return LuskoTheme.ink2
            }
        }

        private var fill: Color {
            switch style.kind {
            case .primary: return isEnabled ? LuskoTheme.accent : LuskoTheme.well
            case .strong: return isEnabled ? LuskoTheme.accentSoft : LuskoTheme.well
            case .choice(true): return LuskoTheme.accentSoft
            case .plain, .choice(false): return hovering && isEnabled ? LuskoTheme.well : LuskoTheme.window
            case .bare: return hovering && isEnabled ? LuskoTheme.well : .clear
            }
        }

        private var edge: Color {
            switch style.kind {
            case .primary, .bare: return .clear
            case .strong: return isEnabled ? LuskoTheme.accent.opacity(0.55) : LuskoTheme.hairline
            case .choice(true): return LuskoTheme.accent
            case .plain, .choice(false): return LuskoTheme.hairline
            }
        }

        private var weight: Font.Weight {
            switch style.kind {
            case .primary, .strong, .choice(true): return .semibold
            default: return .medium
            }
        }

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: style.height > 40 ? 10 : LuskoTheme.rowRadius, style: .continuous)
            configuration.label
                .font(.system(size: style.kind == .primary ? 14 : 12.5, weight: weight))
                .foregroundStyle(ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.center)
                .padding(.horizontal, style.padding)
                .frame(maxWidth: style.fills ? .infinity : nil)
                .frame(height: style.height)
                .background(shape.fill(fill))
                .overlay(shape.fill(LuskoTheme.ink.opacity(configuration.isPressed ? 0.08 : 0)))
                .overlay(shape.strokeBorder(edge, lineWidth: 1))
                .contentShape(shape)
                .luskoFocusRing(shape)
                .onHover { hovering = $0 }
                .accessibilityAddTraits(style.kind == .choice(true) ? .isSelected : [])
        }
    }
}
