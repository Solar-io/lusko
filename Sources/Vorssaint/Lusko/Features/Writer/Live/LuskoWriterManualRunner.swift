// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-6 (docs/lusko/WPW-WRITER.md §5.3). APP-ONLY. One Manual press, from any door (the hotkey, Raycast's
// "Strike: Fix Text", AppleScript `writer fix`): note who is in front, ask the gate, then run the pure controller on its
// own worker queue so the main thread never waits on an app's Accessibility or on the clipboard.
//
//   * a HUD spinner appears if the pass is still running after 300 ms; Esc cancels it, and nothing is written;
//   * only one pass at a time (a second press answers "already fixing");
//   * every refusal and failure is shown in the HUD, because a silent hotkey looks broken. A fix or a "nothing to fix"
//     follows the "show a small note" setting.
//
// Only counts and codes ever leave this file, never the text.

import AppKit
import Carbon.HIToolbox

@MainActor
final class LuskoWriterManualRunner {
    private let service: LuskoWriterService
    private let queue = DispatchQueue(label: "cloud.noet.lusko.writer.manual", qos: .userInitiated)
    private let paste = LuskoWriterSystemPaste()
    private let spell = LuskoWriterMainThreadSpellChecker()
    private let ax = LuskoWriterAX(backend: LuskoWriterSystemAXBackend())
    private var hud: LuskoWriterHUD?
    private var running = false
    private var cancelled = CancelFlag()
    private var escMonitor: Any?
    private var spinner: DispatchWorkItem?

    private final class CancelFlag {
        private let lock = NSLock()
        private var value = false
        func set() { lock.withLock { value = true } }
        var isSet: Bool { lock.withLock { value } }
    }

    init(service: LuskoWriterService) {
        self.service = service
        let tap = service.tap
        paste.willPost = { tap.openSelfPostWindow() }
    }

    var isRunning: Bool { running }

    /// Runs one pass against whatever is in front now. `completion` is called on the main thread.
    /// `rewrite` true runs the Manual REWRITE (RW3: the sentences are rewritten, chunk by chunk) instead of the Manual fix.
    func run(rewrite: Bool = false, completion: @escaping (LuskoWriterManualOutcome) -> Void) {
        guard !running else { finish(.busy, hud: true, completion: completion, rewrite: rewrite); return }
        guard let app = NSWorkspace.shared.frontmostApplication, let bundleID = app.bundleIdentifier else {
            finish(.nothingToFix, hud: true, completion: completion, rewrite: rewrite)
            return
        }
        let pid = app.processIdentifier
        let settings = LuskoWriterSettings.load()
        let own = Bundle.main.bundleIdentifier ?? "cloud.noet.lusko"
        if pid == ProcessInfo.processInfo.processIdentifier {
            finish(.refused(LuskoWriterManualGate.ownProcessRefusal(enabled: settings.enabled, paused: service.paused)), hud: true,
                   completion: completion, rewrite: rewrite, bundleID: bundleID)
            return
        }
        if let refusal = LuskoWriterManualGate.check(
            bundleID: bundleID, settings: settings, paused: service.paused, secureInput: IsSecureEventInputEnabled(),
            ownWindowKey: false, autoDowngraded: service.capabilities.isDowngraded(bundleID), ownBundleID: own) {
            finish(.refused(refusal), hud: true, completion: completion, rewrite: rewrite, bundleID: bundleID)
            return
        }
        guard AXIsProcessTrusted() else {
            finish(.failed(.noAccess), hud: true, completion: completion, rewrite: rewrite, bundleID: bundleID)
            return
        }

        running = true
        cancelled = CancelFlag()
        let flag = cancelled
        let started = ProcessInfo.processInfo.systemUptime
        startEscMonitor(flag)
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            MainActor.assumeIsolated { self.showHUD(LuskoWriterStrings.hudManualWorking, LuskoWriterStrings.hudManualWorkingDetail, seconds: 10) }
        }
        spinner = work
        DispatchQueue.main.asyncAfter(deadline: .now() + LuskoWriterManualLimits.hudDelay, execute: work)

        let engine = service.engineForManual
        let routed = service.routedEngine
        let reverted = service.tap.ignoredWords
        let dictionary = service.dictionary.snapshot
        let capabilities = service.capabilities
        let ax = self.ax, paste = self.paste, spell = self.spell
        queue.async { [weak self] in
            let readyEngine: LuskoWriterCompleting? = routed.remoteActive ? routed : LuskoWriterManualRunner.readyEngine(engine, started: started)
            let field = LuskoWriterAXManualField(ax: ax, book: capabilities, bundleID: { bundleID },
                                                 frontmost: { NSWorkspace.shared.frontmostApplication?.processIdentifier })
            var env = LuskoWriterManualEnvironment(settings: settings, spell: spell, engine: readyEngine)
            env.dictionary = dictionary
            env.revertedWords = dictionary.revertedWords(session: reverted)
            env.isCancelled = { flag.isSet }
            if rewrite {
                // The profile the app aims at; Improve when none is usable, so the manual rewrite always has a profile to run.
                let profile = LuskoWriterProfileResolution.resolve(forApp: bundleID, in: LuskoWriterService.writerDirectory)
                    ?? LuskoWriterProfile.builtInProfiles().first { $0.builtIn == "improve" }!
                let words = Set(dictionary.words)
                env.rewrite = { text in
                    LuskoWriterManualRewrite.rewrite(text, profile: profile, engine: readyEngine, dictionaryWords: words, isCancelled: { flag.isSet })
                }
                if settings.rewritePreview { env.confirm = { text in LuskoWriterManualRunner.confirmReplace(text) } }
            }
            let controller = LuskoWriterManualController(field: field, paste: paste, env: env)
            let outcome = controller.run(bundleID: bundleID, pid: pid, started: started)
            let trace = controller.trace
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.running = false
                    self.stopEscMonitor()
                    self.spinner?.cancel()
                    self.spinner = nil
                    self.finish(outcome, hud: true, completion: completion, settings: settings, rewrite: rewrite, bundleID: bundleID,
                                trace: trace)
                }
            }
        }
    }

    /// RW3: "preview first". Shows the rewritten text and waits for the person (main thread); Replace writes it, anything else writes nothing.
    nonisolated private static func confirmReplace(_ text: String) -> Bool {
        DispatchQueue.main.sync {
            MainActor.assumeIsolated {
                let alert = NSAlert()
                alert.messageText = LuskoWriterStrings.rewritePreviewTitle
                alert.informativeText = text
                alert.addButton(withTitle: LuskoWriterStrings.rewritePreviewReplace)
                alert.addButton(withTitle: LuskoWriterStrings.rewritePreviewCancel)
                return alert.runModal() == .alertFirstButtonReturn
            }
        }
    }

    /// Starts a cold engine and gives it a short while: the Manual body pass is worth a second's wait, a cold
    /// start is under two seconds, and the 3 s budget keeps counting meanwhile.
    nonisolated private static func readyEngine(_ engine: LuskoWriterEngineProcess?, started: TimeInterval) -> LuskoWriterCompleting? {
        guard let engine, engine.isAvailable else { return nil }
        if engine.isReady { return engine }
        engine.prewarm()
        let limit = min(1.0, LuskoWriterManualLimits.modelBudget / 2)
        while ProcessInfo.processInfo.systemUptime - started < limit {
            if engine.isReady { return engine }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return engine.isReady ? engine : nil
    }

    // MARK: Esc

    private func startEscMonitor(_ flag: CancelFlag) {
        escMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { event in
            if Int(event.keyCode) == LuskoWriterKeyCode.escape { flag.set() }
        }
    }

    private func stopEscMonitor() {
        if let escMonitor { NSEvent.removeMonitor(escMonitor) }
        escMonitor = nil
    }

    // MARK: HUD

    private func finish(_ outcome: LuskoWriterManualOutcome, hud wantsHUD: Bool,
                        completion: @escaping (LuskoWriterManualOutcome) -> Void, settings: LuskoWriterSettings? = nil,
                        rewrite: Bool, bundleID: String? = nil, trace: LuskoWriterManualTrace = LuskoWriterManualTrace()) {
        service.recordManual(LuskoWriterManualRecord(at: Date(), rewrite: rewrite, bundleID: bundleID, outcome: outcome, trace: trace))
        if wantsHUD { present(outcome, settings: settings ?? LuskoWriterSettings.load()) }
        completion(outcome)
    }

    private func present(_ outcome: LuskoWriterManualOutcome, settings: LuskoWriterSettings) {
        // Design section 3.2: "Nothing to fix" (checkmark) only for a clean pass; a refusal or failure says what happened (orange).
        guard let content = LuskoWriterHUDContent.manual(outcome, noteSetting: settings.hud) else {
            hud?.hide()
            return
        }
        if hud == nil { hud = LuskoWriterHUD() }
        hud?.show(content, anchorAX: nil)
    }

    private func showHUD(_ title: String, _ detail: String, seconds: TimeInterval) {
        if hud == nil { hud = LuskoWriterHUD() }
        hud?.show(title: title, detail: detail, seconds: seconds)
    }
}
