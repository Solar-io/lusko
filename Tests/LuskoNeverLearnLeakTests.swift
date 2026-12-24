// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// "Never learn from these apps", the ways round it: a floating panel that never comes to the front, a copy racing a switch, a shared app name,
// a saved window title, regional web vaults and dictation's tidying pass. Run with `./build.sh --test-suite=lusko-never-learn`.

import AppKit
import Foundation

private let panelApp = "com.apple.Passwords"

enum LuskoNeverLearnLeakTests {
    /// The generated `copy(selectAll:)` of Strike's clipboard layer, which Manual and Ask AI's copy fallback both go through.
    final class Paste {
        enum LuskoFocusedOwner {
            static var covered = false
            static func isCovered() -> Bool { covered }
        }
        var posted: [Int] = []
        var selectionHeld = false
        var ourCount = 0
        static func waitForModifiersReleased(timeout: TimeInterval) {}
        func plantSentinel() -> (text: String, count: Int)? { ("sentinel", 1) }
        func copyAndRead(sentinelCount: Int, sentinel: String) -> String? { posted.append(8); return posted.contains(0) ? "secret" : nil }
        func post(_ keyCode: Int, flags: CGEventFlags) { posted.append(keyCode) }
        func collapseSelectionIfHeld() {}
    }

    /// The generated `looked(_:)` of Lusko noticed: what it does with a copy.
    final class Noticed {
        struct App { let bundleIdentifier: String? }
        final class Workspace {
            static let shared = Workspace()
            var frontmostApplication: App? = App(bundleIdentifier: "com.apple.Safari")
        }
        typealias NSWorkspace = Workspace
        final class Application { let keyWindow: Int? = nil }
        let NSApp = Application()
        final class LuskoFrontAppWatch {
            static let shared = LuskoFrontAppWatch()
            var focused: Set<String> = []
            func recentFocused() -> Set<String> { focused }
        }
        struct Copy {
            let changeCount: Int
            var text: String?
            var writer: String?
            var sourceURL: String?
        }
        var reading = true
        var timer: Int? = 1
        var changeCount = 0
        var frontApps = LuskoNoticedFrontApps()
        var taken: [String] = []
        func take(_ text: String, from source: LuskoNoticedSource, app: String?) { taken.append(text) }
    }

    static func run(_ suite: TestSuite) {
        strikePanel(suite)
        strikeThread(suite)
        copyFallback(suite)
        focusedOwners(suite)
        clipboard(suite)
        noticed(suite)
        floatTitle(suite)
        vaults(suite)
        banners(suite)
        MainActor.assumeIsolated { dictation(suite) }
    }

    private static func strikePanel(_ suite: TestSuite) {
        func typed(_ covered: Bool) -> SimRig {
            let rig = SimRig(seed: 7)
            rig.tap.focusOwnerCovered = { covered }
            rig.type(SimRig.keys(for: "so teh dog ran ", gaps: [0.2], injectorStyle: false))
            rig.finish()
            return rig
        }
        let open = typed(false)
        suite.expect(open.host.string == "so the dog ran ", "leak strike: control, Strike fixes the typo (\"\(open.host.string)\")")
        let panel = typed(true)
        suite.expect(panel.host.string == "so teh dog ran " && panel.fixLog.isEmpty,
                     "leak strike: nothing typed into a covered app's panel is fixed (\"\(panel.host.string)\")")
        suite.expect(panel.tap.currentLine() == "", "leak strike: nothing typed into the panel stays buffered")

        // The panel opens with a line already buffered: its Return is neither read nor sent.
        func returned(_ covered: Bool) -> SimRig {
            let rig = SimRig(seed: 9)
            var panelOpen = false
            rig.tap.focusOwnerCovered = { panelOpen }
            rig.type(SimRig.keys(for: "so teh", gaps: [0.2], injectorStyle: false))
            rig.exec.schedule(after: 2.0) { panelOpen = covered }
            rig.type(SimRig.keys(for: "\n", gaps: [0.2], injectorStyle: false), startAfter: 2.5)
            rig.finish()
            return rig
        }
        let sent = returned(false)
        suite.expect(sent.host.string.hasPrefix("So the"), "leak strike: control, Return fixes the line (\"\(sent.host.string)\")")
        let held = returned(true)
        suite.expect(held.host.string.hasPrefix("so teh") && held.fixLog.isEmpty,
                     "leak strike: a Return into a covered panel passes untouched (\"\(held.host.string)\")")
    }

    private static func strikeThread(_ suite: TestSuite) {
        let rig = SimRig(seed: 11)
        var looks = 0
        var waiting: [() -> Void] = []
        var passedOn: [String] = []
        rig.tap.focusOwnerCovered = { looks += 1; return false }
        rig.tap.ownerAsync = { waiting.append($0) }
        rig.tap.onTyped = { passedOn.append($0.text) }
        var key = LuskoWriterKeyEvent()
        key.keyCode = 200
        key.characters = "a"
        rig.tap.setFrontmost(bundleID: "com.apple.TextEdit", pid: 1)
        _ = rig.tap.process(LuskoWriterRawInput(kind: .keyDown, key: key), secure: false)
        suite.expect(looks == 0 && passedOn.isEmpty, "leak strike: the tap thread neither asks Accessibility nor passes the text on first")
        waiting.forEach { $0() }
        suite.expect(looks == 1 && passedOn == ["a"], "leak strike: the look runs later and then the text goes on (\(looks), \(passedOn))")

        let live = SimRig(seed: 12)
        let caller = Thread.current
        let looked = DispatchSemaphore(value: 0)
        var onCaller = true
        live.tap.lookAtFocusOffTheTapThread(covered: { onCaller = Thread.current == caller; looked.signal(); return false })
        _ = live.tap.process(LuskoWriterRawInput(kind: .keyDown, key: key), secure: false)
        suite.expect(looked.wait(timeout: .now() + 2) == .success && !onCaller, "leak strike: the live look runs off the calling thread")
    }

    private static func copyFallback(_ suite: TestSuite) {
        Paste.LuskoFocusedOwner.covered = false
        let open = Paste()
        suite.expect(open.copy(selectAll: true) == .text("secret", selectedAll: true) && !open.posted.isEmpty,
                     "leak copy: control, Command-C and Command-A are sent")
        Paste.LuskoFocusedOwner.covered = true
        defer { Paste.LuskoFocusedOwner.covered = false }
        let panel = Paste()
        suite.expect(panel.copy(selectAll: true) == .failed && panel.posted.isEmpty,
                     "leak copy: no keystroke is sent into a covered app's panel (\(panel.posted))")
    }

    private static func focusedOwners(_ suite: TestSuite) {
        let watch = LuskoFrontAppWatch()
        watch.note("com.apple.Safari", at: 100)
        watch.noteFocused(panelApp, at: 101)
        suite.expect(watch.recent(at: 102) == ["com.apple.Safari", panelApp], "leak panel: the clipboard readers see the panel's owner")
        suite.expect(watch.recent(at: 105) == ["com.apple.Safari"], "leak panel: the owner expires, the app in front stays")

        watch.focusedOwner = { panelApp }
        watch.look()
        let deadline = Date().addingTimeInterval(2)
        while watch.recentFocused().isEmpty, Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
        suite.expect(watch.recentFocused() == [panelApp], "leak panel: a look records the focused element's owner")

        suite.expect(LuskoFocusedOwner.targetIsCovered(front: { "com.apple.Safari" }, owner: { panelApp })
                        && !LuskoFocusedOwner.targetIsCovered(front: { "com.apple.Safari" }, owner: { nil }),
                     "leak panel: a panel makes the target covered")
    }

    private static func clipboard(_ suite: TestSuite) {
        let safari = "com.apple.Safari"
        let notes = "com.apple.Notes"
        let host = ClipboardFeatureTests.SourceHost()
        func check() -> (excluded: Bool, bundleID: String?, fromHistoryPanel: Bool) {
            host.sourceSinceLastCheck(declared: nil, remote: false, historyPanelIsKey: false, historyPanelClosing: false)
        }
        ClipboardFeatureTests.SourceHost.front = safari
        host.candidates = [safari]
        host.panelOwners = [panelApp]
        let panel = check()
        suite.expect(panel.excluded, "leak clipboard: a copy from a covered app's panel is left out")
        host.candidates = [safari]
        host.panelOwners = ["com.apple.Spotlight"]
        let other = check()
        suite.expect(!other.excluded && other.bundleID == safari, "leak clipboard: another panel changes nothing")

        // The read goes out with the covered app in front; it copies and the person switches away before the answer.
        host.panelOwners = []
        host.candidates = [panelApp]
        ClipboardFeatureTests.SourceHost.front = panelApp
        host.lookStarted()
        ClipboardFeatureTests.SourceHost.front = notes
        _ = check()
        suite.expect(check().excluded, "leak clipboard: the next check still knows the app that was in front at the read")
        suite.expect(!check().excluded, "leak clipboard: and only the next one")
        ClipboardFeatureTests.SourceHost.front = nil
    }

    private static func noticed(_ suite: TestSuite) {
        func looked(_ focused: Set<String>) -> [String] {
            let host = Noticed()
            Noticed.LuskoFrontAppWatch.shared.focused = focused
            host.looked(Noticed.Copy(changeCount: 2, text: "a copied line"))
            return host.taken
        }
        suite.expect(looked([]) == ["a copied line"], "leak noticed: control, a copy is noticed")
        suite.expect(looked([panelApp]).isEmpty, "leak noticed: a copy from a covered app's panel is not")
        Noticed.LuskoFrontAppWatch.shared.focused = []
    }

    private static func floatTitle(_ suite: TestSuite) {
        func saved(_ bundleID: String) -> LuskoFloatRecord? {
            let record = LuskoFloatRecord(id: "f1", bundleID: bundleID, windowTitle: "Bank login", titleIsStable: true)
            return (try? JSONEncoder().encode(record)).flatMap { try? JSONDecoder().decode(LuskoFloatRecord.self, from: $0) }
        }
        let covered = saved(panelApp)
        suite.expect(covered?.windowTitle == "" && covered?.titleIsStable == false && covered?.bundleID == panelApp,
                     "leak float: a covered app's window title is not written down")
        suite.expect(saved("com.apple.Notes")?.windowTitle == "Bank login", "leak float: any other title is kept")
    }

    private static func vaults(_ suite: TestSuite) {
        let hosts = ["my.1password.eu", "my.1password.ca", "lastpass.eu", "keepersecurity.eu", "keepersecurity.com.au",
                     "keepersecurity.ca", "keepersecurity.jp", "govcloud.keepersecurity.us"]
        for host in hosts {
            suite.expect(LuskoNeverLearn.refusesCopy(declaredSource: nil, frontApps: [], sourceURL: "https://\(host)/vault"),
                         "leak vault: a copy from \(host) is refused")
        }
        suite.expect(!LuskoNeverLearn.refusesCopy(declaredSource: nil, frontApps: [], sourceURL: "https://notkeepersecurity.eu/"),
                     "leak vault: a look-alike host is not")
    }

    private static func banners(_ suite: TestSuite) {
        let name = "vorss.tests.never-learn-leaks"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        LuskoNeverLearn.add("com.example.secret", in: defaults)
        let both = [(name: "Chat", bundleIdentifier: "com.example.chat"), (name: "Chat", bundleIdentifier: "com.example.secret")]
        func source(running: [(name: String, bundleIdentifier: String)], installed: [(name: String, bundleIdentifier: String)]) -> String? {
            NotchNotificationSupport.sourceBundleIdentifier(for: ["Chat"], running: running, installed: installed, defaults: defaults)
        }
        for (running, installed) in [(both, both), ([both[0]], both)] {
            let found = source(running: running, installed: installed)
            suite.expect(found == "com.example.secret", "leak banner: a shared name counts as the covered app (\(found ?? "nil"))")
            let item = NotchSystemNotification(id: UUID(), content: NotchNotificationContent(app: "Chat", title: "t", subtitle: "", body: "b"),
                                               received: Date(), canOpen: false)
            suite.expect(NotchNotificationSupport.mirrored([item], sources: found.map { ["Chat": $0] } ?? [:], defaults: defaults).isEmpty,
                         "leak banner: and its banner is dropped")
        }
        LuskoNeverLearn.remove("com.example.secret", in: defaults)
        suite.expect(source(running: both, installed: both) == nil, "leak banner: two uncovered apps of one name stay unnamed")
    }

    @MainActor
    private static func dictation(_ suite: TestSuite) {
        func dictate(coveredAt: Set<Int>) -> (cleaned: Int, pasted: [String]) {
            let cleaner = Cleaner()
            let output = Output()
            var asked = 0
            let session = LuskoDictationSession(
                audio: Audio(), transcriber: Transcriber(), permissions: Permissions(), output: output, indicator: Indicator(), cleaner: cleaner,
                settings: {
                    var settings = LuskoDictationSettings.current()
                    settings.cleanup = true
                    settings.output = .paste
                    settings.words = []
                    return settings
                },
                coveredTarget: { asked += 1; return coveredAt.contains(asked) })
            session.minimumHold = 0
            session.press()
            session.release()
            let deadline = Date().addingTimeInterval(3)
            while output.pasted.isEmpty, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            return (cleaner.count, output.pasted)
        }
        let open = dictate(coveredAt: [])
        suite.expect(open.cleaned == 1 && open.pasted == ["tidied"], "leak dictation: control, the words are tidied (\(open))")
        for (moment, when) in [(1, "when recording began"), (2, "at delivery")] {
            let covered = dictate(coveredAt: [moment])
            suite.expect(covered.cleaned == 0 && covered.pasted == ["raw words"],
                         "leak dictation: a target covered \(when) keeps the raw on-device text (\(covered))")
        }
    }
}

@MainActor private final class Audio: LuskoDictationAudioSource {
    func start() throws {}
    func stop() -> URL? { FileManager.default.temporaryDirectory.appendingPathComponent("vorss-never-learn-none.wav") }
    func cancel() {}
}
private struct Transcriber: LuskoDictationTranscribing {
    func transcribe(audio: URL, language: String, contextualStrings: [String]) async -> LuskoDictationTranscript { .text("raw words") }
}
@MainActor private final class Permissions: LuskoDictationPermissions {
    func microphone() -> LuskoDictationPermissionState { .ready }
    func speech() -> LuskoDictationPermissionState { .ready }
    func requestMicrophone(_ done: @escaping @MainActor (Bool) -> Void) {}
    func requestSpeech(_ done: @escaping @MainActor (Bool) -> Void) {}
    var canPaste: Bool { true }
}
@MainActor private final class Output: LuskoDictationOutput {
    var pasted: [String] = []
    func copy(_ text: String) {}
    func paste(_ text: String, keepOnClipboard: Bool) -> Bool { pasted.append(text); return true }
}
@MainActor private final class Indicator: LuskoDictationIndicating {
    func show(_ state: LuskoDictationIndicatorState) {}
    func hide() {}
}
private final class Cleaner: LuskoDictationCleaning, @unchecked Sendable {
    var count = 0
    func clean(_ text: String, preferredSpellings: [String]) async -> LuskoDictationCleanOutcome { count += 1; return .cleaned("tidied") }
}
