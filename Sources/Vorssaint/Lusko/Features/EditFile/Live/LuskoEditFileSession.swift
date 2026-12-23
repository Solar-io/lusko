// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One picture being edited by Edit File. It drives the screenshot editor's own model (`ScreenshotEditorModel`): the canvas,
// the marks, cropping and undo are that editor's, and this adds the whole-picture edits, saving a copy and the window.
// Everything here runs on the main thread except the pixels, which are worked out in the background. APP-ONLY.

import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI
import UniformTypeIdentifiers

final class LuskoEditFileSession: ObservableObject {
    /// The original. Read once, before this exists, and never written.
    let source: URL
    /// The picture as it was opened, to look back at and to start over from.
    let opened: CGImage
    let header: LuskoEditFileHeader
    let model: ScreenshotEditorModel

    /// The function whose controls are showing.
    @Published private(set) var openTool: LuskoEditFileTool?
    @Published private(set) var isWorking = false
    @Published private(set) var isSaving = false
    /// The one-click function being worked out.
    @Published private(set) var runningTool: LuskoEditFileTool?
    /// True from letting the brush go until what it covered is gone.
    @Published private(set) var isErasing = false
    /// Where the sliders, the filter and the background stand.
    @Published private(set) var settings = LuskoEditFileSettings()
    /// The picture under every filter, small.
    @Published private(set) var looks: [LuskoEditFileLook: CGImage] = [:]
    /// True while the original is held up.
    @Published private(set) var isComparing = false
    /// Whether the keyboard is on "Hold to see the original". A button acts on Space itself and never says how long it was held.
    var originalHasFocus = false
    @Published var cropShape = LuskoEditFileCropShape.free { didSet { shapeCrop() } }
    @Published var format: LuskoEditFileFormat { didSet { if format != oldValue { copyChanged() } } }
    @Published var quality = LuskoEditFilePicture.startingQuality { didSet { if quality != oldValue { copyChanged() } } }
    /// The size the copy has to be under.
    @Published var limit = LuskoEditFileLimit.none { didSet { if limit != oldValue { copyChanged() } } }
    /// What making it fit takes, for the picture as it is now.
    @Published private(set) var fitNote: String?
    @Published private(set) var isSeeThrough: Bool
    /// The size of the copy as it would be saved now, in bytes, once it is worked out.
    @Published private(set) var copyBytes: Int?
    /// The last copy, until the picture changes again.
    @Published private(set) var saved: URL?
    /// One sentence over the picture, gone after a few seconds.
    @Published private(set) var notice: String?

    /// The files a picture put together from several came from. None of them is ever written over either.
    private var madeFrom: [URL] = []

    /// Where "the same edits on other pictures" stands, and nothing while nobody asked.
    @Published var batch: LuskoEditFileBatchPhase?

    /// The signature kept on this Mac, and the marks a saved copy can get back.
    @Published var signature = LuskoEditFileSignature.load()
    @Published var offer: LuskoEditFileHistory.Kept?
    var colorBeforeHighlighter: ScreenshotSupport.ColorID?

    /// What Retouch paints with (`LuskoEditFileSessionRetouch.swift`).
    let brush = LuskoEditFileBrush()
    var erasing: LuskoEditFileCancel? { didSet { if isErasing != (erasing != nil) { isErasing = erasing != nil } } }
    var shiftWatch: ShiftWatch?
    /// What each way to change the background starts with: what it was the last time.
    var lastBlur = 0.5, lastColor = LuskoEditFileColor.white
    @Published var lastBackdrop: LuskoEditFileBackdrop?

    private(set) weak var window: NSWindow?
    private var watching: Set<AnyCancellable> = []
    private var noticeTimer: DispatchWorkItem?
    private var sizeTimer: DispatchWorkItem?
    private var settleTimer: DispatchWorkItem?
    /// Counts slider movements, so a finished picture older than the slider is not used.
    private var slideTurn = 0
    /// What was asked for while a picture was being worked out.
    private var waiting: [() -> Void] = []
    /// For each picture the sliders made: what it was made from and how, so opening them again goes on from there.
    private var recipes = LuskoEditFileRecipes()
    /// For each picture: the turns and sizes behind it, which another picture can be given too.
    private var stepsMade: [ObjectIdentifier: LuskoEditFileSteps] = [:]
    var steps: LuskoEditFileSteps { stepsMade[ObjectIdentifier(model.baseImage)] ?? LuskoEditFileSteps() }
    var light: LuskoEditFileLight { recipe.settings.light }
    /// The file type asked for, not the PNG it became while something is see-through.
    var chosenFormat: LuskoEditFileFormat { solidFormat ?? format }
    private var isPreviewing = false, previewAgain = false
    private var looksShown: (of: CGImage, settings: LuskoEditFileSettings)?
    /// The file type to go back to when nothing is see-through any more.
    private var solidFormat: LuskoEditFileFormat?
    private var wantsOriginal = false
    /// While the O key is down.
    private var keyWatch: (key: Any?, window: NSObjectProtocol)?
    private let previewer = LuskoEditFilePreviewer()
    private static let pixels = DispatchQueue(label: "cloud.noet.lusko.edit-file", qos: .userInitiated)
    /// Draws only the newest step of a slider, so the slider itself never waits.
    private let previews = DispatchQueue(label: "cloud.noet.lusko.edit-file.preview", qos: .userInteractive)
    private static let sizing = DispatchQueue(label: "cloud.noet.lusko.edit-file.size", qos: .utility)

    private var words: LuskoEditFileStrings { .current }

    init(source: URL, image: CGImage, header: LuskoEditFileHeader, options: LuskoEditFileOptions,
         kept: LuskoEditFileHistory.Kept? = nil) {
        offer = kept
        self.source = source
        self.header = header
        opened = image
        let size = CGSize(width: image.width, height: image.height)
        model = ScreenshotEditorModel(image: image, scale: LuskoEditFileMarks.weight(for: size), luskoIsFile: true)
        let seeThrough = LuskoEditFilePicture.isSeeThrough(image)
        isSeeThrough = seeThrough
        format = .starting(options.format, typeIdentifier: header.typeIdentifier, seeThrough: seeThrough)
        // These arrive just before the value is in place, so they are looked at on the next turn of the run loop.
        model.$baseImage.dropFirst().removeDuplicates { $0 === $1 }.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.pictureChanged() }.store(in: &watching)
        model.$annotations.dropFirst().removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.saved = nil
                self?.offer = nil
            }.store(in: &watching)
        model.$selectedID.dropFirst().removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.selectionChanged($0) }.store(in: &watching)
        model.luskoHeld = { [weak self] in self?.recipes.held(for: $0) ?? [$0] }
        model.luskoDropped = { [weak self] in self?.dropped($0, at: $1) }
        brush.lifted = { [weak self] in self?.brushLifted() }
        measureCopy()
    }

    deinit {
        erasing?.cancel()
        // The last one to hold a closed editor can be a copy still being written elsewhere.
        DispatchQueue.main.async { [id = ObjectIdentifier(self), shiftWatch] in
            shiftWatch.map(Self.stopWatching)
            LuskoEditFileColorPicker.shared.close(for: id)
        }
    }

    /// This picture is in no file yet, so closing asks.
    func wasMade(from files: [URL]) {
        madeFrom = files
        model.luskoNeverSaved()
    }

    // MARK: Choosing a function

    func choose(_ tool: LuskoEditFileTool) {
        whenIdle { [self] in
            finishTyping()
            // Going on to something else keeps the crop on screen. Cancel and Escape are what drop it.
            cropNow()
            switch tool {
            case .improve:
                show(nil)
                edit(tool) { [words] image, _ in LuskoEditFilePicture.improved(image).map { .picture($0) } ?? .unchanged(words.nothingToImprove) }
            case .crop, .turn, .resize, .light, .filters, .retouch, .background, .marks:
                show(openTool == tool ? nil : tool)
            }
        }
    }

    /// Runs `action` now, or right after what is being worked out, a slider that has just been let go included. So Save
    /// pressed a moment too early saves what is on screen.
    func whenIdle(_ action: @escaping () -> Void) {
        if settings != recipe.settings { settle() }
        if !isWorking { erasePainted() }
        if isWorking { waiting.append(action) } else { action() }
    }

    private func finishedWorking() {
        isWorking = false
        runningTool = nil
        while !isWorking, !waiting.isEmpty { waiting.removeFirst()() }
    }

    private func show(_ tool: LuskoEditFileTool?) {
        openTool = tool
        model.selectedID = nil
        switch tool {
        case .crop:
            model.tool = .crop
            cropShape = .free
        case .marks:
            model.tool = .arrow
        default:
            model.tool = .select
        }
        settings = recipe.settings
        if tool == .filters { showLooks() }
        useBrush(tool == .retouch)
        LuskoEditFileColorPicker.shared.close(for: ObjectIdentifier(self))
    }

    /// Clicking a mark on the picture brings up its controls, whatever was open.
    private func selectionChanged(_ id: UUID?) {
        guard id != nil, id == model.selectedID, openTool != .marks, openTool != .crop else { return }
        useBrush(false)
        LuskoEditFileColorPicker.shared.close(for: ObjectIdentifier(self))
        openTool = .marks
    }

    /// Opens the marks' controls with nothing about to be drawn, so what is there can be moved.
    func showMarks() {
        show(.marks)
        model.tool = .select
    }

    // MARK: Whole-picture edits

    enum Outcome {
        /// With how its light and background can still be changed, when they can.
        case picture(CGImage, LuskoEditFileRecipe? = nil)
        /// Nothing was changed, and this is why.
        case unchanged(String)
    }

    /// Works out a new picture away from the main thread and puts it in as one undo step, `unless` it is cancelled first.
    /// `then` comes after that, whatever came of it.
    func edit(_ tool: LuskoEditFileTool? = nil, weight: CGFloat? = nil,
              marks: (([ScreenshotSupport.Annotation]) -> [ScreenshotSupport.Annotation])? = nil,
              unless cancel: LuskoEditFileCancel? = nil,
              step: ((inout LuskoEditFileSteps) -> Void)? = nil,
              then: (() -> Void)? = nil,
              _ work: @escaping (CGImage, LuskoEditFileRecipe) -> Outcome) {
        guard !isWorking else { return }
        let input = model.baseImage, recipe = recipe
        isWorking = true
        runningTool = tool
        Self.pixels.async { [weak self] in
            let outcome = autoreleasepool { work(input, recipe) }
            DispatchQueue.main.async {
                guard let self else { return }
                defer {
                    then?()
                    self.finishedWorking()
                }
                guard input === self.model.baseImage, cancel?.isCancelled != true else { return }
                switch outcome {
                case .unchanged(let reason):
                    self.say(reason)
                case .picture(let output, let next):
                    if let next { self.recipes[output] = next }
                    var steps = self.stepsMade[ObjectIdentifier(input)] ?? LuskoEditFileSteps()
                    // Light the sliders can no longer move is part of the picture now, and another one needs it too.
                    if next == nil, !recipe.settings.light.isNeutral { steps.baked.append(recipe.settings.light) }
                    step?(&steps)
                    self.stepsMade[ObjectIdentifier(output)] = steps
                    let drawn = self.model.annotations
                    self.model.luskoReplace(with: output, annotations: marks?(drawn) ?? drawn, scale: weight ?? self.model.scale)
                    self.keepSeeThrough()
                }
            }
        }
    }

    func turn(_ turn: LuskoEditFileTurn) {
        let size = model.imageSize
        edit(marks: { LuskoEditFileMarks.marks($0, in: size, after: turn) }, step: { $0.turns.append(turn) }) { [words] image, recipe in
            guard let turned = LuskoEditFilePicture.turned(image, turn) else { return .unchanged(words.editFailed) }
            return .picture(turned, recipe.after { LuskoEditFilePicture.turned($0, turn) })
        }
    }

    var pixelSize: LuskoPixelSize { LuskoPixelSize(width: model.baseImage.width, height: model.baseImage.height) }

    /// `share` when a percentage was asked for, which another picture gets as a percentage too. Else it gets the same
    /// longest side.
    func resize(to size: LuskoPixelSize, share: Double? = nil) {
        let now = pixelSize
        guard size != now, size.width > 0, size.height > 0 else { return }
        let factor = CGFloat(size.width) / CGFloat(now.width)
        let asked = share.map(LuskoEditFileSteps.Size.share) ?? .longest(max(size.width, size.height))
        edit(weight: model.scale * factor, marks: { LuskoEditFileMarks.marks($0, scaledBy: factor) },
             step: { $0.resize(asked) }) { [words] image, recipe in
            guard let resized = LuskoEditFilePicture.resized(image, to: size) else { return .unchanged(words.editFailed) }
            return .picture(resized, recipe.after(scale: Double(factor)) { LuskoEditFilePicture.resized($0, to: size) })
        }
    }

    // MARK: Crop

    private func shapeCrop() {
        model.luskoCropRatio = cropShape.ratio
        guard model.tool == .crop else { return }
        let whole = CGRect(origin: .zero, size: model.imageSize)
        model.cropDraft = cropShape.ratio.map { LuskoEditFileCrop.largest(ratio: $0, in: whole) } ?? whole
    }

    /// The crop on the canvas, when it would take something away.
    var pendingCrop: CGRect? {
        guard model.tool == .crop, let draft = model.cropDraft,
              draft != CGRect(origin: .zero, size: model.imageSize) else { return nil }
        return draft
    }

    func applyCrop() {
        whenIdle { [self] in
            cropNow()
            show(nil)
        }
    }

    func cancelCrop() { whenIdle { [self] in show(nil) } }

    /// What is left keeps its light and background open to change. A vignette is drawn again, because it belongs to the picture's edge.
    private func cropNow() {
        guard let draft = pendingCrop else { return }
        let before = model.baseImage
        let area = ScreenshotSupport.pixelSnappedCropRect(draft, within: CGRect(origin: .zero, size: model.imageSize))
        let next = recipe.after { $0.cropping(to: area) }
        model.luskoApplyCrop(redrawn: next.flatMap { $0.settings.light.vignette > 0 ? $0.picture() : nil })
        if let next, model.baseImage !== before { recipes[model.baseImage] = next }
        if model.baseImage !== before { stepsMade[ObjectIdentifier(model.baseImage)] = stepsMade[ObjectIdentifier(before)] }
    }

    // MARK: Sliders and filters

    /// How the picture on the canvas came about. One no slider has touched is where they start.
    private var recipe: LuskoEditFileRecipe { recipes[model.baseImage] }

    /// Every step of a drag. The canvas shows a small version until the slider rests.
    func slide(_ wanted: LuskoEditFileSettings, dragging: Bool) {
        guard wanted != settings else { return }
        settings = wanted
        slideTurn += 1
        showPreview()
        // The arrow keys move a slider without a start or an end.
        settleTimer?.cancel()
        guard !dragging else { return }
        let timer = DispatchWorkItem { [weak self] in self?.settle() }
        settleTimer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: timer)
    }

    /// A button that moves sliders is a whole movement of its own.
    func choose(_ wanted: LuskoEditFileSettings) {
        slide(wanted, dragging: true)
        settle()
    }

    private func showPreview() {
        guard !isPreviewing else {
            previewAgain = true
            return
        }
        (isPreviewing, previewAgain) = (true, false)
        let now = model.baseImage, recipe = recipe, wanted = settings
        let marks = model.annotations, weight = model.scale
        previews.async { [weak self, previewer] in
            let standIn = autoreleasepool { () -> LuskoEditFileStandIn? in
                guard let image = previewer.preview(recipe, wanted) else { return nil }
                let full = LuskoEditFileLeaning(wanted.lean, of: CGSize(width: recipe.from.width, height: recipe.from.height)).size
                return LuskoEditFileStandIn(image, marks: recipe.marks(marks, at: wanted.lean).moved, scale: weight, onWidth: full.width,
                                            crop: .fineGrid)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.isPreviewing = false
                if now === self.model.baseImage {
                    self.model.luskoPreview = self.settings == self.recipe.settings ? nil : standIn
                }
                if self.previewAgain { self.showPreview() }
            }
        }
    }

    /// Puts what the sliders show into the picture, as one undo step from the picture they started on.
    func settle() {
        settleTimer?.cancel()
        let now = model.baseImage, recipe = recipe, wanted = settings
        guard wanted != recipe.settings else {
            // Back where it was. A picture still being worked out for a place in between is not wanted any more.
            slideTurn += 1
            model.luskoPreview = nil
            finishedWorking()
            return
        }
        let turn = slideTurn
        isWorking = true
        if wanted.background.kind != recipe.settings.background.kind { runningTool = .background }
        Self.pixels.async { [weak self] in
            // The first other background waits here for the subject to be found.
            let (ready, made) = autoreleasepool {
                let ready = recipe.ready(for: wanted.background)
                return (ready, ready.flatMap { $0.made(with: wanted).map(Result.success) ?? .failure(.failed) })
            }
            DispatchQueue.main.async {
                guard let self else { return }
                if case .success(let ready) = ready, ready.subject !== recipe.subject, now === self.model.baseImage { self.recipes[now] = ready }
                // Moved again meanwhile: the movement's own end takes over.
                guard turn == self.slideTurn else { return self.showPreview() }
                defer { self.finishedWorking() }
                guard now === self.model.baseImage, case .success(var made) = made else {
                    self.settings = self.recipe.settings
                    self.model.luskoPreview = nil
                    if case .failure(let reason) = made { self.say(self.words.unchanged(reason, wanted.background)) }
                    return
                }
                let marks = recipe.marks(self.model.annotations, at: wanted.lean)
                made.recipe.marks = marks.placed
                self.recipes[made.picture] = made.recipe
                self.stepsMade[ObjectIdentifier(made.picture)] = self.stepsMade[ObjectIdentifier(now)]
                self.use(made.picture, marks: marks.moved, leaned: wanted.lean != recipe.settings.lean)
            }
        }
    }

    private func use(_ picture: CGImage, marks: [ScreenshotSupport.Annotation], leaned: Bool) {
        let draft = pendingCrop
        let factor = CGFloat(picture.width) / CGFloat(model.baseImage.width)
        // Marks to come are measured for the trimmed picture, unless some are drawn that they should match.
        let weight = leaned && marks.isEmpty
            ? LuskoEditFileMarks.weight(for: CGSize(width: picture.width, height: picture.height)) : model.scale
        model.luskoReplace(with: picture, annotations: marks, scale: weight)
        keepSeeThrough()
        guard model.tool == .crop else { return }
        // An area already drawn stays where it was on the screen.
        shapeCrop()
        guard let draft else { return }
        let area = CGRect(x: draft.minX * factor, y: draft.minY * factor, width: draft.width * factor, height: draft.height * factor)
        // In whole pixels, and a square one still square.
        model.cropDraft = cropShape.ratio.map { LuskoEditFileCrop.largest(ratio: $0, in: area) }
            ?? ScreenshotSupport.pixelSnappedCropRect(area, within: CGRect(origin: .zero, size: model.imageSize))
    }

    /// The filters on the person's own picture, worked out again only when something under them has changed.
    private func showLooks() {
        let recipe = recipe
        var settings = recipe.settings
        settings.light = settings.light.with(.none)
        guard looksShown?.of !== recipe.straight || looksShown?.settings != settings else { return }
        looksShown = (recipe.straight, settings)
        previews.async { [weak self] in
            let made = autoreleasepool { LuskoEditFilePreviewer.thumbnails(recipe, side: 320) }
            DispatchQueue.main.async {
                guard let self, self.looksShown?.of === recipe.straight, self.looksShown?.settings == settings else { return }
                self.looks = made
            }
        }
    }

    // MARK: The original

    /// Whether anything is different from the picture as it was opened.
    var isChanged: Bool { model.baseImage !== opened || !model.annotations.isEmpty }

    var showsOriginalInPlace: Bool { opened.width == model.baseImage.width && opened.height == model.baseImage.height }

    /// Shows the picture as it was opened for as long as it is held up. One of the same size lies exactly over this one;
    /// another is shown whole, in the middle (`LuskoEditFileView`).
    func compare(_ on: Bool) {
        wantsOriginal = on
        guard on else {
            guard isComparing else { return }
            isComparing = false
            model.luskoPreview = nil
            return
        }
        whenIdle { [self] in
            guard wantsOriginal, !isComparing, isChanged else { return }
            finishTyping()
            isComparing = true
            if showsOriginalInPlace { model.luskoPreview = LuskoEditFileStandIn(opened, crop: .hidden) }
        }
    }

    /// The O key, or Space on the button, holds the original up until it is let go, or until another window takes the keyboard.
    private func compareWhileDown(_ code: UInt16) {
        guard keyWatch == nil else { return }
        let letGo: () -> Void = { [weak self] in
            guard let self, let watch = self.keyWatch else { return }
            if let key = watch.key { NSEvent.removeMonitor(key) }
            NotificationCenter.default.removeObserver(watch.window)
            self.keyWatch = nil
            self.compare(false)
        }
        keyWatch = (NSEvent.addLocalMonitorForEvents(matching: .keyUp) { event in
            guard event.keyCode == code else { return event }
            letGo()
            return nil
        }, NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { _ in letGo() })
        compare(true)
    }

    /// Back to the picture as it was opened, as one step that undo takes back.
    func startOver() {
        whenIdle { [self] in
            finishTyping()
            guard isChanged else { return }
            model.luskoReplace(with: opened, annotations: [], scale: LuskoEditFileMarks.weight(for: CGSize(width: opened.width, height: opened.height)))
            if model.tool == .crop { shapeCrop() }
        }
    }

    // MARK: Marks

    /// The mark whose choices are showing: the picked one, else the one about to be drawn.
    var activeMark: ScreenshotSupport.Tool {
        model.annotations.first { $0.id == model.selectedID }?.tool ?? model.tool
    }

    /// Text being typed on the canvas becomes a mark before anything else happens to the picture.
    func finishTyping() {
        guard let id = model.editingTextID else { return }
        func typing(in view: NSView) -> LuskoInlineTextView? {
            if let found = view as? LuskoInlineTextView { return found }
            for child in view.subviews { if let found = typing(in: child) { return found } }
            return nil
        }
        let written = model.annotations.first { $0.id == id }?.text ?? ""
        model.commitText(id, text: window?.contentView.flatMap(typing)?.string ?? written)
    }

    // MARK: Undo

    func undo() {
        // A stroke not erased yet goes first, and one being erased is not finished.
        if cancelErase() || brush.dropLast() { return }
        whenIdle { [self] in
            finishTyping()
            model.undo()
        }
    }

    func redo() {
        whenIdle { [self] in
            finishTyping()
            model.redo()
        }
    }

    /// After every new picture, whoever made it: an edit here, a crop, undo or redo.
    private func pictureChanged() {
        (saved, offer) = (nil, nil)
        recipes.keep(only: model.luskoPictures)
        let living = Set(model.luskoPictures.map(ObjectIdentifier.init))
        stepsMade = stepsMade.filter { living.contains($0.key) }
        settings = recipe.settings
        if openTool == .filters { showLooks() }
        keepSeeThrough()
        if model.tool == .crop, model.cropDraft == nil { shapeCrop() }
        measureCopy()
    }

    // MARK: The copy

    /// JPEG would fill a removed background straight back in, so the copy becomes a PNG then, and what it was before as soon
    /// as nothing is see-through any more.
    private func keepSeeThrough() {
        let isNow = LuskoEditFilePicture.isSeeThrough(model.baseImage)
        guard isNow != isSeeThrough else { return }
        isSeeThrough = isNow
        if isNow, !format.keepsSeeThrough {
            solidFormat = format
            format = .png
        } else if !isNow, let before = solidFormat {
            solidFormat = nil
            if format == .png { format = before }
        }
    }

    private func copyChanged() {
        saved = nil
        measureCopy()
    }

    /// Saves the picture to memory to see how large the file would be. Marks weigh next to nothing and are left out.
    private func measureCopy() {
        sizeTimer?.cancel()
        (copyBytes, fitNote) = (nil, nil)
        let image = model.baseImage, format = format, quality = quality, dpi = header.dpi, limit = limit.bytes
        var timer: DispatchWorkItem?
        timer = DispatchWorkItem { [weak self] in
            let made = autoreleasepool {
                LuskoEditFileFit.copy(image, as: format, quality: quality, dpi: dpi, under: limit,
                                      isCancelled: { timer?.isCancelled != false })
            }
            DispatchQueue.main.async {
                guard let self, timer?.isCancelled == false else { return }
                self.copyBytes = made?.data.count
                self.fitNote = made.map { self.words.fitted(quality: $0.quality, size: $0.size) }
                    ?? (limit == nil ? nil : self.words.cannotFit)
                timer = nil
            }
        }
        sizeTimer = timer
        if let timer { Self.sizing.asyncAfter(deadline: .now() + 0.35, execute: timer) }
    }

    /// The picture with everything on it, in its own colours.
    func finishedPicture() -> CGImage? {
        finishTyping()
        if pendingCrop != nil {
            cropNow()
            show(nil)
        }
        let base = model.baseImage
        guard !model.annotations.isEmpty else { return base }
        guard let canvas = LuskoEditFilePicture.canvas(base.width, base.height, like: base, seeThrough: true) else { return nil }
        let whole = CGRect(x: 0, y: 0, width: base.width, height: base.height)
        canvas.draw(base, in: whole)
        canvas.translateBy(x: 0, y: whole.height)
        canvas.scaleBy(x: 1, y: -1)
        ScreenshotRenderer.drawAnnotations(model.annotations, in: canvas, blurSources: model.blurSources,
                                           imageSize: whole.size, scale: model.scale, annotationShadowsEnabled: false,
                                           spotlightDimStrength: model.spotlightDimStrength)
        guard let drawn = canvas.makeImage(), !LuskoEditFilePicture.hasAlpha(base) else { return canvas.makeImage() }
        return LuskoEditFilePicture.overWhite(drawn)
    }

    /// The copy's bytes, under the size limit if there is one, and what that took.
    func copyData(_ done: @escaping (LuskoEditFileCopy?) -> Void) {
        guard let picture = finishedPicture() else { return done(nil) }
        let format = format, quality = quality, dpi = header.dpi, limit = limit.bytes
        isSaving = true
        // Holds on to itself, so a window closed at this moment still gets its copy written.
        Self.pixels.async { [self] in
            let made = autoreleasepool { LuskoEditFileFit.copy(picture, as: format, quality: quality, dpi: dpi, under: limit) }
            DispatchQueue.main.async { [self] in
                isSaving = false
                done(made)
            }
        }
    }

    var cannotWrite: String { limit == .none ? words.editFailed : words.cannotFit }

    func save(closing: Bool = false) {
        whenIdle { [self] in saveNow(closing: closing) }
    }

    private func saveNow(closing: Bool) {
        guard !isSaving else { return }
        let folder = LuskoEditFileDefaults.load().destination(for: source)
        let format = format
        copyData { [weak self] made in
            guard let self else { return }
            guard let made else { return self.say(self.cannotWrite) }
            let data = made.data
            let kept = self.toRemember
            do {
                let url = try LuskoEditFilePlan.writeCopy(data, of: self.source, to: folder, word: self.words.editedWord,
                                                          fileExtension: format.fileExtension)
                Self.remember(kept, for: data)
                self.didSave(url, closing: closing)
                if let done = self.words.fitted(quality: made.quality, size: made.size) { self.say(done) }
            } catch {
                self.say(self.words.saveFailed)
                self.askWhere(data, format: format, closing: closing)
            }
        }
    }

    func saveElsewhere() {
        whenIdle { [self] in saveElsewhereNow() }
    }

    private func saveElsewhereNow() {
        guard !isSaving else { return }
        let format = format
        copyData { [weak self] made in
            guard let self else { return }
            guard let made else { return self.say(self.cannotWrite) }
            if let done = self.words.fitted(quality: made.quality, size: made.size) { self.say(done) }
            self.askWhere(made.data, format: format, closing: false)
        }
    }

    private func askWhere(_ data: Data, format: LuskoEditFileFormat, closing: Bool) {
        guard let window else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(format.typeIdentifier)].compactMap { $0 }
        panel.directoryURL = LuskoEditFileDefaults.load().destination(for: source)
        panel.nameFieldStringValue = LuskoEditFilePlan.copyName(of: source.lastPathComponent, word: words.editedWord,
                                                                fileExtension: format.fileExtension, number: 1)
        let kept = toRemember
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            do {
                try LuskoEditFilePlan.write(data, of: self.source, to: url, alsoKeeping: self.madeFrom)
                Self.remember(kept, for: data)
                self.didSave(url, closing: closing)
            } catch LuskoEditFilePlan.WriteError.original {
                self.say(self.words.isOriginal)
            } catch {
                self.say(self.words.saveFailed)
            }
        }
    }

    private func didSave(_ url: URL, closing: Bool) {
        model.markExported()
        saved = url
        if closing { window?.close() }
    }

    private func copyToClipboard() {
        whenIdle { [self] in
            guard let picture = finishedPicture() else { return }
            let payload = ScreenshotEditorController.clipboardPayload(from: ScreenshotRenderer.Export(image: picture, scale: 1))
            if ScreenshotEditorController.copyClipboardPayload(payload) { say(words.copied) }
        }
    }

    // MARK: Telling

    func say(_ sentence: String) {
        notice = sentence
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: sentence, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        noticeTimer?.cancel()
        let timer = DispatchWorkItem { [weak self] in self?.notice = nil }
        noticeTimer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: timer)
    }

    // MARK: Window

    private static var openedWindows = 0

    func makeWindow(controller: ScreenshotEditorController) -> NSWindow {
        let visible = NSScreen.pointerVisibleFrame
        let host = NSHostingController(rootView: LuskoEditFileView(session: self, model: model, controller: controller)
            .frame(minWidth: 760, minHeight: 520))
        host.sizingOptions = [.minSize]
        let window = NSWindow(contentViewController: host)
        window.title = source.lastPathComponent
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.backgroundColor = LuskoTheme.windowNS
        // Dragging draws on the picture. Only the bar at the top moves the window.
        window.isMovableByWindowBackground = false
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.collectionBehavior = [.fullScreenPrimary, .moveToActiveSpace]
        window.setContentSize(NSSize(width: min(1160, visible.width * 0.92), height: min(780, visible.height * 0.9)))
        window.center()
        let step = CGFloat(Self.openedWindows % 6) * 26
        Self.openedWindows += 1
        window.setFrameOrigin(NSPoint(x: window.frame.minX + step, y: window.frame.minY - step))
        self.window = window
        return window
    }

    /// Asked when there are edits no copy has.
    func mayClose() -> Bool {
        let alert = NSAlert()
        alert.messageText = words.closeTitle
        alert.informativeText = words.closeMessage
        alert.addButton(withTitle: words.saveCopy)
        alert.addButton(withTitle: words.closeAnyway)
        alert.addButton(withTitle: words.cancel)
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            save(closing: true)
            return false
        case .alertSecondButtonReturn:
            return true
        default:
            return false
        }
    }

    /// The keys that still work while somebody types in a field or on the canvas.
    func handleKeyWhileTyping(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command), [kVK_ANSI_S, kVK_ANSI_W].contains(Int(event.keyCode)) else { return false }
        return handleKey(event)
    }

    /// True when the key did something. Typing in a field or on the canvas never reaches this.
    func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = Int(event.keyCode)
        // Shift may be down here: it is what collects strokes.
        if key == kVK_Escape, cancelErase() || dropPainted() { return true }
        if flags.contains(.command) {
            switch key {
            case kVK_ANSI_Z where !brush.strokes.isEmpty: undo()
            case kVK_ANSI_Z: flags.contains(.shift) ? redo() : undo()
            case kVK_ANSI_S: flags.contains(.shift) ? saveElsewhere() : save()
            case kVK_ANSI_C: copyToClipboard()
            case kVK_ANSI_V: pastePicture()
            case kVK_ANSI_P: printPicture()
            case kVK_ANSI_D:
                guard model.selectedID != nil else { return false }
                duplicate()
            case kVK_ANSI_W: window?.performClose(nil)
            case kVK_ANSI_0: model.zoomOverride = nil
            case kVK_ANSI_Equal: model.adjustZoom(by: 1.25)
            case kVK_ANSI_Minus: model.adjustZoom(by: 0.8)
            default: return false
            }
            return true
        }
        // The arrows move the picked mark, unless the keyboard is on a slider or another control.
        let arrows = [kVK_LeftArrow: (-1.0, 0.0), kVK_RightArrow: (1, 0), kVK_UpArrow: (0, -1), kVK_DownArrow: (0, 1)]
        if let (x, y) = arrows[key], flags.subtracting(.shift).isEmpty, model.selectedID != nil, !(window?.firstResponder is NSControl) {
            nudge(x: x, y: y, big: flags.contains(.shift), repeating: event.isARepeat)
            return true
        }
        guard flags.isEmpty else { return false }
        switch key {
        case kVK_Delete, kVK_ForwardDelete:
            guard model.selectedID != nil else { return false }
            model.deleteSelected()
        case kVK_ANSI_O, kVK_Space:
            guard isChanged, key == kVK_ANSI_O || originalHasFocus else { return false }
            if !event.isARepeat { compareWhileDown(event.keyCode) }
        case kVK_Return, kVK_ANSI_KeypadEnter:
            guard openTool == .crop else { return false }
            applyCrop()
        case kVK_Escape:
            if model.selectedID != nil { model.selectedID = nil } else if openTool != nil { show(nil) } else { return false }
        default:
            return false
        }
        return true
    }
}
