// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// The production open and idle-hide rules run with a hand-fired timer.
enum ShelfAutoHideContract {
    final class Panel {
        var isVisible = false
        var alphaValue = 1.0
        func orderFrontRegardless() { isVisible = true }
    }

    final class Timer {
        static var pending: Timer?
        var tolerance: TimeInterval = 0
        private var valid = true
        private let block: (Timer) -> Void
        init(_ block: @escaping (Timer) -> Void) { self.block = block }
        static func scheduledTimer(withTimeInterval: TimeInterval, repeats: Bool,
                                   block: @escaping (Timer) -> Void) -> Timer {
            let timer = Timer(block)
            pending = timer
            return timer
        }
        func invalidate() { valid = false }
        static func fire() {
            guard let timer = pending else { return }
            pending = nil
            if timer.valid { timer.block(timer) }
        }
    }

    enum NSEvent { static var pressedMouseButtons = 0 }
    enum AppFeature {
        case shelf
        var isAvailable: Bool { true }
    }
    enum UserDefaults {
        static let standard = Store()
        struct Store { func bool(forKey: String) -> Bool { true } }
    }
    struct NotchService {
        static let shared = NotchService()
        func openShelf() -> Bool { false }
    }

    class ServiceState {
        var openedOnPurpose = false
        var isPinned = false
        var items: [Int] = []
        var pointerInsidePanel = false
        var dropTargeted = false
        var interactionDepth = 0
        var edgePeekMatch: Int?
        var panel: Panel?
        var autoHideTimer: Timer?
        let autoHideDelay: TimeInterval = 5
        var draggingContent = false
        var fades = 0
        func ensurePanel() -> Panel {
            let made = panel ?? Panel()
            panel = made
            return made
        }
        func isContentDragActive() -> Bool { draggingContent }
        func position(_: Panel) {}
        func cancelAutoHide() { autoHideTimer?.invalidate() }
        func updatePointerInsidePanel() {}
        func scheduleDockedSync() {}
        func fadeOutAndHide() {
            fades += 1
            panel?.isVisible = false
        }
    }
}

enum ShelfAutoHideTests {
    private typealias Context = ShelfAutoHideContract

    static func run(_ suite: TestSuite) {
        let opened = Context.Service()
        Context.Timer.pending = nil
        opened.summon()
        Context.Timer.fire()
        suite.expect(opened.fades == 0, "an empty shelf opened on purpose stays open past the idle delay")

        let shaken = Context.Service()
        Context.Timer.pending = nil
        Context.NSEvent.pressedMouseButtons = 1
        shaken.draggingContent = true
        shaken.summon(whileDragging: true)
        Context.Timer.fire()
        Context.Timer.fire()
        suite.expect(shaken.fades == 0, "an empty shelf stays while a drag is still on its way")

        Context.NSEvent.pressedMouseButtons = 0
        Context.Timer.fire()
        suite.expect(shaken.fades == 1, "a shaken shelf nothing landed on leaves once the drag is over")

        let held = Context.Service()
        Context.Timer.pending = nil
        Context.NSEvent.pressedMouseButtons = 1
        held.summon(whileDragging: true)
        Context.Timer.fire()
        suite.expect(held.fades == 1, "a held button with no content, as in moving a window, does not hold it")
        Context.NSEvent.pressedMouseButtons = 0
    }
}
