// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Retouching and the background, for one picture being edited (`LuskoEditFileSession`). Letting the brush go erases what it
// covered. With Shift held, strokes are collected and erased together when it is let go. APP-ONLY.

import AppKit
import UniformTypeIdentifiers

extension LuskoEditFileSession {
    typealias ShiftWatch = (key: Any?, window: NSObjectProtocol)

    // MARK: Erase

    /// Takes the mouse for the brush, or gives it back.
    func useBrush(_ on: Bool) {
        guard on != (model.luskoBrush != nil) else { return }
        brush.clear()
        brush.isSizing = false
        model.luskoBrush = on ? brush : nil
        on ? watchShift() : stopWatchingShift()
    }

    func brushLifted() {
        if !NSEvent.modifierFlags.contains(.shift) { whenIdle {} }
    }

    /// Erases what has been painted, as one undo step. `whenIdle` calls this, so strokes still being collected are erased
    /// before anything else happens to the picture.
    func erasePainted() {
        guard !brush.strokes.isEmpty, !brush.isDown else { return }
        let mask = LuskoEditFileMask(strokes: brush.strokes)
        // Beside the picture there is nothing to erase, and nothing to undo.
        guard mask.bounds(width: model.baseImage.width, height: model.baseImage.height) != nil else { return brush.clear() }
        let cancel = LuskoEditFileCancel()
        erasing = cancel
        edit(unless: cancel, then: { [weak self] in
            guard let self, self.erasing === cancel else { return }
            self.erasing = nil
            self.brush.clear()
        }) { [words = LuskoEditFileStrings.current] _, recipe in
            guard let next = recipe.erased(mask, isCancelled: { cancel.isCancelled }), let picture = next.picture() else {
                return .unchanged(words.eraseFailed)
            }
            return .picture(picture, next)
        }
    }

    /// Stops erasing and leaves the picture as it is. False when nothing is being erased.
    @discardableResult
    func cancelErase() -> Bool {
        guard let erasing else { return false }
        erasing.cancel()
        self.erasing = nil
        brush.clear()
        return true
    }

    /// Forgets the strokes collected so far. False when there are none.
    func dropPainted() -> Bool {
        guard !brush.strokes.isEmpty else { return false }
        brush.clear()
        return true
    }

    private func watchShift() {
        let letGo: () -> Void = { [weak self] in
            guard let self, !self.brush.strokes.isEmpty, !self.brush.isDown else { return }
            self.whenIdle {}
        }
        shiftWatch = (NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
            if !event.modifierFlags.contains(.shift) { letGo() }
            return event
        }, NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { _ in letGo() })
    }

    private func stopWatchingShift() {
        shiftWatch.map(Self.stopWatching)
        shiftWatch = nil
    }

    static func stopWatching(_ watch: ShiftWatch) {
        if let key = watch.key { NSEvent.removeMonitor(key) }
        NotificationCenter.default.removeObserver(watch.window)
    }

    // MARK: Red eyes

    func fixRedEyes() {
        whenIdle { [self] in
            edit(.retouch) { [words = LuskoEditFileStrings.current] _, recipe in
                guard let next = recipe.withoutRedEyes() else { return .unchanged(words.noRedEyes) }
                return next.picture().map { .picture($0, next) } ?? .unchanged(words.editFailed)
            }
        }
    }

    // MARK: Background

    /// One of the four, each starting where it was the last time.
    func changeBackground(_ kind: LuskoEditFileBackground.Kind) {
        guard settings.background.kind != kind else { return }
        switch kind {
        case .remove: use(.removed)
        case .blur: use(.blurred(lastBlur))
        case .color: use(.color(lastColor))
        case .picture:
            if let lastBackdrop { use(.picture(lastBackdrop)) } else { chooseBackdrop() }
        }
    }

    func use(_ background: LuskoEditFileBackground) {
        if background.kind != .color { LuskoEditFileColorPicker.shared.close(for: ObjectIdentifier(self)) }
        whenIdle { [self] in
            var wanted = settings
            wanted.background = background
            choose(wanted)
        }
    }

    func use(_ color: LuskoEditFileColor) {
        lastColor = color
        use(.color(color))
    }

    /// Any colour at all, seen behind the subject while it is being picked.
    func pickColor() {
        LuskoEditFileColorPicker.shared.open(for: ObjectIdentifier(self), at: lastColor) { [weak self] color in
            guard let self, self.openTool == .background else { return }
            self.lastColor = color
            var wanted = self.settings
            wanted.background = .color(color)
            self.slide(wanted, dragging: false)
        }
    }

    func chooseBackdrop() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = LuskoEditFileStrings.current.backdropMessage
        panel.prompt = LuskoEditFileStrings.current.useBackdrop
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            DispatchQueue.global(qos: .userInitiated).async {
                let read = autoreleasepool { LuskoEditFilePicture.read(url) }
                DispatchQueue.main.async {
                    guard let self else { return }
                    switch read {
                    case .success(let picture):
                        let backdrop = LuskoEditFileBackdrop(picture.image)
                        self.lastBackdrop = backdrop
                        self.use(.picture(backdrop))
                    case .failure(.unreadable): self.say(LuskoEditFileStrings.current.unreadable(url.lastPathComponent))
                    case .failure(.tooLarge(let size)): self.say(LuskoEditFileStrings.current.tooLarge(url.lastPathComponent, size))
                    }
                }
            }
        }
    }
}

/// The system's colour window, lent to one picture at a time. It outlives every editor, because the system keeps a plain
/// pointer to whoever it tells.
final class LuskoEditFileColorPicker: NSObject {
    static let shared = LuskoEditFileColorPicker()
    private var user: ObjectIdentifier?
    private var picked: ((LuskoEditFileColor) -> Void)?

    func open(for user: ObjectIdentifier, at color: LuskoEditFileColor, picked: @escaping (LuskoEditFileColor) -> Void) {
        let panel = NSColorPanel.shared
        // Setting its colour tells whoever is listening, so nobody is yet.
        (self.user, self.picked) = (user, nil)
        panel.showsAlpha = false
        panel.isContinuous = true
        panel.color = NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1)
        panel.setTarget(self)
        panel.setAction(#selector(changed(_:)))
        self.picked = picked
        panel.orderFront(nil)
    }

    func close(for user: ObjectIdentifier) {
        guard self.user == user else { return }
        (self.user, picked) = (nil, nil)
        NSColorPanel.shared.setTarget(nil)
        NSColorPanel.shared.setAction(nil)
        NSColorPanel.shared.close()
    }

    @objc private func changed(_ panel: NSColorPanel) {
        guard let color = panel.color.usingColorSpace(.sRGB) else { return }
        picked?(LuskoEditFileColor(red: min(max(color.redComponent, 0), 1), green: min(max(color.greenComponent, 0), 1),
                                   blue: min(max(color.blueComponent, 0), 1)))
    }
}
