// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The controls of "Draw, text and add": the common marks first and the rest behind More, then what the picked kind of mark
// can be, and putting marks in order. APP-ONLY.

import SwiftUI

struct LuskoEditFileMarkControls: View {
    @ObservedObject var session: LuskoEditFileSession
    @ObservedObject var model: ScreenshotEditorModel
    let words: LuskoEditFileStrings
    /// The colours' names, already in every language.
    let colors: ScreenshotFeatureStrings
    @State private var more = false
    @State private var drawing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func symbol(_ tool: ScreenshotSupport.Tool) -> String {
        switch tool {
        case .arrow: return "arrow.up.right"
        case .line: return "line.diagonal"
        case .rect: return "rectangle"
        case .ellipse: return "circle"
        case .text: return "textformat"
        case .freehand: return "pencil.tip"
        case .highlight: return "highlighter"
        case .counter: return "1.circle"
        case .sticker: return "face.smiling"
        case .spotlight: return "flashlight.on.fill"
        case .redact: return "rectangle.fill"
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
        case .freehand: return words.pen
        case .highlight: return words.highlighter
        case .counter: return words.number
        case .sticker: return words.sticker
        case .spotlight: return words.spotlight
        case .redact: return words.cover
        default: return words.blur
        }
    }

    var body: some View {
        let mark = session.activeMark
        let showsMore = more || LuskoEditFileMarkStyle.moreTools.contains(mark) || mark == .image
        VStack(alignment: .leading, spacing: 12) {
            tools(LuskoEditFileMarkStyle.tools)
            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { more = !showsMore }
                // More stays open around the tool in use, so closing it leaves that tool.
                if showsMore, LuskoEditFileMarkStyle.moreTools.contains(model.tool) { session.draw(with: .arrow) }
            } label: {
                HStack(spacing: 6) {
                    Text(showsMore ? words.less : words.more)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(showsMore ? 180 : 0))
                }
            }
            .buttonStyle(LuskoEditFileButtonStyle(kind: .plain, height: 40))
            if showsMore {
                tools(LuskoEditFileMarkStyle.moreTools)
                Button { session.choosePicture() } label: { Label(words.addPicture, systemImage: "photo.badge.plus") }
                    .buttonStyle(LuskoEditFileButtonStyle(kind: .plain, height: 40))
                    .help(words.addPictureNote)
                signature
            }
            options(mark)
            arrange(mark)
        }
        .disabled(session.isWorking)
    }

    private func tools(_ items: [ScreenshotSupport.Tool]) -> some View {
        LuskoEditFileGrid(columns: 3, items: items) { tool in
            Button { session.draw(with: tool) } label: {
                VStack(spacing: 4) {
                    Image(systemName: symbol(tool)).font(.system(size: 15, weight: .medium)).frame(height: 18)
                    Text(title(tool)).font(.system(size: 11.5, weight: .medium))
                }
            }
            .buttonStyle(LuskoEditFileButtonStyle(kind: .choice(model.tool == tool), height: 52, padding: 4))
        }
    }

    // MARK: Signature

    @ViewBuilder
    private var signature: some View {
        if drawing {
            LuskoEditFileSignaturePad(words: words, keep: { drawn in
                session.keep(drawn)
                drawing = false
            }, cancel: { drawing = false })
        } else if session.signature != nil {
            HStack(spacing: 8) {
                Button { session.placeSignature() } label: { Label(words.placeSignature, systemImage: "signature") }
                    .buttonStyle(LuskoEditFileButtonStyle(kind: .plain, height: 40))
                iconButton("trash", words.deleteSignature) { session.forgetSignature() }
                    .frame(width: 44)
            }
        } else {
            Button { drawing = true } label: { Label(words.drawSignature, systemImage: "signature") }
                .buttonStyle(LuskoEditFileButtonStyle(kind: .plain, height: 40))
        }
    }

    // MARK: What a mark can be

    @ViewBuilder
    private func options(_ mark: ScreenshotSupport.Tool) -> some View {
        switch mark {
        case .select, .crop, .image, .expandCanvas:
            EmptyView()
        case .pixelate:
            choices(words.strength, words.strengths, LuskoEditFileMarkStyle.blurLevels, $model.blurLevel)
        case .spotlight:
            slider(words.darkness, value: session.darkness, range: 0.2...0.9) { session.setDarkness($0) }
        case .sticker:
            LuskoEditFileGrid(columns: 6, items: ScreenshotSupport.StickerID.allCases, spacing: 4) { sticker in
                Button { model.sticker = sticker } label: { Text(verbatim: sticker.glyph).font(.system(size: 20)) }
                    .buttonStyle(LuskoEditFileButtonStyle(kind: .choice(model.sticker == sticker), height: 40, padding: 0))
                    .accessibilityLabel(sticker.glyph)
            }
        default:
            ink
            if mark.takesFill { fill }
            if mark == .text {
                text
            } else if [.arrow, .line, .rect, .ellipse, .freehand].contains(mark) {
                choices(words.thickness, words.thicknesses, ScreenshotSupport.StrokeID.allCases, $model.stroke)
            }
        }
    }

    private var ink: some View {
        let custom = session.look.ink
        return VStack(alignment: .leading, spacing: 4) {
            LuskoEditFilePalette(chosen: custom == nil ? model.color : nil, words: words, colors: colors) { session.setColor($0) }
            anyColor(custom) { session.pickColor(fill: false) }
        }
    }

    private var fill: some View {
        let custom = session.look.fill
        return VStack(alignment: .leading, spacing: 4) {
            Text(words.fill).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted)
            LuskoEditFilePalette(chosen: custom == nil ? model.fillColor : nil, words: words, colors: colors) { session.setFill($0) }
            HStack(spacing: 8) {
                Button(words.noFill) { session.setFill(nil) }
                    .buttonStyle(LuskoEditFileButtonStyle(kind: .choice(custom == nil && model.fillColor == nil), height: 36, padding: 4))
                anyColor(custom) { session.pickColor(fill: true) }
            }
        }
    }

    private func anyColor(_ custom: LuskoMarkColor?, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Circle()
                    .fill(custom.map { AnyShapeStyle(Color(nsColor: $0.nsColor)) }
                        ?? AnyShapeStyle(AngularGradient(colors: [.red, .yellow, .green, .blue, .purple, .red], center: .center)))
                    .overlay(Circle().strokeBorder(LuskoTheme.line, lineWidth: 1))
                    .frame(width: 16, height: 16)
                Text(words.anyColor)
            }
        }
        .buttonStyle(LuskoEditFileButtonStyle(kind: .choice(custom != nil), height: 36, padding: 4))
    }

    private var text: some View {
        let look = session.look
        let size = session.textSize
        return VStack(alignment: .leading, spacing: 8) {
            choices(words.textSize, words.textSizes, LuskoEditFileMarkStyle.textSizes,
                    Binding(get: { size }, set: { session.setTextSize($0) }))
            // Any size, by squares so the small ones have as much room as the large.
            slider(nil, label: words.textSize, figures: "\(size)", value: Double(size).squareRoot(),
                   range: Double(LuskoMarkText.sizeRange.lowerBound).squareRoot()...Double(LuskoMarkText.sizeRange.upperBound).squareRoot()) {
                session.setTextSize(Int(($0 * $0).rounded()), run: "size")
            }
            Menu {
                ForEach(LuskoMarkText.choices, id: \.self) { font in
                    Button(words.fontName(font)) { session.setText { $0.font = font } }
                }
                Menu(words.allFonts) {
                    ForEach(NSFontManager.shared.availableFontFamilies, id: \.self) { family in
                        Button(family) { session.setText { $0.font = family } }
                    }
                }
            } label: {
                Text(verbatim: "\(words.font): \(words.fontName(look.font))")
            }
            .menuStyle(.button)
            .controlSize(.large)
            HStack(spacing: 4) {
                iconButton("bold", words.bold, chosen: look.bold) { session.setText { $0.bold = !look.bold } }
                iconButton("italic", words.italic, chosen: look.italic) { session.setText { $0.italic = !look.italic } }
                ForEach(LuskoMarkLook.Alignment.allCases, id: \.self) { alignment in
                    iconButton(alignment == .left ? "text.alignleft" : alignment == .center ? "text.aligncenter" : "text.alignright",
                               words.name(alignment), chosen: look.alignment == alignment) { session.setText { $0.alignment = alignment } }
                }
            }
            Text(words.behindText).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted)
            LuskoEditFileGrid(columns: 3, items: LuskoMarkLook.Backing.allCases, spacing: 6) { backing in
                Button(words.name(backing)) { session.setText { $0.backing = backing } }
                    .buttonStyle(LuskoEditFileButtonStyle(kind: .choice(look.backing == backing), height: 38, padding: 4))
            }
        }
    }

    // MARK: Order and strength

    @ViewBuilder
    private func arrange(_ mark: ScreenshotSupport.Tool) -> some View {
        if ![.select, .crop, .expandCanvas, .pixelate, .redact, .spotlight].contains(mark) {
            let opacity = session.look.opacity
            slider(words.strengthOfMark, figures: words.percent(Int((opacity * 100).rounded())), value: opacity,
                   range: LuskoMarkLook.opacityRange) { session.setStrength($0) }
        }
        if let id = model.selectedID, model.editingTextID == nil {
            HStack(spacing: 6) {
                iconButton("square.2.layers.3d.top.filled", words.forward) { session.arrange(.forward) }
                    .disabled(!ScreenshotSupport.canReorder(model.annotations, moving: id, .forward))
                iconButton("square.2.layers.3d.bottom.filled", words.backward) { session.arrange(.backward) }
                    .disabled(!ScreenshotSupport.canReorder(model.annotations, moving: id, .backward))
                iconButton("plus.square.on.square", LuskoCaptureEditorStrings.withShortcut(words.duplicate, "⌘D")) { session.duplicate() }
                iconButton("trash", LuskoCaptureEditorStrings.withShortcut(words.delete, "⌫")) { model.deleteSelected() }
            }
        }
    }

    // MARK: Pieces

    private func iconButton(_ symbol: String, _ title: String, chosen: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 14, weight: .medium)) }
            .buttonStyle(LuskoEditFileButtonStyle(kind: .choice(chosen), height: 40, padding: 0))
            .help(title)
            .accessibilityLabel(title)
    }

    private func slider(_ title: String?, label: String? = nil, figures: String? = nil, value: Double,
                        range: ClosedRange<Double>, set: @escaping (Double) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let title {
                HStack {
                    Text(title)
                    Spacer()
                    if let figures { Text(figures).monospacedDigit() }
                }
                .font(.system(size: 11.5))
                .foregroundStyle(LuskoTheme.muted)
            }
            HStack(spacing: 6) {
                Slider(value: Binding(get: { min(max(value, range.lowerBound), range.upperBound) }, set: set), in: range) { editing in
                    if !editing { session.endRun() }
                }
                .labelsHidden()
                .accessibilityLabel(title ?? label ?? "")
                if title == nil, let figures {
                    Text(figures).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(LuskoTheme.muted).frame(width: 30)
                }
            }
        }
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

/// Where a signature is drawn, once.
private struct LuskoEditFileSignaturePad: View {
    let words: LuskoEditFileStrings
    let keep: (LuskoEditFileSignature) -> Void
    let cancel: () -> Void
    @State private var drawn = LuskoEditFileSignature(strokes: [])
    @State private var isStroking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Canvas { context, _ in
                for stroke in drawn.strokes {
                    var path = Path()
                    path.addLines(stroke)
                    context.stroke(path, with: .color(.black),
                                   style: StrokeStyle(lineWidth: LuskoEditFileSignature.line, lineCap: .round, lineJoin: .round))
                }
            }
            .frame(height: 120)
            // Paper is white in either appearance, as the ink is black.
            .background(RoundedRectangle(cornerRadius: LuskoTheme.rowRadius, style: .continuous).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: LuskoTheme.rowRadius, style: .continuous).strokeBorder(LuskoTheme.line, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: LuskoTheme.rowRadius, style: .continuous))
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    if !isStroking { drawn.strokes.append([]) }
                    isStroking = true
                    drawn.strokes[drawn.strokes.count - 1].append(drag.location)
                }
                .onEnded { _ in isStroking = false })
            .accessibilityLabel(words.drawHere)
            Text("\(words.drawHere) \(words.signatureNote)")
                .font(.system(size: 11.5))
                .foregroundStyle(LuskoTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Button(words.cancel, action: cancel).buttonStyle(LuskoEditFileButtonStyle(kind: .plain, height: 40, padding: 4))
                Button(words.clear) { drawn.strokes = [] }.buttonStyle(LuskoEditFileButtonStyle(kind: .plain, height: 40, padding: 4))
                Button(words.keep) { keep(drawn) }.buttonStyle(LuskoEditFileButtonStyle(kind: .strong, height: 40, padding: 4))
                    .disabled(drawn.isEmpty)
            }
        }
    }
}

/// A file dropped on Edit File's picture, told where on the picture it landed.
struct LuskoEditFileCanvasDrop: ViewModifier {
    let dropped: (([URL], CGPoint) -> Void)?
    let zoom: CGFloat

    func body(content: Content) -> some View {
        if let dropped {
            content.dropDestination(for: URL.self) { urls, at in
                dropped(urls, CGPoint(x: at.x / max(zoom, 0.001), y: at.y / max(zoom, 0.001)))
                return true
            }
        } else {
            content
        }
    }
}
