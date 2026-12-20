// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G5. What the editor's "Capture+ tools" menu and the thumbnail's
// text buttons do (matrix rows E1, E21, E24, T2; docs/lusko/WPG-SHOTTR.md
// section 22). APP-ONLY. None of this edits upstream's editor: it uses the
// model's public surface (`exportImage`, `undo`/`redo`, `selectedText`,
// `baseImage`) and opens results through `ScreenshotService.openEditor`.

import AppKit

// MARK: - Reset crop

/// Remembers the picture an editor opened with, so Reset crop knows what to go
/// back to. Weak on the model: nothing is kept after an editor closes.
@MainActor
enum LuskoCropMemory {
    private static let originals = NSMapTable<ScreenshotEditorModel, CGImage>(
        keyOptions: .weakMemory, valueOptions: .strongMemory)

    /// Called when the toolbar appears, which is before any crop can happen.
    static func remember(_ model: ScreenshotEditorModel) {
        if originals.object(forKey: model) == nil { originals.setObject(model.baseImage, forKey: model) }
    }

    static func original(of model: ScreenshotEditorModel) -> CGImage? { originals.object(forKey: model) }
}

extension ScreenshotEditorModel {
    /// Goes back to the uncropped picture by undoing, which keeps everything
    /// redoable. Edits made after the crop are undone with it (Redo brings the
    /// crop and them back). False when there is nothing to reset or the
    /// original is no longer reachable (the undo history is 60 steps deep), in
    /// which case nothing changed.
    @MainActor
    func luskoResetCrop() -> Bool {
        guard let original = LuskoCropMemory.original(of: self) else { return false }
        return LuskoUndoWalk.walk(
            isAtTarget: { self.baseImage === original },
            canUndo: { self.canUndo }, canRedo: { self.canRedo },
            undo: { self.undo() }, redo: { self.redo() }).reached
    }

    /// The picture as the editor would export it, resampled, opened in a NEW
    /// editor (annotations are flattened into it; this editor is untouched).
    @MainActor
    func luskoResize(to size: LuskoPixelSize, keepOnScreenSize: Bool) -> Bool {
        guard let export = exportImage(), export.image.width > 0,
              let resized = LuskoImageEncoder.resampled(export.image, to: size) else { return false }
        let scale = LuskoImageOps.resultScale(oldScale: export.scale, oldWidth: export.image.width,
                                              newWidth: size.width, keepOnScreenSize: keepOnScreenSize)
        ScreenshotService.shared.openEditor(
            with: ScreenshotSelectionController.Capture(image: resized, scale: scale, anchorRect: .zero))
        return true
    }

    /// Prints the export with the orientation the picture suggests; the print
    /// panel can still change it.
    @MainActor
    func luskoPrint() -> Bool {
        guard let export = exportImage() else { return false }
        LuskoPrinter.print(image: export.image, scale: export.scale)
        return true
    }

    /// Copies the selected words with their line breaks joined (paragraphs kept).
    @MainActor
    func luskoCopySelectedTextJoined() -> Bool {
        let text = LuskoOCRText.joinLines(selectedText)
        guard !text.isEmpty else { return false }
        ScreenTextService.copyToPasteboard(text)
        QuickToolHUD.show(icon: "text.viewfinder", message: L10n.shared.s.ocrCopied)
        return true
    }
}

// MARK: - Print

@MainActor
enum LuskoPrinter {
    static func print(image: CGImage, scale: CGFloat) {
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        let orientation = LuskoPrintPlan.orientation(pixelWidth: image.width, pixelHeight: image.height)
        info.orientation = orientation == .landscape ? .landscape : .portrait
        let paper = LuskoPrintPlan.paper(info.paperSize, for: orientation)
        info.paperSize = paper
        let printable = CGSize(width: paper.width - info.leftMargin - info.rightMargin,
                               height: paper.height - info.topMargin - info.bottomMargin)
        let points = CGSize(width: CGFloat(image.width) / max(scale, 0.01),
                            height: CGFloat(image.height) / max(scale, 0.01))
        let view = PrintView(image: image, rect: LuskoPrintPlan.fit(imagePoints: points, in: printable),
                             frame: CGRect(origin: .zero, size: printable))
        info.horizontalPagination = .fit
        info.verticalPagination = .fit
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        let operation = NSPrintOperation(view: view, printInfo: info)
        operation.showsPrintPanel = true
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.keyWindow {
            operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            operation.run()
        }
    }

    private final class PrintView: NSView {
        let image: CGImage
        let target: CGRect

        init(image: CGImage, rect: CGRect, frame: CGRect) {
            self.image = image
            self.target = rect
            super.init(frame: frame)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override var isFlipped: Bool { false }

        override func draw(_ dirtyRect: NSRect) {
            guard let context = NSGraphicsContext.current?.cgContext, !target.isEmpty else { return }
            context.interpolationQuality = .high
            context.draw(image, in: target)
        }
    }
}

// MARK: - Thumbnail text buttons

@MainActor
enum LuskoThumbnailReaders {
    /// OCR on a capture's pixels, off the main thread. The result is copied
    /// (paragraph-joined when the setting says so) and announced; a QR code is
    /// left to the QR button, so the text button never opens a panel.
    static func copyText(from image: CGImage) {
        let join = LuskoCapturePlusService.shared.config.output.ocrJoinLines
        let languages = MediaSupport.recognitionLanguages(for: L10n.shared.language.rawValue)
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = ScreenTextService.outcome(for: image, detectQRCodes: false,
                                                    removeLineBreaks: false, fallbackLanguages: languages)
            DispatchQueue.main.async {
                let strings = L10n.shared.s
                switch outcome {
                case .text(let text):
                    ScreenTextService.copyToPasteboard(join ? LuskoOCRText.joinLines(text) : text)
                    QuickToolHUD.show(icon: "text.viewfinder", message: strings.ocrCopied)
                case .qr, .empty:
                    QuickToolHUD.show(icon: "text.viewfinder", message: strings.ocrNoText)
                }
            }
        }
    }

    /// Reads a QR code and shows upstream's result panel (copy / open).
    static func readQR(from image: CGImage) {
        DispatchQueue.global(qos: .userInitiated).async {
            let reading = BarcodeDetector.read(image)
            DispatchQueue.main.async {
                if let reading {
                    QRResultController.shared.show(reading: reading)
                } else {
                    QuickToolHUD.show(icon: "qrcode.viewfinder", message: LuskoCapturePlusStrings.noQR)
                }
            }
        }
    }
}
