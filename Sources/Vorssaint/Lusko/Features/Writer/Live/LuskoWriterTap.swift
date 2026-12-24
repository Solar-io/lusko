// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-4 (docs/lusko/WPW-WRITER.md §3, §4.1, §6.4). APP-ONLY. Strike's key tap: the pattern of
// `TextSnippetService` (a dedicated thread, re-enable after a system disable, buffer reset on click / app switch,
// secure input skipped) copied into our own file so the upstream file is not edited.
//
// The brain (shadow buffer, hold machine, undo book) lives in the test-linked `LuskoWriterTapCore`; this subclass owns the system
// parts: the CGEvent tap, the AppKit observers and the status file, and decodes each event for `process`.
//
// Every key is reduced to a `LuskoWriterKeyEvent` and fed to the pure `LuskoWriterInput.handle`, which maintains the
// shadow buffer and computes the Return facts. The callback never blocks. It returns an event untouched EXCEPT on
// three paths (WPW-5), each ending in the event being delivered or deliberately handed back:
//   * T1 hold: an unmodified Return that Strike may fix is swallowed, and keys typed while it is held are queued; the
//     Return and then the queued keys are replayed, in order, by `releaseHold` (a 250 ms watchdog in the flow makes
//     delivery unconditional). The matching key-ups are swallowed too so the app never sees a stray one.
//   * Cmd-Z right after one of Strike's own fixes is swallowed and turned into the revert (LuskoWriterUndo).
// A key Strike posted itself is never held, queued or swallowed.
//
// The tap does nothing at all when Strike is off or paused (the service does not even create it), and nothing is
// buffered under secure input, in an Off/Manual app, or while an input method is selected.

import AppKit
import Carbon.HIToolbox
import ApplicationServices
import CoreGraphics

final class LuskoWriterTap: LuskoWriterTapCore {
    private let statusURL: URL?
    private let statusQueue = DispatchQueue(label: "Lusko Writer tap status", qos: .utility)
    private var statusTimer: DispatchSourceTimer?
    private var heartbeatTimer: DispatchSourceTimer?

    // MARK: tap lifecycle (the TextSnippetService pattern)

    private let tapLifecycleLock = NSLock()
    private var tap: CFMachPort?
    private var tapRunLoop: CFRunLoop?
    private var tapThread: Thread?
    private var shouldStopTapThread = false
    private var pendingTapRestart = false
    private var observers: [(center: NotificationCenter, token: NSObjectProtocol)] = []
    private var inputSourceObserver: NSObjectProtocol?
    /// Main thread only: watches the frontmost app for a new window or a new focused field (see `watchFocus`).
    private var focusObserver: AXObserver?

    init(book: LuskoWriterCapabilityBook, statusURL: URL?) {
        self.statusURL = statusURL
        super.init(book: book, replayer: LuskoWriterKeyReplayer())
        lookAtFocusOffTheTapThread()
    }

    var isRunning: Bool { tapLifecycleLock.withLock { tap != nil } }

    /// Recorded on every feature sync, whether or not a tap could be created.
    func recordSync(wanted: Bool, accessibilityTrusted: Bool) {
        recordSyncState(wanted: wanted, accessibilityTrusted: accessibilityTrusted)
        writeStatus()
    }


    func start() {
        let thread = tapLifecycleLock.withLock { () -> Thread? in
            if tapThread != nil {
                if shouldStopTapThread { pendingTapRestart = true }
                return nil
            }
            shouldStopTapThread = false
            pendingTapRestart = false
            let thread = Thread { [weak self] in self?.runEventTap() }
            thread.name = "Lusko Writer Input"
            thread.qualityOfService = .userInteractive
            tapThread = thread
            return thread
        }
        thread?.start()
    }

    func stop() {
        let snapshot = tapLifecycleLock.withLock { () -> (runLoop: CFRunLoop?, tap: CFMachPort?, threadExists: Bool) in
            shouldStopTapThread = true
            pendingTapRestart = false
            return (tapRunLoop, tap, tapThread != nil)
        }
        if let tap = snapshot.tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let runLoop = snapshot.runLoop {
            CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue) { CFRunLoopStop(runLoop) }
            CFRunLoopWakeUp(runLoop)
        } else if !snapshot.threadExists {
            tapLifecycleLock.withLock {
                shouldStopTapThread = false
                tapThread = nil
            }
        }
        removeObservers()
        tapStopped()
        stopStatusTimer()
        writeStatus()
    }

    private func runEventTap() {
        autoreleasepool {
            let runLoop = CFRunLoopGetCurrent()
            tapLifecycleLock.withLock { tapRunLoop = runLoop }
            guard !tapLifecycleLock.withLock({ shouldStopTapThread }) else {
                if clearEventTapThread() { startOnMain() }
                return
            }

            let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue)
                | (1 << CGEventType.keyUp.rawValue)
                | (1 << CGEventType.leftMouseDown.rawValue)
                | (1 << CGEventType.rightMouseDown.rawValue)
            guard let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: mask,
                callback: { _, type, event, userInfo in
                    guard let userInfo else { return Unmanaged.passUnretained(event) }
                    let service = Unmanaged<LuskoWriterTap>.fromOpaque(userInfo).takeUnretainedValue()
                    return service.handle(type: type, event: event)
                },
                userInfo: Unmanaged.passUnretained(self).toOpaque()
            ) else {
                _ = clearEventTapThread()
                return
            }

            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            tapLifecycleLock.withLock { self.tap = tap }
            CFRunLoopAddSource(runLoop, source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            DispatchQueue.main.async { [weak self] in self?.tapDidStart(tap) }

            if tapLifecycleLock.withLock({ shouldStopTapThread }) {
                CGEvent.tapEnable(tap: tap, enable: false)
            } else {
                CFRunLoopRun()
            }

            CGEvent.tapEnable(tap: tap, enable: false)
            CFRunLoopRemoveSource(runLoop, source, .commonModes)
            CFMachPortInvalidate(tap)
            if clearEventTapThread() { startOnMain() }
        }
    }

    private func clearEventTapThread() -> Bool {
        tapLifecycleLock.withLock {
            let shouldRestart = pendingTapRestart
            tap = nil
            tapRunLoop = nil
            tapThread = nil
            shouldStopTapThread = false
            pendingTapRestart = false
            return shouldRestart
        }
    }

    private func startOnMain() { DispatchQueue.main.async { [weak self] in self?.start() } }

    // MARK: observers (main thread) mirror what the tap thread must not ask AppKit for

    private func tapDidStart(_ startedTap: CFMachPort) {
        let active = tapLifecycleLock.withLock { tap === startedTap && !shouldStopTapThread }
        guard active, observers.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append((workspace, workspace.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            // Pressing a key on the Accessibility Keyboard is typing into the app you were already in.
            if app?.bundleIdentifier == AssistiveKeyboard.bundleID { return }
            self?.frontmostChanged(app)
        }))
        let center = NotificationCenter.default
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                // On resign the old key window is still set for this turn of the run loop.
                DispatchQueue.main.async { self?.refreshOwnWindowKey() }
            }))
        }
        inputSourceObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil, queue: .main
        ) { [weak self] _ in self?.refreshInputSource() }
        frontmostChanged(NSWorkspace.shared.frontmostApplication)
        refreshOwnWindowKey()
        refreshInputSource()
        lock.withLock { stats.running = true }
        startStatusTimer()
        writeStatus()
    }

    private func removeObservers() {
        for entry in observers { entry.center.removeObserver(entry.token) }
        observers.removeAll()
        dropFocusObserver()
        if let inputSourceObserver {
            DistributedNotificationCenter.default().removeObserver(inputSourceObserver)
            self.inputSourceObserver = nil
        }
    }
    private func frontmostChanged(_ app: NSRunningApplication?) {
        setFrontmost(bundleID: app?.bundleIdentifier ?? "", pid: app?.processIdentifier ?? 0)
        watchFocus(of: app)
    }

    /// A new document, window or focused field in the same app (File > New from the menu, a script, the app itself) fires none of
    /// the resets a key or a click does, yet whatever was typed before belongs to another field. The frontmost app's focus
    /// notifications clear the buffer. Main thread. Nothing here reads text.
    private static let focusNotifications = [kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification,
                                             kAXFocusedUIElementChangedNotification]

    /// STEP 2: an app that is still launching can refuse the registration, and then no focus notification would ever arrive for its whole run.
    /// The refusal is no longer ignored: it is retried (three more times, 250 ms apart). The word-boundary session check (`reconcileSession`)
    /// does not depend on this observer at all; this only makes the earlier reset arrive when the app allows it.
    private func watchFocus(of app: NSRunningApplication?, attempt: Int = 0) {
        dropFocusObserver()
        guard let app, AXIsProcessTrusted() else { return }
        let pid = app.processIdentifier
        var created: AXObserver?
        let callback: AXObserverCallback = { _, _, _, refcon in
            guard let refcon else { return }
            Unmanaged<LuskoWriterTap>.fromOpaque(refcon).takeUnretainedValue().noteFocusChanged()
        }
        guard AXObserverCreate(pid, callback, &created) == .success, let observer = created else { return }
        let element = AXUIElementCreateApplication(pid)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        var refused = false
        for name in Self.focusNotifications {
            let result = AXObserverAddNotification(observer, element, name as CFString, refcon)
            // `notificationAlreadyRegistered` is success; `cannotComplete` / `notImplemented` while the app starts up are retried.
            if result != .success && result != .notificationAlreadyRegistered { refused = true }
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        focusObserver = observer
        if refused, attempt < 3 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
                self.watchFocus(of: NSWorkspace.shared.frontmostApplication, attempt: attempt + 1)
            }
        }
    }

    private func dropFocusObserver() {
        guard let observer = focusObserver else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        focusObserver = nil
    }

    private func refreshOwnWindowKey() {
        setOwnWindowKey(NSApp.keyWindow != nil)
    }

    /// TIS is main-thread only. A non-ASCII-capable source (an input method, or another script's layout) means
    /// composition may be in progress: Strike does not buffer, and a Return is not its to take (§5.6).
    private func refreshInputSource() {
        var active = false
        if let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
           let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsASCIICapable) {
            active = !CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(raw).takeUnretainedValue())
        }
        setInputMethodActive(active)
    }

    /// A key is Strike's own only by this launch's marker, the window server's word that this process posted it, or the shared marker while
    /// Strike is posting right now (`LuskoWriterOwnKey`). Another copy of the app posting with the shared marker is a stranger's typing.
    private func isOurs(_ event: CGEvent) -> Bool {
        let selfPosting = lock.withLock { clock() < selfPostUntil }
        return LuskoWriterOwnKey.isOurs(sourceProcessID: event.getIntegerValueField(.eventSourceUnixProcessID),
                                        userData: event.getIntegerValueField(.eventSourceUserData),
                                        ownProcessID: Int64(getpid()), ownMarker: LuskoWriterKeyReplayer.ownMarker, selfPosting: selfPosting)
    }

    // MARK: the callback (decodes the system event; the brain is `LuskoWriterTapCore.process`)


    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            let currentTap = tapLifecycleLock.withLock { shouldStopTapThread ? nil : tap }
            // A disable that arrives after stop() asked for it is Strike's own doing (pause, Strike off), not the system
            // taking the tap away, so it must not count against the soak.
            if LuskoWriterTapStatus.countsAsSystemDisable(tapHeld: currentTap != nil) {
                lock.withLock {
                    if type == .tapDisabledByTimeout { stats.disabledByTimeout += 1 } else { stats.disabledByUserInput += 1 }
                }
            }
            let recovery = SessionActivitySupport.disabledTapRecovery(
                tapHeld: currentTap != nil,
                tapShouldRun: SessionActivity.shared.isActive && AXIsProcessTrusted())
            switch recovery {
            case .rearm:
                if let currentTap { CGEvent.tapEnable(tap: currentTap, enable: true) }
                lock.withLock { stats.rearmed += 1 }
            case .tearDown:
                DispatchQueue.main.async { LuskoWriterFeature.sync() }
            case .leaveStopped:
                break
            }
            writeStatus()
            return Unmanaged.passUnretained(event)
        }

        let pass = Unmanaged.passUnretained(event)
        var input = LuskoWriterRawInput(kind: .keyDown)
        switch type {
        case .keyUp:
            // A key-up whose key-down Strike swallowed is swallowed too; Strike's own key-ups always pass.
            let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
            return processKeyUp(keyCode: code, postedByUs: isOurs(event)) ? nil : pass
        case .leftMouseDown, .rightMouseDown:
            // A click on the Accessibility Keyboard types a key and leaves the caret where it was.
            if AssistiveKeyboard.ownsPoint(event.location) { return pass }
            input.kind = .mouseDown
        case .keyDown:
            var key = LuskoWriterKeyEvent()
            key.keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
            key.command = event.flags.contains(.maskCommand)
            key.control = event.flags.contains(.maskControl)
            key.shift = event.flags.contains(.maskShift)
            key.option = event.flags.contains(.maskAlternate)
            key.postedByUs = isOurs(event)
            var length = 0
            var characters = [UniChar](repeating: 0, count: 8)
            event.keyboardGetUnicodeString(maxStringLength: 8, actualStringLength: &length, unicodeString: &characters)
            if length > 0 { key.characters = String(utf16CodeUnits: characters, count: length) }
            input.key = key
        default:
            return pass
        }
        input.flags = LuskoWriterTapCore.replayableFlags(event.flags.rawValue)
        return process(input, secure: IsSecureEventInputEnabled()) ? nil : pass
    }


    // MARK: status file (counts only)

    private func startStatusTimer() {
        guard statusTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: statusQueue)
        timer.schedule(deadline: .now() + 10, repeating: 10)
        timer.setEventHandler { [weak self] in self?.writeStatusNow() }
        timer.resume()
        statusTimer = timer
        // Heartbeat: the system can disable a tap without telling it (no `tapDisabledBy...` event reaches the callback if it is stuck).
        // Every two seconds an enabled tap is checked and switched back on, and each rescue is counted in the status file.
        let beat = DispatchSource.makeTimerSource(queue: statusQueue)
        beat.schedule(deadline: .now() + 2, repeating: 2)
        beat.setEventHandler { [weak self] in
            guard let self, let held = self.tapLifecycleLock.withLock({ self.shouldStopTapThread ? nil : self.tap }) else { return }
            if !CGEvent.tapIsEnabled(tap: held) {
                CGEvent.tapEnable(tap: held, enable: true)
                self.lock.withLock { self.stats.heartbeatRearms += 1 }
            }
        }
        beat.resume()
        heartbeatTimer = beat
    }

    private func stopStatusTimer() {
        statusTimer?.cancel()
        statusTimer = nil
        heartbeatTimer?.cancel()
        heartbeatTimer = nil
    }

    private func writeStatus() { statusQueue.async { [weak self] in self?.writeStatusNow() } }

    private func writeStatusNow() {
        guard let statusURL else { return }
        var snapshot = lock.withLock { stats }
        snapshot.updatedAt = Date().timeIntervalSince1970
        snapshot.running = tapLifecycleLock.withLock { LuskoWriterTapStatus.running(tapHeld: tap != nil, stopRequested: shouldStopTapThread) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(snapshot) else { return }
        try? FileManager.default.createDirectory(at: statusURL.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        try? data.write(to: statusURL, options: .atomic)
    }
}