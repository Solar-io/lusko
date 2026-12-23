// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The marks side of one Edit File picture: their colours and text, pictures and a signature laid on top, and putting them
// in order. APP-ONLY; runs on the main thread.

import AppKit
import UniformTypeIdentifiers

extension LuskoEditFileSession {
    /// The look the panel shows: the picked mark's, else what the next one gets.
    var look: LuskoMarkLook { model.luskoSelected.map { $0.look ?? LuskoMarkLook() } ?? model.luskoLook }

    private func restyle(run: String? = nil, _ change: (inout ScreenshotSupport.Annotation, inout LuskoMarkLook) -> Void) {
        objectWillChange.send()
        model.luskoRestyle(run: run, change)
    }

    /// The end of a slider's drag: the next one is a step of its own.
    func endRun() { model.luskoUndoRun = nil }

    func setColor(_ color: ScreenshotSupport.ColorID) {
        restyle { mark, look in
            mark.color = color
            look.ink = nil
        }
        model.color = color
    }

    func setFill(_ fill: ScreenshotSupport.ColorID?) {
        restyle { mark, look in
            mark.fillColor = fill
            look.fill = nil
        }
        model.fillColor = fill
    }

    /// The system's colour window, for a colour outside the eight. Trying colours out is one undo step.
    func pickColor(fill: Bool) {
        finishTyping()
        endRun()
        let now = fill ? look.fill : look.ink
        let preset = (model.luskoSelected?.color ?? model.color).components
        let start = now ?? LuskoMarkColor(red: preset.red, green: preset.green, blue: preset.blue)
        LuskoEditFileColorPicker.shared.open(for: ObjectIdentifier(self),
                                             at: LuskoEditFileColor(red: start.red, green: start.green, blue: start.blue)) {
            [weak self] picked in
            let color = LuskoMarkColor(red: picked.red, green: picked.green, blue: picked.blue)
            self?.restyle(run: fill ? "fill" : "ink") { _, look in
                if fill { look.fill = color } else { look.ink = color }
            }
        }
    }

    func setStrength(_ opacity: Double) { restyle(run: "opacity") { $1.opacity = opacity } }

    func setDarkness(_ darkness: Double) {
        objectWillChange.send()
        model.luskoDarken(darkness)
    }

    var darkness: Double {
        model.annotations.last { $0.tool == .spotlight }?.look?.dim ?? model.luskoLook.dim ?? Double(model.spotlightDimStrength)
    }

    var textSize: Int { model.luskoSelected.map(\.textSize) ?? model.textSize }

    func setTextSize(_ size: Int, run: String? = nil) {
        restyle(run: run) { mark, _ in mark.textSize = size }
        model.textSize = size
    }

    func setText(_ change: (inout LuskoMarkLook) -> Void) {
        finishTyping()
        restyle { change(&$1) }
    }

    func draw(with tool: ScreenshotSupport.Tool) {
        finishTyping()
        // A highlighter starts yellow, and the colour before it comes back afterwards.
        if tool == .highlight, model.tool != .highlight {
            (colorBeforeHighlighter, model.selectedID) = (model.color, nil)
            model.color = .yellow
        } else if tool != .highlight, let before = colorBeforeHighlighter {
            (colorBeforeHighlighter, model.selectedID) = (nil, nil)
            model.color = before
        }
        model.tool = tool
    }

    // MARK: Order

    func arrange(_ move: ScreenshotSupport.LayerMove) {
        finishTyping()
        model.moveSelected(move)
    }

    func duplicate() {
        whenIdle { [self] in
            finishTyping()
            model.luskoDuplicate()
        }
    }

    /// The arrow keys move the picked mark by one of the marks' own points, Shift by ten.
    func nudge(x: CGFloat, y: CGFloat, big: Bool, repeating: Bool) {
        let step = max(1, model.scale.rounded()) * (big ? 10 : 1)
        model.luskoNudge(by: CGPoint(x: x * step, y: y * step), repeating: repeating)
    }

    // MARK: Pictures on top

    func addPicture(_ image: CGImage, at point: CGPoint? = nil, share: CGFloat = 0.6) {
        whenIdle { [self] in
            finishTyping()
            model.cropDraft = nil
            model.luskoAdd(image, in: LuskoEditFileArrange.placed(CGSize(width: image.width, height: image.height),
                                                                  on: model.imageSize, at: point, share: share))
        }
    }

    func addPicture(from url: URL, at point: CGPoint? = nil) {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path)) ?? [:]
        let facts = LuskoFileFacts(exists: !size.isEmpty, isRegularFile: size[.type] as? FileAttributeType == .typeRegular,
                                   size: (size[.size] as? NSNumber)?.int64Value ?? 0)
        if case .failure(let error) = LuskoEditFilePlan.check(path: url.path, facts: facts) {
            return say(LuskoEditFileStrings.current.refusal(error.refusal, name: url.lastPathComponent))
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let read = autoreleasepool { LuskoEditFilePicture.read(url) }
            DispatchQueue.main.async {
                guard let self else { return }
                switch read {
                case .success(let picture): self.addPicture(picture.image, at: point)
                case .failure: self.say(LuskoEditFileStrings.current.unreadable(url.lastPathComponent))
                }
            }
        }
    }

    /// Pictures dropped on the picture are laid on it; anything else opens as a drop beside it does.
    func dropped(_ urls: [URL], at point: CGPoint) {
        let pictures = urls.filter { $0.isFileURL && LuskoEditFilePlan.pictureExtensions.contains($0.pathExtension.lowercased()) }
        guard !pictures.isEmpty else { return MainActor.assumeIsolated { LuskoEditFileService.shared.open(urls) } }
        for url in pictures.prefix(LuskoEditFilePlan.maxFilesAtOnce) { addPicture(from: url, at: point) }
    }

    func choosePicture() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = LuskoEditFilePlan.pictureExtensions.sorted().compactMap { UTType(filenameExtension: $0) }
        panel.canChooseDirectories = false
        panel.message = LuskoEditFileStrings.current.addPictureMessage
        panel.prompt = LuskoEditFileStrings.current.add
        panel.beginSheetModal(for: window) { [weak self] response in
            if response == .OK, let url = panel.url { self?.addPicture(from: url) }
        }
    }

    func pastePicture() {
        let board = NSPasteboard.general
        let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if let url = urls.first { return addPicture(from: url) }
        guard let image = NSImage(pasteboard: board)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return say(LuskoEditFileStrings.current.nothingToPaste)
        }
        addPicture(image)
    }

    // MARK: Signature

    func keep(_ drawn: LuskoEditFileSignature) {
        guard drawn.save() else { return say(LuskoEditFileStrings.current.editFailed) }
        signature = drawn
    }

    func forgetSignature() {
        LuskoEditFileSignature.delete()
        signature = nil
    }

    func placeSignature() {
        guard let image = signature?.picture() else { return }
        // Low and to the right, where a signature goes.
        let size = model.imageSize
        addPicture(image, at: CGPoint(x: size.width * 0.72, y: size.height * 0.8), share: 0.35)
    }

    // MARK: Continue later

    /// The copy opened was saved with marks: put them back on the picture they were drawn on, to be moved again.
    func keepEditing() {
        guard let kept = offer else { return }
        whenIdle { [self] in
            finishTyping()
            offer = nil
            model.luskoReplace(with: kept.picture, annotations: kept.marks, scale: kept.scale)
            model.markExported()
            showMarks()
        }
    }

    func startFromCopy() { offer = nil }

    /// What to remember about the copy being saved. Nil when there is nothing to move again, or that is turned off.
    var toRemember: LuskoEditFileHistory.Kept? {
        guard LuskoEditFileDefaults.load().remember, !model.annotations.isEmpty else { return nil }
        return LuskoEditFileHistory.Kept(picture: model.baseImage, marks: model.annotations, scale: model.scale)
    }

    static func remember(_ kept: LuskoEditFileHistory.Kept?, for data: Data) {
        guard let kept else { return }
        DispatchQueue.global(qos: .utility).async {
            autoreleasepool { _ = LuskoEditFileHistory.standard.keep(kept, for: LuskoEditFileHistory.key(of: data)) }
        }
    }
}
