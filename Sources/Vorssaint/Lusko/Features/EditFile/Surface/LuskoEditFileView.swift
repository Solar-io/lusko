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
        case .marks:
            guard model.tool != .select else { return nil }
            return model.tool == .text ? words.textHint : model.tool == .pixelate ? words.blurHint : words.marksHint
        default: return nil
        }
    }

    private var footLine: some View {
        ZStack {
            Group {
                if let notice = session.notice {
                    Label(notice, systemImage: "info.circle").foregroundStyle(LuskoTheme.ink)
                } else if let hint {
                    Text(hint).foregroundStyle(LuskoTheme.ink2)
                }
            }
            .font(.system(size: 12.5))
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .padding(.leading, 128)
            .padding(.trailing, 14)
            .transition(.opacity)
            HStack(spacing: 0) {
                zoomButton("minus", words.zoomOut) { model.adjustZoom(by: 0.8) }
                zoomButton("arrow.up.left.and.down.right.and.arrow.up.right.and.down.left", words.zoomFit) { model.zoomOverride = nil }
                zoomButton("plus", words.zoomIn) { model.adjustZoom(by: 1.25) }
                Spacer(minLength: 0)
            }
            .padding(.leading, 10)
        }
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
                    // Tight enough that all seven fit beside the picture on a small screen.
                    VStack(spacing: 2) {
                        ForEach(LuskoEditFileTool.allCases, id: \.self) { tool in
                            LuskoEditFileRow(tool: tool, title: words.name(tool), isOpen: session.openTool == tool,
                                             isRunning: session.runningTool == tool, choose: { session.choose(tool) }) {
                                controls(for: tool)
                            }
                            .id(tool)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: session.openTool)
                }
                .scrollBounceBehavior(.basedOnSize)
                // macOS 26 draws scrolled rows on up into the title bar.
                .clipped()
                .onChange(of: session.openTool) { _, tool in
                    guard let tool else { return }
                    // Once the controls have their height: in a small window they would open below the edge.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { scroller.scrollTo(tool) }
                    }
                }
            }
            LuskoEditFileCopyPanel(session: session, words: words)
        }
    }

    @ViewBuilder
    private func controls(for tool: LuskoEditFileTool) -> some View {
        switch tool {
        case .crop: LuskoEditFileCropControls(session: session, model: model, words: words)
        case .turn: LuskoEditFileTurnControls(session: session, words: words)
        case .resize: LuskoEditFileResizeControls(session: session, model: model, words: words)
        case .light: LuskoEditFileLightControls(session: session, words: words)
        case .marks: LuskoEditFileMarkControls(session: session, model: model, words: words, colors: FeatureStrings.screenshot(l10n.language))
        case .improve, .cutout: EmptyView()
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
        case .improve: return "camera.filters"
        case .light: return "sun.max"
        case .marks: return "arrow.up.right"
        case .cutout: return "person.and.background.dotted"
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
                Button { session.resize(to: size) } label: {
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

private struct LuskoEditFileLightControls: View {
    @ObservedObject var session: LuskoEditFileSession
    let words: LuskoEditFileStrings
    @State private var dragging = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            slider(words.brightness, \.brightness) { LuskoEditFileLight(brightness: $0, contrast: session.light.contrast) }
            slider(words.contrast, \.contrast) { LuskoEditFileLight(brightness: session.light.brightness, contrast: $0) }
            Button(words.reset) { session.resetLight() }
                .buttonStyle(LuskoEditFileButtonStyle(kind: .plain, height: 40))
                .disabled(session.light.isNeutral)
        }
    }

    private func slider(_ title: String, _ value: KeyPath<LuskoEditFileLight, Double>,
                        _ made: @escaping (Double) -> LuskoEditFileLight) -> some View {
        let shown = Int((session.light[keyPath: value] * 100).rounded())
        return VStack(spacing: 4) {
            HStack {
                Text(title).foregroundStyle(LuskoTheme.ink)
                Spacer()
                Text(verbatim: shown > 0 ? "+\(shown)" : "\(shown)").foregroundStyle(LuskoTheme.muted).monospacedDigit()
            }
            .font(.system(size: 12.5))
            fromTheMiddle(Binding(get: { session.light[keyPath: value] * 100 }, set: {
                // The middle is easy to come back to.
                session.slide(made(abs($0) < 2 ? 0 : $0.rounded() / 100), dragging: dragging)
            }))
            .labelsHidden()
            .accessibilityLabel(title)
            .accessibilityValue(Text(verbatim: "\(shown)"))
            .frame(height: 26)
        }
    }

    /// Filled from the middle, where nothing is changed, so 0 does not look half on. Before macOS 26 it has no fill.
    @ViewBuilder
    private func fromTheMiddle(_ value: Binding<Double>) -> some View {
        let edited: (Bool) -> Void = { editing in
            dragging = editing
            if !editing { session.settleLight() }
        }
        if #available(macOS 26.0, *) {
            Slider(value: value, in: -100...100, neutralValue: 0, label: { EmptyView() }, onEditingChanged: edited)
        } else {
            Slider(value: value, in: -100...100, onEditingChanged: edited).tint(LuskoTheme.line)
        }
    }
}

private struct LuskoEditFileMarkControls: View {
    @ObservedObject var session: LuskoEditFileSession
    @ObservedObject var model: ScreenshotEditorModel
    let words: LuskoEditFileStrings
    /// The colours' names, already in every language.
    let colors: ScreenshotFeatureStrings

    private func symbol(_ tool: ScreenshotSupport.Tool) -> String {
        switch tool {
        case .arrow: return "arrow.up.right"
        case .line: return "line.diagonal"
        case .rect: return "rectangle"
        case .ellipse: return "circle"
        case .text: return "textformat"
        default: return "drop.halffull"
        }
    }

    private func title(_ tool: ScreenshotSupport.Tool) -> String {
        switch tool {
        case .arrow: return words.arrow
        case .line: return words.line
        case .rect: return words.box
        case .ellipse: return words.circle
        case .text: return words.text
        default: return words.blur
        }
    }

    var body: some View {
        let mark = session.activeMark
        VStack(alignment: .leading, spacing: 12) {
            LuskoEditFileGrid(columns: 3, items: LuskoEditFileMarkStyle.tools) { tool in
                Button { session.draw(with: tool) } label: {
                    VStack(spacing: 4) {
                        Image(systemName: symbol(tool)).font(.system(size: 15, weight: .medium)).frame(height: 18)
                        Text(title(tool)).font(.system(size: 11.5, weight: .medium))
                    }
                }
                .buttonStyle(LuskoEditFileButtonStyle(kind: .choice(model.tool == tool), height: 52, padding: 4))
            }
            if mark == .pixelate {
                choices(words.strength, words.strengths, LuskoEditFileMarkStyle.blurLevels, $model.blurLevel)
            } else if mark != .select {
                palette
                if mark == .text {
                    choices(words.textSize, words.textSizes, LuskoEditFileMarkStyle.textSizes, $model.textSize)
                } else {
                    choices(words.thickness, words.thicknesses, ScreenshotSupport.StrokeID.allCases, $model.stroke)
                }
            }
            if model.selectedID != nil, model.editingTextID == nil {
                Button { model.deleteSelected() } label: { Label(words.delete, systemImage: "trash") }
                    .buttonStyle(LuskoEditFileButtonStyle(kind: .plain, height: 40))
            }
        }
    }

    private var palette: some View {
        HStack(spacing: 0) {
            ForEach(ScreenshotSupport.ColorID.allCases, id: \.self) { color in
                let selected = model.color == color
                Button { model.color = color } label: {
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

    private func choices<Value: Hashable>(_ title: String, _ names: [String], _ values: [Value],
                                          _ selection: Binding<Value>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted)
            LuskoEditFileGrid(columns: values.count, items: Array(values.indices), spacing: 6) { index in
                Button { selection.wrappedValue = values[index] } label: { Text(names[index]) }
                    .buttonStyle(LuskoEditFileButtonStyle(kind: .choice(selection.wrappedValue == values[index]), height: 38, padding: 4))
            }
        }
    }
}

// MARK: - The copy

private struct LuskoEditFileCopyPanel: View {
    @ObservedObject var session: LuskoEditFileSession
    let words: LuskoEditFileStrings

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
            LuskoEditFileGrid(columns: 3, items: LuskoEditFileFormat.allCases) { format in
                Button { session.format = format } label: { Text(verbatim: format.name) }
                    .buttonStyle(LuskoEditFileButtonStyle(kind: .choice(session.format == format), height: 36))
            }
            Group {
                if session.isSeeThrough, !session.format.keepsSeeThrough {
                    note(words.jpegWhite)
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
                    note(words.pngNote)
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
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(LuskoTheme.surface, ignoresSafeAreaEdges: [])
        .overlay(alignment: .top) { Rectangle().fill(LuskoTheme.hairline).frame(height: 1) }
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
