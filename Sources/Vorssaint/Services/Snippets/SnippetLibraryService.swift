// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Carbon.HIToolbox
import SwiftUI

/// The snippet library: a floating panel, summoned by its own global
/// shortcut, that lists every snippet grouped by folder beside a readable
/// preview of the selected one. Typing filters, Enter pastes the snippet into
/// the app that was active, ⌘C copies it, Esc closes. The panel never
/// activates Lusko, so the target app keeps focus the whole time. It is
/// resizable and reopens at the size it was left at. The hotkey only lives
/// while the library toggle is on. Pasting requires Accessibility (the
/// synthesized keys); copying does not.
final class SnippetLibraryService: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = SnippetLibraryService()

    /// A short line the footer shows after an action, until the selection or
    /// the search changes.
    enum Status: Equatable {
        case copied
        case addedFromClipboard
        case alreadySaved
        case clipboardHasNoText
    }

    /// What the settings page should open when it next appears: the editor
    /// for one snippet, or a new one.
    enum EditorRequest: Equatable {
        case edit(UUID)
        case new
        case prefilled(TextSnippet)  // LUSKO: Lusko noticed's Make it
    }

    @Published private(set) var shortcutRegistrationFailed = false
    @Published var query = "" {
        didSet { resetSelectionForQueryChange() }
    }
    @Published private(set) var selectedID: UUID? {
        didSet { if oldValue != selectedID { status = nil } }
    }
    @Published private(set) var presentationID = UUID()
    @Published private(set) var snippets: [TextSnippet] = []
    @Published private(set) var status: Status?
    /// The app a paste lands in: the one that was in front when the panel
    /// opened. Nil when that was Lusko itself, where nothing may be typed.
    @Published private(set) var pasteTargetName: String?
    @Published private(set) var pasteTargetIsSelf = false
    @Published var editorRequest: EditorRequest?

    private let hotkey = QuickToolHotkey(id: 19)
    private var panel: NSPanel?
    private var keyMonitor: Any?
    private var localClickMonitor: Any?
    private var outsideClickMonitor: Any?
    private var activationObserver: NSObjectProtocol?
    private var pendingHide: DispatchWorkItem?
    /// The permission prompt fires at most once per launch; later attempts
    /// without Accessibility beep instead of nagging (PastePlain's pattern).
    private var promptedForAccessibility = false

    private override init() {
        super.init()
        hotkey.onPress = { [weak self] in self?.toggle() }
    }

    func syncWithPreferences() {
        let enabled = AppFeature.textSnippets.isAvailable
            && UserDefaults.standard.bool(forKey: DefaultsKey.snippetLibraryEnabled)
        let shortcut = GlobalShortcut.saved(for: DefaultsKey.snippetLibraryShortcut,
                                            fallback: .snippetLibraryDefault)
        shortcutRegistrationFailed = !hotkey.sync(enabled: enabled, shortcut: shortcut,
                                                  storageKey: DefaultsKey.snippetLibraryShortcut)
        if !enabled { hide() }
        if isVisible { reloadSnippets() }
    }

    func suspend() {
        hotkey.unregister()
        hide()
    }

    var isVisible: Bool {
        panel?.isVisible == true
    }

    // MARK: - Content

    var sections: [TextSnippetSupport.LibrarySection] {
        TextSnippetSupport.librarySections(snippets, query: query)
    }

    var rows: [TextSnippet] {
        TextSnippetSupport.libraryRows(sections)
    }

    var selectedSnippet: TextSnippet? {
        guard let selectedID else { return nil }
        return rows.first { $0.id == selectedID }
    }

    /// Whether there is anything to put in the library at all, search aside;
    /// drives the empty state.
    var hasLibraryContent: Bool {
        !snippets.isEmpty
    }

    private func reloadSnippets() {
        snippets = TextSnippetSupport.decode(
            UserDefaults.standard.data(forKey: DefaultsKey.textSnippets))
        if selectedSnippet == nil { selectedID = rows.first?.id }
    }

    // MARK: - Presentation

    func toggle() {
        if isVisible {
            hide()
        } else {
            show()
        }
    }

    func show() {
        pendingHide?.cancel()
        pendingHide = nil
        let front = NSWorkspace.shared.frontmostApplication
        pasteTargetIsSelf = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        pasteTargetName = pasteTargetIsSelf ? nil : front?.localizedName
        reloadSnippets()
        let panel = ensurePanel()
        TextSnippetService.shared.setLibraryVisible(true)
        presentationID = UUID()
        query = ""
        selectedID = rows.first?.id
        status = nil
        position(panel)
        installMonitors(for: panel)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        panel.makeKey()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.13
            panel.animator().alphaValue = 1
        }
    }

    func hide() {
        pendingHide?.cancel()
        pendingHide = nil
        removeMonitors()
        panel?.orderOut(nil)
        TextSnippetService.shared.setLibraryVisible(false)
    }

    // MARK: - Selection

    func select(_ id: UUID) {
        selectedID = id
    }

    func moveSelection(by offset: Int) {
        let rows = rows
        guard !rows.isEmpty else { return }
        let current = rows.firstIndex { $0.id == selectedID } ?? 0
        let next = min(max(current + offset, 0), rows.count - 1)
        selectedID = rows[next].id
    }

    private func resetSelectionForQueryChange() {
        selectedID = rows.first?.id
        status = nil
    }

    // MARK: - Paste

    func insertSelection() {
        guard let snippet = selectedSnippet else { return }
        insert(snippet)
    }

    func insert(at index: Int) {
        let rows = rows
        guard rows.indices.contains(index) else { return }
        insert(rows[index])
    }

    /// Puts the snippet where the caret is in the frontmost app. Also the
    /// command bar's snippet rows.
    func insert(_ snippet: TextSnippet) {
        hide()
        // The panel never activates, so focus normally sits in the target
        // app. When Lusko itself is frontmost (its Settings window, for
        // example), the synthetic keys would land in our own fields.
        if NSWorkspace.shared.frontmostApplication?.processIdentifier
            == ProcessInfo.processInfo.processIdentifier {
            NSSound.beep()
            return
        }
        guard AXIsProcessTrusted() else {
            if promptedForAccessibility {
                NSSound.beep()
            } else {
                promptedForAccessibility = true
                Permissions.shared.requestAccessibility()
            }
            return
        }
        let clipboard = TextSnippetSupport.needsClipboard(snippet.replacement)
            ? NSPasteboard.general.string(forType: .string)
            : nil
        let text = TextSnippetSupport.expand(snippet.replacement,
                                             date: Date(),
                                             clipboard: clipboard)
        // A beat for the panel to leave the screen; the target app kept focus
        // (the panel never activates), so the caret is exactly where the user
        // left it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.postWhenModifiersReleased(text: text, attempt: 0)
        }
    }

    /// Typing while ⌘ (or any modifier of ⌘1/Enter) is still physically down
    /// turns every character into a shortcut in the target app, so wait for a
    /// clean keyboard first: every 15 ms for up to ~1.5 s, plus a settle beat
    /// (PastePlain's proven dance). Secure input means a password field:
    /// nothing may be typed there.
    private func postWhenModifiersReleased(text: String, attempt: Int) {
        let held = CGEventSource.flagsState(.combinedSessionState)
            .intersection([.maskCommand, .maskAlternate, .maskShift, .maskControl])
        // A modifier still pinned after ~1.5 s means the keyboard never came
        // clean; typing anyway would turn every character into a shortcut in
        // the target app. Give up audibly instead.
        if attempt >= 100 {
            NSSound.beep()
            return
        }
        guard held.isEmpty else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.015) { [weak self] in
                self?.postWhenModifiersReleased(text: text, attempt: attempt + 1)
            }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
            guard !IsSecureEventInputEnabled() else {
                NSSound.beep()
                return
            }
            // A paragraph or a long command goes in as one paste (the
            // clipboard is put back afterwards); short text is typed and
            // leaves the clipboard alone.
            if TextSnippetSupport.libraryPastes(text) {
                TransientPaste.shared.paste(text, didFail: { NSSound.beep() })
                return
            }
            TextSnippetService.postExpansion(deleteCount: 0,
                                             typedTrigger: "",
                                             text: text,
                                             trailingKeyCode: nil,
                                             trailingFlags: [])
        }
    }

    // MARK: - Copy

    func copySelection() {
        guard let snippet = selectedSnippet else { return }
        copy(snippet)
    }

    /// Puts the snippet's text, variables filled in, on the clipboard as a
    /// normal copy (clipboard history records it like any other), says so,
    /// and closes.
    func copy(_ snippet: TextSnippet) {
        let raw = snippet.replacement
        let needsClipboard = TextSnippetSupport.needsClipboard(raw)
        GeneralPasteboardAccess.shared.async({ () -> Bool in
            let pasteboard = NSPasteboard.general
            let clipboard = needsClipboard ? pasteboard.string(forType: .string) : nil
            let text = TextSnippetSupport.expand(raw, date: Date(), clipboard: clipboard)
            pasteboard.clearContents()
            return pasteboard.setString(text, forType: .string)
        }, then: { [weak self] copied in
            guard let self else { return }
            guard copied else {
                NSSound.beep()
                return
            }
            self.status = .copied
            self.hide(after: 0.45)
        })
    }

    private func hide(after delay: TimeInterval) {
        pendingHide?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        pendingHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // MARK: - Adding

    /// Saves the text on the clipboard as a new menu-only snippet and selects
    /// it, or selects the snippet that already holds that text.
    func addFromClipboard() {
        GeneralPasteboardAccess.shared.async(timeout: 1.0, { _ in
            TextSnippetSupport.savableClipboardText(NSPasteboard.general.string(forType: .string),
                                                    types: NSPasteboard.general.types?.map(\.rawValue) ?? [])
        }, then: { [weak self] text in
            self?.add(clipboardText: text ?? nil)
        })
    }

    private func add(clipboardText text: String?) {
        guard let text, TextSnippetSupport.addingText(text, to: []) != nil else {
            status = .clipboardHasNoText
            return
        }
        var outcome: (id: UUID, added: Bool)?
        let stored = TextSnippetSupport.update(key: DefaultsKey.textSnippets) { list in
            guard let result = TextSnippetSupport.addingText(text, to: list) else { return }
            list = result.snippets
            outcome = (result.id, result.added)
        }
        guard let stored, let outcome else {
            NSSound.beep()
            return
        }
        snippets = stored
        query = ""
        selectedID = outcome.id
        status = outcome.added ? .addedFromClipboard : .alreadySaved
        if outcome.added {
            NotificationCenter.default.post(name: TextSnippetSupport.didChangeNotification, object: nil)
        }
    }

    // MARK: - Settings

    func edit(_ snippet: TextSnippet) {
        openSettings(with: .edit(snippet.id))
    }

    func createSnippet() {
        openSettings(with: .new)
    }

    func openSettings(with request: EditorRequest? = nil) {
        hide()
        editorRequest = request
        SettingsRouter.shared.page = .textSnippets
        (NSApp.delegate as? AppDelegate)?.openSettingsWindow()
    }

    // MARK: - Panel

    /// Borderless panels refuse key status by default, and the library needs
    /// it for the search field, arrows and Esc.
    private final class KeyableLibraryPanel: OverlayPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let size = TextSnippetSupport.libraryDefaultSize
        let panel = KeyableLibraryPanel(contentRect: NSRect(origin: .zero, size: size),
                                        styleMask: [.borderless, .nonactivatingPanel, .resizable],
                                        backing: .buffered,
                                        defer: false)
        panel.title = AppInfo.name // LUSKO: rename, docs/lusko/BRANDING.md
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        // LUSKO: the rounded corners are fully transparent pixels, and left at its
        // default a window hands a press on those to whatever is under it, so the
        // corners never started a resize (the edges did). Set explicitly, the panel
        // takes every press inside its frame, corners included (as #3005 did for
        // the screenshot selection).
        panel.ignoresMouseEvents = false
        panel.hasShadow = true
        panel.minSize = TextSnippetSupport.libraryMinimumSize
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.delegate = self
        let host = NSHostingController(rootView: SnippetLibraryView())
        // The panel owns its size now (the user drags it); a hosting view that
        // sized the window to its content would undo every resize.
        host.sizingOptions = []
        panel.contentViewController = host
        panel.setContentSize(size)
        self.panel = panel
        return panel
    }

    /// Spotlight-style placement, same as the quick launcher: centered on the
    /// screen with the mouse, a bit above the middle, at the remembered size.
    private func position(_ panel: NSPanel) {
        let screen = NSScreen.pointerVisibleFrame
        let defaults = UserDefaults.standard
        let size = TextSnippetSupport.librarySize(
            savedWidth: defaults.double(forKey: DefaultsKey.snippetLibraryWidth),
            savedHeight: defaults.double(forKey: DefaultsKey.snippetLibraryHeight),
            visible: screen.size)
        let x = screen.midX - size.width / 2
        let y = screen.minY + (screen.height - size.height) * 0.62
        panel.setFrame(NSRect(x: max(screen.minX + 16, min(x, screen.maxX - size.width - 16)),
                              y: max(screen.minY + 16, y),
                              width: size.width,
                              height: size.height),
                       display: true,
                       animate: false)
        panel.invalidateShadow()
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        let minimum = TextSnippetSupport.libraryMinimumSize
        return NSSize(width: max(frameSize.width, minimum.width),
                      height: max(frameSize.height, minimum.height))
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard let panel else { return }
        let defaults = UserDefaults.standard
        defaults.set(Double(panel.frame.width), forKey: DefaultsKey.snippetLibraryWidth)
        defaults.set(Double(panel.frame.height), forKey: DefaultsKey.snippetLibraryHeight)
        panel.invalidateShadow()
    }

    // MARK: - Monitors

    private func installMonitors(for panel: NSPanel) {
        removeMonitors()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak panel] event in
            guard let self, let panel, event.window === panel else { return event }

            // While an input method is composing, Return confirms the
            // candidate, the arrows walk it and Esc drops it. The panel edits
            // through a field editor, so the marked range lives there; taking
            // those keys would leave the search field unusable in Chinese,
            // Japanese and Korean, so composition always wins.
            let editor = panel.firstResponder as? NSTextView
            if let editor, editor.hasMarkedText() {
                return event
            }

            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            switch Int(event.keyCode) {
            case kVK_Escape:
                self.hide()
                return nil
            case kVK_Return, kVK_ANSI_KeypadEnter:
                self.insertSelection()
                return nil
            case kVK_UpArrow:
                self.moveSelection(by: -1)
                return nil
            case kVK_DownArrow:
                self.moveSelection(by: 1)
                return nil
            case kVK_ANSI_C where modifiers == .command:
                // Text selected in the search field copies as usual; with
                // nothing selected there, ⌘C copies the snippet.
                if let editor, editor.selectedRange().length > 0 { return event }
                self.copySelection()
                return nil
            default:
                // Plain digits belong to the search text; only ⌘1…⌘9 insert
                // by position.
                if modifiers == .command,
                   let index = Self.digitIndex(for: event.keyCode) {
                    self.insert(at: index)
                    return nil
                }
                return event
            }
        }
        let mouseEvents: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: mouseEvents) { [weak self, weak panel] event in
            guard let self, let panel, panel.isVisible else { return event }
            if event.window !== panel, !Self.mouseIsInside(panel) {
                self.hide()
            }
            return event
        }
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: mouseEvents) { [weak self, weak panel] event in
            guard let self, let panel, panel.isVisible else { return }
            if event.windowNumber != panel.windowNumber, !Self.mouseIsInside(panel),
               // Every key on the Accessibility Keyboard is a click outside this
               // panel. Dismissing on those makes the panel impossible to type into.
               !AssistiveKeyboard.ownsCocoaPoint(NSEvent.mouseLocation) {
                self.hide()
            }
        }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self,
                  let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier != Bundle.main.bundleIdentifier,
                  app.bundleIdentifier != AssistiveKeyboard.bundleID
            else { return }
            self.hide()
        }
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
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
            self.activationObserver = nil
        }
    }

    private static func mouseIsInside(_ panel: NSPanel) -> Bool {
        panel.frame.insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation)
    }

    private static func digitIndex(for keyCode: UInt16) -> Int? {
        switch Int(keyCode) {
        case kVK_ANSI_1, kVK_ANSI_Keypad1: return 0
        case kVK_ANSI_2, kVK_ANSI_Keypad2: return 1
        case kVK_ANSI_3, kVK_ANSI_Keypad3: return 2
        case kVK_ANSI_4, kVK_ANSI_Keypad4: return 3
        case kVK_ANSI_5, kVK_ANSI_Keypad5: return 4
        case kVK_ANSI_6, kVK_ANSI_Keypad6: return 5
        case kVK_ANSI_7, kVK_ANSI_Keypad7: return 6
        case kVK_ANSI_8, kVK_ANSI_Keypad8: return 7
        case kVK_ANSI_9, kVK_ANSI_Keypad9: return 8
        default: return nil
        }
    }
}
