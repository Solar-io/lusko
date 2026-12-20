// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-C. A real `NSWindow` per web app (ARCH §8.2).
//
// This is the portal's REACHABLE SURFACE today. WP-D owns the menu panel
// section and the status items, and both are deliberately scheduled after this
// package — so if the portal had no window of its own it would be correct code
// nothing could reach, which is the failure this project has shipped three
// times. A window needs no upstream edit: it is `NSWindow`, from our own file.
//
// What is honest about it (ARCH §8.1): ONE process cannot give each of its
// windows its own Dock icon. The window belongs to Lusko and shares Lusko's
// tile. Upstream already solves the rest — `WindowActivationPolicy`
// (`Services/QuickTools/WindowActivationPolicy.swift`) promotes the app from
// `.accessory` to `.regular` while a user-facing window is open and demotes it
// after the last one closes, reference-counted. We call it rather than
// re-implementing it.
//
// LUSKO: app windows (docs/design/apps, "Web apps"). In the app the window is Lusko's thin frame around the page: a title bar and a rail
// of web app tiles (`Surface/LuskoWebFrameView.swift`). A rail click puts another web app in the same window, so the table below is
// keyed by what each window SHOWS, and a web app is never in two windows. The test build links without the frame and gets the
// installed-app bar it had before.

import AppKit
import SwiftUI

@MainActor
final class LuskoWebWindowController: NSWindowController, NSWindowDelegate {
    /// What the window shows. A rail click changes it (`show(_:)`).
    let state: LuskoWebWindowState
    var session: LuskoWebSession { state.session }

    /// macOS remembers a frame per autosave name, so each web app reopens where
    /// its own window was — not where the last one happened to be.
    static func frameAutosaveName(_ recordID: String) -> String {
        "mixer.web.\(recordID)"
    }

    init(session: LuskoWebSession) {
        self.state = LuskoWebWindowState(session: session)
        let frame = LuskoWebWindowController.frameProvider

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false)
        window.title = session.windowTitle
        window.representedURL = session.representedURL
        window.minSize = NSSize(width: 360, height: 300)
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        if let frame {
            frame.applyFrameChrome(to: window)
        } else {
            LuskoWebWindowController.applyInstalledAppChrome(to: window)
        }
        window.setFrameAutosaveName(
            LuskoWebWindowController.frameAutosaveName(session.record.id))

        super.init(window: window)

        window.delegate = self
        if let frame {
            window.contentView = frame.frameView(for: self)
        } else {
            window.contentView = NSHostingView(
                rootView: LuskoWebPanelView(session: session, isDetached: true))
        }
        WindowActivationPolicy.retain()
    }

    /// Lusko's frame, when this build has it: the app does, the test build does not.
    static var frameProvider: (any LuskoWebFrameProviding.Type)? {
        (LuskoWebPortalFeature.self as Any.Type) as? any LuskoWebFrameProviding.Type
    }

    /// A rail click (`LuskoWebWindowSwitch`): bring forward the web app's own window if it has one, otherwise show it here in place of
    /// the one showing now, which then cools down as if its window had closed.
    func show(_ next: LuskoWebSession) {
        let previous = session
        switch LuskoWebWindowSwitch.plan(showing: previous.record.id, target: next.record.id,
                                         openRecordIDs: Set(LuskoWebWindows.openRecordIDs)) {
        case .stay:
            return
        case .focusItsWindow:
            LuskoWebWindows.open(next)
        case .showHere:
            LuskoWebWindows.rekey(self, from: previous.record.id, to: next.record.id)
            state.session = next
            window?.title = next.windowTitle
            window?.representedURL = next.representedURL
            previous.windowDidDisappear()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// The installed-app look (`LuskoWebChrome.swift`): no visible title bar
    /// of our own. The SwiftUI bar is drawn IN the title bar, under the
    /// traffic lights, in the site's colour. The title stays set (hidden) so
    /// the Window menu, Mission Control and VoiceOver still name the window.
    ///
    /// The empty compact toolbar is only there for its height: it makes the
    /// title bar 40 pt rather than 32 (measured on macOS 26), the height an
    /// installed PWA uses, and AppKit centres the traffic lights in it. Clicks
    /// there still reach the content view (checked by hit-testing the frame
    /// view), so the bar's own buttons work.
    static func applyInstalledAppChrome(to window: NSWindow) {
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
        let toolbar = NSToolbar(identifier: "mixer.web.titlebar")
        toolbar.allowsUserCustomization = false
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.toolbarStyle = .unifiedCompact
    }

    func windowWillClose(_ notification: Notification) {
        // Driven from the window rather than from SwiftUI's `onDisappear`,
        // because a hosting view's disappearance on window close is not a
        // contract we should be relying on for something that decides whether a
        // WebContent process lives.
        session.windowDidDisappear()
        WindowActivationPolicy.release()
        LuskoWebWindows.forget(session.record.id)
    }
}

/// What a web app window shows, observed by its frame.
@MainActor
@Observable
final class LuskoWebWindowState {
    var session: LuskoWebSession

    init(session: LuskoWebSession) { self.session = session }
}

/// Lusko's frame for the web app window. Its conformance lives with the drawing, in `Surface/LuskoWebFrameView.swift`, because the frame
/// needs Lusko's palette and the test build does not link it; `LuskoWebWindowController.frameProvider` finds it at run time.
@MainActor
protocol LuskoWebFrameProviding {
    static func applyFrameChrome(to window: NSWindow)
    static func frameView(for controller: LuskoWebWindowController) -> NSView
}

/// One window per record, at most.
@MainActor
enum LuskoWebWindows {
    private static var controllers: [String: LuskoWebWindowController] = [:]

    static var openRecordIDs: [String] { controllers.keys.sorted() }

    static func isOpen(_ recordID: String) -> Bool { controllers[recordID] != nil }

    static func open(_ session: LuskoWebSession) {
        if let existing = controllers[session.record.id] {
            existing.window?.title = session.windowTitle
            existing.window?.representedURL = session.representedURL
            existing.showWindow(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let controller = LuskoWebWindowController(session: session)
        controllers[session.record.id] = controller
        controller.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    static func close(_ recordID: String) {
        controllers[recordID]?.close()
    }

    /// Called from `windowWillClose`, so the table never holds a window that is
    /// gone — which would make the next `open` silently do nothing.
    static func forget(_ recordID: String) {
        controllers[recordID] = nil
    }

    /// A window now shows another web app (`LuskoWebWindowController.show`): file it under that one. Refused if the window is not the
    /// one filed under `old`, or if the new web app already has a window, so the table never holds two windows for one web app.
    static func rekey(_ controller: LuskoWebWindowController, from old: String, to new: String) {
        guard controllers[old] === controller, controllers[new] == nil else { return }
        controllers[old] = nil
        controllers[new] = controller
    }

    /// Closes everything. Used when the feature is uninstalled from the hub:
    /// the row going away must take the windows with it.
    static func closeAll() {
        for controller in controllers.values { controller.close() }
        controllers = [:]
    }
}
