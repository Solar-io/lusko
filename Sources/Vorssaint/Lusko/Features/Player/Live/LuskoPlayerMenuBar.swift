// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-P. The menu bar pill: artwork, title and artist, play/pause, next, a chevron, and a thin
// progress line under it. Clicking the body drops the full player panel down from it. One status
// item, present only while the pill preference is on and the feature is installed. APP-ONLY
// (Live/ is not in the test build); which item exists is decided by `LuskoStatusItemPlan`, and what
// the pill shows, where its parts sit and when it repaints are decided by `LuskoPlayerPillModel.swift`,
// which is.
//
// The pill is ONE custom-drawn view: no Auto Layout, no subviews, no layers, no animating controls.
// On macOS 26 every display's menu bar holds a replicant of the status item, and anything that dirties
// the button's view tree re-snapshots all of them (`-[NSStatusItem _updateReplicants]`, 90% of the
// main thread with the old stack-of-controls pill). It now draws only when something it shows changed.
//
// Reconciled through `LuskoStatusItemSet`, the same helper the web portal and the menu bar apps use,
// so the item's autosave name and button identifier follow the shared `mixer.status` scheme.

import AppKit
import Combine
import ImageIO
import SwiftUI

@MainActor
final class LuskoPlayerMenuBar {
    static let shared = LuskoPlayerMenuBar()

    private lazy var items = LuskoStatusItemSet<LuskoPlayerStatusItem>(
        make: { LuskoPlayerStatusItem(slot: $0) },
        update: { $0.refresh(slot: $1) },
        remove: { $0.dispose() })

    /// Idempotent. Wanted items come from the shared plan, filtered to this feature, and only while
    /// the service is running (an uninstalled feature contributes nothing).
    func reconcile() {
        let wanted = LuskoPlayerService.shared.isRunning
            ? LuskoStatusItemPlan.wanted().filter { $0.featureID == LuskoPlayerFeature.descriptor.id }
            : []
        items.apply(wanted: wanted)
    }
}

/// What the pill has drawn since launch (`player pill status`).
@MainActor
enum LuskoPlayerPillStats {
    static var counters = LuskoPlayerPillCounters()
}

/// One live pill: the `NSStatusItem`, its view and its popover.
@MainActor
final class LuskoPlayerStatusItem: NSObject, NSPopoverDelegate {
    private var slot: LuskoStatusItemSlot
    private var statusItem: NSStatusItem?
    private let pill: LuskoPlayerPillView
    private var popover: NSPopover?
    private let dismissal = LuskoPopoverDismissal()
    private var cancellable: AnyCancellable?
    private var layoutCancellable: AnyCancellable?

    init(slot: LuskoStatusItemSlot) {
        self.slot = slot
        pill = LuskoPlayerPillView()
        super.init()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = slot.autosaveName
        item.isVisible = true
        // The pill lives inside the standard button, which fills the item. It handles its own clicks
        // (the buttons by where they land, the bare body opens the panel). The button keeps drawing the
        // system highlight behind the pill while the panel is open.
        if let button = item.button {
            button.title = ""
            button.image = nil
            pill.frame = button.bounds
            pill.autoresizingMask = [.width, .height]
            button.addSubview(pill)
        }
        pill.onOpen = { [weak self] in self?.togglePanel() }
        statusItem = item
        // objectWillChange fires before the write, so the refresh waits one run-loop turn.
        cancellable = LuskoPlayerService.shared.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshPill() }
        // An appearance change (style, artwork) reshapes the pill at once, with no relaunch.
        layoutCancellable = LuskoPlayerLayoutStore.shared.$options
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshPill() }
        refreshPill()
    }

    func refresh(slot: LuskoStatusItemSlot) {
        self.slot = slot
        refreshPill()
    }

    func dispose() {
        popover?.close()
        dismissal.end()
        popover = nil
        cancellable = nil
        layoutCancellable = nil
        pill.stop()
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        statusItem = nil
    }

    /// The player publishes its time twice a second whatever it is doing, so most refreshes change
    /// nothing the pill shows and end here. Only a change to what it shows touches the status item.
    private func refreshPill() {
        let options = LuskoPlayerLayoutStore.shared.options
        guard pill.update(LuskoPlayerService.shared, options: options) == .full else { return }
        statusItem?.button?.setAccessibilityLabel(pill.accessibilityLabel())
        // The item's width is the pill's own, written only when it differs: setting the same length
        // still makes the status item re-lay-out and re-snapshot.
        if let statusItem, statusItem.length != pill.length {
            statusItem.length = pill.length
            LuskoPlayerPillStats.counters.lengthWrites += 1
        }
    }

    private func togglePanel() {
        if let popover, popover.isShown {
            popover.performClose(nil)
            return
        }
        let panel = NSPopover()
        panel.behavior = .applicationDefined
        panel.delegate = self
        // The main Lusko panel's popover set-up: the panel paints its own surface across the whole
        // balloon (macOS 26), instead of sitting on the popover's frosted material.
        panel.hasFullSizeContent = PanelSurface.popoverHostsFullSizeContent
        // Dark always (solar.io, 2026-10-28), whatever the system and Lusko's own appearance setting say.
        panel.appearance = NSAppearance(named: NSAppearance.Name(LuskoPlayerAppearance.appearanceName))
        // The panel is as tall as its blocks, so hiding artwork or the playlist shortens it.
        let host = NSHostingController(rootView: LuskoPlayerPanelView(inMenuBar: true))
        host.sizingOptions = [.preferredContentSize]
        panel.contentViewController = host
        panel.show(relativeTo: pill.bounds, of: pill, preferredEdge: .minY)
        popover = panel
        dismissal.begin(panel, button: statusItem?.button)
        statusItem?.button?.highlight(true)
    }

    func popoverDidClose(_ notification: Notification) {
        dismissal.end()
        statusItem?.button?.highlight(false)
    }
}

/// A part of the pill exposed to VoiceOver: the drawn buttons are not views, so each gets a proxy.
private final class LuskoPlayerPillAccessibilityButton: NSAccessibilityElement {
    var press: (() -> Void)?
    override func accessibilityPerformPress() -> Bool {
        press?()
        return press != nil
    }
}

/// The pill's view: one view that draws everything.
///
/// No background of its own: it sits in the menu bar like the system's items, and the status button
/// draws the standard highlight behind it while the panel is open. Which parts show is
/// `LuskoPlayerLayout.pillItems(_:state:)`; their sizes and places are `LuskoPlayerPillGeometry`'s.
@MainActor
final class LuskoPlayerPillView: NSView, NSViewToolTipOwner {
    var onOpen: (() -> Void)?

    /// The status item length this pill wants.
    private(set) var length: CGFloat = LuskoPlayerPillLayout.minimumLength

    private var content: LuskoPlayerPillContent?
    private var geometry: LuskoPlayerPillGeometry?
    private var gate = LuskoPlayerPillRepaintGate()
    private var lineWidth: CGFloat = 0
    private var artworkURL: String?
    private var artworkImage: NSImage?
    private var spinnerTimer: Timer?
    private var spinnerTick = 0
    private var pressed: LuskoPlayerPillTarget?
    private var toolTipTag: NSView.ToolTipTag?
    private var toolTipSize: NSSize = .zero

    private static let titleFont = NSFont.systemFont(ofSize: 12, weight: .medium)
    private static let artistFont = NSFont.systemFont(ofSize: 11)
    private static let liveFont = NSFont.systemFont(ofSize: 9.5, weight: .bold)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { fatalError("LuskoPlayerPillView is built in code") }

    override var isFlipped: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Stops the spinner timer. Called when the item goes away.
    func stop() {
        spinnerTimer?.invalidate()
        spinnerTimer = nil
    }

    override func accessibilityPerformPress() -> Bool {
        onOpen?()
        return true
    }

    override func accessibilityLabel() -> String? { content?.spoken }

    // MARK: Refresh

    /// Takes the service's state. Returns `.full` when what the pill shows changed (so the status item
    /// must be re-fitted), `.progress` for a repainted progress line, and `.none` for a refresh that
    /// changed nothing, which touches nothing.
    func update(_ service: LuskoPlayerService, options: LuskoPlayerLayoutOptions) -> LuskoPlayerPillRepaintGate.Decision {
        LuskoPlayerPillStats.counters.refreshes += 1
        let entry = service.currentEntry
        let next = LuskoPlayerPillContent.make(
            options: options, state: service.pillState, entryTitle: entry?.title, entryArtist: entry?.artist,
            thumbnailURL: entry?.thumbnailURL, duration: entry?.duration, isPlaying: service.isPlaying,
            engineAvailable: service.engineAvailable,
            hasNext: (service.active.currentIndex ?? -1) + 1 < service.active.items.count)
        let nextGeometry = next == content ? geometry : Self.geometry(for: next)
        let fraction = (entry?.duration ?? 0) > 0 ? service.currentTime / (entry?.duration ?? 1) : 0
        let line = nextGeometry?.progressLineWidth(fraction: fraction) ?? 0
        let decision = gate.evaluate(content: next, line: line, now: ProcessInfo.processInfo.systemUptime)
        switch decision {
        case .none:
            break
        case .progress:
            lineWidth = line
            LuskoPlayerPillStats.counters.progressInvalidations += 1
            setNeedsDisplay(progressStrip())
        case .full:
            content = next
            geometry = nextGeometry
            lineWidth = line
            length = nextGeometry?.length ?? length
            if next.artworkURL != artworkURL {
                artworkURL = next.artworkURL
                artworkImage = nil
                if let url = next.artworkURL { loadArtwork(url) }
            }
            rebuildAccessibility()
            updateSpinnerTimer()
            LuskoPlayerPillStats.counters.fullInvalidations += 1
            setNeedsDisplay(bounds)
        }
        return decision
    }

    private static func geometry(for content: LuskoPlayerPillContent) -> LuskoPlayerPillGeometry {
        let measure = LuskoPlayerPillMeasure(
            title: textWidth(content.title, font: titleFont), artist: textWidth(content.artist, font: artistFont),
            live: textWidth("LIVE", font: liveFont))
        return .make(content, measure: measure)
    }

    private static func textWidth(_ text: String, font: NSFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    private func loadArtwork(_ urlString: String) {
        Task { [weak self] in
            let image = await LuskoPlayerArtwork.image(for: urlString)
            guard let self, self.artworkURL == urlString, let image else { return }
            self.artworkImage = image
            LuskoPlayerPillStats.counters.artworkInvalidations += 1
            if let frame = self.geometry?.frame(of: .artwork) { self.setNeedsDisplay(self.inView(frame)) }
        }
    }

    /// The spinner is a hand-drawn frame from a slow timer that exists only while the pill is loading.
    private func updateSpinnerTimer() {
        guard content?.showsSpinner == true else { stop(); return }
        guard spinnerTimer == nil else { return }
        let timer = Timer(timeInterval: LuskoPlayerPillSpinner.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let frame = self.geometry?.frame(of: .spinner) else { return }
                self.spinnerTick = LuskoPlayerPillSpinner.next(self.spinnerTick)
                LuskoPlayerPillStats.counters.spinnerInvalidations += 1
                self.setNeedsDisplay(self.inView(frame))
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        spinnerTimer = timer
    }

    // MARK: Geometry in the view

    /// The pill's box is `LuskoPlayerPillLayout.height` tall and centred in the button.
    private var originY: CGFloat { ((bounds.height - LuskoPlayerPillLayout.height) / 2).rounded() }

    private func inView(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: 0, dy: originY).insetBy(dx: -1, dy: -1) }

    private func progressStrip() -> NSRect {
        let inset = LuskoPlayerPillLayout.leadingInset
        return NSRect(x: inset, y: originY, width: max(0, length - inset * 2), height: LuskoPlayerPillLayout.progressHeight)
    }

    // MARK: Drawing

    /// Colours resolve at draw time and the repaint gate sees no content change on a Light/Dark or menu-bar tint switch, so
    /// repaint once here (one pass per appearance change, not a loop).
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        LuskoPlayerPillStats.counters.drawPasses += 1
        guard let content, let geometry else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let move = NSAffineTransform()
        move.translateX(by: 0, yBy: originY)
        move.concat()

        let label = Self.resolved(.labelColor)
        let tint: NSColor = switch content.tint {
        case .none: label
        case .red: Self.resolved(.systemRed)
        case .orange: Self.resolved(.systemOrange)
        }
        for part in geometry.parts {
            let frame = part.frame
            switch part.item {
            case .artwork: drawArtwork(in: frame, label: label)
            case .glyph:
                Self.drawSymbol(LuskoPlayerPillLayout.stateSymbol(content.state), points: LuskoPlayerPillLayout.stateGlyphPoints,
                                color: tint, in: frame)
            case .icon:
                Self.drawSymbol(LuskoPlayerPillLayout.iconSymbol(content.state), points: LuskoPlayerPillLayout.iconGlyphPoints,
                                color: tint, in: frame)
            case .spinner: drawSpinner(in: frame, color: label)
            case .title: Self.drawText(content.title, font: Self.titleFont, color: label.withAlphaComponent(content.titleAlpha), in: frame)
            case .artist: Self.drawText(content.artist, font: Self.artistFont, color: label.withAlphaComponent(0.6), in: frame)
            case .live: Self.drawText("LIVE", font: Self.liveFont, color: label.withAlphaComponent(0.75), in: frame)
            case .play:
                Self.drawSymbol(content.playSymbol, points: LuskoPlayerPillLayout.glyphPoints,
                                color: label.withAlphaComponent(content.playEnabled ? 1 : 0.35), in: frame)
            case .next:
                Self.drawSymbol("forward.end.fill", points: LuskoPlayerPillLayout.glyphPoints,
                                color: label.withAlphaComponent(content.nextEnabled ? 1 : 0.35), in: frame)
            case .chevron:
                Self.drawSymbol("chevron.down", points: LuskoPlayerPillLayout.chevronPoints, weight: .semibold,
                                color: label.withAlphaComponent(0.6), in: frame)
            }
        }
        if content.showsProgress, lineWidth > 0 {
            Self.resolved(LuskoTheme.accentNS).setFill()
            let line = NSRect(x: LuskoPlayerPillLayout.leadingInset, y: 0, width: lineWidth, height: LuskoPlayerPillLayout.progressHeight)
            NSBezierPath(roundedRect: line, xRadius: line.height / 2, yRadius: line.height / 2).fill()
        }
    }

    /// A dynamic colour as the current drawing appearance sees it, so the menu bar's own tinting applies.
    private static func resolved(_ color: NSColor) -> NSColor {
        NSColor(cgColor: color.cgColor) ?? color
    }

    private func drawArtwork(in frame: CGRect, label: NSColor) {
        let tile = NSBezierPath(roundedRect: frame, xRadius: LuskoPlayerPillLayout.artworkRadius,
                                yRadius: LuskoPlayerPillLayout.artworkRadius)
        // Artwork that has not arrived yet leaves a faint tile, not a hole that makes the pill jump.
        label.withAlphaComponent(0.08).setFill()
        tile.fill()
        if let image = artworkImage {
            NSGraphicsContext.saveGraphicsState()
            tile.addClip()
            let size = image.size
            let scale = min(frame.width / max(size.width, 1), frame.height / max(size.height, 1))
            let fit = CGSize(width: size.width * scale, height: size.height * scale)
            image.draw(in: CGRect(x: frame.midX - fit.width / 2, y: frame.midY - fit.height / 2, width: fit.width, height: fit.height),
                       from: .zero, operation: .sourceOver, fraction: 1)
            NSGraphicsContext.restoreGraphicsState()
        } else if artworkURL == nil {
            Self.drawSymbol("music.note", points: LuskoPlayerPillLayout.stateGlyphPoints, color: label, in: frame)
        }
    }

    private func drawSpinner(in frame: CGRect, color: NSColor) {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        for spoke in 0..<LuskoPlayerPillSpinner.tickCount {
            let angle = -CGFloat(spoke) * 2 * .pi / CGFloat(LuskoPlayerPillSpinner.tickCount) + .pi / 2
            let inner = CGPoint(x: center.x + cos(angle) * 2.6, y: center.y + sin(angle) * 2.6)
            let outer = CGPoint(x: center.x + cos(angle) * 5, y: center.y + sin(angle) * 5)
            let path = NSBezierPath()
            path.move(to: inner)
            path.line(to: outer)
            path.lineWidth = 1.3
            path.lineCapStyle = .round
            color.withAlphaComponent(LuskoPlayerPillSpinner.alpha(spoke: spoke, tick: spinnerTick)).setStroke()
            path.stroke()
        }
    }

    private static func drawText(_ text: String, font: NSFont, color: NSColor, in frame: CGRect) {
        guard !text.isEmpty, frame.width > 0 else { return }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: style]
        let height = ceil(font.ascender - font.descender)
        let rect = CGRect(x: frame.minX, y: (frame.midY - height / 2).rounded(), width: frame.width, height: height)
        (text as NSString).draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attributes)
    }

    private static func drawSymbol(_ name: String, points: CGFloat, weight: NSFont.Weight = .medium,
                                   color: NSColor, in frame: CGRect) {
        let size = NSImage.SymbolConfiguration(pointSize: points, weight: weight)
        let palette = NSImage.SymbolConfiguration(paletteColors: [color])
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(size.applying(palette)) else { return }
        let side = image.size
        image.draw(in: CGRect(x: frame.midX - side.width / 2, y: frame.midY - side.height / 2, width: side.width, height: side.height),
                   from: .zero, operation: .sourceOver, fraction: 1)
    }

    // MARK: Clicks

    override func mouseDown(with event: NSEvent) {
        let target = target(for: event)
        if target == .body { onOpen?() }
        pressed = target
    }

    override func mouseUp(with event: NSEvent) {
        defer { pressed = nil }
        guard let pressed, pressed == target(for: event) else { return }
        perform(pressed)
    }

    private func target(for event: NSEvent) -> LuskoPlayerPillTarget {
        guard let content, let geometry else { return .body }
        let point = convert(event.locationInWindow, from: nil)
        return geometry.target(at: CGPoint(x: point.x, y: point.y - originY), content: content)
    }

    private func perform(_ target: LuskoPlayerPillTarget) {
        switch target {
        case .play: LuskoPlayerService.shared.togglePlay()
        case .next: LuskoPlayerService.shared.next()
        case .chevron: onOpen?()
        case .body, .disabled: break
        }
    }

    // MARK: Tool tips and accessibility

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        guard newSize != toolTipSize else { return }
        toolTipSize = newSize
        if let toolTipTag { removeToolTip(toolTipTag) }
        toolTipTag = addToolTip(bounds, owner: self, userData: nil)
    }

    nonisolated func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint,
                          userData data: UnsafeMutableRawPointer?) -> String {
        MainActor.assumeIsolated {
            guard let content, let geometry else { return "" }
            switch geometry.target(at: CGPoint(x: point.x, y: point.y - originY), content: content) {
            case .play: return content.isPlaying ? LuskoPlayerStrings.pauseAction : LuskoPlayerStrings.playAction
            case .next: return LuskoPlayerStrings.nextAction
            case .chevron: return LuskoPlayerStrings.openAction
            case .body, .disabled: return content.spoken
            }
        }
    }

    /// The drawn buttons are not views, so VoiceOver gets a proxy for each, rebuilt only when the pill changes.
    private func rebuildAccessibility() {
        guard let content, let geometry else { return }
        var children: [NSAccessibilityElement] = []
        let buttons: [(LuskoPlayerPillItem, String, Bool, () -> Void)] = [
            (.play, content.isPlaying ? LuskoPlayerStrings.pauseAction : LuskoPlayerStrings.playAction, content.playEnabled,
             { LuskoPlayerService.shared.togglePlay() }),
            (.next, LuskoPlayerStrings.nextAction, content.nextEnabled, { LuskoPlayerService.shared.next() }),
            (.chevron, LuskoPlayerStrings.openAction, true, { [weak self] in self?.onOpen?() }),
        ]
        for (item, label, enabled, action) in buttons {
            guard let frame = geometry.frame(of: item) else { continue }
            let proxy = LuskoPlayerPillAccessibilityButton()
            proxy.setAccessibilityRole(.button)
            proxy.setAccessibilityLabel(label)
            proxy.setAccessibilityEnabled(enabled)
            proxy.setAccessibilityParent(self)
            proxy.setAccessibilityFrameInParentSpace(frame.offsetBy(dx: 0, dy: originY))
            proxy.press = action
            children.append(proxy)
        }
        setAccessibilityChildren(children)
    }
}

/// Artwork for the pill and the panel. Every URL is checked against `LuskoPlayerArtworkPolicy` before
/// a request is made, every redirect target is checked again, and the body is read under a byte
/// limit so an oversized response is never decoded. Decoded images are cached under a cost limit.
enum LuskoPlayerArtwork {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.totalCostLimit = LuskoPlayerArtworkPolicy.cacheCostLimit
        cache.countLimit = LuskoPlayerArtworkPolicy.cacheCountLimit
        return cache
    }()

    private static let session = guardedSession(hosts: LuskoPlayerArtworkPolicy.allowedHostSuffixes)

    /// A session that keeps no cookies and refuses a redirect to anywhere but `hosts`. Shared with Now Playing.
    static func guardedSession(hosts: [String]) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        return URLSession(configuration: configuration, delegate: LuskoPlayerRedirectGuard(hosts: hosts), delegateQueue: nil)
    }

    static func image(for urlString: String) async -> NSImage? {
        // Checked again here, not only where metadata was parsed: this is the last gate before a request.
        guard let url = LuskoPlayerArtworkPolicy.safeURL(urlString) else { return nil }
        let key = url.absoluteString as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let body = await fetchBounded(url, session: session), let bitmap = boundedBitmap(from: body.data) else { return nil }
        let image = NSImage(cgImage: bitmap, size: NSSize(width: bitmap.width, height: bitmap.height))
        let cost = LuskoPlayerArtworkPolicy.decodedCost(width: bitmap.width, height: bitmap.height)
        cache.setObject(image, forKey: key, cost: cost)
        return image
    }

    /// Decodes only what the budget allows. The header is checked first (frame count and pixel size),
    /// so an oversized source is refused before any pixel buffer exists. Then ImageIO builds a bitmap
    /// no larger than `thumbnailMaxSide`, and that bitmap is re-checked against the budget itself.
    /// Nothing is decoded through `NSImage(data:)`, which would decode the raw container unbounded.
    private static func boundedBitmap(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              LuskoPlayerArtworkPolicy.acceptsFrameCount(CGImageSourceGetCount(source)),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let headerWidth = properties[kCGImagePropertyPixelWidth] as? Int,
              let headerHeight = properties[kCGImagePropertyPixelHeight] as? Int,
              LuskoPlayerArtworkPolicy.acceptsPixels(width: headerWidth, height: headerHeight) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceThumbnailMaxPixelSize: LuskoPlayerArtworkPolicy.thumbnailMaxSide,
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCache: false,
        ]
        guard let bitmap = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              LuskoPlayerArtworkPolicy.acceptsPixels(width: bitmap.width, height: bitmap.height) else { return nil }
        return bitmap
    }

    /// Reads at most `maxBytes`. Returns nil on a non-200 status, a declared length over the limit,
    /// a body that passes the limit, or any transport error.
    static func fetchBounded(_ url: URL, session: URLSession) async -> LuskoPlayerBoundedBody? {
        do {
            let (bytes, response) = try await session.bytes(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            let declared = http.expectedContentLength >= 0 ? http.expectedContentLength : nil
            guard LuskoPlayerArtworkPolicy.accepts(contentLength: declared) else { return nil }
            var body = LuskoPlayerBoundedBody()
            for try await byte in bytes {
                guard body.append(byte) else { return nil }
            }
            return body
        } catch {
            return nil
        }
    }
}

/// Refuses any redirect whose target is not an allowed artwork URL.
final class LuskoPlayerRedirectGuard: NSObject, URLSessionTaskDelegate {
    private let hosts: [String]

    init(hosts: [String]) { self.hosts = hosts }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        let allowed = request.url.map { LuskoPlayerArtworkPolicy.isAllowed($0, hosts: hosts) } ?? false
        completionHandler(allowed ? request : nil)
    }
}

/// The artwork view used by the panel. It replaces SwiftUI's AsyncImage, which would fetch the URL
/// with no allowlist and no size limit.
struct LuskoPlayerArtworkView: View {
    let urlString: String?
    /// The placeholder glyph while there is no picture: a stream has none, a video's arrives a moment later.
    var placeholderSymbol = "music.note"
    var placeholderSize: CGFloat = 22
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            LuskoTheme.well
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
                    .transition(.opacity)
            } else {
                Image(systemName: placeholderSymbol)
                    .font(.system(size: placeholderSize, weight: .regular))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .animation(.easeOut(duration: 0.2), value: image != nil)
        .task(id: urlString) {
            image = nil
            guard let urlString else { return }
            image = await LuskoPlayerArtwork.image(for: urlString)
        }
    }
}
