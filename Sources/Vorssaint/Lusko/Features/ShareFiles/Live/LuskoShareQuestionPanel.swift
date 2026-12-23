// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The window for the question in `LuskoShareQuestion`: one card, where macOS puts its own questions, on the screen the
// pointer is on. It takes the keyboard, so Esc and Tab work, without bringing Lusko's other windows forward. APP-ONLY.

import AppKit
import SwiftUI

@MainActor
final class LuskoShareQuestionPanel {
    private final class Card: NSPanel {
        var escaped: () -> Void = {}
        override var canBecomeKey: Bool { true }
        override func cancelOperation(_ sender: Any?) { escaped() }
    }

    /// Its own type, so the card and its half second of not taking clicks are one view.
    private struct Hosted: View {
        let question: LuskoShareQuestion
        let answer: (Bool) -> Void
        @State private var isArmed = false

        var body: some View {
            LuskoShareQuestionView(question: question, isArmed: isArmed, answer: answer)
                .task {
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    isArmed = true
                }
        }
    }

    private var card: Card?
    private var host: NSHostingController<Hosted>?

    /// The same question again only redraws it; the card never holds another one while it is open.
    func show(_ question: LuskoShareQuestion?, answer: @escaping (Int, Bool) -> Void) {
        guard let question else {
            card?.orderOut(nil)
            card = nil
            host = nil
            return
        }
        let view = Hosted(question: question) { answer(question.id, $0) }
        if let host {
            host.rootView = view
            card?.orderFrontRegardless()
            return
        }
        let host = NSHostingController(rootView: view)
        host.sizingOptions = [.preferredContentSize]
        let card = Card(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        card.isOpaque = false
        card.backgroundColor = .clear
        card.hasShadow = true
        card.level = .modalPanel
        card.isReleasedWhenClosed = false
        card.hidesOnDeactivate = false
        card.isMovableByWindowBackground = true
        card.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        card.contentViewController = host
        card.escaped = { answer(question.id, false) }
        let size = host.view.fittingSize
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1024, height: 768)
        card.setFrame(NSRect(x: visible.midX - size.width / 2, y: visible.maxY - visible.height * 0.22 - size.height,
                             width: size.width, height: size.height), display: true)
        self.host = host
        self.card = card
        card.orderFrontRegardless()
        card.makeKey()
        NSAccessibility.post(element: card, notification: .windowCreated)
    }
}
