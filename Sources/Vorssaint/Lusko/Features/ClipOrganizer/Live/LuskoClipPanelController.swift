// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q4 (docs/lusko/WPQ-CLIPBOARD.md §10.1, §10.3, §3.6). The window's owner: an `OverlayPanel` that does not activate Lusko (paste
// needs the target app to stay in front), the key monitor that turns chords into `LuskoClipCommand`s, the dismiss rules, the size memory, the file
// picker sheet, and the host the model asks to paste. APP-ONLY. `Surface/LuskoClipPanelRoot.swift` draws the contents; none of this is about how it looks.
//
//   * It takes three lessons from upstream's `ensurePanel` (§10.1): `sizingOptions = []`, no movable-by-background (it swallows ⌘-click), and a
//     delegate that enforces the minimum size, because the hosting view rewrites it.
//   * Dismissal follows upstream's monitors: another app activating, or a click outside. "Keep open" (`mixer.clip.keepOpen`) suspends both, and an
//     active drag (a mouse button held) or a sheet never dismisses it, so a Finder drag can reach the window.
//   * A DROP IS READ FROM THE DRAG'S OWN BOARD, NEVER FROM THE GENERAL PASTEBOARD. `LuskoClipDragRead` reads `NSPasteboard(name: .drag)` into a snapshot
//     (marks first, failing closed), and the snapshot is a `LuskoClipDragBoard` that says it is not the general board.

import AppKit
import Carbon.HIToolbox
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class LuskoClipPanelController: NSObject, LuskoClipBrowserHost, NSWindowDelegate, LuskoClipWindowActions {
    static let keepOpenKey = LuskoClipDefaults.keepOpenKey
    // Sizes and the remembered frames are `LuskoClipPanelFrames`, where what the three-pane window left is removed.

    private weak var service: LuskoClipService?
    private(set) var model: LuskoClipBrowserModel?
    private var modelStore: LuskoClipStore?
    private var panel: LuskoClipPanel?
    /// The preview card (R8).
    private var card: LuskoClipPreviewPresenter?
    private var hosting: NSHostingController<LuskoClipWindowRoot>?
    private var keyMonitor: Any?
    private var flagsMonitor: Any?
    private var optionMonitors: [Any] = []
    private var outsideMonitor: Any?
    private var activationObserver: NSObjectProtocol?
    private var sheetActive = false
    private var releaseWork: DispatchWorkItem?
    /// The window's views were replaced by the empty root while it was closed; `show` puts the model's back.
    private var viewsDropped = false
    static let releaseDelay: TimeInterval = 30

    /// Rows being dragged inside the window right now (§10.4): a drop on a collection row files these instead of reading the drag as new items.
    var draggingRows: [String] = []
    var draggingCollection: String?
    /// The column the rows being dragged belong to: pins are placed within it.
    private(set) var draggingColumn: LuskoClipBrowserColumn?
    /// A drag has no end callback, and one let go outside any target must not be remembered, so the mouse is watched for as long as a drag lasts.
    private var dragWatch: Timer?
    /// Moves the relative times while the window is on screen (§10.2); stopped on hide, so a hidden window costs nothing.
    private var clockTimer: Timer?
    static let clockInterval: TimeInterval = 20
    let state = LuskoClipWindowState()

    init(service: LuskoClipService) {
        self.service = service
        super.init()
    }

    var isVisible: Bool { panel?.isVisible == true }
    var keepOpen: Bool { UserDefaults.standard.bool(forKey: Self.keepOpenKey) }

    // MARK: Showing

    func show() {
        guard let engine = service?.engine, let store = engine.store else { return }
        let panel = ensurePanel()
        // The app to paste into is the one in front right now, before this panel can change that.
        ClipboardHistoryService.shared.rememberPasteTarget()
        if model == nil || modelStore !== store {
            let fresh = LuskoClipBrowserModel(store: store, queue: engine.queue, host: self)
            let paths = engine.paths
            fresh.onApplied = { record in LuskoClipResultsLog.record(record, to: paths) }
            model = fresh
            modelStore = store
            hosting?.rootView = LuskoClipWindowRoot(model: fresh, review: service?.review, state: state, actions: self)
            viewsDropped = false
        } else if viewsDropped, let model {
            hosting?.rootView = LuskoClipWindowRoot(model: model, review: service?.review, state: state, actions: self)
            viewsDropped = false
        }
        releaseWork?.cancel()
        releaseWork = nil
        attachCard(to: panel)
        model?.opened()
        // D8: while the window is open, a copy the store has committed refreshes it, and only the lists it named. `hide` takes this off again, so a closed window
        // costs the sink nothing.
        service?.engine?.observeCommitted { [weak model] what in model?.storeChanged(what) }
        service?.review?.reload()
        endDrag()
        service?.refreshWindowState(state)
        let target = Self.pointerDisplay()
        panel.setFrame(LuskoClipPanelFrames.frame(display: target.id, visible: target.visible), display: true)
        installMonitors(for: panel)
        pasteBringsBack = true
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        panel.makeKey()
        NSAnimationContext.runAnimationGroup { $0.duration = LuskoClipMotion.panelOpens; panel.animator().alphaValue = 1 }
        state.openings += 1
        startClock()
    }

    private func attachCard(to panel: NSPanel) {
        guard let model else { return }
        if card?.model !== model {
            card?.close()
            card = LuskoClipPreviewPresenter(model: model, state: state, actions: self)
        }
        card?.parent = panel
    }

    private func startClock() {
        clockTimer?.invalidate()
        let timer = Timer(timeInterval: Self.clockInterval, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.model?.tick() } }
        clockTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    /// The panel's "Ready to review".
    func showReview() {
        guard let model else { return }
        service?.review?.reload()
        model.select(source: .review)
    }

    /// Settings' Clear button: the panel's own question, with the store's true count.
    func askToClearHistory() { model?.requestClear() }

    func hide() {
        pasteBringsBack = false
        clockTimer?.invalidate()
        clockTimer = nil
        saveFrame()
        state.commandHeld = false
        removeMonitors()
        card?.close()
        panel?.orderOut(nil)
        model?.cancelPendingWork()
        service?.engine?.observeCommitted(nil)
        // The rows are kept for a moment, in case it opens again at once, and let go after 30 seconds (§9.3).
        releaseWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isVisible else { return }
                self.model?.releaseRows()
                self.dropViews()
            }
        }
        releaseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.releaseDelay, execute: work)
    }

    /// A hidden window does not redraw, so a view tree that showed a large preview would keep its text storage after the model let the item go. The tree is
    /// replaced by the empty root until the next opening, which puts the model's back (§9.3).
    private func dropViews() {
        hosting?.rootView = LuskoClipWindowRoot(model: nil, review: nil, state: state, actions: self)
        viewsDropped = true
        // The panel's own thumbnails go with its rows, so a closed panel holds none (§4).
        LuskoClipThumb.empty()
    }

    private func ensurePanel() -> LuskoClipPanel {
        if let panel { return panel }
        let host = NSHostingController(rootView: LuskoClipWindowRoot(model: nil, review: nil, state: state, actions: self))
        host.sizingOptions = []
        let made = LuskoClipPanel(contentRect: .zero, minimumSize: LuskoClipPanelFrames.minimumSize)
        made.takesKeysOnHover = { [weak self] in self?.keepOpen ?? false }
        made.backdrop.embed(host.view)
        made.delegate = self
        hosting = host
        panel = made
        return made
    }

    // MARK: Size

    /// The display the panel opens on and remembers its frame for: the pointer's.
    private static func pointerDisplay() -> (id: UInt32, visible: NSRect) {
        let location = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(location) } ?? NSScreen.main
        return (screen.flatMap(displayID) ?? 0, screen?.visibleFrame ?? NSScreen.pointerVisibleFrame)
    }

    private static func displayID(_ screen: NSScreen) -> UInt32? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    private func saveFrame() {
        guard let panel else { return }
        let id = panel.screen.flatMap(Self.displayID) ?? Self.pointerDisplay().id
        LuskoClipPanelFrames.remember(panel.frame, display: id)
    }

    /// The hosting view rewrites the size it is given, so the minimum is enforced here.
    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        let minimum = LuskoClipPanelFrames.minimumSize
        return NSSize(width: max(frameSize.width, minimum.width), height: max(frameSize.height, minimum.height))
    }

    // MARK: Keys and dismissal

    private func installMonitors(for panel: NSPanel) {
        removeMonitors()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak panel] event in
            guard let self, let panel, panel.isVisible, event.window === panel else { return event }
            return MainActor.assumeIsolated { self.handle(event, in: panel) ? nil : event }
        }
        // ⌘ held shows the numbers of ⌘1 to ⌘9.
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            MainActor.assumeIsolated { self?.state.commandHeld = event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command }
            return event
        }
        // ⌥ over a row shows the card (R8). Global as well as local, because a pinned panel may not be key, and then the flags go to the app in front.
        let option: (NSEvent) -> Void = { [weak self] event in
            MainActor.assumeIsolated { self?.model?.optionChanged(held: LuskoClipHover.optionAlone(event.modifierFlags)) }
        }
        optionMonitors = [NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { option($0); return $0 } as Any,
                          NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: option) as Any]
        let mouse: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: mouse) { [weak self, weak panel] event in
            guard let panel, panel.isVisible, event.windowNumber != panel.windowNumber,
                  !panel.frame.insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation) else { return }
            MainActor.assumeIsolated { self?.dismissFromOutside() }
        }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, app.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
            MainActor.assumeIsolated { self?.dismissFromOutside() }
        }
    }

    private func removeMonitors() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let flagsMonitor { NSEvent.removeMonitor(flagsMonitor) }
        optionMonitors.forEach(NSEvent.removeMonitor)
        optionMonitors = []
        if let outsideMonitor { NSEvent.removeMonitor(outsideMonitor) }
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        keyMonitor = nil; flagsMonitor = nil; outsideMonitor = nil; activationObserver = nil
    }

    /// Another app came forward, or a click landed outside. Keep open, a held mouse button (a drag in progress) and a sheet all say no.
    private func dismissFromOutside() {
        guard !keepOpen, !sheetActive, NSEvent.pressedMouseButtons == 0, panel?.attachedSheet == nil else { return }
        hide()
    }

    /// True when the key was ours.
    private func handle(_ event: NSEvent, in panel: NSPanel) -> Bool {
        guard let model else { return false }
        var composing = false
        var isFieldEditor = true, isEditable = false
        if let text = panel.firstResponder as? NSTextView {
            composing = text.hasMarkedText()
            isFieldEditor = text.isFieldEditor
            isEditable = text.isEditable
        }
        // A composing input method always wins: Return confirms the candidate and Esc drops it.
        if composing { return false }
        let press = LuskoClipKeyPress(keyCode: event.keyCode, modifiers: event.modifierFlags, key: event.charactersIgnoringModifiers?.lowercased())
        if card?.scroll(press) == true { return true }
        if Int(press.keyCode) == kVK_Space {
            // A pointer resting over a row since the panel opened sent no event; reading it must not make it the latest input.
            let latest = model.hover.pointerIsLatest
            for link in state.rowLinks.values { link.readPointer() }
            model.hover.pointerIsLatest = latest
        }
        let context = LuskoClipKeys.Context(batchCount: model.batch.count, queryIsEmpty: model.query.isEmpty, selectionIsVisible: model.selectionIsVisible, pointerIsOverRow: model.hover.over != nil, cardIsOpen: model.previewTarget?.trigger == .keyboard,
                                            pickerOpen: model.picker != nil, formOpen: model.editor != nil || model.labelEditing != nil, gridColumns: state.gridColumns, columnCount: model.keyStops,
                                            gridEdge: state.gridColumns > 0 ? model.gridEdge(tilesPerRow: state.gridColumns, stripPerRow: state.gridStrip) : [])
        guard let command = LuskoClipKeys.command(press, context) else {
            // A Space with nothing to preview over a list would reach AppKit's "nobody wants this key" beep. The search field still types it.
            if Int(press.keyCode) == kVK_Space, press.modifiers.intersection([.command, .option, .control, .shift]).isEmpty, !(panel.firstResponder is NSTextView), model.focus == .list, !model.rows.isEmpty { return true }
            return false
        }
        // A multi-line form keeps its editing keys; everything else of the window's still works around it.
        guard LuskoClipKeys.claims(command, composing: false, isFieldEditor: isFieldEditor, isEditable: isEditable) else { return false }
        switch command {
        case .itemMenu:
            openItemMenu(model)
            return true
        case .keepPanelOpen:
            UserDefaults.standard.set(!keepOpen, forKey: Self.keepOpenKey)
            return true
        default:
            break
        }
        // "Ready to review" has no rows of the model's: its own keys come first there.
        if model.source == .review, model.focus == .list, model.picker == nil, model.editor == nil, service?.review?.perform(command) == true { return true }
        model.perform(command)
        return true
    }

    /// ⌘K (R8). The menu is about the highlighted row, so the person has to be able to see which one that is. ⌘ comes up while the menu holds the events, so the numbers go now.
    private func openItemMenu(_ model: LuskoClipBrowserModel) {
        guard model.focus == .list, model.source != .review, let id = model.current else { return }
        model.move(0)
        state.commandHeld = false
        _ = state.rowLinks[model.focusedColumn.rawValue]?.openMenu(id)
    }

    // MARK: Host

    // The model calls these on the main thread; the protocol is not actor-isolated because the model is test-linked and has no AppKit in it.

    nonisolated func paste(rows ids: [String], plain: Bool) {
        MainActor.assumeIsolated {
            guard let service else { return }
            if staysOpenAfterPaste { pasteKeepingOpen(rows: ids, plain: plain, service: service); return }
            hide()
            LuskoClipPaste.paste(rowIDs: ids, plain: plain, copyOnly: false, service: service)
        }
    }

    nonisolated func paste(text: String, row id: String) {
        MainActor.assumeIsolated {
            guard let service else { return }
            if staysOpenAfterPaste { pasteKeepingOpen(rows: [id], plain: false, text: text, service: service); return }
            hide()
            LuskoClipPaste.paste(rowIDs: [id], plain: false, copyOnly: false, text: text, service: service)
        }
    }

    nonisolated var keepsPanelOpen: Bool { MainActor.assumeIsolated { staysOpenAfterPaste } }

    /// A Space card is about the panel the keys go to. When the panel stops being key, nothing would close the card.
    func windowDidResignKey(_ notification: Notification) {
        guard let model, model.previewTarget?.trigger == .keyboard else { return }
        model.closePreviewCard()
    }

    nonisolated func copyOnly(rows ids: [String]) {
        MainActor.assumeIsolated {
            guard let service else { return }
            // A copy posts no ⌘V, so a kept panel has nothing to step aside for.
            if !staysOpenAfterPaste { hide() }
            LuskoClipPaste.paste(rowIDs: ids, plain: true, copyOnly: true, service: service)
        }
    }

    /// The panel with its pin glyph on (R7, §4.8).
    private var staysOpenAfterPaste: Bool { keepOpen && panel?.isVisible == true }

    /// How long the panel stays out of the way of one pinned paste. Upstream copies, activates the target and posts ⌘V 0.12 s after that (`pasteIntoPreviousApp`).
    /// R9 measured it in the VM with Accessibility on: the ordering OUT is what gives the target its key window back, and ⌘V landed twice in a row at every gap from
    /// 0.2 s down to none, panel key or not (6 of 6 at none, 3 of 3 at each of 0.2, 0.1, 0.03 and 0). With the system's own order-in and order-out animation off, the panel is
    /// off the screen for the gap plus about 0.03 s while the copy lands: 228 ms at 0.2, 60 ms at 0.03, and none at all when it is put back in the same turn. So the default
    /// is -1, the same turn: no blink. A positive value is a gap in seconds, -2 is the next turn; `mixer.clip.pasteGap` sets one for measuring.
    static var pasteGap: TimeInterval {
        let set = UserDefaults.standard.object(forKey: LuskoClipDefaults.pasteGapKey) as? Double
        return set ?? -1
    }

    /// R0's method A: the panel is ordered out so the target's own window is key again when ⌘V arrives, then ordered back WITHOUT becoming key. Making it key would hand the
    /// next ⌘V to the panel, and `becomesKeyOnlyIfNeeded` alone did not give key back in R0. `copyQuickEntry` clears the paste target, so it is remembered again for each paste.
    private func pasteKeepingOpen(rows ids: [String], plain: Bool, text: String? = nil, service: LuskoClipService) {
        guard let panel else { return }
        ClipboardHistoryService.shared.rememberPasteTarget()
        let before = NSPasteboard.general.changeCount
        panel.orderOut(nil)
        LuskoClipPaste.paste(rowIDs: ids, plain: plain, copyOnly: false, text: text, service: service)
        // -1 puts the panel back in the same turn (the default), -2 on the next one.
        let gap = Self.pasteGap
        if gap == -1 { panel.orderFrontRegardless(); return }
        if gap == -2 { DispatchQueue.main.async { [weak panel] in MainActor.assumeIsolated { panel?.orderFrontRegardless() } }; return }
        returnPanel(panel, after: before, deadline: Date().addingTimeInterval(2))
    }

    private func returnPanel(_ panel: NSPanel, after changeCount: Int, deadline: Date) {
        // The copy lands asynchronously on the store queue and then the pasteboard lane; the pasteboard changing says it has.
        let landed = NSPasteboard.general.changeCount != changeCount
        guard landed || Date() >= deadline else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self, weak panel] in
                MainActor.assumeIsolated { if let self, let panel { self.returnPanel(panel, after: changeCount, deadline: deadline) } }
            }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.pasteGap) { [weak self, weak panel] in
            MainActor.assumeIsolated {
                // Closed meanwhile (Esc, the pin turned off and an outside click): it stays closed.
                guard let self, let panel, self.panel === panel, self.keepOpen, self.pasteBringsBack else { return }
                panel.orderFrontRegardless()
            }
        }
    }

    /// False once something closed the panel while it was stepping aside; `hide()` clears it, `show()` sets it.
    private var pasteBringsBack = true

    nonisolated func togglePinUpstream(_ upstreamID: String) -> Bool {
        MainActor.assumeIsolated {
            let history = ClipboardHistoryService.shared
            guard let entry = history.entries.first(where: { $0.id.uuidString == upstreamID }) else { return false }
            history.togglePin(entry)
            return true
        }
    }

    nonisolated func removeUpstream(_ upstreamID: String) -> Bool {
        MainActor.assumeIsolated {
            let history = ClipboardHistoryService.shared
            guard let entry = history.entries.first(where: { $0.id.uuidString == upstreamID }) else { return false }
            history.remove(entry)
            return true
        }
    }

    nonisolated func close() { MainActor.assumeIsolated { hide() } }

    nonisolated func clearSnapshot() -> [UUID: Date] { MainActor.assumeIsolated { ClipboardHistoryService.shared.recentEntriesSnapshot } }

    nonisolated func clearHistory(_ snapshot: [UUID: Date]) { MainActor.assumeIsolated { ClipboardHistoryService.shared.clearRecent(snapshot) } }

    /// Add Items: a multi-select file picker. It is a sheet, which never dismisses the window.
    nonisolated func chooseFiles(_ completion: @escaping ([URL]) -> Void) {
        MainActor.assumeIsolated {
            guard let panel else { return }
            let picker = NSOpenPanel()
            picker.allowsMultipleSelection = true
            picker.canChooseFiles = true
            picker.canChooseDirectories = true
            picker.prompt = LuskoClipStrings.filePickerPrompt
            sheetActive = true
            picker.beginSheetModal(for: panel) { [weak self] response in
                MainActor.assumeIsolated { self?.sheetActive = false }
                completion(response == .OK ? picker.urls : [])
            }
        }
    }

    // MARK: Drops (§3.6)

    func dropOnWindow(_ providers: [NSItemProvider]) -> Bool {
        // A row let go over the list is going nowhere; reading it as a new item would only bump it.
        guard !state.draggingInside else { endDrag(); return false }
        guard !providers.isEmpty else { return false }
        // Read now, from the drag's own board, while the drop is being delivered: the board is gone afterwards.
        model?.drop(dragPasteboard: NSPasteboard(name: .drag))
        return true
    }

    /// A row of this window let go on a list: on a pin or the band it is pinned or placed (R7), and on a row of an open collection it moves before that row.
    func dropOnPins(column: LuskoClipBrowserColumn, spot: LuskoClipPinSpot) -> Bool {
        guard !draggingRows.isEmpty, draggingColumn == column, let model else { return false }
        let rows = draggingRows
        endDrag()
        switch spot {
        case .none: return false
        case .band: model.pinDrop(rows, in: column, before: nil)
        case .pin(let target): model.pinDrop(rows, in: column, before: target)
        case .member(let target): model.reorder(rows[0], before: target)
        }
        return true
    }

    /// A drop on a collection row. Rows dragged inside the window are filed; anything else is new items.
    func dropOnCollection(_ id: String, providers: [NSItemProvider]) -> Bool {
        if !draggingRows.isEmpty {
            let rows = draggingRows
            endDrag()
            model?.drop(rows: rows, onCollection: id)
            return true
        }
        if let dragged = draggingCollection {
            endDrag()
            model?.moveCollection(dragged, before: id)
            return true
        }
        guard !providers.isEmpty else { return false }
        model?.drop(dragPasteboard: NSPasteboard(name: .drag), onCollection: id)
        return true
    }

    func beginDragging(collection id: String) {
        draggingCollection = id
        state.draggingInside = true
        watchDrag()
    }

    private func watchDrag() {
        dragWatch?.invalidate()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] timer in
            guard NSEvent.pressedMouseButtons == 0 else { return }
            timer.invalidate()
            // The drop itself lands just after the button comes up, and it needs what is remembered here.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MainActor.assumeIsolated { self?.endDrag() } }
        }
        dragWatch = timer
        // Common modes: a drag runs the loop in its tracking mode.
        RunLoop.main.add(timer, forMode: .common)
    }

    private func endDrag() {
        dragWatch?.invalidate()
        dragWatch = nil
        draggingRows = []
        draggingColumn = nil
        draggingCollection = nil
        state.draggingInside = false
    }

    /// Starts a drag out of the list (R1, G34): every file and text of the row, or of the whole batch when the row is in it, and the rows remembered for a drop
    /// on a collection. An image goes as a temporary copy, which `end` removes 30 s later (G35).
    func beginDrag(forRow id: String) -> LuskoClipDragStart? {
        guard let model else { return nil }
        let ids = model.batch.contains(id) ? model.selectionIDs : [id]
        let plan = model.dragPlan(rows: ids)
        guard !plan.writers.isEmpty else { return nil }
        LuskoClipDragPlan.sweep()
        let staged = plan.stage()
        guard !staged.items.isEmpty else { staged.finish(); return nil }
        draggingRows = ids
        draggingColumn = model.focusedColumn
        state.draggingInside = true
        watchDrag()
        return LuskoClipDragStart(items: staged.items) { [weak self] in
            // Not yet: the receiver is still reading the copy when the session ends.
            staged.finishLater()
            self?.endDrag()
        }
    }

    // MARK: Window actions

    func thumbnailURL(forImage name: String) -> URL? { modelStore?.imageURL(name) }

    func closeWindow() { hide() }

    /// The review queue tells the browser when it has moved, so the row's caption goes.
    func answerProposal(_ id: String, accept: Bool) {
        if accept { service?.review?.accept(id) } else { service?.review?.dismiss(id) }
    }

    func widenPanel(to width: CGFloat) {
        guard let panel, panel.frame.width < width else { return }
        var frame = panel.frame
        frame.size.width = width
        panel.setFrame(frame, display: true, animate: false)
    }

    func turnOnCapture() {
        UserDefaults.standard.set(true, forKey: DefaultsKey.clipboardHistoryEnabled)
        ClipboardHistoryService.shared.syncWithPreferences()
        service?.refreshWindowState(state)
    }

    func openClipboardSettings() {
        hide()
        service?.openClipboardSettings()
    }

    func openOrganizerSettings() {
        hide()
        service?.openOrganizerSettings()
    }

    func suggest(rows ids: [String]?) {
        guard let service else { return }
        state.aiRunning = true
        model?.announce(nil)
        service.suggest(rows: ids) { [weak self] outcome in
            guard let self else { return }
            self.state.aiRunning = false
            self.model?.announce(LuskoClipStrings.suggestions(outcome))
            self.model?.reload()
            service.refreshWindowState(self.state)
        }
    }
}
