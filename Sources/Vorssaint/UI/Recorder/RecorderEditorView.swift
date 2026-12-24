// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AVFoundation
import AVKit
import SwiftUI

/// The recording editor. Real bands, not floating chrome: the picture lives
/// in its own region and nothing ever slides underneath the controls.
struct RecorderEditorView: View {
    @ObservedObject var model: RecorderEditorModel
    let controller: RecorderEditorController
    @ObservedObject private var l10n = L10n.shared
    @State private var sharedRecord: RecordingShareRecord?
    /// The area being drawn for a blur, in the stage's own points, while the
    /// mouse is down.
    @State private var blurDraft: CGRect?
    @AppStorage(DefaultsKey.recorderSharingEnabled) private var sharingEnabled = true

    private var strings: RecorderFeatureStrings {
        FeatureStrings.recorder(l10n.language)
    }

    private var shareStrings: RecorderShareStrings {
        FeatureStrings.recorderShare(l10n.language)
    }

    private var screenshotStrings: ScreenshotFeatureStrings {
        FeatureStrings.screenshot(l10n.language)
    }

    /// An opened file is a video with sound, not a recording of this Mac.
    private var videoStrings: LuskoVideoEditStrings {
        LuskoVideoEditStrings.for(l10n.language)
    }

    private var timelineStrings: LuskoTimelineStrings {
        LuskoTimelineStrings.for(l10n.language)
    }

    private var captionsTitle: String {
        LuskoCaptionStrings.for(l10n.language).title
    }

    private var recentCapturesTitle: String {
        FeatureStrings.recentCaptures(l10n.language).title
    }

    var body: some View {
        VStack(spacing: 0) {
            topBand
            HStack(spacing: 0) {
                stage
                Divider().opacity(0.5)
                RecorderInspector(model: model)
            }
            bottomBand
        }
        .background(stageBackground)
        // The window shows its content under the title bar, and SwiftUI insets
        // for that bar by default. Taking the inset back is what lets the top
        // band BE the title bar, with the brand and the actions on the same
        // line as the traffic lights instead of a band's height below them.
        .ignoresSafeArea(.container, edges: .top)
        .animation(.easeOut(duration: 0.18), value: model.isExporting)
        .animation(.easeOut(duration: 0.18), value: model.lastExportedURL)
        .frame(minWidth: 940, minHeight: 560)
        .sheet(item: $sharedRecord) { record in
            RecorderSharedLinkView(record: record,
                                   strings: screenshotStrings,
                                   close: { sharedRecord = nil })
        }
    }

    // MARK: - Bands

    private var topBand: some View {
        HStack(spacing: 8) {
            BrandMark(width: 24, tint: Color(white: 0.92))
            bandTitle
            Button {
                RecentCaptureService.shared.showHistoryWindow()
            } label: {
                Image(systemName: "clock.arrow.circlepath")
            }
            .buttonStyle(RecorderToolbarButtonStyle(compact: true))
            .screenshotSafeHelp(recentCapturesTitle)
            .accessibilityLabel(recentCapturesTitle)
            Divider().frame(height: 18).padding(.horizontal, 3)
            Button(action: model.undo) {
                Image(systemName: "arrow.uturn.backward")
            }
            .buttonStyle(RecorderToolbarButtonStyle(compact: true))
            .disabled(!model.canUndo)
            .opacity(model.isImported && !model.canUndo ? 0.4 : 1)
            .screenshotSafeHelp("⌘Z")
            Button(action: model.redo) {
                Image(systemName: "arrow.uturn.forward")
            }
            .buttonStyle(RecorderToolbarButtonStyle(compact: true))
            .disabled(!model.canRedo)
            .opacity(model.isImported && !model.canRedo ? 0.4 : 1)
            .screenshotSafeHelp("⇧⌘Z")
            presetsMenu

            Spacer(minLength: 10)
            if let url = model.lastExportedURL, !model.isExporting {
                finishedFileChip(url)
            }
            if model.isExporting {
                exportProgressChip
            }
            HStack(spacing: 5) {
                // A recording only exists here, so it can be deleted here. An
                // opened file is somebody's own, and closing the window is all
                // there is to do with the copy of it.
                if !model.isImported {
                    Button(action: controller.discard) {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(RecorderToolbarButtonStyle(compact: true, destructive: true))
                    .screenshotSafeHelp(strings.discardButton)
                    .accessibilityLabel(strings.discardButton)

                    Button(action: controller.copyAndDelete) {
                        Label(strings.copyAndDeleteButton, systemImage: "doc.on.doc")
                    }
                    .buttonStyle(RecorderToolbarButtonStyle())
                    .disabled(model.isExporting)
                    .screenshotSafeHelp("⌥⌘C")
                }
                HStack(spacing: 0) {
                    Button(action: controller.copyVideo) {
                        Label(strings.copyButton, systemImage: "doc.on.doc")
                    }
                    .buttonStyle(RecorderToolbarSplitPartStyle())
                    .screenshotSafeHelp("⌘C")
                    Menu {
                        Button(strings.copyGIFButton, action: controller.copyGIF)
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .semibold))
                    }
                    .menuStyle(.button)
                    .menuIndicator(.hidden)
                    .buttonStyle(RecorderToolbarSplitPartStyle(compact: true))
                    .screenshotSafeHelp(strings.copyGIFButton)
                    .accessibilityLabel(strings.copyGIFButton)
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                        .allowsHitTesting(false)
                }
                .disabled(model.isExporting)
            }
            // The two file names on this line shorten; its buttons never do.
            .fixedSize(horizontal: true, vertical: false)

            if sharingEnabled, !LuskoBuild.cloudShareDisabled {  // LUSKO: no share server
                shareMenu
            }

            Menu {
                Button(strings.saveVideoButton, action: controller.saveVideo)
                    .keyboardShortcut("s", modifiers: .command)
                Button(strings.saveAsButton, action: controller.saveVideoAs)
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                Button(strings.saveGIFButton, action: controller.saveGIF)
                Divider()
                Button(strings.folderLabel + "…", action: controller.chooseSaveFolder)
            } label: {
                Label(strings.saveVideoButton, systemImage: "square.and.arrow.down")
            } primaryAction: {
                controller.saveVideo()
            }
            .menuStyle(.button)
            .buttonStyle(.borderedProminent)
            .fixedSize(horizontal: true, vertical: false)
            .disabled(model.isExporting)
            .screenshotSafeHelp("⌘S")
        }
        .padding(.leading, 76)
        .padding(.trailing, 14)
        .frame(height: 54)
        .background(.ultraThinMaterial)
        .overlay(alignment: .bottom) { Divider().opacity(0.45) }
    }

    /// A file's name shortens. A recording's plain title is shown whole or not at all: where the buttons of a
    /// long-winded language leave no room, a single clipped letter would be all that is left of it.
    @ViewBuilder
    private var bandTitle: some View {
        if let name = model.originalName {
            Text(name)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
        } else {
            // LUSKO: see above.
            ViewThatFits(in: .horizontal) {
                Text(strings.editorTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .fixedSize()
                Color.clear.frame(width: 0, height: 0)
            }
            .layoutPriority(1)
        }
    }

    private var shareMenu: some View {
        Menu {
            ForEach(RecordingShareDuration.allCases) { duration in
                Button(duration.title(screenshotStrings)) {
                    controller.share(duration) { record in
                        sharedRecord = record
                    }
                }
            }
        } label: {
            Image(systemName: "link")
                .frame(width: 24, height: 24)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(model.isExporting)
        .screenshotSafeHelp(screenshotStrings.shareButton)
        .accessibilityLabel(screenshotStrings.shareButton)
    }

    private var presetsMenu: some View {
        Menu {
            if !model.isImported {
                Button(strings.lookRaw) { model.applyLook(.raw) }
                Button(strings.lookClean) { model.applyLook(.clean) }
                Button(strings.lookStudio) { model.applyLook(.studio) }
            }
            if !model.editPresets.isEmpty {
                if !model.isImported { Divider() }
                ForEach(model.editPresets) { preset in
                    Button(preset.name) { model.applyPreset(preset) }
                }
                Menu(strings.removePreset) {
                    ForEach(model.editPresets) { preset in
                        Button(preset.name) { model.removePreset(preset) }
                    }
                }
            }
            if !model.isImported || !model.editPresets.isEmpty { Divider() }
            Button(strings.savePreset, action: controller.saveCurrentPreset)
        } label: {
            Label(strings.presetsButton, systemImage: "slider.horizontal.3")
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 9)
                .frame(height: 30)
                .background(Color.white.opacity(0.055),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                }
        }
        .menuStyle(.borderlessButton)
        .disabled(model.isUpdatingPreset)
        .fixedSize()
    }

    private var stage: some View {
        GeometryReader { proxy in
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.black.opacity(0.72))
                PlayerSurface(player: model.player)
                if model.canPositionCrop, !model.isAimingZoom, !model.isPickingBlurArea {
                    cropMover(in: proxy.size)
                }
                if model.isAimingZoom {
                    // Aiming is a single click on the picture, and the overlay
                    // is what says so: the pointer becomes a crosshair and the
                    // next click is the aim.
                    Color.black.opacity(0.001)
                        .contentShape(Rectangle())
                        .onTapGesture { location in
                            model.aim(at: location, in: proxy.size)
                        }
                    VStack {
                        Text(strings.zoomPickSpotHint)
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(.regularMaterial,
                                        in: Capsule())
                            .padding(.top, 10)
                        Spacer()
                    }
                    .allowsHitTesting(false)
                }
                if model.isPickingBlurArea {
                    blurPicker(in: proxy.size)
                }
                RecorderRetakeOverlay(session: model.retakeSession)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .onTapGesture {
            guard !model.isAimingZoom, !model.isPickingBlurArea else { return }
            // Clicking the picture puts a selected zoom or blur down before it
            // does anything else, so there is always a way out of it.
            if model.selectedZoomID != nil {
                model.selectZoom(nil)
            } else if model.selectedBlurID != nil {
                model.selectLaneItem(.blur, id: nil)
            } else {
                model.togglePlay()
            }
        }
    }

    /// Dragging the picture moves the part a crop keeps. A movement of a few
    /// points is still a click, so a click keeps toggling playback.
    private func cropMover(in size: CGSize) -> some View {
        Color.black.opacity(0.001)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 4)
                    .onChanged { value in
                        model.moveCrop(by: value.translation,
                                       displayedSize: RecorderSupport.fittedSize(model.cropCanvasSize,
                                                                                 in: size))
                    }
                    .onEnded { _ in model.endCropMove() }
            )
    }

    /// Drawing the area is one drag on the picture, and the rectangle that
    /// follows the mouse is what says so. It is drawn over the recording as
    /// captured, so what is inside the rectangle is exactly what gets hidden.
    private func blurPicker(in size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.001)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { value in
                            blurDraft = CGRect(
                                x: min(value.startLocation.x, value.location.x),
                                y: min(value.startLocation.y, value.location.y),
                                width: abs(value.location.x - value.startLocation.x),
                                height: abs(value.location.y - value.startLocation.y))
                        }
                        .onEnded { value in
                            blurDraft = nil
                            model.pickBlurArea(from: value.startLocation,
                                               to: value.location,
                                               in: size)
                        }
                )
            if let draft = blurDraft {
                Rectangle()
                    .fill(Color.teal.opacity(0.22))
                    .overlay {
                        Rectangle().strokeBorder(Color.teal, lineWidth: 1.5)
                    }
                    .frame(width: draft.width, height: draft.height)
                    .offset(x: draft.minX, y: draft.minY)
                    .allowsHitTesting(false)
            }
            VStack {
                Text(strings.blurPickAreaHint)
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, 10)
                Spacer()
            }
            .frame(maxWidth: .infinity)
            .allowsHitTesting(false)
        }
        .onDisappear { blurDraft = nil }
    }

    private var bottomBand: some View {
        VStack(spacing: 6) {
            transportRow
                .padding(.bottom, 4)
            if model.showsTimeline {
                timelineRow(model.isImported ? videoStrings.sectionTitle : strings.editorTitle) {
                    RecorderTimelineView(model: model)
                }
                // The other lanes scroll once there are many, so the picture keeps its room.
                ScrollView {
                    VStack(spacing: 6) { lanes }
                }
                .frame(height: min(150, laneHeight))
            } else {
                lanes
                timelineRow(model.isImported ? videoStrings.sectionTitle : strings.editorTitle) {
                    Filmstrip(model: model).frame(height: 54)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
        .padding(.bottom, 16)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) { Divider().opacity(0.45) }
    }

    private var laneHeight: CGFloat {
        let document = model.document
        let blocks = [document.texts.isEmpty, document.images.isEmpty, document.blurs.isEmpty].filter { !$0 }.count
        let sounds = [RecorderAudioSource.system, .microphone].filter(model.hasAudio).count
        return 44 + CGFloat(blocks) * 36 + CGFloat(sounds) * 38
    }

    @ViewBuilder
    private var lanes: some View {
        timelineRow(strings.zoomSectionLabel) {
            VStack(spacing: 2) {
                ClickRuler(model: model).frame(height: 12)
                RecorderZoomLane(model: model, kind: .zoom,
                                 emptyHint: strings.zoomLaneEmptyHint)
                    .frame(height: 30)
            }
        }
        // The text lane only exists once there is text, so an editor
        // nobody typed in stays as simple as it was.
        if !model.document.texts.isEmpty {
            timelineRow(strings.textContentLabel) {
                RecorderZoomLane(model: model, kind: .text,
                                 emptyHint: strings.textLaneEmptyHint)
                    .frame(height: 30)
            }
        }
        if !model.document.images.isEmpty {
            timelineRow(strings.imageLaneLabel) {
                RecorderZoomLane(model: model, kind: .image,
                                 emptyHint: strings.imageLaneEmptyHint)
                    .frame(height: 30)
            }
        }
        if !model.document.blurs.isEmpty {
            timelineRow(strings.blurLaneLabel) {
                RecorderZoomLane(model: model, kind: .blur,
                                 emptyHint: strings.blurLaneEmptyHint)
                    .frame(height: 30)
            }
        }
        if model.hasAudio(.system) {
            timelineRow(model.isImported ? videoStrings.soundLabel : strings.systemAudioTrackLabel) {
                RecorderAudioLane(model: model, source: .system)
                    .frame(height: 32)
            }
        }
        if model.hasAudio(.microphone) {
            timelineRow(model.isImported ? videoStrings.soundLabel + " 2" : strings.microphoneTrackLabel) {
                RecorderAudioLane(model: model, source: .microphone)
                    .frame(height: 32)
            }
        }
    }

    private func timelineRow<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                // LUSKO: a long name takes a second line, or shrinks, instead of losing its end.
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .multilineTextAlignment(.trailing)
                .frame(width: 64, alignment: .trailing)
            content()
        }
    }

    /// In a narrow window, or a long-winded language, the tools take lines of
    /// their own above the playback controls rather than lose their names.
    private var transportRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                playbackControls
                editTools(wraps: false)
                Spacer(minLength: model.isImported ? 4 : nil)
                outputControls
            }
            VStack(spacing: 10) {
                // LUSKO: German is wider than the smallest window, so what does not fit goes to the next line.
                FlowLayoutLite(spacing: 6) { editTools(wraps: true) }
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 12) {
                    playbackControls
                    Spacer(minLength: 4)
                    outputControls
                }
            }
        }
    }

    @ViewBuilder
    private var playbackControls: some View {
        Button(action: model.togglePlay) {
            Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 26, height: 20)
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
        .screenshotSafeHelp("Space")

        Text(timeLabel)
            .font(.system(size: 12, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(Color(white: 0.78))
            .fixedSize()
    }

    /// `wraps` hands an opened file's tools over one by one, for a layout that can put them on two lines.
    @ViewBuilder
    private func editTools(wraps: Bool) -> some View {
        if model.isImported, wraps, model.cutSelection == nil {
            openedFileButtons
        } else if model.isImported {
            openedFileTools
        } else {
            recordingTools
        }
        if model.cutSelection == nil { timelineTools }
    }

    /// Splitting is what brings the timeline up; the switch shows it before then.
    private var timelineTools: some View {
        HStack(spacing: 6) {
            Button(action: model.split) {
                Label(timelineStrings.split, systemImage: "square.split.2x1")
            }
            .buttonStyle(RecorderToolbarButtonStyle())
            .disabled(!model.canSplit)
            .screenshotSafeHelp(timelineStrings.splitHint)
            Menu {
                Button(timelineStrings.addClip) {
                    let strings = LuskoVideoEditStrings.for(L10n.shared.language)
                    if let url = RecorderEditorModel.chooseClip(prompt: strings.joinPrompt) { model.addClip(at: url) }
                }
                .disabled(model.isJoining)
                Button(timelineStrings.titleCard) { model.addCard(text: timelineStrings.cardTitle) }
                Button(timelineStrings.stillPicture) {
                    if let url = RecorderEditorModel.choosePicture(prompt: timelineStrings.stillPrompt) {
                        model.addStill(at: url)
                    }
                }
            } label: {
                Label(timelineStrings.add, systemImage: "plus")
                    .font(.system(size: 12, weight: .medium))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            Toggle(isOn: Binding(get: { model.showsTimeline }, set: { model.timelineOn = $0 })) {
                Image(systemName: "timeline.selection").frame(width: 22, height: 20)
            }
            .toggleStyle(.button)
            .disabled(!model.document.parts.isEmpty)
            .screenshotSafeHelp(timelineStrings.timeline)
            .accessibilityLabel(timelineStrings.timeline)
        }
        .fixedSize()
    }

    @ViewBuilder
    private var outputControls: some View {
        RecorderExportSpeedControl(model: model)

        Menu {
            Picker(strings.qualityLabel, selection: qualityBinding) {
                Text(strings.qualitySmall).tag(RecorderSupport.Quality.small.rawValue)
                Text(strings.qualityBalanced).tag(RecorderSupport.Quality.balanced.rawValue)
                Text(strings.qualityHigh).tag(RecorderSupport.Quality.high.rawValue)
            }
            .pickerStyle(.inline)
        } label: {
            Label(qualityTitle + "  " + outputSizeLabel, systemImage: "slider.horizontal.3")
                .font(.system(size: 12, weight: .medium))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .screenshotSafeHelp(strings.qualityLabel)
    }

    /// Cutting out a part starts from a button that says so. Its part is then
    /// set on the film below, and this row holds what finishes or drops it.
    @ViewBuilder
    private var openedFileTools: some View {
        if let selection = model.cutSelection {
            Text(videoStrings.cutAdjustHint)
                .font(.system(size: 12))
                .foregroundStyle(Color(white: 0.78))
                .lineLimit(2)
            cutButton(selection)
                .fixedSize()
            Button(strings.cancelButton) { model.setCutSelection(nil) }
                .buttonStyle(RecorderToolbarButtonStyle())
                .fixedSize()
        } else {
            HStack(spacing: 6) { openedFileButtons }
                .fixedSize()
        }
    }

    @ViewBuilder
    private var openedFileButtons: some View {
        Button(action: model.beginCut) {
            Label(videoStrings.cutStart, systemImage: "scissors")
        }
        .buttonStyle(RecorderToolbarButtonStyle())
        .screenshotSafeHelp(strings.cutHint)
        openedFileTool(strings.addTextButton, icon: "textformat") {
            model.addText(at: model.sourceTime)
        }
        openedFileTool(captionsTitle, icon: "captions.bubble", action: model.toggleCaptions)
        openedFileTool(strings.addImageButton, icon: "photo") {
            model.addImage(at: model.sourceTime)
        }
        openedFileTool(strings.addBlurButton, icon: "aqi.medium") {
            model.addBlur(at: model.sourceTime)
        }
    }

    private func openedFileTool(_ title: String, icon: String,
                                action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: icon) }
            .buttonStyle(RecorderToolbarButtonStyle())
    }

    private func cutButton(_ selection: ClosedRange<Double>) -> some View {
        Button {
            model.cutSelectedRange()
        } label: {
            Label(strings.cutOutButton + "  "
                  + RecorderSupport.elapsedLabel(
                    seconds: Int((selection.upperBound - selection.lowerBound).rounded())),
                  systemImage: "scissors")
                .font(.system(size: 12, weight: .medium))
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.regular)
        // A deeper red for an opened file, where the words on it are the way to
        // cut and have to be easy to read.
        .tint(model.isImported ? Color(red: 0.82, green: 0.15, blue: 0.14) : .red)
        .disabled(!model.canCutSelection)
    }

    @ViewBuilder
    private var recordingTools: some View {
        Button {
            model.addText(at: model.sourceTime)
        } label: {
            Label(strings.addTextButton, systemImage: "textformat")
                .font(.system(size: 12, weight: .medium))
                // LUSKO: as tall as the buttons beside it, so a wrapped line sits level.
                .frame(height: 30)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(Color(white: 0.8))

        Button(action: model.toggleCaptions) {
            Label(captionsTitle, systemImage: "captions.bubble")
                .font(.system(size: 12, weight: .medium))
                // LUSKO: as tall as the buttons beside it, so a wrapped line sits level.
                .frame(height: 30)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(Color(white: 0.8))

        Button {
            model.addImage(at: model.sourceTime)
        } label: {
            Label(strings.addImageButton, systemImage: "photo")
                .font(.system(size: 12, weight: .medium))
                // LUSKO: as tall as the buttons beside it, so a wrapped line sits level.
                .frame(height: 30)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(Color(white: 0.8))

        Button {
            model.addBlur(at: model.sourceTime)
        } label: {
            Label(strings.addBlurButton, systemImage: "aqi.medium")
                .font(.system(size: 12, weight: .medium))
                // LUSKO: as tall as the buttons beside it, so a wrapped line sits level.
                .frame(height: 30)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(Color(white: 0.8))

        if let selection = model.cutSelection {
            cutButton(selection)
        }
    }

    private var qualityBinding: Binding<String> {
        Binding(get: { model.document.quality },
                set: { value in
                    var next = model.document
                    next.quality = value
                    model.document = next
                })
    }

    private var qualityTitle: String {
        switch model.document.resolvedQuality {
        case .small: return strings.qualitySmall
        case .balanced: return strings.qualityBalanced
        case .high: return strings.qualityHigh
        }
    }

    /// What this preset actually produces for THIS recording. A file size
    /// would be a guess, because a bitrate is a ceiling and screen content
    /// undershoots it hard; the resolution is a fact.
    private var outputSizeLabel: String {
        let size = model.exportSize
        guard size.width > 0 else { return "" }
        return "\(Int(size.width)) × \(Int(size.height))"
    }

    private var timeLabel: String {
        RecorderSupport.elapsedLabel(seconds: Int(model.currentTime))
            + " / "
            + RecorderSupport.elapsedLabel(seconds: Int(model.outputDuration.rounded()))
    }

    // MARK: - Surfaces

    private var stageBackground: some View {
        Rectangle()
            .fill(Color(white: 0.115))
            .overlay {
                LinearGradient(colors: [Color.white.opacity(0.035), .clear],
                               startPoint: .top, endPoint: .bottom)
            }
            .ignoresSafeArea()
    }

    /// Saving keeps the picture visible: a scrim over the whole editor says
    /// "this is hard for me", and it is not.
    /// In a narrow window the band squeezes this chip; the bar gives way
    /// first, so the words never wrap letter by letter.
    private var exportProgressChip: some View {
        HStack(spacing: 8) {
            if model.exportPhase == .uploading {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 20)
            } else {
                ProgressView(value: model.exportProgress)
                    .progressViewStyle(.linear)
                    .frame(minWidth: 24, idealWidth: 110, maxWidth: 110)
            }
            Text(exportProgressLabel)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color(white: 0.8))
                .fixedSize()
            Button(strings.cancelButton) { model.cancelExport() }
                .buttonStyle(.borderless)
                .font(.system(size: 11))
                .foregroundStyle(Color.accentColor)
                .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
        .transition(.opacity)
    }

    private var exportProgressLabel: String {
        switch model.exportPhase {
        case .saving: strings.exportingLabel
        case .compressing: shareStrings.compressing
        case .uploading: shareStrings.uploading
        }
    }

    /// The finished file itself, draggable straight into a chat window and
    /// clickable to show it in the Finder. Ending with the name of a folder
    /// stops one step short of what the person actually wanted.
    private func finishedFileChip(_ url: URL) -> some View {
        Button {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text(url.lastPathComponent)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 190)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .screenshotSafeHelp(l10n.s.cleanerRevealInFinder)
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .transition(.opacity)
    }
}

private struct RecorderSharedLinkView: View {
    let record: RecordingShareRecord
    let strings: ScreenshotFeatureStrings
    let close: () -> Void
    @State private var deleting = false
    @State private var showingDeleteError = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Label(strings.sharedLinksTitle, systemImage: "link")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button(strings.done, action: close)
                    .keyboardShortcut(.defaultAction)
            }

            VStack(alignment: .leading, spacing: 7) {
                Text(record.url.absoluteString)
                    .font(.system(.body, design: .rounded))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                HStack(spacing: 4) {
                    Text(strings.expiresLabel)
                    Text(record.expiresAt, style: .relative)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.055),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
            }

            HStack {
                Spacer()
                Button {
                    if RecordingShareService.shared.copy(record.url) {
                        QuickToolHUD.show(icon: "link", message: strings.sharedHUD)
                    } else {
                        NSSound.beep()
                    }
                } label: {
                    Label(strings.copyLink, systemImage: "doc.on.doc")
                }
                .keyboardShortcut("c", modifiers: .command)
                Button(role: .destructive) {
                    deleteLink()
                } label: {
                    if deleting {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label(strings.deleteLink, systemImage: "trash")
                    }
                }
                .disabled(deleting)
            }
        }
        .padding(20)
        .frame(width: 480)
        .alert(strings.deleteFailedHUD, isPresented: $showingDeleteError) {
            Button(strings.done, role: .cancel) {}
        }
    }

    private func deleteLink() {
        deleting = true
        Task { @MainActor in
            do {
                try await RecordingShareService.shared.delete(record)
                QuickToolHUD.show(icon: "link", message: strings.linkDeletedHUD)
                close()
            } catch {
                deleting = false
                showingDeleteError = true
            }
        }
    }
}

// MARK: - Audio timeline

private struct RecorderAudioLane: View {
    @ObservedObject var model: RecorderEditorModel
    let source: RecorderAudioSource

    private var strings: RecorderFeatureStrings {
        FeatureStrings.recorder(L10n.shared.language)
    }

    private var isKept: Bool { model.keepsAudio(source) }
    private var gain: Double { model.audioGain(source) }
    private var tint: Color { source == .system ? .blue : .purple }

    var body: some View {
        HStack(spacing: 8) {
            if model.showsTimeline {
                Spacer(minLength: 0)
            } else {
                waveform
                    .frame(maxWidth: .infinity)
                    .opacity(isKept ? 1 : 0.3)
            }

            Slider(value: Binding(get: { gain },
                                  set: { model.setAudioGain($0, for: source) }),
                   in: RecorderSupport.audioGainRange,
                   onEditingChanged: { $0 ? model.beginDrag() : model.endDrag() })
                .frame(width: 92)
                .disabled(!isKept)
                .screenshotSafeHelp(strings.audioVolumeLabel)
                .accessibilityLabel(strings.audioVolumeLabel)

            Text("\(Int((gain * 100).rounded()))%")
                .font(.system(size: 10, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 34, alignment: .trailing)

            Button { model.toggleAudio(source) } label: {
                Image(systemName: isKept ? "xmark" : "arrow.uturn.backward")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(isKept ? Color.secondary : tint)
            .screenshotSafeHelp(isKept ? strings.removeAudio : strings.restoreAudio)
            .accessibilityLabel(isKept ? strings.removeAudio : strings.restoreAudio)
        }
        .padding(.horizontal, 8)
        .background(tint.opacity(isKept ? 0.11 : 0.04),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(tint.opacity(isKept ? 0.28 : 0.1), lineWidth: 1)
        }
    }

    private var waveform: some View {
        let peaks = model.audioWaveforms[source] ?? []
        return Canvas { context, size in
            guard !peaks.isEmpty, size.width > 0 else {
                let line = Path(CGRect(x: 0, y: size.height / 2, width: size.width, height: 1))
                context.fill(line, with: .color(tint.opacity(0.35)))
                return
            }
            // Long recordings carry more peaks than the timeline needs here.
            let shown = stride(from: 0, to: peaks.count, by: max(1, peaks.count / 220)).map {
                peaks[$0..<min(peaks.count, $0 + max(1, peaks.count / 220))].max() ?? 0
            }
            let step = size.width / CGFloat(shown.count)
            for (index, peak) in shown.enumerated() {
                let height = max(1, CGFloat(peak) * (size.height - 8))
                let rect = CGRect(x: CGFloat(index) * step,
                                  y: (size.height - height) / 2,
                                  width: max(1, step * 0.68),
                                  height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: 0.7),
                             with: .color(tint.opacity(0.8)))
            }
        }
    }
}

private struct RecorderToolbarButtonStyle: ButtonStyle {
    var compact = false
    var destructive = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(destructive ? Color.red : Color.primary)
            .padding(.horizontal, compact ? 0 : 10)
            .frame(width: compact ? 30 : nil, height: 30)
            .background(Color.white.opacity(configuration.isPressed ? 0.11 : 0.055),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.white.opacity(configuration.isPressed ? 0.15 : 0.08),
                                  lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// Two independently clickable parts inside the same recorder-toolbar shell.
/// The primary copy action and its menu keep separate hit targets without
/// giving up the toolbar's pressed fill, typography or dimensions.
private struct RecorderToolbarSplitPartStyle: ButtonStyle {
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Color.primary)
            .padding(.horizontal, compact ? 0 : 10)
            .frame(width: compact ? 30 : nil, height: 30)
            .background(Color.white.opacity(configuration.isPressed ? 0.11 : 0.055))
            .contentShape(Rectangle())
    }
}

// MARK: - Player

/// A plain player layer. SwiftUI's own player brings system transport
/// controls with it, and the editor already has its own.
private struct PlayerSurface: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> NSView {
        let view = LayerBackedPlayerView()
        view.wantsLayer = true
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? LayerBackedPlayerView)?.playerLayer.player = player
    }

    final class LayerBackedPlayerView: NSView {
        let playerLayer = AVPlayerLayer()

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            layer = playerLayer
            layerContentsRedrawPolicy = .duringViewResize
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func layout() {
            super.layout()
            playerLayer.frame = bounds
        }
    }
}

// MARK: - Filmstrip

/// The recording as a strip of frames, with the kept part bright and a handle
/// at each end. Dragging a handle is the whole trim interaction: there is no
/// second place to type numbers, because there does not need to be.
private struct Filmstrip: View {
    @ObservedObject var model: RecorderEditorModel
    private enum Handle { case start, end }

    private let handleWidth: CGFloat = 12
    private let coordinateSpace = "recorderFilmstrip"
    /// Whether the drag in progress is picking a stretch to cut rather than
    /// scrubbing. Decided on its first movement and kept, so letting go of
    /// Shift halfway through does not turn the pick into a scrub.
    @State private var dragPicksCut: Bool?
    /// Where inside the part to cut it was taken hold of.
    @State private var cutGrab: Double?

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            let trim = model.trim
            let startX = position(trim.start, width: width)
            let endX = max(startX + handleWidth * 2, position(trim.end, width: width))

            ZStack(alignment: .topLeading) {
                // The strip itself is what scrubbing listens to. The handles
                // sit above it with their own gestures, so a drag that starts
                // on a handle trims and never moves the playhead too.
                // Dragging across the film scrubs, the way every simple
                // editor does; holding Shift while dragging picks a stretch
                // to remove instead. The picture follows the pointer either
                // way, so a cut can land on the exact moment.
                thumbnails
                    .frame(width: width, height: height)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 2)
                            .onChanged { value in
                                let picksCut = dragPicksCut
                                    ?? NSEvent.modifierFlags.contains(.shift)
                                dragPicksCut = picksCut
                                let to = seconds(at: value.location.x, width: width)
                                if picksCut {
                                    let from = seconds(at: value.startLocation.x, width: width)
                                    model.setCutSelection(min(from, to)...max(from, to))
                                }
                                model.seek(to: to)
                            }
                            .onEnded { _ in dragPicksCut = nil }
                    )
                    .onTapGesture { location in
                        // A click goes to that moment and puts down any
                        // selection, the way clicking away works everywhere.
                        // In an opened file the part has its own Cancel, so
                        // looking around the film does not lose it.
                        if !model.isImported { model.setCutSelection(nil) }
                        model.seek(to: seconds(at: location.x, width: width))
                    }

                // What was already cut out goes dark like the trimmed ends,
                // with a seam at its start you can click to put it back.
                ForEach(Array(model.document.cuts.enumerated()), id: \.offset) { _, cut in
                    let seam = position(cut.start, width: width)
                    let from = max(startX, seam)
                    let to = min(endX, position(cut.end, width: width))
                    Color.black.opacity(0.62)
                        .frame(width: max(0, to - from), height: height)
                        .offset(x: from)
                        .allowsHitTesting(false)
                    Rectangle()
                        .fill(Color.orange.opacity(0.9))
                        .frame(width: 3, height: height)
                        .contentShape(Rectangle().inset(by: -4))
                        .offset(x: max(0, seam - 1.5))
                        .onTapGesture { model.restoreCut(at: cut.start) }
                }

                if let selection = model.cutSelection {
                    let from = position(selection.lowerBound, width: width)
                    let to = position(selection.upperBound, width: width)
                    Rectangle()
                        .fill(Color.red.opacity(0.28))
                        .frame(width: max(1, to - from), height: height)
                        .overlay {
                            Rectangle().strokeBorder(Color.red.opacity(0.9), lineWidth: 1.5)
                        }
                        .offset(x: from)
                        .allowsHitTesting(false)
                }

                Color.black.opacity(0.62)
                    .frame(width: max(0, startX))
                    .allowsHitTesting(false)
                Color.black.opacity(0.62)
                    .frame(width: max(0, width - endX))
                    .offset(x: endX)
                    .allowsHitTesting(false)
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.9), lineWidth: 2)
                    .frame(width: endX - startX)
                    .offset(x: startX)
                    .allowsHitTesting(false)

                handle(height: height)
                    .position(x: startX + handleWidth / 2, y: height / 2)
                    .gesture(drag(.start, width: width))
                handle(height: height)
                    .position(x: endX - handleWidth / 2, y: height / 2)
                    .gesture(drag(.end, width: width))

                if model.isImported, let selection = model.cutSelection {
                    cutControls(selection, width: width, height: height)
                }

                playhead(at: position(model.sourceTime, width: width), height: height)
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .coordinateSpace(.named(coordinateSpace))
        }
    }

    private var thumbnails: some View {
        HStack(spacing: 0) {
            if model.thumbnails.isEmpty {
                Rectangle().fill(Color(white: 0.18))
            } else {
                ForEach(Array(model.thumbnails.enumerated()), id: \.offset) { _, image in
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                }
            }
        }
    }

    /// The part to cut can be dragged by either end, or as a whole.
    @ViewBuilder
    private func cutControls(_ selection: ClosedRange<Double>, width: CGFloat, height: CGFloat) -> some View {
        let from = position(selection.lowerBound, width: width)
        let to = position(selection.upperBound, width: width)
        Color.black.opacity(0.001)
            .frame(width: max(1, to - from), height: height)
            .contentShape(Rectangle())
            .offset(x: from)
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .named(coordinateSpace))
                    .onChanged { value in
                        let grab = cutGrab
                            ?? seconds(at: value.startLocation.x, width: width) - selection.lowerBound
                        cutGrab = grab
                        model.moveCut(to: seconds(at: value.location.x, width: width) - grab)
                    }
                    .onEnded { _ in cutGrab = nil }
            )
        handle(height: height, colour: .red)
            .position(x: from + handleWidth / 2, y: height / 2)
            .gesture(cutDrag(.start, width: width))
        handle(height: height, colour: .red)
            .position(x: to - handleWidth / 2, y: height / 2)
            .gesture(cutDrag(.end, width: width))
    }

    private func cutDrag(_ edge: RecorderTimeline.Edge, width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(coordinateSpace))
            .onChanged { value in
                // Both ends stay wide enough apart to be taken hold of again.
                model.moveCutEdge(edge,
                                  to: seconds(at: value.location.x, width: width),
                                  shortest: Double((handleWidth * 2 + 4) / max(1, width)) * model.duration)
            }
    }

    private func handle(height: CGFloat, colour: Color = .accentColor) -> some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(colour)
            .frame(width: handleWidth, height: height)
            .overlay {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(Color.white.opacity(0.85))
                    .frame(width: 2, height: height * 0.36)
            }
            .contentShape(Rectangle().inset(by: -6))
    }

    private func playhead(at x: CGFloat, height: CGFloat) -> some View {
        Rectangle()
            .fill(Color.white)
            .frame(width: 2, height: height)
            .shadow(color: .black.opacity(0.6), radius: 1)
            .offset(x: max(0, x - 1))
            .allowsHitTesting(false)
    }

    private func drag(_ handle: Handle, width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(coordinateSpace))
            .onChanged { value in
                let time = seconds(at: value.location.x, width: width)
                model.beginDrag()
                switch handle {
                case .start: model.setTrimStart(time)
                case .end: model.setTrimEnd(time)
                }
            }
            .onEnded { _ in model.endDrag() }
    }

    private func position(_ seconds: Double, width: CGFloat) -> CGFloat {
        guard model.duration > 0 else { return 0 }
        return CGFloat(max(0, min(1, seconds / model.duration))) * width
    }

    private func seconds(at x: CGFloat, width: CGFloat) -> Double {
        guard width > 0 else { return 0 }
        return Double(max(0, min(1, x / width))) * model.duration
    }
}

// MARK: - Ruler

/// A tick for every press the recording captured. It costs almost nothing,
/// it gives the zooms something to snap onto, and it silently answers the
/// first question anybody asks about an automatic zoom: why is it here.
private struct ClickRuler: View {
    @ObservedObject var model: RecorderEditorModel

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let layout = model.timelineLayout
            let x = { (time: Double) -> CGFloat in
                CGFloat(layout.x(layout.time(ofSource: time, near: model.currentTime), width: Double(width)))
            }
            ZStack(alignment: .topLeading) {
                // The ruler is where scrubbing lives, so the filmstrip below
                // is free to be about picking a stretch to cut.
                Color.black.opacity(0.001)
                    .frame(width: width, height: proxy.size.height)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                let time = layout.time(atX: Double(value.location.x), width: Double(width))
                                if layout.map == nil { model.seek(to: time) } else { model.seekOutput(to: time) }
                            }
                    )
                Rectangle()
                    .fill(Color.white.opacity(0.05))
                    .frame(height: 1)
                    .offset(y: proxy.size.height - 1)
                ForEach(Array(model.pointerTrack.clicks.filter(\.isDown).enumerated()),
                        id: \.offset) { _, click in
                    Rectangle()
                        .fill(Color.white.opacity(0.35))
                        .frame(width: 1.5, height: 7)
                        .offset(x: x(click.time), y: proxy.size.height - 8)
                        // A press in a stretch that was left out has no place.
                        .opacity(layout.map?.outputTimes(forSource: click.time).isEmpty == true ? 0 : 1)
                }
                Rectangle()
                    .fill(Color.white)
                    .frame(width: 2, height: proxy.size.height)
                    .offset(x: CGFloat(layout.x(layout.map == nil ? model.sourceTime : model.currentTime,
                                                width: Double(width))) - 1)
            }
            .clipped()
        }
    }
}
