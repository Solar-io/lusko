// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The menu bar item, its card and its right-click menu. APP-ONLY. Whether there is an item is decided by
// `LuskoStatusItemPlan`, and what it shows and what a click does by `LuskoNowPlayingBar`.
//
// The item is the standard button with one picture in it, repainted only when what it shows changed: on macOS 26 every
// display keeps a copy of a status item, and each repaint is taken again for all of them.

import AppKit
import Combine
import SwiftUI

@MainActor
final class LuskoNowPlayingMenuBar {
    static let shared = LuskoNowPlayingMenuBar()

    private lazy var items = LuskoStatusItemSet<LuskoNowPlayingStatusItem>(
        make: { LuskoNowPlayingStatusItem(slot: $0) },
        update: { item, _ in item.refresh() },
        remove: { $0.dispose() })

    func reconcile() {
        items.apply(wanted: LuskoNowPlayingService.shared.isRunning
            ? LuskoStatusItemPlan.wanted().filter { $0.featureID == LuskoNowPlayingFeature.descriptor.id } : [])
    }

    func openCard() { items.handles.values.first?.openCard() }
}

@MainActor
final class LuskoNowPlayingStatusItem: NSObject, NSPopoverDelegate {
    private let service = LuskoNowPlayingService.shared
    private let statusItem: NSStatusItem
    private var bar = LuskoNowPlayingBar()
    private var drawn: (bar: LuskoNowPlayingBar, cover: LuskoNowPlayingCover?, pressed: LuskoNowPlayingBar.Target?)?
    private var popover: NSPopover?
    private let dismissal = LuskoPopoverDismissal()
    /// The click that closes a popover also lands on the item; it must not open it again.
    private var closedAt = Date.distantPast
    private var resizedAt = Date.distantPast
    private var cancellables: [AnyCancellable] = []

    init(slot: LuskoStatusItemSlot) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        statusItem.autosaveName = slot.autosaveName
        statusItem.isVisible = true
        if let button = statusItem.button {
            button.identifier = NSUserInterfaceItemIdentifier(slot.buttonIdentifier)
            button.target = self
            button.action = #selector(clicked(_:))
            // The right button on its way up: a menu opened on the way down keeps that "up" for itself, and the button
            // would wait for it and swallow the next click anywhere.
            button.sendAction(on: [.leftMouseDown, .rightMouseUp])
            button.imagePosition = .imageOnly
        }
        // objectWillChange fires before the write, so the repaint waits one run-loop turn.
        service.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in self?.refresh() }.store(in: &cancellables)
        L10n.shared.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in self?.refresh() }.store(in: &cancellables)
        refresh()
    }

    func dispose() {
        cancellables = []
        popover?.close()
        dismissal.end()
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    func refresh(pressed: LuskoNowPlayingBar.Target? = nil) {
        let words = LuskoNowPlayingStrings.current
        guard let button = statusItem.button else { return }
        // Under an open card the item keeps its width. A longer title would push it away from the card's arrow, and a card
        // that followed would pull its buttons from under the pointer.
        let held = popover?.isShown == true ? drawn?.bar.width : nil
        let next = LuskoNowPlayingBar.make(service.state, options: service.options, words: words, room: held ?? .infinity,
                                           measure: LuskoNowPlayingBarImage.measure)
        if let kept = held.map(next.held(to:)) ?? next { bar = kept }
        let spoken = words.described(service.state)
        if button.toolTip != spoken {
            button.toolTip = spoken
            button.setAccessibilityLabel(spoken)
        }
        let cover = service.options.style == .art ? service.cover : nil
        if let drawn, drawn.bar == bar, drawn.cover == cover, drawn.pressed == pressed { return }
        let resized = drawn?.bar.width != bar.width
        drawn = (bar, cover, pressed)
        button.image = LuskoNowPlayingBarImage.image(bar, cover: cover?.image, pressed: pressed)
        if resized {
            statusItem.length = bar.width
            resizedAt = Date()
        }
        describeButtons(button, words: words)
    }

    // MARK: Clicks

    @objc private func clicked(_ button: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp {
            showMenu(from: button)
            return
        }
        if let event, event.type == .leftMouseDown, event.modifierFlags.contains(.control) {
            showMenu(from: button)
            // The "up" the menu kept, handed back.
            if let up = NSEvent.mouseEvent(with: .leftMouseUp, location: event.locationInWindow, modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: event.windowNumber,
                                           context: nil, eventNumber: event.eventNumber, clickCount: 1, pressure: 0) {
                NSApp.postEvent(up, atStart: true)
            }
            return
        }
        // The picture is centred in the button, which macOS may make a little wider.
        let x = event.map { button.convert($0.locationInWindow, from: nil).x - (button.bounds.width - bar.width) / 2 }
        guard let target = x.map(bar.target(atX:)) ?? .card else { return }
        perform(target)
    }

    private func perform(_ target: LuskoNowPlayingBar.Target) {
        switch target {
        case .card: toggleCard()
        case .previous, .next, .playPause:
            refresh(pressed: target)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in self?.refresh() }
            service.send(target == .previous ? .previous : target == .next ? .next : .playPause)
        }
    }

    /// The buttons are drawn, not views, so VoiceOver gets one for each.
    private func describeButtons(_ button: NSStatusBarButton, words: LuskoNowPlayingStrings) {
        let inset = (button.bounds.width - bar.width) / 2
        let children = bar.segments.filter { $0.target != .card }.map { segment -> NSAccessibilityElement in
            let proxy = LuskoNowPlayingBarButton()
            proxy.press = { [weak self] in self?.perform(segment.target) }
            proxy.setAccessibilityRole(.button)
            proxy.setAccessibilityLabel(segment.target == .previous ? words.previous : segment.target == .next ? words.next
                : service.state.isPlaying ? words.pause : words.play)
            proxy.setAccessibilityEnabled(segment.enabled)
            proxy.setAccessibilityParent(button)
            proxy.setAccessibilityFrameInParentSpace(NSRect(x: segment.x + inset, y: 0, width: segment.width, height: button.bounds.height))
            return proxy
        }
        button.setAccessibilityChildren(children.isEmpty ? nil : children)
    }

    // MARK: The card

    private func toggleCard() {
        if let popover, popover.isShown {
            popover.performClose(nil)
        } else if Date().timeIntervalSince(closedAt) > 0.25 {
            openCard()
        }
    }

    func openCard() {
        guard popover?.isShown != true, let button = statusItem.button else { return }
        // The item keeps this width for as long as the card is open, so it is brought up to date first.
        refresh()
        // The menu bar moves a resized item a moment later, and the card's arrow stays where the item was when it opened.
        let settled = resizedAt.addingTimeInterval(0.2).timeIntervalSinceNow
        guard settled <= 0 else {
            DispatchQueue.main.asyncAfter(deadline: .now() + settled) { [weak self] in self?.openCard() }
            return
        }
        let popover = NSPopover()
        popover.behavior = .applicationDefined
        popover.delegate = self
        popover.hasFullSizeContent = PanelSurface.popoverHostsFullSizeContent
        let host = NSHostingController(rootView: LuskoNowPlayingCard(close: { [weak popover] in popover?.performClose(nil) }))
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        // Key, so Esc closes it and Tab reaches its buttons, without bringing Lusko's windows forward.
        host.view.window?.makeKey()
        host.view.window?.startWithoutFocus()
        self.popover = popover
        dismissal.begin(popover, button: button)
        button.highlight(true)
    }

    func popoverDidClose(_ notification: Notification) {
        dismissal.end()
        closedAt = Date()
        popover = nil
        statusItem.button?.highlight(false)
        refresh()
    }

    // MARK: The menu

    private func showMenu(from button: NSStatusBarButton) {
        popover?.performClose(nil)
        let words = LuskoNowPlayingStrings.current, options = service.options, state = service.state
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, on: Bool = false, enabled: Bool = true, _ action: @escaping () -> Void) {
            let item = LuskoNowPlayingMenuItem(title: title, press: action)
            item.state = on ? .on : .off
            item.isEnabled = enabled
            menu.addItem(item)
        }
        if let track = state.track {
            menu.addItem(.sectionHeader(title: [track.title, track.artist].compactMap { $0 }.joined(separator: " – ")))
        }
        if let reading = state.reading, reading.track != nil {
            add(reading.isPlaying ? words.pause : words.play, enabled: reading.controls.contains(.playPause)) { [service] in
                service.send(.playPause)
            }
            if reading.controls.contains(.next) { add(words.next) { [service] in service.send(.next) } }
            if reading.controls.contains(.previous) { add(words.previous) { [service] in service.send(.previous) } }
        } else {
            add(words.openCard) { [weak self] in self?.openCard() }
        }
        if let app = state.app { add(words.show(app)) { [service] in service.open(app) } }
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: words.menuBarStyle))
        for style in LuskoNowPlayingStyle.allCases {
            add(words.name(style), on: options.style == style) { [service] in service.update { $0.style = style } }
        }
        menu.addItem(.separator())
        add(words.miniPlayer, on: options.miniPlayer) { [service] in service.update { $0.miniPlayer.toggle() } }
        menu.addItem(.separator())
        add(words.settingsMenu) { LuskoNowPlayingPage.open() }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }
}

/// Opens the tool's one settings page.
@MainActor
enum LuskoNowPlayingPage {
    static func open() {
        if !LuskoNavRoute.openPage(forItemID: LuskoNowPlayingFeature.descriptor.id) {
            (NSApp.delegate as? AppDelegate)?.openSettingsWindow()
        }
    }
}

private final class LuskoNowPlayingBarButton: NSAccessibilityElement {
    var press: (() -> Void)?
    override func accessibilityPerformPress() -> Bool {
        press?()
        return press != nil
    }
}

/// A menu row that runs a closure.
final class LuskoNowPlayingMenuItem: NSMenuItem {
    private let press: () -> Void

    init(title: String, press: @escaping () -> Void) {
        self.press = press
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("built in code") }

    @objc private func run() { press() }
}
