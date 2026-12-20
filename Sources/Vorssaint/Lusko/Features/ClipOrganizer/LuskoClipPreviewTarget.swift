// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R8 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.8, G44, gaps file §4.4). Who the preview card is about, how big it is and where it goes, with no window in it.
// TEST-LINKED; `Live/LuskoClipPreviewPanel.swift` puts the answer on screen.
//
//   * THE TARGET IS NOT THE SELECTION. ⌥ over a row shows that row and never moves `current`. Space is the keyboard's way in: its card follows the selection, and hover leaves it alone.
//   * NOTHING IS READ UNTIL A PERSON ASKS. The list reports the row under the pointer all the time, and that costs two assignments. `body` is fetched and RTF is parsed only for a target,
//     and there is a target only with ⌥ held or after Space (§5: "never on plain hover").
//   * HOVER IS THROTTLED BY 80 MS, not debounced: the first row answers at once, so a held ⌥ reaches the budget of §2.3, and a pointer sweeping down a list asks for what it stopped on.
//     Leaving a row waits the same 80 ms, so crossing the gap between two columns does not close the card and open it again.
//   * THE CARD GOES BESIDE THE ROW, on the side with room, centred on it (`cover-mention-item-preview`) and clamped to the screen.

import AppKit
import CoreGraphics

enum LuskoClipPreviewTrigger: Equatable, Sendable {
    case hover, keyboard
}

struct LuskoClipPreviewTarget: Equatable, Sendable {
    var id: String
    var column: LuskoClipBrowserColumn
    var trigger: LuskoClipPreviewTrigger
}

/// Where the pointer and ⌥ are right now.
struct LuskoClipHover {
    var optionHeld = false
    var over: (id: String, column: LuskoClipBrowserColumn)?
    /// The pointer moved onto a row after the last key moved the selection, so Space is about the pointer's row. An arrow key (or Tab) hands it back to the selection.
    var pointerIsLatest = false
    fileprivate var cooling = false
    /// The pointer left its row, and the card waits one throttle in case it is on its way to another.
    fileprivate var leaving = false

    static let interval: TimeInterval = 0.08

    /// ⌥ alone: ⌥⌘ and the others are chords, not a request to look.
    static func optionAlone(_ flags: NSEvent.ModifierFlags) -> Bool {
        flags.intersection([.command, .option, .control, .shift]) == [.option]
    }
}

extension LuskoClipBrowserModel {
    /// The row under the pointer in one list, or none. Every row the pointer crosses lands here, so until ⌥ is down this only remembers it.
    func pointerOver(_ id: String?, in column: LuskoClipBrowserColumn) {
        // One list saying "not me" says nothing about the row another list has just reported.
        if id == nil, hover.over?.column != column { return }
        hover.over = id.map { ($0, column) }
        if id != nil { hover.pointerIsLatest = true }
        settleHover()
    }

    /// ⌥ went down or came up, wherever the event was delivered.
    func optionChanged(held: Bool) {
        guard held != hover.optionHeld else { return }
        hover.optionHeld = held
        settleHover()
    }

    private func settleHover() {
        guard previewTarget?.trigger != .keyboard else { return }
        guard hover.optionHeld, !previewBlocked else {
            closePreviewCard()
            return
        }
        guard !hover.cooling else { return }
        let target = hover.over.map { LuskoClipPreviewTarget(id: $0.id, column: $0.column, trigger: .hover) }
        guard target != previewTarget else { return }
        if target == nil, !hover.leaving {
            hover.leaving = true
            coolHover()
            return
        }
        hover.leaving = false
        coolHover()
        showCard(target)
    }

    private func coolHover() {
        hover.cooling = true
        DispatchQueue.main.asyncAfter(deadline: .now() + LuskoClipHover.interval) { [weak self] in
            self?.hover.cooling = false
            self?.settleHover()
        }
    }

    /// A form, the picker and a question hold the person's attention, and the card would sit over them.
    private var previewBlocked: Bool {
        picker != nil || editor != nil || labelEditing != nil || confirmation != nil || clearConfirmation != nil || source == .review
    }

    /// Space, or Space again.
    func toggleKeyboardCard() {
        if previewTarget?.trigger == .keyboard {
            closePreviewCard()
        } else if let current {
            showCard(LuskoClipPreviewTarget(id: current, column: focusedColumn, trigger: .keyboard))
        }
    }

    func showCard(_ target: LuskoClipPreviewTarget?) {
        previewTarget = target
        loadPreview()
    }

    func closePreviewCard() {
        guard previewTarget != nil else { return }
        showCard(nil)
    }

    /// Space's card goes where the selection goes. Called each time the selection may have moved.
    func followSelection() {
        guard let target = previewTarget, target.trigger == .keyboard else { return }
        guard let current else { previewTarget = nil; return }
        if current != target.id || focusedColumn != target.column {
            previewTarget = LuskoClipPreviewTarget(id: current, column: focusedColumn, trigger: .keyboard)
        }
    }
}

// MARK: - Where it goes

enum LuskoClipPreviewPlacement {
    /// Between the row and the card, as the page has it.
    static let gap: CGFloat = 8
    static let screenMargin: CGFloat = 8

    /// `row` and `screen` in one coordinate space. Beside the row on the right when it fits, on the left when only that fits, on the roomier side when neither does. Centred on the
    /// row, and never past the screen's edge.
    static func frame(size: CGSize, row: CGRect, screen: CGRect) -> CGRect {
        let right = screen.maxX - screenMargin - row.maxX - gap
        let left = row.minX - gap - screen.minX - screenMargin
        let goesRight = right >= size.width || right >= left
        let x = goesRight ? row.maxX + gap : row.minX - gap - size.width
        let y = row.midY - size.height / 2
        return CGRect(x: clamp(x, screen.minX + screenMargin, screen.maxX - screenMargin - size.width),
                      y: clamp(y, screen.minY + screenMargin, screen.maxY - screenMargin - size.height),
                      width: size.width, height: size.height)
    }

    /// A card larger than the screen keeps its top left in view.
    private static func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat { max(low, min(value, high)) }
}

// MARK: - How big it is

enum LuskoClipPreviewMetrics {
    static let radius: CGFloat = 16
    static let inset: CGFloat = 12
    static let minimumWidth: CGFloat = 300
    static let textWidth: CGFloat = 360
    static let maximumWidth: CGFloat = 420
    static let maximumHeight: CGFloat = 480
    /// What the details leave a picture when every one of them is there.
    static let pictureHeight: CGFloat = 300
    /// The most a small picture is enlarged: past this it reads as blur.
    static let pictureEnlargement: CGFloat = 2
    static let swatchHeight: CGFloat = 132
    static let soundPictureHeight: CGFloat = 140
    /// A long text reads better at the wide end, and a line of code should not fold.
    static let longText = 240

    /// A picture of these pixels, fitted inside the room a card has, keeping its shape.
    static func picture(width: Double, height: Double) -> CGSize {
        guard width > 0, height > 0 else { return CGSize(width: minimumWidth - 2 * inset, height: minimumWidth - 2 * inset) }
        let scale = min((maximumWidth - 2 * inset) / CGFloat(width), pictureHeight / CGFloat(height), pictureEnlargement)
        return CGSize(width: (CGFloat(width) * scale).rounded(), height: (CGFloat(height) * scale).rounded())
    }

    /// The card's width for what it holds, from 300 to 420.
    static func cardWidth(contentWidth: CGFloat) -> CGFloat {
        min(maximumWidth, max(minimumWidth, contentWidth + 2 * inset))
    }

    /// The width of a card of text, before it is laid out.
    static func cardWidth(textCharacters count: Int, code: Bool) -> CGFloat {
        code || count >= longText ? maximumWidth : textWidth
    }
}
