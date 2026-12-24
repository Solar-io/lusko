// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The desktop cover. APP-ONLY. One borderless window per display, just above the desktop icons and below every app
// window, showing that display's own wallpaper. Finder is not restarted and no setting is changed, and the windows go
// with the process.

import AppKit

@MainActor
final class LuskoShareShieldCover {
    private var windows: [NSWindow] = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    func show() {
        build()
        guard observers.isEmpty else { return }
        // A display added or resized, or another Space with its own wallpaper.
        for (center, name) in [(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification),
                               (NSWorkspace.shared.notificationCenter, NSWorkspace.activeSpaceDidChangeNotification)] {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.build() }
            }))
        }
    }

    func hide() {
        for (center, observer) in observers { center.removeObserver(observer) }
        observers = []
        close(windows)
        windows = []
    }

    private func close(_ old: [NSWindow]) {
        for window in old { window.orderOut(nil) }
    }

    private func build() {
        // The new covers go up before the old ones come down, so no icon shows in between.
        let old = windows
        windows = NSScreen.screens.map(cover)
        close(old)
    }

    private func cover(_ screen: NSScreen) -> NSWindow {
        let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.hasShadow = false
        window.animationBehavior = .none
        // Clicks stop here, so a covered icon cannot be opened by accident.
        window.ignoresMouseEvents = false
        window.contentView = LuskoShareShieldWallpaperView(screen: screen)
        window.setFrame(screen.frame, display: true)
        window.orderFrontRegardless()
        return window
    }
}

/// The display's wallpaper, placed the way the desktop places it.
private final class LuskoShareShieldWallpaperView: NSView {
    private let image: NSImage?
    private let fill: NSColor
    private let scaling: NSImageScaling
    private let clips: Bool

    init(screen: NSScreen) {
        let workspace = NSWorkspace.shared
        image = workspace.desktopImageURL(for: screen).flatMap(NSImage.init(contentsOf:))
        let options = workspace.desktopImageOptions(for: screen) ?? [:]
        fill = options[.fillColor] as? NSColor ?? .black
        scaling = (options[.imageScaling] as? NSNumber).flatMap { NSImageScaling(rawValue: $0.uintValue) }
            ?? .scaleProportionallyUpOrDown
        // macOS leaves the options out for its default, "Fill Screen".
        clips = (options[.allowClipping] as? NSNumber)?.boolValue ?? true
        super.init(frame: NSRect(origin: .zero, size: screen.frame.size))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func draw(_ dirtyRect: NSRect) {
        fill.setFill()
        bounds.fill()
        guard let image, image.size.width > 0, image.size.height > 0 else { return }
        var size = image.size
        switch scaling {
        case .scaleAxesIndependently:
            size = bounds.size
        case .scaleNone:
            break
        default:
            let widthRatio = bounds.width / size.width
            let heightRatio = bounds.height / size.height
            let ratio = clips ? max(widthRatio, heightRatio) : min(widthRatio, heightRatio)
            size = NSSize(width: size.width * ratio, height: size.height * ratio)
        }
        image.draw(in: NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                              width: size.width, height: size.height))
    }
}
