// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R4 and R5 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.2, S12). What the borderless panel is drawn on, in one view with two cases. APP-ONLY.
//
//   * `frosted`: `NSVisualEffectView` (`fullScreenUI`, behind-window, dark) under `LuskoClipPalette.panelFill` at `panelFillAlpha`. Of the materials read back in
//     a VM, `fullScreenUI` keeps a desktop's colour best and also darkens a white desktop the most, which is why the fill can stay thin enough to read as frost.
//     Nothing opaque goes on top of it: rows, columns and cards draw no ground of their own.
//   * `solid`: the same view without the blur, under `panelSolidFill`. It is also what Reduce Transparency gets, whichever case was asked for.
//
// The panel is dark in both system appearances (S12), so the view pins `.darkAqua` and the text tokens that resolve inside it are the dark ones.
// The 26 pt corners are drawn here: the panel is borderless and not opaque, so there is no system frame under them. So is the panel's edge, above the content.

import AppKit

final class LuskoClipBackdropView: NSView {
    static let cornerRadius: CGFloat = 26
    static let material: NSVisualEffectView.Material = .fullScreenUI

    private let effect = NSVisualEffectView()
    private let fill = NSView()
    private let edge = LuskoClipPanelEdge()
    /// The panel's 26, or the preview card's 16 (R8).
    private let radius: CGFloat
    private(set) var kind: LuskoClipBackdropKind = .solid
    private var frostedWanted: Bool
    private var observer: NSObjectProtocol?

    init(frostedWanted: Bool = true, radius: CGFloat = LuskoClipBackdropView.cornerRadius) {
        self.frostedWanted = frostedWanted
        self.radius = radius
        super.init(frame: .zero)
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.masksToBounds = true

        effect.material = Self.material
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.autoresizingMask = [.width, .height]
        effect.maskImage = Self.cornerMask(radius)
        addSubview(effect)

        fill.wantsLayer = true
        fill.autoresizingMask = [.width, .height]
        fill.layer?.cornerRadius = radius
        fill.layer?.masksToBounds = true
        addSubview(fill)

        edge.wantsLayer = true
        edge.autoresizingMask = [.width, .height]
        edge.layer?.cornerRadius = radius
        edge.layer?.borderWidth = 1
        edge.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        addSubview(edge)

        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    deinit { if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) } }

    /// A content view goes above the fill and under the edge.
    func embed(_ content: NSView) {
        content.frame = bounds
        content.autoresizingMask = [.width, .height]
        content.wantsLayer = true
        content.layer?.cornerRadius = radius
        content.layer?.masksToBounds = true
        addSubview(content, positioned: .below, relativeTo: edge)
    }

    func ask(frosted: Bool) {
        frostedWanted = frosted
        refresh()
    }

    /// Re-reads Reduce Transparency and draws the case it gives.
    func refresh() {
        kind = LuskoClipBackdropKind.resolve(frostedWanted: frostedWanted, reduceTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
        effect.isHidden = kind == .solid
        let colour = kind == .frosted ? LuskoClipPalette.panelFill.color.withAlphaComponent(LuskoClipPalette.panelFillAlpha) : LuskoClipPalette.panelSolidFill.color
        fill.layer?.backgroundColor = colour.cgColor
        window?.invalidateShadow()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refresh()
    }

    override func layout() {
        super.layout()
        window?.invalidateShadow()
    }

    /// A stretchable rounded mask: the blur is cut to the same corners as the fill.
    private static func cornerMask(_ radius: CGFloat) -> NSImage {
        let side = radius * 2 + 2
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

/// The hairline around the panel. It only draws, so a click on the panel's rim reaches what is under it.
private final class LuskoClipPanelEdge: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
