// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The Strike window (docs/lusko/WPW-WRITER.md §8): Strike as an app, Today's record of fixes. Its settings are not here; they are on
// Strike's page in Lusko's window (`LuskoWriterSettingsPage`), and the gear and the side column's links go there. A titled, closable,
// miniaturizable, resizable window in Lusko's own process, opened from the dropdown and the page header's Open. APP-ONLY. It adds no bundle, no process and no status
// item: while it is up, `WindowActivationPolicy` makes Lusko a regular app, so Dock and Cmd-Tab show Lusko and `installMainMenu`'s menu bar
// gives it Cmd-W, Cmd-M and the Edit menu, and the window lists itself in the Window menu.
//
// The window goes away when Strike is uninstalled or disabled from the hub (`syncAvailability`, called from the service's `sync()`), and
// stays when the person turns the master switch off, so they can turn it back on from the same place. The rules are pure and tested in
// `LuskoWriterWindowRules` and `LuskoWriterWindowHold`; this class only acts on them.

import AppKit
import SwiftUI

@MainActor
final class LuskoWriterWindowController: NSObject, NSWindowDelegate {
    static let shared = LuskoWriterWindowController()

    private var window: NSWindow?
    private var hold = LuskoWriterWindowHold()
    private var subtitleObservation: NSKeyValueObservation?

    var isOpen: Bool { hold.holding }

    func show() {
        guard LuskoWriterWindowRules.mayOpen(installed: LuskoWriterService.shared.isInstalled) else { return }
        let window = self.window ?? makeWindow()
        self.window = window
        if hold.windowOpened() { WindowActivationPolicy.retain() }
        NSApp.activate(ignoringOtherApps: true)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        pinWindowsMenuTitle()
    }

    /// Closes the window when the feature is gone. Closing it runs `windowWillClose`, which is what releases the activation hold.
    func syncAvailability(installed: Bool) {
        guard LuskoWriterWindowRules.mustClose(installed: installed, isOpen: hold.holding) else { return }
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        if hold.windowClosed() { WindowActivationPolicy.release() }
        // Built again on the next open: the pages' one-second timers should not tick behind a closed window. The frame is autosaved.
        subtitleObservation = nil
        window = nil
    }

    private func makeWindow() -> NSWindow {
        let size = LuskoWriterWindowRules.defaultSize
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = LuskoWriterStrings.title
        // Strike's own title bar (`LuskoWriterTitleBar`) sits in the transparent one, beside the traffic lights; the title stays for the
        // Window menu and VoiceOver.
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.delegate = self
        let host = NSHostingController(rootView: LuskoWriterRootView())
        // A hosting CONTROLLER, as in the Organizer, so the split view's toolbar and title reach the window. `.minSize` only: the root view's
        // minimum is the window's, and no page's content resizes it (the same reason Settings leaves the other options off).
        host.sizingOptions = [.minSize]
        window.contentViewController = host
        // An empty unified toolbar, only for its height: the title bar becomes as tall as Strike's own (`LuskoWriterTitleBarMetrics`) and
        // AppKit centres the traffic lights in it.
        let toolbar = NSToolbar(identifier: "strike.titlebar")
        toolbar.allowsUserCustomization = false
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .none
        window.backgroundColor = LuskoTheme.windowNS
        window.setContentSize(size)
        // Restores the saved frame when there is one; otherwise the default above, centred. Either way it is fitted to the visible screen.
        if !window.setFrameUsingName(LuskoWriterWindowRules.frameName) { window.center() }
        window.setFrameAutosaveName(LuskoWriterWindowRules.frameName)
        FilerWindowFit.fitToVisibleScreen(window)
        // The toolbar shows the page as the window's subtitle, and AppKit copies a subtitle into the Window menu ("Strike (Apps)").
        subtitleObservation = window.observe(\.subtitle) { [weak self] _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.pinWindowsMenuTitle() } }
        }
        return window
    }

    /// The Window menu says "Strike", whichever page is showing.
    private func pinWindowsMenuTitle() {
        guard let window else { return }
        NSApp.changeWindowsItem(window, title: LuskoWriterStrings.title, filename: false)
    }
}

extension LuskoWriterFeature {
    /// Brings the Strike window forward. Safe from any panel or page, and does nothing while Strike is not installed. Its settings are
    /// `openSettings(page:)`.
    @MainActor
    static func openWindow() { LuskoWriterWindowController.shared.show() }
}

// MARK: - the window's contents

/// Today's record of fixes beside how Strike acts in each app. The gear and every link in the side column bring up Strike's page in
/// Lusko's window, at the section that changes it.
struct LuskoWriterRootView: View {
    @ObservedObject private var service = LuskoWriterService.shared
    @AppStorage(LuskoWriterDefaults.enabledKey) private var enabled = true
    /// What the title bar says. Read once a second as well as on the service's changes: Accessibility can be granted with nothing else changing.
    @State private var status: LuskoWriterPanelModel?

    var body: some View {
        let model = status ?? service.panelModel()
        VStack(spacing: 0) {
            LuskoWriterTitleBar(model: model,
                                enabled: Binding(get: { enabled }, set: { enabled = $0; service.sync() }),
                                togglePause: togglePause,
                                openSettings: { LuskoWriterFeature.openSettings() })
            // The hairline is also what keeps the page out of the title bar: a scroll view or a background that touches the title bar's
            // safe area runs up into it, drawing over the switch and the gear and taking their clicks.
            Rectangle().fill(LuskoTheme.hairline).frame(height: 1)
            LuskoWriterTodayPage(model: model, togglePause: togglePause, openPage: { LuskoWriterFeature.openSettings(page: $0) })
                .clipped()
        }
        .frame(minWidth: LuskoWriterWindowRules.rootMinimumSize.width,
               minHeight: LuskoWriterWindowRules.rootMinimumSize.height + LuskoWriterTitleBarMetrics.height)
        .background(LuskoTheme.window)
        .foregroundStyle(LuskoTheme.ink)
        .ignoresSafeArea()
        .luskoChrome()
        .task {
            while !Task.isCancelled {
                refreshStatus()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        // Published before the change lands, so read it on the next turn.
        .onReceive(service.objectWillChange.receive(on: RunLoop.main)) { _ in refreshStatus() }
    }

    private func refreshStatus() {
        let next = service.panelModel()
        if next != status { status = next }
    }

    private func togglePause() {
        if service.paused { service.resume() } else { service.pause(minutes: 60) }
    }
}
