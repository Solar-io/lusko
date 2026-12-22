// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Ask AI's runtime. APP-ONLY. `start()` reads the selection in the app in front, off the main thread, then opens the card at the pointer.
// The Command Bar hands over its own text (`runFromCommandBar`), and the menu bar row starts on the app that was in front before the menu
// opened (`startFromMenu`). The card's buttons call `choose`, `replace`, `copy` and `close`. Everything that can send text goes through
// `LuskoAskAIRun.run`, which asks the shared gate; this file only gathers facts and presents the answer. Neither the selection nor the
// answer is logged or kept: the card holds them while it is open, and `close()` drops them.
//
// Reading: Accessibility first. An app that reports no selection gets a copy with the person's clipboard put back at once, and that copy
// stays out of Lusko's clipboard history. A password field, a password manager or a Lusko window is refused before any text is read.
// The password check itself is pure (`LuskoAskAIPasswordCheck`): this file only reads the element and reports what it saw.

import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation

/// One text field of another app, kept only to tell whether the cursor is still in it. It is a reference: no text is held.
struct LuskoAskAIField: @unchecked Sendable {
    let element: AXUIElement

    /// Nil when either field is unknown.
    static func same(_ one: LuskoAskAIField?, _ other: LuskoAskAIField?) -> Bool? {
        guard let one, let other else { return nil }
        return CFEqual(one.element, other.element)
    }
}

/// The facts about the focused element of one app, read through Accessibility. Blocking: never call these on the main thread.
enum LuskoAskAIAccessibility {
    /// What the focused element is, its subrole or its error, read once with one messaging timeout.
    static func outcome(pid: pid_t, timeout: Float) -> LuskoAskAIAXOutcome {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        var focused: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused)
        guard status == .success else { return map(status) }
        guard let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return .noValue }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, timeout)
        var subrole: CFTypeRef?
        let subStatus = AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole)
        guard subStatus == .success else { return map(subStatus) }
        return .value(subrole: subrole as? String)
    }

    private static func map(_ status: AXError) -> LuskoAskAIAXOutcome {
        switch status {
        case .noValue, .attributeUnsupported: return .noValue
        case .cannotComplete: return .cannotComplete
        default: return .other
        }
    }

    /// The password verdict: secure event input, then the focused element, with one retry on a timeout or no value.
    static func passwordVerdict(pid: pid_t) -> LuskoAskAIPasswordCheck.Verdict {
        if IsSecureEventInputEnabled() { return .password }
        var outcomes: [LuskoAskAIAXOutcome] = []
        for timeout in LuskoAskAIPasswordCheck.timeouts {
            let seen = outcome(pid: pid, timeout: timeout)
            outcomes.append(seen)
            if LuskoAskAIPasswordCheck.settled(seen) { break }
            // An app that has just come to the front may name its focused element, and turn secure input on, a moment later.
            if seen == .noValue, timeout == LuskoAskAIPasswordCheck.timeouts.first { Thread.sleep(forTimeInterval: 0.25) }
        }
        return IsSecureEventInputEnabled() ? .password : LuskoAskAIPasswordCheck.verdict(of: outcomes)
    }

    /// The focused element itself, nil when the app names none or does not answer in time.
    static func field(pid: pid_t) -> LuskoAskAIField? {
        guard pid > 0 else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, LuskoAskAIPasswordCheck.timeouts[0])
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        return LuskoAskAIField(element: focused as! AXUIElement)
    }

    /// The focus kind for Replace: the element's role and the strings that name it, through the pure classifier. A read that did not
    /// finish is tried once more with the longer timeout, like the password check, so a slow editor is not mistaken for an unknown one.
    static func focus(pid: pid_t) -> LuskoAskAIFocus {
        var focus = LuskoAskAIFocus.unknown
        for timeout in LuskoAskAIPasswordCheck.timeouts {
            let read = readFocus(pid: pid, timeout: timeout)
            focus = read.focus
            if focus != .unknown || !read.unanswered { break }
        }
        return focus
    }

    private static func readFocus(pid: pid_t, timeout: Float) -> (focus: LuskoAskAIFocus, unanswered: Bool) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        var focused: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused)
        guard status == .success, let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else {
            return (.unknown, status != .success && map(status) != .noValue)
        }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, timeout)
        var unanswered = false
        func text(_ attribute: String) -> String? {
            var value: CFTypeRef?
            let status = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
            guard status == .success else {
                if map(status) != .noValue { unanswered = true }
                return nil
            }
            return value as? String
        }
        let role = text(kAXRoleAttribute as String)
        let descriptions = [
            text(kAXDescriptionAttribute as String), text(kAXHelpAttribute as String),
            text(kAXRoleDescriptionAttribute as String), text(kAXTitleAttribute as String),
        ]
        return (LuskoAskAIReplaceRule.focus(role: role, descriptions: descriptions, unanswered: unanswered), unanswered)
    }
}

/// The selection in one app, read on a background thread (Accessibility, then the copy fallback). Blocking: never call it on the main thread.
enum LuskoAskAISelectionReader {
    static func read(processID pid: pid_t, bundleID: String, ownBundleID: String?) -> LuskoAskAISelection {
        var selection = LuskoAskAISelection(text: "", bundleID: bundleID)
        selection.ownWindow = bundleID == ownBundleID
        guard !selection.ownWindow else { return selection }
        selection.lockedApp = LuskoWriterAppRules.isLocked(bundleID)
        guard !selection.lockedApp else { return selection }
        let verdict = LuskoAskAIAccessibility.passwordVerdict(pid: pid)
        selection.secureField = verdict == .password
        guard !selection.secureField else { return selection }
        // A check that never finished is not a pass: nothing is read, the same as for the Command Bar rows.
        guard verdict == .clear else {
            selection.unreadable = true
            return selection
        }

        if let read = SelectedTextReader.read(processID: pid), !read.text.isEmpty {
            return LuskoAskAISelection(text: read.text, bundleID: bundleID, readOnly: read.fromTextMarkers)
        }
        // The copy fallback sends a keystroke, so it never runs in a password field.
        // Secure input is checked once more right before it. A refused copy leaves the selection unreadable: nothing is judged or sent.
        let secureNow = IsSecureEventInputEnabled()
        if secureNow {
            selection.secureField = true
            return selection
        }
        guard LuskoAskAIPasswordCheck.copyFallbackAllowed(verdict, secureInputNow: secureNow) else {
            selection.unreadable = true
            return selection
        }
        // The app reports no selection: copy it, then put the person's clipboard back before anything else happens.
        let paste = LuskoWriterSystemPaste()
        guard paste.begin() else { return selection }
        defer { paste.restore() }
        if case .text(let copied, _) = paste.copy(selectAll: false) {
            selection = LuskoAskAISelection(text: copied, bundleID: bundleID)
        }
        return selection
    }
}

/// The gate Ask AI uses: the same keys, activity log and on-device engine as every other AI tool. Agreement is checked per request.
enum LuskoAskAIGate {
    static func make() -> LuskoAIGate {
        LuskoAIGate(keys: LuskoKeychainAIKeyStore(service: LuskoAIKeychainSpec.service(developerBuild: AppInfo.isDeveloperBuild)),
                    log: LuskoAIActivityLog(directory: FilerService.directory.appendingPathComponent("activity", isDirectory: true)),
                    strikeEngine: LuskoWriterStrikeBridge.shared)
    }
}

/// Records the app that was in front before Lusko's menu bar took focus. Lusko's own activation is never recorded.
@MainActor
final class LuskoAskAIFrontAppWatch {
    static let shared = LuskoAskAIFrontAppWatch()

    private(set) var last = LuskoAskAIFrontApp()
    private var started = false

    /// Opening Lusko's menu puts Lusko in front. This brings back the app that was in front before it and then runs `then` with that
    /// app, so what reads "the app in front" (the Command Bar's selection, Ask AI's Replace) finds the person's app and not Lusko.
    func handBack(then: @escaping @MainActor (LuskoAskAIFrontApp) -> Void) {
        let target = last
        Task {
            if let app = NSRunningApplication(processIdentifier: target.processID), !app.isActive {
                if !app.activate(from: NSRunningApplication.current, options: []) { app.activate(options: []) }
                for _ in 0..<10 where NSWorkspace.shared.frontmostApplication?.processIdentifier != target.processID {
                    try? await Task.sleep(for: .milliseconds(50))
                }
            }
            then(target)
        }
    }

    func start() {
        guard !started else { return }
        started = true
        let ownBundleID = Bundle.main.bundleIdentifier
        if let app = NSWorkspace.shared.frontmostApplication {
            last.activated(processID: app.processIdentifier, bundleID: app.bundleIdentifier ?? "", ownBundleID: ownBundleID)
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil,
                                                          queue: .main) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            MainActor.assumeIsolated {
                LuskoAskAIFrontAppWatch.shared.last.activated(processID: app.processIdentifier, bundleID: app.bundleIdentifier ?? "",
                                                              ownBundleID: ownBundleID)
            }
        }
    }
}

@MainActor
final class LuskoAskAIService {
    static let shared = LuskoAskAIService()

    private let presenter = LuskoAskAICardPresenter()
    /// The app the selection came from, so Replace can tell whether it is still in front.
    private var targetPID: pid_t = 0
    private var selection: LuskoAskAISelection?
    /// The field the selection came from, so Replace can tell whether the cursor is still there.
    private var sourceField: LuskoAskAIField?
    private var run: Task<Void, Never>?
    /// Bumped by every start and close, so a selection read that finishes after its card was closed is dropped.
    private var generation = 0

    private init() {
        presenter.model.onChoose = { [weak self] action in self?.choose(action) }
        presenter.model.onReplace = { [weak self] in self?.replace() }
        presenter.model.onCopy = { [weak self] in self?.copyAnswer() }
        presenter.model.onClose = { [weak self] in self?.close() }
        presenter.model.onOpenModels = { LuskoAIModelsRoute.open() }
        presenter.model.onLanguage = { code in UserDefaults.standard.set(code, forKey: LuskoAskAIDefaults.languageKey) }
        presenter.onKey = { [weak self] keyCode in self?.handleKey(keyCode) ?? false }
        presenter.onResignKey = { [weak self] in self?.close() }
    }

    /// The shortcut: reads the selection in the app in front and opens the card at the pointer.
    func start() {
        guard AppFeature.askAI.isAvailable else { return }
        let front = NSWorkspace.shared.frontmostApplication
        begin(processID: front?.processIdentifier ?? 0, bundleID: front?.bundleIdentifier ?? "", action: nil)
    }

    /// The menu bar row: the app that was in front before the menu opened, never Lusko. Opening the menu puts Lusko in front, so that app
    /// is brought back before the card opens; otherwise Replace would refuse, as it only writes to the app in front.
    func startFromMenu() {
        guard AppFeature.askAI.isAvailable else { return }
        LuskoAskAIFrontAppWatch.shared.handBack { target in
            LuskoAskAIService.shared.begin(processID: target.processID, bundleID: target.bundleID, action: nil)
        }
    }

    private func begin(processID pid: pid_t, bundleID: String, action: LuskoAskAIAction?) {
        close()
        generation += 1
        let current = generation
        targetPID = pid
        guard pid > 0 else {
            opened(LuskoAskAISelection(text: "", bundleID: bundleID), generation: current, then: action)
            return
        }
        let ownBundleID = Bundle.main.bundleIdentifier
        Task.detached(priority: .userInitiated) {
            let read = LuskoAskAISelectionReader.read(processID: pid, bundleID: bundleID, ownBundleID: ownBundleID)
            let field = LuskoAskAIAccessibility.field(pid: pid)
            await MainActor.run { LuskoAskAIService.shared.opened(read, field: field, generation: current, then: action) }
        }
    }

    /// The Command Bar row: the bar already read the text and its app. The password state is not known to the bar, so it is checked again
    /// here, and an inconclusive check refuses the selection. The policy judges the result exactly as it judges a hotkey read.
    func runFromCommandBar(_ handoff: LuskoAskAIHandoff, action: LuskoAskAIAction) {
        guard AppFeature.askAI.isAvailable else { return }
        close()
        generation += 1
        let current = generation
        targetPID = handoff.processID
        let ownBundleID = Bundle.main.bundleIdentifier
        Task.detached(priority: .userInitiated) {
            let verdict = handoff.processID > 0 ? LuskoAskAIAccessibility.passwordVerdict(pid: handoff.processID) : .inconclusive
            var selection = handoff.selection(secureField: verdict == .password, ownBundleID: ownBundleID)
            selection.unreadable = verdict == .inconclusive
            let field = LuskoAskAIAccessibility.field(pid: handoff.processID)
            await MainActor.run { LuskoAskAIService.shared.opened(selection, field: field, generation: current, then: action) }
        }
    }

    /// Shows the card for a read. A refused selection stays a message and sends nothing. With `action`, the card runs that action at once.
    private func opened(_ read: LuskoAskAISelection, field: LuskoAskAIField? = nil, generation current: Int, then action: LuskoAskAIAction?) {
        guard current == generation else { return }
        selection = read
        sourceField = field
        if let refusal = LuskoAskAIPolicy.refusal(for: read, limit: LuskoAskAIPolicy.maxCharacters) {
            presenter.model.showMessage(LuskoAskAIStrings.current.message(for: refusal), openModels: false)
        } else if let action {
            presenter.show()
            choose(action)
            return
        } else {
            presenter.model.showChoices(language: LuskoAskAIDefaults.translationLanguage(german: LuskoLocale.language == .de))
        }
        presenter.show()
    }

    /// Asks the gate and shows the outcome. Nothing is sent unless the gate opens for Ask AI.
    func choose(_ action: LuskoAskAIAction) {
        guard let selection else { return }
        run?.cancel()
        presenter.model.showWorking(action)
        let central = LuskoConfigStore.shared.effectiveCentralAI
        let config = central.map { LuskoAICentral.gateConfig(tool: .askAI, toolEnabled: true, central: $0) }
        let providerTitle = config.flatMap { $0.provider(id: $0.textProvider)?.title }
        let code = presenter.model.language
        let language: String
        switch action {
        case .translate: language = LuskoAskAIPolicy.modelName(forLanguage: code)
        case .explain: language = LuskoLocale.language == .de ? "German" : "English"
        case .shorten: language = LuskoLocale.language == .de ? "German" : "English"
        }
        let gate = LuskoAskAIGate.make()
        let current = generation
        let pid = targetPID
        run = Task {
            let outcome = await LuskoAskAIRun.run(selection: selection, action: action, language: language, central: central, gate: gate)
            // The focus is read again when the answer arrives: it may have moved while the model was thinking.
            let focus = await Task.detached(priority: .userInitiated) { LuskoAskAIAccessibility.focus(pid: pid) }.value
            guard !Task.isCancelled, current == generation else { return }
            finish(outcome, action: action, providerTitle: providerTitle, focus: focus)
        }
    }

    private func finish(_ outcome: LuskoAskAIOutcome, action: LuskoAskAIAction, providerTitle: String?, focus: LuskoAskAIFocus) {
        switch outcome {
        case .answer(let text, let offered):
            let allowed = offered && LuskoAskAIReplaceRule.allowed(bundleID: selection?.bundleID ?? "", focus: focus, answer: text)
            presenter.model.showAnswer(text, action: action, replaceOffered: allowed)
        default:
            let words = LuskoAskAIStrings.current
            let text = words.message(for: outcome, providerTitle: providerTitle) ?? words.noAnswer
            // Agreement, a missing model and a closed AI section are all fixed on AI Models, so the card offers that page.
            var fixedOnModelsPage = false
            switch outcome {
            case .notSent(let error), .failed(let error):
                switch error {
                case .policyBlocked, .unsupported, .notEnabled: fixedOnModelsPage = true
                default: break
                }
            default: break
            }
            presenter.model.showMessage(text, openModels: fixedOnModelsPage)
        }
    }

    /// Replace writes the answer over the selection, once, and only while the app the selection came from is still in front, and only
    /// where the focus is not a terminal and, in an editor with a terminal, the answer is one line (both checked again at the press).
    func replace() {
        guard let answer = presenter.model.answerText, presenter.model.replaceOffered, let selection else { return }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        guard front == targetPID, front != 0 else {
            presenter.model.note(LuskoAskAIStrings.current.replaceUnavailable)
            return
        }
        let current = generation
        let pid = targetPID
        let bundleID = selection.bundleID
        let source = sourceField
        let text = LuskoAskAIReplaceRule.sanitized(answer)
        presenter.hide()
        Task.detached(priority: .userInitiated) {
            let focus = LuskoAskAIAccessibility.focus(pid: pid)
            guard LuskoAskAIReplaceRule.allowed(bundleID: bundleID, focus: focus, answer: text) else {
                await MainActor.run { LuskoAskAIService.shared.replaceWithheld(LuskoAskAIStrings.current.replaceWithheld, generation: current) }
                return
            }
            // Asked last, right before the paste.
            guard LuskoAskAIReplaceRule.fieldAllows(same: LuskoAskAIField.same(source, LuskoAskAIAccessibility.field(pid: pid))) else {
                await MainActor.run { LuskoAskAIService.shared.replaceWithheld(LuskoAskAIStrings.current.replaceMoved, generation: current) }
                return
            }
            let paste = LuskoWriterSystemPaste()
            let pasted = paste.paste(text)
            await MainActor.run {
                guard pasted else {
                    LuskoAskAIService.shared.pasteFailed(answer: answer, generation: current)
                    return
                }
                LuskoAskAIService.shared.close()
            }
        }
    }

    private func replaceWithheld(_ reason: String, generation current: Int) {
        guard current == generation else { return }
        presenter.show()
        presenter.model.note(reason)
    }

    private func pasteFailed(answer: String, generation current: Int) {
        guard current == generation else { return }
        presenter.show()
        presenter.model.showAnswer(answer, action: presenter.model.answerAction ?? .shorten, replaceOffered: false)
        presenter.model.note(LuskoAskAIStrings.current.replaceUnavailable)
    }

    func copyAnswer() {
        guard let answer = presenter.model.answerText else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(answer, forType: .string)
        // The answer is the person's to copy, not Lusko's to keep: the clipboard history is told to skip this one change.
        ClipboardHistoryService.shared.ignoreNextChange(upTo: NSPasteboard.general.changeCount)
        presenter.model.note(LuskoAskAIStrings.current.copied)
    }

    /// Esc, the close button, a click outside the card, or a finished Replace. Cancels a reply still running and drops the text it held.
    func close() {
        generation += 1
        run?.cancel()
        run = nil
        selection = nil
        sourceField = nil
        targetPID = 0
        presenter.model.reset()
        presenter.hide()
    }

    /// The card's keys: 1, 2 and 3 choose an action while it is asking; Esc closes it.
    private func handleKey(_ keyCode: UInt16) -> Bool {
        switch keyCode {
        case 53:
            close()
            return true
        case 18, 19, 20:
            guard presenter.model.isChoosing else { return false }
            switch keyCode {
            case 18: choose(.translate)
            case 19: choose(.shorten)
            default: choose(.explain)
            }
            return true
        default:
            return false
        }
    }
}
