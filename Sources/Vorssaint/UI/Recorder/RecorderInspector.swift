// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// The panel down the side of the editor: three looks to start from, then the
/// handful of things worth changing. Everything here changes the picture the
/// preview is already showing, so nothing has to be imagined.
struct RecorderInspector: View {
    @ObservedObject var model: RecorderEditorModel
    @ObservedObject private var l10n = L10n.shared
    @State private var showsBackdropPopover = false
    @State private var tab: Tab = .look
    @State private var hoveredLook: RecorderEditDocument.Look?
    /// Typing is one edit, landed when the field is let go. Without this the
    /// caption would only reach the preview on a Return, and this field takes
    /// several lines, so Return is a new line and not a commit.
    @FocusState private var textFieldFocused: Bool

    private var strings: RecorderFeatureStrings {
        FeatureStrings.recorder(l10n.language)
    }

    private var screenshotStrings: ScreenshotFeatureStrings {
        FeatureStrings.screenshot(l10n.language)
    }

    private var videoStrings: LuskoVideoEditStrings {
        LuskoVideoEditStrings.for(l10n.language)
    }

    private enum Tab: String, CaseIterable {
        case look, pointer, zoom
    }

    var body: some View {
        Group {
            if model.isImported {
                InspectorScroll(moreLabel: videoStrings.moreBelow) { content }
            } else {
                ScrollView { content }
                    .scrollIndicators(.never)
            }
        }
        .frame(width: 272)
        .background(.ultraThinMaterial)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Selecting a zoom swaps the whole panel to that zoom. The
            // swap is what teaches the selection model, without a word.
            if let text = model.selectedText {
                selectedTextSection(text)
            } else if let image = model.selectedImage {
                selectedImageSection(image)
            } else if model.selectedBlur != nil {
                selectedBlurSection
            } else if let selected = model.selectedZoom {
                selectedZoomSection(selected)
            } else if let index = model.selectedPartIndex {
                selectedPartSection(index)
            } else if model.showsCaptions {
                captionsSection
            } else if model.isImported {
                // One list, with nothing about the pointer: a file has none.
                cropSection
                videoSection
                Divider().opacity(0.35)
                RecorderColorPanel(model: model)
                Divider().opacity(0.35)
                RecorderFadePanel(model: model)
                Divider().opacity(0.35)
                captionsSection
                Divider().opacity(0.35)
                soundSection
                Divider().opacity(0.35)
                retakeSection
                Divider().opacity(0.35)
                backgroundSection
            } else {
                tabPicker
                switch tab {
                case .look:
                    lookSection
                    Divider().opacity(0.35)
                    RecorderColorPanel(model: model)
                    Divider().opacity(0.35)
                    RecorderFadePanel(model: model)
                    Divider().opacity(0.35)
                    captionsSection
                    Divider().opacity(0.35)
                    soundSection
                    Divider().opacity(0.35)
                    retakeSection
                    Divider().opacity(0.35)
                    backgroundSection
                case .pointer:
                    if model.hasPointerTrack {
                        pointerSection
                    } else {
                        Text(strings.noPointerNote)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                case .zoom:
                    zoomSection
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    private var captionsSection: some View {
        RecorderCaptionsPanel(model: model, session: model.captionSession)
    }

    private var soundSection: some View {
        RecorderSoundPanel(model: model, session: model.soundSession)
    }

    private var retakeSection: some View {
        RecorderRetakePanel(model: model, session: model.retakeSession, captions: model.captionSession)
    }

    // LUSKO: a segmented control never narrows below its words, and one too wide for the panel pushes the whole
    // panel past the window's edge. Long-winded languages get smaller words, then one line per tab.
    private var tabPicker: some View {
        ViewThatFits(in: .horizontal) {
            tabChoices.pickerStyle(.segmented)
            tabChoices.pickerStyle(.segmented).controlSize(.small)
            tabChoices.pickerStyle(.radioGroup)
        }
    }

    private var tabChoices: some View {
        Picker("", selection: $tab) {
            Text(strings.lookLabel).tag(Tab.look)
            Text(strings.pointerSectionLabel).tag(Tab.pointer)
            Text(strings.zoomSectionLabel).tag(Tab.zoom)
        }
        .labelsHidden()
    }

    // MARK: - Look

    private var lookSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle(strings.lookLabel)
            HStack(spacing: 7) {
                lookCard(.raw, title: strings.lookRaw, icon: "rectangle")
                lookCard(.clean, title: strings.lookClean,
                         icon: "cursorarrow.motionlines")
                lookCard(.studio, title: strings.lookStudio, icon: "sparkles")
            }
        }
    }

    private func lookCard(_ look: RecorderEditDocument.Look,
                          title: String,
                          icon: String) -> some View {
        let selected = model.document.matches(look)
        let hovered = hoveredLook == look
        return Button {
            withAnimation(.easeOut(duration: 0.16)) {
                model.applyLook(look)
            }
        } label: {
            VStack(spacing: 6) {
                lookPreview(look, icon: icon)
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 5)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.1)
                                   : Color.white.opacity(hovered ? 0.07 : 0.035))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor.opacity(0.72)
                                           : Color.white.opacity(hovered ? 0.14 : 0.07),
                                  lineWidth: selected ? 1.25 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(alignment: .topTrailing) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary.opacity(0.28))
                    .padding(6)
            }
        }
        .buttonStyle(.plain)
        .onHover { isInside in hoveredLook = isInside ? look : nil }
    }

    private func lookPreview(_ look: RecorderEditDocument.Look, icon: String) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(look == .studio
                      ? AnyShapeStyle(LinearGradient(colors: [Color.indigo.opacity(0.9),
                                                               Color.purple.opacity(0.55)],
                                                     startPoint: .topLeading,
                                                     endPoint: .bottomTrailing))
                      : AnyShapeStyle(Color.black.opacity(look == .raw ? 0.82 : 0.62)))
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color(white: look == .raw ? 0.55 : 0.78).opacity(0.82))
                .frame(width: 31, height: 20)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: icon)
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(3)
                }
                .shadow(color: .black.opacity(0.24), radius: 3, y: 2)
        }
        .frame(width: 48, height: 36)
        .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
        }
    }

    // MARK: - Background

    private var backgroundSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(strings.backgroundSectionLabel)
            Button {
                showsBackdropPopover = true
            } label: {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(LinearGradient(
                            colors: BackdropPickerAssets.previewColors(for: model.backdropStyle),
                            startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 26, height: 20)
                        .overlay {
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                        }
                    Text(model.showsBackdrop
                         ? strings.backgroundSectionLabel
                         : FeatureStrings.screenshot(l10n.language).backdropNone)
                        .font(.system(size: 12))
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .popover(isPresented: $showsBackdropPopover, arrowEdge: .trailing) {
                ScreenshotBackdropPopover(model: model, showsAdjustments: false)
            }

            if !model.isImported {
                Picker(strings.shapeLabel, selection: aspectBinding) {
                    Text(strings.shapeOriginal).tag(RecorderSupport.Aspect.original.rawValue)
                    Text(strings.shapeWide).tag(RecorderSupport.Aspect.wide.rawValue)
                    Text(strings.shapeSquare).tag(RecorderSupport.Aspect.square.rawValue)
                    Text(strings.shapeVertical).tag(RecorderSupport.Aspect.vertical.rawValue)
                }
                .pickerStyle(.menu)
            }

            if model.showsBackdrop {
                VStack(spacing: 7) {
                    backgroundSlider(title: screenshotStrings.backdropPaddingLabel,
                                     value: model.backdropStyle.padding,
                                     onChange: { updateBackdrop(\.padding, to: $0) },
                                     onReset: { updateBackdrop(\.padding, to: 0.5) })
                    backgroundSlider(title: screenshotStrings.backdropCornersLabel,
                                     value: model.backdropStyle.cornerRadius,
                                     onChange: { updateBackdrop(\.cornerRadius, to: $0) },
                                     onReset: { updateBackdrop(\.cornerRadius, to: 0) })
                    backgroundSlider(title: screenshotStrings.backdropBlurLabel,
                                     value: model.backdropStyle.blur,
                                     onChange: { updateBackdrop(\.blur, to: $0) },
                                     onReset: { updateBackdrop(\.blur, to: 0) })
                }
                .padding(9)
                .background(Color.white.opacity(0.04),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    // MARK: - Video (files opened from outside)

    /// Every shape one click away, drawn as it will look.
    private var cropSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(videoStrings.cropLabel)
            HStack(spacing: 5) {
                cropCard(.original, title: strings.shapeOriginal)
                cropCard(.wide, title: "16:9", name: strings.shapeWide)
                cropCard(.square, title: "1:1", name: strings.shapeSquare)
                cropCard(.fourFive, title: videoStrings.cropFourFive)
                cropCard(.vertical, title: "9:16", name: strings.shapeVertical)
            }
            if model.canPositionCrop {
                cropPositionRow
            }
        }
    }

    private func cropCard(_ aspect: RecorderSupport.Aspect, title: String, name: String? = nil) -> some View {
        let selected = model.document.resolvedAspect == aspect
        let stage = model.stageSize
        let ratio = aspect.ratio ?? (stage.height > 0 ? stage.width / stage.height : 16.0 / 9.0)
        let longest: CGFloat = 24
        return Button {
            aspectBinding.wrappedValue = aspect.rawValue
        } label: {
            VStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : Color(white: 0.72), lineWidth: 1.5)
                    .frame(width: max(8, ratio >= 1 ? longest : longest * ratio),
                           height: max(8, ratio >= 1 ? longest / ratio : longest))
                    .frame(height: longest)
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .padding(.horizontal, 2)
            // The one word needs more room than the numbers beside it.
            .frame(minWidth: aspect == .original ? 54 : nil, maxWidth: aspect == .original ? 54 : .infinity,
                   minHeight: 56)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.14) : Color.white.opacity(0.05))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor.opacity(0.8) : Color.white.opacity(0.08),
                                  lineWidth: selected ? 1.5 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .screenshotSafeHelp(name ?? title)
        .accessibilityLabel([videoStrings.cropLabel, name, title].compactMap { $0 }.joined(separator: " "))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Below the shapes: the picture is dragged on the stage to choose
    /// the part kept, and this puts it back in the middle.
    private var cropPositionRow: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(videoStrings.cropPositionHint)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            Button(videoStrings.cropCentre) { model.centreCrop() }
                .buttonStyle(.bordered)
                .disabled(model.isCropCentred)
        }
    }

    /// Turn, mirror and add to the end. Shown only for a file that was opened
    /// rather than recorded, because a recording's pointer track is measured in
    /// the picture as it was captured.
    private var videoSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(LuskoEditFileStrings(language: l10n.language).name(.turn))
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)],
                      spacing: 6) {
                videoToolCard(icon: "rotate.left", title: videoStrings.rotateLeft) {
                    model.orient(.turnCounterclockwise)
                }
                videoToolCard(icon: "rotate.right", title: videoStrings.rotateRight) {
                    model.orient(.turnClockwise)
                }
                videoToolCard(icon: "arrow.left.and.right", title: videoStrings.flipHorizontal) {
                    model.orient(.flipHorizontal)
                }
                videoToolCard(icon: "arrow.up.and.down", title: videoStrings.flipVertical) {
                    model.orient(.flipVertical)
                }
            }
            Button {
                guard let url = RecorderEditorModel.chooseClip(prompt: videoStrings.joinPrompt) else {
                    return
                }
                model.addClip(at: url, atEnd: true)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "plus.rectangle.on.rectangle")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                    Text(model.isJoining ? videoStrings.joining : videoStrings.joinButton)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(videoToolShape.fill(Color.white.opacity(0.05)))
                .overlay { videoToolShape.strokeBorder(Color.white.opacity(0.08), lineWidth: 1) }
                .contentShape(videoToolShape)
            }
            .buttonStyle(.plain)
            .disabled(model.isJoining)
            if model.joinFailed {
                Text(videoStrings.joinFailed)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(videoStrings.joinNote)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func videoToolCard(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(height: 16)
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(videoToolShape.fill(Color.white.opacity(0.05)))
            .overlay { videoToolShape.strokeBorder(Color.white.opacity(0.08), lineWidth: 1) }
            .contentShape(videoToolShape)
        }
        .buttonStyle(.plain)
    }

    private var videoToolShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
    }

    private func updateBackdrop(
        _ keyPath: WritableKeyPath<ScreenshotSupport.BackdropStyle, Double>,
        to value: Double
    ) {
        var style = model.backdropStyle
        style[keyPath: keyPath] = value
        model.backdropStyle = style
    }

    private func backgroundSlider(title: String,
                                  value: Double,
                                  onChange: @escaping (Double) -> Void,
                                  onReset: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 10.5))
                .foregroundStyle(Color(white: 0.72))
                .lineLimit(1)
                .minimumScaleFactor(0.82)
                .frame(width: 50, alignment: .leading)
            Slider(value: Binding(get: { value }, set: onChange), in: 0...1)
                .controlSize(.mini)
                .onTapGesture(count: 2) { onReset() }
            Text(String(format: "%.0f%%", locale: MetricFormat.locale, value * 100))
                .font(.system(size: 10.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Color(white: 0.86))
                .frame(width: 34, alignment: .trailing)
        }
    }

    // MARK: - One zoom

    /// Exactly four rows, and four is the ceiling. A zoom has more knobs than
    /// this in theory; showing them turns a timeline into a control panel.
    private func selectedZoomSection(_ segment: RecorderTimeline.ZoomSegment) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // The way back has to be a labelled thing, not a bare glyph:
            // otherwise selecting a zoom feels like a door that locks.
            Button {
                model.selectZoom(nil)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 10, weight: .semibold))
                    Text(strings.backToOptions)
                        .font(.system(size: 11, weight: .medium))
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Color.accentColor)
            .keyboardShortcut(.escape, modifiers: [])
            sectionTitle(strings.thisZoomLabel)
            valueSlider(title: strings.zoomAmountLabel,
                        value: segment.amount,
                        range: RecorderSupport.zoomAmountRange,
                        format: "%.1f×",
                        onChange: { model.setSelectedZoomAmount($0) },
                        onCommit: { model.commitZoomEdit() },
                        onReset: {
                            model.setSelectedZoomAmount(1.8)
                            model.commitZoomEdit()
                        })
            VStack(alignment: .leading, spacing: 5) {
                Text(strings.zoomWhereLabel)
                    .font(.system(size: 11))
                    .foregroundStyle(Color(white: 0.72))
                Picker("", selection: Binding(
                    get: { segment.followsPointer },
                    set: { follows in
                        if follows {
                            model.setSelectedZoomFocus(nil)
                        } else {
                            model.beginAiming()
                        }
                    })) {
                        Text(strings.zoomFollowsPointer).tag(true)
                        Text(strings.zoomPickSpot).tag(false)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                if !segment.followsPointer {
                    Button(strings.zoomPickSpotHint) { model.beginAiming() }
                        .buttonStyle(.borderless)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.accentColor)
                }
            }
            Button(strings.removeZoom) { model.removeSelectedZoom() }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .frame(maxWidth: .infinity)
        }
    }

    // MARK: - One text

    private func selectedTextSection(_ overlay: RecorderTextOverlay) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                model.selectLaneItem(.text, id: nil)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 10, weight: .semibold))
                    Text(strings.backToOptions)
                        .font(.system(size: 11, weight: .medium))
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Color.accentColor)
            .keyboardShortcut(.escape, modifiers: [])
            selectionTitle(strings.thisTextLabel, remove: strings.removeText) { model.removeSelectedText() }

            TextField(strings.textPlaceholder, text: Binding(
                get: { overlay.text },
                set: { value in model.updateSelectedText { $0.text = value } }),
                      axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...3)
                .focused($textFieldFocused)
                .onSubmit { model.commitZoomEdit() }
                .onChange(of: textFieldFocused) { _, focused in
                    if !focused { model.commitZoomEdit() }
                }
                .onDisappear { model.commitZoomEdit() }
                .onAppear { typeOverPlaceholder(of: overlay) }
                .onChange(of: model.newTextID) { typeOverPlaceholder(of: overlay) }

            valueSlider(title: strings.textSizeLabel,
                        value: overlay.size,
                        range: RecorderTextOverlay.sizeRange,
                        format: "%.0f%%",
                        scale: 100,
                        onChange: { value in model.updateSelectedText { $0.size = value } },
                        onCommit: { model.commitZoomEdit() },
                        onReset: {
                            model.updateSelectedText { $0.size = 0.06 }
                            model.commitZoomEdit()
                        })

            VStack(alignment: .leading, spacing: 5) {
                Text(strings.textPositionLabel)
                    .font(.system(size: 11))
                    .foregroundStyle(Color(white: 0.72))
                anchorGrid(selected: overlay.anchor) { anchor in
                    landTyping()
                    model.updateSelectedText { $0.anchor = anchor }
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                Text(strings.textColorLabel)
                    .font(.system(size: 11))
                    .foregroundStyle(Color(white: 0.72))
                HStack(spacing: 6) {
                    ForEach(RecorderTextOverlay.Palette.allCases, id: \.rawValue) { palette in
                        let parts = palette.components
                        Circle()
                            .fill(Color(.sRGB, red: parts.red, green: parts.green,
                                        blue: parts.blue, opacity: 1))
                            .frame(width: 20, height: 20)
                            .overlay {
                                Circle().strokeBorder(
                                    overlay.palette == palette
                                        ? Color.accentColor : Color.white.opacity(0.18),
                                    lineWidth: overlay.palette == palette ? 2.5 : 1)
                            }
                            .onTapGesture {
                                landTyping()
                                model.updateSelectedText { $0.palette = palette }
                                model.commitZoomEdit()
                            }
                    }
                }
            }

            if !model.isImported {
                Button(strings.removeText) { model.removeSelectedText() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    /// The field of a text just added takes the focus with its words selected,
    /// so typing replaces them.
    private func typeOverPlaceholder(of overlay: RecorderTextOverlay) {
        guard model.newTextID == overlay.id else { return }
        DispatchQueue.main.async {
            model.newTextID = nil
            textFieldFocused = true
            // The field has an editor to select in once the focus has landed.
            DispatchQueue.main.async {
                (NSApp.keyWindow?.firstResponder as? NSTextView)?.selectAll(nil)
            }
        }
    }

    /// Words typed before another change to the same text are a step of their
    /// own.
    private func landTyping() {
        model.commitZoomEdit()
    }

    // MARK: - One picture

    /// The picture itself was chosen when the block was made, so what is left
    /// here is how big it is, how solid it is and where it sits.
    private func selectedImageSection(_ overlay: RecorderImageOverlay) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                model.selectLaneItem(.image, id: nil)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 10, weight: .semibold))
                    Text(strings.backToOptions)
                        .font(.system(size: 11, weight: .medium))
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Color.accentColor)
            .keyboardShortcut(.escape, modifiers: [])
            selectionTitle(strings.thisImageLabel, remove: strings.removeText) { model.removeSelectedImage() }

            Text(URL(fileURLWithPath: overlay.path).lastPathComponent)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)

            valueSlider(title: strings.imageSizeLabel,
                        value: overlay.size,
                        range: RecorderImageOverlay.sizeRange,
                        format: "%.0f%%",
                        scale: 100,
                        onChange: { value in model.updateSelectedImage { $0.size = value } },
                        onCommit: { model.commitZoomEdit() },
                        onReset: {
                            model.updateSelectedImage { $0.size = RecorderImageOverlay.defaultSize }
                            model.commitZoomEdit()
                        })

            valueSlider(title: strings.imageOpacityLabel,
                        value: overlay.opacity,
                        range: RecorderImageOverlay.opacityRange,
                        format: "%.0f%%",
                        scale: 100,
                        onChange: { value in model.updateSelectedImage { $0.opacity = value } },
                        onCommit: { model.commitZoomEdit() },
                        onReset: {
                            model.updateSelectedImage { $0.opacity = 1 }
                            model.commitZoomEdit()
                        })

            VStack(alignment: .leading, spacing: 5) {
                Text(strings.imagePositionLabel)
                    .font(.system(size: 11))
                    .foregroundStyle(Color(white: 0.72))
                anchorGrid(selected: overlay.anchor) { anchor in
                    model.updateSelectedImage { $0.anchor = anchor }
                }
            }

            if !model.isImported {
                Button(strings.removeText) { model.removeSelectedImage() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: - One blur

    /// The area is the whole thing, and it is drawn on the picture rather than
    /// typed here: a blur that misses by a few pixels is not a blur.
    private var selectedBlurSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                model.selectLaneItem(.blur, id: nil)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 10, weight: .semibold))
                    Text(strings.backToOptions)
                        .font(.system(size: 11, weight: .medium))
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Color.accentColor)
            .keyboardShortcut(.escape, modifiers: [])
            selectionTitle(strings.thisBlurLabel, remove: strings.removeZoom) { model.removeSelectedBlur() }

            Button {
                model.beginPickingBlurArea()
            } label: {
                Label(strings.blurPickArea, systemImage: "aqi.medium")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(model.isPickingBlurArea)
            Text(model.isPickingBlurArea ? strings.blurPickAreaHint : strings.blurCaption)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let blur = model.selectedBlur {
                let levels = ScreenshotSupport.BlurStrength.levels
                valueSlider(title: screenshotStrings.blurStrengthLabel,
                            value: Double(blur.strength),
                            range: Double(levels.lowerBound)...Double(levels.upperBound),
                            format: "%.0f",
                            step: 1,
                            onChange: { model.setSelectedBlurStrength(Int($0.rounded())) },
                            onCommit: { model.commitZoomEdit() },
                            onReset: {
                                model.setSelectedBlurStrength(ScreenshotSupport.BlurStrength.defaultLevel)
                                model.commitZoomEdit()
                            })
            }

            if !model.isImported {
                Button(strings.removeZoom) { model.removeSelectedBlur() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    /// Nine places instead of a drag: it reads at a glance, needs no gesture
    /// on the picture, and covers what people actually do with a caption or a
    /// mark of their own.
    private func anchorGrid(selected: RecorderTextOverlay.Anchor,
                            onSelect: @escaping (RecorderTextOverlay.Anchor) -> Void)
        -> some View {
        let rows: [[RecorderTextOverlay.Anchor]] = [
            [.topLeading, .top, .topTrailing],
            [.leading, .center, .trailing],
            [.bottomLeading, .bottom, .bottomTrailing],
        ]
        return VStack(spacing: 4) {
            ForEach(rows.indices, id: \.self) { row in
                HStack(spacing: 4) {
                    ForEach(rows[row], id: \.rawValue) { anchor in
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(selected == anchor
                                  ? Color.accentColor.opacity(0.85)
                                  : Color.white.opacity(0.08))
                            .frame(height: 20)
                            .onTapGesture {
                                onSelect(anchor)
                                model.commitZoomEdit()
                            }
                    }
                }
            }
        }
    }

    /// A slider that says what it is set to and goes back to its default on a
    /// double click. A bare track with no number is the difference between a
    /// control and a guess.
    private func valueSlider(title: String,
                             value: Double,
                             range: ClosedRange<Double>,
                             format: String,
                             scale: Double = 1,
                             step: Double? = nil,
                             onChange: @escaping (Double) -> Void,
                             onCommit: @escaping () -> Void = {},
                             onReset: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                    .font(.system(size: 11))
                    .foregroundStyle(Color(white: 0.72))
                Spacer()
                Text(String(format: format, value * scale))
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(Color(white: 0.86))
            }
            Group {
                if let step {
                    Slider(value: Binding(get: { value }, set: onChange),
                           in: range,
                           step: step,
                           onEditingChanged: { editing in editing ? landTyping() : onCommit() })
                } else {
                    Slider(value: Binding(get: { value }, set: onChange),
                           in: range,
                           onEditingChanged: { editing in editing ? landTyping() : onCommit() })
                }
            }
            .controlSize(.small)
            .onTapGesture(count: 2) { onReset() }
        }
    }

    // MARK: - Pointer

    private var pointerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(strings.pointerSectionLabel)
            Toggle(strings.pointerShowToggle, isOn: boolBinding(\.showsPointer))
                .toggleStyle(.switch)
                .controlSize(.mini)
            if model.document.showsPointer {
                Picker(strings.pointerSmoothingLabel, selection: smoothingBinding) {
                    Text(strings.pointerSmoothingOff)
                        .tag(RecorderMotion.Smoothing.off.rawValue)
                    Text(strings.pointerSmoothingLight)
                        .tag(RecorderMotion.Smoothing.light.rawValue)
                    Text(strings.pointerSmoothingSmooth)
                        .tag(RecorderMotion.Smoothing.smooth.rawValue)
                    Text(strings.pointerSmoothingCinematic)
                        .tag(RecorderMotion.Smoothing.cinematic.rawValue)
                }
                .pickerStyle(.menu)
                valueSlider(title: strings.pointerSizeLabel,
                            value: model.document.pointerSize,
                            range: RecorderSupport.pointerSizeRange,
                            format: "%.2f×",
                            onChange: { doubleBinding(\.pointerSize).wrappedValue = $0 },
                            onReset: { doubleBinding(\.pointerSize).wrappedValue = 1 })
                Toggle(strings.clickRingToggle, isOn: boolBinding(\.showsClickRing))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
            }
        }
    }

    // MARK: - Zoom

    private var zoomSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle(strings.zoomSectionLabel)
            if model.hasPointerTrack {
                Toggle(strings.zoomToggle, isOn: Binding(
                    get: { model.document.zoomEnabled },
                    set: model.setAutomaticZoomEnabled))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
            }
            if model.document.zoomEnabled {
                VStack(alignment: .leading, spacing: 4) {
                    Toggle(strings.typingZoomToggle, isOn: Binding(
                        get: { model.document.zoomsOnTyping },
                        set: model.setTypingZoomEnabled))
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                    Text(strings.typingZoomCaption)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if model.document.zoomSegments.isEmpty {
                    zoomEmptyState
                } else {
                    VStack(alignment: .leading, spacing: 9) {
                        valueSlider(title: strings.zoomAmountLabel,
                                    value: model.document.zoomAmount,
                                    range: RecorderSupport.zoomAmountRange,
                                    format: "%.1f×",
                                    onChange: { doubleBinding(\.zoomAmount).wrappedValue = $0 },
                                    onReset: { doubleBinding(\.zoomAmount).wrappedValue = 1.8 })
                        if model.hasPointerTrack {
                            Button(strings.regenerateZooms) { model.regenerateZooms() }
                                .buttonStyle(.borderless)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .padding(11)
                    .background(Color.white.opacity(0.035),
                                in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
            }
        }
    }

    private var zoomEmptyState: some View {
        VStack(spacing: 9) {
            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(0.12))
                    .frame(width: 38, height: 38)
                Image(systemName: "plus.magnifyingglass")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }
            VStack(spacing: 3) {
                Text(strings.zoomEmptyTitle)
                    .font(.system(size: 12, weight: .semibold))
                Text(strings.zoomEmptyCaption)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(model.canCreateAutomaticZooms
                   ? strings.createAutomaticZooms : strings.addZoomButton) {
                if model.canCreateAutomaticZooms {
                    model.regenerateZooms()
                } else {
                    model.addZoom(at: model.sourceTime)
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 12)
        .padding(.vertical, 14)
        .background(Color.white.opacity(0.035),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.07), lineWidth: 1)
        }
    }

    // MARK: - Pieces

    /// The panel of one text, picture or blur. An opened file has Remove beside the heading, where it is in sight whatever
    /// else the panel holds; a recording keeps it at the end.
    private func selectionTitle(_ text: String, remove: String, action: @escaping () -> Void) -> some View {
        HStack {
            sectionTitle(text)
            if model.isImported {
                Spacer()
                Button(remove, action: action)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
    }

    // MARK: - Part

    private func selectedPartSection(_ index: Int) -> some View {
        let words = LuskoTimelineStrings.for(l10n.language)
        let parts = model.timelineParts
        // As long as it lasts in the finished video.
        let segments = model.document.asParts(duration: model.duration).finishedTimeMap(duration: model.duration).segments
        let length = segments.indices.contains(index) ? segments[index].outputLength.seconds : 0
        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle("\(words.partTitle) \(index + 1) / \(parts.count)")
            Text(RecorderSupport.elapsedLabel(seconds: Int(length.rounded())))
                .font(.system(size: 13, weight: .medium))
                .monospacedDigit()
            Text(words.partHint)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(words.speed).font(.system(size: 11))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(RecorderExportTiming.presets, id: \.self) { speed in
                    Button { model.setPartSpeed(index, to: speed) } label: {
                        Text(RecorderExportSpeedControl.label(speed, l10n.language))
                            .font(.system(size: 11, weight: parts[index].speed == speed ? .bold : .regular))
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.large)
                    .tint(parts[index].speed == speed ? Color.accentColor : nil)
                    .buttonStyle(.bordered)
                    .accessibilityAddTraits(parts[index].speed == speed ? .isSelected : [])
                }
            }
            if let clip = model.drawnClip(ofPart: index) {
                RecorderCardPanel(model: model, index: index, clip: clip)
            }
            partButton(words.moveEarlier, icon: "arrow.left") { model.movePart(index, to: index - 1) }
                .disabled(index == 0)
            partButton(words.moveLater, icon: "arrow.right") { model.movePart(index, to: index + 1) }
                .disabled(index == parts.count - 1)
            partButton(words.split, icon: "square.split.2x1", action: model.split)
                .disabled(!model.canSplit)
            partButton(words.deletePart, icon: "trash", action: model.removeSelectedPart)
                .disabled(parts.count < 2)
        }
    }

    private func partButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).frame(maxWidth: .infinity)
        }
        .controlSize(.large)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Color(white: 0.62))
            .textCase(.uppercase)
            .kerning(0.4)
    }

    private func boolBinding(_ path: WritableKeyPath<RecorderEditDocument, Bool>) -> Binding<Bool> {
        Binding(get: { model.document[keyPath: path] },
                set: { newValue in
                    var next = model.document
                    next[keyPath: path] = newValue
                    model.document = next
                })
    }

    private func doubleBinding(
        _ path: WritableKeyPath<RecorderEditDocument, Double>
    ) -> Binding<Double> {
        Binding(get: { model.document[keyPath: path] },
                set: { newValue in
                    var next = model.document
                    next[keyPath: path] = newValue
                    model.document = next
                })
    }

    private var smoothingBinding: Binding<String> {
        Binding(get: { model.document.pointerSmoothing },
                set: { newValue in
                    var next = model.document
                    next.pointerSmoothing = newValue
                    model.document = next
                })
    }

    private var aspectBinding: Binding<String> {
        Binding(get: { model.document.aspect },
                set: { newValue in
                    var next = model.document
                    next.aspect = newValue
                    model.document = next
                })
    }

}

/// The panel of an opened file. Where there is more than fits, its lower edge
/// says so and takes the panel there.
private struct InspectorScroll<Content: View>: View {
    let moreLabel: String
    @ViewBuilder let content: Content

    @State private var panelHeight: CGFloat = 0
    @State private var contentBottom: CGFloat = 0

    private let space = "recorderInspector"
    private let end = "recorderInspectorEnd"

    private var hasMore: Bool { contentBottom > panelHeight + 10 }

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView {
                VStack(spacing: 0) {
                    content
                    Color.clear.frame(height: 0).id(end)
                }
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(space)).maxY } action: {
                    contentBottom = $0
                }
            }
            .coordinateSpace(.named(space))
            .scrollIndicators(.visible)
            .scrollIndicatorsFlash(onAppear: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { panelHeight = $0 }
            .overlay(alignment: .bottom) {
                if hasMore {
                    Button {
                        withAnimation(.easeOut(duration: 0.25)) { scroller.scrollTo(end, anchor: .bottom) }
                    } label: {
                        HStack(spacing: 6) {
                            Text(moreLabel)
                                .font(.system(size: 11, weight: .medium))
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .bold))
                        }
                        .foregroundStyle(Color(white: 0.86))
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
                        .background(Color(white: 0.17))
                        .overlay(alignment: .top) { Color.white.opacity(0.1).frame(height: 1) }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.15), value: hasMore)
        }
    }
}
