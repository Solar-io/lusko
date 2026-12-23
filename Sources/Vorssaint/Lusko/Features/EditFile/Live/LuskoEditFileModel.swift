// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What Edit File does to marks that the screenshot editor has no button for. Each is one undo step, and a run of changes,
// a slider dragged or the colour window tried out, is one step too. APP-ONLY.

import AppKit

extension ScreenshotEditorModel {
    var luskoSelected: ScreenshotSupport.Annotation? {
        selectedID.flatMap { id in annotations.first { $0.id == id } }
    }

    /// An undo step, unless the last one already covers this run.
    private func luskoStep(_ run: String?) {
        if let run, run == luskoUndoRun { return }
        registerUndo()
        luskoUndoRun = run
    }

    /// Changes the picked mark, and what the next one starts with.
    func luskoRestyle(run: String? = nil, _ change: (inout ScreenshotSupport.Annotation, inout LuskoMarkLook) -> Void) {
        var next = ScreenshotSupport.Annotation(tool: tool)
        change(&next, &luskoLook)
        guard let index = annotations.firstIndex(where: { $0.id == selectedID }) else { return }
        let restyled = LuskoEditFileArrange.restyled(annotations[index], scale: scale, change)
        guard restyled != annotations[index] else { return }
        luskoStep(run.map { "\($0) \(restyled.id)" })
        annotations[index] = restyled
    }

    /// All spotlights light one darkness, so they change together.
    func luskoDarken(_ darkness: Double) {
        luskoLook.dim = darkness
        guard annotations.contains(where: { $0.tool == .spotlight && $0.look?.dim != darkness }) else { return }
        luskoStep("darkness")
        annotations = annotations.map { mark in
            guard mark.tool == .spotlight else { return mark }
            return LuskoEditFileArrange.restyled(mark, scale: scale) { $1.dim = darkness }
        }
    }

    func luskoNudge(by delta: CGPoint, repeating: Bool) {
        guard let index = annotations.firstIndex(where: { $0.id == selectedID }) else { return }
        if !repeating { luskoUndoRun = nil }
        luskoStep("nudge \(annotations[index].id)")
        annotations[index] = LuskoEditFileArrange.moved(annotations[index], by: delta)
    }

    func luskoDuplicate() {
        guard let selectedID,
              let made = LuskoEditFileArrange.duplicated(annotations, selectedID, offset: (14 * scale).rounded()) else { return }
        registerUndo()
        annotations = made.marks
        self.selectedID = made.id
    }

    /// A picture laid on top, picked so it can be moved at once.
    func luskoAdd(_ image: CGImage, in rect: CGRect) {
        let mark = ScreenshotSupport.Annotation(tool: .image, rect: rect, imageAsset: ScreenshotSupport.ImageAsset(image: image))
        registerUndo()
        tool = .select
        annotations.append(mark)
        selectedID = mark.id
    }
}
