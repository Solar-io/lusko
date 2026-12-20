// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G8 (docs/lusko/WPG-SHOTTR.md section 25). What the editor's controls
// do to Lusko's annotation kinds: change a setting, set a label, copy and paste an
// annotation, place a picture. APP-ONLY. Like every other Lusko addition to the
// editor, none of it edits upstream's model: it uses `annotations`, `selectedID`,
// `registerUndo()` and the sizes the model already publishes, so each change is one
// undo step and the dirty check, redo and export see it like any other edit.

import AppKit
import ImageIO

extension ScreenshotEditorModel {
    /// The selected annotation when it is one of ours.
    var luskoSelection: (id: UUID, kind: LuskoAnnotationKind, annotation: ScreenshotSupport.Annotation)? {
        guard let selectedID, let annotation = annotations.first(where: { $0.id == selectedID }),
              let kind = annotation.tool.luskoKind else { return nil }
        return (selectedID, kind, annotation)
    }

    /// The settings of annotation `id` (the factory ones when it has none yet).
    func luskoPayload(of id: UUID) -> LuskoAnnotationPayload? {
        guard let annotation = annotations.first(where: { $0.id == id }),
              annotation.tool.luskoKind != nil else { return nil }
        return LuskoAnnotations.payload(of: annotation)
    }

    /// Changes one annotation's settings. `registersUndo` is false for the later
    /// ticks of a slider drag, whose first tick already registered the step.
    func luskoEdit(_ id: UUID, registersUndo: Bool = true,
                   _ change: (inout LuskoAnnotationPayload) -> Void) {
        guard let index = annotations.firstIndex(where: { $0.id == id }),
              let kind = annotations[index].tool.luskoKind else { return }
        var payload = (annotations[index].mixer ?? LuskoAnnotationPayload.defaults(for: kind))
        let before = payload
        change(&payload)
        payload = payload.sanitized()
        guard payload != before else { return }
        if registersUndo { registerUndo() }
        annotations[index].mixer = payload
    }

    /// Sets a callout's label. Only the first change of a typing session registers
    /// the undo step (`registersUndo`), so a word is one step, not one per letter.
    func luskoSetText(_ id: UUID, _ text: String, registersUndo: Bool) {
        guard let index = annotations.firstIndex(where: { $0.id == id }),
              annotations[index].tool == .luskoCallout, annotations[index].text != text else { return }
        if registersUndo { registerUndo() }
        annotations[index].text = text
    }

    /// Sets the label size of a callout.
    func luskoSetTextSize(_ id: UUID, _ size: Int) {
        guard let index = annotations.firstIndex(where: { $0.id == id }),
              annotations[index].tool == .luskoCallout else { return }
        let clean = ScreenshotSupport.sanitizedTextSize(size)
        guard annotations[index].textSize != clean else { return }
        registerUndo()
        annotations[index].textSize = clean
    }

    /// Remembers the selected annotation for a later paste, here or in another
    /// capture's editor.
    @discardableResult
    func luskoCopySelected() -> Bool {
        guard let selectedID, let annotation = annotations.first(where: { $0.id == selectedID }) else { return false }
        return LuskoAnnotationClipboard.copy(annotation, scale: scale)
    }

    /// Adds the remembered annotation, one undo step, and selects it. A pasted
    /// counter renumbers the sequence like any new counter.
    @discardableResult
    func luskoPaste() -> Bool {
        guard editingTextID == nil,
              let pasted = LuskoAnnotationClipboard.nextPaste(targetScale: scale, imageSize: imageSize) else { return false }
        registerUndo()
        annotations.append(pasted)
        annotations = ScreenshotSupport.renumberingCounters(annotations)
        selectedID = pasted.id
        return true
    }

    /// Puts `picture` on the selected image overlay or, when none is selected, in a
    /// new one in the middle of the capture. One undo step.
    @discardableResult
    func luskoPlaceOverlay(_ picture: CGImage) -> Bool {
        let overlay = LuskoOverlayImage(image: picture)
        if let selection = luskoSelection, selection.kind == .overlay {
            luskoEdit(selection.id) { $0.image = overlay }
            return true
        }
        guard let box = LuskoOverlayGeometry.initialBox(
            imageSize: CGSize(width: picture.width, height: picture.height), in: imageSize) else { return false }
        registerUndo()
        var annotation = ScreenshotSupport.Annotation(
            tool: .luskoOverlay, rect: box,
            color: color, stroke: stroke)
        var payload = LuskoAnnotationPayload.defaults(for: .overlay)
        payload.image = overlay
        annotation.mixer = payload
        annotations.append(annotation)
        selectedID = annotation.id
        tool = .select
        return true
    }
}

/// Where a picture for an overlay comes from. Public API only; nothing is read
/// from anywhere the person did not point at (the clipboard on Paste, a file they
/// chose in the open panel).
enum LuskoOverlayPicture {
    /// The largest side kept; a bigger picture is shrunk on load, as upstream does
    /// for backdrops and watermarks.
    static let maxSide = 4096

    static func load(data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return thumbnail(source)
    }

    static func load(url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return thumbnail(source)
    }

    private static func thumbnail(_ source: CGImageSource) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// The picture on the general pasteboard, if there is one.
    static func fromPasteboard() -> CGImage? {
        let pasteboard = NSPasteboard.general
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            if let data = pasteboard.data(forType: type), let image = load(data: data) { return image }
        }
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self],
                                             options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let first = urls.first, let image = load(url: first) { return image }
        return nil
    }

    @MainActor
    static func chooseFile() -> CGImage? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return load(url: url)
    }
}
