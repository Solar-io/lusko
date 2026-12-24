// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Lusko noticed: the live half. APP-ONLY. A LISTEN-ONLY key tap (it can never hold back or swallow a key) and a once a
// second look at the clipboard's change count, each only while its switch is on. The tap runs on the main run loop:
// nothing waits for a listen-only tap, and there it can ask which app and which window have the keys. Folders are
// watched with FSEvents while moved files are noticed or a move rule exists.

import AppKit
import Carbon.HIToolbox

extension LuskoNoticedFeature {
    static func sync() {
        MainActor.assumeIsolated { LuskoNoticedService.shared.sync() }
    }
}

@MainActor
final class LuskoNoticedService {
    static let shared = LuskoNoticedService()

    let model = LuskoNoticedModel()

    private var folderWatchers: [String: LuskoRuleFolderWatcher] = [:]
    private var lookAgain: DispatchWorkItem?
    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var line = LuskoNoticedLine()
    private var timer: Timer?
    private var changeCount = -1
    private var reading = false
    private var frontApps = LuskoNoticedFrontApps()
    private var activationObserver: NSObjectProtocol?
    private var snippetObservers: [NSObjectProtocol] = []

    private init() {
        SessionActivity.shared.onChange { [weak self] _ in
            MainActor.assumeIsolated { self?.sync() }
        }
    }

    // MARK: On and off

    func sync() {
        let installed = AppFeature.noticed.isAvailable
        let active = installed && SessionActivity.shared.isActive
        let typed = active && LuskoNoticedDefaults.isWatching(.typed) && AXIsProcessTrusted()
        let copied = active && LuskoNoticedDefaults.isWatching(.copied)
        if installed { observeSnippets() } else { stopObservingSnippets() }
        if typed || copied { observeApps() } else { stopObservingApps() }
        if typed { startTap() } else { stopTap() }
        if copied { startPasteboard() } else { stopPasteboard() }
        model.reconcile()
        watchFolders(active ? model.watchedFolders : [])
    }

    // MARK: Moved files

    private func watchFolders(_ folders: [String]) {
        for (path, watcher) in folderWatchers where !folders.contains(path) {
            watcher.stop()
            folderWatchers[path] = nil
        }
        for path in folders where folderWatchers[path] == nil {
            let watcher = LuskoRuleFolderWatcher(path: path, queue: .main, onEvent: { [weak self] in
                MainActor.assumeIsolated { self?.lookAtFolders() }
            })
            if watcher.start() { folderWatchers[path] = watcher }
        }
        if folderWatchers.isEmpty {
            lookAgain?.cancel()
            model.forgetListings()
        }
        lookAtFolders()
    }

    private func lookAtFolders() {
        guard !folderWatchers.isEmpty else { return }
        lookAgain?.cancel()
        if model.lookAtFolders() {
            let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.lookAtFolders() } }
            lookAgain = work
            DispatchQueue.main.asyncAfter(deadline: .now() + LuskoRuleSafety.settleSeconds + 1, execute: work)
        }
        announce()
    }

    private func announce() {
        let words = LuskoNoticedStrings.current
        if let suggestion = model.takeAnnouncement(secureInput: IsSecureEventInputEnabled()) {
            Notifier.postNoticed(title: words.noticeTitle, body: words.notice(suggestion))
        }
        if let waiting = model.takeWaitingAnnouncement(secureInput: IsSecureEventInputEnabled()) {
            Notifier.postNoticed(title: words.noticeTitle, body: words.ask(waiting))
        }
    }

    private func observeSnippets() {
        guard snippetObservers.isEmpty else { return }
        for name in [TextSnippetSupport.didChangeNotification, UserDefaults.didChangeNotification] {
            snippetObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.model.reconcile() }
            })
        }
    }

    private func stopObservingSnippets() {
        snippetObservers.forEach(NotificationCenter.default.removeObserver)
        snippetObservers = []
    }

    private func observeApps() {
        guard activationObserver == nil else { return }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated { self?.activated(app) }
        }
    }

    private func stopObservingApps() {
        guard let activationObserver else { return }
        NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
        self.activationObserver = nil
        frontApps = LuskoNoticedFrontApps()
    }

    private func activated(_ app: String?) {
        frontApps.activated(app)
        // The Accessibility Keyboard coming forward is not leaving the app.
        guard app != AssistiveKeyboard.bundleID else { return }
        if let finished = line.finish() { take(finished.text, from: .typed, app: finished.app) }
    }

    // MARK: Typing

    private func startTap() {
        guard tap == nil else { return }
        let mask: CGEventMask = [CGEventType.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
            .reduce(0) { $0 | 1 << $1.rawValue }
        guard let made = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly, eventsOfInterest: mask,
            callback: { _, type, event, info in
                if let info {
                    let service = Unmanaged<LuskoNoticedService>.fromOpaque(info).takeUnretainedValue()
                    MainActor.assumeIsolated { service.handle(type, event) }
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        tap = made
        tapSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, made, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), tapSource, .commonModes)
        CGEvent.tapEnable(tap: made, enable: true)
    }

    private func stopTap() {
        line.clear()
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        CFMachPortInvalidate(tap)
        self.tap = nil
        tapSource = nil
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            line.clear()
            if let tap, AXIsProcessTrusted() { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        guard type == .keyDown else {
            if !AssistiveKeyboard.ownsPoint(event.location) { line.clear() }
            return
        }
        var length = 0
        var units = [UniChar](repeating: 0, count: 4)
        event.keyboardGetUnicodeString(maxStringLength: 4, actualStringLength: &length, unicodeString: &units)
        let input = LuskoNoticedLine.input(
            keyCode: Int(event.getIntegerValueField(.keyboardEventKeycode)),
            characters: String(utf16CodeUnits: units, count: length),
            command: event.flags.contains(.maskCommand), control: event.flags.contains(.maskControl),
            option: event.flags.contains(.maskAlternate), own: OwnKeyEvent.isPosted(event),
            snippetTyping: event.getIntegerValueField(.eventSourceUserData) == OwnKeyEvent.textSnippetMarker)
        let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        // A key window of our own takes the keys even while another app stays in front (command bar, scratchpad).
        let blocked = IsSecureEventInputEnabled() || NSApp.keyWindow != nil
            || LuskoNoticedRules.isExcluded(app, added: LuskoNoticedDefaults.neverLookedAt())
        // A password field is not always under secure input.
        if let finished = line.take(input, app: app, blocked: blocked || (input.asksAboutField && Self.fieldIsOffLimits())) {
            take(finished.text, from: .typed, app: finished.app)
        }
    }

    /// A password field, or a field of an app never looked at: its floating panel takes the keys while another app stays in front.
    private static func fieldIsOffLimits() -> Bool {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.1)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return false }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.1)
        var pid: pid_t = 0
        if AXUIElementGetPid(element, &pid) == .success,
           LuskoNoticedRules.isExcluded(NSRunningApplication(processIdentifier: pid)?.bundleIdentifier,
                                        added: LuskoNoticedDefaults.neverLookedAt()) { return true }
        var subrole: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole) == .success else { return false }
        return (subrole as? String) == kAXSecureTextFieldSubrole
    }

    // MARK: Copying

    private func startPasteboard() {
        guard timer == nil else { return }
        LuskoFrontAppWatch.shared.start()  // looks at the focused element's owner: a covered app's panel
        // What is already there was not copied while we were watching.
        changeCount = -1
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        look()
    }

    private func stopPasteboard() {
        timer?.invalidate()
        timer = nil
    }

    private struct Copy {
        let changeCount: Int
        var text: String?
        var writer: String?
        var sourceURL: String?
    }

    private func look() {
        guard !reading else { return }
        reading = true
        let since = changeCount
        let ownBundleID = Bundle.main.bundleIdentifier
        GeneralPasteboardAccess.shared.async(timeout: 1.0, { _ -> Copy? in
            let pasteboard = NSPasteboard.general
            var copy = Copy(changeCount: pasteboard.changeCount)
            guard since >= 0, copy.changeCount != since else { return copy }
            let types = pasteboard.types?.map(\.rawValue) ?? []
            let writer = pasteboard.string(forType: .source)
            // Files, what came from another device and Lusko's own writes are not someone copying text here.
            guard !types.contains("public.file-url"), !types.contains("com.apple.is-remote-clipboard"),
                  writer != ownBundleID,
                  !LuskoNoticedRules.isExcluded(writer, added: LuskoNoticedDefaults.neverLookedAt())
            else { return copy }
            copy.writer = writer
            copy.sourceURL = pasteboard.string(forType: .luskoSourceURL)
            // Nil for anything marked concealed or transient.
            copy.text = TextSnippetSupport.savableClipboardText(pasteboard.string(forType: .string), types: types)
            return copy
        }, then: { [weak self] copy in
            MainActor.assumeIsolated { self?.looked(copy) }
        })
    }

    private func looked(_ copy: Copy?) {
        reading = false
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        // A read that timed out leaves the copy for the next look, and the apps that were front with it.
        guard let copy, timer != nil else { return frontApps.activated(front) }
        let apps = frontApps.take(front: front)
        changeCount = copy.changeCount
        guard let text = copy.text, NSApp.keyWindow == nil,
              !LuskoNeverLearn.refusesCopy(declaredSource: copy.writer,
                                           frontApps: Set(apps.compactMap { $0 }).union(LuskoFrontAppWatch.shared.recentFocused()),
                                           sourceURL: copy.sourceURL) else { return }
        // Any excluded app that had the screen since the last look may be the one that copied.
        let added = LuskoNoticedDefaults.neverLookedAt()
        let excluded = apps.first { LuskoNoticedRules.isExcluded($0, added: added) }
        take(text, from: .copied, app: excluded ?? front)
    }

    // MARK: Offering

    private func take(_ text: String, from source: LuskoNoticedSource, app: String?) {
        model.noticed(text, source: source, app: app, secureInput: IsSecureEventInputEnabled())
        // Also the retry for one that was due while secure input was on.
        announce()
    }

    /// A move rule is made at once. A snippet opens ready to save; Text snippets is switched on only if the person agrees.
    func make(_ suggestion: LuskoNoticedSuggestion) {
        if case .moveRule = suggestion.offer {
            model.makeRule(suggestion)
            sync()
            return
        }
        let on = AppFeature.textSnippets.isAvailable && UserDefaults.standard.bool(forKey: DefaultsKey.textSnippetsEnabled)
        if !on {
            let words = LuskoNoticedStrings.current
            let alert = NSAlert()
            alert.messageText = words.snippetsOffTitle
            alert.informativeText = words.snippetsOffMessage
            alert.addButton(withTitle: words.turnOn)
            alert.addButton(withTitle: words.cancel)
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            UserDefaults.standard.set(true, forKey: DefaultsKey.textSnippetsEnabled)
            if AppFeature.textSnippets.isAvailable {
                FeatureRuntime.shared.sync([.textSnippets])
            } else {
                FeatureRuntime.shared.setAvailable([.textSnippets], true)
            }
        }
        SnippetLibraryService.shared.openSettings(with: .prefilled(model.draft(for: suggestion)))
    }
}
