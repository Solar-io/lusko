// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R8 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.8, G44). The preview card's window, and what keeps it on the model's target. APP-ONLY.
//
//   * A BORDERLESS CHILD PANEL THAT IS NEVER KEY. The search field keeps the keys and paste keeps its target, because this window can take neither. It moves with the panel and leaves
//     with it. A card held open by ⌥ lets the mouse through, so the rows under it can still be reached; one opened with Space takes the mouse and scrolls.
//   * IT OPENS ON THE ANSWER, NOT ON THE QUESTION. Between two items the last one stays until the next arrives, because an empty card between them would flash.
//   * A CLOSED CARD HOLDS NOTHING. The hosted view goes back to empty on the way out, so a large text does not outlive its card.
//   * WHILE ⌥ HOLDS A CARD OPEN THE FLAGS ARE ALSO READ HERE. A pinned panel may not be key, its `flagsChanged` then go to the app in front, and whether a global monitor sees them depends on
//     permissions this app may not have. Reading `NSEvent.modifierFlags` needs none, so a card can never be left behind.

import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

final class LuskoClipPreviewPanel: NSPanel {
    let backdrop = LuskoClipBackdropView(frostedWanted: true, radius: LuskoClipPreviewMetrics.radius)

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isMovableByWindowBackground = false
        animationBehavior = .none
        appearance = NSAppearance(named: .darkAqua)
        contentView = backdrop
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class LuskoClipPreviewPresenter {
    let model: LuskoClipBrowserModel
    private let state: LuskoClipWindowState
    private weak var actions: LuskoClipWindowActions?
    /// The panel the card hangs from.
    weak var parent: NSWindow?

    private var panel: LuskoClipPreviewPanel?
    private var host: NSHostingController<LuskoClipPreviewRoot>?
    private var watches: [AnyCancellable] = []
    private var refreshQueued = false
    private var picture: (path: String, image: NSImage?)?
    private var pictureTask: Task<Void, Never>?
    /// A file's picture has a moment to arrive before the card opens without it, so most cards open once.
    private var waitingForPicture = false
    private var flagsTimer: Timer?

    private static let pictureWait: TimeInterval = 0.09
    private static let flagsInterval: TimeInterval = 0.1

    init(model: LuskoClipBrowserModel, state: LuskoClipWindowState, actions: LuskoClipWindowActions) {
        self.model = model
        self.state = state
        self.actions = actions
        let queue: (Any) -> Void = { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.queueRefresh() } }
        }
        watches = [model.$previewTarget.dropFirst().sink(receiveValue: queue), model.$preview.dropFirst().sink(receiveValue: queue), model.$richPreview.dropFirst().sink(receiveValue: queue)]
    }

    var isOpen: Bool { panel?.isVisible == true }

    private func queueRefresh() {
        guard !refreshQueued else { return }
        refreshQueued = true
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.refresh() } }
    }

    private func refresh() {
        refreshQueued = false
        guard let target = model.previewTarget, let parent else { return close() }
        guard let item = model.preview, item.row.id == target.id else { return }
        let pager = model.pager(for: target.column)
        let gone = pager.missing.contains(item.row.id)
        wantPicture(for: item, gone: gone)
        if waitingForPicture { return }
        present(item, target: target, parent: parent, pager: pager, gone: gone)
    }

    // MARK: A file's picture

    private func wantPicture(for item: LuskoClipItem, gone: Bool) {
        guard item.row.kind == .files, item.filePaths.count == 1, !gone else {
            dropPicture()
            return
        }
        let path = item.filePaths[0]
        guard picture?.path != path else { return }
        dropPicture()
        picture = (path, LuskoClipThumb.cachedPicture(path))
        guard picture?.image == nil else { return }
        waitingForPicture = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.pictureWait) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.picture?.path == path, self.waitingForPicture else { return }
                self.waitingForPicture = false
                self.queueRefresh()
            }
        }
        pictureTask = Task { [weak self] in
            let image = await LuskoClipThumb.loadPicture(path)
            guard !Task.isCancelled, let self, self.picture?.path == path else { return }
            self.picture = (path, image)
            self.waitingForPicture = false
            self.queueRefresh()
        }
    }

    private func dropPicture() {
        pictureTask?.cancel()
        pictureTask = nil
        picture = nil
        waitingForPicture = false
    }

    // MARK: On screen

    private func present(_ item: LuskoClipItem, target: LuskoClipPreviewTarget, parent: NSWindow, pager: LuskoClipColumnPager, gone: Bool) {
        let panel = ensurePanel()
        guard let host else { return }
        let image = picture?.image
        var plan = Self.plan(item, rich: model.richPreview, picture: image)
        let entry = pager.entries.first { $0.row.id == item.row.id }
        func card() -> LuskoClipPreviewRoot {
            LuskoClipPreviewRoot(card: LuskoClipPreviewCard(item: item, rich: model.richPreview, picture: image, imageURL: item.row.imageName.flatMap { actions?.thumbnailURL(forImage: $0) },
                                                            title: entry?.title ?? item.row.pinLabel, gone: gone, collections: pager.collectionMarks[item.row.id] ?? [],
                                                            proposal: pager.proposalMarks[item.row.id]?.name, tokens: ClipboardHistorySearch.searchTokens(for: model.query),
                                                            aiOffered: state.aiOffered, interactive: target.trigger == .keyboard, width: plan.width, contentHeight: plan.height,
                                                            setNever: { [weak self] in self?.model.setAINever(item.row.id, $0) }))
        }
        host.rootView = card()
        var size = host.sizeThatFits(in: CGSize(width: plan.width, height: .greatestFiniteMagnitude))
        // Whatever the details took comes off the content, which can scroll.
        if size.height > LuskoClipPreviewMetrics.maximumHeight {
            plan.height -= size.height - LuskoClipPreviewMetrics.maximumHeight
            host.rootView = card()
            size.height = LuskoClipPreviewMetrics.maximumHeight
        }
        let row = state.rowLinks[target.column.rawValue]?.frame(target.id) ?? parent.frame
        let screen = (parent.screen ?? NSScreen.main)?.visibleFrame ?? parent.frame
        panel.setFrame(LuskoClipPreviewPlacement.frame(size: CGSize(width: plan.width, height: ceil(size.height)), row: row, screen: screen), display: true)
        panel.ignoresMouseEvents = target.trigger == .hover
        if panel.parent == nil {
            panel.alphaValue = 0
            parent.addChildWindow(panel, ordered: .above)
            NSAnimationContext.runAnimationGroup { $0.duration = LuskoClipMotion.panelOpens; panel.animator().alphaValue = 1 }
        }
        panel.invalidateShadow()
        watchFlags(target.trigger == .hover)
    }

    private func ensurePanel() -> LuskoClipPreviewPanel {
        if let panel { return panel }
        let made = LuskoClipPreviewPanel()
        let controller = NSHostingController(rootView: LuskoClipPreviewRoot(card: nil))
        controller.sizingOptions = []
        made.backdrop.embed(controller.view)
        panel = made
        host = controller
        return made
    }

    /// How wide the card is and how tall its content is, before the details are added.
    private static func plan(_ item: LuskoClipItem, rich: LuskoClipRichPreview?, picture: NSImage?) -> (width: CGFloat, height: CGFloat) {
        typealias Metrics = LuskoClipPreviewMetrics
        func pictured(_ width: Double, _ height: Double) -> (width: CGFloat, height: CGFloat) {
            let size = Metrics.picture(width: width, height: height)
            return (Metrics.cardWidth(contentWidth: size.width), size.height)
        }
        if let picture {
            // QuickLook gives a sound with no artwork a large plain note, and a sound's picture is only ever a reminder of which one it is.
            if item.filePaths.first.map({ LuskoClipFileKind.of(path: $0) == .audio }) == true { return (Metrics.minimumWidth, Metrics.soundPictureHeight) }
            return pictured(Double(picture.size.width) * 2, Double(picture.size.height) * 2)
        }
        switch item.row.kind {
        case .image:
            return pictured(Double(item.row.imageWidth ?? 0), Double(item.row.imageHeight ?? 0))
        case .files:
            return (Metrics.textWidth, CGFloat(min(item.filePaths.count, 8)) * 42 - 8)
        case .text:
            let body = item.body ?? item.row.preview
            let room = Metrics.textWidth - 2 * Metrics.inset
            if item.row.column == "color" {
                return (Metrics.minimumWidth, Metrics.swatchHeight + 12 + words(body, size: 13, weight: .medium, width: Metrics.minimumWidth - 2 * Metrics.inset))
            }
            if item.row.column == "link" {
                let cleaning = LuskoClipDefaults.cleanLinks()
                let rules = LuskoClipLinkPaste.currentRules()
                let link = LuskoClipRowFormat.link(item.row, address: LuskoClipLinkPaste.shown(row: item.row, enabled: cleaning, rules: rules))
                var height = words(link.host, size: 17, weight: .medium, width: room) + 6 + words(link.path.isEmpty ? (item.row.cleanURL ?? "") : link.path, size: 13, width: room)
                let sent = cleaning ? LuskoClipLinkPaste.text(body, rules: rules) : body
                if sent.trimmingCharacters(in: .whitespacesAndNewlines).contains("\n") { height += 12 + words(sent, size: 12, width: room) }
                return (Metrics.textWidth, height)
            }
            let code = item.row.column == "code"
            let width = Metrics.cardWidth(textCharacters: body.utf16.count, code: code)
            // The room the words have: the text view's own margin and the padding of a line fragment, either side.
            let words = width - 2 * Metrics.inset
            let content: LuskoClipTextPane.Content = if case .formatted(let text)? = rich { .formatted(LuskoClipRichLegibility.adapted(text, dark: true)) } else { .plain(body, code: code) }
            return (width, min(LuskoClipTextPane.height(of: content, width: words, dark: true), Metrics.maximumHeight))
        }
    }

    /// How tall a few words of the card's own are at this width.
    private static func words(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular, width: CGFloat) -> CGFloat {
        let room = NSSize(width: width, height: .greatestFiniteMagnitude)
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: weight)]
        return ceil((text as NSString).boundingRect(with: room, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes).height) + 2
    }

    private func watchFlags(_ watching: Bool) {
        guard watching != (flagsTimer != nil) else { return }
        flagsTimer?.invalidate()
        flagsTimer = nil
        guard watching else { return }
        let timer = Timer(timeInterval: Self.flagsInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.optionChanged(held: LuskoClipHover.optionAlone(NSEvent.modifierFlags)) }
        }
        flagsTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func close() {
        watchFlags(false)
        dropPicture()
        guard let panel else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        host?.rootView = LuskoClipPreviewRoot(card: nil)
    }

    /// Page Up and Page Down, while a card opened with Space is up: the other keys stay with the list.
    func scroll(_ press: LuskoClipKeyPress) -> Bool {
        let page: CGFloat
        switch Int(press.keyCode) {
        case kVK_PageDown: page = 1
        case kVK_PageUp: page = -1
        default: return false
        }
        guard isOpen, model.previewTarget?.trigger == .keyboard, press.modifiers.intersection([.command, .option, .control, .shift]).isEmpty,
              let view = host?.view, let scroller = Self.firstScroller(in: view), let document = scroller.documentView else { return false }
        let clip = scroller.contentView
        let furthest = max(0, document.frame.height - clip.bounds.height)
        clip.setBoundsOrigin(NSPoint(x: clip.bounds.minX, y: min(furthest, max(0, clip.bounds.minY + page * (clip.bounds.height - 24)))))
        scroller.reflectScrolledClipView(clip)
        return true
    }

    private static func firstScroller(in view: NSView) -> NSScrollView? {
        (view as? NSScrollView) ?? view.subviews.lazy.compactMap { firstScroller(in: $0) }.first
    }
}
