// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What shows while a meeting records: a red dot with the running time in the menu bar and a small floating pill with Stop.
// APP-ONLY. Both exist exactly as long as the recording and neither has a setting that hides it.

import AppKit
import SwiftUI

@MainActor
final class LuskoMeetingIndicator: NSObject {
    private var item: NSStatusItem?
    private var panel: NSPanel?
    private var timer: Timer?
    private var since = Date()
    private let time = TimeModel()
    var stop: () -> Void = {}

    final class TimeModel: ObservableObject { @Published var text = "0:00" }

    nonisolated static func clock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        return total >= 3_600 ? String(format: "%d:%02d:%02d", total / 3_600, total / 60 % 60, total % 60)
            : String(format: "%d:%02d", total / 60, total % 60)
    }

    func show(since: Date) {
        hide()
        self.since = since
        let words = LuskoMeetingStrings.current

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let dot = NSImage(systemSymbolName: "record.circle.fill", accessibilityDescription: words.recording)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [.white, .systemRed]))
        dot?.isTemplate = false
        item.button?.image = dot
        item.button?.imagePosition = .imageLeading
        item.button?.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        item.button?.toolTip = "\(words.title): \(words.recording)"
        let menu = NSMenu()
        let stopRow = NSMenuItem(title: words.commandStop, action: #selector(stopPressed), keyEquivalent: "")
        stopRow.target = self
        menu.addItem(stopRow)
        item.menu = menu
        self.item = item

        let host = NSHostingView(rootView: Pill(time: time, words: words) { [weak self] in self?.stop() })
        let size = host.fittingSize
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.contentView = host
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = true
        if let area = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: area.maxX - size.width - 16, y: area.maxY - size.height - 8))
        }
        panel.orderFrontRegardless()
        self.panel = panel

        tick()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func hide() {
        timer?.invalidate()
        timer = nil
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
        panel?.orderOut(nil)
        panel = nil
    }

    private func tick() {
        time.text = Self.clock(Date().timeIntervalSince(since))
        item?.button?.title = " " + time.text
    }

    @objc private func stopPressed() { stop() }

    private struct Pill: View {
        @ObservedObject var time: TimeModel
        let words: LuskoMeetingStrings
        let stop: () -> Void

        var body: some View {
            HStack(spacing: 10) {
                Circle().fill(Color.red).frame(width: 10, height: 10)
                    .accessibilityHidden(true)
                Text(time.text)
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .accessibilityLabel("\(words.recording) \(time.text)")
                Button(action: stop) {
                    Label(words.stop, systemImage: "stop.fill").frame(minWidth: 62, minHeight: 24)
                }
                .controlSize(.large)
                .help(words.commandStop)
                .accessibilityIdentifier("meetingNotes.pill.stop")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.regularMaterial, in: Capsule())
            .fixedSize()
        }
    }
}
