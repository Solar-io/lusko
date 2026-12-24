// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Meeting Notes: the audio file that survives a crash, the store's owner-only files and the recording state machine with a fake
// capture. Expected values are HARDCODED. What no test here can do: capture a real call, see the indicator or hear speech.

import AVFoundation
import Foundation

enum LuskoMeetingTests {
    @discardableResult
    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoMeetingTests"
        suite.run("\(t).testOffUntilAdded") { registration(suite) }
        suite.run("\(t).testAnUnclosedAudioFileStillReads") { crashReadable(suite) }
        suite.run("\(t).testTracksShareOneClock") { clock(suite) }
        suite.run("\(t).testFilesAreForThisUserOnly") { permissions(suite) }
        suite.run("\(t).testRenameDeleteAndRecover") { store(suite) }
        suite.run("\(t).testNothingRecordsBeforeTheNoticeOrOnOldSystems") { refusals(suite) }
        suite.run("\(t).testStopKeepsTheMeetingAndSaysWhetherItEndedEarly") { stopping(suite) }
        suite.run("\(t).testStopWhileStartingKeepsNothingRunning") { stopWhileStarting(suite) }
        suite.run("\(t).testEchoGoesAndRealRepliesStay") { echo(suite) }
        suite.run("\(t).testTurnsInterleaveByTime") { turns(suite) }
        suite.run("\(t).testTranscribingKeepsAudioUnlessAskedAndSuccessful") { transcribing(suite) }
        suite.run("\(t).testAPartlyReadTrackKeepsTheAudio") { partlyRead(suite) }
        suite.run("\(t).testASideWithoutWordsKeepsTheAudio") { wordless(suite) }
        suite.run("\(t).testAnUninstalledToolSendsNothing") { uninstalled(suite) }
        suite.run("\(t).testAnotherToolsAgreementOrNoneSendsNothing") { consent(suite) }
        suite.run("\(t).testAChangedAddressSendsNothingMore") { changedAddress(suite) }
        suite.run("\(t).testALongMeetingIsNotedInPartsAndCombined") { longMeeting(suite) }
        suite.run("\(t).testTheModelsPageSaysTextLeavesTheMac") { page(suite) }
        suite.run("\(t).testPermissionIsAskedOnlyWhenNeverAnswered") { permission(suite) }
        // Opt-in: real speech reading, on a Mac that needs no question for it.
        if ProcessInfo.processInfo.environment["LUSKO_SPEECH_PROBE"] != nil {
            suite.run("\(t).probeRealSpeechTwoSpeakers") { speechProbe(suite) }
        }
        suite.run("\(t).testThePromptNamesEveryReplyKey") { promptKeys(suite) }
        return 20
    }

    /// A local server gets no schema: the prompt is all the model has for the key names.
    private static func promptKeys(_ suite: TestSuite) {
        for combining in [false, true] {
            let prompt = LuskoMeetingSummary.systemPrompt(combining: combining)
            for key in ["summary", "decisions", "todos", "task", "who"] {
                suite.expect(prompt.contains("\"\(key)\":"), "names \(key), combining \(combining)")
            }
        }
    }

    private static func registration(_ suite: TestSuite) {
        suite.expect(!LuskoMeetingNotesFeature.descriptor.availableByDefault, "ships uninstalled")
        suite.expect(LuskoMeetingDefaults.registered[LuskoMeetingDefaults.noticeSeenKey] == nil, "the notice flag is not registered or backed up")
        suite.expect(LuskoMeetingDefaults.registered[LuskoMeetingDefaults.deleteAudioKey] as? Bool == false, "audio is kept by default")
    }

    static func temporaryStore() -> LuskoMeetingStore {
        LuskoMeetingStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("meetings-\(UUID().uuidString)/Meetings"))
    }

    private static func cleanUp(_ store: LuskoMeetingStore) {
        try? FileManager.default.removeItem(at: store.root.deletingLastPathComponent())
    }

    private static func framesAsAudioReadsThem(_ url: URL) -> Int {
        Int((try? AVAudioFile(forReading: url))?.length ?? -1)
    }

    private static func crashReadable(_ suite: TestSuite) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("meeting-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        guard let writer = try? LuskoMeetingAudio.Writer(url: url) else { return suite.expect(false, "cannot create") }
        try? writer.append([Float](repeating: 0.5, count: 8_000), at: 0)
        // Not closed: this is what a crash leaves.
        suite.expect(framesAsAudioReadsThem(url) == 8_000, "open file reads \(framesAsAudioReadsThem(url)) frames, expected 8000")
        suite.expect(LuskoMeetingAudio.seconds(at: url) == 0.5, "half a second, got \(LuskoMeetingAudio.seconds(at: url))")
        suite.expect(LuskoMeetingAudio.hasSound(at: url), "sound is found")
        writer.close()
        suite.expect(framesAsAudioReadsThem(url) == 8_000, "closed file reads \(framesAsAudioReadsThem(url)) frames, expected 8000")
        suite.expect((try? LuskoMeetingAudio.Writer(url: url)) == nil, "an existing recording is never written over")
    }

    private static func clock(_ suite: TestSuite) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("meeting-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        guard let writer = try? LuskoMeetingAudio.Writer(url: url) else { return suite.expect(false, "cannot create") }
        // A first buffer half a second before the start is cut; a track that starts at 2 s gets silence first.
        try? writer.append([Float](repeating: 0, count: 4_000), at: -0.5)
        suite.expect(writer.frames == 0, "sound from before the start is dropped, got \(writer.frames)")
        try? writer.append([Float](repeating: 0, count: 1_600), at: 2)
        suite.expect(writer.frames == 33_600, "2 s of silence then 0.1 s, got \(writer.frames)")
        try? writer.append([Float](repeating: 0, count: 1_600), at: 2.15)
        suite.expect(writer.frames == 35_200, "jitter is not padded, got \(writer.frames)")
        writer.close()
        suite.expect(!LuskoMeetingAudio.hasSound(at: url), "digital silence is no sound")
        suite.expect(LuskoMeetingAudio.downmix([1, 0, 0, 1], channels: 2) == [0.5, 0.5], "stereo is averaged")
        suite.expect(LuskoMeetingAudio.placement(seconds: .nan, written: 0) == (0, 0), "a broken timestamp adds nothing")
    }

    private static func mode(_ url: URL) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int) ?? nil) ?? -1
    }

    private static func permissions(_ suite: TestSuite) {
        let store = temporaryStore()
        defer { cleanUp(store) }
        guard let meeting = try? store.create(title: "Plan", at: Date()) else { return suite.expect(false, "cannot create") }
        _ = try? LuskoMeetingAudio.Writer(url: store.audio(meeting.id, .me))
        suite.expect(mode(store.root) == 0o700, "root is \(String(mode(store.root), radix: 8))")
        suite.expect(mode(store.folder(meeting.id)) == 0o700, "folder is \(String(mode(store.folder(meeting.id)), radix: 8))")
        suite.expect(mode(store.file(meeting.id, "meeting.json")) == 0o600, "record is private")
        suite.expect(mode(store.audio(meeting.id, .me)) == 0o600, "audio is private")
    }

    private static func store(_ suite: TestSuite) {
        let store = temporaryStore()
        defer { cleanUp(store) }
        guard let old = try? store.create(title: "Old", at: Date(timeIntervalSince1970: 1_000)),
              let new = try? store.create(title: "New", at: Date(timeIntervalSince1970: 2_000)) else { return suite.expect(false, "cannot create") }
        suite.expect(store.list().map(\.title) == ["New", "Old"], "newest first")
        try? store.rename(old.id, to: "  Budget  ")
        try? store.rename(new.id, to: "   ")
        suite.expect(store.list().map(\.title) == ["New", "Budget"], "renamed, and an empty name is ignored")

        let writer = try? LuskoMeetingAudio.Writer(url: store.audio(old.id, .others))
        try? writer?.append([Float](repeating: 0.1, count: 48_000), at: 0)
        store.recover(except: new.id)
        let cut = store.meeting(old.id)
        suite.expect(cut?.state == .recorded && cut?.interrupted == true && cut?.seconds == 3, "a cut-off recording is kept: \(String(describing: cut))")
        suite.expect(store.meeting(new.id)?.state == .recording, "the live one is left alone")

        try? store.deleteAudio(old.id)
        suite.expect(!store.hasAudio(old.id) && store.meeting(old.id) != nil, "audio only")
        try? store.delete(old.id)
        try? store.delete("../..")
        suite.expect(store.list().map(\.title) == ["New"], "deleted")
        suite.expect(FileManager.default.fileExists(atPath: store.root.path), "a path is not an id")
    }

    final class FakeCapture: LuskoMeetingCapturePort {
        var isSupported = true
        var starts = 0
        var finishes = 0
        var completion: ((LuskoMeetingCaptureError?) -> Void)?
        var ended: ((LuskoMeetingEnd) -> Void)?

        func start(me: URL, others: URL, ended: @escaping (LuskoMeetingEnd) -> Void, completion: @escaping (LuskoMeetingCaptureError?) -> Void) {
            starts += 1
            self.ended = ended
            self.completion = completion
        }

        func finish() -> Double { finishes += 1; return 62 }
    }

    private static func start(_ session: LuskoMeetingSession, _ result: @escaping (LuskoMeetingStart) -> Void = { _ in }) {
        session.start(title: "Call", completion: result)
    }

    private static func refusals(_ suite: TestSuite) {
        let store = temporaryStore()
        defer { cleanUp(store) }
        let capture = FakeCapture()
        var seen = false
        var outcomes: [LuskoMeetingStart] = []
        let session = LuskoMeetingSession(store: store, capture: capture, noticeSeen: { seen })
        start(session) { outcomes.append($0) }
        capture.isSupported = false
        seen = true
        start(session) { outcomes.append($0) }
        suite.expect(outcomes == [.needsNotice, .unsupported], "got \(outcomes)")
        suite.expect(capture.starts == 0 && store.list().isEmpty, "nothing opened and nothing kept")

        capture.isSupported = true
        outcomes = []
        start(session) { outcomes.append($0) }
        start(session) { outcomes.append($0) }
        capture.completion?(.microphoneDenied)
        suite.expect(outcomes == [.busy, .failed(.microphoneDenied)], "got \(outcomes)")
        suite.expect(session.phase == .idle && store.list().isEmpty, "a failed start leaves no meeting")
    }

    private static func stopping(_ suite: TestSuite) {
        let store = temporaryStore()
        defer { cleanUp(store) }
        for reason in [LuskoMeetingEnd.person, .sleep, .quit, .deviceLost, .writeFailed] {
            let capture = FakeCapture()
            let session = LuskoMeetingSession(store: store, capture: capture, noticeSeen: { true })
            var finished: [LuskoMeetingEnd] = []
            session.onFinished = { _, why in finished.append(why) }
            start(session)
            capture.completion?(nil)
            guard case .recording(let id, _) = session.phase else { return suite.expect(false, "not recording: \(session.phase)") }
            if reason == .deviceLost || reason == .writeFailed { capture.ended?(reason) } else { session.stop(reason) }
            session.stop(reason)
            let kept = store.meeting(id)
            suite.expect(kept?.state == .recorded && kept?.seconds == 62, "\(reason): kept \(String(describing: kept))")
            suite.expect(kept?.interrupted == (reason != .person), "\(reason): interrupted \(String(describing: kept?.interrupted))")
            suite.expect(finished == [reason] && capture.finishes == 1, "\(reason): finished once, got \(finished)")
        }
    }

    private static func stopWhileStarting(_ suite: TestSuite) {
        let store = temporaryStore()
        defer { cleanUp(store) }
        let capture = FakeCapture()
        let session = LuskoMeetingSession(store: store, capture: capture, noticeSeen: { true })
        var outcomes: [LuskoMeetingStart] = []
        start(session) { outcomes.append($0) }
        session.stop()
        capture.completion?(nil)
        suite.expect(outcomes == [.cancelled], "got \(outcomes)")
        suite.expect(session.phase == .idle && capture.finishes == 1 && store.list().isEmpty, "closed and discarded")
    }

    // MARK: transcript

    /// Words half a second long, one per entry, starting at `start`.
    private static func said(_ text: String, at start: Double) -> [RecorderTranscript.Word] {
        text.split(separator: " ").enumerated().map { index, word in
            RecorderTranscript.Word(text: (index == 0 ? "" : " ") + String(word), start: start + Double(index) * 0.5,
                                    end: start + Double(index) * 0.5 + 0.4)
        }
    }

    private static func echo(_ suite: TestSuite) {
        func left(_ mine: [RecorderTranscript.Word], _ theirs: [RecorderTranscript.Word]) -> String {
            RecorderTranscript.joined(LuskoMeetingTranscript.withoutEcho(mine, others: theirs))
        }
        let theirs = said("We should ship the build on Friday", at: 10)
        suite.expect(left(said("we should ship the build on friday.", at: 10.2), theirs) == "", "a whole echo goes")
        suite.expect(left(said("we should sheep the build on friday", at: 10.2), theirs) == "", "one misheard word goes with it")
        suite.expect(left(said("yes", at: 10), said("yes", at: 10)) == "yes", "a yes at the same moment stays")
        suite.expect(left(said("yes exactly", at: 10), said("yes exactly", at: 10)) == "yes exactly", "two words stay")
        suite.expect(left(said("we should ship the build on friday", at: 14), theirs) == "we should ship the build on friday",
                     "saying it back later is mine")
        var reply = said("we should ship the build on friday", at: 10.1)
        reply += [RecorderTranscript.Word(text: " yes", start: 13.6, end: 14), RecorderTranscript.Word(text: " agreed", start: 14.1, end: 14.5)]
        suite.expect(left(reply, theirs) == "yes agreed", "my reply after the echo stays: \(left(reply, theirs))")
        suite.expect(left(said("I cannot do Friday at all", at: 10), theirs) == "I cannot do Friday at all", "talking over them stays")
        suite.expect(left(said("hello there", at: 0), []) == "hello there", "nothing to echo")
    }

    private static func turns(_ suite: TestSuite) {
        let merged = LuskoMeetingTranscript.merge(me: said("Sounds good to me", at: 6),
                                                  others: said("Can you send it?", at: 1) + said("Thanks a lot.", at: 12), language: "en_US")
        suite.expect(merged.turns.map(\.speaker) == [.others, .me, .others], "order: \(merged.turns)")
        suite.expect(merged.turns.map(\.text) == ["Can you send it?", "Sounds good to me", "Thanks a lot."], "text: \(merged.turns)")
        suite.expect(merged.turns.map(\.start) == [1, 6, 12], "starts: \(merged.turns.map(\.start))")
        suite.expect(LuskoMeetingTranscript.line(merged.turns[1], me: "Me", others: "Others") == "[00:06] Me: Sounds good to me", "line")
        suite.expect(LuskoMeetingTranscript.stamp(3_725) == "1:02:05", "hours")
        let meeting = LuskoMeeting(id: "x", title: "Call", startedAt: Date(timeIntervalSince1970: 0))
        let markdown = LuskoMeetingExport.markdown(meeting: meeting, date: "Today", transcript: merged, words: .en)
        suite.expect(markdown.hasPrefix("# Call\n\nToday\n") && markdown.contains("**[00:01] Others:** Can you send it?"), "markdown: \(markdown)")
        suite.expect(LuskoMeetingExport.fileName("a/b: c") == "a-b- c.md", "file name \(LuskoMeetingExport.fileName("a/b: c"))")
    }

    /// Answers by file name, so no test needs a speech engine.
    private struct FakeSpeech: LuskoMeetingSpeech {
        var me: Result<[RecorderTranscript.Word], RecorderTranscriber.Failure>
        var others: Result<[RecorderTranscript.Word], RecorderTranscriber.Failure>
        /// The reader gave up part-way through the others.
        var cutOff = false

        func words(in file: URL, language: Locale) async throws -> (words: [RecorderTranscript.Word], language: String, complete: Bool) {
            (try (file.lastPathComponent == "me.caf" ? me : others).get(), "en_US", !(file.lastPathComponent == "others.caf" && cutOff))
        }
    }

    private static func transcribing(_ suite: TestSuite) {
        let store = temporaryStore()
        defer { cleanUp(store) }
        func recorded() -> String {
            guard let meeting = try? store.create(title: "Call", at: Date()) else { return "" }
            for track in LuskoMeetingTrack.allCases {
                let writer = try? LuskoMeetingAudio.Writer(url: store.audio(meeting.id, track))
                try? writer?.append([Float](repeating: 0.2, count: 1_600), at: 0)
            }
            return meeting.id
        }
        func run(_ id: String, _ speech: FakeSpeech, delete: Bool) -> Bool {
            miAwait {
                (try? await LuskoMeetingTranscription.run(id: id, store: store, speech: speech, language: Locale(identifier: "en_US"),
                                                          deleteAudio: delete)) != nil
            }
        }
        let good = FakeSpeech(me: .success(said("hello", at: 0)), others: .success(said("hi", at: 2)))
        let kept = recorded()
        suite.expect(run(kept, good, delete: false), "transcribes")
        suite.expect(store.hasAudio(kept) && store.meeting(kept)?.state == .transcribed, "audio kept")
        suite.expect(store.read(LuskoMeetingTranscript.self, id: kept, name: "transcript.json")?.turns.map(\.text) == ["hello", "hi"], "saved")
        suite.expect(mode(store.file(kept, "transcript.json")) == 0o600, "transcript is private")

        let deleted = recorded()
        suite.expect(run(deleted, good, delete: true) && !store.hasAudio(deleted), "audio deleted once the transcript is saved")

        let failed = recorded()
        suite.expect(!run(failed, FakeSpeech(me: .success(said("hello", at: 0)), others: .failure(.failed("no"))), delete: true), "fails")
        suite.expect(store.hasAudio(failed) && store.meeting(failed)?.state == .recording, "a failure keeps the audio")

        let empty = recorded()
        suite.expect(!run(empty, FakeSpeech(me: .failure(.noWords), others: .failure(.noWords)), delete: true) && store.hasAudio(empty),
                     "no words keeps the audio")

        let oneSided = recorded()
        suite.expect(run(oneSided, FakeSpeech(me: .failure(.noWords), others: .success(said("hi", at: 0))), delete: false), "one side is enough")
    }

    /// A recorded meeting with sound on both sides, transcribed with "Delete the audio" on. True when the audio is still there.
    private static func keepsAudio(_ suite: TestSuite, _ speech: FakeSpeech) -> Bool {
        let store = temporaryStore()
        defer { cleanUp(store) }
        guard let meeting = try? store.create(title: "Call", at: Date()) else { return false }
        for track in LuskoMeetingTrack.allCases {
            let writer = try? LuskoMeetingAudio.Writer(url: store.audio(meeting.id, track))
            try? writer?.append([Float](repeating: 0.2, count: 1_600), at: 0)
        }
        let made = miAwait {
            (try? await LuskoMeetingTranscription.run(id: meeting.id, store: store, speech: speech,
                                                      language: Locale(identifier: "en_US"), deleteAudio: true)) != nil
        }
        suite.expect(made && store.meeting(meeting.id)?.state == .transcribed, "the transcript is still made")
        return store.hasAudio(meeting.id)
    }

    private static func partlyRead(_ suite: TestSuite) {
        suite.expect(RecorderTranscriber.legacyEnd(isFinal: false, failed: true, haveWords: true) == .partial, "an error part-way")
        suite.expect(RecorderTranscriber.legacyEnd(isFinal: true, failed: false, haveWords: true) == .complete, "the final result")
        suite.expect(RecorderTranscriber.legacyEnd(isFinal: false, failed: true, haveWords: false) == .failed, "nothing read")
        suite.expect(RecorderTranscriber.legacyEnd(isFinal: false, failed: false, haveWords: true) == nil, "more to come")
        let speech = FakeSpeech(me: .success(said("hello", at: 0)), others: .success(said("hi", at: 2)), cutOff: true)
        suite.expect(keepsAudio(suite, speech), "a partly read track keeps the audio")
    }

    private static func wordless(_ suite: TestSuite) {
        let speech = FakeSpeech(me: .success(said("hello", at: 0)), others: .failure(.noWords))
        suite.expect(keepsAudio(suite, speech), "a side with sound and no words keeps the audio")
        // The reader of macOS 26 answers no words without an error.
        let empty = FakeSpeech(me: .success(said("hello", at: 0)), others: .success([]))
        suite.expect(keepsAudio(suite, empty), "a side read as empty keeps the audio")
        let silent = RecorderTranscriber.legacyFailure(NSError(domain: "kAFAssistantErrorDomain", code: 1110))
        suite.expect(silent == .noWords, "the older recognizer's 'no speech' is a side with no words, not a failed meeting")
        let broken = RecorderTranscriber.legacyFailure(NSError(domain: "kAFAssistantErrorDomain", code: 1700))
        suite.expect(broken != .noWords, "any other error still fails")
    }

    // MARK: summary

    private static let secret = "SECRET-PLAN-5521"
    private static let reply = #"{"model":"m","choices":[{"message":{"content":"{\"summary\":\"We ship Friday.\",\"decisions\":[\"Ship Friday\"],\"todos\":[{\"task\":\"Send the build\",\"who\":\"Me\"}]}"}}]}"#

    private static func central(address: String = "https://models.example.test/v1", agreed: [LuskoAITool], window: Int? = nil) -> LuskoAICentralConfig {
        var central = LuskoAICentralConfig()
        var provider = LuskoAIProviderConfig(id: "remote", kind: .openAICompatible, baseURL: address, models: ["text": "m-text"])
        provider.contextTokens = window
        central.setProvider(provider)
        central.setDefaults(text: "remote", pictures: nil)
        for tool in agreed { central.recordConsent(tool: tool, providerID: "remote") }
        return central
    }

    private static func summarize(_ lines: [String], _ settings: [LuskoAICentralConfig],
                                  installed: Bool = true,
                                  answering body: String = reply) -> (LuskoMeetingSummaryOutcome, Int) {
        LuskoCountingURLProtocol.reset()
        LuskoCountingURLProtocol.reply = Data(body.utf8)
        let keys = LuskoInMemoryAIKeyStore()
        try? keys.write(LuskoAIFixtures.key, providerID: "remote")
        let gate = LuskoAIFixtures.cloudGate(keys: keys, log: nil)
        let queue = Settings(settings)
        let outcome = miAwait { await LuskoMeetingSummary.run(lines: lines, central: { queue.next() }, gate: gate, installed: { installed }) }
        return (outcome, LuskoCountingURLProtocol.count)
    }

    /// Hands out one configuration per read, then repeats the last.
    private final class Settings: @unchecked Sendable {
        private let lock = NSLock()
        private var left: [LuskoAICentralConfig]
        init(_ all: [LuskoAICentralConfig]) { left = all }
        func next() -> LuskoAICentralConfig? {
            lock.lock()
            defer { lock.unlock() }
            return left.count > 1 ? left.removeFirst() : left.first
        }
    }

    private static func isBlocked(_ outcome: LuskoMeetingSummaryOutcome) -> Bool {
        if case .notSent(.policyBlocked) = outcome { return true }
        return false
    }

    private static func consent(_ suite: TestSuite) {
        let lines = ["[00:00] Me: \(secret)"]
        // A hosted default, agreed for every OTHER tool: still nothing for Meeting Notes.
        let others = LuskoAITool.allCases.filter { $0 != .meetingNotes }
        let (refused, sent) = summarize(lines, [central(agreed: others)])
        suite.expect(isBlocked(refused) && sent == 0, "no agreement of its own: \(refused), \(sent) requests")

        let (made, count) = summarize(lines, [central(agreed: [.meetingNotes])])
        let expected = LuskoMeetingNotes(summary: "We ship Friday.", decisions: ["Ship Friday"],
                                         todos: [.init(task: "Send the build", who: "Me")], model: "remote")
        suite.expect(made == .notes(expected) && count == 1, "agreed: \(made), \(count) requests")

        let half = #"{"model":"m","choices":[{"finish_reason":"length","message":{"content":"{\"summary\":\"We sh"}}]}"#
        let (cut, _) = summarize(lines, [central(agreed: [.meetingNotes])], answering: half)
        suite.expect(cut == .cutOff, "a cut-off reply is named as one: \(cut)")
        let chatter = #"{"model":"m","choices":[{"finish_reason":"stop","message":{"content":"Sure, happy to help."}}]}"#
        let (chat, _) = summarize(lines, [central(agreed: [.meetingNotes])], answering: chatter)
        suite.expect(chat == .noAnswer, "a reply without notes is not called cut off: \(chat)")

        var none = central(agreed: [.meetingNotes])
        none.setSelection(tool: .meetingNotes, text: LuskoAICentralConfig.noModel)
        let (quiet, nothing) = summarize(lines, [none])
        suite.expect(quiet == .noModel && nothing == 0, "no model: \(quiet), \(nothing) requests")
    }

    private static func uninstalled(_ suite: TestSuite) {
        let (outcome, sent) = summarize(["[00:00] Me: \(secret)"], [central(agreed: [.meetingNotes])], installed: false)
        suite.expect(outcome == .notSent(.notEnabled) && sent == 0, "uninstalled: \(outcome), \(sent) requests")
    }

    private static func changedAddress(_ suite: TestSuite) {
        var moved = central(agreed: [.meetingNotes], window: 2_048)
        moved.setProvider(LuskoAIProviderConfig(id: "remote", kind: .openAICompatible, baseURL: "https://elsewhere.example.test/v1",
                                                models: ["text": "m-text"]))
        let (refused, sent) = summarize(["hello"], [moved])
        suite.expect(isBlocked(refused) && sent == 0, "changed address: \(refused), \(sent) requests")

        // Changed after the first part of a long meeting: the second part stays here.
        let good = central(agreed: [.meetingNotes], window: 2_048)
        let lines = (0..<40).map { "[00:\($0)] Me: " + String(repeating: "word ", count: 40) }
        let (stopped, count) = summarize(lines, [good, good, moved])
        suite.expect(isBlocked(stopped) && count == 1, "moved mid-way: \(stopped), \(count) requests")
    }

    private static func longMeeting(_ suite: TestSuite) {
        suite.expect(LuskoMeetingSummary.chunks(["aaaa", "bbbb", "cc"], limit: 9) == ["aaaa\nbbbb", "cc"], "packed")
        suite.expect(LuskoMeetingSummary.chunks(["abcdefg"], limit: 3) == ["abc", "def", "g"], "a long line is cut")
        suite.expect(LuskoMeetingSummary.characterLimit(window: 4_096, sample: "hello") == 6_180, "latin")
        suite.expect(LuskoMeetingSummary.characterLimit(window: 4_096, sample: "会議の記録") == 2_472, "wide scripts get fewer")
        // 40 lines of about 212 characters against the 2,340 a 2,048-token window takes: four parts, then one request to combine them.
        let lines = (0..<40).map { "[00:\($0)] Me: " + String(repeating: "word ", count: 40) }
        let parts = LuskoMeetingSummary.chunks(lines, limit: LuskoMeetingSummary.characterLimit(window: 2_048, sample: "word")).count
        suite.expect(parts == 4, "parts: \(parts)")
        let (outcome, count) = summarize(lines, [central(agreed: [.meetingNotes], window: 2_048)])
        suite.expect(count == 5, "four parts and one combine, got \(count): \(outcome)")
        if case .notes(let notes) = outcome { suite.expect(notes.summary == "We ship Friday.", "combined") } else { suite.expect(false, "\(outcome)") }
    }

    private static func permission(_ suite: TestSuite) {
        func ask(needed: Bool, answer: Bool) -> (Bool, [String]) {
            miAwait {
                var steps: [String] = []
                let allowed = await LuskoMeetingSpeechPermission.ensure(
                    needed: needed, waiting: { steps.append("waiting") }, request: { steps.append("asked"); return answer })
                return (allowed, steps)
            }
        }
        let answered = ask(needed: false, answer: false)
        suite.expect(answered.0 && answered.1.isEmpty, "already answered: nothing asked, \(answered)")
        let yes = ask(needed: true, answer: true)
        suite.expect(yes.0 && yes.1 == ["waiting", "asked"], "says it waits, then asks: \(yes)")
        let no = ask(needed: true, answer: false)
        suite.expect(!no.0, "a refusal stops there")
        suite.expect(LuskoMeetingStrings.en.speechNotAllowed.contains("System Settings"), "a refusal says what to do")
    }

    /// `say` stands in for the two sides of a call; everything after it is the app's own code.
    private static func speechProbe(_ suite: TestSuite) {
        guard !RecorderTranscriber.needsPermission else { return suite.expect(false, "this Mac would ask for permission") }
        let store = temporaryStore()
        defer { cleanUp(store) }
        guard let meeting = try? store.create(title: "probe", at: Date()) else { return suite.expect(false, "cannot create") }
        func say(_ text: String, _ track: LuskoMeetingTrack) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
            process.arguments = ["-o", store.audio(meeting.id, track).path, "--data-format=LEI16@16000", text]
            try? process.run()
            process.waitUntilExit()
        }
        say("We agreed to ship the release on Friday. Can you send the build tonight? [[slnc 6000]] Thank you very much.", .others)
        say("[[slnc 6000]] Yes, I will send it after dinner.", .me)
        let outcome: Result<LuskoMeetingTranscript, Error> = miAwait {
            let language = Locale(identifier: "en_US")
            let readiness = await RecorderTranscriber.readiness(for: language)
            print("probe readiness: \(readiness)")
            do {
                return .success(try await LuskoMeetingTranscription.run(
                    id: meeting.id, store: store, speech: LuskoMeetingDeviceSpeech(), language: language, deleteAudio: false))
            } catch { return .failure(error) }
        }
        guard case .success(let transcript) = outcome else { return suite.expect(false, "no transcript: \(outcome)") }
        for turn in transcript.turns { print("probe " + LuskoMeetingTranscript.line(turn, me: "Me", others: "Others")) }
        suite.expect(transcript.turns.map(\.speaker) == [.others, .me, .others], "others, me, others: \(transcript.turns)")
        suite.expect(transcript.turns.count == 3 && transcript.turns[0].text.lowercased().contains("friday")
                     && transcript.turns[1].text.lowercased().contains("dinner"), "each side keeps its own words")
    }

    private static func page(_ suite: TestSuite) {
        for words in [LuskoAIModelsStrings.en, .de] {
            suite.expect(words.meetingPurpose.contains("Mac") && words.meetingConsentBodyFormat.contains("Mac"), "the page speaks of this Mac")
        }
        suite.expect(LuskoAIModelsStrings.en.meetingPurpose.contains("the transcript text leaves this Mac"), "said where the model is picked")
        suite.expect(LuskoAIModelsPageState.featureID(for: .meetingNotes) == "meetingNotes", "listed under its feature")
        let row = LuskoAIModelsPageState.toolRow(.meetingNotes, central: central(agreed: [.askAI]), words: .en,
                                                 onDevice: .ready, onDeviceReadsPictures: false)
        suite.expect(row.agreements.map(\.state) == [.needed], "asks for its own agreement: \(row.agreements)")
    }
}
