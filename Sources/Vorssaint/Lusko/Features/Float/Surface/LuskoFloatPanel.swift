// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F. The overlay panel a float lives in (docs/lusko/WPF-FLOAT.md §4.3).
// APP-ONLY. Same interaction model as ScreenshotPinController: drag anywhere to
// move, resize from the edges, arrows nudge, Esc closes, click-through with an
// Option-click escape hatch (owned by LuskoFloatService).

import AppKit
import Carbon.HIToolbox
import SwiftUI
import VideoToolbox

final class LuskoFloatPanel: OverlayPanel {
    private unowned let controller: LuskoFloatController
    private let root: LuskoFloatRootView

    init(controller: LuskoFloatController, model: LuskoFloatModel, frame: CGRect,
         level: LuskoFloatLevel, opacity: Double, clickThrough: Bool) {
        self.controller = controller
        self.root = LuskoFloatRootView(model: model)
        super.init(contentRect: frame,
                   styleMask: [.borderless, .nonactivatingPanel, .resizable],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        collectionBehavior = LuskoFloatPanelTraits.collectionBehavior
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        // The root view runs its own click-or-drag loop (V2 §1); the implicit
        // background drag would pre-empt it and lose the click/drag distinction.
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        minSize = CGSize(width: LuskoFloatScale.minimumEdge, height: LuskoFloatScale.minimumEdge)
        apply(level: level)
        alphaValue = CGFloat(min(1.0, max(0.1, opacity)))
        ignoresMouseEvents = clickThrough
        root.rightClickMenu = { [weak controller] in controller?.makeMenu() }
        root.onDoubleClickStrip = { [weak controller] in controller?.raiseSource() }
        root.onEngage = { [weak controller] button in controller?.engage(button: button) ?? false }
        root.onDragBegan = { [weak controller] in controller?.userDriveBegan() }
        root.onDragEnded = { [weak controller] in controller?.userDriveEnded() }
        root.onScroll = { [weak controller] event, point, size in
            controller?.forwardScroll(event, panelPoint: point, panelSize: size) ?? false
        }
        contentView = root
    }

    override var canBecomeKey: Bool { true }

    func apply(level: LuskoFloatLevel) {
        // Never above `.statusBar`: that band up to `.popUpMenu` is reserved
        // (Dynamic Island), and a float must not fight system alerts (§4.3.1).
        self.level = level == .statusBar ? .statusBar : .floating
    }

    /// Visible AND not fully covered: the frame policy's "panel visible".
    var isEffectivelyVisible: Bool {
        isVisible && occlusionState.contains(.visible)
    }

    // MARK: Picture

    private(set) var currentBuffer: CVPixelBuffer?
    private(set) var currentImage: CGImage?

    func show(pixelBuffer: CVPixelBuffer) {
        currentBuffer = pixelBuffer
        currentImage = nil
        root.setPicture(pixelBuffer: pixelBuffer)
    }

    func show(image: CGImage) {
        currentImage = image
        currentBuffer = nil
        root.setPicture(image: image)
    }

    var hasPicture: Bool { currentBuffer != nil || currentImage != nil }

    /// Drops the held picture: a float the policy now refuses shows nothing of its window.
    func clearPicture() {
        currentBuffer = nil
        currentImage = nil
        root.clearPicture()
    }

    /// The held picture as a CGImage (for Copy image). Made on demand, in
    /// memory only.
    func snapshotImage() -> CGImage? {
        if let currentImage { return currentImage }
        guard let currentBuffer else { return nil }
        var image: CGImage?
        VTCreateCGImageFromCVPixelBuffer(currentBuffer, options: nil, imageOut: &image)
        return image
    }

    /// Picture-only floats keep the source's shape. A glued float is the real
    /// window's size and the window decides its own shape, so no lock there.
    /// (`resizeIncrements` and `aspectRatio` override each other, NSWindow.h;
    /// 1 x 1 increments clear the lock.)
    func setSourceAspect(_ size: CGSize?) {
        if let size, size.width > 0, size.height > 0 {
            contentAspectRatio = size
        } else {
            resizeIncrements = CGSize(width: 1, height: 1)
        }
    }

    /// Resize keeping the top-left corner, which is where the eye is.
    func resize(toContent size: CGSize) {
        var next = frame
        let height = size.height
        next.origin.y += next.height - height
        next.size = CGSize(width: size.width, height: height)
        setFrame(next, display: true, animate: false)
    }

    // MARK: Keyboard (the panel is key only after a click)

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let step: CGFloat = flags.contains(.shift) ? 12 : 1
        switch Int(event.keyCode) {
        case kVK_Escape: controller.close()
        case kVK_ANSI_W where flags.contains(.command): controller.close()
        case kVK_ANSI_C where flags.contains(.command): controller.copyImage()
        case kVK_LeftArrow: setFrameOrigin(CGPoint(x: frame.origin.x - step, y: frame.origin.y))
        case kVK_RightArrow: setFrameOrigin(CGPoint(x: frame.origin.x + step, y: frame.origin.y))
        case kVK_UpArrow: setFrameOrigin(CGPoint(x: frame.origin.x, y: frame.origin.y + step))
        case kVK_DownArrow: setFrameOrigin(CGPoint(x: frame.origin.x, y: frame.origin.y - step))
        default: super.keyDown(with: event)
        }
    }
}

/// The panel's content: the picture layer under a SwiftUI overlay. The overlay
/// only takes clicks where it has buttons; elsewhere the root keeps them, so a
/// drag moves the float and a right click opens our menu (never the source
/// app's).
/// A float is never frontmost, so its first click arrives while the panel is
/// not key. AppKit swallows that click unless the view takes first mouse; this
/// is what made a float need two clicks to engage or to drag.
private final class LuskoFloatHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class LuskoFloatRootView: NSView {
    var rightClickMenu: () -> NSMenu? = { nil }
    var onDoubleClickStrip: () -> Void = {}
    /// A click that may hand the float to the real window. True if it did.
    var onEngage: (LuskoFloatPortalDriver.Button) -> Bool = { _ in false }
    var onDragBegan: () -> Void = {}
    var onDragEnded: () -> Void = {}
    /// An idle scroll: the event, the point in the panel (top-left origin) and
    /// the panel size. True if it was forwarded.
    var onScroll: (NSEvent, CGPoint, CGSize) -> Bool = { _, _, _ in false }

    private let model: LuskoFloatModel
    private let picture = CALayer()
    private let hosting: LuskoFloatHostingView<LuskoFloatOverlayView>
    private var tracking: NSTrackingArea?

    init(model: LuskoFloatModel) {
        self.model = model
        self.hosting = LuskoFloatHostingView(rootView: LuskoFloatOverlayView(model: model))
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = CGColor(gray: 0.5, alpha: 0.4)
        layer?.backgroundColor = CGColor(gray: 0.08, alpha: 0.92)
        picture.contentsGravity = .resizeAspect
        picture.magnificationFilter = .linear
        layer?.addSublayer(picture)
        hosting.frame = bounds
        hosting.autoresizingMask = [.width, .height]
        addSubview(hosting)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.frame = bounds
        CATransaction.commit()
    }

    func setPicture(pixelBuffer: CVPixelBuffer) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let surface = CVPixelBufferGetIOSurface(pixelBuffer)?.takeUnretainedValue() {
            // Zero-copy. The controller keeps `pixelBuffer` alive for as long as
            // it is the current picture, so the stream cannot recycle it.
            picture.contents = surface
        }
        picture.contentsScale = window?.backingScaleFactor ?? 2
        CATransaction.commit()
    }

    func clearPicture() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.contents = nil
        CATransaction.commit()
    }

    func setPicture(image: CGImage) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.contents = image
        picture.contentsScale = window?.backingScaleFactor ?? 2
        CATransaction.commit()
    }

    // MARK: Events

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        return region(at: local) == .button ? super.hitTest(point) : self
    }

    override var mouseDownCanMoveWindow: Bool { false }

    /// Overlay space (top-left origin) classification of a root-view point.
    private func overlayPoint(_ local: NSPoint) -> CGPoint {
        CGPoint(x: local.x, y: bounds.height - local.y)
    }

    private func region(at local: NSPoint) -> LuskoFloatHitRegion {
        LuskoFloatHitRegion.classify(point: overlayPoint(local), size: bounds.size,
                                     buttonRects: model.buttonFrames)
    }

    override func mouseDown(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        guard let window, region(at: local) != .resizeEdge else {
            self.window?.makeKey()
            super.mouseDown(with: event)
            return
        }
        window.makeKey()
        let inStrip = LuskoFloatHitRegion.isInStrip(point: overlayPoint(local))
        let cursorStart = NSEvent.mouseLocation
        let originStart = window.frame.origin
        var dragging = false
        // Explicit loop: the press is a click until it travels past the threshold.
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if next.type == .leftMouseUp { break }
            let now = NSEvent.mouseLocation
            if !dragging {
                dragging = LuskoFloatDrag.isDrag(cursorStart: cursorStart, cursorNow: now)
                if dragging { onDragBegan() }
            }
            guard dragging else { continue }
            window.setFrameOrigin(LuskoFloatDrag.origin(
                start: originStart, size: window.frame.size, cursorStart: cursorStart, cursorNow: now,
                visibleFrames: NSScreen.screens.map(\.visibleFrame)))
        }
        if dragging {
            onDragEnded()
        } else if !onEngage(.left), inStrip, event.clickCount == 2 {
            onDoubleClickStrip()
        }
    }

    /// A right-click on the picture is the app's right-click; on the strip, or
    /// with Option held, it is Lusko's float menu (the only way to it once the
    /// float is click-through for a click-through float).
    override func rightMouseDown(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        let point = overlayPoint(local)
        if !event.modifierFlags.contains(.option), !LuskoFloatHitRegion.isInStrip(point: point),
           region(at: local) == .dragOrClick, onEngage(.right) {
            return
        }
        super.rightMouseDown(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        if !onScroll(event, overlayPoint(local), bounds.size) { super.scrollWheel(with: event) }
    }

    override func menu(for event: NSEvent) -> NSMenu? { rightClickMenu() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { model.hovering = true }
    override func mouseExited(with event: NSEvent) { model.hovering = false }
}
