// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R6 (gaps file §4.4, G36). The PINS band: a disclosure, not a heading. Closed, it sits at the top of the column with its pins hidden, and a chevron
// shows on hover. Open, the pins sit above it and the chevron points up, always. It draws one small fill on the frost and nothing else. APP-ONLY.

import AppKit

final class LuskoClipPinsBandView: NSView {
    static let identifier = NSUserInterfaceItemIdentifier("mixer.clip.band")

    var toggle: (() -> Void)?
    var isOpen = false { didSet { if isOpen != oldValue { needsDisplay = true; say() } } }
    private var hovered = false { didSet { if hovered != oldValue { needsDisplay = true } } }
    private var tracking: NSTrackingArea?

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 160, height: CGFloat(LuskoClipCardMetrics.band)))
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        say()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func say() { setAccessibilityLabel(isOpen ? LuskoClipStrings.hidePins : LuskoClipStrings.showPins) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) { if bounds.contains(convert(event.locationInWindow, from: nil)) { toggle?() } }
    override func setFrameSize(_ newSize: NSSize) {
        let wider = newSize.width != frame.width
        super.setFrameSize(newSize)
        if wider { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.withAlphaComponent(hovered ? 0.08 : 0.05).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        let title = NSAttributedString(string: LuskoClipStrings.pinsHeading.uppercased(), attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .bold), .foregroundColor: LuskoClipPalette.dark.tertiary.color])
        title.draw(at: NSPoint(x: 8, y: (bounds.height - title.size().height) / 2))
        guard isOpen || hovered else { return }
        let symbol = NSImage(systemSymbolName: isOpen ? "chevron.up" : "chevron.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold).applying(NSImage.SymbolConfiguration(paletteColors: [LuskoClipPalette.dark.tertiary.color])))
        if let symbol {
            symbol.draw(in: NSRect(x: bounds.width - 10 - symbol.size.width, y: (bounds.height - symbol.size.height) / 2, width: symbol.size.width, height: symbol.size.height),
                        from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }
}
