// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G8 extras (docs/lusko/WPG-SHOTTR.md section 25.6). The app-only half of
// the six items G8 first left to the owner: what upstream's editor calls, one line at
// a time, for snapping while drawing, the bend grip, digit keys for a spotlight's
// darkness, Command-click to reverse an arrow, hand-drawn text and the box kinds'
// grips. The decisions are in `LuskoAnnotationExtras.swift` (tested); this file only
// reads the editor's state and writes it back through the model's own `annotations`,
// `selectedID`, `tool` and `registerUndo()`, so every change is one undo step and the
// dirty check, redo and export see it like any other edit.
//
// Every entry point does nothing while Capture+ is uninstalled, so an uninstalled
// build is upstream's editor exactly.

import AppKit

/// What a drag in progress remembers between upstream's begin, continue and draw
/// calls. One editor gesture at a time, and the editor runs on the main thread, so a
/// plain static is enough.
enum LuskoEditorGesture {
    /// The curved arrow whose bend grip is being dragged.
    nonisolated(unsafe) static var bendingID: UUID?
    /// The lines the pointer last snapped onto.
    nonisolated(unsafe) static var guideX: CGFloat?
    nonisolated(unsafe) static var guideY: CGFloat?
}

extension ScreenshotEditorModel {
    private var luskoInstalled: Bool {
        !luskoIsFile && UserDefaults.standard.bool(forKey: AppFeature.capturePlus.availabilityKey)  // Edit File stays plain
    }

    // MARK: Snapping while drawing

    /// The pointer position to use: pulled onto the picture's edges and middle and
    /// onto the edges and middle of the other marks when the tool draws a line or a
    /// box. Hold Option to draw without snapping.
    func luskoSnapped(_ point: CGPoint, zoom: CGFloat) -> CGPoint {
        guard luskoInstalled else { return point }
        let result = LuskoSnapPolicy.snapped(
            point, tool: tool, imageSize: imageSize, annotations: annotations,
            excluding: draftID ?? selectedID, zoom: zoom,
            holdingOption: NSEvent.modifierFlags.contains(.option))
        LuskoEditorGesture.guideX = result.guideX
        LuskoEditorGesture.guideY = result.guideY
        return result.point
    }

    // MARK: Bend grip

    /// Called when a press starts on the selected mark: true when it picked up a
    /// curved arrow's bend grip (the caller then ends its own handling of the press).
    func luskoBeginGrip(at point: CGPoint) -> Bool {
        LuskoEditorGesture.bendingID = nil
        guard luskoInstalled, let selection = luskoSelection, selection.kind == .curve,
              LuskoBendGrip.grabs(point, annotation: selection.annotation, tolerance: 12 * scale)
        else { return false }
        LuskoEditorGesture.bendingID = selection.id
        return true
    }

    /// Called for each pointer move of a select drag: true when the bend grip took it.
    func luskoContinueGrip(to point: CGPoint) -> Bool {
        guard let id = LuskoEditorGesture.bendingID,
              let annotation = annotations.first(where: { $0.id == id }), annotation.points.count >= 2 else {
            return false
        }
        if let bend = LuskoBendGrip.bend(dragging: point, start: annotation.points[0], end: annotation.points[1]) {
            luskoEdit(id, registersUndo: false) { $0.bend = bend }
        }
        return true
    }

    // MARK: Chrome

    /// Draws the snap guides while a mark is being drawn and the bend grip of a
    /// selected curved arrow, under upstream's own selection chrome.
    func luskoDrawChrome(_ context: CGContext) {
        guard luskoInstalled else { return }
        if draftID != nil {
            LuskoAnnotationChrome.drawGuides(x: LuskoEditorGesture.guideX, y: LuskoEditorGesture.guideY,
                                             imageSize: imageSize, in: context, scale: scale)
        }
        if let selection = luskoSelection, selection.kind == .curve, selection.annotation.points.count >= 2,
           let grip = LuskoBendGrip.handle(start: selection.annotation.points[0],
                                           end: selection.annotation.points[1],
                                           bend: LuskoAnnotations.payload(of: selection.annotation).bend) {
            LuskoAnnotationChrome.drawBendGrip(at: grip, in: context, scale: scale)
        }
    }

    // MARK: Digit keys

    /// 1 to 9 set the selected spotlight's darkness to 10 to 90 percent. True when the
    /// key was used; with no spotlight selected the digit keeps picking a tool.
    func luskoDarknessKey(number: Int?, flags: NSEvent.ModifierFlags) -> Bool {
        guard luskoInstalled, editingTextID == nil,
              flags.isDisjoint(with: [.command, .control, .option]),
              let dim = LuskoDarknessKey.dim(forDigit: number),
              let selection = luskoSelection, selection.kind == .spotlight else { return false }
        luskoEdit(selection.id) { $0.dim = dim }
        return true
    }

    // MARK: Command-click

    /// A press with Command held on an arrow or a curved arrow swaps its ends, as one
    /// undo step, and picks it. The press then carries on as an ordinary select
    /// press, so a tap just selects and a drag moves or stretches it.
    func luskoReverseOnCommandClick(at point: CGPoint) {
        guard luskoInstalled, editingTextID == nil, NSEvent.modifierFlags.contains(.command),
              let id = hitTest(point, includeShapeInteriors: false),
              let index = annotations.firstIndex(where: { $0.id == id }),
              let reversed = LuskoArrowReverse.reversed(annotations[index]) else { return }
        registerUndo()
        annotations[index] = reversed
        tool = .select
        selectedID = id
    }

    // MARK: Hand-drawn text

    /// The selected annotation when it is a text mark.
    var luskoTextSelection: (id: UUID, handDrawn: Bool)? {
        guard let selectedID, let annotation = annotations.first(where: { $0.id == selectedID }),
              annotation.tool == .text else { return nil }
        return (selectedID, annotation.mixer?.handDrawn == true)
    }

    /// Turns the hand-drawn look of a text mark on or off, or (`redraw`) picks a
    /// fresh wobble. One undo step.
    func luskoSetHandDrawnText(_ id: UUID, handDrawn: Bool, redraw: Bool = false) {
        guard let index = annotations.firstIndex(where: { $0.id == id }), annotations[index].tool == .text
        else { return }
        var payload = annotations[index].mixer ?? LuskoAnnotationPayload()
        let before = payload
        payload.handDrawn = handDrawn
        if redraw { payload.seed = payload.seed &* 6364136223846793005 &+ 1442695040888963407 }
        guard payload != before else { return }
        registerUndo()
        annotations[index].mixer = payload
    }
}
