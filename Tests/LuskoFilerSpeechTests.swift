// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Filer Slice 5B (docs/lusko/WPN-FILER-REBUILD.md, decision 25): what a video says and where its picture changes. Real files made up here: a
// sentence spoken by `say` joined to a small generated video, so the speech engine, the exporter and the frame picker all run for real; the provider
// is a fake in memory. Called from LuskoFilerTests.run. Expected values are HARDCODED.

import AVFoundation
import CoreGraphics
import Foundation

private final class Ears: FilerTranscribing, @unchecked Sendable {
    var outcome: FilerSpeechOutcome
    private let lock = NSLock()
    private(set) var asked: [(language: String, maxSeconds: Double)] = []
    init(_ outcome: FilerSpeechOutcome) { self.outcome = outcome }
    func transcribe(path: String, language: String, maxSeconds: Double, timeout: TimeInterval) -> FilerSpeechOutcome {
        lock.lock(); asked.append((language, maxSeconds)); lock.unlock()
        return outcome
    }
    var count: Int { lock.lock(); defer { lock.unlock() }; return asked.count }
}

private final class Slot<T>: @unchecked Sendable { var value: T? }

private struct StillFrames: FilerRendering {
    func frames(path: String, count: Int, side: Int, quality: Double, timeout: TimeInterval) -> [FilerShot] {
        (0..<count).map { FilerShot(jpeg: Data([0xFF, 0xD8, 0xFF, 0xD9]), label: "frame at \($0 * 10) s", text: $0 == 0 ? "SLIDE ONE" : "") }
    }
    func pages(path: String, pages: [Int], side: Int, quality: Double, timeout: TimeInterval) -> [FilerShot] { [] }
}

private struct NoFrames: FilerRendering {
    func frames(path: String, count: Int, side: Int, quality: Double, timeout: TimeInterval) -> [FilerShot] { [] }
    func pages(path: String, pages: [Int], side: Int, quality: Double, timeout: TimeInterval) -> [FilerShot] { [] }
}

private struct BlankEyes: LuskoVisionPerforming {
    func recognizeText(in image: CGImage) -> String { "" }
    func classify(_ image: CGImage, limit: Int) -> [String] { [] }
}

private final class Seen: LuskoAIProvider, @unchecked Sendable {
    var info = LuskoAIProviderInfo(id: "fake", kind: .openAICompatible, displayName: "Fake", isLocal: true, capabilities: [.text, .vision], models: [.text: "fake-model"])
    private let lock = NSLock()
    private var seen: [LuskoAIRequest] = []
    var requests: [LuskoAIRequest] { lock.lock(); defer { lock.unlock() }; return seen }
    func complete(_ request: LuskoAIRequest) async throws -> LuskoAIResponse {
        lock.lock(); seen.append(request); lock.unlock()
        let text = request.messages.last?.text ?? ""
        var ids: [String] = []
        if let regex = try? NSRegularExpression(pattern: #"<<<FILE [0-9a-f]+ id="([^"]+)">>>"#) {
            ids = regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range(at: 1), in: text).map { String(text[$0]) } }
        }
        let records = ids.map { LuskoJSONValue.object(["id": .string($0), "record": .string("A video."), "date": .string("2026-07-22"), "dateFrom": .string("test"), "attention": .array([])]) }
        return LuskoAIResponse(text: "", json: .object(["records": .array(records)]), modelUsed: "fake-model", usage: LuskoAIUsage(inputTokens: 10, outputTokens: 5), elapsed: 0.1)
    }
    func test() async -> Result<String, LuskoAIError> { .success("ok") }
    func listModels() async throws -> [String] { [] }
    var text: String { requests.map { $0.messages.last?.text ?? "" }.joined(separator: "\n=====\n") }
}

enum LuskoFilerSpeechTests {
    static let caseNames = [
        "testSceneChangesAreAskedForAndTheSpreadStays", "testTheRealFramePickerFindsTheChange", "testASpokenVideoBecomesWords",
        "testWordsAreReadWithTheFrames", "testPicturesStayHomeButWordsGo", "testAProtectedOrBrokenVideoWaitsWithAReason", "testSpeechSettingsAreOpenAndRereadOnce",
    ]

    @discardableResult
    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoFilerSpeechTests"
        suite.run("\(t).testSceneChangesAreAskedForAndTheSpreadStays") { picking(suite) }
        suite.run("\(t).testTheRealFramePickerFindsTheChange") { realPicker(suite) }
        suite.run("\(t).testASpokenVideoBecomesWords") { realSpeech(suite) }
        suite.run("\(t).testWordsAreReadWithTheFrames") { wordsAndFrames(suite) }
        suite.run("\(t).testPicturesStayHomeButWordsGo") { picturesHome(suite) }
        suite.run("\(t).testAProtectedOrBrokenVideoWaitsWithAReason") { waits(suite) }
        suite.run("\(t).testSpeechSettingsAreOpenAndRereadOnce") { settings(suite) }
        return caseNames.count
    }

    // MARK: fixtures

    private static func scratch(_ label: String) -> URL {
        let dir = URL(fileURLWithPath: FilerDiscovery.realPath("/tmp")).appendingPathComponent("lusko-filer-speech-\(label)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// A small video whose frames sit at `times` (every one a keyframe); the shade of frame n is `shade(n)`.
    private static func writeVideo(_ url: URL, times: [Double], endsAt: Double, shade: (Int) -> UInt8) -> Bool {
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mov) else { return false }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 128, AVVideoHeightKey: 128,
                                                                           AVVideoCompressionPropertiesKey: [AVVideoMaxKeyFrameIntervalKey: 1]])
        input.expectsMediaDataInRealTime = false
        let adapter = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 128, kCVPixelBufferHeightKey as String: 128])
        writer.add(input)
        guard writer.startWriting() else { return false }
        writer.startSession(atSourceTime: .zero)
        for (index, time) in times.enumerated() {
            var waited = 0
            while !input.isReadyForMoreMediaData, waited < 2_000 { Thread.sleep(forTimeInterval: 0.001); waited += 1 }
            var maybe: CVPixelBuffer?
            guard let pool = adapter.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &maybe) == kCVReturnSuccess, let pixel = maybe else { return false }
            CVPixelBufferLockBaseAddress(pixel, [])
            if let base = CVPixelBufferGetBaseAddress(pixel) { memset(base, Int32(shade(index)), CVPixelBufferGetBytesPerRow(pixel) * 128) }
            CVPixelBufferUnlockBaseAddress(pixel, [])
            guard adapter.append(pixel, withPresentationTime: CMTime(seconds: time, preferredTimescale: 600)) else { return false }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(seconds: endsAt, preferredTimescale: 600))
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        return writer.status == .completed
    }

    /// `say` speaks `sentence` into an audio file.
    private static func speak(_ sentence: String, to url: URL) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        process.arguments = ["-o", url.path, sentence]
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0 && FileManager.default.fileExists(atPath: url.path)
    }

    /// The video with the sound laid under it, as one .mov.
    private static func join(video: URL, sound: URL, to out: URL) -> Bool {
        let composition = AVMutableComposition()
        let movie = AVURLAsset(url: video), voice = AVURLAsset(url: sound)
        guard let pictureTrack = movie.tracks(withMediaType: .video).first, let voiceTrack = voice.tracks(withMediaType: .audio).first,
              let intoVideo = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let intoAudio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { return false }
        guard (try? intoVideo.insertTimeRange(CMTimeRange(start: .zero, duration: movie.duration), of: pictureTrack, at: .zero)) != nil,
              (try? intoAudio.insertTimeRange(CMTimeRange(start: .zero, duration: voice.duration), of: voiceTrack, at: .zero)) != nil,
              let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else { return false }
        session.outputURL = out
        session.outputFileType = .mov
        let done = DispatchSemaphore(value: 0)
        session.exportAsynchronously { done.signal() }
        done.wait()
        return session.status == .completed
    }

    private static let sentence = "Clone the repository from GitHub, then add two cups of flour and one egg to the bowl."

    /// A spoken video, built once per run of the suite.
    private static func spokenVideo(in dir: URL) -> URL? {
        let silent = dir.appendingPathComponent("silent.mov"), voice = dir.appendingPathComponent("voice.aiff"), spoken = dir.appendingPathComponent("recipe.mov")
        guard writeVideo(silent, times: [0, 3, 6, 9], endsAt: 12, shade: { $0 % 2 == 0 ? 40 : 200 }), speak(sentence, to: voice), join(video: silent, sound: voice, to: spoken) else { return nil }
        return spoken
    }

    private struct Env {
        var dir: URL
        var store: FilerStore
        var files: URL
    }

    private static func env(_ label: String) -> Env? {
        let dir = scratch(label)
        let files = dir.appendingPathComponent("watched", isDirectory: true)
        try? FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        guard let store = try? FilerStore(directory: dir.appendingPathComponent("filer", isDirectory: true)) else { return nil }
        return Env(dir: dir, store: store, files: files)
    }

    private static func row(_ e: Env, _ url: URL) -> FilerFileRow? {
        let copy = e.files.appendingPathComponent(url.lastPathComponent)
        try? FileManager.default.copyItem(at: url, to: copy)
        guard let facts = FilerDiscovery.facts(forPath: copy.path) else { return nil }
        _ = try? e.store.upsert([facts], folderID: "f1", generation: e.store.beginScan())
        return e.store.row(path: copy.path)
    }

    private static func material(_ e: Env, _ r: FilerFileRow, settings: FilerDeepReadSettings = FilerDeepReadSettings(), renderer: FilerRendering = StillFrames(), ears: FilerTranscribing) -> FilerDeepMaterial {
        FilerDeepExtractor.extract(r, settings: settings, renderer: renderer, vision: BlankEyes(), speech: ears)
    }

    private static func blocking<T: Sendable>(_ body: @escaping @Sendable () async -> T) -> T {
        let slot = Slot<T>()
        let done = DispatchSemaphore(value: 0)
        Task { slot.value = await body(); done.signal() }
        done.wait()
        return slot.value!
    }

    // MARK: 1. picking frames

    private static func picking(_ suite: TestSuite) {
        let quiet = (1..<48).map { (time: Double($0) * 150, change: 0.01) }
        let even = FilerRender.pickTimes(duration: 7_200, count: 8, changes: quiet)
        suite.expect(even.map(\.time) == [450, 1_350, 2_250, 3_150, 4_050, 4_950, 5_850, 6_750] && even.allSatisfy { !$0.scene }, "no change in the picture gives the even spread: \(even.map(\.time))")
        var changes = quiet
        changes[19] = (time: 3_000, change: 0.6)
        changes[30] = (time: 4_650, change: 0.4)
        changes[31] = (time: 4_700, change: 0.39)      // next to the one before it: the same scene
        let picked = FilerRender.pickTimes(duration: 7_200, count: 8, changes: changes)
        suite.expect(picked.count == 8, "eight in all, as asked: \(picked.count)")
        suite.expect(picked.map(\.scene) == [false, false, false, true, false, true, false, false] || picked.filter(\.scene).map(\.time) == [3_000, 4_650], "the two scene changes are among them: \(picked.filter(\.scene).map(\.time))")
        suite.expect(picked.map(\.time) == picked.map(\.time).sorted(), "in time order")
        suite.expect(FilerRender.pickTimes(duration: 7_200, count: 1, changes: changes).count == 1 && FilerRender.pickTimes(duration: 0, count: 8, changes: changes).isEmpty
                     && FilerRender.pickTimes(duration: 100, count: 0, changes: changes).isEmpty, "one frame is one frame, and nothing to pick from gives nothing")
        // At most half are scene changes, so the length is always covered.
        let busy = (1..<48).map { (time: Double($0) * 150, change: $0 % 2 == 0 ? 0.9 : 0.5) }
        suite.expect(FilerRender.pickTimes(duration: 7_200, count: 8, changes: busy).filter(\.scene).count == 4, "a busy video takes four scene frames of eight and spreads the rest")
        let flat: [UInt8] = Array(repeating: 40, count: 256), light: [UInt8] = Array(repeating: 200, count: 256)
        suite.expect(FilerRender.difference(flat, flat) == 0 && abs(FilerRender.difference(flat, light) - 160.0 / 255.0) < 0.0001, "the difference between two greys is measured")
    }

    private static func realPicker(_ suite: TestSuite) {
        let dir = scratch("picker")
        defer { try? FileManager.default.removeItem(at: dir) }
        let changing = dir.appendingPathComponent("changing.mov"), flat = dir.appendingPathComponent("flat.mov")
        let times = stride(from: 0.0, through: 7_000.0, by: 500.0).map { $0 }
        suite.expect(writeVideo(changing, times: times, endsAt: 7_200, shade: { $0 < 6 ? 40 : 200 }), "a two-hour video that changes once, at 3000 s, is written")
        suite.expect(writeVideo(flat, times: times, endsAt: 7_200, shade: { _ in 40 }), "and one that never changes")
        let started = Date()
        let shots = FilerRender.sceneFrames(path: changing.path, count: 8, probes: 48, side: 256, quality: 0.7, timeout: 60, vision: BlankEyes())
        suite.expect(shots.count == 8, "eight frames come back: \(shots.count)")
        let scenes = shots.filter { $0.label.hasSuffix("(the picture changes)") }
        suite.expect(scenes.count == 1, "one of them is marked as a change: \(shots.map(\.label))")
        let at = scenes.first.flatMap { Int($0.label.split(separator: " ")[2]) } ?? -1
        suite.expect(at >= 3_000 && at <= 3_150, "and it is where the picture changed (\(at) s)")
        suite.expect(Date().timeIntervalSince(started) < 60, "a two-hour video is picked within its time")
        let none = FilerRender.sceneFrames(path: flat.path, count: 8, probes: 48, side: 256, quality: 0.7, timeout: 60, vision: BlankEyes())
        suite.expect(none.count == 8 && none.allSatisfy { !$0.label.contains("changes") }, "a video that never changes gets the even spread")
        suite.expect(FilerRender.sceneFrames(path: "/tmp/not-a-video-\(UUID().uuidString)", count: 8, probes: 48, side: 256, quality: 0.7, timeout: 20, vision: BlankEyes()).isEmpty, "a path that is no video gives no frames")
        let more = FilerRender.sceneFrames(path: changing.path, count: 40, probes: 100, side: 128, quality: 0.5, timeout: 60, vision: BlankEyes())
        suite.expect(more.count == 40, "the frame count is a setting that goes far past eight: \(more.count)")
    }

    // MARK: 2. the real speech engine

    private static func realSpeech(_ suite: TestSuite) {
        let dir = scratch("speech")
        defer { try? FileManager.default.removeItem(at: dir) }
        guard let spoken = spokenVideo(in: dir) else { suite.expect(false, "the spoken video fixture could not be made (needs /usr/bin/say)"); return }
        let started = Date()
        let outcome = FilerSpeech.transcribe(path: spoken.path, language: "en-US", maxSeconds: 0, timeout: 300)
        if case .unavailable(let reason) = outcome, TestSuite.speechAssetsUnavailable(reason) {
            suite.skip("the real speech engine reads a spoken video: no on-device speech assets on this host (\(reason))")
            // The privacy check still holds when the engine is missing: no audio copy is left in the temporary folder.
            suite.expect(!(try! FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)).contains { $0.hasPrefix("filer-speech-") }, "the audio copy is gone even when speech is unavailable")
            return
        }
        guard case .text(let words, let language) = outcome else { suite.expect(false, "the spoken video gives words, got \(outcome)"); return }
        let lower = words.lowercased()
        suite.expect(lower.contains("repository") && lower.contains("github") && lower.contains("flour"), "what was said comes back: \(words)")
        suite.expect(language.hasPrefix("en"), "in the language asked: \(language)")
        suite.expect(!(try! FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)).contains { $0.hasPrefix("filer-speech-") }, "the audio copy made to listen to is removed")
        let cut = FilerSpeech.transcribe(path: spoken.path, language: "en-US", maxSeconds: 2, timeout: 300)
        if case .text(let few, _) = cut { suite.expect(!few.lowercased().contains("bowl") && few.lowercased().contains("clone"), "a speech limit of 2 seconds keeps the start only: \(few)") }
        else { suite.expect(false, "a cut-short read still gives words, got \(cut)") }
        let silent = FilerSpeech.transcribe(path: dir.appendingPathComponent("silent.mov").path, language: "", maxSeconds: 0, timeout: 60)
        suite.expect(silent == .silent, "a video with no sound is silent, got \(silent)")
        let noEngine = FilerSpeech.transcribe(path: spoken.path, language: "tlh-XX", maxSeconds: 0, timeout: 60)
        if case .unavailable(let reason) = noEngine { suite.expect(reason.contains("no speech reader") && reason.contains("tlh-XX"), "a language the engine lacks says so: \(reason)") }
        else { suite.expect(false, "a language the engine lacks is unavailable, got \(noEngine)") }
        suite.expect(Date().timeIntervalSince(started) < 300, "and all of it inside its time")
        // Through the helper process, as the app runs it, with a child that dies the first time.
        let executable = URL(fileURLWithPath: CommandLine.arguments[0])
        final class Count: @unchecked Sendable { var value = 0 }
        let launches = Count()
        let client = FilerOCRClient(launch: {
            launches.value += 1
            return FilerOCRClient.childChannel(executable: launches.value == 1 ? URL(fileURLWithPath: "/usr/bin/true") : executable)
        }, fallback: BlankEyes(), idleSeconds: 5, callTimeout: 60)
        defer { client.stop() }
        let dead = client.transcribe(path: spoken.path, language: "en-US", maxSeconds: 0, timeout: 120)
        if case .unavailable = dead { suite.expect(client.ranInProcess == 0, "a child that dies gives a plain reason and the work is not redone here") }
        else { suite.expect(false, "a child that dies is unavailable, got \(dead)") }
        let again = client.transcribe(path: spoken.path, language: "en-US", maxSeconds: 0, timeout: 120)
        if case .text(let words, _) = again { suite.expect(launches.value == 2 && words.lowercased().contains("flour"), "the next request starts a fresh child and gets the words") }
        else { suite.expect(false, "the fresh child gives words, got \(again)") }
    }

    // MARK: 3. what is sent

    private static func wordsAndFrames(_ suite: TestSuite) {
        guard let e = env("words") else { suite.expect(false, "the store opens"); return }
        defer { try? FileManager.default.removeItem(at: e.dir) }
        let movie = e.dir.appendingPathComponent("saved.mov")
        guard writeVideo(movie, times: [0, 5], endsAt: 10, shade: { _ in 90 }), let r = row(e, movie) else { suite.expect(false, "fixture"); return }
        let ears = Ears(.text("Today we are making a lemon tart. Use four eggs.", language: "en-US"))
        let m = material(e, r, ears: ears)
        let said = m.blocks.first { $0.label.hasPrefix("what is said") }
        suite.expect(said?.text == "Today we are making a lemon tart. Use four eggs.", "the words are a block of the file: \(String(describing: said?.text))")
        suite.expect(m.blocks.contains { $0.label == "recognised text, frame at 0 s" && $0.text == "SLIDE ONE" } && m.pictures.count == 8, "beside the frames and what was read in them")
        suite.expect(m.state == FilerReadState.content, "so the file is read")
        suite.expect(ears.asked.first?.language == "" && ears.asked.first?.maxSeconds == 0, "with this Mac's language and no limit by default")
        // A video that says nothing, from its frames alone.
        let quiet = material(e, r, ears: Ears(.silent))
        suite.expect(quiet.state == FilerReadState.content && quiet.pictures.count == 8 && !quiet.blocks.contains { $0.label.hasPrefix("what is said") }, "a silent video is read from its frames alone")
        suite.expect(quiet.facts.contains(FilerFact(label: "Speech", value: "none heard")), "and the model is told no speech was heard")
        // The engine cannot read the language: the frames still count, and the reason is told.
        let noLang = material(e, r, ears: Ears(.unavailable("This Mac has no speech reader for the language fr-FR, so only the pictures and properties are used.")))
        suite.expect(noLang.state == FilerReadState.content && noLang.leftOut.contains("no speech reader for the language fr-FR"), "a language the engine lacks keeps the frames and tells the model why")
        // A secret said aloud holds the whole file, frames included.
        let secret = material(e, r, ears: Ears(.text("My key is sk-ant-api03-aB3dE5gH7jK9mN1pQ3sT5vW7yZ9bD1fG3hJ5kL7nP9rS1tU3wX5zA7cE9gI1kM3oQ5sU7wY9aB1dF3hJ5lN7pR9tV-QwErTyAA and that is all.", language: "en-US")))
        suite.expect(secret.state == FilerReadState.nameOnly && secret.pictures.isEmpty && secret.blocks.isEmpty && secret.note.contains("what is said"), "a secret in the transcript keeps the file on this Mac: \(secret.note)")
        // The setting that turns listening off.
        var deaf = FilerDeepReadSettings()
        deaf.speech = false
        let never = Ears(.text("never asked", language: "en-US"))
        let off = material(e, r, settings: deaf, ears: never)
        suite.expect(never.count == 0 && !off.blocks.contains { $0.label.hasPrefix("what is said") } && off.pictures.count == 8, "with speech off nothing is listened to and the frames stay")
        // Settings reach the engine.
        var tuned = FilerDeepReadSettings()
        tuned.speechLanguage = "fr-FR"
        tuned.speechMinutes = 3
        let tunedEars = Ears(.silent)
        _ = material(e, r, settings: tuned, ears: tunedEars)
        suite.expect(tunedEars.asked.first?.language == "fr-FR" && tunedEars.asked.first?.maxSeconds == 180, "the language and the minutes are the settings'")
        // A long transcript is sampled by the text budget, and the model is told.
        let long = (0..<30_000).map { "word\($0)" }.joined(separator: " ")
        let sampled = material(e, r, ears: Ears(.text(long, language: "en-US")))
        suite.expect(sampled.blocks.first { $0.label.hasPrefix("what is said") }.map { $0.text.utf8.count < 70_000 } == true && sampled.leftOut.hasPrefix("The speech:"), "a long transcript stays inside the text budget and says what was left out")
    }

    private static func picturesHome(_ suite: TestSuite) {
        guard let e = env("home") else { suite.expect(false, "the store opens"); return }
        defer { try? FileManager.default.removeItem(at: e.dir) }
        let movie = e.dir.appendingPathComponent("saved.mov")
        guard writeVideo(movie, times: [0, 5], endsAt: 10, shade: { _ in 90 }), let r = row(e, movie) else { suite.expect(false, "fixture"); return }
        let provider = Seen()
        let reader = FilerDeepReader(store: e.store, provider: provider, providerID: "fake", model: "fake-model", picturesAllowed: false, settings: FilerDeepReadSettings(), readingPrompt: "READING PROMPT",
                                     renderer: StillFrames(), vision: BlankEyes(), speech: Ears(.text("Star the repo called vorssaint.", language: "en-US")), account: "samtest", home: "/Users/tester")
        let result = blocking { await reader.read([r]) }
        suite.expect(result.outcomes.count == 1 && result.outcomes[0].kind == .read, "the video is read: \(result.outcomes)")
        suite.expect(provider.requests.count == 1 && provider.requests[0].imageCount == 0 && !provider.requests[0].hasImages, "with pictures off no frame leaves the Mac")
        suite.expect(provider.text.contains("Star the repo called vorssaint.") && provider.text.contains("SLIDE ONE"), "but the words and the text read in the frames do")
    }

    private static func waits(_ suite: TestSuite) {
        guard let e = env("waits") else { suite.expect(false, "the store opens"); return }
        defer { try? FileManager.default.removeItem(at: e.dir) }
        // A file named like a video that is not one.
        let junk = e.dir.appendingPathComponent("broken.mp4")
        try? Data(repeating: 7, count: 4_096).write(to: junk)
        guard let r = row(e, junk) else { suite.expect(false, "row"); return }
        let real = material(e, r, renderer: NoFrames(), ears: FilerOCRClient(launch: { nil }, fallback: BlankEyes()))
        suite.expect(real.state == FilerReadState.unreadable && real.note == FilerSpeech.brokenNote && real.pictures.isEmpty, "a video that cannot be played waits with a plain reason: \(real.state) \(real.note)")
        let locked = material(e, r, renderer: NoFrames(), ears: Ears(.unreadable(FilerSpeech.protectedNote)))
        suite.expect(locked.state == FilerReadState.unreadable && locked.note == "This video is copy-protected, so Filer could not read it.", "and so does a protected one: \(locked.note)")
        // Frames that did come back win over a verdict from the sound.
        let framed = material(e, r, renderer: StillFrames(), ears: Ears(.unreadable(FilerSpeech.brokenNote)))
        suite.expect(framed.state == FilerReadState.content, "a video that gave frames is read from them")
        // Through the reader: the file waits, nothing is sent.
        let provider = Seen()
        let reader = FilerDeepReader(store: e.store, provider: provider, providerID: "fake", model: "fake-model", picturesAllowed: true, settings: FilerDeepReadSettings(), readingPrompt: "P",
                                     renderer: NoFrames(), vision: BlankEyes(), speech: Ears(.unreadable(FilerSpeech.protectedNote)), account: "samtest", home: "/Users/tester")
        let result = blocking { await reader.read([r]) }
        suite.expect(provider.requests.isEmpty && result.outcomes.first?.kind == .unreadable(FilerSpeech.protectedNote), "and nothing is sent for it: \(result.outcomes)")
        suite.expect(e.store.row(id: r.id)?.readState == FilerReadState.unreadable, "its row says unreadable")
    }

    // MARK: 4. settings

    private static func settings(_ suite: TestSuite) {
        let open = FilerDeepReadSettings()
        suite.expect(open.speech && open.sceneFrames && open.speechMinutes == 0 && open.speechLanguage.isEmpty && open.speechTimeout == 3_600 && open.sceneProbes == 120,
                     "nothing limits listening or picking by default: it is on, whole, in this Mac's language")
        let json = #"{"speech":false,"sceneFrames":false,"sceneProbes":300,"speechMinutes":45,"speechLanguage":"de-DE","speechTimeout":7200,"videoFrames":200}"#
        let decoded = try? JSONDecoder().decode(FilerDeepReadSettings.self, from: Data(json.utf8))
        suite.expect(decoded?.speech == false && decoded?.sceneFrames == false && decoded?.sceneProbes == 300 && decoded?.speechMinutes == 45 && decoded?.speechLanguage == "de-DE"
                     && decoded?.speechTimeout == 7_200 && decoded?.videoFrames == 200, "every one reads from a template")
        suite.expect(decoded.flatMap { try? JSONDecoder().decode(FilerDeepReadSettings.self, from: JSONEncoder().encode($0)) } == decoded, "and writes back unchanged")
        let hash = { (s: FilerDeepReadSettings) in s.readHash(readingPrompt: "p", provider: "x", model: "m", picturesAllowed: true) }
        var different = open
        different.speech = false
        var other = open
        other.speechLanguage = "fr-FR"
        var third = open
        third.sceneFrames = false
        suite.expect(hash(open) == hash(FilerDeepReadSettings()) && hash(open) != hash(different) && hash(open) != hash(other) && hash(open) != hash(third),
                     "changing what a video is read with makes the video read again, and the defaults do not move the hash")
        guard let e = env("reread") else { suite.expect(false, "the store opens"); return }
        defer { try? FileManager.default.removeItem(at: e.dir) }
        let movie = e.dir.appendingPathComponent("old.mov")
        let text = e.dir.appendingPathComponent("note.txt")
        try? Data("hello".utf8).write(to: text)
        guard writeVideo(movie, times: [0], endsAt: 2, shade: { _ in 90 }), let video = row(e, movie), let note = row(e, text) else { suite.expect(false, "fixtures"); return }
        for file in [video, note] {
            _ = try? e.store.saveRecord(FilerRecord(fileKey: file.fileKey, forHash: "h", readHash: "r", contentSHA: nil, state: FilerReadState.content, text: "old", date: "", dateFrom: "", attention: [], fields: [:],
                                                    facts: "", readNote: "", model: "m", tokensIn: nil, tokensOut: nil, elapsed: 0, madeAt: 0))
        }
        FilerDeepReader.forgetOldMediaRecords(store: e.store)
        suite.expect(e.store.record(fileKey: video.fileKey, forHash: "h", readHash: "r") == nil && e.store.record(fileKey: note.fileKey, forHash: "h", readHash: "r") != nil, "videos are read again once for speech and other files keep their records")
        _ = try? e.store.saveRecord(FilerRecord(fileKey: video.fileKey, forHash: "h", readHash: "r", contentSHA: nil, state: FilerReadState.content, text: "new", date: "", dateFrom: "", attention: [], fields: [:],
                                                facts: "", readNote: "", model: "m", tokensIn: nil, tokensOut: nil, elapsed: 0, madeAt: 0))
        FilerDeepReader.forgetOldMediaRecords(store: e.store)
        suite.expect(e.store.record(fileKey: video.fileKey, forHash: "h", readHash: "r") != nil, "and only once")
    }
}
