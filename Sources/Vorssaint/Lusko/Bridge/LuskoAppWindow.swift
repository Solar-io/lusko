// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One window per app item. Generalises the old Processes window controller: a
// titled, closable, resizable window in Lusko's own process with full-size
// content and a hidden title, one instance per item id, a saved frame, and an
// activation-policy hold that is retained on open and released on close,
// exactly once each (`LuskoProcessesWindowHold`, pure and tested).
//
// The window track fills in each app's `Spec` and registers it with
// `LuskoAppLaunch`. Nothing here knows any particular app.

import AppKit
import SwiftUI

/// What an app window needs to be built.
struct LuskoAppWindowSpec {
    let id: String
    let title: String
    let defaultSize: CGSize
    let minimumSize: CGSize
    /// Saved-frame name. Stable per app so size and position persist.
    let frameName: String
    /// The content. Built again on every open.
    let content: @MainActor () -> AnyView
    /// A service starts when the window opens and stops when it closes.
    var begin: (@MainActor () -> Void)? = nil
    var end: (@MainActor () -> Void)? = nil
    /// A gear button in the title bar that brings up the Lusko window at this
    /// app's page.
    var showsGear = true

    var accessibilityIdentifier: String { "app.\(id).window" }
}

/// Refuses to be smaller than the spec's minimum, however it is resized.
final class LuskoAppNSWindow: NSWindow {
    var minimumFrameSize: CGSize = .zero

    private func clamped(_ rect: NSRect) -> NSRect {
        LuskoAppWindowRules.clamped(rect, minimum: minimumFrameSize)
    }

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        super.setFrame(clamped(frameRect), display: flag)
    }

    override func setFrame(_ frameRect: NSRect, display displayFlag: Bool, animate animateFlag: Bool) {
        super.setFrame(clamped(frameRect), display: displayFlag, animate: animateFlag)
    }
}

@MainActor
final class LuskoAppWindow: NSObject, NSWindowDelegate {
    private static var controllers: [String: LuskoAppWindow] = [:]

    /// What the gear button does: Lusko's window at the item's page in the sidebar
    /// (`LuskoAppWindows.registerAll` points this at `LuskoNavDirectory.openPage`).
    static var openItemPage: (String) -> Void = { _ in
        (NSApp.delegate as? AppDelegate)?.openSettingsWindow()
    }

    /// The single controller for an id, created on first use.
    static func controller(for spec: LuskoAppWindowSpec) -> LuskoAppWindow {
        if let existing = controllers[spec.id] { return existing }
        let made = LuskoAppWindow(spec: spec)
        controllers[spec.id] = made
        return made
    }

    static func existing(_ id: String) -> LuskoAppWindow? { controllers[id] }

    let spec: LuskoAppWindowSpec
    private var window: NSWindow?
    private var lifecycle: LuskoAppWindowLifecycle

    private init(spec: LuskoAppWindowSpec) {
        self.spec = spec
        // LUSKO: IA track B. The service hooks pass through `LuskoAppWindowRules.serviceHooks`, so a window
        // that does not own a service (Flash) can never start or stop one.
        lifecycle = LuskoAppWindowLifecycle(id: spec.id, begin: spec.begin, end: spec.end)
    }

    var isOpen: Bool { lifecycle.isOpen }

    /// Opens the window, or brings it forward if it is open.
    func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        if lifecycle.opened() { WindowActivationPolicy.retain() }
        NSApp.activate(ignoringOtherApps: true)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    /// Off the screen without closing, for a pick that needs what is under it.
    func hide() {
        guard let window else { return }
        let behavior = window.animationBehavior
        window.animationBehavior = .none
        window.orderOut(nil)
        window.animationBehavior = behavior
    }

    func closeIfOpen() {
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        if lifecycle.closed() { WindowActivationPolicy.release() }
        // Built again on the next open. The frame is autosaved.
        window = nil
    }

    @objc private func gearPressed() {
        Self.openItemPage(spec.id)
    }

    private func makeWindow() -> NSWindow {
        let window = LuskoAppNSWindow(contentRect: NSRect(origin: .zero, size: spec.defaultSize),
                                      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                      backing: .buffered, defer: false)
        window.minimumFrameSize = spec.minimumSize
        window.title = spec.title
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.delegate = self
        window.setAccessibilityIdentifier(spec.accessibilityIdentifier)
        // Every app window sits on Lusko's ground and takes its accent and text colours, the hosted
        // upstream pages (Cleaner, Homebrew, ...) included.
        window.backgroundColor = LuskoTheme.windowNS
        let host = NSHostingController(rootView: AnyView(spec.content()
            .scrollContentBackground(.hidden)
            .background(LuskoTheme.window)
            .luskoChrome()))
        host.sizingOptions = []
        window.contentViewController = host
        window.minSize = spec.minimumSize
        if spec.showsGear { addGear(to: window) }
        if !window.setFrameUsingName(spec.frameName) {
            window.setFrame(NSRect(origin: .zero, size: spec.defaultSize), display: false)
            window.center()
        }
        window.setFrameAutosaveName(spec.frameName)
        if let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
            window.setFrame(LuskoAppWindowFit.fitted(window.frame, into: visible), display: false)
        }
        return window
    }

    private func addGear(to window: NSWindow) {
        let button = NSButton(image: NSImage(systemSymbolName: "gearshape", accessibilityDescription: "Settings") ?? NSImage(),
                              target: self, action: #selector(gearPressed))
        button.isBordered = false
        button.contentTintColor = LuskoTheme.mutedNS
        button.toolTip = "Settings"
        button.setAccessibilityIdentifier("\(spec.accessibilityIdentifier).gear")
        let accessory = NSTitlebarAccessoryViewController()
        accessory.layoutAttribute = .trailing
        accessory.view = button
        window.addTitlebarAccessoryViewController(accessory)
    }
}

/// Keeps a restored frame on a screen that still exists.
enum LuskoAppWindowFit {
    static func fitted(_ frame: NSRect, into visible: NSRect) -> NSRect {
        LuskoAppWindowRules.fitted(frame, into: visible)
    }
}
