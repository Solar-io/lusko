// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Dictation: preferences, registration, and the press -> record -> release -> paste/copy/both path. The microphone,
// the clipboard, the paste and the indicator are fakes; the session, the recording writer and (in the end-to-end case)
// the on-device speech engine are the shipped code. Expected values are HARDCODED. What no test here can do: press a
// real hot key, hear a real microphone, post a real Command-V into another app (see the report).

import AVFoundation
import Foundation

// MARK: fakes

@MainActor
private final class FakeAudio: LuskoDictationAudioSource {
    /// What `stop()` hands back: a real WAV written by the shipped writer from these samples, or nil for "nothing captured".
    var samples: [Float]? = Array(repeating: 0.1, count: 16_000)
    var sampleRate = 16_000.0
    var startError: Error?
    var started = 0, stopped = 0, cancelled = 0
    var made: [URL] = []
    func start() throws {
        if let startError { throw startError }
        started += 1
    }
    func stop() -> URL? {
        stopped += 1
        guard let samples, let url = LuskoDictationRecording.write(samples, sampleRate: sampleRate) else { return nil }
        made.append(url)
        return url
    }
    func cancel() { cancelled += 1 }
}

private final class FakeTranscriber: LuskoDictationTranscribing, @unchecked Sendable {
    private let lock = NSLock()
    var answer: LuskoDictationTranscript
    private(set) var heard: [(exists: Bool, language: String)] = []
    private(set) var hints: [[String]] = []
    init(_ answer: LuskoDictationTranscript) { self.answer = answer }
    func transcribe(audio: URL, language: String, contextualStrings: [String]) async -> LuskoDictationTranscript {
        lock.lock(); heard.append((FileManager.default.fileExists(atPath: audio.path), language)); hints.append(contextualStrings); let a = answer; lock.unlock()
        return a
    }
}

@MainActor
private final class FakePermissions: LuskoDictationPermissions {
    var mic = LuskoDictationPermissionState.ready
    var speechState = LuskoDictationPermissionState.ready
    var canPaste = true
    var micRequests = 0, speechRequests = 0
    func microphone() -> LuskoDictationPermissionState { mic }
    func speech() -> LuskoDictationPermissionState { speechState }
    func requestMicrophone(_ done: @escaping @MainActor (Bool) -> Void) { micRequests += 1 }
    func requestSpeech(_ done: @escaping @MainActor (Bool) -> Void) { speechRequests += 1 }
}

@MainActor
private final class FakeOutput: LuskoDictationOutput {
    /// Everything that happened to the clipboard and the focused app, in order.
    var events: [String] = []
    var pasteStarts = true
    func copy(_ text: String) { events.append("copy:\(text)") }
    func paste(_ text: String, keepOnClipboard: Bool) -> Bool {
        events.append("paste:\(text):keep=\(keepOnClipboard)")
        return pasteStarts
    }
}

@MainActor
private final class FakeIndicator: LuskoDictationIndicating {
    var shown: [LuskoDictationIndicatorState] = []
    var hidden = 0
    func show(_ state: LuskoDictationIndicatorState) { shown.append(state) }
    func hide() { hidden += 1 }
}

private struct FakeCleaner: LuskoDictationCleaning {
    var outcome: LuskoDictationCleanOutcome
    func clean(_ text: String, preferredSpellings: [String]) async -> LuskoDictationCleanOutcome { outcome }
}

private final class RecordingProvider: LuskoAIProvider, @unchecked Sendable {
    var info = LuskoAIProviderInfo(id: "fake", kind: .openAICompatible, displayName: "Fake", isLocal: true, capabilities: [.text], models: [.text: "fake-model"])
    private let lock = NSLock()
    private var seen: [LuskoAIRequest] = []
    var reply: String
    var failure: LuskoAIError?
    init(reply: String, failure: LuskoAIError? = nil) { self.reply = reply; self.failure = failure }
    var requests: [LuskoAIRequest] { lock.lock(); defer { lock.unlock() }; return seen }
    func complete(_ request: LuskoAIRequest) async throws -> LuskoAIResponse {
        lock.lock(); seen.append(request); lock.unlock()
        if let failure { throw failure }
        return LuskoAIResponse(text: reply, json: nil, modelUsed: "fake-model", usage: nil, elapsed: 0.01)
    }
    func test() async -> Result<String, LuskoAIError> { .success("ok") }
    func listModels() async throws -> [String] { [] }
}

/// A Strike engine that answers every chat with one fixed text and counts the calls.
private final class StrikeStub: LuskoAIStrikeEngine, @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0
    var count: Int { lock.lock(); defer { lock.unlock() }; return calls }
    func availability() async -> LuskoAIStrikeAvailability { .ready }
    func chat(body: Data, timeout: TimeInterval) async -> LuskoAIStrikeResult { lock.lock(); calls += 1; lock.unlock(); return .text("Hello there.") }
    func acceptsImages() async -> Bool { false }
    var chosenModelReadsPictures: Bool { false }
}

/// An OpenAI-compatible server that answers every request with one reply and remembers where requests went.
private final class ServerStub: LuskoAIHTTPSending, @unchecked Sendable {
    private let lock = NSLock()
    private var hosts: [String] = []
    var requestedHosts: [String] { lock.lock(); defer { lock.unlock() }; return hosts }
    func send(_ request: URLRequest, timeout: TimeInterval) async throws -> (Data, HTTPURLResponse) {
        lock.lock(); hosts.append(request.url?.host ?? "?"); lock.unlock()
        let body = Data(#"{"choices":[{"message":{"role":"assistant","content":"Hello there."}}]}"#.utf8)
        return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

/// A clock the test moves by hand, so "held for a second" takes no second.
private final class Clock: @unchecked Sendable {
    var date = Date(timeIntervalSince1970: 1_000_000)
    func advance(_ seconds: TimeInterval) { date = date.addingTimeInterval(seconds) }
}

@MainActor
private struct Rig {
    let audio = FakeAudio()
    let transcriber: FakeTranscriber
    let permissions = FakePermissions()
    let output = FakeOutput()
    let indicator = FakeIndicator()
    let clock = Clock()
    let session: LuskoDictationSession
    let results = ResultBox()

    final class ResultBox { var all: [LuskoDictationResult] = [] }

    init(_ answer: LuskoDictationTranscript = .text("hello world"), settings: LuskoDictationSettings = LuskoDictationSettings(), cleaner: LuskoDictationCleaning? = nil,
         transcriber custom: LuskoDictationTranscribing? = nil) {
        let fake = FakeTranscriber(answer)
        transcriber = fake
        let clock = self.clock
        session = LuskoDictationSession(audio: audio, transcriber: custom ?? fake, permissions: permissions, output: output, indicator: indicator,
                                        cleaner: cleaner, settings: { settings }, now: { clock.date })
        session.messageSeconds = 0.01
        let box = results
        session.onResult = { box.all.append($0) }
    }

    /// Hold the key for `seconds`, let go, and wait for the dictation to finish.
    func dictate(holding seconds: TimeInterval = 1, timeout: TimeInterval = 5) {
        session.press()
        clock.advance(seconds)
        session.release()
        wait(timeout)
    }

    func wait(_ timeout: TimeInterval = 5) {
        let end = Date().addingTimeInterval(timeout)
        while results.all.isEmpty, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.03))
    }
}

private func recordingFiles() -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)) ?? []).filter { $0.hasPrefix("lusko-dictation-") }
}

private final class Box<V>: @unchecked Sendable { var value: V?; init() {} }

// MARK: tests

enum LuskoDictationTests {
    static let caseNames = [
        "testRegistrationAndDefaults", "testHoldPasteCopyAndBoth", "testPasteNeedsAccessibilityOrFallsBackToCopy", "testASlipOfTheFingerIsIgnored",
        "testPermissionsAreAskedCleanly", "testToggledRecordingStopsOnTheKeyTheIndicatorOrTheLimit", "testSilenceAndEngineFailuresSayWhy",
        "testCleanupIsOffByDefaultAndFallsBackToTheWords", "testTheAIGateDecidesWhetherCleanupRuns", "testTheRealSpeechEngineHearsARecording",
        "testShuttingDownDropsARecordingAndKeepsNothing", "testOnlyADictationThatMissedSaysAnything", "testAChordCancelsAHeldRecordingWithNothingPasted",
        "testCustomWordsFixMishearingsWholeWordsOnly", "testTheMicrophoneChoiceIsStoredByUIDAndFallsBack", "testCustomWordsReachTheRecognizerAndTheCleaner",
        "testTheCentralModelChoosesWhatDictationCleansWith",
    ]

    @discardableResult
    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoDictationTests"
        suite.run("\(t).testRegistrationAndDefaults") { registration(suite) }
        suite.run("\(t).testHoldPasteCopyAndBoth") { MainActor.assumeIsolated { holdModes(suite) } }
        suite.run("\(t).testPasteNeedsAccessibilityOrFallsBackToCopy") { MainActor.assumeIsolated { accessibility(suite) } }
        suite.run("\(t).testASlipOfTheFingerIsIgnored") { MainActor.assumeIsolated { slip(suite) } }
        suite.run("\(t).testPermissionsAreAskedCleanly") { MainActor.assumeIsolated { permissions(suite) } }
        suite.run("\(t).testToggledRecordingStopsOnTheKeyTheIndicatorOrTheLimit") { MainActor.assumeIsolated { toggled(suite) } }
        suite.run("\(t).testSilenceAndEngineFailuresSayWhy") { MainActor.assumeIsolated { failures(suite) } }
        suite.run("\(t).testCleanupIsOffByDefaultAndFallsBackToTheWords") { MainActor.assumeIsolated { cleanup(suite) } }
        suite.run("\(t).testTheAIGateDecidesWhetherCleanupRuns") { gate(suite) }
        suite.run("\(t).testTheRealSpeechEngineHearsARecording") { MainActor.assumeIsolated { realEngine(suite) } }
        suite.run("\(t).testShuttingDownDropsARecordingAndKeepsNothing") { MainActor.assumeIsolated { shutdown(suite) } }
        suite.run("\(t).testOnlyADictationThatMissedSaysAnything") { MainActor.assumeIsolated { indicatorLines(suite) } }
        suite.run("\(t).testAChordCancelsAHeldRecordingWithNothingPasted") { MainActor.assumeIsolated { chordCancel(suite) } }
        suite.run("\(t).testCustomWordsFixMishearingsWholeWordsOnly") { customWordReplacement(suite) }
        suite.run("\(t).testTheMicrophoneChoiceIsStoredByUIDAndFallsBack") { microphoneChoice(suite) }
        suite.run("\(t).testCustomWordsReachTheRecognizerAndTheCleaner") { MainActor.assumeIsolated { customWordsReach(suite) } }
        suite.run("\(t).testTheCentralModelChoosesWhatDictationCleansWith") { central(suite) }
        return caseNames.count + LuskoModifierKeyTests.run(suite)  // LUSKO: lone-modifier hotkeys
    }


    // MARK: custom words and the microphone

    private static func customWordReplacement(_ suite: TestSuite) {
        let n = "LuskoDictationTests.testCustomWordsFixMishearingsWholeWordsOnly"
        let words = [LuskoDictationWord(word: "zenith", heard: "be spent"), LuskoDictationWord(word: "Lusko"), LuskoDictationWord(word: "moth", heard: "both")]
        func fix(_ text: String) -> String { LuskoDictationVocabulary.apply(text, words: words) }
        suite.expect(fix("I deployed it to be spent today") == "I deployed it to zenith today", "\(n): the mishearing becomes the word: \(fix("I deployed it to be spent today"))")
        suite.expect(fix("I deployed it to BE   SPENT today.") == "I deployed it to zenith today.", "\(n): any case and any run of spaces still matches: \(fix("I deployed it to BE   SPENT today."))")
        suite.expect(fix("Be spent is down. Is be spent up? Yes") == "Zenith is down. Is zenith up? Yes",
                     "\(n): a sentence opening keeps its capital, mid-sentence does not: \(fix("Be spent is down. Is be spent up? Yes"))")
        suite.expect(fix("It was unbe spent and be spenting") == "It was unbe spent and be spenting", "\(n): nothing changes inside other words: \(fix("It was unbe spent and be spenting"))")
        suite.expect(fix("both of them, bothers") == "moth of them, bothers", "\(n): whole words only: \(fix("both of them, bothers"))")
        suite.expect(fix("lusko and LUSKO and Lusko.") == "Lusko and Lusko and Lusko.", "\(n): a listed word gets its own spelling: \(fix("lusko and LUSKO and Lusko."))")
        suite.expect(fix("the be spent, lusko") == "the zenith, Lusko", "\(n): punctuation after a match is kept: \(fix("the be spent, lusko"))")
        suite.expect(fix("") == "" && LuskoDictationVocabulary.apply("be spent", words: []) == "be spent", "\(n): empty text and an empty list are untouched")
        let longer = [LuskoDictationWord(word: "Be", heard: "bee"), LuskoDictationWord(word: "zenith", heard: "be spent")]
        suite.expect(LuskoDictationVocabulary.apply("a bee and be spent", words: longer) == "a Be and zenith", "\(n): the phrase wins over the shorter word inside it")
        suite.expect(LuskoDictationVocabulary.apply("price is $5.00 (a+b)", words: [LuskoDictationWord(word: "x", heard: "$5.00"), LuskoDictationWord(word: "ab", heard: "(a+b)")]) == "price is x ab",
                     "\(n): regex characters in a phrase are literal")
        // The stored list: trimmed, de-duplicated, empty entries dropped, garbage is an empty list.
        let stored = LuskoDictationVocabulary.encode([LuskoDictationWord(word: "  zenith ", heard: " be   spent"), LuskoDictationWord(word: "", heard: "x"),
                                                      LuskoDictationWord(word: "Zenith", heard: "be spent"), LuskoDictationWord(word: "moth")])
        suite.expect(LuskoDictationVocabulary.decode(stored) == [LuskoDictationWord(word: "zenith", heard: "be spent"), LuskoDictationWord(word: "moth", heard: "")],
                     "\(n): the stored list is tidied: \(LuskoDictationVocabulary.decode(stored))")
        suite.expect(LuskoDictationVocabulary.decode("not json").isEmpty && LuskoDictationVocabulary.decode("{\"a\":1}").isEmpty, "\(n): garbage reads as an empty list")
        suite.expect(LuskoDictationVocabulary.hints(words) == ["zenith", "Lusko", "moth"], "\(n): the hints are the words, once each: \(LuskoDictationVocabulary.hints(words))")
        suite.expect(LuskoDictationVocabulary.preferredSpellings(words) == ["zenith (often mis-heard as be spent)", "Lusko", "moth (often mis-heard as both)"],
                     "\(n): the model's lines: \(LuskoDictationVocabulary.preferredSpellings(words))")
    }

    private static func microphoneChoice(_ suite: TestSuite) {
        let n = "LuskoDictationTests.testTheMicrophoneChoiceIsStoredByUIDAndFallsBack"
        let usb = LuskoDictationInputDevice(uid: "AppleUSBAudioEngine:Shure:MV7:1234", name: "Shure MV7")
        let builtIn = LuskoDictationInputDevice(uid: "BuiltInMicrophoneDevice", name: "MacBook Pro Microphone")
        let both = [builtIn, usb]
        suite.expect(LuskoDictationInputChoice.resolve(saved: "", available: both) == .init(device: nil, fellBack: false), "\(n): empty is the System default, no fallback")
        suite.expect(LuskoDictationInputChoice.resolve(saved: usb.uid, available: both) == .init(device: usb, fellBack: false), "\(n): a connected saved device is used")
        suite.expect(LuskoDictationInputChoice.resolve(saved: usb.uid, available: [builtIn]) == .init(device: nil, fellBack: true), "\(n): an unplugged device falls back to the System default")
        suite.expect(LuskoDictationInputChoice.resolve(saved: usb.uid, available: both + []) .device?.uid == "AppleUSBAudioEngine:Shure:MV7:1234"
                        && LuskoDictationInputChoice.resolve(saved: usb.uid, available: [usb, builtIn]).device == usb, "\(n): the order of the list does not matter, the UID does")
        let rows = LuskoDictationInputChoice.pickerRows(saved: usb.uid, savedName: "Shure MV7", available: [builtIn]).map { "\($0.uid)|\($0.title)" }
        suite.expect(rows == ["|System default", "BuiltInMicrophoneDevice|MacBook Pro Microphone", "AppleUSBAudioEngine:Shure:MV7:1234|Shure MV7 (not connected, using System default)"],
                     "\(n): the picker names the unplugged choice: \(rows)")
        let plain = LuskoDictationInputChoice.pickerRows(saved: "", savedName: "", available: both).map(\.title)
        suite.expect(plain == ["System default", "MacBook Pro Microphone", "Shure MV7"], "\(n): a default choice adds no extra line: \(plain)")
        // Persisted in preferences by UID, and read back on the next recording with no restart.
        let name = "com.vorssaint.tests.mixer-dictation-device.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.register(defaults: LuskoDictationDefaults.registered)
        suite.expect(LuskoDictationDefaults.inputDevice(defaults: defaults) == "", "\(n): a clean install uses the System default")
        defaults.set(usb.uid, forKey: LuskoDictationDefaults.inputDeviceKey)
        suite.expect(LuskoDictationDefaults.inputDevice(defaults: defaults) == "AppleUSBAudioEngine:Shure:MV7:1234", "\(n): the UID is what is stored")
        defaults.set(LuskoDictationVocabulary.encode([LuskoDictationWord(word: "zenith", heard: "be spent")]), forKey: LuskoDictationDefaults.wordsKey)
        suite.expect(LuskoDictationSettings.current(defaults: defaults).words == [LuskoDictationWord(word: "zenith", heard: "be spent")],
                     "\(n): the next dictation sees a changed word list without a restart")
    }

    @MainActor private static func customWordsReach(_ suite: TestSuite) {
        let n = "LuskoDictationTests.testCustomWordsReachTheRecognizerAndTheCleaner"
        let words = [LuskoDictationWord(word: "zenith", heard: "be spent"), LuskoDictationWord(word: "Lusko")]
        // Session -> transcriber: the hint words; and the words after the engine are fixed before they are delivered.
        let rig = Rig(.text("I deployed it to be spent today"), settings: LuskoDictationSettings(output: .copy, words: words))
        rig.dictate()
        suite.expect(rig.transcriber.hints == [["zenith", "Lusko"]], "\(n): the transcriber is handed the hint words: \(rig.transcriber.hints)")
        suite.expect(rig.output.events == ["copy:I deployed it to zenith today"], "\(n): the mishearing is fixed in what is delivered: \(rig.output.events)")
        let none = Rig(.text("hello"), settings: LuskoDictationSettings(output: .copy))
        none.dictate()
        suite.expect(none.transcriber.hints == [[]], "\(n): no words, no hints: \(none.transcriber.hints)")
        // The cleaner is told the spellings, and its answer is fixed too.
        final class Spy: LuskoDictationCleaning, @unchecked Sendable {
            var spellings: [String] = []
            func clean(_ text: String, preferredSpellings: [String]) async -> LuskoDictationCleanOutcome { spellings = preferredSpellings; return .cleaned("Be spent is fine.") }
        }
        let spy = Spy()
        let tidy = Rig(.text("um be spent is fine"), settings: LuskoDictationSettings(output: .copy, cleanup: true, words: words), cleaner: spy)
        tidy.dictate()
        suite.expect(spy.spellings == ["zenith (often mis-heard as be spent)", "Lusko"], "\(n): the cleaner gets the spellings: \(spy.spellings)")
        suite.expect(tidy.output.events == ["copy:Zenith is fine."], "\(n): the tidied words are fixed as well: \(tidy.output.events)")
        // The real prompt carries them; without words it is the plain prompt.
        let prompt = LuskoDictationAICleanup.prompt(preferredSpellings: ["zenith (often mis-heard as be spent)", "Lusko"])
        suite.expect(prompt.hasPrefix(LuskoDictationAICleanup.systemPrompt) && prompt.hasSuffix("write it exactly this way: zenith (often mis-heard as be spent); Lusko."),
                     "\(n): the prompt lists the spellings: \(prompt)")
        suite.expect(LuskoDictationAICleanup.prompt(preferredSpellings: []) == LuskoDictationAICleanup.systemPrompt, "\(n): no words, the prompt is unchanged")
        let provider = RecordingProvider(reply: "Hello.")
        _ = blocking { await LuskoDictationAICleanup(provider: { .success(provider) }).clean("hello", preferredSpellings: ["zenith"]) }
        suite.expect(provider.requests.first?.messages.first?.text.hasSuffix("write it exactly this way: zenith.") == true, "\(n): the model's request carries the spellings")
        // The recognizer's own request: before macOS 26 the SFSpeech request; on macOS 26 the analyzer's context.
        let request = FilerSpeech.legacyRequest(url: URL(fileURLWithPath: "/tmp/none.wav"), contextualStrings: ["zenith", "Lusko"])
        suite.expect(request.contextualStrings == ["zenith", "Lusko"] && request.requiresOnDeviceRecognition && !request.shouldReportPartialResults,
                     "\(n): the legacy request carries the hint words and stays on device: \(request.contextualStrings)")
        if #available(macOS 26.0, *) {
            let context = FilerSpeech.analysisContext(contextualStrings: ["zenith", "Lusko"])
            suite.expect(context.contextualStrings[.general] == ["zenith", "Lusko"], "\(n): the analyzer context carries the hint words")
        }
    }

    // MARK: registration

    private static func registration(_ suite: TestSuite) {
        let n = "LuskoDictationTests.testRegistrationAndDefaults"
        let d = LuskoDictationFeature.descriptor
        suite.expect(d.id == "dictation" && d.settingsPageID == "dictation" && d.panelSectionID == nil && !d.isInstanced
                        && d.permissions == [.microphone, .accessibility] && d.enabledKeys == ["mixer.dictation.hotkeyEnabled"] && d.title == "Dictation",
                     "\(n): id, page, permissions, the hotkey switch as the enable key")
        suite.expect(!d.availableByDefault && LuskoRegistry.defaults["featureAvailable.dictation"] as? Bool == false
                        && !LuskoRegistry.firstRunInstalled.contains(.dictation),
                     "\(n): ships uninstalled, including on a clean install")
        suite.expect(AppFeature.dictation.rawValue == "dictation" && LuskoRegistry.settingsDestination(for: .dictation).page == .mixer("dictation"),
                     "\(n): the hub row opens the dictation page")
        suite.expect(LuskoNavCatalog.item(forID: "dictation")?.category == .clipboardText && LuskoNavCatalog.item(forID: "dictation")?.isApp == true
                        && LuskoAppOpenPlan.kind(for: "dictation") == .action,
                     "\(n): it is an app in Clipboard & Text that starts an action, not a window")
        let r = LuskoDictationDefaults.registered
        suite.expect(r.count == 8 && r["mixer.dictation.maxMinutes"] as? Int == 2 && r["mixer.dictation.inputDevice"] as? String == "" && r["mixer.dictation.inputDeviceName"] as? String == "" && r["mixer.dictation.words"] as? String == "[]" && r["mixer.dictation.hotkeyEnabled"] as? Bool == true && r["mixer.dictation.hotkey"] as? String == "control+option:2"
                        && r["mixer.dictation.output"] as? String == "both" && r["mixer.dictation.cleanup"] as? Bool == false,
                     "\(n): eight registered keys (the microphone is the System default, the word list empty); hotkey on, Control-Option-D, output both, cleanup off: \(r)")
        suite.expect(LuskoRegistry.preferenceDefaults["mixer.dictation.output"] as? String == "both",
                     "\(n): the keys reach Defaults.registeredDefaults, and so SettingsBackup")
        let domain = "com.vorssaint.tests.mixer-dictation.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        suite.expect(LuskoDictationDefaults.output(defaults: defaults) == .both && !LuskoDictationDefaults.cleanup(defaults: defaults)
                        && LuskoDictationDefaults.hotkeyEnabled(defaults: defaults) && LuskoDictationDefaults.hotkey(defaults: defaults) == LuskoDictationDefaults.defaultHotkey,
                     "\(n): nothing saved gives the defaults")
        defaults.set("copy", forKey: "mixer.dictation.output")
        defaults.set(true, forKey: "mixer.dictation.cleanup")
        suite.expect(LuskoDictationDefaults.output(defaults: defaults) == .copy && LuskoDictationDefaults.cleanup(defaults: defaults), "\(n): saved values come back")
        suite.expect(LuskoDictationDefaults.maxSeconds(defaults: defaults) == 120 && LuskoDictationDefaults.transcriptionTimeout(defaults: defaults) == 120,
                     "\(n): nothing saved keeps the two-minute limit and a two-minute transcription timeout")
        suite.expect(LuskoDictationDefaults.allKeys.contains("mixer.dictation.maxMinutes"), "\(n): the limit travels with export, import and reset")
        for (minutes, seconds, timeout) in [(1, 60.0, 120.0), (2, 120.0, 120.0), (5, 300.0, 300.0), (10, 600.0, 600.0)] {
            defaults.set(minutes, forKey: "mixer.dictation.maxMinutes")
            suite.expect(LuskoDictationDefaults.maxSeconds(defaults: defaults) == seconds && LuskoDictationDefaults.transcriptionTimeout(defaults: defaults) == timeout,
                         "\(n): \(minutes) minutes gives a \(seconds)s limit and a \(timeout)s transcription timeout")
        }
        for junk in [0, -5, 3, 60, 100000] {
            defaults.set(junk, forKey: "mixer.dictation.maxMinutes")
            suite.expect(LuskoDictationDefaults.maxSeconds(defaults: defaults) == 120, "\(n): \(junk) minutes is not a choice, so the default holds")
        }
        defaults.set("ten", forKey: "mixer.dictation.maxMinutes")
        suite.expect(LuskoDictationDefaults.maxSeconds(defaults: defaults) == 120, "\(n): a non-number falls back to the default")
        suite.expect(LuskoDictationAICleanup(provider: { .failure(.notEnabled) }).timeout(forCharacters: 100) == 30
                        && LuskoDictationAICleanup(provider: { .failure(.notEnabled) }).timeout(forCharacters: 9_000) == 180,
                     "\(n): cleanup keeps its 30s floor and gives a long passage more time")
        defaults.set("telepathy", forKey: "mixer.dictation.output")
        defaults.set("not a shortcut", forKey: "mixer.dictation.hotkey")
        suite.expect(LuskoDictationDefaults.output(defaults: defaults) == .both && LuskoDictationDefaults.hotkey(defaults: defaults) == LuskoDictationDefaults.defaultHotkey,
                     "\(n): garbage falls back to both and the default shortcut")
    }

    // MARK: the path

    @MainActor private static func holdModes(_ suite: TestSuite) {
        let n = "LuskoDictationTests.testHoldPasteCopyAndBoth"
        let before = recordingFiles().count
        for (mode, events, delivery) in [
            (LuskoDictationOutputMode.both, ["copy:hello world", "paste:hello world:keep=true"], LuskoDictationDelivery.pastedAndCopied),
            (.paste, ["paste:hello world:keep=false"], .pasted),
            (.copy, ["copy:hello world"], .copied),
        ] {
            let rig = Rig(.text("  hello world \n"), settings: LuskoDictationSettings(output: mode))
            rig.session.press()
            suite.expect(rig.session.state == .recording(.hold) && rig.audio.started == 1 && rig.indicator.shown.last == .listening(canClickToStop: false),
                         "\(n) [\(mode)]: pressing starts one recording and shows the indicator, without a stop click")
            suite.expect(rig.output.events.isEmpty && rig.transcriber.heard.isEmpty, "\(n) [\(mode)]: nothing is pasted or copied while the key is down")
            rig.clock.advance(2)
            rig.session.release()
            suite.expect(rig.session.state == .working && rig.audio.stopped == 1 && rig.indicator.shown == [.listening(canClickToStop: false)]
                            && rig.indicator.hidden == 1,
                         "\(n) [\(mode)]: letting go stops the recording and the pill goes, with nothing to say it is working: \(rig.indicator.shown)")
            rig.wait()
            suite.expect(rig.output.events == events, "\(n) [\(mode)]: the trimmed words go where chosen, in order: \(rig.output.events)")
            suite.expect(rig.indicator.shown == [.listening(canClickToStop: false)],
                         "\(n) [\(mode)]: the words arrive with no pasted or copied message: \(rig.indicator.shown)")
            suite.expect(rig.results.all == [.delivered(delivery, characters: 11, cleanupNote: nil)] && rig.session.state == .idle,
                         "\(n) [\(mode)]: one result, \(delivery), 11 characters, back to idle: \(rig.results.all)")
            suite.expect(rig.transcriber.heard.count == 1 && rig.transcriber.heard[0].exists && rig.transcriber.heard[0].language == "",
                         "\(n) [\(mode)]: the engine was given a real recording file, in this Mac's language")
            suite.expect(rig.audio.made.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) }, "\(n) [\(mode)]: the recording is deleted once read")
            suite.expect(!rig.results.all.map(\.message).joined().contains("hello"), "\(n) [\(mode)]: the message never repeats the words")
        }
        suite.expect(recordingFiles().count == before, "\(n): no recording file is left in the temporary folder")
    }

    @MainActor private static func accessibility(_ suite: TestSuite) {
        let n = "LuskoDictationTests.testPasteNeedsAccessibilityOrFallsBackToCopy"
        for (mode, events) in [(LuskoDictationOutputMode.paste, ["copy:hi there"]), (.both, ["copy:hi there"])] {
            let rig = Rig(.text("hi there"), settings: LuskoDictationSettings(output: mode))
            rig.permissions.canPaste = false
            rig.dictate()
            suite.expect(rig.output.events == events, "\(n) [\(mode)]: without Accessibility the words are copied and nothing is pasted: \(rig.output.events)")
            suite.expect(rig.results.all == [.delivered(.copiedNoAccessibility, characters: 8, cleanupNote: nil)]
                            && rig.indicator.shown.contains(.message(LuskoDictationStrings.copiedNoAccessibility)),
                         "\(n) [\(mode)]: and the person is told why: \(rig.results.all)")
        }
        let copyOnly = Rig(.text("hi there"), settings: LuskoDictationSettings(output: .copy))
        copyOnly.permissions.canPaste = false
        copyOnly.dictate()
        suite.expect(copyOnly.results.all == [.delivered(.copied, characters: 8, cleanupNote: nil)], "\(n): copy-only needs no Accessibility and says nothing about it")
        for (mode, events) in [(LuskoDictationOutputMode.paste, ["paste:x y:keep=false", "copy:x y"]), (.both, ["copy:x y", "paste:x y:keep=true"])] {
            let busy = Rig(.text("x y"), settings: LuskoDictationSettings(output: mode))
            busy.output.pasteStarts = false
            busy.dictate()
            suite.expect(busy.output.events == events && busy.results.all == [.delivered(.copiedPasteBusy, characters: 3, cleanupNote: nil)],
                         "\(n) [\(mode)]: a paste that could not start still leaves the words on the clipboard: \(busy.output.events)")
        }
    }

    @MainActor private static func slip(_ suite: TestSuite) {
        let n = "LuskoDictationTests.testASlipOfTheFingerIsIgnored"
        let before = recordingFiles().count
        let rig = Rig()
        rig.dictate(holding: 0.1)
        suite.expect(rig.results.all == [.tooShort] && rig.transcriber.heard.isEmpty && rig.output.events.isEmpty && rig.session.state == .idle,
                     "\(n): 0.1 s is a tap: nothing is read, copied or pasted: \(rig.results.all)")
        suite.expect(recordingFiles().count == before, "\(n): and the recording is thrown away")
        let empty = Rig()
        empty.audio.samples = nil
        empty.dictate()
        suite.expect(empty.results.all == [.tooShort] && empty.transcriber.heard.isEmpty, "\(n): a recording with no sound in it is the same")
        let edge = Rig()
        edge.dictate(holding: 0.45)
        suite.expect(edge.results.all == [.delivered(.pastedAndCopied, characters: 11, cleanupNote: nil)], "\(n): a hold just over the 0.4 s minimum counts")
        let stray = Rig()
        stray.session.release()
        suite.expect(stray.session.state == .idle && stray.audio.started == 0 && stray.audio.stopped == 0, "\(n): a release with no press does nothing")
        let twice = Rig()
        twice.session.press(); twice.session.press()
        suite.expect(twice.audio.started == 1, "\(n): a second press while the key is down starts nothing more")
        twice.session.shutdown()
    }

    @MainActor private static func permissions(_ suite: TestSuite) {
        let n = "LuskoDictationTests.testPermissionsAreAskedCleanly"
        let ask = Rig()
        ask.permissions.mic = .needsPrompt
        ask.session.press()
        suite.expect(ask.permissions.micRequests == 1 && ask.audio.started == 0 && ask.session.state == .idle && ask.results.all == [.microphoneAsked],
                     "\(n): an undecided microphone is asked for once and nothing is recorded that press: \(ask.results.all)")
        ask.session.release()
        suite.expect(ask.audio.stopped == 0 && ask.transcriber.heard.isEmpty, "\(n): and the release that follows does nothing")
        let denied = Rig()
        denied.permissions.mic = .denied
        denied.session.press()
        suite.expect(denied.permissions.micRequests == 0 && denied.results.all == [.microphoneDenied] && denied.audio.started == 0
                        && denied.indicator.shown.last == .message(LuskoDictationStrings.microphoneDenied),
                     "\(n): a refused microphone is not asked again; the person is told where to turn it on")
        let speech = Rig()
        speech.permissions.speechState = .needsPrompt
        speech.session.press()
        suite.expect(speech.permissions.speechRequests == 1 && speech.audio.started == 0 && speech.results.all == [.speechAsked], "\(n): Speech Recognition (before macOS 26) is asked for the same way")
        let speechOff = Rig()
        speechOff.permissions.speechState = .denied
        speechOff.session.press()
        suite.expect(speechOff.results.all == [.speechDenied] && speechOff.audio.started == 0, "\(n): and a refusal is reported")
        let broken = Rig()
        struct NoMic: LocalizedError { var errorDescription: String? { "There is no microphone to listen to." } }
        broken.audio.startError = NoMic()
        broken.session.press()
        suite.expect(broken.session.state == .idle && broken.results.all == [.failed("There is no microphone to listen to.")]
                        && broken.results.all[0].message == "Dictation could not start: There is no microphone to listen to.",
                     "\(n): a microphone that will not start is a plain message, and the session is free again")
        broken.audio.startError = nil
        broken.results.all = []
        broken.dictate()
        suite.expect(broken.results.all.count == 1 && broken.audio.started == 1, "\(n): and the next try works")
    }

    @MainActor private static func toggled(_ suite: TestSuite) {
        let n = "LuskoDictationTests.testToggledRecordingStopsOnTheKeyTheIndicatorOrTheLimit"
        let byKey = Rig()
        byKey.session.startToggled()
        suite.expect(byKey.session.state == .recording(.toggle) && byKey.indicator.shown.last == .listening(canClickToStop: true), "\(n): started from the Command Bar, the indicator can be clicked to stop")
        byKey.session.release()
        suite.expect(byKey.session.state == .recording(.toggle), "\(n): a key-up does not end a toggled recording")
        byKey.clock.advance(3)
        byKey.session.press()
        byKey.wait()
        suite.expect(byKey.results.all == [.delivered(.pastedAndCopied, characters: 11, cleanupNote: nil)], "\(n): pressing the shortcut ends it and delivers: \(byKey.results.all)")
        let byClick = Rig()
        byClick.session.startToggled()
        byClick.clock.advance(3)
        byClick.session.stop()
        byClick.wait()
        suite.expect(byClick.results.all.count == 1, "\(n): the indicator's stop delivers too")
        let limited = Rig()
        limited.session.maxSeconds = 0.05
        limited.session.startToggled()
        limited.clock.advance(60)
        limited.wait()
        suite.expect(limited.results.all == [.delivered(.pastedAndCopied, characters: 11, cleanupNote: nil)] && limited.audio.stopped == 1,
                     "\(n): the time limit ends a forgotten recording by itself")
        let idleStop = Rig()
        idleStop.session.stop()
        suite.expect(idleStop.audio.stopped == 0 && idleStop.session.state == .idle, "\(n): stop with nothing recording does nothing")
        let busy = Rig()
        busy.session.startToggled(); busy.session.startToggled()
        suite.expect(busy.audio.started == 1, "\(n): starting twice records once")
        busy.session.shutdown()
    }

    @MainActor private static func failures(_ suite: TestSuite) {
        let n = "LuskoDictationTests.testSilenceAndEngineFailuresSayWhy"
        let silent = Rig(.silent)
        silent.dictate()
        suite.expect(silent.results.all == [.nothingHeard] && silent.output.events.isEmpty && silent.session.state == .idle, "\(n): silence pastes and copies nothing, and says so")
        suite.expect(silent.indicator.shown == [.listening(canClickToStop: false), .message("Nothing heard")],
                     "\(n): the waveform, then one small line: \(silent.indicator.shown)")
        let end = Date().addingTimeInterval(2)
        while silent.indicator.hidden < 2, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        suite.expect(silent.indicator.hidden == 2, "\(n): the pill went when the recording ended, and the line goes by itself: \(silent.indicator.hidden)")
        let blank = Rig(.text("  \n "))
        blank.dictate()
        suite.expect(blank.results.all == [.nothingHeard] && blank.output.events.isEmpty, "\(n): whitespace is silence")
        let reason = "This Mac has no speech reader for the language tlh-XX."
        let down = Rig(.unavailable(reason))
        down.dictate()
        suite.expect(down.results.all == [.unavailable(reason)] && down.output.events.isEmpty && down.results.all[0].message == reason
                        && down.audio.made.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) },
                     "\(n): an engine that cannot read gives its plain reason, and the recording is still deleted")
        suite.expect(LuskoDictationOnDeviceTranscriber.plain("This Mac has no speech reader for the language fr, so only the pictures and properties are used.") == "This Mac has no speech reader for the language fr.",
                     "\(n): Filer's wording about pictures is trimmed from the reason")
        suite.expect(LuskoDictationOnDeviceTranscriber.map(.unreadable("broken")) == .unavailable("broken") && LuskoDictationOnDeviceTranscriber.map(.silent) == .silent
                        && LuskoDictationOnDeviceTranscriber.map(.text("a b", language: "en-US")) == .text("a b"), "\(n): Filer's outcomes map one to one")
    }

    @MainActor private static func cleanup(_ suite: TestSuite) {
        let n = "LuskoDictationTests.testCleanupIsOffByDefaultAndFallsBackToTheWords"
        let off = Rig(.text("um so hello"), settings: LuskoDictationSettings(output: .copy, cleanup: false), cleaner: FakeCleaner(outcome: .cleaned("SHOULD NOT BE USED")))
        off.dictate()
        suite.expect(off.output.events == ["copy:um so hello"], "\(n): with the switch off the words go through untouched: \(off.output.events)")
        suite.expect(!LuskoDictationSettings().cleanup, "\(n): the switch is off in a fresh settings value")
        let on = Rig(.text("um so hello"), settings: LuskoDictationSettings(output: .copy, cleanup: true), cleaner: FakeCleaner(outcome: .cleaned("So, hello.")))
        on.dictate()
        suite.expect(on.output.events == ["copy:So, hello."] && on.results.all == [.delivered(.copied, characters: 10, cleanupNote: nil)], "\(n): with it on the tidied words are used: \(on.output.events)")
        let skipped = Rig(.text("um so hello"), settings: LuskoDictationSettings(output: .copy, cleanup: true), cleaner: FakeCleaner(outcome: .skipped("it took too long")))
        skipped.dictate()
        suite.expect(skipped.output.events == ["copy:um so hello"], "\(n): a pass that could not run leaves the words as spoken")
        suite.expect(skipped.results.all.first?.message == "\(LuskoDictationStrings.copied) Not tidied by the model (it took too long). The words are as spoken.",
                     "\(n): and the settings page says why: \(skipped.results.all.first?.message ?? "-")")
        suite.expect(skipped.indicator.shown == [.listening(canClickToStop: false)],
                     "\(n): but nothing pops up about it, because the words still arrived: \(skipped.indicator.shown)")
        let none = Rig(.text("um so hello"), settings: LuskoDictationSettings(output: .copy, cleanup: true), cleaner: nil)
        none.dictate()
        suite.expect(none.output.events == ["copy:um so hello"] && none.results.all.first?.message.contains(LuskoDictationStrings.cleanupNotReady) == true,
                     "\(n): no cleaner at all is the same as a model that is not ready")
    }

    private static func gate(_ suite: TestSuite) {
        let n = "LuskoDictationTests.testTheAIGateDecidesWhetherCleanupRuns"
        // The real gate, with the master AI switch off: no provider exists, so nothing can be sent.
        let closed = LuskoAIGate(keys: LuskoInMemoryAIKeyStore()).provider(config: LuskoAIConfig(), capability: .text)
        let closedOutcome = blocking { await LuskoDictationAICleanup(provider: { closed }).clean("hello there") }
        suite.expect(closedOutcome == .skipped("AI is turned off in Lusko"), "\(n): the closed gate skips the pass with a plain reason: \(closedOutcome)")
        // The real gate, AI on, a provider chosen, but no consent from the person: still refused, before any request.
        var config = LuskoAIConfig()
        config.enabled = true
        config.providers = [LuskoAIProviderConfig(id: "remote", kind: .openAICompatible, displayName: "Remote", baseURL: "https://example.invalid/v1", models: ["text": "m"])]
        config.textProvider = "remote"
        let unconsented = LuskoAIGate(keys: LuskoInMemoryAIKeyStore()).provider(config: config, capability: .text)
        let unconsentedOutcome = blocking { await LuskoDictationAICleanup(provider: { unconsented }).clean("hello there") }
        suite.expect(unconsentedOutcome == .skipped("Dictation has not been allowed to use it yet. Check Lusko settings, AI Models"), "\(n): a hosted model nobody agreed to is never asked: \(unconsentedOutcome)")
        // A provider that answers: the words go as the user message under the tidy-up instruction, nothing structured, nothing logged.
        let provider = RecordingProvider(reply: "  Hello there.\n")
        let answered = blocking { await LuskoDictationAICleanup(provider: { .success(provider) }).clean("um hello there") }
        let request = provider.requests.first
        suite.expect(answered == .cleaned("Hello there.") && provider.requests.count == 1, "\(n): an answering model returns the trimmed words: \(answered)")
        suite.expect(request?.messages.map(\.role) == [.system, .user] && request?.messages.last?.text == "um hello there"
                        && request?.messages.first?.text == LuskoDictationAICleanup.systemPrompt && request?.schema == nil
                        && request?.fileNames == [] && request?.hasImages == false,
                     "\(n): one system instruction, the words as the user message, no schema, no file names, no images")
        let failing = RecordingProvider(reply: "", failure: .timedOut(30))
        suite.expect(blocking { await LuskoDictationAICleanup(provider: { .success(failing) }).clean("hello") } == .skipped("it took too long"), "\(n): a model that times out is skipped")
        suite.expect(LuskoDictationAICleanup.reason(.unsupported(LuskoAIStrikeAvailability.notDownloaded.message))
                     == "Strike's model is not downloaded yet. Download it in Lusko settings, AI Models, then choose this again",
                     "\(n): Strike's own reason is passed through")
        suite.expect(LuskoDictationAICleanup.reason(.unsupported("x")) == "no model is chosen for text", "\(n): other unsupported keeps its wording")
        let unreachable = RecordingProvider(reply: "", failure: .notFound("no server"))
        suite.expect(blocking { await LuskoDictationAICleanup(provider: { .success(unreachable) }).clean("hello") } == .skipped("it could not be reached"), "\(n): an unreachable model is skipped")
        suite.expect(LuskoDictationAICleanup.accepted("", original: "hello") == nil
                        && LuskoDictationAICleanup.accepted(String(repeating: "blah ", count: 200), original: "hello there") == nil
                        && LuskoDictationAICleanup.accepted("\"Hello there.\"", original: "hello there") == "Hello there."
                        && LuskoDictationAICleanup.accepted("Hello there.", original: "hello there") == "Hello there.",
                     "\(n): an empty or runaway answer is refused; a quoted one is unquoted")
    }

    // MARK: the central model

    /// Dictation's clean-up goes through the model that Lusko settings, AI Models names for Dictation, and the consent that decides it is Dictation's own.
    private static func central(_ suite: TestSuite) {
        let n = "LuskoDictationTests.testTheCentralModelChoosesWhatDictationCleansWith"
        let ollama = LuskoAIProviderConfig(id: "ollama", kind: .openAICompatible, displayName: "Ollama", baseURL: "http://localhost:11434/v1", models: ["text": "llama3.1:8b"])
        let cloud = LuskoAIProviderConfig(id: "cloud", kind: .openAICompatible, displayName: "Cloud", baseURL: "https://api.example.com/v1", models: ["text": "m"])
        let keys = LuskoInMemoryAIKeyStore()
        try? keys.write("sk-test", providerID: "cloud")
        func clean(_ central: LuskoAICentralConfig, strike: StrikeStub = StrikeStub(), server: ServerStub = ServerStub()) -> LuskoDictationCleanOutcome {
            var gate = LuskoAIGate(keys: keys, strikeEngine: strike)
            gate.makeTransport = { server }
            let answer = gate.provider(config: LuskoAICentral.gateConfig(tool: .dictation, toolEnabled: true, central: central), capability: .text)
            return blocking { await LuskoDictationAICleanup(provider: { answer }).clean("um hello there") }
        }

        // C3a: what existing users have (the migration's pin) is the on-device model. Nothing is sent over the network.
        var pinned = LuskoAICentralConfig()
        pinned.setProvider(ollama)
        pinned.setDefaults(text: "ollama", pictures: nil)
        pinned.setSelection(tool: .dictation, text: "strike")
        let strike = StrikeStub(), server = ServerStub()
        suite.expect(clean(pinned, strike: strike, server: server) == .cleaned("Hello there.") && strike.count == 1 && server.requestedHosts.isEmpty,
                     "\(n): pinned to the on-device model, the tidy-up uses it even though the default is another model, and nothing goes to a server")

        // D1: the on-device model's availability does not depend on Strike's typing switch (it is not an input at all), only on install, helper and files.
        typealias A = LuskoAIStrikeAvailability
        suite.expect(A.resolve(installed: true, helperPresent: true, modelReady: true) == .ready
                        && A.resolve(installed: true, helperPresent: true, modelReady: false) == .notDownloaded
                        && A.resolve(installed: true, helperPresent: false, modelReady: true) == .noHelper
                        && A.resolve(installed: false, helperPresent: true, modelReady: true) == .off,
                     "\(n): the model is ready whenever Strike is installed, the helper is present and the model is on disk")

        // C3b: a local OpenAI-compatible server is used with no agreement (it never leaves this Mac).
        var local = pinned
        local.setSelection(tool: .dictation, text: "ollama")
        let strike2 = StrikeStub(), server2 = ServerStub()
        suite.expect(clean(local, strike: strike2, server: server2) == .cleaned("Hello there.") && server2.requestedHosts == ["localhost"] && strike2.count == 0,
                     "\(n): set to a local server, the tidy-up asks that server (\(server2.requestedHosts))")

        // C3b: a model on the internet with no agreement from Dictation: the words stay as spoken, the reason says so, and nothing is sent.
        var remote = pinned
        remote.setProvider(cloud)
        remote.setSelection(tool: .dictation, text: "cloud")
        let server3 = ServerStub()
        let refused = clean(remote, server: server3)
        suite.expect(refused == .skipped("Dictation has not been allowed to use it yet. Check Lusko settings, AI Models") && server3.requestedHosts.isEmpty,
                     "\(n): a cloud model without Dictation's agreement is refused with the reason, and nothing is sent: \(refused)")

        // Another tool's agreement does not open it for Dictation.
        remote.recordConsent(tool: .filer, providerID: "cloud")
        remote.recordConsent(tool: .clipboardOrganizer, providerID: "cloud")
        let server4 = ServerStub()
        suite.expect(clean(remote, server: server4) == refused && server4.requestedHosts.isEmpty,
                     "\(n): Filer's and Clipboard's agreements do not widen to Dictation")

        // With Dictation's own agreement it is used.
        remote.recordConsent(tool: .dictation, providerID: "cloud")
        let server5 = ServerStub()
        suite.expect(clean(remote, server: server5) == .cleaned("Hello there.") && server5.requestedHosts == ["api.example.com"],
                     "\(n): with Dictation's own agreement the cloud model answers (\(server5.requestedHosts))")

        // Moving the model's address voids the agreement.
        var moved = cloud
        moved.setBaseURL("https://other.example.net/v1")
        remote.setProvider(moved)
        let server6 = ServerStub()
        suite.expect(clean(remote, server: server6) == refused && server6.requestedHosts.isEmpty, "\(n): a changed address needs the agreement again")
    }

    // MARK: the real engine

    private static func spoken(_ sentence: String) -> (samples: [Float], sampleRate: Double)? {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("dictation-say-\(UUID().uuidString).aiff")
        defer { try? FileManager.default.removeItem(at: url) }
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-o", url.path, sentence]
        guard (try? say.run()) != nil else { return nil }
        say.waitUntilExit()
        guard say.terminationStatus == 0 else { return nil }
        return LuskoDictationRecording.samples(of: url)
    }

    /// The fake microphone plays back speech made by `say`; everything after it is shipped code: the WAV writer, the
    /// on-device engine (`FilerSpeech`) and the session. Only the output is a fake.
    @MainActor private static func realEngine(_ suite: TestSuite) {
        let n = "LuskoDictationTests.testTheRealSpeechEngineHearsARecording"
        guard let voice = spoken("Clone the repository from GitHub, then add two cups of flour and one egg to the bowl.") else {
            suite.expect(false, "\(n): the spoken fixture could not be made (needs /usr/bin/say)")
            return
        }
        let before = recordingFiles().count
        let rig = Rig(settings: LuskoDictationSettings(output: .both), transcriber: LuskoDictationOnDeviceTranscriber(timeout: 120))
        rig.audio.samples = voice.samples
        rig.audio.sampleRate = voice.sampleRate
        rig.dictate(holding: 5, timeout: 150)
        if case .unavailable(let reason)? = rig.results.all.first, TestSuite.speechAssetsUnavailable(reason) {
            suite.skip("\(n): no on-device speech assets on this host (\(reason))")
            // The privacy check still holds when the engine is missing: the recording must not be left behind.
            suite.expect(recordingFiles().count == before && rig.audio.made.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) }, "\(n): the recording is gone even when speech is unavailable")
            return
        }
        guard case .delivered(.pastedAndCopied, let characters, nil)? = rig.results.all.first, rig.results.all.count == 1 else {
            suite.expect(false, "\(n): a spoken sentence is delivered, got \(rig.results.all)")
            return
        }
        suite.expect(rig.output.events.count == 2 && rig.output.events[0].hasPrefix("copy:") && rig.output.events[1].hasPrefix("paste:") && rig.output.events[1].hasSuffix(":keep=true"),
                     "\(n): copied, then pasted with the words kept on the clipboard: \(rig.output.events)")
        let lower = rig.output.events[0].lowercased()
        suite.expect(lower.contains("repository") && lower.contains("github") && lower.contains("flour"), "\(n): what was said comes through the real engine: \(rig.output.events[0])")
        suite.expect(characters > 30, "\(n): the count is of the words, \(characters)")
        suite.expect(recordingFiles().count == before && rig.audio.made.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) }, "\(n): the recording is gone")
        // The recording writer on its own: float WAV, mono, the right length.
        let url = LuskoDictationRecording.write(voice.samples, sampleRate: voice.sampleRate)
        defer { url.map { try? FileManager.default.removeItem(at: $0) } }
        let file = url.flatMap { try? AVAudioFile(forReading: $0) }
        suite.expect(file?.processingFormat.channelCount == 1 && file?.length == AVAudioFramePosition(voice.samples.count)
                        && file?.processingFormat.sampleRate == voice.sampleRate,
                     "\(n): the written file is mono at the capture's rate and as long as the samples")
        suite.expect(LuskoDictationRecording.write([0.1, 0.2], sampleRate: 16_000) == nil && LuskoDictationRecording.write([], sampleRate: 16_000) == nil
                        && LuskoDictationRecording.write(Array(repeating: 0.1, count: 100), sampleRate: 0) == nil, "\(n): a recording too short to hold speech writes no file")
        let samples = LuskoDictationSamples()
        samples.begin(sampleRate: 100, maxSeconds: 2)
        samples.append(Array(repeating: 0.5, count: 150))
        samples.append(Array(repeating: 0.5, count: 150))
        let taken = samples.take()
        suite.expect(taken.samples.count == 200 && taken.sampleRate == 100 && samples.count == 0, "\(n): the collector stops at its limit and empties when taken")
    }

    @MainActor private static func chordCancel(_ suite: TestSuite) {
        let n = "LuskoDictationTests.testAChordCancelsAHeldRecordingWithNothingPasted"
        let held = Rig()
        held.session.press()
        held.clock.advance(2)
        held.session.cancelHold()   // right Command was held, then C: the monitor cancels
        held.session.release()      // the key-up that follows
        suite.expect(held.session.state == .idle && held.audio.cancelled == 1 && held.audio.stopped == 0 && held.indicator.hidden >= 1,
                     "\(n): the microphone is cancelled, not stopped, and the pill goes")
        suite.expect(held.output.events.isEmpty && held.transcriber.heard.isEmpty && held.results.all.isEmpty,
                     "\(n): nothing is transcribed, pasted, copied or reported")
        let toggled = Rig()
        toggled.session.startToggled()
        toggled.session.cancelHold()
        suite.expect(toggled.session.state == .recording(.toggle) && toggled.audio.cancelled == 0, "\(n): a toggled recording was started on purpose and a chord leaves it alone")
    }

    @MainActor private static func shutdown(_ suite: TestSuite) {
        let n = "LuskoDictationTests.testShuttingDownDropsARecordingAndKeepsNothing"
        let recording = Rig()
        recording.session.press()
        recording.session.shutdown()
        suite.expect(recording.session.state == .idle && recording.audio.cancelled == 1 && recording.indicator.hidden >= 1 && recording.transcriber.heard.isEmpty,
                     "\(n): uninstalling mid-recording cancels the microphone and hides the indicator")
        recording.session.release()
        suite.expect(recording.output.events.isEmpty && recording.audio.stopped == 0, "\(n): the key-up that follows does nothing")
        // Shut down while the engine is still reading: the words must not be delivered afterwards.
        final class Slow: LuskoDictationTranscribing, @unchecked Sendable {
            func transcribe(audio: URL, language: String, contextualStrings: [String]) async -> LuskoDictationTranscript {
                try? await Task.sleep(nanoseconds: 300_000_000)
                return .text("late words")
            }
        }
        let working = Rig(transcriber: Slow())
        working.session.press()
        working.clock.advance(2)
        working.session.release()
        suite.expect(working.session.state == .working, "\(n): the slow engine is still reading")
        working.session.shutdown()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        suite.expect(working.output.events.isEmpty && working.results.all.isEmpty && working.session.state == .idle, "\(n): late words are dropped, not delivered")
        suite.expect(!UserDefaults.standard.dictionaryRepresentation().values.contains { ($0 as? String)?.contains("late words") == true }, "\(n): the words are not stored in preferences")
    }

    /// Which results pop up a line. Hardcoded: the line is what the person reads.
    @MainActor private static func indicatorLines(_ suite: TestSuite) {
        let n = "LuskoDictationTests.testOnlyADictationThatMissedSaysAnything"
        let skippedNote = "Not tidied by the model (it took too long). The words are as spoken."
        let notReady = "Strike's model is not ready for this, so the words are as spoken."
        let quiet: [LuskoDictationResult] = [
            .delivered(.pasted, characters: 11, cleanupNote: nil),
            .delivered(.copied, characters: 11, cleanupNote: nil),
            .delivered(.pastedAndCopied, characters: 11, cleanupNote: nil),
            .delivered(.pastedAndCopied, characters: 11, cleanupNote: skippedNote),
            .delivered(.copied, characters: 11, cleanupNote: notReady),
        ]
        for result in quiet {
            suite.expect(result.indicatorMessage == nil, "\(n): \(result) arrives with nothing on screen: \(result.indicatorMessage ?? "nothing")")
        }
        let said: [(LuskoDictationResult, String)] = [
            (.nothingHeard, "Nothing heard"),
            (.tooShort, "Hold the shortcut while you speak"),
            (.microphoneAsked, "Allow the microphone, then hold the shortcut again"),
            (.microphoneDenied, "The microphone is off for Lusko. Turn it on in System Settings."),
            (.speechAsked, "Allow Speech Recognition, then hold the shortcut again"),
            (.speechDenied, "Speech Recognition is off for Lusko. Turn it on in System Settings."),
            (.unavailable("This Mac has no speech reader for the language tlh-XX."), "This Mac has no speech reader for the language tlh-XX."),
            (.failed("There is no microphone to listen to."), "Dictation could not start: There is no microphone to listen to."),
            (.delivered(.copiedNoAccessibility, characters: 8, cleanupNote: skippedNote), "Copied. Allow Accessibility in System Settings to paste automatically."),
            (.delivered(.copiedPasteBusy, characters: 3, cleanupNote: nil), "Copied. Another paste was still running, so press Command-V."),
        ]
        for (result, line) in said {
            suite.expect(result.indicatorMessage == line, "\(n): \(result) says \"\(line)\": \(result.indicatorMessage ?? "nothing")")
        }
        suite.expect(LuskoDictationResult.delivered(.pastedAndCopied, characters: 11, cleanupNote: skippedNote).message == "Pasted and copied \(skippedNote)",
                     "\(n): the clean-up note still reaches the settings page")
        let missed = Rig()
        missed.permissions.mic = .denied
        missed.session.press()
        suite.expect(missed.indicator.shown == [.message("The microphone is off for Lusko. Turn it on in System Settings.")],
                     "\(n): a refused microphone shows its line and no waveform, because nothing records: \(missed.indicator.shown)")
    }

    /// Runs async work to completion from a synchronous test.
    private static func blocking<T: Sendable>(_ work: @escaping @Sendable () async -> T) -> T {
        let box = Box<T>()
        let done = DispatchSemaphore(value: 0)
        Task.detached { box.value = await work(); done.signal() }
        done.wait()
        return box.value!
    }
}
