// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G8 (docs/lusko/WPG-SHOTTR.md section 25). The controls for Lusko's
// annotation kinds, rendered in the editor's bottom bar by ONE upstream line. APP-ONLY.
//
// What shows: while nothing of ours is picked, a one-line hint when one of our tools
// is active; once one of ours is picked, its label (callouts), a settings popover
// with the sliders that kind has, copy and paste; a picked text mark gets a
// hand-drawn toggle. It draws nothing at all while Capture+ is uninstalled.

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct LuskoAnnotationControls: View {
    @ObservedObject var model: ScreenshotEditorModel
    @AppStorage(AppFeature.capturePlus.availabilityKey) private var installed = false
    @State private var showingSettings = false
    @State private var label = ""
    @State private var registeredThisFocus = false
    @FocusState private var labelFocused: Bool
    @State private var lastColourEdit = Date.distantPast

    var body: some View {
        if installed {
            content
        }
    }

    @ViewBuilder
    private var content: some View {
        let selection = model.luskoSelection
        if let selection {
            HStack(spacing: 8) {
                if selection.kind == .callout { labelField(selection.id) }
                if selection.kind == .overlay,
                   LuskoAnnotations.payload(of: selection.annotation).image == nil {
                    pictureButtons
                }
                Button {
                    showingSettings.toggle()
                } label: {
                    Image(systemName: selection.kind.symbolName)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .screenshotSafeHelp("\(selection.kind.title) settings")  // LUSKO: drawn by the editor on macOS 27
                .accessibilityLabel("\(selection.kind.title) settings")
                .popover(isPresented: $showingSettings, arrowEdge: .top) {
                    settings(for: selection.id, kind: selection.kind)
                        .padding(14)
                        .frame(width: 280)
                }
                copyPasteButtons(canCopy: true)
                Divider().frame(height: 16)
            }
        } else if let text = model.luskoTextSelection {
            HStack(spacing: 8) {
                Toggle("Hand-drawn text", isOn: Binding(
                    get: { text.handDrawn },
                    set: { model.luskoSetHandDrawnText(text.id, handDrawn: $0) }))
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                Button("Redraw") {
                    model.luskoSetHandDrawnText(text.id, handDrawn: true, redraw: true)
                }
                .controlSize(.small)
                .disabled(!text.handDrawn)
                Divider().frame(height: 16)
            }
        } else if let kind = model.tool.luskoKind {
            HStack(spacing: 8) {
                Text(hint(for: kind))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                copyPasteButtons(canCopy: false)
                Divider().frame(height: 16)
            }
        }
    }

    private func hint(for kind: LuskoAnnotationKind) -> String {
        switch kind {
        case .spotlight: return "Drag across the area to light up"
        case .magnifier: return "Press on the spot, drag to where the lens goes"
        case .callout: return "Press where it should point, drag to the label"
        case .curve: return "Drag from the start to the tip"
        case .shape: return "Drag across the area"
        case .overlay: return "Drag a box, then paste or choose a picture"
        }
    }

    // MARK: Copy and paste

    private func copyPasteButtons(canCopy: Bool) -> some View {
        HStack(spacing: 2) {
            if canCopy {
                Button {
                    model.luskoCopySelected()
                } label: {
                    Image(systemName: "doc.on.doc").frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .keyboardShortcut("d", modifiers: .command)
                .screenshotSafeHelp("Copy this mark  (⌘D)")
                .accessibilityLabel("Copy this mark")
            }
            Button {
                if !model.luskoPaste() { NSSound.beep() }
            } label: {
                Image(systemName: "doc.on.clipboard").frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless)
            .keyboardShortcut("v", modifiers: .command)
            .screenshotSafeHelp("Paste the copied mark  (⌘V)")
            .accessibilityLabel("Paste the copied mark")
        }
    }

    // MARK: Callout label

    private func labelField(_ id: UUID) -> some View {
        TextField("Label", text: $label)
            .textFieldStyle(.roundedBorder)
            .frame(width: 150)
            .focused($labelFocused)
            .onAppear { sync(id) }
            .onChange(of: id) { _, new in sync(new) }
            .onChange(of: label) { _, text in
                // Typing is live on the canvas; the first change of a visit is the
                // undo step, so a word is one step.
                guard labelFocused else { return }
                model.luskoSetText(id, text, registersUndo: !registeredThisFocus)
                registeredThisFocus = true
            }
            .onChange(of: labelFocused) { _, focused in
                if !focused { registeredThisFocus = false }
            }
            .onSubmit { labelFocused = false }
    }

    private func sync(_ id: UUID) {
        let text = model.annotations.first(where: { $0.id == id })?.text ?? ""
        label = text
        registeredThisFocus = false
        // A callout drawn just now has nothing to say yet: type straight away.
        if text.isEmpty { labelFocused = true }
    }

    // MARK: Picture for an image overlay

    private var pictureButtons: some View {
        HStack(spacing: 4) {
            Button("Paste image") {
                guard let picture = LuskoOverlayPicture.fromPasteboard(), model.luskoPlaceOverlay(picture) else {
                    NSSound.beep()
                    return
                }
            }
            Button("Choose…") {
                if let picture = LuskoOverlayPicture.chooseFile() { _ = model.luskoPlaceOverlay(picture) }
            }
        }
        .controlSize(.small)
    }

    // MARK: Settings popover

    @ViewBuilder
    private func settings(for id: UUID, kind: LuskoAnnotationKind) -> some View {
        let payload = model.luskoPayload(of: id) ?? LuskoAnnotationPayload.defaults(for: kind)
        VStack(alignment: .leading, spacing: 10) {
            Text(kind.title).font(.headline)
            switch kind {
            case .spotlight:
                slider("Darkness", id, payload.dim, LuskoAnnotationPayload.dimRange, percent: true) { $0.dim = $1 }
                shapePicker(id, payload.shape, [.rectangle, .rounded, .oval])
            case .magnifier:
                slider("Zoom", id, payload.zoom, LuskoAnnotationPayload.zoomRange) { $0.zoom = $1 }
                slider("Lens size", id, payload.lensRadius, LuskoAnnotationPayload.lensRadiusRange) { $0.lensRadius = $1 }
                shapePicker(id, payload.shape, [.rounded, .oval])
            case .callout:
                slider("Fill", id, payload.fillOpacity, LuskoAnnotationPayload.unitRange, percent: true) { $0.fillOpacity = $1 }
                textSizeMenu(id)
            case .curve:
                slider("Bend", id, payload.bend, LuskoAnnotationPayload.bendRange, percent: true) { $0.bend = $1 }
                Picker("Heads", selection: Binding(get: { payload.heads },
                                                   set: { value in model.luskoEdit(id) { $0.heads = value } })) {
                    ForEach(LuskoArrowHeads.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                handDrawn(id, payload)
            case .shape:
                shapePicker(id, payload.shape, LuskoShape.allCases)
                slider("Fill", id, payload.fillOpacity, LuskoAnnotationPayload.unitRange, percent: true) { $0.fillOpacity = $1 }
                slider("Outline", id, payload.strokeOpacity, LuskoAnnotationPayload.unitRange, percent: true) { $0.strokeOpacity = $1 }
                handDrawn(id, payload)
            case .overlay:
                slider("Opacity", id, payload.imageOpacity, LuskoAnnotationPayload.imageOpacityRange, percent: true) { $0.imageOpacity = $1 }
                pictureButtons
            }
            if kind.usesColor { customColour(id, payload) }
        }
    }

    private func slider(_ title: String, _ id: UUID, _ value: Double, _ range: ClosedRange<Double>,
                        percent: Bool = false, set: @escaping (inout LuskoAnnotationPayload, Double) -> Void) -> some View {
        HStack {
            Text(title).frame(width: 74, alignment: .leading)
            Slider(value: Binding(get: { value },
                                  set: { new in model.luskoEdit(id, registersUndo: false) { set(&$0, new) } }),
                   in: range) { editing in
                // The first tick of a drag is the one undo step.
                if editing { model.registerUndo() }
            }
            Text(percent ? "\(Int((value * 100).rounded())) %" : String(format: "%.1f", locale: Locale.current, value))
                .monospacedDigit()
                .frame(width: 52, alignment: .trailing)
        }
    }

    private func shapePicker(_ id: UUID, _ current: LuskoShape, _ shapes: [LuskoShape]) -> some View {
        Picker("Shape", selection: Binding(get: { shapes.contains(current) ? current : shapes[0] },
                                           set: { value in model.luskoEdit(id) { $0.shape = value } })) {
            ForEach(shapes, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
    }

    private func textSizeMenu(_ id: UUID) -> some View {
        let current = model.annotations.first(where: { $0.id == id })?.textSize ?? ScreenshotSupport.defaultTextSize
        return Picker("Text size", selection: Binding(get: { current }, set: { model.luskoSetTextSize(id, $0) })) {
            ForEach(ScreenshotSupport.textSizes, id: \.self) { Text("\($0)").tag($0) }
        }
    }

    private func handDrawn(_ id: UUID, _ payload: LuskoAnnotationPayload) -> some View {
        HStack {
            Toggle("Hand-drawn", isOn: Binding(get: { payload.handDrawn },
                                               set: { value in model.luskoEdit(id) { $0.handDrawn = value } }))
            Spacer()
            Button("Redraw") {
                model.luskoEdit(id) {
                    $0.seed = $0.seed &* 6364136223846793005 &+ 1442695040888963407
                    $0.handDrawn = true
                }
            }
            .disabled(!payload.handDrawn)
        }
    }

    private func customColour(_ id: UUID, _ payload: LuskoAnnotationPayload) -> some View {
        let fallback = model.annotations.first(where: { $0.id == id })?.color ?? .red
        let shown = payload.effectiveRGB(for: fallback)
        return HStack {
            ColorPicker("Custom colour", selection: Binding(
                get: { Color(.sRGB, red: shown.red, green: shown.green, blue: shown.blue, opacity: 1) },
                set: { color in
                    guard let converted = NSColor(color).usingColorSpace(.sRGB) else { return }
                    // A colour panel sends many changes while it is dragged: one
                    // undo step per burst.
                    let registers = Date().timeIntervalSince(lastColourEdit) > 0.8
                    lastColourEdit = Date()
                    let base = model.annotations.first(where: { $0.id == id })?.color ?? .red
                    model.luskoEdit(id, registersUndo: registers) {
                        $0.custom = LuskoMarkColor(red: Double(converted.redComponent),
                                                   green: Double(converted.greenComponent),
                                                   blue: Double(converted.blueComponent))
                        $0.customBase = base
                    }
                }), supportsOpacity: false)
            if payload.custom != nil {
                Button("Reset") { model.luskoEdit(id) { $0.custom = nil } }
            }
        }
    }
}
