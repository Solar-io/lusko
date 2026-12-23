// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Share Files in the menu bar: what the icon shows, files dropped on it, the popover a click opens, and the note under
// the icon when something happens while the popover is closed. APP-ONLY. The icon belongs to Lusko's menu bar tools,
// which make it, place it and remove it; this draws in it.

import AppKit
import Combine
import SwiftUI

@MainActor
final class LuskoShareMenuBar: NSObject, NSPopoverDelegate {
    static let shared = LuskoShareMenuBar()

    private let service = LuskoShareService.shared
    private weak var statusItem: NSStatusItem?
    private var drawn: (icon: LuskoShareIcon, spoken: String)?
    private var isDropping = false
    private var popover: NSPopover?
    private let dismissal = LuskoPopoverDismissal()
    /// The click that closes the popover also lands on the icon; it must not open it again.
    private var closedAt = Date.distantPast
    private let note = LuskoShareNotePanel()
    private var knownUploads: Set<String> = []
    private var knownNotice: Int?
    private var sinks: [AnyCancellable] = []

    var isOpen: Bool { popover?.isShown == true }

    // MARK: Installed or not

    func sync() {
        guard service.isInstalled else {
            sinks = []
            close()
            note.hide()
            return
        }
        guard sinks.isEmpty else { return }
        // objectWillChange fires before the write, so the redraw waits one turn.
        service.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.changed() }.store(in: &sinks)
        L10n.shared.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.draw() }.store(in: &sinks)
    }

    /// The menu bar tools made or refreshed the icon.
    func adopt(_ item: NSStatusItem) {
        let isNew = item !== statusItem
        statusItem = item
        if isNew, let button = item.button {
            let target = LuskoShareDropView(frame: button.bounds)
            target.autoresizingMask = [.width, .height]
            target.hovering = { [weak self] over in
                self?.isDropping = over
                self?.draw()
            }
            target.dropped = { urls in LuskoShareFlow.start(urls) }
            button.addSubview(target)
        }
        draw(always: isNew)
    }

    // MARK: The icon

    private func changed() {
        draw()
        tellWhileClosed()
    }

    private func draw(always: Bool = false) {
        guard let button = statusItem?.button else { return }
        let icon = LuskoShareIcon.make(uploads: service.uploads,
                                       notice: service.noticeWasSeen && service.notice?.tone == .problem ? nil : service.notice?.tone,
                                       isDropping: isDropping)
        let words = LuskoShareStrings.current
        let spoken: String
        switch icon {
        case .idle: spoken = words.iconIdle
        case .dropping: spoken = words.dropNow
        case .uploading(let step): spoken = words.iconUploading(step.map { $0 * 100 / LuskoShareIcon.steps })
        case .copied: spoken = words.linkCopied
        case .problem: spoken = words.iconProblem
        }
        button.highlight(isOpen || icon == .dropping)
        // The same picture again would redraw the menu bar on every display for nothing.
        if !always, let drawn, drawn.icon == icon, drawn.spoken == spoken { return }
        drawn = (icon, spoken)
        button.image = LuskoShareIconImage.image(icon)
        button.toolTip = spoken
        button.setAccessibilityLabel(spoken)
    }

    // MARK: The popover

    func toggle() {
        if isOpen {
            close()
        } else if Date().timeIntervalSince(closedAt) > 0.25 {
            open()
        }
    }

    /// Opens under the icon, or the settings page when there is no icon to open under.
    func open() {
        guard !isOpen else { return }
        service.refresh()
        guard let button = statusItem?.button, button.window != nil else {
            LuskoShareFlow.openSettings()
            return
        }
        note.hide()
        let popover = NSPopover()
        popover.behavior = .applicationDefined
        popover.delegate = self
        popover.hasFullSizeContent = PanelSurface.popoverHostsFullSizeContent
        let host = NSHostingController(rootView: LuskoSharePopover(close: { [weak self] in self?.close() }))
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        // Key, so Esc closes it and Tab reaches its buttons, without bringing Lusko's windows forward.
        host.view.window?.makeKey()
        host.view.window?.startWithoutFocus()
        self.popover = popover
        dismissal.begin(popover, button: button, keepsOpenForDrags: true)
        service.markNoticeSeen()
        draw()
    }

    func close() { popover?.performClose(nil) }

    func popoverDidClose(_ notification: Notification) {
        dismissal.end()
        closedAt = Date()
        popover = nil
        draw()
    }

    // MARK: The note under the icon

    /// A share started in Finder or the Shelf, or finished after the popover closed, still says so.
    private func tellWhileClosed() {
        let words = LuskoShareStrings.current
        let started = service.uploads.filter { !knownUploads.contains($0.id) }
        knownUploads = Set(service.uploads.map(\.id))
        let notice = service.notice.flatMap { $0.id == knownNotice ? nil : $0 }
        if let notice { knownNotice = notice.id }
        guard !isOpen else { return }
        if let notice {
            let share = service.shares.first { $0.id == notice.shareID }
            let content: LuskoShareNoteContent
            switch notice.tone {
            case .copied:
                content = .init(tone: .copied, title: notice.text,
                                detail: share.map { "\($0.name) · \(words.timeLeft($0.expires, now: Date()))" })
            case .done: content = .init(tone: .done, title: notice.text, detail: share?.name)
            case .problem: content = .init(tone: .problem, title: notice.text, detail: nil)
            }
            note.show(content, under: statusItem?.button, for: notice.tone == .copied ? 3 : notice.tone == .done ? 6 : 8)
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
                .announcement: notice.text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        } else if let upload = started.last {
            note.show(.init(tone: .uploading, title: words.uploading(upload.name), detail: words.uploadingTo(upload.accountLabel)),
                      under: statusItem?.button, for: 4)
        }
    }
}

/// Takes files over the icon. Clicks go through it to the icon.
final class LuskoShareDropView: NSView {
    var hovering: (Bool) -> Void = { _ in }
    var dropped: ([URL]) -> Void = { _ in }

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    static func files(_ pasteboard: NSPasteboard) -> [URL] {
        pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !Self.files(sender.draggingPasteboard).isEmpty else { return [] }
        hovering(true)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { hovering(false) }
    override func draggingEnded(_ sender: NSDraggingInfo) { hovering(false) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = Self.files(sender.draggingPasteboard)
        hovering(false)
        guard !urls.isEmpty else { return false }
        // The drag is over for the app it came from before anything is asked or shown.
        DispatchQueue.main.async { [dropped] in dropped(urls) }
        return true
    }
}
