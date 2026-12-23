// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Carbon.HIToolbox
import SwiftUI
import UniformTypeIdentifiers

/// A floating pad for short-lived text: meeting notes, numbers, fragments on
/// their way somewhere else. Summoned from the panel, the quick panel or a
/// global shortcut, it saves every edit by itself in a small tabbed document, so
/// nothing runs at rest and edits remain available between openings. It steps
/// aside on a click outside, and an option keeps it floating over other apps
/// instead.
final class ScratchpadService: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = ScratchpadService()

    @Published private(set) var shortcutRegistrationFailed = false
    @Published private(set) var isPinned = false
    @Published private(set) var isPreviewing = false
    /// Not a preference: the row is a thing you reach for while writing, not a
    /// choice about the pad, so every opening starts without it and one click
    /// brings it back. Held here rather than in either view so both pads agree
    /// while the pad is up.
    @Published private(set) var marksExpanded = false
    @Published private(set) var pads: [ScratchpadPad] = []
    @Published private(set) var selectedPadID: UUID?
    /// Both pads show this in place until a write succeeds again.
    @Published private(set) var saveFailed = false
    /// Bumped when Command-W asks the view to close the selected tab
    /// (so confirmation stays in SwiftUI).
    @Published private(set) var keyboardCloseSelectedPadSerial = 0
    @Published var text = "" {
        didSet {
            guard hasLoaded, !isReplacingText, var document else { return }
            document.updateSelectedText(text, modifiedAt: Date())
            self.document = document
            pads = document.pads
            scheduleSave()
        }
    }

    /// LUSKO: the selected pad in rich mode. The rich editor reads and writes
    /// this; `text` keeps the Markdown mirror (and is what Markdown mode edits).
    @Published var rich = ScratchpadRichText() {
        didSet {
            guard hasLoaded, !isReplacingText, var document else { return }
            guard document.updateSelectedRich(rich, modifiedAt: Date()) else { return }
            self.document = document
            pads = document.pads
            isReplacingText = true
            text = document.pads.first(where: { $0.id == document.selectedID })?.text ?? text
            isReplacingText = false
            scheduleSave()
        }
    }
    /// The marks at the rich editor's selection, for the format bar.
    @Published private(set) var richState = ScratchpadRichFormatState.empty

    private let hotkey = QuickToolHotkey(id: 18)
    private var panel: NSPanel?
    private var keyMonitor: Any?
    private var localClickMonitor: Any?
    private var outsideClickMonitor: Any?
    private weak var textView: NSTextView?
    private var pendingSave: DispatchWorkItem?
    private var document: ScratchpadDocument?
    private var store = ScratchpadStore(directoryURL: PrivateFileStore.containerURL,
                                        defaults: .standard)
    private var hasLoaded = false
    private var isReplacingText = false
    private(set) var modalInteractionActive = false
    /// LUSKO: when `hide()` last ran on a shown pad (menu bar icon double-fire guard).
    private var lastHiddenAt: Date?
    // LUSKO: the docked placement. The view lays its tabs out by `dockSide`.
    @Published private(set) var dockSide = LuskoPadDock.off
    private let edgeMonitor = LuskoPadEdgeMonitor()
    private var dockScreenID: CGDirectDisplayID = 0
    private var screenObserver: NSObjectProtocol?
    /// Where the pad floated before it was docked, for the way back.
    private var floatingFrame: NSRect?
    /// The pad is on its way out: still on screen, no longer open.
    private var isSlidingAway = false
    private var slideGeneration = 0

    private override init() {
        super.init()
        hotkey.onPress = { [weak self] in self?.toggle() }
        edgeMonitor.onReach = { [weak self] in self?.pointerReachedEdge(of: $0, byCommand: $1) }
    }

    func syncWithPreferences() {
        let available = AppFeature.scratchpad.isAvailable
        let enabled = available
            && UserDefaults.standard.bool(forKey: DefaultsKey.scratchpadShortcutEnabled)
        let shortcut = GlobalShortcut.saved(for: DefaultsKey.scratchpadShortcut,
                                            fallback: .scratchpadDefault)
        shortcutRegistrationFailed = !hotkey.sync(enabled: enabled, shortcut: shortcut,
                                                  storageKey: DefaultsKey.scratchpadShortcut)
        syncDock(available: available)  // LUSKO: docked placement
        if !available {
            hide(animated: false)
            // Uninstalled in the hub: nothing stays resident.
            panel = nil
        }
    }

    func suspend() {
        hotkey.unregister()
        edgeMonitor.stop()  // LUSKO: docked placement
        hide(animated: false)
    }

    var isVisible: Bool {
        panel?.isVisible == true && !isSlidingAway
    }

    /// The shortcut is a strict toggle only while the pad has the keyboard:
    /// visible but unfocused, it grabs focus instead of closing, so one press
    /// always lands the caret in the text.
    func toggle() {
        guard !modalInteractionActive else { return }
        if triesIsland(callerAllows: true), NotchService.shared.showScratchpad(toggle: true) {
            if isVisible { hide() }
            return
        }
        if isVisible, panel?.isKeyWindow == true {
            hide()
        } else {
            show()
        }
    }

    /// LUSKO: the island is skipped when the user chose a window or a side of the screen in "Where it opens".
    private func triesIsland(callerAllows: Bool) -> Bool {
        LuskoScratchpadRouting.triesIsland(
            callerAllows: callerAllows,
            opensStandalone: UserDefaults.standard.bool(forKey: DefaultsKey.luskoScratchpadStandalone),
            isDocked: dockSide != .off)
    }

    /// LUSKO: the pad opens in the island, so a click on its icon closes the
    /// island rather than counting as a click away from it.
    var opensInIsland: Bool {
        triesIsland(callerAllows: true) && NotchSupport.routesScratchpad()
    }

    /// LUSKO: the menu bar icon's click. Opens and closes the pad where
    /// "Where it opens" puts it.
    func toggleFromMenuBar() {
        guard !modalInteractionActive else { return }
        if triesIsland(callerAllows: true), NotchService.shared.showScratchpad(toggle: true) {
            if isVisible { hide() }
            return
        }
        let sinceHidden = lastHiddenAt.map { Date().timeIntervalSince($0) }
        switch LuskoScratchpadRouting.iconToggle(isVisible: isVisible,
                                                 hasKey: panel?.isKeyWindow == true,
                                                 secondsSinceHidden: sinceHidden) {
        case .hide: hide()
        case .show: show()
        case .ignore: break
        }
    }

    /// The island's own open action passes false: it moves the document out
    /// to the floating pad instead of routing it back into the island.
    /// LUSKO: `screen` and `takesKeyboard` serve the docked pad, which opens
    /// where the pointer reached the edge.
    func show(allowsIsland: Bool = true, on screen: NSScreen? = nil, takesKeyboard: Bool = true) {
        guard AppFeature.scratchpad.isAvailable, !modalInteractionActive else { return }
        if triesIsland(callerAllows: allowsIsland), NotchService.shared.showScratchpad() {
            if isVisible { hide() }
            return
        }
        if isVisible {
            focusText(requiresKeyWindow: false)
            return
        }
        isPreviewing = false
        marksExpanded = false
        isPinned = !closesOnClickOutside
        guard loadApplyingRetention() else {
            QuickToolHUD.show(
                icon: "exclamationmark.triangle",
                message: FeatureStrings.scratchpad(L10n.shared.language).loadFailed)
            return
        }
        let panel = ensurePanel()
        installMonitors(for: panel)
        if dockSide != .off {  // LUSKO: docked placement
            slideIn(panel, on: screen, takesKeyboard: takesKeyboard)
            return
        }
        // The pad keeps the spot and size the user gave it while the app
        // runs; it only re-centers when that spot is no longer on any screen.
        if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(panel.frame) }) {
            center(panel)
        }
        fadeIn(panel)
        focusText(requiresKeyWindow: false)
    }

    private func fadeIn(_ panel: NSPanel) {
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.13
            panel.animator().alphaValue = 1
        }
    }

    /// The island edits the same document in place: load it (or the current
    /// copy) without showing the floating pad, and commit when it leaves.
    func loadForEmbedding() -> Bool {
        guard AppFeature.scratchpad.isAvailable else { return false }
        marksExpanded = false
        return loadApplyingRetention()
    }

    /// The inline warning leaves with the pad or the island, so a final
    /// write that fails on the way out falls back to the HUD.
    func commitEdits() {
        flushSave()
        if saveFailed {
            QuickToolHUD.show(
                icon: "exclamationmark.triangle",
                message: FeatureStrings.scratchpad(L10n.shared.language).saveFailed)
        }
    }

    func hide() {
        hide(animated: true)
    }

    private func hide(animated: Bool) {
        guard let panel else { return }
        lastHiddenAt = Date()
        commitEdits()
        removeMonitors()
        if animated, dockSide != .off, isVisible {  // LUSKO: docked placement
            slideOut(panel)
        } else {
            slideGeneration += 1
            isSlidingAway = false
            panel.orderOut(nil)
        }
        isPinned = false
        isPreviewing = false
        modalInteractionActive = false
    }

    // MARK: - Document

    @discardableResult
    private func loadApplyingRetention() -> Bool {
        if hasLoaded, let document, document != store.lastSavedDocument {
            flushSave()
            return true
        }
        let defaults = UserDefaults.standard
        let defaultName = FeatureStrings.scratchpad(L10n.shared.language).pageTitle
        let retention = ScratchpadRetention.sanitized(
            defaults.string(forKey: DefaultsKey.scratchpadRetention))
        do {
            let loaded = try store.load(defaultName: defaultName, retention: retention, now: Date())
            apply(loaded)
            hasLoaded = true
            return true
        } catch {
            hasLoaded = false
            return false
        }
    }

    private func scheduleSave() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.flushSave() }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    private func flushSave() {
        pendingSave?.cancel()
        pendingSave = nil
        guard hasLoaded, let document else { return }
        _ = save(document)
    }

    /// A failed write keeps the edits in memory and retries on the next change.
    private func save(_ next: ScratchpadDocument) -> Bool {
        saveFailed = !store.save(next)
        return !saveFailed
    }

    private func apply(_ document: ScratchpadDocument, focus: Bool = false) {
        self.document = document
        pads = document.pads
        selectedPadID = document.selectedID
        let selectedPad = document.pads.first(where: { $0.id == document.selectedID })
        isReplacingText = true
        text = selectedPad?.text ?? ""
        rich = selectedPad?.richContent ?? ScratchpadRichText()
        isReplacingText = false
        if text.isEmpty { isPreviewing = false }
        if focus { focusText() }
    }

    var canCreatePad: Bool { pads.count < ScratchpadDocument.maximumPadCount }
    var canClosePad: Bool { pads.count > 1 }
    var selectedPadName: String {
        pads.first(where: { $0.id == selectedPadID })?.name
            ?? FeatureStrings.scratchpad(L10n.shared.language).pageTitle
    }

    func createPad(defaultName: String) {
        guard let document, let next = document.addingPad(defaultName: defaultName), save(next) else { return }
        apply(next, focus: true)
    }

    func selectPad(_ id: UUID) {
        guard id != selectedPadID, let document, let next = document.selecting(id), save(next) else { return }
        apply(next, focus: true)
    }

    func renamePad(_ id: UUID, to name: String) {
        guard let document, let next = document.renaming(id, to: name), save(next) else { return }
        apply(next, focus: id == selectedPadID)
    }

    @discardableResult
    func closePad(_ id: UUID) -> Bool {
        guard let document, let next = document.removing(id), save(next) else { return false }
        apply(next, focus: true)
        return true
    }

    func setModalInteractionActive(_ active: Bool) {
        modalInteractionActive = active
    }

    /// Settings export asks for a current document only when the user invokes
    /// it; normal app launch still performs no scratchpad content read.
    func prepareForSettingsBackup() {
        if hasLoaded { flushSave() } else { loadApplyingRetention() }
    }

    /// Import intentionally replaces settings. Drop the in-memory document so
    /// the termination flush cannot overwrite the restored backup on the way out.
    func prepareForSettingsRestore() {
        pendingSave?.cancel()
        pendingSave = nil
        hasLoaded = false
        document = nil
        store = ScratchpadStore(directoryURL: PrivateFileStore.containerURL, defaults: .standard)
    }

    // MARK: - Actions

    /// LUSKO: which editor the pads use. Rich is the default.
    var textFormat: ScratchpadTextFormat {
        ScratchpadTextFormat.sanitized(UserDefaults.standard.string(forKey: DefaultsKey.luskoScratchpadTextFormat))
    }

    /// Whether the selected pad has nothing in it, in whichever format is showing.
    var isEmpty: Bool {
        textFormat == .rich ? rich.string.isEmpty : text.isEmpty
    }

    /// Called when the text-format setting changes or a view comes up: the rich
    /// content is re-read from the document, so a pad edited in Markdown shows
    /// its new words in rich mode.
    func textFormatDidChange() {
        guard hasLoaded, let document,
              let pad = document.pads.first(where: { $0.id == document.selectedID }) else { return }
        isReplacingText = true
        text = pad.text
        rich = pad.richContent
        isReplacingText = false
        if textFormat == .rich { isPreviewing = false }
    }

    func copyAll() {
        guard !isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.declareVorssaintSource()
        if textFormat == .rich {
            RichCopyExport.write(rich, to: pasteboard)
            pasteboard.declareVorssaintSource()
        } else {
            pasteboard.setString(text, forType: .string)
        }
    }

    /// The pad's Markdown, whichever editor is showing.
    func copyAsMarkdown() {
        guard !isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.declareVorssaintSource()
        pasteboard.setString(text, forType: .string)
    }

    // MARK: Rich editing

    func registerRichView(_ view: RichPadTextView) {
        view.onStateChange = { [weak self] state in
            guard let self, self.richState != state else { return }
            self.richState = state
        }
        textView = view
    }

    private func currentRichView(_ editor: RichPadTextView?) -> RichPadTextView? {
        editor ?? (textView as? RichPadTextView).flatMap { $0.window === panel ? $0 : nil }
    }

    /// A format-bar button or shortcut in rich mode.
    func applyRich(_ mark: ScratchpadRichMark, through editor: RichPadTextView? = nil) {
        guard let view = currentRichView(editor) else { return }
        view.window?.makeFirstResponder(view)
        if case .link = mark {
            promptForLink(in: view)
        } else {
            view.apply(mark)
        }
        flushSave()
    }

    /// Asks for an address for the selected text. Only http, https and mailto
    /// are kept, so an address typed without a scheme gets https.
    func promptForLink(in view: RichPadTextView) {
        let range = view.selectedRange()
        let existing = view.richContent.inline(over: range).link
        let strings = FeatureStrings.scratchpad(L10n.shared.language)
        let alert = NSAlert()
        alert.messageText = strings.linkTitle
        let field = NSTextField(string: existing ?? "")
        field.placeholderString = strings.linkPrompt
        field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: strings.saveName)
        alert.addButton(withTitle: strings.cancel)
        if existing != nil { alert.addButton(withTitle: strings.linkRemove) }
        alert.window.initialFirstResponder = field
        let wasModal = modalInteractionActive
        modalInteractionActive = true
        let response = NotchIslandAlert.run(alert, above: view.window)
        modalInteractionActive = wasModal
        view.window?.makeFirstResponder(view)
        switch response {
        case .alertFirstButtonReturn:
            var address = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !address.isEmpty, !address.contains(":") { address = "https://" + address }
            guard let link = ScratchpadRichText.sanitizedLink(address) else { NSSound.beep(); return }
            view.setSelectedRange(range)
            if range.length == 0 {
                // Nothing selected: the address becomes the linked text.
                view.insertText(link, replacementRange: range)
                view.setSelectedRange(NSRange(location: range.location, length: (link as NSString).length))
            }
            view.apply(.link(link))
            view.setSelectedRange(NSRange(location: view.selectedRange().location + view.selectedRange().length, length: 0))
        case .alertThirdButtonReturn:
            view.setSelectedRange(range)
            view.apply(.link(nil))
        default:
            break
        }
    }

    /// Clearing goes through the text view when it is up, so one Cmd+Z brings
    /// everything back while the pad stays open. The island passes its own
    /// editor for the same undo there.
    func clear(through editor: NSTextView? = nil) {
        guard !isEmpty else { return }
        if let textView = editor ?? textView.flatMap({ $0.window === panel ? $0 : nil }) {
            // A live input-method composition holds a marked range into the
            // storage; replacing the whole text underneath it leaves that
            // range pointing at nothing. Commit it first.
            if textView.hasMarkedText() { textView.unmarkText() }
            let full = NSRange(location: 0, length: (textView.string as NSString).length)
            if textView.shouldChangeText(in: full, replacementString: "") {
                textView.replaceCharacters(in: full, with: "")
                textView.didChangeText()
            }
        } else if textFormat == .rich {
            rich = ScratchpadRichText()
        } else {
            text = ""
        }
        if isPreviewing {
            isPreviewing = false
            focusText()
        }
        flushSave()
    }

    /// A checkbox clicked in the formatted reading flips its box through the
    /// text view when it is up, so the click is one edit that Cmd+Z takes
    /// back and the history typed before it stays. The island passes its own
    /// editor for the same undo there.
    func toggleTask(box: Int, through editor: NSTextView? = nil) {
        if let textView = editor ?? textView.flatMap({ $0.window === panel ? $0 : nil }) {
            // A live input-method composition holds a marked range into the
            // storage; editing around it leaves that range pointing at nothing.
            if textView.hasMarkedText() { textView.unmarkText() }
            guard let edit = ScratchpadSupport.taskToggleEdit(box: box, in: textView.string) else { return }
            // Its own undo step, never folded into the typing before it.
            textView.breakUndoCoalescing()
            guard textView.shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return }
            textView.replaceCharacters(in: edit.range, with: edit.replacement)
            textView.didChangeText()
        } else {
            guard let edit = ScratchpadSupport.taskToggleEdit(box: box, in: text) else { return }
            text = (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
        }
        flushSave()
    }

    /// The toolbar types the Markdown the user would have typed, through the
    /// text view so one Cmd+Z takes the whole mark back. The island passes its
    /// own editor for the same undo there.
    func apply(_ mark: ScratchpadMark, through editor: NSTextView? = nil) {
        guard !isPreviewing else { return }
        guard let textView = editor ?? textView.flatMap({ $0.window === panel ? $0 : nil }) else { return }
        // A live input-method composition holds a marked range into the
        // storage; editing around it leaves that range pointing at nothing.
        if textView.hasMarkedText() { textView.unmarkText() }
        // Clicking a button takes first responder away from the editor, and a
        // selection set on a view that is not first responder does not show.
        textView.window?.makeFirstResponder(textView)
        let edit = ScratchpadSupport.edit(applying: mark,
                                          to: textView.string,
                                          selection: textView.selectedRange())
        guard (textView.string as NSString).substring(with: edit.range) != edit.replacement else { return }
        guard textView.shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return }
        textView.replaceCharacters(in: edit.range, with: edit.replacement)
        textView.didChangeText()
        textView.setSelectedRange(edit.selection)
        textView.scrollRangeToVisible(edit.selection)
        flushSave()
    }

    func toggleMarks() {
        marksExpanded.toggle()
    }

    func togglePreview() {
        // Rich mode already shows the formatting, so there is nothing to preview.
        guard !text.isEmpty, textFormat == .markdown else { return }
        isPreviewing.toggle()
        if isPreviewing { marksExpanded = false }
        if isPreviewing {
            if let textView = textView, textView.window === panel { hideFindBar(in: textView) }
            panel?.makeFirstResponder(nil)
        } else {
            focusText()
        }
    }

    func togglePin() {
        guard isVisible else { return }
        isPinned = LuskoPadPin.toggled(isPinned, in: .standard)  // LUSKO: the pin outlives the opening
    }

    func outsideClickPreferenceDidChange() {
        guard isVisible else { return }
        isPinned = !closesOnClickOutside
    }

    /// Activate for dialog input and return focus to the originating host.
    /// The island's dialog floats just above it: a sheet would move and
    /// reskin the borderless surface.
    func exportText(suggestedName: String, from window: NSWindow? = nil) {
        guard !isEmpty, !modalInteractionActive, let padID = selectedPadID,
              let sourceWindow = window ?? panel, sourceWindow.isVisible else { return }
        modalInteractionActive = true
        flushSave()
        let richMode = textFormat == .rich
        let savePanel = NSSavePanel()
        // LUSKO: rich mode saves .rtf by default; typing .md or .txt as the
        // extension saves the Markdown or the plain words instead.
        if richMode {
            let markdown = UTType(filenameExtension: "md") ?? .plainText
            savePanel.allowedContentTypes = [.rtf, markdown, .plainText]
            savePanel.nameFieldStringValue = (suggestedName as NSString).deletingPathExtension + ".rtf"
        } else {
            savePanel.allowedContentTypes = [.plainText]
            savePanel.nameFieldStringValue = suggestedName
        }
        savePanel.canCreateDirectories = true
        savePanel.isExtensionHidden = false
        let complete: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            self?.modalInteractionActive = false
            if response == .OK, let url = savePanel.url {
                do {
                    // The island's dialog leaves the pad editable, so the file
                    // gets the pad as it is when the save is confirmed. A pad
                    // closed meanwhile is reported like any failed write.
                    guard let pad = self?.document?.pads.first(where: { $0.id == padID }) else {
                        throw CocoaError(.fileNoSuchFile)
                    }
                    if richMode {
                        switch url.pathExtension.lowercased() {
                        case "md", "markdown":
                            try pad.text.write(to: url, atomically: true, encoding: .utf8)
                        case "txt":
                            try RichCopyExport.plain(pad.richContent).write(to: url, atomically: true, encoding: .utf8)
                        default:
                            guard let data = RichCopyExport.rtf(pad.richContent) else { throw CocoaError(.fileWriteUnknown) }
                            try data.write(to: url, options: .atomic)
                        }
                    } else {
                        try pad.text.write(to: url, atomically: true, encoding: .utf8)
                    }
                } catch {
                    // A read-only volume or a full disk used to end here in
                    // silence, with the save panel closed and nothing written.
                    QuickToolHUD.show(
                        icon: "exclamationmark.triangle",
                        message: FeatureStrings.scratchpad(L10n.shared.language).exportFailed)
                }
            }
            // Dismissal restores the previous key window after completion.
            DispatchQueue.main.async {
                if sourceWindow.isVisible { sourceWindow.makeKey() }
            }
        }
        if sourceWindow === NotchService.shared.presentationWindow {
            // modalInteractionActive keeps the island's working surface
            // while its independent dialog is up.
            savePanel.level = NSWindow.Level(rawValue: sourceWindow.level.rawValue + 1)
            // Like the sheet it replaces, it stays up while another app is active.
            savePanel.hidesOnDeactivate = false
            savePanel.begin(completionHandler: complete)
            NSApp.activate(ignoringOtherApps: true)
            // Activation alone can leave the nonactivating island holding focus.
            savePanel.makeKeyAndOrderFront(nil)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            DispatchQueue.main.async { complete(savePanel.runModal()) }
        }
    }

    // MARK: - Focus

    /// The editor registers itself while the pad's view is alive; the service
    /// only ever aims focus and the undoable clear at it.
    func registerTextView(_ view: NSTextView) {
        textView = view
    }

    /// Document actions keep focus in their host. Only an explicit show may
    /// bring the floating pad forward while the island or another app is key.
    /// LUSKO: `keepsCaret` leaves the selection alone, for a pad that only moved.
    private func focusText(requiresKeyWindow: Bool = true, keepsCaret: Bool = false) {
        guard let panel, panel.isVisible, !requiresKeyWindow || panel.isKeyWindow else { return }
        panel.makeKey()
        DispatchQueue.main.async { [weak self] in
            guard let self, let panel = self.panel, panel.isVisible, panel.isKeyWindow,
                  let textView = self.textView else { return }
            panel.makeFirstResponder(textView)
            guard !keepsCaret else { return }
            let end = NSRange(location: (textView.string as NSString).length, length: 0)
            textView.setSelectedRange(end)
            textView.scrollRangeToVisible(end)
        }
    }

    // MARK: - Panel

    /// Borderless panels refuse key status by default; the pad needs it so
    /// typing and Esc work without activating the app.
    private final class KeyableScratchpadPanel: OverlayPanel {
        override var canBecomeKey: Bool { true }
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let panel = KeyableScratchpadPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 300),
                                           styleMask: [.borderless, .nonactivatingPanel, .resizable],
                                           backing: .buffered,
                                           defer: false)
        panel.title = AppInfo.name // LUSKO: rename, docs/lusko/BRANDING.md
        fitToPlace(panel) // LUSKO: docked placement
        panel.allowsToolTipsWhenApplicationIsInactive = true // LUSKO: typing in the pad never activates the app
        panel.isReleasedWhenClosed = false
        // Dragging inside the pad must select text, never move the window;
        // the header strip is the handle.
        panel.isMovableByWindowBackground = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentMinSize = NSSize(width: 280, height: 220)
        panel.minSize = NSSize(width: 280, height: 220)
        panel.delegate = self
        let host = NSHostingController(rootView: ScratchpadView())
        // No preferred-size tracking: the pad is user-resizable and the view
        // fills whatever frame the panel has.
        host.sizingOptions = []
        panel.contentViewController = host
        // Assigning the content controller shrinks the window to the view's
        // minimum; restore the pad's starting size.
        panel.setContentSize(savedPanelSize)  // LUSKO: the size the user last gave it, across launches
        center(panel)
        self.panel = panel
        return panel
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        NSSize(width: max(280, frameSize.width), height: max(220, frameSize.height))
    }

    // LUSKO: remembers the pad's size. Everything down to `center` is ours.
    private var savedPanelSize: NSSize {
        let defaults = UserDefaults.standard
        return LuskoPadWindowSizing.contentSize(
            savedWidth: defaults.double(forKey: DefaultsKey.luskoScratchpadWidth),
            savedHeight: defaults.double(forKey: DefaultsKey.luskoScratchpadHeight),
            visibleFrame: NSScreen.pointerVisibleFrame)
    }

    /// Called when a resize ends, not on every resize: assigning the content
    /// controller in `ensurePanel` resizes the window to its minimum.
    func savePanelSize() {
        guard let panel, dockSide == .off else { return }
        let size = panel.contentRect(forFrameRect: panel.frame).size
        UserDefaults.standard.set(Double(size.width), forKey: DefaultsKey.luskoScratchpadWidth)
        UserDefaults.standard.set(Double(size.height), forKey: DefaultsKey.luskoScratchpadHeight)
    }

    /// The system's own resize, from just outside the edge. The pad's resize
    /// overlay sets the frame itself and gets no such callback, so it calls
    /// `savePanelSize` directly.
    func windowDidEndLiveResize(_ notification: Notification) {
        savePanelSize()
    }

    // MARK: LUSKO: docked at the side of the screen (rules in LuskoPadDock.swift)

    /// "Where it opens", from the icon on the pad and from Settings alike.
    func setPlace(_ place: LuskoPadPlace) {
        place.store(islandShowsPad: NotchSupport.routesScratchpad(), in: .standard)
        syncWithPreferences()
    }

    /// Called with every preference sync: reads the side, moves an open pad
    /// there and starts or stops watching the pointer.
    private func syncDock(available: Bool) {
        let side = available ? LuskoPadDock.current() : .off
        edgeMonitor.sync(side: side, opening: LuskoPadEdgeOpening.current())
        guard side != dockSide else { return }
        let staysOpen = isVisible && available
        if staysOpen { flushSave() } else { hide(animated: false) }
        if dockSide == .off { floatingFrame = panel?.frame }
        dockSide = side
        if side == .off {
            screenObserver.map(NotificationCenter.default.removeObserver)
            screenObserver = nil
        } else if screenObserver == nil {
            // Displays, resolution and the Dock all change the room there is.
            screenObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
            ) { [weak self] _ in self?.placeDockedPanel() }
        }
        // The same window in both places: a switch is a move, not a closing and
        // an opening, so the caret, undo and the formatted preview come along
        // and "Clear after" does not run on notes that never left the screen.
        guard let panel else { return }
        // A popover hangs on the window and takes half a second to fade: gone
        // now, or the move would wait for it or carry it along.
        for child in panel.childWindows ?? [] {
            panel.removeChildWindow(child)
            child.animationBehavior = .none
            child.orderOut(nil)
        }
        // Out of sight while it takes its new shape: the docked layout would
        // show for a moment where the pad floated. A dialog on it stays put.
        if staysOpen, panel.attachedSheet == nil { panel.orderOut(nil) }
        fitToPlace(panel)
        if side == .off { putBackFloating(panel) }
        guard staysOpen else { return }
        if side == .off { fadeIn(panel) } else { slideIn(panel, on: nil, takesKeyboard: false) }
        if isPreviewing { panel.makeKey() } else { focusText(requiresKeyWindow: false, keepsCaret: true) }
    }

    /// A docked pad only changes width, by its own grip, so the system's edge
    /// resizing stays off it; and it lies over the edge the pointer is watched at.
    private func fitToPlace(_ panel: NSPanel) {
        if dockSide == .off { panel.styleMask.insert(.resizable) } else { panel.styleMask.remove(.resizable) }
        panel.acceptsMouseMovedEvents = dockSide != .off
    }

    private func putBackFloating(_ panel: NSPanel) {
        if let frame = LuskoPadWindowSizing.returnFrame(floatedAt: floatingFrame,
                                                        visibleFrames: NSScreen.screens.map(\.visibleFrame)) {
            panel.setFrame(frame, display: true)
        } else {
            panel.setContentSize(savedPanelSize)
            center(panel)
        }
    }

    /// With Command the edge is a toggle, like the shortcut. A bare pointer
    /// only opens, and leaves the keyboard where the user is typing.
    private func pointerReachedEdge(of frame: CGRect, byCommand: Bool) {
        guard dockSide != .off, !modalInteractionActive else { return }
        let screen = NSScreen.screens.first { $0.frame == frame }
        if isVisible {
            guard byCommand else { return }
            if screen?.displayID == dockScreenID {
                hide()
                return
            }
            hide(animated: false)
        }
        show(allowsIsland: false, on: screen, takesKeyboard: byCommand)
    }

    private var dockScreen: NSScreen? {
        NSScreen.screens.first { $0.displayID == dockScreenID } ?? .withMouse ?? NSScreen.screens.first
    }

    private func dockedFrame(on screen: NSScreen) -> NSRect {
        let width = LuskoPadDockLayout.width(
            saved: UserDefaults.standard.double(forKey: DefaultsKey.luskoScratchpadDockWidth),
            visibleFrame: screen.visibleFrame)
        return LuskoPadDockLayout.frame(side: dockSide, width: width, visibleFrame: screen.visibleFrame)
    }

    private func hiddenFrame(from shown: NSRect, on screen: NSScreen) -> NSRect? {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return nil }
        return LuskoPadDockLayout.hiddenFrame(side: dockSide, shown: shown, screen: screen.frame,
                                              screens: NSScreen.screens.map(\.frame))
    }

    private func slideIn(_ panel: NSPanel, on screen: NSScreen?, takesKeyboard: Bool) {
        guard let screen = screen ?? .withMouse ?? NSScreen.screens.first else { return }
        let shown = dockedFrame(on: screen)
        // Caught on its way out, it turns round where it is.
        let turnsRound = isSlidingAway && dockScreenID == screen.displayID
        slideGeneration += 1
        isSlidingAway = false
        dockScreenID = screen.displayID
        if !turnsRound {
            let start = hiddenFrame(from: shown, on: screen)
            panel.alphaValue = start == nil ? 0 : 1
            panel.setFrame(start ?? shown, display: true)
        }
        panel.orderFrontRegardless()
        if takesKeyboard { focusText(requiresKeyWindow: false) }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(shown, display: true)
            panel.animator().alphaValue = 1
        }
    }

    private func slideOut(_ panel: NSPanel) {
        slideGeneration += 1
        let generation = slideGeneration
        isSlidingAway = true
        // Keys pressed while it leaves must not land in the note.
        panel.makeFirstResponder(nil)
        let hidden = dockScreen.flatMap { hiddenFrame(from: panel.frame, on: $0) }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.14
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            if let hidden { panel.animator().setFrame(hidden, display: true) } else { panel.animator().alphaValue = 0 }
        }, completionHandler: { [weak self, weak panel] in
            guard let self, self.slideGeneration == generation else { return }
            self.isSlidingAway = false
            panel?.orderOut(nil)
        })
    }

    /// Back against its edge after the screen, or the width in Settings, changed.
    func placeDockedPanel() {
        guard dockSide != .off, isVisible, let panel, let screen = dockScreen else { return }
        dockScreenID = screen.displayID
        panel.setFrame(dockedFrame(on: screen), display: true)
    }

    /// The grip on the inner edge: the docked side stays put, the width follows.
    func setDockedWidth(startWidth: CGFloat, pointerDelta: CGFloat, finished: Bool) {
        guard dockSide != .off, let panel, let screen = dockScreen else { return }
        let width = LuskoPadDockLayout.draggedWidth(side: dockSide, startWidth: startWidth,
                                                    pointerDelta: pointerDelta, visibleFrame: screen.visibleFrame)
        panel.setFrame(LuskoPadDockLayout.frame(side: dockSide, width: width, visibleFrame: screen.visibleFrame),
                       display: true)
        if finished { UserDefaults.standard.set(Double(width), forKey: DefaultsKey.luskoScratchpadDockWidth) }
    }

    private func center(_ panel: NSPanel) {
        let size = panel.frame.size
        let screen = NSScreen.pointerVisibleFrame
        let x = screen.midX - size.width / 2
        let y = screen.minY + (screen.height - size.height) * 0.58
        panel.setFrame(NSRect(x: max(screen.minX + 16, min(x, screen.maxX - size.width - 16)),
                              y: max(screen.minY + 16, min(y, screen.maxY - size.height - 16)),
                              width: size.width,
                              height: size.height),
                       display: true,
                       animate: false)
    }

    // MARK: - Monitors

    /// Esc always closes the pad, and so does a click anywhere outside it
    /// unless the user asked for a pad that stays put while working in other
    /// apps. The choice is read at click time, so flipping it in Settings
    /// takes effect on an open pad.
    private var closesOnClickOutside: Bool {
        UserDefaults.standard.bool(forKey: DefaultsKey.scratchpadCloseOnClickOutside)
    }

    /// The export dialog is a click outside the pad by geometry, so saving to
    /// a file must never be what closes it.
    private var dismissesOnOutsideClick: Bool {
        ScratchpadSupport.dismissesOnOutsideClick(isPinned: isPinned,
                                                  exportModalActive: modalInteractionActive)
    }

    private func performFocusedTabShortcut(_ action: ScratchpadFocusedShortcut.Action) {
        switch action {
        case .createPad:
            createPad(defaultName: FeatureStrings.scratchpad(L10n.shared.language).pageTitle)
        case .closeSelectedPad:
            keyboardCloseSelectedPadSerial += 1
        case .hidePad:
            hide()
        case .find:
            performFind(.showFindInterface)
        case .findNext:
            performFind(.nextMatch)
        case .findPrevious:
            performFind(.previousMatch)
        }
    }

    /// The text view runs the find itself; it only has to be told which of the
    /// finder's actions was asked for, and that arrives as a sender's tag.
    func performFind(_ action: NSTextFinder.Action, in editor: NSTextView? = nil) {
        guard let textView = editor ?? textView.flatMap({ $0.window === panel ? $0 : nil }) else { return }
        // Both hosts keep the editor at zero opacity while previewing. Finding
        // there would open a bar or select a match nobody can see, over a
        // source nobody is reading, so the pad comes back to the text first.
        let leftPreview = isPreviewing
        if isPreviewing {
            isPreviewing = false
        }
        let sender = NSMenuItem()
        sender.tag = action.rawValue
        // Stepping through matches leaves the keyboard where it is, so
        // Command-G from the search field keeps typing in the field. Preview
        // took the keyboard from the text, so a step out of it gives it back.
        if action == .showFindInterface || leftPreview {
            textView.window?.makeFirstResponder(textView)
        }
        textView.performTextFinderAction(sender)
    }

    /// Both hosts draw the editor at zero opacity in preview, and its find bar
    /// with it, so the bar closes rather than keep a search nobody can see.
    func hideFindBar(in editor: NSTextView) {
        guard editor.enclosingScrollView?.isFindBarVisible == true else { return }
        let sender = NSMenuItem()
        sender.tag = NSTextFinder.Action.hideFindInterface.rawValue
        editor.performTextFinderAction(sender)
    }

    private func installMonitors(for panel: NSPanel) {
        removeMonitors()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak panel] event in
            guard let self, let panel, event.window === panel else { return event }
            if event.keyCode == UInt16(kVK_Escape) {
                // Mid-composition Esc belongs to the input method, not the pad.
                if let textView = self.textView, textView.hasMarkedText() {
                    return event
                }
                // The find bar puts itself away on Esc and hands the keyboard
                // back to the text; the pad hides on the next one.
                if PlainTextEditor.findBarHasKeyboard(in: panel) { return event }
                self.hide()
                return nil
            }
            guard !self.modalInteractionActive else { return event }
            let commandOnly = event.modifierFlags
                .intersection([.command, .option, .control]) == .command
            let shift = event.modifierFlags.contains(.shift)
            if let action = ScratchpadFocusedShortcut.action(
                charactersIgnoringModifiers: event.charactersIgnoringModifiers,
                commandOnly: commandOnly,
                shift: shift,
                canCreatePad: self.canCreatePad,
                canClosePad: self.canClosePad
            ) {
                self.performFocusedTabShortcut(action)
                return nil
            }
            // At the tab limit Command-T still belongs to the pad, not the text.
            if commandOnly, !shift, event.charactersIgnoringModifiers?.lowercased() == "t" {
                return nil
            }
            return event
        }
        let mouseEvents: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: mouseEvents) { [weak self, weak panel] event in
            guard let self, let panel, panel.isVisible, self.dismissesOnOutsideClick else { return event }
            if event.window !== panel, !Self.mouseIsInside(panel) {
                self.hide()
            }
            return event
        }
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: mouseEvents) { [weak self, weak panel] event in
            guard let self, let panel, panel.isVisible, self.dismissesOnOutsideClick else { return }
            if event.windowNumber != panel.windowNumber, !Self.mouseIsInside(panel),
               // Every key on the Accessibility Keyboard is a click outside this
               // panel. Dismissing on those makes the panel impossible to type into.
               !AssistiveKeyboard.ownsCocoaPoint(NSEvent.mouseLocation) {
                self.hide()
            }
        }
    }

    /// A click on the pad's own edge (its resize border) still belongs to it.
    private static func mouseIsInside(_ panel: NSPanel) -> Bool {
        panel.frame.insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation)
    }

    private func removeMonitors() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if let localClickMonitor {
            NSEvent.removeMonitor(localClickMonitor)
            self.localClickMonitor = nil
        }
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
            self.outsideClickMonitor = nil
        }
    }
}
