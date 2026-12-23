// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import AppKit

/// The teleprompter's arithmetic: limits, scrolling and where the panel opens.
enum RecorderPrompterSupport {
    /// Points per second.
    static let speeds: ClosedRange<Double> = 10...150
    static let speedStep: Double = 10
    static let textSizes: ClosedRange<Double> = 18...56
    static let textSizeStep: Double = 4
    static let panelSize = CGSize(width: 560, height: 240)
    /// Room left under the menu bar for the recording indicator.
    static let topGap: CGFloat = 52

    static func clamped(_ value: Double, to range: ClosedRange<Double>) -> Double {
        min(max(value, range.lowerBound), range.upperBound)
    }

    static func advanced(offset: Double, speed: Double, seconds: Double, end: Double) -> Double {
        min(max(offset + speed * max(seconds, 0), 0), max(end, 0))
    }

    /// Centered at the top of the screen, which is where the camera is.
    static func frame(in visibleFrame: CGRect) -> CGRect {
        let width = min(panelSize.width, visibleFrame.width)
        let height = min(panelSize.height, visibleFrame.height - topGap)
        return CGRect(x: (visibleFrame.midX - width / 2).rounded(),
                      y: (visibleFrame.maxY - topGap - height).rounded(),
                      width: width, height: height)
    }
}

/// A floating script under the camera, read while recording. The recorder
/// leaves its window out of the video.
///
/// Nothing exists while it is hidden: the panel and the scroll timer are made
/// when it opens or starts and dropped when it closes or pauses.
final class RecorderPrompter: NSObject, ObservableObject {
    static let shared = RecorderPrompter()

    @Published private(set) var isVisible = false
    @Published private(set) var isScrolling = false
    private(set) var offset: Double = 0

    private let defaults: UserDefaults
    private var panel: NSPanel?
    private var scrollView: NSScrollView?
    private var textView: PrompterTextView?
    private var playButton: PrompterButton?
    private var timer: Timer?
    private var lastTick: CFTimeInterval = 0
    private var lastFrame: CGRect?
    private var laidOutSize = CGSize.zero
    private var observer: NSObjectProtocol?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        super.init()
    }

    /// The windows the capture has to leave out.
    var excludedWindowNumbers: [Int] {
        guard let number = panel?.windowNumber, number > 0 else { return [] }
        return [number]
    }

    var sharingType: NSWindow.SharingType? { panel?.sharingType }

    private var strings: RecorderPrompterStrings {
        FeatureStrings.recorderPrompter(L10n.shared.language)
    }

    private var speed: Double {
        RecorderPrompterSupport.clamped(
            defaults.object(forKey: DefaultsKey.recorderPrompterSpeed) as? Double ?? 40,
            to: RecorderPrompterSupport.speeds)
    }

    private var textSize: Double {
        RecorderPrompterSupport.clamped(
            defaults.object(forKey: DefaultsKey.recorderPrompterTextSize) as? Double ?? 28,
            to: RecorderPrompterSupport.textSizes)
    }

    // MARK: - Showing

    func toggle() {
        isVisible ? hide() : show()
    }

    func show() {
        guard panel == nil else {
            panel?.orderFrontRegardless()
            return
        }
        // The screen with a notch has the built-in camera.
        let screen = NSScreen.screens.first { $0.safeAreaInsets.top > 0 }
            ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let panel = makePanel(frame: lastFrame ?? RecorderPrompterSupport.frame(in: visible))
        self.panel = panel
        offset = 0
        reload()
        panel.orderFrontRegardless()
        isVisible = true
        observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: defaults, queue: .main
        ) { [weak self] _ in self?.reload() }
    }

    func hide() {
        pause()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        lastFrame = panel?.frame ?? lastFrame
        panel?.orderOut(nil)
        panel = nil
        scrollView = nil
        textView = nil
        playButton = nil
        laidOutSize = .zero
        offset = 0
        isVisible = false
    }

    // MARK: - Scrolling

    func togglePlay() {
        isScrolling ? pause() : play()
    }

    func play() {
        guard isVisible, !isScrolling, endOffset > 0 else { return }
        if offset >= endOffset { scroll(to: 0) }
        isScrolling = true
        updatePlayButton()
        lastTick = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            guard let self else { return }
            let now = CACurrentMediaTime()
            self.advance(seconds: now - self.lastTick)
            self.lastTick = now
        }
        // Common modes, so the text keeps moving while a menu or slider is held.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func pause() {
        timer?.invalidate()
        timer = nil
        guard isScrolling else { return }
        isScrolling = false
        updatePlayButton()
    }

    func restart() {
        scroll(to: 0)
    }

    func advance(seconds: Double) {
        guard isScrolling, let scrollView else { return }
        // Someone who scrolled by hand carries on from where they let go.
        let shown = Double(scrollView.contentView.bounds.origin.y)
        if abs(shown - offset) > 1.5 { offset = shown }
        scroll(to: RecorderPrompterSupport.advanced(offset: offset, speed: speed,
                                                    seconds: seconds, end: endOffset))
        if offset >= endOffset { pause() }
    }

    private var endOffset: Double {
        guard let scrollView, let document = scrollView.documentView else { return 0 }
        return Double(max(document.frame.height - scrollView.contentView.bounds.height, 0))
    }

    private func scroll(to value: Double) {
        offset = value
        guard let scrollView else { return }
        scrollView.contentView.scroll(to: CGPoint(x: 0, y: value))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    // MARK: - Content

    private func changeSpeed(by step: Double) {
        defaults.set(RecorderPrompterSupport.clamped(speed + step, to: RecorderPrompterSupport.speeds),
                     forKey: DefaultsKey.recorderPrompterSpeed)
    }

    private func changeTextSize(by step: Double) {
        defaults.set(RecorderPrompterSupport.clamped(textSize + step,
                                                     to: RecorderPrompterSupport.textSizes),
                     forKey: DefaultsKey.recorderPrompterTextSize)
        reload()
    }

    private func reload() {
        guard let textView, let scrollView, let document = scrollView.documentView else { return }
        let script = defaults.string(forKey: DefaultsKey.recorderPrompterScript) ?? ""
        let isEmpty = script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let text = isEmpty ? strings.emptyScript : script
        let font = NSFont.systemFont(ofSize: CGFloat(textSize), weight: .medium)
        let size = scrollView.contentSize
        let width = size.width
        guard textView.string != text || textView.font != font || laidOutSize != size else { return }
        laidOutSize = size
        textView.string = text
        textView.font = font
        textView.alignment = .center
        textView.textColor = isEmpty ? NSColor(white: 1, alpha: 0.55) : .white
        textView.frame = CGRect(x: 0, y: 0, width: width, height: 0)
        guard let layout = textView.layoutManager, let container = textView.textContainer else { return }
        layout.ensureLayout(for: container)
        let textHeight = ceil(layout.usedRect(for: container).height)
            + textView.textContainerInset.height * 2
        textView.frame.size.height = textHeight
        // Blank room below, so the last line can travel up to the camera.
        let tail = isEmpty ? 0 : scrollView.contentSize.height * 0.7
        document.frame = CGRect(x: 0, y: 0, width: width, height: textHeight + tail)
        if isEmpty { pause() }
        scroll(to: min(offset, endOffset))
    }

    // MARK: - Panel

    private func makePanel(frame: CGRect) -> NSPanel {
        let panel = OverlayPanel(contentRect: frame,
                                 styleMask: [.borderless, .nonactivatingPanel, .resizable],
                                 backing: .buffered,
                                 defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        // Above the recorder's area guide, which would otherwise dim it.
        panel.level = .statusBar
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.sharingType = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary,
                                    .stationary, .ignoresCycle]
        panel.minSize = CGSize(width: 420, height: 160)

        let size = frame.size
        let barHeight: CGFloat = 52
        let background = PrompterBackground(frame: CGRect(origin: .zero, size: size))
        background.wantsLayer = true
        background.layer?.backgroundColor = NSColor(white: 0.08, alpha: 0.92).cgColor
        background.layer?.cornerRadius = 16
        background.layer?.cornerCurve = .continuous
        background.layer?.masksToBounds = true
        background.onResize = { [weak self] in self?.reload() }

        let scrollView = NSScrollView(frame: CGRect(x: 0, y: barHeight, width: size.width,
                                                    height: size.height - barHeight - 8))
        scrollView.autoresizingMask = [.width, .height]
        scrollView.drawsBackground = false
        let document = PrompterDocument(frame: CGRect(origin: .zero, size: scrollView.contentSize))
        let textView = PrompterTextView(frame: document.bounds)
        textView.isEditable = false
        textView.isSelectable = false
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 18, height: 6)
        textView.onClick = { [weak self] in self?.togglePlay() }
        document.addSubview(textView)
        scrollView.documentView = document
        background.addSubview(scrollView)

        let words = strings
        let speedStep = RecorderPrompterSupport.speedStep
        let sizeStep = RecorderPrompterSupport.textSizeStep
        let play = PrompterButton("play.fill", words.play) { [weak self] in self?.togglePlay() }
        let bar = NSStackView(views: [
            PrompterButton("backward.end.fill", words.restart) { [weak self] in self?.restart() },
            play,
            PrompterButton("tortoise.fill", words.slower) { [weak self] in self?.changeSpeed(by: -speedStep) },
            PrompterButton("hare.fill", words.faster) { [weak self] in self?.changeSpeed(by: speedStep) },
            PrompterButton("textformat.size.smaller", words.smaller) { [weak self] in
                self?.changeTextSize(by: -sizeStep)
            },
            PrompterButton("textformat.size.larger", words.larger) { [weak self] in
                self?.changeTextSize(by: sizeStep)
            },
            PrompterButton("xmark", words.close) { [weak self] in self?.hide() },
        ])
        bar.spacing = 8
        bar.distribution = .fillEqually
        bar.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        bar.frame = CGRect(x: 0, y: 6, width: size.width, height: 40)
        bar.autoresizingMask = [.width]
        background.addSubview(bar)

        panel.contentView = background
        self.scrollView = scrollView
        self.textView = textView
        self.playButton = play
        return panel
    }

    private func updatePlayButton() {
        playButton?.show(isScrolling ? "pause.fill" : "play.fill",
                         isScrolling ? strings.pause : strings.play)
    }
}

private final class PrompterBackground: NSView {
    var onResize: (() -> Void)?

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        onResize?()
    }
}

private final class PrompterDocument: NSView {
    override var isFlipped: Bool { true }
}

/// A click anywhere on the script starts or pauses it.
private final class PrompterTextView: NSTextView {
    var onClick: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with event: NSEvent) { onClick?() }
}

private final class PrompterButton: NSButton {
    private var onPress: () -> Void = {}

    convenience init(_ symbol: String, _ label: String, onPress: @escaping () -> Void) {
        self.init(frame: .zero)
        self.onPress = onPress
        isBordered = false
        imagePosition = .imageOnly
        contentTintColor = .white
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 1, alpha: 0.12).cgColor
        layer?.cornerRadius = 10
        target = self
        action = #selector(press)
        heightAnchor.constraint(equalToConstant: 40).isActive = true
        show(symbol, label)
    }

    func show(_ symbol: String, _ label: String) {
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .semibold))
        toolTip = label
        setAccessibilityLabel(label)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    @objc private func press() { onPress() }
}
