// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Closes a menu bar popover the way `.transient` does: a click anywhere else, Esc, or another Space. APP-ONLY.
//
// `.transient` itself must not be used on a menu bar item. When the item moves while its popover is open (macOS adds a
// Now Playing icon of its own as soon as a song starts), macOS 26 stops sending that item clicks once the popover has
// closed, so the icon is dead until something else resets it. With `.applicationDefined` the clicks keep coming.

import AppKit

@MainActor
final class LuskoPopoverDismissal {
    private var monitors: [Any] = []
    /// Waits for the button to come up after a click in another app (`keepsOpenForDrags`).
    private var release: Any?
    private var spaceObserver: NSObjectProtocol?

    /// Call right after showing the popover. A click on `button` is left to the button's own action.
    ///
    /// `keepsOpenForDrags` is for a popover that takes files: a press in another app that turns out to be the start of
    /// a drag leaves it open to be dropped on. A plain click closes it, when the button comes up.
    func begin(_ popover: NSPopover, button: NSStatusBarButton?, keepsOpenForDrags: Bool = false) {
        end()
        let close: () -> Void = { [weak popover] in popover?.performClose(nil) }
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        let global = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self, weak button] event in
            MainActor.assumeIsolated {
                if let frame = button?.window?.frame, frame.contains(NSEvent.mouseLocation) { return }
                if keepsOpenForDrags, event.type == .leftMouseDown { self?.closeUnlessDragged(close) } else { close() }
            }
        }
        let local = NSEvent.addLocalMonitorForEvents(matching: clicks.union(.keyDown)) { [weak popover, weak button] event in
            MainActor.assumeIsolated {
                let card = popover?.contentViewController?.view.window
                if event.type == .keyDown {
                    guard event.keyCode == 53, let card, event.window === card, card.attachedSheet == nil else { return event }
                    close()
                    return nil
                }
                // Menus and the popover's own child windows belong to it.
                var window = event.window
                while let current = window, current !== card { window = current.parent }
                let isMenu = (event.window?.level.rawValue ?? 0) >= NSWindow.Level.popUpMenu.rawValue
                if window == nil, !isMenu, event.window !== button?.window { close() }
                return event
            }
        }
        monitors = [global, local].compactMap { $0 }
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { close() }
        }
    }

    private func closeUnlessDragged(_ close: @escaping () -> Void) {
        release.map(NSEvent.removeMonitor)
        // Starting a drag writes the drag pasteboard, so a count that has not moved means it was a click.
        let before = NSPasteboard(name: .drag).changeCount
        // A tap or a very quick click is already over by the time this runs, and its release would never be seen.
        guard NSEvent.pressedMouseButtons & 1 == 1 else { return close() }
        release = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.release.map(NSEvent.removeMonitor)
                self?.release = nil
                if NSPasteboard(name: .drag).changeCount == before { close() }
            }
        }
    }

    /// Call when the popover has closed.
    func end() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        release.map(NSEvent.removeMonitor)
        release = nil
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
        spaceObserver = nil
    }
}
