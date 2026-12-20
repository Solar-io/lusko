// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G6. What the editor's Add capture, Expand canvas, Before/after GIF
// and Delete-key erase do (matrix rows C14, C15, E20, E2; docs/lusko/WPG-SHOTTR.md
// section 23). APP-ONLY. Like resize (G5), none of this edits upstream's editor
// model: it uses `exportImage`, `registerUndo`, `annotations` and
// `ScreenshotService.openEditor`. Combine and expand FLATTEN: the result opens in a
// NEW editor and the original is untouched (section 4.5).

import AppKit

extension ScreenshotEditorModel {
    /// The picture as exported, annotations included, plus its colour at the top
    /// left pixel (for the "edge colour" fill).
    @MainActor
    private func luskoFlattened() -> (image: CGImage, scale: CGFloat, edge: [CGFloat])? {
        guard let export = exportImage(), export.image.width > 0, export.image.height > 0 else { return nil }
        var edge: [CGFloat] = [1, 1, 1, 1]
        if let buffer = LuskoPixelBuffer(image: export.image), buffer.rgba.count >= 4 {
            edge = (0..<4).map { CGFloat(buffer.rgba[$0]) / 255 }
        }
        return (export.image, export.scale, edge)
    }

    @MainActor
    private func luskoOpen(_ image: CGImage, scale: CGFloat) {
        ScreenshotService.shared.openEditor(
            with: ScreenshotSelectionController.Capture(image: image, scale: scale, anchorRect: .zero))
    }

    /// Adds `padding` pixels around the picture and opens the result in a new editor.
    @MainActor
    func luskoExpandCanvas(padding: LuskoCanvasOps.Padding, fill: LuskoCanvasOps.Fill) -> Bool {
        guard let flat = luskoFlattened(),
              case .success(let layout) = LuskoCanvasOps.expanded(
                LuskoPixelSize(width: flat.image.width, height: flat.image.height), padding: padding),
              let image = LuskoCanvasOps.render(layers: [.init(image: flat.image, rect: layout.picture)],
                                                size: layout.canvas, fill: fill, edgeColor: flat.edge)
        else { return false }
        luskoOpen(image, scale: flat.scale)
        return true
    }

    /// Puts `added` beside the picture (`edge` says which side) and opens the one
    /// combined picture in a new editor.
    @MainActor
    func luskoAddCapture(_ added: LuskoSendSource, edge: LuskoCombineEdge, fill: LuskoCanvasOps.Fill = .edge) -> Bool {
        guard let flat = luskoFlattened(),
              case .success(let plan) = LuskoCanvasOps.combine(
                base: LuskoPixelSize(width: flat.image.width, height: flat.image.height), baseScale: flat.scale,
                added: LuskoPixelSize(width: added.image.width, height: added.image.height), addedScale: added.scale,
                edge: edge),
              let image = LuskoCanvasOps.render(
                layers: [.init(image: flat.image, rect: plan.base), .init(image: added.image, rect: plan.added)],
                size: plan.canvas, fill: fill, edgeColor: flat.edge)
        else { return false }
        luskoOpen(image, scale: flat.scale)
        return true
    }

    /// Writes a two-frame GIF, `before` then this editor's picture, to a file the
    /// person chooses. Returns a reason on failure, nil on success or cancel.
    @MainActor
    func luskoSaveBeforeAfterGIF(before: LuskoSendSource, holdSeconds: Double) -> String? {
        guard let flat = luskoFlattened() else { return LuskoCapturePlusStrings.gifFailed }
        let data: Data
        switch LuskoGIFEncoder.beforeAfter(before: before.image, after: flat.image, holdSeconds: holdSeconds) {
        case .success(let bytes): data = bytes
        case .failure(let refusal): return LuskoCapturePlusStrings.gifFailure(refusal)
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.gif]
        panel.nameFieldStringValue = LuskoCapturePlusStrings.gifFileName
        panel.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        do {
            try data.write(to: url, options: .atomic)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([url as NSURL])
            QuickToolHUD.show(icon: "photo.on.rectangle", message: LuskoCapturePlusStrings.gifSaved)
            return nil
        } catch {
            return LuskoCapturePlusStrings.gifWriteFailed
        }
    }

    /// Delete with a selection in the crop tool: paints an "erase" area over it (the
    /// editor's own blur style that fills with the surrounding colour), one undo
    /// step. False when there is nothing to erase, so the key keeps its old job.
    func luskoEraseSelection() -> Bool {
        guard tool == .crop,
              let area = LuskoEraseSelection.area(draft: cropDraft, imageSize: imageSize) else { return false }
        registerUndo()
        annotations.append(ScreenshotSupport.Annotation(tool: .pixelate, rect: area, blurLevel: blurLevel,
                                                        blurStyle: .erase))
        return true
    }
}
