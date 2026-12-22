// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Ask AI's card: a small rounded panel by the pointer with three large buttons (Translate, Shorten, Explain; keys 1, 2, 3), then the
// answer with Replace and Copy. APP-ONLY.
//
// The panel does not activate Lusko, so the app the selection is in stays in front and keeps its selection. It can still take keys
// (1, 2, 3, Escape), as the Command Bar does. Clicking outside it closes it (it resigns key), and a closed card holds no text.

import AppKit
import Carbon.HIToolbox
import SwiftUI

struct LuskoAskAICardView: View {
    @ObservedObject var model: LuskoAskAICardModel
    private let words = LuskoAskAIStrings.current

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(words.cardTitle)
                    .font(.headline)
                Spacer()
                Button { model.onClose?() } label: {
                    Image(systemName: "xmark")
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(words.close)
            }
            content
            if let notice = model.notice {
                Text(notice)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(words.escHint)
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(16)
        .frame(width: 340, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.regularMaterial))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .idle:
            EmptyView()
        case .choosing:
            VStack(alignment: .leading, spacing: 10) {
                actionButton(.translate, title: words.translate, key: "1")
                actionButton(.shorten, title: words.shorten, key: "2")
                actionButton(.explain, title: words.explain, key: "3")
                Picker(words.translateLanguage, selection: Binding(get: { model.language }, set: { model.setLanguage($0) })) {
                    ForEach(LuskoAskAIPolicy.languages, id: \.code) { language in
                        Text(words.languageName(language.code)).tag(language.code)
                    }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("askAI.language")
            }
        case .working(let action):
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(words.working)
                        .font(.body)
                    Spacer()
                    Text(title(for: action)).foregroundStyle(.secondary)
                }
                Button(words.cancel) { model.onClose?() }
                    .controlSize(.large)
                    .frame(maxWidth: .infinity, minHeight: 32)
            }
        case .answer(let text, _, let offered):
            VStack(alignment: .leading, spacing: 10) {
                ScrollView {
                    Text(text)
                        .font(.body)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 220)
                // As tall as the answer, up to that limit: a scroll view gives up all its height when a note is added below it.
                .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    if offered {
                        Button(words.replace) { model.onReplace?() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                            .frame(maxWidth: .infinity, minHeight: 32)
                            .accessibilityIdentifier("askAI.replace")
                    }
                    Button(words.copy) { model.onCopy?() }
                        .controlSize(.large)
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .accessibilityIdentifier("askAI.copy")
                }
            }
        case .message(let text, let openModels):
            VStack(alignment: .leading, spacing: 10) {
                Text(text)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                if openModels {
                    Button(words.openModels) { model.onOpenModels?() }
                        .controlSize(.large)
                        .frame(maxWidth: .infinity, minHeight: 32)
                }
            }
        }
    }

    private func actionButton(_ action: LuskoAskAIAction, title: String, key: String) -> some View {
        Button { model.onChoose?(action) } label: {
            HStack {
                Text(title)
                Spacer()
                Text(key)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 36)
            .contentShape(Rectangle())
        }
        .controlSize(.large)
        .accessibilityHint(key)
    }

    private func title(for action: LuskoAskAIAction) -> String {
        switch action {
        case .translate: return words.translate
        case .shorten: return words.shorten
        case .explain: return words.explain
        }
    }
}

/// The card's window. It never becomes main and never activates Lusko, but it can be key, so its keys and its resignation reach us.
final class LuskoAskAICardPanel: NSPanel {
    var onKeyDown: ((UInt16) -> Bool)?
    var onResignKey: (() -> Void)?

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        if onKeyDown?(event.keyCode) != true { super.keyDown(with: event) }
    }

    override func resignKey() {
        super.resignKey()
        onResignKey?()
    }
}

@MainActor
final class LuskoAskAICardPresenter {
    let model = LuskoAskAICardModel()
    /// Handles a key while the card is up. Returns true when the key was used.
    var onKey: ((UInt16) -> Bool)?
    /// The card lost key status: a click outside it. Not called while the card hides itself.
    var onResignKey: (() -> Void)?

    private var panel: LuskoAskAICardPanel?
    private var hosting: NSHostingView<LuskoAskAICardView>?
    private var hiding = false

    func show() {
        let panel = self.panel ?? makePanel()
        let host = hosting ?? NSHostingView(rootView: LuskoAskAICardView(model: model))
        if hosting == nil {
            hosting = host
            panel.contentView = host
        }
        let size = host.fittingSize
        let origin = Self.origin(for: NSEvent.mouseLocation, size: size)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func hide() {
        hiding = true
        panel?.orderOut(nil)
        hiding = false
    }

    private func makePanel() -> LuskoAskAICardPanel {
        let panel = LuskoAskAICardPanel()
        panel.onKeyDown = { [weak self] code in self?.onKey?(code) ?? false }
        panel.onResignKey = { [weak self] in
            guard let self, !self.hiding else { return }
            self.onResignKey?()
        }
        // The card grows from its top edge when an answer arrives; without this, a long answer near the bottom puts its buttons off screen.
        NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: panel, queue: .main) { [weak panel] _ in
            MainActor.assumeIsolated {
                guard let panel, let visible = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
                let lowest = visible.minY + 8
                if panel.frame.minY < lowest { panel.setFrameOrigin(NSPoint(x: panel.frame.minX, y: lowest)) }
            }
        }
        self.panel = panel
        return panel
    }

    /// The card's top-left corner just under and right of the pointer, kept on the screen the pointer is on.
    static func origin(for pointer: NSPoint, size: NSSize) -> NSPoint {
        let screen = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
        let frame = screen?.visibleFrame ?? NSRect(origin: .zero, size: size)
        var x = pointer.x + 12
        var y = pointer.y - size.height - 12
        x = min(max(x, frame.minX + 8), frame.maxX - size.width - 8)
        y = min(max(y, frame.minY + 8), frame.maxY - size.height - 8)
        return NSPoint(x: x, y: y)
    }
}
