// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The Filer window (docs/lusko/WPN-FILER-REBUILD.md §8). A titled, closable, miniaturizable, resizable window in Lusko's own process,
// with full-size content and a hidden title, opened from the panel, Settings, the shortcut and the legacy `mixer://open/tool/aiOrganizer`
// address (all of which reach `LuskoOrganizerFeature.openWindow()`, which now lands here). APP-ONLY.
//
// While it is open `WindowActivationPolicy` makes Lusko a regular app, so Dock and Cmd-Tab show Lusko and the main menu gives the window
// Cmd-W and Cmd-M. The hold is the `LuskoWriterWindowHold` pattern: retained once, released once, however the window closed. The rules are
// pure and tested in `FilerWindowRules` / `FilerWindowHold`; this class only acts on them.

import AppKit
import Combine
import SwiftUI

/// The Filer window. Refuses to be smaller than `FilerWindowRules.minimumSize` however it is resized: by the user (`minSize`) or by
/// anything that sets its frame (`clamped`).
final class FilerWindow: NSWindow {
    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        super.setFrame(FilerWindowRules.clamped(frameRect), display: flag)
    }

    override func setFrame(_ frameRect: NSRect, display displayFlag: Bool, animate animateFlag: Bool) {
        super.setFrame(FilerWindowRules.clamped(frameRect), display: displayFlag, animate: animateFlag)
    }
}

@MainActor
final class FilerWindowController: NSObject, NSWindowDelegate {
    static let shared = FilerWindowController()

    private var window: NSWindow?
    private var hold = FilerWindowHold()
    private var snapshotWatch: AnyCancellable?

    var isOpen: Bool { hold.holding }

    func show(page: FilerPage? = nil) {
        if let page { FilerNavigation.shared.page = page }
        let window = self.window ?? makeWindow()
        self.window = window
        if hold.windowOpened() { WindowActivationPolicy.retain() }
        NSApp.activate(ignoringOtherApps: true)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        startSnapshots(of: window)
        FilerDevTiming.startIfAsked(window: window)
    }

    func windowWillClose(_ notification: Notification) {
        if hold.windowClosed() { WindowActivationPolicy.release() }
        // Built again on the next open. The frame is autosaved.
        snapshotWatch = nil
        window = nil
    }

    // MARK: developer-build snapshots (see FilerDevSnapshot)

    /// With `MIXER_FILER_DEV_SNAPSHOT_DIR` set in a developer build, writes the window's content to `<dir>/filer-<page>.png` shortly after
    /// it opens and after every page change. An in-app render, so it works while the screen is locked.
    private func startSnapshots(of window: NSWindow) {
        guard snapshotWatch == nil,
              let directory = FilerDevSnapshot.directory(environment: ProcessInfo.processInfo.environment, isDeveloperBuild: AppInfo.isDeveloperBuild)
        else { return }
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let write: (FilerPage) -> Void = { [weak window] page in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                guard let view = window?.contentView, view.bounds.width > 1,
                      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                view.cacheDisplay(in: view.bounds, to: rep)
                let url = URL(fileURLWithPath: directory).appendingPathComponent(FilerDevSnapshot.fileName(for: page))
                try? rep.representation(using: .png, properties: [:])?.write(to: url)
            }
        }
        write(FilerNavigation.shared.page)
        snapshotWatch = FilerNavigation.shared.$page.dropFirst().sink { write($0) }
    }

    private func makeWindow() -> NSWindow {
        let size = FilerWindowRules.defaultSize
        let window = FilerWindow(contentRect: NSRect(origin: .zero, size: size),
                                 styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                 backing: .buffered, defer: false)
        window.title = FilerStrings.windowTitle
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.delegate = self
        window.setAccessibilityIdentifier(FilerIdentifiers.window)
        // An empty unified toolbar, only for its height: the title bar becomes as tall as Filer's own (`FilerTitleBarMetrics.height`) and AppKit
        // centres the traffic lights in it. Clicks there still reach the content, so the search field and Settings work.
        let toolbar = NSToolbar(identifier: "filer.titlebar")
        toolbar.allowsUserCustomization = false
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .none
        window.backgroundColor = LuskoTheme.windowNS
        let host = NSHostingController(rootView: FilerRootView())
        // No sizing options: the minimum is the window's own (`minSize`), and no page's content resizes it.
        host.sizingOptions = []
        window.contentViewController = host
        window.minSize = FilerWindowRules.minimumSize
        // Restores the saved frame when there is one; otherwise exactly the default size (the FRAME, which is what a person and the
        // proof kit see), centred. Either way it is fitted to the visible screen.
        if !window.setFrameUsingName(FilerWindowRules.frameName) {
            window.setFrame(NSRect(origin: .zero, size: size), display: false)
            window.center()
        }
        window.setFrameAutosaveName(FilerWindowRules.frameName)
        FilerWindowFit.fitToVisibleScreen(window)
        return window
    }
}

enum FilerFeature {
    /// Brings the Filer window forward, on `page` when one is named. Safe from any panel, page or address.
    @MainActor
    static func openWindow(page: FilerPage? = nil) { FilerWindowController.shared.show(page: page) }

    /// Brings up Filer's settings: its page in Lusko's window, one click from the sidebar, scrolled to `anchor` when one is named. The
    /// window's gear and every "Open Filer Settings" in it come here; the window has no settings of its own.
    @MainActor
    static func openSettings(at anchor: String? = nil) {
        FilerNavigation.shared.settingsAnchor = anchor
        if !LuskoNavRoute.openPage(forItemID: LuskoRulesFeature.descriptor.id) {
            (NSApp.delegate as? AppDelegate)?.openSettingsWindow()
        }
    }
}
