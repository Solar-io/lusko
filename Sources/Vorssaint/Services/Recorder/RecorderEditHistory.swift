// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import Foundation

/// The steps undo and redo go through. Undo keeps whole documents: they are a
/// few dozen bytes each, so the stack can be deep without the cost the
/// screenshot editor pays for snapshotting images.
///
/// A drag, or words being typed, is one step however many times it changes the
/// document: it opens with `begin` and lands on the stack with `commit`.
struct RecorderEditHistory {
    private(set) var undoStack: [RecorderEditDocument] = []
    private(set) var redoStack: [RecorderEditDocument] = []
    /// The document as it was when the step still being made began.
    private(set) var open: RecorderEditDocument?
    /// Words stay an open step for as long as their field has the focus, and
    /// other changes can be made meanwhile. True lands the open step first, so
    /// every step is undone on its own and in the order it was made. Files
    /// opened from outside only: a recording's undo is left as it was.
    let landsOpenStepFirst: Bool

    init(landsOpenStepFirst: Bool) {
        self.landsOpenStepFirst = landsOpenStepFirst
    }

    func canUndo(_ document: RecorderEditDocument) -> Bool {
        !undoStack.isEmpty || (landsOpenStepFirst && open != nil && open != document)
    }

    var canRedo: Bool { !redoStack.isEmpty }

    mutating func begin(_ document: RecorderEditDocument) {
        if open == nil { open = document }
    }

    /// Before a change that is a step of its own, whatever was open.
    mutating func beginSeparately(_ document: RecorderEditDocument) {
        if landsOpenStepFirst { commit(document) }
        begin(document)
    }

    /// Lands the open step. False when there was none, or it changed nothing.
    @discardableResult
    mutating func commit(_ document: RecorderEditDocument) -> Bool {
        guard let start = open else { return false }
        open = nil
        guard start != document else { return false }
        undoStack.append(start)
        redoStack.removeAll()
        return true
    }

    /// True while a handle or a slider is held. Its changes go through
    /// `record`, one per mouse move, and are one step together.
    private(set) var isDragging = false

    mutating func beginDrag(_ document: RecorderEditDocument) {
        guard !isDragging else { return }
        beginSeparately(document)
        isDragging = true
    }

    @discardableResult
    mutating func endDrag(_ document: RecorderEditDocument) -> Bool {
        guard isDragging else { return false }
        isDragging = false
        return commit(document)
    }

    /// A change made all at once. `previous` is the document it replaced.
    mutating func record(_ previous: RecorderEditDocument) {
        if isDragging { return }
        if landsOpenStepFirst { commit(previous) }
        undoStack.append(previous)
        redoStack.removeAll()
    }

    mutating func undo(_ document: RecorderEditDocument) -> RecorderEditDocument? {
        endDrag(document)
        if landsOpenStepFirst { commit(document) }
        guard let previous = undoStack.popLast() else { return nil }
        redoStack.append(document)
        return previous
    }

    mutating func redo(_ document: RecorderEditDocument) -> RecorderEditDocument? {
        endDrag(document)
        if landsOpenStepFirst { commit(document) }
        guard let next = redoStack.popLast() else { return nil }
        undoStack.append(document)
        return next
    }
}
