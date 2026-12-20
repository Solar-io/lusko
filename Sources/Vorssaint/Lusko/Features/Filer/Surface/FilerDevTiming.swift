// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// DEV-ONLY: the proof kit's stopwatch for the Inbox (docs/lusko/WPN-FILER-REBUILD.md Slice 4, acceptance 5). APP-ONLY. It runs only in a developer build
// launched with `MIXER_FILER_DEV_TIMING=<absolute path>` (`FilerDevTimingPath`); otherwise nothing here starts, and a release build cannot start it.
//
// WHAT IT MEASURES. A run-loop observer on the main thread records every "step": from the moment the main run loop wakes to the moment it is about to
// sleep, so one step holds the event, SwiftUI's update, layout and the Core Animation commit that follows them. Nothing else can draw a frame while a
// step runs, so the longest step is the longest the window was frozen. Steps of 8 ms or more are written as JSON lines (`{"t":…,"ms":…}`), with named
// marks in between (a mode button pressed by a real click, a command below), and the kit reads them from the running app.
//
// COMMANDS. The kit drops a line in `<path>.cmd` and a timer reads it, because some of the worst cases cannot be reached by clicks in a useful time:
//   expand            Show more, one press at a time, until every row of every open section is drawn (All files: all 5,000).
//   wheel <seconds> <points>   wheel events down the list, 60 a second, that many points each. Each is a real `NSEvent` handed to the scroll view's own
//                     `scrollWheel(with:)`, because the VM's VNC server has no wheel: a button 4 or 5 arrives as a click.
//   sweep <seconds>   drag the list's position from top to bottom and back, as a scroller drag does, 60 steps a second.
//   jump              to a quarter, half, three quarters, the end and the top of the list, a second apart, as clicks in the scroller do.
//   top               back to the top of the list.
//   frame             write the window's frame on screen.
//   size W H          resize the window, for the small-window layouts.
//   stall MS          hold the main thread that long: the check that this stopwatch can read a freeze at all.
//   ax                write every accessibility element of the window to `<path>.ax`: role, label, value, identifier, one JSON object a line.
//   focus             write what has keyboard focus.

import AppKit
import SwiftUI

@MainActor
final class FilerDevTiming {
    private static var shared: FilerDevTiming?

    private let path: String
    private var handle: FileHandle?
    private var observer: CFRunLoopObserver?
    private var wokeAt: CFAbsoluteTime = 0
    private var command: Timer?
    private var sweepTimer: Timer?
    private var lines: [String] = []
    private var flushTimer: Timer?
    private weak var window: NSWindow?

    /// Starts the probe if this launch asked for it. Called once, when the window opens.
    static func startIfAsked(window: NSWindow) {
        guard shared == nil, let path = FilerDevTimingPath.path(environment: ProcessInfo.processInfo.environment, isDeveloperBuild: AppInfo.isDeveloperBuild) else {
            shared?.window = window
            return
        }
        let probe = FilerDevTiming(path: path)
        probe.window = window
        shared = probe
        probe.start()
    }

    /// A named moment in the log. Does nothing unless the probe is running.
    static func mark(_ name: String) { shared?.write("{\"t\":\(CFAbsoluteTimeGetCurrent()),\"mark\":\"\(name)\"}") }

    private init(path: String) { self.path = path }

    private func start() {
        FileManager.default.createFile(atPath: path, contents: nil)
        handle = FileHandle(forWritingAtPath: path)
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue, true, Int(Int32.max)) { [weak self] _, activity in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = CFAbsoluteTimeGetCurrent()
                if activity == .afterWaiting {
                    self.wokeAt = now
                } else if self.wokeAt > 0 {
                    let ms = (now - self.wokeAt) * 1_000
                    if ms >= 8 { self.write("{\"t\":\(self.wokeAt),\"ms\":\(ms)}") }
                    self.wokeAt = 0
                }
            }
        }
        if let observer { CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes) }
        self.observer = observer
        write("{\"t\":\(CFAbsoluteTimeGetCurrent()),\"mark\":\"start\"}")
        command = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in MainActor.assumeIsolated { FilerDevTiming.shared?.readCommand() } }
        flushTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in MainActor.assumeIsolated { FilerDevTiming.shared?.flush() } }
        if let command { RunLoop.main.add(command, forMode: .common) }
        if let flushTimer { RunLoop.main.add(flushTimer, forMode: .common) }
    }

    private func write(_ line: String) { lines.append(line) }

    private func flush() {
        guard !lines.isEmpty, let data = (lines.joined(separator: "\n") + "\n").data(using: .utf8) else { return }
        lines = []
        try? handle?.write(contentsOf: data)
    }

    private func readCommand() {
        let file = path + ".cmd"
        guard let text = try? String(contentsOfFile: file, encoding: .utf8), !text.isEmpty else { return }
        try? FileManager.default.removeItem(atPath: file)
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ").map(String.init)
        switch words.first {
        case "expand": expand()
        case "sweep": sweep(seconds: Double(words.dropFirst().first ?? "") ?? 20)
        case "wheel":
            if words.count == 3, let seconds = Double(words[1]), let points = Int32(words[2]) { wheel(seconds: seconds, points: points) }
        case "jump": jump()
        case "stall":
            FilerDevTiming.mark("stall-start")
            Thread.sleep(forTimeInterval: (Double(words.dropFirst().first ?? "") ?? 900) / 1_000)
        case "top": scrollView()?.contentView.scroll(to: .zero)
        case "frame": writeFrame()
        case "ax": writeAccessibility()
        case "focus": FilerDevTiming.mark("focus:\(window?.firstResponder.map { String(describing: type(of: $0)) } ?? "none")")
        case "size":
            if words.count == 3, let width = Double(words[1]), let height = Double(words[2]), let window {
                window.setContentSize(NSSize(width: width, height: height))
                FilerWindowFit.fitToVisibleScreen(window)
            }
        default: break
        }
    }

    /// Walks the tree a screen reader walks, through the same accessibility API it uses, off the main thread so the app can answer. One JSON object a line.
    private func writeAccessibility() {
        let file = path + ".ax"
        let pid = ProcessInfo.processInfo.processIdentifier
        DispatchQueue.global(qos: .userInitiated).async {
            var out: [String] = []
            var failed = AXError.success
            func text(_ element: AXUIElement, _ key: String) -> String {
                var value: CFTypeRef?
                let result = AXUIElementCopyAttributeValue(element, key as CFString, &value)
                if result == .apiDisabled { failed = result }
                return result == .success ? (value as? String) ?? "" : ""
            }
            func walk(_ element: AXUIElement, depth: Int) {
                guard depth < 60, out.count < 20_000 else { return }
                let line = ["role": text(element, "AXRole"), "subrole": text(element, "AXSubrole"), "label": text(element, "AXDescription"), "title": text(element, "AXTitle"), "value": text(element, "AXValue"), "id": text(element, "AXIdentifier"), "help": text(element, "AXHelp")]
                if let data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]) { out.append(String(decoding: data, as: UTF8.self)) }
                var children: CFTypeRef?
                guard AXUIElementCopyAttributeValue(element, "AXChildren" as CFString, &children) == .success, let list = children as? [AXUIElement] else { return }
                for child in list { walk(child, depth: depth + 1) }
            }
            walk(AXUIElementCreateApplication(pid), depth: 0)
            try? out.joined(separator: "\n").write(toFile: file, atomically: true, encoding: .utf8)
            let done = "ax:\(out.count):\(failed.rawValue)"
            DispatchQueue.main.async { MainActor.assumeIsolated { FilerDevTiming.mark(done) } }
        }
    }

    private func writeFrame() {
        guard let window, let screen = window.screen else { return }
        write("{\"t\":\(CFAbsoluteTimeGetCurrent()),\"mark\":\"frame\",\"x\":\(window.frame.minX),\"y\":\(screen.frame.maxY - window.frame.maxY),\"w\":\(window.frame.width),\"h\":\(window.frame.height),\"scale\":\(window.backingScaleFactor)}")
    }

    /// One press every 60 ms, so a step in the log is one press and not a burst no person could make.
    private func expand() {
        FilerDevTiming.mark("expand-start")
        var presses = 0
        sweepTimer?.invalidate()
        sweepTimer = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { timer in
            MainActor.assumeIsolated {
                guard let inbox = FilerService.shared.inbox, let section = inbox.sections.first(where: { $0.moreLabel != nil }), presses < 2_000 else {
                    timer.invalidate()
                    FilerDevTiming.mark("expand-end:\(presses):\((FilerService.shared.inbox?.sections ?? []).map(\.visible.count).reduce(0, +))")
                    return
                }
                inbox.showMore(section.id)
                presses += 1
            }
        }
        if let sweepTimer { RunLoop.main.add(sweepTimer, forMode: .common) }
    }

    private func wheel(seconds: Double, points: Int32) {
        guard let scroll = scrollView() else { FilerDevTiming.mark("wheel-noscroll"); return }
        sweepTimer?.invalidate()
        let started = CFAbsoluteTimeGetCurrent()
        var sent = 0
        FilerDevTiming.mark("wheel-start")
        sweepTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { timer in
            MainActor.assumeIsolated {
                if CFAbsoluteTimeGetCurrent() - started >= seconds {
                    timer.invalidate()
                    FilerDevTiming.mark("wheel-end:\(sent):\(Int(scroll.contentView.bounds.minY))")
                    return
                }
                guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -points, wheel2: 0, wheel3: 0) else { return }
                event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                if let wrapped = NSEvent(cgEvent: event) {
                    scroll.scrollWheel(with: wrapped)
                    sent += 1
                }
            }
        }
        if let sweepTimer { RunLoop.main.add(sweepTimer, forMode: .common) }
    }

    private func jump() {
        guard let scroll = scrollView() else { FilerDevTiming.mark("jump-noscroll"); return }
        for (index, place) in [0.25, 0.5, 0.75, 1.0, 0.0].enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(index + 1)) {
                let room = max(0, (scroll.documentView?.frame.height ?? 0) - scroll.contentView.bounds.height)
                FilerDevTiming.mark("jump:\(place)")
                scroll.contentView.scroll(to: NSPoint(x: 0, y: room * place))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
    }

    /// The scroll view with the most to scroll: the Inbox's list (the inspector's is taller on screen).
    private func scrollView() -> NSScrollView? {
        var found: [NSScrollView] = []
        func walk(_ view: NSView) {
            if let scroll = view as? NSScrollView { found.append(scroll) }
            view.subviews.forEach(walk)
        }
        if let content = window?.contentView { walk(content) }
        return found.max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }
    }

    private func sweep(seconds: Double) {
        guard let scroll = scrollView() else { FilerDevTiming.mark("sweep-noscroll"); return }
        sweepTimer?.invalidate()
        let started = CFAbsoluteTimeGetCurrent()
        FilerDevTiming.mark("sweep-start")
        sweepTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { timer in
            MainActor.assumeIsolated {
                let progress = (CFAbsoluteTimeGetCurrent() - started) / seconds
                let document = scroll.documentView?.frame.height ?? 0
                let room = max(0, document - scroll.contentView.bounds.height)
                let there = progress < 0.5 ? progress * 2 : 2 - progress * 2
                scroll.contentView.scroll(to: NSPoint(x: 0, y: room * min(1, max(0, there))))
                scroll.reflectScrolledClipView(scroll.contentView)
                if progress >= 1 {
                    timer.invalidate()
                    FilerDevTiming.mark("sweep-end:\(Int(document))")
                }
            }
        }
        if let sweepTimer { RunLoop.main.add(sweepTimer, forMode: .common) }
    }
}
