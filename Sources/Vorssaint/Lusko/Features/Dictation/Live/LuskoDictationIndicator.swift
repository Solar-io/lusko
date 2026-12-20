// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The small recording indicator. APP-ONLY. A non-activating pill at the bottom centre of the screen the pointer is on, so
// showing it never takes focus from the app the words are about to be pasted into. It is Lusko's dark HUD pill (the tokens of
// docs/design/STRIKE_UPDATE_VISUALS.md section 3.1, from `LuskoWriterHUDSpec`), the same in light and dark appearance.
//
// While recording it holds a short waveform and nothing else. The bars move gently on a loop and do not follow the voice (per the design notes,
// 2026-11-21: "it doesn't need to move with the actual voice"); under Reduce Motion they stand still. When the recording ends the
// pill goes and the words simply arrive: there is no working, pasted or copied panel. It comes back only for a line the person
// needs (`LuskoDictationResult.indicatorMessage`), which fades by itself. While a recording runs without a key held (started from
// the Command Bar or the settings page) a small stop square follows the bars and a click on the pill stops it; otherwise the pill
// ignores the mouse, so it never takes a click meant for what is under it.

import AppKit
import QuartzCore

@MainActor
final class LuskoDictationIndicator: LuskoDictationIndicating {
    private var panel: NSPanel?
    private var pill: PillView?
    private var clickToStop = false
    /// Bumped by every show(), so a fade-out overtaken by a newer show() does not order the panel out.
    private var generation = 0
    private var isShowing = false
    var onStop: (() -> Void)?

    func show(_ state: LuskoDictationIndicatorState) {
        // A pill that is not showing is rebuilt rather than reused. After a display change (a mirrored TV, 2026-12-02) a kept
        // panel could fade in at the right place while the window server never drew it again until a relaunch; a fresh panel
        // per entrance is what a relaunch did. One small borderless panel per recording costs nothing.
        if let old = self.panel, !isShowing {
            old.orderOut(nil)
            self.panel = nil
            self.pill = nil
        }
        let panel = self.panel ?? makePanel()
        guard let pill else { return }
        generation += 1
        switch state {
        case .listening(let canClick):
            clickToStop = canClick
            pill.showWave(stop: canClick)
        case .message(let text):
            clickToStop = false
            pill.showMessage(text)
            NSAccessibility.post(element: panel, notification: .announcementRequested,
                                 userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
        panel.ignoresMouseEvents = !clickToStop
        let target = frame(for: pill.preferredSize)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if panel.isVisible {
            // One pill at a time: the new state takes the old one's place at once. Through the animator, so the rise of an
            // entrance still under way (a tap of the shortcut: the waveform, then a line, milliseconds apart) is replaced
            // rather than carrying the panel back to the waveform's size.
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                panel.animator().setFrame(target, display: true)
            }
            guard !isShowing else { return }
            // Still fading out: come back from where the fade got to.
            isShowing = true
            NSAnimationContext.runAnimationGroup { context in
                context.duration = LuskoWriterHUDSpec.enterSeconds
                panel.animator().alphaValue = 1
            }
            return
        }
        var start = target
        if !reduceMotion { start.origin.y -= LuskoWriterHUDSpec.enterRise }
        panel.setFrame(start, display: false)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        isShowing = true
        panel.display()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = LuskoWriterHUDSpec.enterSeconds
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0, 0, 1)
            panel.animator().alphaValue = 1
            if !reduceMotion { panel.animator().setFrame(target, display: true) }
        }
    }

    func hide() {
        guard isShowing, let panel else { return }
        isShowing = false
        clickToStop = false
        panel.ignoresMouseEvents = true
        let token = generation
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = LuskoWriterHUDSpec.exitSeconds
            context.timingFunction = CAMediaTimingFunction(name: .linear)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == token, !self.isShowing else { return }
                self.pill?.stopWave()
                self.panel?.orderOut(nil)
            }
        })
    }

    private func frame(for size: CGSize) -> CGRect {
        let screens = NSScreen.screens
        let screen = screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main ?? screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 800, height: 600)
        return CGRect(x: (visible.midX - size.width / 2).rounded(), y: (visible.minY + LuskoWriterHUDSpec.fallbackBottom).rounded(),
                      width: size.width, height: size.height)
    }

    private func makePanel() -> NSPanel {
        let made = OverlayPanel(contentRect: CGRect(x: 0, y: 0, width: 80, height: LuskoWriterHUDSpec.heightTitleOnly),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let view = PillView(frame: made.contentRect(forFrameRect: made.frame))
        view.autoresizingMask = [.width, .height]
        view.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(clicked)))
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
        pill = view
        return made
    }

    @objc private func clicked() {
        if clickToStop { onStop?() }
    }

    // MARK: drawing

    /// The waveform's shape. Thirteen bars, tallest in the middle, spread across the width of the "Nothing heard" message so the
    /// pill keeps one size; each one loops through the same few heights at its own pace and phase, so together they drift like
    /// speech without following it.
    private enum Wave {
        static let barWidth: CGFloat = 3
        static let tallest: CGFloat = 16
        static let shortest: CGFloat = 4
        /// How tall each bar can get, as a share of `tallest - shortest`.
        static let envelope: [CGFloat] = [0.4, 0.5, 0.62, 0.74, 0.86, 0.95, 1, 0.95, 0.86, 0.74, 0.62, 0.5, 0.4]
        /// Seconds per loop and where in it each bar starts.
        static let periods: [CFTimeInterval] = [1.3, 1.05, 1.45, 1.2, 1.55, 1.1, 1.35, 1.25, 1.5, 1.15, 1.4, 1.0, 1.3]
        static let phases: [CFTimeInterval] = [0, 0.35, 0.7, 0.15, 0.5, 0.85, 0.25, 0.6, 0.1, 0.45, 0.8, 0.3, 0.65]
        /// The loop, as a share of each bar's reach. It never drops to nothing: the pill says "listening", not "loud".
        static let loop: [CGFloat] = [0.45, 0.9, 0.6, 1, 0.5, 0.45]
        /// Reduce Motion: the bars stand at this share.
        static let still: CGFloat = 0.75
        /// The stop square for a recording that no key is holding.
        static let stopSide: CGFloat = 9
        static let stopGap: CGFloat = 10

        /// The bars' span: the "Nothing heard" message's width at the pill's font, so the recording pill and that message match.
        static func width(font: NSFont) -> CGFloat {
            let text = NSAttributedString(string: LuskoDictationStrings.nothingHeard, attributes: [.font: font])
            return (text.size().width + 4).rounded(.up)
        }

        /// The left edge of each bar across `span`, evenly spaced, first and last at the ends.
        static func x(bar: Int, span: CGFloat) -> CGFloat {
            guard envelope.count > 1 else { return 0 }
            return ((span - barWidth) * CGFloat(bar) / CGFloat(envelope.count - 1) * 2).rounded() / 2
        }

        static func height(bar: Int, share: CGFloat) -> CGFloat {
            shortest + (tallest - shortest) * envelope[bar] * share
        }
    }

    private final class PillView: NSView {
        private let label = NSTextField(wrappingLabelWithString: "")
        private let bars: [CALayer] = Wave.envelope.map { _ in CALayer() }
        private let stop = CALayer()
        private var waving = false
        private var hasStop = false
        private var messageLines = 1
        private(set) var preferredSize = CGSize(width: 80, height: LuskoWriterHUDSpec.heightTitleOnly)

        /// The message's line height at the HUD's title size; a second line adds this much to the pill.
        private static let lineHeight: CGFloat = 17
        private static let maxLines = 2

        /// The bars' span, from the message font.
        private var waveSpan: CGFloat { Wave.width(font: label.font ?? .systemFont(ofSize: LuskoWriterHUDSpec.titleSize, weight: .semibold)) }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            label.font = .systemFont(ofSize: LuskoWriterHUDSpec.titleSize, weight: .semibold)
            label.textColor = .white
            label.alignment = .center
            label.maximumNumberOfLines = Self.maxLines
            label.cell?.truncatesLastVisibleLine = true
            label.lineBreakMode = .byWordWrapping
            label.isSelectable = false
            label.isHidden = true
            addSubview(label)
            // Lusko's amber, its dark-appearance strength (LuskoTheme's accent on a dark ground) whatever the system appearance is:
            // the pill is always dark.
            let amber = NSColor(srgbRed: 0xF0 / 255, green: 0xAE / 255, blue: 0x4A / 255, alpha: 1).cgColor
            for bar in bars {
                bar.backgroundColor = amber
                bar.cornerRadius = Wave.barWidth / 2
                bar.isHidden = true
                layer?.addSublayer(bar)
            }
            stop.backgroundColor = NSColor.white.withAlphaComponent(0.9).cgColor
            stop.cornerRadius = 2
            stop.isHidden = true
            layer?.addSublayer(stop)
            setAccessibilityElement(true)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        /// A click on the pill is the stop, even while another app is active.
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        func showWave(stop withStop: Bool) {
            waving = true
            hasStop = withStop
            label.isHidden = true
            let pad = LuskoWriterHUDSpec.horizontalPadding
            let width = pad * 2 + waveSpan + (withStop ? Wave.stopGap + Wave.stopSide : 0)
            preferredSize = CGSize(width: width, height: LuskoWriterHUDSpec.heightTitleOnly)
            setAccessibilityRole(withStop ? .button : .staticText)
            setAccessibilityLabel(withStop ? "\(LuskoDictationStrings.listening) \(LuskoDictationStrings.stopHint)" : LuskoDictationStrings.listening)
            needsLayout = true
            needsDisplay = true
        }

        func showMessage(_ text: String) {
            stopWave()
            label.stringValue = text
            label.isHidden = false
            let pad = LuskoWriterHUDSpec.horizontalPadding
            let limit = LuskoWriterHUDSpec.textWidthLimit(glyph: false)
            let attributed = label.attributedStringValue
            let single = attributed.size().width + 4
            var textWidth = single
            messageLines = 1
            if single > limit {
                textWidth = limit
                let box = attributed.boundingRect(with: CGSize(width: limit - 4, height: 200), options: [.usesLineFragmentOrigin, .usesFontLeading])
                messageLines = min(Self.maxLines, max(1, Int((box.height / 16).rounded(.up))))
            }
            let height = LuskoWriterHUDSpec.heightTitleOnly + CGFloat(messageLines - 1) * Self.lineHeight
            preferredSize = CGSize(width: min(LuskoWriterHUDSpec.maxWidth, pad * 2 + textWidth.rounded(.up)), height: height)
            setAccessibilityRole(.staticText)
            setAccessibilityLabel(text)
            needsLayout = true
            needsDisplay = true
        }

        func stopWave() {
            waving = false
            hasStop = false
            for bar in bars {
                bar.removeAllAnimations()
                bar.isHidden = true
            }
            stop.isHidden = true
        }

        override func layout() {
            super.layout()
            let pad = LuskoWriterHUDSpec.horizontalPadding
            let textHeight = CGFloat(messageLines) * Self.lineHeight
            label.frame = CGRect(x: pad - 2, y: ((bounds.height - textHeight) / 2).rounded(), width: max(0, bounds.width - pad * 2 + 4), height: textHeight)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let midY = bounds.midY
            let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            for (index, bar) in bars.enumerated() {
                bar.isHidden = !waving
                let x = pad + Wave.x(bar: index, span: waveSpan)
                let still = Wave.height(bar: index, share: reduceMotion ? Wave.still : Wave.loop[0])
                bar.bounds = CGRect(x: 0, y: 0, width: Wave.barWidth, height: still)
                bar.position = CGPoint(x: x + Wave.barWidth / 2, y: midY)
            }
            stop.isHidden = !(waving && hasStop)
            stop.frame = CGRect(x: pad + waveSpan + Wave.stopGap, y: (midY - Wave.stopSide / 2).rounded(), width: Wave.stopSide, height: Wave.stopSide)
            CATransaction.commit()
            if waving && !reduceMotion { startWave() }
        }

        private func startWave() {
            for (index, bar) in bars.enumerated() where bar.animation(forKey: "wave") == nil {
                let loop = CAKeyframeAnimation(keyPath: "bounds.size.height")
                loop.values = Wave.loop.map { Wave.height(bar: index, share: $0) }
                loop.calculationMode = .cubic
                loop.duration = Wave.periods[index]
                loop.timeOffset = Wave.periods[index] * Wave.phases[index]
                loop.repeatCount = .infinity
                bar.add(loop, forKey: "wave")
            }
        }

        override func draw(_ dirtyRect: NSRect) {
            let workspace = NSWorkspace.shared
            let box = bounds.insetBy(dx: 0.5, dy: 0.5)
            let radius = box.height / 2
            let pill = NSBezierPath(roundedRect: box, xRadius: radius, yRadius: radius)
            let alpha = workspace.accessibilityDisplayShouldReduceTransparency ? 1 : LuskoWriterHUDSpec.fillAlpha
            NSColor(calibratedWhite: LuskoWriterHUDSpec.fillWhite, alpha: alpha).setFill()
            pill.fill()
            let stroke = workspace.accessibilityDisplayShouldIncreaseContrast
                ? LuskoWriterHUDSpec.strokeAlphaIncreaseContrast : LuskoWriterHUDSpec.strokeAlpha
            NSColor.white.withAlphaComponent(stroke).setStroke()
            pill.lineWidth = 1
            pill.stroke()
        }
    }
}
