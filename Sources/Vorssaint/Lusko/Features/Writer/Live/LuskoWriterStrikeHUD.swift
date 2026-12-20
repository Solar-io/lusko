// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike HUD, the panel (docs/design/STRIKE_UPDATE_VISUALS.md section 3; the numbers are in LuskoWriterHUDStyle.swift). APP-ONLY.
// Lusko's dark pill, the same in light and dark appearance: a leading glyph per state, the title and a short detail, left-aligned,
// drawn as a speech bubble ABOVE the line being fixed (below only when there is no room above), its small tail pointing at the line.
// With no rect of its own it uses the caret's line from Accessibility, then the last rect known, and only then the bottom of the
// screen. "Show Strike bubble" off hides every note except a problem and the held-Return note. Fades in with a 4 pt rise over 140 ms, out over 180 ms;
// Reduce Motion keeps the fades and drops the rise. A new state replaces the old one in place.
//
// It is a borderless, non-activating panel that ignores the mouse and is never key, so showing it cannot move focus or the caret out
// of the app being typed in. Used by the fix note (LuskoWriterHUD) and the rewrite offer (LuskoWriterOfferPill).

import AppKit
import QuartzCore

@MainActor
final class LuskoWriterStrikeHUD {
    private var panel: NSPanel?
    private var content: ContentView?
    private var generation = 0
    private var shownAt: TimeInterval = 0
    private var anchored = false
    private(set) var isShowing = false

    /// `anchorAX` is the fixed text's rect as Accessibility reports it (top-left origin on the primary display), or nil.
    func show(_ hud: LuskoWriterHUDContent, anchorAX: CGRect?) {
        // Read live, so the toggle works the moment it is flipped.
        guard LuskoWriterHUDSpec.shows(glyph: hud.glyph, bubbleOn: LuskoWriterHUDSpec.bubbleEnabled()) else {
            hide()
            return
        }
        let panel = self.panel ?? makePanel()
        guard let content else { return }
        generation += 1
        content.update(hud)
        let anchorAX = anchorAX ?? Self.fallbackAnchor()
        let target = place(content, anchorAX: anchorAX)
        let replacing = isShowing && panel.isVisible
        isShowing = true
        anchored = anchorAX != nil
        shownAt = ProcessInfo.processInfo.systemUptime
        content.needsDisplay = true
        if replacing {
            // One HUD at a time: the new state takes the old one's place with no exit in between.
            panel.setFrame(target, display: true)
            panel.alphaValue = 1
            return
        }
        enter(panel, to: target)
    }

    /// A line rect arrived just after the HUD went up without one: move the pill under the text while it is still fading in.
    func reanchor(_ anchorAX: CGRect) {
        guard isShowing, !anchored, let panel, ProcessInfo.processInfo.systemUptime - shownAt < 0.4 else { return }
        guard let content else { return }
        anchored = true
        panel.setFrame(place(content, anchorAX: anchorAX), display: true)
    }

    /// No rect of its own: the line from the last second, the caret's line as Accessibility reports it now, the last rect known.
    private static func fallbackAnchor() -> CGRect? {
        let fresh = LuskoWriterHUDAnchor.recent()
        let caret = fresh == nil ? LuskoWriterHUDCaret.rect() : nil
        if let caret { LuskoWriterHUDAnchor.remember(axRect: caret) }
        return LuskoWriterHUDAnchor.choose(fresh: fresh, caret: caret, lastKnown: LuskoWriterHUDAnchor.lastKnown())
    }

    func hide() {
        guard isShowing, let panel else { return }
        isShowing = false
        let token = generation
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = LuskoWriterHUDSpec.exitSeconds
            context.timingFunction = CAMediaTimingFunction(name: .linear)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == token, !self.isShowing else { return }
                self.content?.stopProgress()
                self.panel?.orderOut(nil)
            }
        })
    }

    private func enter(_ panel: NSPanel, to target: CGRect) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        var start = target
        if !reduceMotion { start.origin.y -= LuskoWriterHUDSpec.enterRise }
        panel.setFrame(start, display: false)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        panel.display()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = LuskoWriterHUDSpec.enterSeconds
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0, 0, 1)
            panel.animator().alphaValue = 1
            if !reduceMotion { panel.animator().setFrame(target, display: true) }
        }
    }

    /// The panel's frame for the bubble, and the tail the content draws.
    private func place(_ content: ContentView, anchorAX: CGRect?) -> CGRect {
        let screens = NSScreen.screens
        var placement: LuskoWriterHUDSpec.Placement?
        if let anchorAX, let primary = screens.first {
            let line = LuskoWriterStrikeLine.appKitRect(fromAX: anchorAX, primaryScreenHeight: primary.frame.height)
            if let screen = screens.first(where: { $0.frame.intersects(line) }) {
                placement = LuskoWriterHUDSpec.placement(body: content.preferredSize, line: line, visible: screen.visibleFrame)
            }
        }
        if placement == nil {
            let screen = screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main ?? screens.first
            let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 800, height: 600)
            placement = LuskoWriterHUDSpec.placement(body: content.preferredSize, line: nil, visible: visible)
        }
        let made = placement!
        content.setTail(made.tail, at: made.tailX)
        return CGRect(origin: made.origin, size: made.size)
    }

    private func makePanel() -> NSPanel {
        let made = OverlayPanel(contentRect: CGRect(x: 0, y: 0, width: 200, height: 44),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let view = ContentView(frame: made.contentRect(forFrameRect: made.frame))
        view.autoresizingMask = [.width, .height]
        made.contentView = view
        made.isOpaque = false
        made.backgroundColor = .clear
        made.hasShadow = true
        made.level = .statusBar
        made.ignoresMouseEvents = true
        made.isReleasedWhenClosed = false
        made.hidesOnDeactivate = false
        made.becomesKeyOnlyIfNeeded = true
        made.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel = made
        content = view
        return made
    }

    // MARK: drawing

    private final class ContentView: NSView {
        private let title = NSTextField(labelWithString: "")
        private let detail = NSTextField(wrappingLabelWithString: "")
        private let symbol = NSImageView()
        private let track = CALayer()
        private let fill = CALayer()
        private var glyph: LuskoWriterHUDGlyph = .none
        private var progress = false
        private var detailLines = 0
        /// The bubble's size without its tail.
        private(set) var preferredSize = CGSize(width: 200, height: LuskoWriterHUDSpec.heightWithDetail)
        private var tail = LuskoWriterHUDSpec.Tail.none
        private var tailX: CGFloat = 0

        func setTail(_ tail: LuskoWriterHUDSpec.Tail, at x: CGFloat) {
            guard tail != self.tail || x != tailX else { return }
            self.tail = tail
            tailX = x
            needsLayout = true
            needsDisplay = true
        }

        /// The bubble's body inside the panel: the panel less the tail's strip (at the bottom for a tail pointing down, the top for up).
        private var body: CGRect {
            switch tail {
            case .none: return bounds
            case .down: return CGRect(x: 0, y: LuskoWriterHUDSpec.tailHeight, width: bounds.width, height: max(0, bounds.height - LuskoWriterHUDSpec.tailHeight))
            case .up: return CGRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - LuskoWriterHUDSpec.tailHeight))
            }
        }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            title.font = .systemFont(ofSize: LuskoWriterHUDSpec.titleSize, weight: .semibold)
            title.textColor = .white
            title.lineBreakMode = .byTruncatingTail
            title.maximumNumberOfLines = 1
            title.cell?.truncatesLastVisibleLine = true
            detail.font = .systemFont(ofSize: LuskoWriterHUDSpec.detailSize)
            detail.textColor = NSColor.white.withAlphaComponent(LuskoWriterHUDSpec.detailAlpha)
            detail.maximumNumberOfLines = LuskoWriterHUDSpec.maxDetailLines
            detail.cell?.truncatesLastVisibleLine = true
            detail.lineBreakMode = .byWordWrapping
            symbol.imageScaling = .scaleProportionallyDown
            for view in [title, detail, symbol] as [NSView] { addSubview(view) }
            track.backgroundColor = NSColor.white.withAlphaComponent(0.16).cgColor
            track.cornerRadius = 1.5
            track.masksToBounds = true
            track.isHidden = true
            fill.backgroundColor = NSColor.white.withAlphaComponent(0.8).cgColor
            fill.cornerRadius = 1.5
            track.addSublayer(fill)
            layer?.addSublayer(track)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        func update(_ hud: LuskoWriterHUDContent) {
            stopProgress()
            glyph = hud.glyph
            progress = hud.progress
            title.stringValue = hud.title
            detail.stringValue = hud.detail
            detail.isHidden = hud.detail.isEmpty
            if let name = hud.glyph.symbolName,
               let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold)) {
                symbol.image = image
                symbol.contentTintColor = Self.color(hud.glyph.tint)
                symbol.isHidden = false
            } else {
                symbol.isHidden = true
            }
            let hasGlyph = hud.glyph != .none
            let limit = LuskoWriterHUDSpec.textWidthLimit(glyph: hasGlyph)
            let titleWidth = min(limit, title.attributedStringValue.size().width + 4)
            var detailWidth: CGFloat = 0
            detailLines = 0
            if !hud.detail.isEmpty {
                let attributed = detail.attributedStringValue
                let single = attributed.size().width + 4
                if single <= limit {
                    detailWidth = single
                    detailLines = 1
                } else {
                    detailWidth = limit
                    let bounds = attributed.boundingRect(with: CGSize(width: limit - 4, height: 200),
                                                         options: [.usesLineFragmentOrigin, .usesFontLeading])
                    detailLines = min(LuskoWriterHUDSpec.maxDetailLines, max(1, Int((bounds.height / 12.5).rounded())))
                }
            }
            preferredSize = LuskoWriterHUDSpec.size(titleWidth: titleWidth, detailWidth: detailWidth, detailLines: detailLines,
                                                    glyph: hasGlyph, progress: hud.progress)
            setAccessibilityLabel([hud.title, hud.detail].filter { !$0.isEmpty }.joined(separator: ". "))
            needsLayout = true
            needsDisplay = true
        }

        override func layout() {
            super.layout()
            let pad = LuskoWriterHUDSpec.horizontalPadding
            let hasGlyph = glyph != .none
            let textX = pad + (hasGlyph ? LuskoWriterHUDSpec.glyphSlot + LuskoWriterHUDSpec.glyphGap : 0)
            let textWidth = max(0, bounds.width - textX - pad)
            let bodyBox = body
            let bottomInset: CGFloat = progress ? LuskoWriterHUDSpec.progressExtra : 0
            let detailHeight = CGFloat(detailLines) * LuskoWriterHUDSpec.detailLineHeight
            let block = 17 + detailHeight
            let blockBottom = bodyBox.minY + bottomInset + ((bodyBox.height - bottomInset - block) / 2).rounded()
            detail.frame = CGRect(x: textX - 2, y: blockBottom, width: textWidth + 4, height: detailHeight)
            title.frame = CGRect(x: textX - 2, y: blockBottom + detailHeight, width: textWidth + 4, height: 17)
            let glyphY = bodyBox.minY + bottomInset + ((bodyBox.height - bottomInset - LuskoWriterHUDSpec.glyphSlot) / 2).rounded()
            symbol.frame = CGRect(x: pad, y: glyphY, width: LuskoWriterHUDSpec.glyphSlot, height: LuskoWriterHUDSpec.glyphSlot)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            track.isHidden = !progress
            track.frame = CGRect(x: 24, y: body.minY + 7, width: max(0, bounds.width - 48), height: 3)
            CATransaction.commit()
            if progress { startProgress() }
        }

        private func startProgress() {
            guard fill.animation(forKey: "shuttle") == nil, fill.animation(forKey: "pulse") == nil else { return }
            let width = track.bounds.width
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                // Reduce Motion: the fill does not travel; it sits at full width and pulses.
                fill.frame = track.bounds
                CATransaction.commit()
                let pulse = CABasicAnimation(keyPath: "opacity")
                pulse.fromValue = 0.4 / 0.8
                pulse.toValue = 1
                pulse.duration = 0.8
                pulse.autoreverses = true
                pulse.repeatCount = .infinity
                fill.add(pulse, forKey: "pulse")
                return
            }
            fill.frame = CGRect(x: 0, y: 0, width: width * 0.3, height: 3)
            CATransaction.commit()
            let shuttle = CABasicAnimation(keyPath: "position.x")
            shuttle.fromValue = -width * 0.15
            shuttle.toValue = width * 1.15
            shuttle.duration = 1.2
            shuttle.repeatCount = .infinity
            shuttle.timingFunction = CAMediaTimingFunction(name: .linear)
            fill.add(shuttle, forKey: "shuttle")
        }

        func stopProgress() {
            fill.removeAllAnimations()
        }

        override func draw(_ dirtyRect: NSRect) {
            let workspace = NSWorkspace.shared
            let box = body.insetBy(dx: 0.5, dy: 0.5)
            let pill = bubblePath(box)
            let alpha = workspace.accessibilityDisplayShouldReduceTransparency ? 1 : LuskoWriterHUDSpec.fillAlpha
            NSColor(calibratedWhite: LuskoWriterHUDSpec.fillWhite, alpha: alpha).setFill()
            pill.fill()
            let stroke = workspace.accessibilityDisplayShouldIncreaseContrast
                ? LuskoWriterHUDSpec.strokeAlphaIncreaseContrast : LuskoWriterHUDSpec.strokeAlpha
            NSColor.white.withAlphaComponent(stroke).setStroke()
            pill.lineWidth = 1
            pill.stroke()
            guard glyph == .fix || glyph == .offer else { return }
            // The small strike: a 12 x 2 pt dash centred in the 16 pt slot; dashed 2/2 for an offer.
            let pad = LuskoWriterHUDSpec.horizontalPadding
            let bottomInset: CGFloat = progress ? LuskoWriterHUDSpec.progressExtra : 0
            let midY = body.minY + bottomInset + (body.height - bottomInset) / 2
            Self.color(glyph.tint).setFill()
            if glyph == .fix {
                NSBezierPath(roundedRect: CGRect(x: pad + 2, y: midY - 1, width: 12, height: 2), xRadius: 1, yRadius: 1).fill()
            } else {
                for i in 0..<3 { CGRect(x: pad + 2 + CGFloat(i) * 4, y: midY - 1, width: 2, height: 2).fill() }
            }
        }

        /// The bubble's outline as ONE path, so the hairline runs round the tail too: rounded corners, and a small triangle on the bottom
        /// edge (tail down) or the top edge (tail up) centred on `tailX`.
        private func bubblePath(_ box: CGRect) -> NSBezierPath {
            let r = min(LuskoWriterHUDSpec.bubbleRadius, box.height / 2)
            let half = LuskoWriterHUDSpec.tailWidth / 2, tall = LuskoWriterHUDSpec.tailHeight
            let tx = min(max(tailX, box.minX + r + half), box.maxX - r - half)
            let p = NSBezierPath()
            p.move(to: CGPoint(x: box.minX + r, y: box.minY))
            if tail == .down {
                p.line(to: CGPoint(x: tx - half, y: box.minY))
                p.line(to: CGPoint(x: tx, y: box.minY - tall))
                p.line(to: CGPoint(x: tx + half, y: box.minY))
            }
            p.line(to: CGPoint(x: box.maxX - r, y: box.minY))
            p.appendArc(from: CGPoint(x: box.maxX, y: box.minY), to: CGPoint(x: box.maxX, y: box.minY + r), radius: r)
            p.line(to: CGPoint(x: box.maxX, y: box.maxY - r))
            p.appendArc(from: CGPoint(x: box.maxX, y: box.maxY), to: CGPoint(x: box.maxX - r, y: box.maxY), radius: r)
            if tail == .up {
                p.line(to: CGPoint(x: tx + half, y: box.maxY))
                p.line(to: CGPoint(x: tx, y: box.maxY + tall))
                p.line(to: CGPoint(x: tx - half, y: box.maxY))
            }
            p.line(to: CGPoint(x: box.minX + r, y: box.maxY))
            p.appendArc(from: CGPoint(x: box.minX, y: box.maxY), to: CGPoint(x: box.minX, y: box.maxY - r), radius: r)
            p.line(to: CGPoint(x: box.minX, y: box.minY + r))
            p.appendArc(from: CGPoint(x: box.minX, y: box.minY), to: CGPoint(x: box.minX + r, y: box.minY), radius: r)
            p.close()
            return p
        }

        private static func color(_ tint: (hex: String, alpha: Double)) -> NSColor {
            let value = UInt32(tint.hex.dropFirst(), radix: 16) ?? 0xFFFFFF
            return NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                           blue: CGFloat(value & 0xFF) / 255, alpha: CGFloat(tint.alpha))
        }
    }
}
