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
    let header: LuskoEditFileHeader
    let model: ScreenshotEditorModel

    /// The function whose controls are showing.
    @Published private(set) var openTool: LuskoEditFileTool?
    @Published private(set) var isWorking = false
    @Published private(set) var isSaving = false
    /// The one-click function being worked out.
    @Published private(set) var runningTool: LuskoEditFileTool?
    @Published private(set) var light = LuskoEditFileLight()
    @Published var cropShape = LuskoEditFileCropShape.free { didSet { shapeCrop() } }
    @Published var format: LuskoEditFileFormat { didSet { if format != oldValue { copyChanged() } } }
    @Published var quality = LuskoEditFilePicture.startingQuality { didSet { if quality != oldValue { copyChanged() } } }
    @Published private(set) var isSeeThrough: Bool
    /// The size of the copy as it would be saved now, in bytes, once it is worked out.
    @Published private(set) var copyBytes: Int?
    /// The last copy, until the picture changes again.
    @Published private(set) var saved: URL?
    /// One sentence over the picture, gone after a few seconds.
    @Published private(set) var notice: String?

    private weak var window: NSWindow?
    private var watching: Set<AnyCancellable> = []
    private var noticeTimer: DispatchWorkItem?
    private var sizeTimer: DispatchWorkItem?
    private var lightTimer: DispatchWorkItem?
    /// Counts slider movements, so a finished picture older than the slider is not used.
    private var lightTurn = 0
    /// What was asked for while a picture was being worked out.
    private var waiting: [() -> Void] = []
    /// For each picture the sliders made: what it was made from and how, so opening them again goes on from there.
    private var lightOrigins: [ObjectIdentifier: (from: CGImage, light: LuskoEditFileLight)] = [:]
    private var small: (of: CGImage, image: CGImage)?
    private static let pixels = DispatchQueue(label: "cloud.noet.lusko.edit-file", qos: .userInitiated)
    private static let sizing = DispatchQueue(label: "cloud.noet.lusko.edit-file.size", qos: .utility)

    private var words: LuskoEditFileStrings { .current }

    init(source: URL, image: CGImage, header: LuskoEditFileHeader, options: LuskoEditFileOptions) {
        self.source = source
        self.header = header
        let size = CGSize(width: image.width, height: image.height)
        model = ScreenshotEditorModel(image: image, scale: LuskoEditFileMarks.weight(for: size), luskoIsFile: true)
        let seeThrough = LuskoEditFilePicture.isSeeThrough(image)
        isSeeThrough = seeThrough
        format = .starting(options.format, typeIdentifier: header.typeIdentifier, seeThrough: seeThrough)
        // These arrive just before the value is in place, so they are looked at on the next turn of the run loop.
        model.$baseImage.dropFirst().removeDuplicates { $0 === $1 }.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.pictureChanged() }.store(in: &watching)
        model.$annotations.dropFirst().removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.saved = nil }.store(in: &watching)
        model.$selectedID.dropFirst().removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.selectionChanged($0) }.store(in: &watching)
        measureCopy()
    }

    // MARK: Choosing a function

    func choose(_ tool: LuskoEditFileTool) {
        whenIdle { [self] in
            finishTyping()
            // Going on to something else keeps the crop on screen. Cancel and Escape are what drop it.
            if pendingCrop != nil { model.luskoApplyCrop() }
            switch tool {
            case .improve:
                show(nil)
                runningTool = tool
                edit { [words] in LuskoEditFilePicture.improved($0).map(Outcome.picture) ?? .unchanged(words.nothingToImprove) }
            case .cutout:
                show(nil)
                runningTool = tool
                removeBackground()
            case .crop, .turn, .resize, .light, .marks:
                show(openTool == tool ? nil : tool)
            }
        }
    }

    /// Runs `action` now, or right after what is being worked out, a slider that has just been let go included. So Save
    /// pressed a moment too early saves what is on screen.
    private func whenIdle(_ action: @escaping () -> Void) {
        if light != (lightOrigins[ObjectIdentifier(model.baseImage)]?.light ?? LuskoEditFileLight()) { settleLight() }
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
        light = lightOrigins[ObjectIdentifier(model.baseImage)]?.light ?? LuskoEditFileLight()
    }

    /// Clicking a mark on the picture brings up its controls, whatever was open.
    private func selectionChanged(_ id: UUID?) {
        guard id != nil, id == model.selectedID, openTool != .marks, openTool != .crop else { return }
        openTool = .marks
    }

    // MARK: Whole-picture edits

    private enum Outcome {
        case picture(CGImage)
        /// Nothing was changed, and this is why.
        case unchanged(String)
    }

    /// Works out a new picture away from the main thread and puts it in as one undo step.
    private func edit(weight: CGFloat? = nil,
                      marks: (([ScreenshotSupport.Annotation]) -> [ScreenshotSupport.Annotation])? = nil,
                      then: (() -> Void)? = nil,
                      _ work: @escaping (CGImage) -> Outcome) {
        guard !isWorking else { return }
        let input = model.baseImage
        isWorking = true
        Self.pixels.async { [weak self] in
            let outcome = autoreleasepool { work(input) }
            DispatchQueue.main.async {
                guard let self else { return }
                defer { self.finishedWorking() }
                guard input === self.model.baseImage else { return }
                switch outcome {
                case .unchanged(let reason):
                    self.say(reason)
                case .picture(let output):
                    let drawn = self.model.annotations
                    self.model.luskoReplace(with: output, annotations: marks?(drawn) ?? drawn, scale: weight ?? self.model.scale)
                    then?()
                }
            }
        }
    }

    func turn(_ turn: LuskoEditFileTurn) {
        let size = model.imageSize
        edit(marks: { LuskoEditFileMarks.marks($0, in: size, after: turn) }) { [words] in
            LuskoEditFilePicture.turned($0, turn).map(Outcome.picture) ?? .unchanged(words.editFailed)
        }
    }

    var pixelSize: LuskoPixelSize { LuskoPixelSize(width: model.baseImage.width, height: model.baseImage.height) }

    func resize(to size: LuskoPixelSize) {
        let now = pixelSize
        guard size != now, size.width > 0, size.height > 0 else { return }
        let factor = CGFloat(size.width) / CGFloat(now.width)
        edit(weight: model.scale * factor, marks: { LuskoEditFileMarks.marks($0, scaledBy: factor) }) { [words] in
            LuskoEditFilePicture.resized($0, to: size).map(Outcome.picture) ?? .unchanged(words.editFailed)
        }
    }

    private func removeBackground() {
        let use: () -> Void = { [weak self] in
            // JPEG would fill the background straight back in.
            guard let self, !self.format.keepsSeeThrough else { return }
            self.format = .png
        }
        edit(then: use) { [words] in
            switch LuskoEditFilePicture.withoutBackground($0) {
            case .success(let cutout): return .picture(cutout)
            case .failure(.noSubject): return .unchanged(words.noSubject)
            case .failure(.failed): return .unchanged(words.cutoutFailed)
            }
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
        if pendingCrop != nil { model.luskoApplyCrop() }
        show(nil)
    }

    func cancelCrop() { show(nil) }

    // MARK: Brightness and contrast

    /// Every step of a drag. The canvas shows a small version until the slider rests.
    func slide(_ light: LuskoEditFileLight, dragging: Bool) {
        guard light != self.light else { return }
        self.light = light
        lightTurn += 1
        let origin = lightOrigins[ObjectIdentifier(model.baseImage)]?.from ?? model.baseImage
        if small?.of !== origin { small = (origin, LuskoEditFilePicture.preview(of: origin)) }
        if let small { model.luskoPreview = LuskoEditFilePicture.lit(small.image, light) }
        // The arrow keys move a slider without a start or an end.
        lightTimer?.cancel()
        guard !dragging else { return }
        let timer = DispatchWorkItem { [weak self] in self?.settleLight() }
        lightTimer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: timer)
    }

    /// Puts what the sliders show into the picture, as one undo step from the picture they started on.
    func settleLight() {
        lightTimer?.cancel()
        let now = model.baseImage
        let kept = lightOrigins[ObjectIdentifier(now)]
        let light = light
        guard light != kept?.light ?? LuskoEditFileLight() else {
            // Back where it was. A picture still being worked out for a place in between is not wanted any more.
            lightTurn += 1
            model.luskoPreview = nil
            finishedWorking()
            return
        }
        let origin = kept?.from ?? now
        let turn = lightTurn
        isWorking = true
        Self.pixels.async { [weak self] in
            let output = autoreleasepool { LuskoEditFilePicture.lit(origin, light) }
            DispatchQueue.main.async {
                guard let self else { return }
                // Moved again meanwhile: the movement's own end takes over.
                guard turn == self.lightTurn else { return }
                defer { self.finishedWorking() }
                guard now === self.model.baseImage, let output else {
                    self.model.luskoPreview = nil
                    return
                }
                if !light.isNeutral { self.lightOrigins[ObjectIdentifier(output)] = (origin, light) }
                self.model.luskoReplace(with: output, annotations: self.model.annotations, scale: self.model.scale)
            }
        }
    }

    func resetLight() {
        slide(LuskoEditFileLight(), dragging: true)
        settleLight()
    }

    // MARK: Marks

    func draw(with tool: ScreenshotSupport.Tool) {
        finishTyping()
        model.tool = tool
    }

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
        saved = nil
        let living = Set(model.luskoPictures.map(ObjectIdentifier.init))
        lightOrigins = lightOrigins.filter { living.contains($0.key) }
        small = nil
        light = lightOrigins[ObjectIdentifier(model.baseImage)]?.light ?? LuskoEditFileLight()
        isSeeThrough = LuskoEditFilePicture.isSeeThrough(model.baseImage)
        if model.tool == .crop, model.cropDraft == nil { shapeCrop() }
        measureCopy()
    }

    // MARK: The copy

    private func copyChanged() {
        saved = nil
        measureCopy()
    }

    /// Saves the picture to memory to see how large the file would be. Marks weigh next to nothing and are left out.
    private func measureCopy() {
        sizeTimer?.cancel()
        copyBytes = nil
        let image = model.baseImage, format = format, quality = quality, dpi = header.dpi
        var timer: DispatchWorkItem?
        timer = DispatchWorkItem { [weak self] in
            let bytes = autoreleasepool { LuskoEditFilePicture.data(image, as: format, quality: quality, dpi: dpi)?.count }
            DispatchQueue.main.async {
                guard let self, timer?.isCancelled == false else { return }
                self.copyBytes = bytes
                timer = nil
            }
        }
        sizeTimer = timer
        if let timer { Self.sizing.asyncAfter(deadline: .now() + 0.35, execute: timer) }
    }

    /// The picture with everything on it, in its own colours.
    private func finishedPicture() -> CGImage? {
        finishTyping()
        if pendingCrop != nil { applyCrop() }
        let base = model.baseImage
        guard !model.annotations.isEmpty else { return base }
        guard let canvas = LuskoEditFilePicture.canvas(base.width, base.height, like: base, seeThrough: true) else { return nil }
        let whole = CGRect(x: 0, y: 0, width: base.width, height: base.height)
        canvas.draw(base, in: whole)
        canvas.translateBy(x: 0, y: whole.height)
        canvas.scaleBy(x: 1, y: -1)
        ScreenshotRenderer.drawAnnotations(model.annotations, in: canvas, blurSources: model.blurSources,
                                           imageSize: whole.size, scale: model.scale, annotationShadowsEnabled: false)
        guard let drawn = canvas.makeImage(), !LuskoEditFilePicture.hasAlpha(base) else { return canvas.makeImage() }
        return LuskoEditFilePicture.overWhite(drawn)
    }

    private func copyData(_ done: @escaping (Data?) -> Void) {
        guard let picture = finishedPicture() else { return done(nil) }
        let format = format, quality = quality, dpi = header.dpi
        isSaving = true
        // Holds on to itself, so a window closed at this moment still gets its copy written.
        Self.pixels.async { [self] in
            let data = autoreleasepool { LuskoEditFilePicture.data(picture, as: format, quality: quality, dpi: dpi) }
            DispatchQueue.main.async { [self] in
                isSaving = false
                done(data)
            }
        }
    }

    func save(closing: Bool = false) {
        whenIdle { [self] in saveNow(closing: closing) }
    }

    private func saveNow(closing: Bool) {
        guard !isSaving else { return }
        let folder = LuskoEditFileDefaults.load().destination(for: source)
        let format = format
        copyData { [weak self] data in
            guard let self else { return }
            guard let data else { return self.say(self.words.editFailed) }
            do {
                let url = try LuskoEditFilePlan.writeCopy(data, of: self.source, to: folder, word: self.words.editedWord,
                                                          fileExtension: format.fileExtension)
                self.didSave(url, closing: closing)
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
        copyData { [weak self] data in
            guard let self else { return }
            guard let data else { return self.say(self.words.editFailed) }
            self.askWhere(data, format: format, closing: false)
        }
    }

    private func askWhere(_ data: Data, format: LuskoEditFileFormat, closing: Bool) {
        guard let window else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(format.typeIdentifier)].compactMap { $0 }
        panel.directoryURL = LuskoEditFileDefaults.load().destination(for: source)
        panel.nameFieldStringValue = LuskoEditFilePlan.copyName(of: source.lastPathComponent, word: words.editedWord,
                                                                fileExtension: format.fileExtension, number: 1)
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            do {
                try LuskoEditFilePlan.write(data, of: self.source, to: url)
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

    private func say(_ sentence: String) {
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
        if flags.contains(.command) {
            switch key {
            case kVK_ANSI_Z: flags.contains(.shift) ? redo() : undo()
            case kVK_ANSI_S: flags.contains(.shift) ? saveElsewhere() : save()
            case kVK_ANSI_C: copyToClipboard()
            case kVK_ANSI_W: window?.performClose(nil)
            case kVK_ANSI_0: model.zoomOverride = nil
            case kVK_ANSI_Equal: model.adjustZoom(by: 1.25)
            case kVK_ANSI_Minus: model.adjustZoom(by: 0.8)
            default: return false
            }
            return true
        }
        guard flags.isEmpty else { return false }
        switch key {
        case kVK_Delete, kVK_ForwardDelete:
            guard model.selectedID != nil else { return false }
            model.deleteSelected()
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
