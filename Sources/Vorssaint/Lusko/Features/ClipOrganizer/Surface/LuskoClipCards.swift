// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R5 and R6 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.5, gaps file §4.4). A card of the panel. APP-ONLY. `LuskoClipCardFace` says what it shows and this
// draws it, in four sizes: a list card, a one-line Compact row, a grid tile and a glyph of the short-pin strip.
//
//   * A CARD HAS NO GROUND. What is behind its words is the frost. The palette's dark tokens are the panel's in both system appearances (S12), so nothing here follows
//     the system. The hover and selection fills are the layer's background, so changing one draws nothing, and the pointer's fades on the layer alone (R15).
//   * REAL CLICKS REACH THE CARD through `LuskoClipRowInput.InputView`, on top of it, and the hover marks sit above that, so they take their own clicks. A right-click
//     falls through the input to `menu(for:)`.
//   * PICTURES KEEP THEIR SHAPE. A thumbnail fits inside its tile, rounded, with a thin edge, as on the page; a file's own icon is drawn as it is. Nothing is decoded here.

import AppKit
import SwiftUI

final class LuskoClipCardCell: NSView, NSTextFieldDelegate {
    static let identifier = NSUserInterfaceItemIdentifier("mixer.clip.card")

    private enum Style {
        static let scheme = LuskoClipPalette.dark
        static let titleFont = NSFont.systemFont(ofSize: 13, weight: .medium)
        static let matchFont = NSFont.systemFont(ofSize: 13, weight: .bold)
        static let detailFont = NSFont.systemFont(ofSize: 12)
        static let captionFont = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        static let codeFont = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        static let tagFont = NSFont.monospacedSystemFont(ofSize: 9.5, weight: .semibold)
        static let markFont = NSFont.systemFont(ofSize: 10, weight: .medium)
        static let stripFont = NSFont.systemFont(ofSize: 17)
        static let tile: CGFloat = 32
        static let compactTile: CGFloat = 22
        static let tileRadius: CGFloat = 6
        static let padding: CGFloat = 6
        static let gap: CGFloat = 10
        /// Words run nearly to the card's edge: a column is narrow, and every point here is a word on the first line.
        static let trailing: CGFloat = 4
        /// From the right edge: the × (14 wide, 6 in) and the ⋯ beside it (4 apart), and 4 of air. A list or compact card keeps this clear, so a mark never lands on the title (R9).
        static let markRoom: CGFloat = 6 + 14 + 4 + 14 + 4
        static let lineHeight: CGFloat = 17
        static let tileFill = NSColor.white.withAlphaComponent(0.07)
        static let pictureEdge = NSColor.white.withAlphaComponent(0.14)
        static let dash = NSColor.white.withAlphaComponent(0.22)
        static let codeFill = NSColor.black.withAlphaComponent(0.15)
        static let hover = NSColor.white.withAlphaComponent(0.05).cgColor
    }

    weak var owner: LuskoClipColumnController?
    private let input = LuskoClipRowInput.InputView()
    private var rowID = ""
    var shownID: String? { rowID.isEmpty ? nil : rowID }
    private var face: LuskoClipCardFace?
    private var tokens: [String] = []
    private var mode: LuskoClipCardMode = .list
    private var number: Int?
    private var batched = false
    /// The row and the state the fill was last set for, so only a change of the pointer over the same row fades.
    private var filled: (row: String, hovered: Bool) = ("", false)
    private var textScale: CGFloat = 1
    private var picture: NSImage?
    private var pictureIsThumbnail = false
    private var swatch: NSColor?
    private var thumbnailTask: Task<Void, Never>?
    private var optionsObserver: NSObjectProtocol?
    private var labelField: NSTextField?
    private lazy var deleteMark = mark("xmark", label: LuskoClipStrings.delete) { [weak self] in self?.owner?.delete(self?.rowID ?? "") }
    private lazy var pinMark = mark("pin.fill", label: LuskoClipStrings.unpin, bare: true) { [weak self] in self?.owner?.unpin(self?.rowID ?? "") }
    private lazy var moreMark = mark("ellipsis", label: LuskoClipStrings.moreActions) { [weak self] in self?.showMenu() }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 160, height: 50))
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layer?.cornerRadius = LuskoClipTheme.panelRadius
        layer?.cornerCurve = .continuous
        input.autoresizingMask = [.width, .height]
        input.frame = bounds
        addSubview(input)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        // A theme, font or detection change repaints the code cards on screen without waiting for a reload.
        optionsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, case .code? = self.face?.content else { return }
            self.needsDisplay = true
        }
    }

    deinit { if let optionsObserver { NotificationCenter.default.removeObserver(optionsObserver) } }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }

    override func setFrameSize(_ newSize: NSSize) {
        let wider = newSize.width != frame.width
        super.setFrameSize(newSize)
        if textScale != 1 { fitBounds() }
        if wider { needsDisplay = true }
    }

    /// The Settings text size (R13). The cell's own coordinates shrink by it, so everything in this file is laid out at 100% and AppKit scales the result: the words, the tiles, the marks
    /// and what a click hits, together. No drawing code knows.
    func apply(scale: CGFloat) {
        guard scale != textScale else { return }
        textScale = scale
        fitBounds()
        needsDisplay = true
    }

    private func fitBounds() {
        setBoundsSize(NSSize(width: frame.width / textScale, height: frame.height / textScale))
        input.frame = bounds
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        thumbnailTask?.cancel()
        thumbnailTask = nil
        face = nil
        rowID = ""
        endLabel()
    }

    /// Reached by a right-click, or a Control-click, which `InputView` lets through.
    override func menu(for event: NSEvent) -> NSMenu? { owner?.menu(for: rowID) }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control), let menu = menu(for: event) {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        } else {
            super.mouseDown(with: event)
        }
    }

    // MARK: Showing a row

    func show(id: String, face: LuskoClipCardFace, tokens: [String], mode: LuskoClipCardMode, number: Int?, editingLabel: String?) {
        let sameRow = id == rowID
        rowID = id
        input.input = LuskoClipRowInput(batchCount: { [weak self] in self?.owner?.batchCount() ?? 0 },
                                        gesture: { [weak self] action in
                                            guard let self else { return }
                                            self.owner?.pointer(action, on: self.rowID)
                                        },
                                        beginDrag: { [weak self] in
                                            guard let self else { return nil }
                                            return self.owner?.beginDrag(self.rowID)
                                        })
        if let editingLabel { beginLabel(editingLabel) } else { endLabel() }
        guard !sameRow || face != self.face || tokens != self.tokens || mode != self.mode || number != self.number else { return }
        let leadingChanged = !sameRow || face.leading != self.face?.leading
        self.face = face
        self.tokens = tokens
        self.mode = mode
        self.number = number
        if leadingChanged { loadLeading(face.leading) }
        setAccessibilityLabel(Self.spoken(face))
        needsDisplay = true
    }

    func setFill(selected: Bool, batched: Bool, hovered: Bool) {
        let colour: CGColor?
        if batched {
            colour = NSColor.controlAccentColor.withAlphaComponent(0.38).cgColor
        } else if selected {
            colour = NSColor.controlAccentColor.withAlphaComponent(0.26).cgColor
        } else {
            colour = hovered ? Style.hover : nil
        }
        if layer?.backgroundColor != colour {
            // Only the pointer fades. A key press answers at once, and a cell put to another row starts clean.
            if filled == (rowID, !hovered), !selected, !batched { fadeFill(from: layer?.backgroundColor) }
            layer?.backgroundColor = colour
        }
        filled = (rowID, hovered)
        if batched != self.batched {
            self.batched = batched
            needsDisplay = true
        }
        setAccessibilitySelected(selected || batched)
        showMarks(hovered)
    }

    /// A layer's own animation: nothing is drawn, on this card or any other.
    private func fadeFill(from old: CGColor?) {
        let fade = CABasicAnimation(keyPath: "backgroundColor")
        fade.fromValue = old ?? NSColor.clear.cgColor
        fade.duration = LuskoClipMotion.hover
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer?.add(fade, forKey: "hover")
    }

    private static func spoken(_ face: LuskoClipCardFace) -> String {
        switch face.content {
        case .text(let text), .name(let text): return text
        case .link(let title, let detail, _): return detail.isEmpty ? title : "\(title), \(detail)"
        case .code(let lines): return lines.joined(separator: " ")
        }
    }

    private func loadLeading(_ leading: LuskoClipCardFace.Leading) {
        thumbnailTask?.cancel()
        thumbnailTask = nil
        picture = nil
        pictureIsThumbnail = false
        swatch = nil
        switch leading {
        case .swatch(let text):
            if let colour = LuskoClipColorParser.swatch(text) {
                swatch = NSColor(srgbRed: colour.red, green: colour.green, blue: colour.blue, alpha: colour.alpha)
            }
        case .file(let path, _):
            picture = ClipboardImageStore.fileIcon(atPath: path)
            loadThumbnail(path)
        case .finder:
            picture = NSWorkspace.shared.icon(forFile: "/System/Library/CoreServices/Finder.app")
        case .image(let name):
            if let path = owner?.imagePath(name) { loadImage(path) }
        case .lines, .glyph, .monogram:
            break
        }
    }

    /// A stored image is ours to decode, off the main thread, through upstream's cache.
    private func loadImage(_ path: String) {
        let source = ClipboardImageStore.ThumbnailSource.file(path: path, maxPixelSize: 80)
        if let cached = ClipboardImageStore.cachedThumbnail(source) {
            picture = cached
            pictureIsThumbnail = true
            return
        }
        thumbnailTask = Task { @MainActor [weak self] in
            let image = await ClipboardImageStore.loadThumbnail(source)
            guard !Task.isCancelled, let self, let image else { return }
            self.picture = image
            self.pictureIsThumbnail = true
            self.needsDisplay = true
        }
    }

    /// A file's frame comes from QuickLook. Until it does, and when it has none, the file's own icon stands in.
    private func loadThumbnail(_ path: String) {
        if let cached = LuskoClipThumb.cached(path) {
            picture = cached
            pictureIsThumbnail = true
            return
        }
        guard face?.missing != true else { return }
        thumbnailTask = Task { @MainActor [weak self] in
            let image = await LuskoClipThumb.load(path)
            guard !Task.isCancelled, let self, let image else { return }
            self.picture = image
            self.pictureIsThumbnail = true
            self.needsDisplay = true
        }
    }

    // MARK: Hover marks

    private func mark(_ symbol: String, label: String, bare: Bool = false, action: @escaping () -> Void) -> LuskoClipMark {
        let view = LuskoClipMark(symbol: symbol, label: label, bare: bare, action: action)
        view.isHidden = true
        addSubview(view)
        return view
    }

    /// A round × at the top right, or on a pinned row its pin mark, which unpins, and ⋯ beside either: everything else a row can do is in that menu (S11). A strip glyph has neither: it
    /// is too small, and its menu is a right-click.
    private func showMarks(_ hovered: Bool) {
        let show = hovered && mode != .strip && labelField == nil
        guard let face, show || hasMarks else { return }
        let side: CGFloat = 14
        let top: CGFloat = mode == .compact ? (bounds.height - side) / 2 : (mode == .list && face.caption != nil ? 2 : 6)
        let right = bounds.width - (mode == .grid ? 4 : 6) - side
        let pinned = face.pinned
        deleteMark.isHidden = !show || pinned
        pinMark.isHidden = !show || !pinned
        moreMark.isHidden = !show
        deleteMark.frame = NSRect(x: right, y: top, width: side, height: side)
        pinMark.frame = deleteMark.frame
        moreMark.frame = NSRect(x: right - side - 4, y: top, width: side, height: side)
        hasMarks = show
    }

    private var hasMarks = false

    private func showMenu() {
        guard let menu = owner?.menu(for: rowID) else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: moreMark.frame.minX, y: moreMark.frame.maxY + 2), in: self)
    }

    // MARK: A label typed in place

    private func beginLabel(_ text: String) {
        guard labelField == nil else { return }
        let field = NSTextField(string: text)
        field.font = Style.captionFont
        field.textColor = Style.scheme.ink.color
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.placeholderString = LuskoClipStrings.labelPlaceholder
        field.delegate = self
        field.lineBreakMode = .byTruncatingTail
        field.frame = NSRect(x: Style.padding, y: 1, width: bounds.width - 2 * Style.padding - 18, height: 16)
        addSubview(field)
        labelField = field
        // The caption's room opens up, and the drawn caption goes.
        needsDisplay = true
        // A turn later: the search field has to let go of its focus first, and it does that in SwiftUI's update.
        DispatchQueue.main.async { [weak self, weak field] in
            if let field, field === self?.labelField { field.window?.makeFirstResponder(field) }
        }
    }

    private func endLabel() {
        guard let field = labelField else { return }
        labelField = nil
        field.delegate = nil
        field.removeFromSuperview()
        needsDisplay = true
    }

    func controlTextDidEndEditing(_ note: Notification) {
        guard let field = labelField else { return }
        owner?.commitLabel(field.stringValue)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let face, let context = NSGraphicsContext.current?.cgContext else { return }
        switch mode {
        case .strip: drawStrip(face, context: context)
        case .grid: drawTile(face, context: context)
        case .compact: drawCompact(face, in: bounds, context: context)
        case .list: drawListCard(face, context: context)
        }
    }

    private func drawListCard(_ face: LuskoClipCardFace, context: CGContext) {
        var top: CGFloat = 0
        if labelField != nil || face.caption != nil {
            top = CGFloat(LuskoClipCardMetrics.caption)
        }
        if labelField == nil, let caption = face.caption {
            let colour = face.captionIsProposal ? Style.scheme.link.color : Style.scheme.tertiary.color
            drawLine(truncated(string(caption, font: Style.captionFont, colour: colour), width: bounds.width - 2 * Style.padding - 16, cut: .end), x: Style.padding, baseline: 12, in: context)
        }
        let room = NSRect(x: 0, y: top, width: bounds.width, height: bounds.height - top)
        if case .code(let lines) = face.content {
            drawCode(lines, runs: face.codeTokens, in: room, context: context)
        } else {
            drawCard(face, in: room, context: context)
        }
        if face.pinned { drawPinMark(top: top > 0 ? 2 : 6) }
        if face.formatted {
            drawLine(CTLineCreateWithAttributedString(string("Aa", font: Style.markFont, colour: Style.scheme.tertiary.color)), x: bounds.width - 19, baseline: bounds.height - 7, in: context)
        }
    }

    private func drawPinMark(top: CGFloat) {
        drawSymbol("pin.fill", size: 10, colour: Style.scheme.tertiary.color, in: NSRect(x: bounds.width - 20, y: top, width: 14, height: 14))
    }

    private func drawCard(_ face: LuskoClipCardFace, in room: NSRect, context: CGContext) {
        let tile = NSRect(x: Style.padding, y: room.minY + (room.height - Style.tile) / 2, width: Style.tile, height: Style.tile)
        drawLeading(face, in: tile, context: context)
        let x = tile.maxX + Style.gap
        // A pin mark at the top right, or an Aa at the bottom right, takes its room from the words rather than sitting on them.
        let width = max(bounds.width - x - Style.markRoom - (face.formatted ? 18 : 0), 20)
        let ink = face.missing ? Style.scheme.secondary.color : Style.scheme.ink.color
        switch face.content {
        case .text(let text):
            let lines = wrapped(string(text, font: Style.titleFont, colour: ink), width: width)
            let block = CGFloat(lines.count) * Style.lineHeight
            for (index, line) in lines.enumerated() {
                drawLine(line, x: x, baseline: room.minY + (room.height - block) / 2 + Style.lineHeight * CGFloat(index) + 13, in: context)
            }
        case .link(let title, let detail, let more):
            let first = truncated(string(title, font: Style.titleFont, colour: ink), width: width, cut: .end)
            if detail.isEmpty, more == 0 {
                drawLine(first, x: x, baseline: room.midY + 4.5, in: context)
            } else {
                let colour = batched ? Style.scheme.secondary.color : Style.scheme.link.color
                drawLine(first, x: x, baseline: room.midY - 3, in: context)
                var left = width
                if more > 0 {
                    let count = CTLineCreateWithAttributedString(string(LuskoClipStrings.moreLinks(more), font: Style.detailFont, colour: Style.scheme.secondary.color))
                    let wide = CGFloat(CTLineGetTypographicBounds(count, nil, nil, nil))
                    drawLine(count, x: x + width - wide, baseline: room.midY + 13, in: context)
                    left -= wide + 6
                }
                drawLine(truncated(string(detail, font: Style.detailFont, colour: colour), width: left, cut: .end), x: x, baseline: room.midY + 13, in: context)
            }
        case .name(let name):
            let line = truncated(string(name, font: Style.titleFont, colour: ink), width: width, cut: .middle)
            if face.missing {
                drawLine(line, x: x, baseline: room.midY - 3, in: context)
                drawTag(LuskoClipStrings.missingTag, x: x, y: room.midY + 3, context: context)
            } else {
                drawLine(line, x: x, baseline: room.midY + 4.5, in: context)
            }
        case .code(let lines):
            drawLine(truncated(string(lines.first ?? "", font: Style.codeFont, colour: ink), width: width, cut: .end), x: x, baseline: room.midY + 4.5, in: context)
        }
    }

    private func drawCompact(_ face: LuskoClipCardFace, in room: NSRect, context: CGContext) {
        let tile = NSRect(x: 6, y: room.minY + (room.height - Style.compactTile) / 2, width: Style.compactTile, height: Style.compactTile)
        drawLeading(face, in: tile, context: context)
        let x = tile.maxX + 9
        let width = max(bounds.width - x - Style.markRoom, 20)
        let line: CTLine
        switch face.content {
        case .text(let text), .name(let text):
            line = truncated(string(text, font: Style.titleFont, colour: Style.scheme.ink.color), width: width, cut: .middle)
        case .link(let title, _, _):
            line = truncated(string(title, font: Style.titleFont, colour: Style.scheme.link.color), width: width, cut: .end)
        case .code(let lines):
            line = truncated(string(lines.first ?? "", font: Style.codeFont, colour: Style.scheme.ink.color), width: width, cut: .end)
        }
        drawLine(line, x: x, baseline: room.midY + 4.5, in: context)
    }

    private func drawCode(_ lines: [String], runs: [[LuskoClipCodeToken]], in room: NSRect, context: CGContext) {
        let theme = LuskoClipCodeThemes.theme(id: LuskoClipCodeOptions.themeID())
        let font = LuskoClipCodeOptions.font(size: 13)
        let box = room.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: box, xRadius: LuskoClipTheme.panelRadius, yRadius: LuskoClipTheme.panelRadius)
        Style.codeFill.setFill()
        path.fill()
        path.lineWidth = 1
        path.setLineDash([3, 3], count: 2, phase: 0)
        Style.dash.setStroke()
        path.stroke()
        let lineHeight = CGFloat(LuskoClipCardMetrics.codeLine)
        let first = room.midY - lineHeight * CGFloat(lines.count) / 2
        for (index, text) in lines.enumerated() {
            let line = truncated(codeString(text.isEmpty ? " " : text, runs: index < runs.count ? runs[index] : [], theme: theme, font: font), width: bounds.width - 24, cut: .end)
            drawLine(line, x: 12, baseline: first + lineHeight * CGFloat(index) + 13, in: context)
        }
    }

    /// A grid tile: no frame, a 40 point picture, and a two-line centred caption cut in the middle. The first line breaks anywhere, as on the page, and the cut keeps the extension.
    private func drawTile(_ face: LuskoClipCardFace, context: CGContext) {
        let side = CGFloat(LuskoClipCardMetrics.tileThumbnail)
        let tile = NSRect(x: (bounds.width - side) / 2, y: 6, width: side, height: side)
        drawLeading(face, in: tile, context: context)
        let text: String
        switch face.content {
        case .text(let words), .name(let words): text = words
        case .link(let title, _, _): text = title
        case .code(let lines): text = lines.first ?? ""
        }
        let colour = face.missing ? Style.scheme.secondary.color : Style.scheme.ink.color
        for (index, line) in wrapped(string(text, font: Style.titleFont, colour: colour), width: bounds.width - 4, anywhere: true).enumerated() {
            let wide = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            drawLine(line, x: (bounds.width - wide) / 2, baseline: tile.maxY + 4 + 15.6 * CGFloat(index) + 12.5, in: context)
        }
        if face.pinned { drawSymbol("pin.fill", size: 9, colour: Style.scheme.tertiary.color, in: NSRect(x: bounds.width - 16, y: 4, width: 12, height: 12)) }
    }

    private func drawStrip(_ face: LuskoClipCardFace, context: CGContext) {
        guard case .text(let glyph) = face.content else { return }
        let line = CTLineCreateWithAttributedString(string(glyph, font: Style.stripFont, colour: Style.scheme.ink.color))
        let wide = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        drawLine(line, x: (bounds.width - wide) / 2, baseline: bounds.midY + 6, in: context)
    }

    private func drawLeading(_ face: LuskoClipCardFace, in tile: NSRect, context: CGContext) {
        if batched {
            drawSymbol("checkmark.circle.fill", size: tile.width * 0.6, colour: .controlAccentColor, in: tile)
            return
        }
        if let number {
            drawNumber(number, in: tile, context: context)
            return
        }
        let corner = Style.tileRadius * tile.width / Style.tile
        let shape = NSBezierPath(roundedRect: tile, xRadius: corner, yRadius: corner)
        switch face.leading {
        case .lines:
            Style.tileFill.setFill()
            shape.fill()
            drawSymbol("text.alignleft", size: tile.width * 0.42, colour: Style.scheme.secondary.color, in: tile)
        case .glyph(let name):
            Style.tileFill.setFill()
            shape.fill()
            drawSymbol(name, size: tile.width * 0.5, colour: Style.scheme.secondary.color, in: tile)
        case .monogram(let letter, let hue):
            NSColor(hue: hue, saturation: 0.5, brightness: 0.48, alpha: 1).setFill()
            shape.fill()
            let line = CTLineCreateWithAttributedString(string(letter, font: NSFont.systemFont(ofSize: tile.width * 0.42, weight: .semibold), colour: .white))
            let width = CTLineGetTypographicBounds(line, nil, nil, nil)
            drawLine(line, x: tile.midX - CGFloat(width) / 2, baseline: tile.midY + tile.width * 0.15, in: context)
        case .swatch:
            drawSwatch(in: tile, corner: corner, context: context)
        case .file(_, let kind):
            drawPicture(in: tile, corner: corner, face: face, kind: kind, context: context)
        case .image, .finder:
            drawPicture(in: tile, corner: corner, face: face, kind: .file, context: context)
        }
    }

    /// Alpha shows on a checker (gaps file §4.4).
    private func drawSwatch(in tile: NSRect, corner: CGFloat, context: CGContext) {
        let shape = NSBezierPath(roundedRect: tile, xRadius: corner, yRadius: corner)
        guard let swatch else {
            Style.tileFill.setFill()
            shape.fill()
            return
        }
        if swatch.alphaComponent < 1 {
            context.saveGState()
            shape.addClip()
            NSColor.white.setFill()
            tile.fill()
            NSColor(white: 0.75, alpha: 1).setFill()
            let step = tile.width / 4
            for row in 0..<4 {
                for column in 0..<4 where (row + column) % 2 == 0 {
                    NSRect(x: tile.minX + CGFloat(column) * step, y: tile.minY + CGFloat(row) * step, width: step, height: step).fill()
                }
            }
            context.restoreGState()
        }
        swatch.setFill()
        shape.fill()
        Style.pictureEdge.setStroke()
        let edge = NSBezierPath(roundedRect: tile.insetBy(dx: 0.5, dy: 0.5), xRadius: corner, yRadius: corner)
        edge.lineWidth = 1
        edge.stroke()
    }

    private func drawPicture(in tile: NSRect, corner: CGFloat, face: LuskoClipCardFace, kind: LuskoClipFileKind, context: CGContext) {
        guard let picture else {
            Style.tileFill.setFill()
            NSBezierPath(roundedRect: tile, xRadius: corner, yRadius: corner).fill()
            if kind == .audio { drawSymbol("music.note", size: tile.width * 0.45, colour: Style.scheme.secondary.color, in: tile) }
            return
        }
        let frame = pictureIsThumbnail ? Self.fitting(picture.size, tile) : tile
        let fraction: CGFloat = face.missing ? 0.45 : 1
        if pictureIsThumbnail {
            let shape = NSBezierPath(roundedRect: frame, xRadius: corner, yRadius: corner)
            context.saveGState()
            shape.addClip()
            picture.draw(in: frame, from: .zero, operation: .sourceOver, fraction: fraction, respectFlipped: true, hints: nil)
            context.restoreGState()
            Style.pictureEdge.setStroke()
            let edge = NSBezierPath(roundedRect: frame.insetBy(dx: 0.5, dy: 0.5), xRadius: corner, yRadius: corner)
            edge.lineWidth = 1
            edge.stroke()
        } else {
            picture.draw(in: frame, from: .zero, operation: .sourceOver, fraction: fraction, respectFlipped: true, hints: nil)
        }
        if kind == .video { drawPlayBadge(on: frame) }
    }

    /// 16 point round, black 60%, sitting on the picture's bottom right corner.
    private func drawPlayBadge(on frame: NSRect) {
        let side: CGFloat = 16
        let badge = NSRect(x: frame.maxX - side + 1.5, y: frame.maxY - side + 1.5, width: side, height: side)
        NSColor.black.withAlphaComponent(0.6).setFill()
        NSBezierPath(ovalIn: badge).fill()
        drawSymbol("play.fill", size: 8, colour: .white, in: badge)
    }

    private func drawNumber(_ number: Int, in tile: NSRect, context: CGContext) {
        let box = NSRect(x: tile.midX - 10, y: tile.midY - 10, width: 20, height: 20)
        NSColor.white.withAlphaComponent(0.3).setStroke()
        NSBezierPath(roundedRect: box.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5).stroke()
        let line = CTLineCreateWithAttributedString(string("\(number)", font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold), colour: Style.scheme.ink.color))
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        drawLine(line, x: box.midX - CGFloat(width) / 2, baseline: box.midY + 4, in: context)
    }

    private func drawTag(_ text: String, x: CGFloat, y: CGFloat, context: CGContext) {
        let colour = Style.scheme.amber.color
        let line = CTLineCreateWithAttributedString(string(text.uppercased(), font: Style.tagFont, colour: colour))
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let box = NSRect(x: x, y: y, width: width + 10, height: 15)
        colour.withAlphaComponent(0.7).setStroke()
        let path = NSBezierPath(roundedRect: box.insetBy(dx: 0.4, dy: 0.4), xRadius: 4, yRadius: 4)
        path.lineWidth = 0.8
        path.stroke()
        drawLine(line, x: x + 5, baseline: y + 11, in: context)
    }

    private func drawSymbol(_ name: String, size: CGFloat, colour: NSColor, in rect: NSRect) {
        guard let image = Self.symbol(name, size: size, colour: colour) else { return }
        let box = NSRect(x: rect.midX - image.size.width / 2, y: rect.midY - image.size.height / 2, width: image.size.width, height: image.size.height)
        image.draw(in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private static var symbols: [String: NSImage] = [:]

    fileprivate static func symbol(_ name: String, size: CGFloat, colour: NSColor) -> NSImage? {
        let key = "\(name)|\(size)|\(colour.hashValue)"
        if let known = symbols[key] { return known }
        // Two palette colours: a filled symbol's mark is its first layer, and it would vanish into the fill with one.
        let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: .regular).applying(NSImage.SymbolConfiguration(paletteColors: [.white, colour]))
        let single = NSImage.SymbolConfiguration(pointSize: size, weight: .regular).applying(NSImage.SymbolConfiguration(paletteColors: [colour]))
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(name.contains("circle.fill") ? configuration : single)
        symbols[key] = image
        return image
    }

    /// Fits a picture inside its tile, the way the page does: a tall frame stays tall.
    private static func fitting(_ size: NSSize, _ tile: NSRect) -> NSRect {
        guard size.width > 0, size.height > 0 else { return tile }
        let scale = min(tile.width / size.width, tile.height / size.height)
        let width = size.width * scale, height = size.height * scale
        return NSRect(x: tile.midX - width / 2, y: tile.midY - height / 2, width: width, height: height)
    }

    // MARK: Text

    private func drawLine(_ line: CTLine, x: CGFloat, baseline: CGFloat, in context: CGContext) {
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.textPosition = CGPoint(x: x, y: baseline)
        CTLineDraw(line, context)
    }

    /// One line of code in the theme's colours: plain ink, a colour for each run the scanner found, and what the search found in the link colour over both.
    private func codeString(_ text: String, runs: [LuskoClipCodeToken], theme: LuskoClipCodeTheme, font: NSFont) -> NSAttributedString {
        let ink = NSAttributedString.Key(kCTForegroundColorAttributeName as String)
        let out = NSMutableAttributedString(string: text, attributes: [.font: font, ink: theme.plain.color.cgColor])
        for run in runs where run.start >= 0 && run.start + run.length <= out.length {
            out.addAttribute(ink, value: theme.color(run.kind).color.cgColor, range: NSRange(location: run.start, length: run.length))
        }
        if !tokens.isEmpty {
            for range in ClipboardHistorySearch.highlightRanges(in: text, tokens: tokens) {
                out.addAttribute(ink, value: Style.scheme.link.color.cgColor, range: NSRange(range, in: text))
            }
        }
        return out
    }

    /// A row's words, with what the search found in the link colour, which holds its contrast where the accent does not.
    private func string(_ text: String, font: NSFont, colour: NSColor) -> NSAttributedString {
        let shown = SearchHighlightText.excerpt(text)
        let base: [NSAttributedString.Key: Any] = [.font: font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): colour.cgColor]
        let out = NSMutableAttributedString(string: shown, attributes: base)
        guard !tokens.isEmpty else { return out }
        for range in ClipboardHistorySearch.highlightRanges(in: shown, tokens: tokens) {
            let span = NSRange(range, in: shown)
            out.addAttribute(NSAttributedString.Key(kCTForegroundColorAttributeName as String), value: Style.scheme.link.color.cgColor, range: span)
            if font == Style.titleFont { out.addAttribute(.font, value: Style.matchFont, range: span) }
        }
        return out
    }

    private func truncated(_ text: NSAttributedString, width: CGFloat, cut: CTLineTruncationType) -> CTLine {
        let line = CTLineCreateWithAttributedString(text)
        guard text.length > 0 else { return line }
        let token = NSAttributedString(string: "…", attributes: text.attributes(at: 0, effectiveRange: nil))
        return CTLineCreateTruncatedLine(line, Double(width), cut, CTLineCreateWithAttributedString(token)) ?? line
    }

    /// Two lines at most: the first takes what fits, and the rest is cut in the middle, so the card shows how the text begins and how it ends.
    private func wrapped(_ text: NSAttributedString, width: CGFloat, anywhere: Bool = false) -> [CTLine] {
        guard text.length > 0 else { return [] }
        let setter = CTTypesetterCreateWithAttributedString(text)
        let first = anywhere ? CTTypesetterSuggestClusterBreak(setter, 0, Double(width)) : CTTypesetterSuggestLineBreak(setter, 0, Double(width))
        let head = CTTypesetterCreateLine(setter, CFRange(location: 0, length: first))
        guard first < text.length else { return [head] }
        return [head, truncated(text.attributedSubstring(from: NSRange(location: first, length: text.length - first)), width: width, cut: .middle)]
    }
}

/// A small mark that shows on hover and takes its own click, above the row's input.
final class LuskoClipMark: NSView {
    private let symbol: String
    private let bare: Bool
    private let action: () -> Void

    init(symbol: String, label: String, bare: Bool, action: @escaping () -> Void) {
        self.symbol = symbol
        self.bare = bare
        self.action = action
        super.init(frame: NSRect(x: 0, y: 0, width: 14, height: 14))
        toolTip = label
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(label)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) { if bounds.contains(convert(event.locationInWindow, from: nil)) { action() } }

    override func draw(_ dirtyRect: NSRect) {
        // A bare mark is only a click target: the pin it covers is the card's own.
        if bare { return }
        // A mark sits on the words of a narrow row, so it mutes what is under it before it draws its own disc.
        NSColor.black.withAlphaComponent(0.6).setFill()
        NSBezierPath(ovalIn: bounds).fill()
        NSColor.white.withAlphaComponent(0.2).setFill()
        NSBezierPath(ovalIn: bounds).fill()
        guard let image = LuskoClipCardCell.symbol(symbol, size: 8, colour: LuskoClipPalette.dark.ink.color) else { return }
        let box = NSRect(x: bounds.midX - image.size.width / 2, y: bounds.midY - image.size.height / 2, width: image.size.width, height: image.size.height)
        image.draw(in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}
