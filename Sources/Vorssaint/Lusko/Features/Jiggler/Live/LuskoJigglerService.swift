// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Jiggler: the live half. APP-ONLY. Owns the timer, the real event posting and the idle clock; every decision is
// `LuskoJigglerEngine`'s.
//
// The timer runs only while the module is installed and at least one jiggler is switched on, and it watches the
// preferences so a switch flipped anywhere (settings page, menu panel, Command Bar) takes effect at once.

import AppKit
import Combine
import Foundation

extension LuskoJigglerFeature {
    static func sync() {
        MainActor.assumeIsolated { LuskoJigglerService.shared.sync() }
    }
}

/// Real events. Needs Accessibility to be delivered; the engine checks that before calling in.
struct LuskoJigglerLivePoster: LuskoJigglerPosting {
    func nudgeMouse() -> Bool {
        guard let original = CGEvent(source: nil)?.location,
              let bounds = Self.displayBounds(containing: original),
              let target = LuskoJigglerGeometry.target(from: original, in: bounds),
              Self.postMouseMove(to: target) else { return false }
        // Back to where it was, unless the person moved it in the meantime.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            guard let current = CGEvent(source: nil)?.location,
                  abs(current.x - target.x) <= 2, abs(current.y - target.y) <= 2 else { return }
            _ = Self.postMouseMove(to: original)
        }
        return true
    }

    func tap(_ key: LuskoJigglerKey) -> Bool {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key.code), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key.code), keyDown: false)
        else { return false }
        if let flag = key.modifierFlag {
            // A modifier is reported as a flags change, not a key press.
            down.type = .flagsChanged
            down.flags = CGEventFlags(rawValue: flag)
            up.type = .flagsChanged
            up.flags = []
        }
        down.post(tap: .cghidEventTap)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { up.post(tap: .cghidEventTap) }
        return true
    }

    private static func postMouseMove(to point: CGPoint) -> Bool {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let event = CGEvent(mouseEventSource: source, mouseType: .mouseMoved,
                                  mouseCursorPosition: point, mouseButton: .left) else { return false }
        event.post(tap: .cghidEventTap)
        return true
    }

    private static func displayBounds(containing point: CGPoint) -> CGRect? {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &displays, &count) == .success else { return nil }
        return displays.prefix(Int(count)).map { CGDisplayBounds($0) }.first { $0.contains(point) }
    }
}

@MainActor
final class LuskoJigglerService: ObservableObject {
    static let shared = LuskoJigglerService()

    /// A jiggler is on and Accessibility is missing. For the settings page, the panel and the Command Bar.
    @Published private(set) var needsAccessibility = false
    @Published private(set) var lastMouse: Date?
    @Published private(set) var lastKey: Date?

    private lazy var engine = LuskoJigglerEngine(
        settings: { LuskoJigglerSettings.read() },
        poster: LuskoJigglerLivePoster(),
        idleSeconds: {
            // ~0 is "any event type": seconds since the last input of any kind, ours included.
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        },
        accessibilityGranted: { AXIsProcessTrusted() })
    private var timer: Timer?
    private var observer: NSObjectProtocol?

    var isRunning: Bool { timer != nil }

    /// Idempotent: runs the timer exactly while the module is installed and a jiggler is on.
    func sync() {
        if observer == nil {
            observer = NotificationCenter.default.addObserver(
                forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.sync() }
            }
        }
        let wanted = AppFeature.jiggler.isAvailable && LuskoJigglerSettings.read().anyEnabled
        if wanted, timer == nil {
            let timer = Timer(timeInterval: LuskoJigglerEngine.tickSeconds, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            timer.tolerance = 1
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
            tick()
        } else if !wanted, timer != nil {
            timer?.invalidate()
            timer = nil
            engine.reset()
            needsAccessibility = false
        }
        refreshAccessibilityFlag()
    }

    private func tick() {
        engine.tick()
        lastMouse = engine.lastFired[.mouse]
        lastKey = engine.lastFired[.key]
        needsAccessibility = engine.needsAccessibility
    }

    /// The warning also has to show when the timer is not running (module installed, nothing on yet is fine, but a
    /// switch just flipped on with no permission must say so before the first tick).
    private func refreshAccessibilityFlag() {
        let wanted = AppFeature.jiggler.isAvailable && LuskoJigglerSettings.read().anyEnabled
        let missing = wanted && !AXIsProcessTrusted()
        if needsAccessibility != missing { needsAccessibility = missing }
    }
}
