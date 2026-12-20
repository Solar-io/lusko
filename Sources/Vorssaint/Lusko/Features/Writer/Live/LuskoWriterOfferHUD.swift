// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-8 (docs/lusko/WPW-WRITER.md §5.5). APP-ONLY. The "Add to dictionary" offer: shown when the person has undone
// Strike's fix of the same word twice. Unlike the one-line HUD it has a button, so it is a small non-activating panel: a click
// on it never moves focus out of the field being typed in. It disappears by itself after a few seconds, on "Not now", and the
// moment the word is added. Only the word is held, in memory, while it is on screen.

import AppKit
import SwiftUI

@MainActor
final class LuskoWriterOfferHUD {
    /// Long enough to read and decide, short enough not to linger over someone's work.
    nonisolated static let seconds: TimeInterval = 9

    private var panel: NSPanel?
    private var hideTask: DispatchWorkItem?

    /// `add` returns whether the word was stored; the panel then confirms for a moment.
    func show(word: String, add: @escaping () -> Bool) {
        hideTask?.cancel()
        let view = OfferView(word: word, onAdd: { [weak self] in
            let ok = add()
            self?.confirm(word: word, ok: ok)
        }, onDismiss: { [weak self] in self?.hide() })
        present(NSHostingView(rootView: view))
        schedule(Self.seconds)
    }

    private func confirm(word: String, ok: Bool) {
        hideTask?.cancel()
        let text = ok ? LuskoWriterStrings.offerDone(word) : LuskoWriterStrings.dictRefusedSaving
        present(NSHostingView(rootView: ConfirmView(text: text, ok: ok)))
        schedule(1.6)
    }

    func hide() {
        hideTask?.cancel()
        hideTask = nil
        panel?.orderOut(nil)
    }

    private func schedule(_ seconds: TimeInterval) {
        let task = DispatchWorkItem { [weak self] in self?.hide() }
        hideTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: task)
    }

    private func present(_ content: NSView) {
        if panel == nil {
            let made = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 330, height: 76),
                               styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            made.isOpaque = false
            made.backgroundColor = .clear
            made.hasShadow = true
            made.level = .statusBar
            made.isReleasedWhenClosed = false
            made.hidesOnDeactivate = false
            made.becomesKeyOnlyIfNeeded = true
            made.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel = made
        }
        guard let panel else { return }
        let size = content.fittingSize
        panel.contentView = content
        panel.setContentSize(CGSize(width: max(360, size.width), height: max(56, size.height)))
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) })
            ?? NSScreen.main ?? NSScreen.screens.first {
            let frame = screen.visibleFrame
            panel.setFrameOrigin(CGPoint(x: (frame.midX - panel.frame.width / 2).rounded(), y: (frame.minY + 78).rounded()))
        }
        panel.alphaValue = 1
        panel.orderFrontRegardless()
    }

    private struct OfferView: View {
        let word: String
        let onAdd: () -> Void
        let onDismiss: () -> Void

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(LuskoWriterStrings.offerTitle(word)).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(LuskoWriterStrings.offerDetail).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    Button(LuskoWriterStrings.offerAdd, action: onAdd).buttonStyle(.bordered).controlSize(.small).keyboardShortcut(.defaultAction)
                    Button(LuskoWriterStrings.offerDismiss, action: onDismiss).buttonStyle(.bordered).controlSize(.small)
                }
            }
            .padding(14)
            .frame(width: 360, alignment: .leading)
            .modifier(StrikeCard())
        }
    }

    /// The design's card (docs/design/STRIKE_UPDATE_VISUALS.md section 2.2, the review card): white / #2C2C2E, a 1 px hairline,
    /// radius 14 continuous, 14 pt padding, 360 pt wide. The panel's own shadow sits under it.
    private struct StrikeCard: ViewModifier {
        @Environment(\.colorScheme) private var scheme

        func body(content: Content) -> some View {
            let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
            return content
                .background(shape.fill(scheme == .dark ? Color(red: 0x2C / 255, green: 0x2C / 255, blue: 0x2E / 255) : Color.white))
                .overlay(shape.strokeBorder(scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08), lineWidth: 1))
        }
    }

    private struct ConfirmView: View {
        let text: String
        let ok: Bool

        var body: some View {
            Label(text, systemImage: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(ok ? Color.primary : Color(red: 1, green: 0x9F / 255, blue: 0x0A / 255))
                .padding(14)
                .frame(width: 360, alignment: .leading)
                .modifier(StrikeCard())
        }
    }
}
