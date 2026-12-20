// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Filer on Strike's on-device model (kind `.strike`). Run with `./build.sh --test-suite=lusko-filer-ondevice`. The provider is built by the SHIPPED gate over a fake
// `LuskoAIStrikeEngine` (the real one is the app-only `LuskoWriterStrikeBridge`), and the shipped `FilerWorkbench` runs over it, so what is counted is the body the
// engine was handed. Expectations are hand-worked values, not read back from the constants they pin.

import Foundation
import ImageIO

enum LuskoFilerOnDeviceTests {
    static let expectedCases = 15

    private static var ran = 0

    static func run(_ suite: TestSuite) {
        ran = 0
        func named(_ name: String, _ body: @escaping () -> Void) { ran += 1; suite.run(name, body) }

        named("FilerOnDevice.pickerOffersItOnce") { pickerOffersItOnce(suite) }
        named("FilerOnDevice.configAndFirstRunKnowTheBuiltIn") { configAndFirstRunKnowTheBuiltIn(suite) }
        named("FilerOnDevice.noPicturesAndNoConsent") { noPicturesAndNoConsent(suite) }
        named("FilerOnDevice.fitOnlyLowers") { fitOnlyLowers(suite) }
        named("FilerOnDevice.libraryReadingIsCut") { libraryReadingIsCut(suite) }
        named("FilerOnDevice.schemaIsBounded") { schemaIsBounded(suite) }
        named("FilerOnDevice.runFitsTheWindowAndProposes") { runFitsTheWindowAndProposes(suite) }
        named("FilerOnDevice.otherProvidersKeepTheirSettings") { otherProvidersKeepTheirSettings(suite) }
        named("FilerOnDevice.unavailableStopsTheRunInWords") { unavailableStopsTheRunInWords(suite) }
        named("FilerOnDevice.pictureRulesFollowTheChosenModel") { pictureRulesFollowTheChosenModel(suite) }
        named("FilerOnDevice.fitSizesPicturesForTheWindow") { fitSizesPicturesForTheWindow(suite) }
        named("FilerOnDevice.visionModelGetsThePicture") { visionModelGetsThePicture(suite) }
        named("FilerOnDevice.textOnlyModelGetsNoPicture") { textOnlyModelGetsNoPicture(suite) }
        named("FilerOnDevice.modelChangedMidRunDropsThePicture") { modelChangedMidRunDropsThePicture(suite) }
        named("FilerOnDevice.libraryPicturesFollowTheModel") { libraryPicturesFollowTheModel(suite) }
        suite.expect(ran == expectedCases, "FilerOnDevice ran \(ran) cases, expected \(expectedCases)")
    }

    // MARK: fixtures

    private final class Box<T>: @unchecked Sendable {
        var value: T
        init(_ value: T) { self.value = value }
    }

    /// Answers a read request with a record per file and an organize request with a place per file, and keeps every body it was sent.
    private final class FakeEngine: LuskoAIStrikeEngine, @unchecked Sendable {
        private let lock = NSLock()
        private var sent: [Data] = []
        var state: LuskoAIStrikeAvailability = .ready
        /// The model Strike has chosen reads pictures. Settable at any time, as the person can change the model while a run is going.
        var readsPictures = false

        func acceptsImages() async -> Bool { readsPictures }
        var chosenModelReadsPictures: Bool { readsPictures }

        var bodies: [Data] { lock.lock(); defer { lock.unlock() }; return sent }

        func availability() async -> LuskoAIStrikeAvailability { state }

        func chat(body: Data, timeout: TimeInterval) async -> LuskoAIStrikeResult {
            guard state.isReady else { return .unavailable(state) }
            lock.lock(); sent.append(body); lock.unlock()
            let messages = ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["messages"] as? [[String: Any]] ?? []
            let system = messages.first?["content"] as? String ?? "", user = LuskoFilerOnDeviceTests.text(of: messages.last)
            let ids = Self.ids(in: user)
            let reply: String
            if system.contains("You read files") {
                reply = "{\"records\": [" + ids.map { "{\"id\": \"\($0)\", \"record\": \"A document about \($0).\", \"date\": \"2026-01-05\", \"dateFrom\": \"the document\"}" }.joined(separator: ",") + "]}"
            } else {
                reply = "{\"files\": [" + ids.map { "{\"id\": \"\($0)\", \"do\": \"place\", \"place\": \"o1\", \"folder\": \"Documents/Letters\", \"why\": \"It is a letter.\"}" }.joined(separator: ",") + "]}"
            }
            return .text(reply)
        }

        static func ids(in text: String) -> [String] {
            guard let regex = try? NSRegularExpression(pattern: "<<<FILE [0-9a-f]+ id=\"([0-9]+)\">>>") else { return [] }
            let range = NSRange(text.startIndex..., in: text)
            return regex.matches(in: text, range: range).compactMap { Range($0.range(at: 1), in: text).map { String(text[$0]) } }
        }
    }

    private static func aiConfig() -> LuskoAIConfig {
        var ai = LuskoAIConfig()
        ai.enabled = true
        ai.providers = [.strike]
        ai.textProvider = LuskoAIProviderConfig.strikeID
        return ai
    }

    private static func gate(_ engine: LuskoAIStrikeEngine?) -> LuskoAIGate {
        LuskoAIGate(keys: LuskoInMemoryAIKeyStore(), makeTransport: { LuskoAIURLSessionTransport(protocolClasses: [LuskoCountingURLProtocol.self]) }, strikeEngine: engine)
    }

    private struct Env {
        var dir: URL
        var store: FilerStore
        var bench: FilerWorkbench
        var setup: FilerWorkbenchSetup
    }

    /// Three text files: two small and one of about 12,000 bytes, and an empty output with one folder in it.
    private static func env(_ label: String) -> Env? {
        let dir = URL(fileURLWithPath: FilerDiscovery.realPath("/tmp")).appendingPathComponent("lusko-filer-ondevice-\(label)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let source = dir.appendingPathComponent("In", isDirectory: true), output = dir.appendingPathComponent("Out/Documents", isDirectory: true)
        try? FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try? "dear sam, the lease renews in march".write(to: source.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try? "meeting notes for tuesday".write(to: source.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
        try? String(repeating: "alpha ", count: 2_000).write(to: source.appendingPathComponent("long.txt"), atomically: true, encoding: .utf8)
        guard let store = try? FilerStore(directory: dir.appendingPathComponent("filer", isDirectory: true)) else { return nil }
        var made = FilerWorkbenchSetup()
        made.folder = source.path
        made.output = dir.appendingPathComponent("Out", isDirectory: true).path
        made.organizing = "ORGANIZE {source} into {output}"
        made.reading = "READ each file"
        made.providerID = LuskoAIProviderConfig.strikeID
        made.readModel = "strike"
        made.pictureModel = "strike"
        made.organizeModel = "strike"
        let bench = FilerWorkbench(store: store, recorder: nil, home: dir.path, account: "samtest")
        return Env(dir: dir, store: store, bench: bench, setup: made)
    }

    private static func runBench(_ e: Env, setup: FilerWorkbenchSetup, providers: FilerWorkbenchProviders) -> FilerWorkbenchResult {
        let box = Box<FilerWorkbenchResult?>(nil)
        let done = DispatchSemaphore(value: 0)
        let files = e.bench.files(of: setup)
        Task { box.value = await e.bench.run(setup, files: files, providers: providers, rules: []); done.signal() }
        done.wait()
        return box.value ?? FilerWorkbenchResult(runID: 0, state: .failed, reason: "no result")
    }

    /// Providers as the app makes them (`FilerOnDevice.providers`), the picture decision asked of the engine now.
    private static func appProviders(_ engine: FakeEngine, setup: FilerWorkbenchSetup) -> FilerWorkbenchProviders? {
        guard case .success(let provider) = gate(engine).provider(config: aiConfig(), capability: .text) else { return nil }
        return FilerOnDevice.providers(read: provider, organize: provider, setup: setup, chosen: .strike, engine: engine)
    }

    private static func providers(_ engine: FakeEngine, onDevice: Bool) -> FilerWorkbenchProviders? {
        guard case .success(let provider) = gate(engine).provider(config: aiConfig(), capability: .text) else { return nil }
        return FilerWorkbenchProviders(read: provider, organize: provider, picturesAllowed: false, onDevice: onDevice)
    }

    private static func userText(_ body: Data) -> String {
        let messages = ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["messages"] as? [[String: Any]] ?? []
        return text(of: messages.last)
    }

    /// The text of a message whether its content is a string or a list of parts.
    fileprivate static func text(of message: [String: Any]?) -> String {
        if let plain = message?["content"] as? String { return plain }
        let parts = message?["content"] as? [[String: Any]] ?? []
        return parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
    }

    /// The pictures in a request body: their decoded bytes.
    private static func pictures(in body: Data) -> [Data] {
        let messages = ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["messages"] as? [[String: Any]] ?? []
        return messages.flatMap { ($0["content"] as? [[String: Any]]) ?? [] }.compactMap { part in
            guard part["type"] as? String == "image_url", let url = (part["image_url"] as? [String: Any])?["url"] as? String, let comma = url.firstIndex(of: ",") else { return nil }
            return Data(base64Encoded: String(url[url.index(after: comma)...]))
        }
    }

    private static func pixelSize(_ data: Data) -> (Int, Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (w, h)
    }

    /// A 1600 by 1200 picture with no text in it: what a photo of a scene is to OCR.
    private static func writePicture(to url: URL) {
        let width = 1_600, height = 1_200
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
        for step in 0..<16 {
            context.setFillColor(CGColor(red: CGFloat(step) / 16, green: 0.4, blue: 1 - CGFloat(step) / 16, alpha: 1))
            context.fill(CGRect(x: step * 100, y: 0, width: 100, height: height))
        }
        guard let image = context.makeImage(), let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
    }

    /// No text, no labels: nothing to read in the picture except by looking at it.
    private struct BlindVision: LuskoVisionPerforming {
        func recognizeText(in image: CGImage) -> String { "" }
        func classify(_ image: CGImage, limit: Int) -> [String] { [] }
    }

    private static func pictureEnv(_ label: String) -> Env? {
        guard var e = env(label) else { return nil }
        for name in ["a.txt", "b.txt", "long.txt"] { try? FileManager.default.removeItem(at: URL(fileURLWithPath: e.setup.folder).appendingPathComponent(name)) }
        writePicture(to: URL(fileURLWithPath: e.setup.folder).appendingPathComponent("IMG_4021.jpg"))
        e.bench = FilerWorkbench(store: e.store, recorder: nil, home: e.dir.path, account: "samtest", vision: BlindVision())
        return e
    }

    private static func occurrences(of word: String, in text: String) -> Int { text.components(separatedBy: word).count - 1 }

    // MARK: cases

    private static func pickerOffersItOnce(_ suite: TestSuite) {
        let all = LuskoAIProviderPreset.allCases
        suite.expect(LuskoAIProviderPreset.offered(existing: []) == all && all.contains(.strike), "an empty list is offered every preset, Strike's model among them")
        let claude = LuskoAIProviderPreset.claudeCode.makeConfig(takenIDs: [])
        suite.expect(LuskoAIProviderPreset.offered(existing: [claude]).contains(.strike), "a list with only Claude Code still offers Strike's model")
        let without = LuskoAIProviderPreset.offered(existing: [claude, .strike])
        suite.expect(!without.contains(.strike) && without.count == all.count - 1, "once Strike's model is in the list the menu offers it no more (got \(without.count) of \(all.count))")
        let made = LuskoAIProviderPreset.strike.makeConfig(takenIDs: ["claude"])
        suite.expect(made == LuskoAIProviderConfig.strike && made.kind == .strike && made.id == "strike" && LuskoAIProviderPreset.strike.title == "On-device: Strike's model",
                     "the preset makes the one built-in provider under the one title")
    }

    private static func configAndFirstRunKnowTheBuiltIn(_ suite: TestSuite) {
        var config = FilerConfig()
        config.ai = aiConfig()
        let data = (try? JSONEncoder().encode(config)) ?? Data()
        let back = try? JSONDecoder().decode(FilerConfig.self, from: data)
        suite.expect(back == config && back?.ai.providers.first?.kind == .strike && back?.ai.textProvider == "strike", "a filer config holding Strike's model reads back as written")
        suite.expect(config.problems(home: "/tmp").isEmpty, "Strike's model in the provider list is not a problem")
        let json = String(decoding: data, as: UTF8.self)
        suite.expect(!json.contains("baseURL") && !json.contains("consentedAt") && !json.contains("sendImages"), "it stores no address, consent or picture switch (got \(json.count) bytes)")
        suite.expect(!FilerFirstRun.isDue(marker: nil, config: config, proposals: 0, runs: 0), "First Run is not due once a provider is there, Strike's included")
        suite.expect(FilerFirstRun.isDue(marker: nil, config: FilerConfig(), proposals: 0, runs: 0), "First Run is due on an empty config")
        suite.expect(FilerFirstRun.providerLine(ai: config.ai, ready: true, name: "On-device: Strike's model", problem: nil) == "On-device: Strike's model is set up. Nothing is sent until you press Run.",
                     "the provider step says it is set up with no cloud provider at all")
        let why = LuskoAIStrikeAvailability.notDownloaded.message
        suite.expect(FilerFirstRun.providerLine(ai: config.ai, ready: false, name: "", problem: why) == why, "a model that is not downloaded is said in Strike's own words")
        let canContinue = FilerFirstRunModel(count: { _, _ in }, look: { _, _ in }).canContinue(providerReady: true)
        suite.expect(canContinue, "the provider step lets a person go on once the model is ready")
    }

    private static func noPicturesAndNoConsent(_ suite: TestSuite) {
        var provider = LuskoAIProviderConfig.strike
        provider.sendImages = true
        suite.expect(provider.isLocal && provider.hasValidConsent && provider.mayReceiveImages, "Strike's model needs no agreement, and no picture-sending switch: it is on this Mac")
        suite.expect(LuskoAIProviderConfig(id: "ollama", kind: .openAICompatible, baseURL: "http://localhost:11434/v1").mayReceiveImages, "another local provider still may receive pictures")
        switch gate(FakeEngine()).provider(config: aiConfig(), capability: .text) {
        case .success(let built): suite.expect(built.info.isLocal && built.info.displayName == "On-device: Strike's model", "the gate builds it as a local provider")
        case .failure(let error): suite.expect(false, "the gate must build Strike's model with no consent, got \(error)")
        }
        var message = LuskoAIMessage(role: .user, text: "x")
        message.images = [LuskoAIImage(data: Data([1, 2, 3]), mediaType: "image/jpeg")]
        let withImage = LuskoAIRequest(messages: [message])
        suite.expect(withImage.hasImages, "the fixture request carries a picture")
        let box = Box<String>("")
        let done = DispatchSemaphore(value: 0)
        let engine = FakeEngine()
        guard case .success(let built) = gate(engine).provider(config: aiConfig(), capability: .text) else { suite.expect(false, "the gate builds it"); return }
        Task {
            do { _ = try await built.complete(withImage); box.value = "sent" } catch let error as LuskoAIError { box.value = "\(error)" } catch { box.value = "other" }
            done.signal()
        }
        done.wait()
        suite.expect(box.value.contains("reads text only"), "a request with a picture is refused, in words (got \(box.value))")
        suite.expect(engine.bodies.isEmpty, "and the engine was never asked")
    }

    private static func fitOnlyLowers(_ suite: TestSuite) {
        var setup = FilerWorkbenchSetup()
        setup.reading = "READ"
        setup.organizing = "ORGANIZE"
        let fitted = FilerOnDevice.fit(setup)
        suite.expect(fitted.read.textBytes == 2_400 && fitted.read.pageImages == 0 && fitted.read.videoFrames == 0 && fitted.read.filesPerRequest == 1 && fitted.read.concurrent == 1,
                     "a default read is cut to 2,400 bytes of text, no page images or frames, one file at a time")
        suite.expect(fitted.read.maxOutputTokens == 900 && fitted.organize.outputTokens == 900 && fitted.organize.inputTokens == 2_200 && !fitted.read.webTools && !fitted.organize.webTools && !fitted.sendPictures,
                     "replies are cut to 900 tokens, the organize pass to 2,200 in, and no web tools or pictures")
        suite.expect(fitted.read.recordCharacters == 700 && fitted.organize.digestCharacters == 120, "a record is kept to 700 characters, a digest line to 120")
        suite.expect(fitted.reading.hasPrefix("READ\n\n") && fitted.organizing.hasPrefix("ORGANIZE\n\n") && fitted.reading != setup.reading, "a line asking for short replies follows each prompt")
        suite.expect(FilerOnDevice.fit(fitted) == fitted, "fitting twice changes nothing more")
        var small = setup
        small.read.textBytes = 1_000
        small.organize.inputTokens = 1_500
        small.read.recordCharacters = 300
        let kept = FilerOnDevice.fit(small)
        suite.expect(kept.read.textBytes == 1_000 && kept.organize.inputTokens == 1_500 && kept.read.recordCharacters == 300, "a setting already lower than the window needs is kept")
        suite.expect(FilerWorkbenchProviders(read: NoProvider(), organize: NoProvider(), picturesAllowed: false).fitting(setup) == setup, "providers that are not on-device leave the setup exactly as it was")
    }

    private struct NoProvider: LuskoAIProvider {
        var info: LuskoAIProviderInfo { LuskoAIProviderInfo(id: "none", kind: .openAICompatible, displayName: "None", isLocal: false, capabilities: [.text], models: [:]) }
        func complete(_ request: LuskoAIRequest) async throws -> LuskoAIResponse { throw LuskoAIError.unsupported("none") }
        func test() async -> Result<String, LuskoAIError> { .failure(.unsupported("none")) }
        func listModels() async throws -> [String] { [] }
    }

    private static func libraryReadingIsCut(_ suite: TestSuite) {
        var providers = FilerProviders()
        providers.chunk = 10
        providers.privacy.maxTextBytesPerFile = 8_192
        FilerOnDevice.fit(&providers)
        suite.expect(providers.chunk == 2 && providers.privacy.maxTextBytesPerFile == 2_400, "Library's own reading takes 2 files of at most 2,400 bytes (got \(providers.chunk), \(providers.privacy.maxTextBytesPerFile))")
        var one = FilerProviders()
        one.chunk = 1
        one.privacy.maxTextBytesPerFile = 512
        FilerOnDevice.fit(&one)
        suite.expect(one.chunk == 1 && one.privacy.maxTextBytesPerFile == 512, "a smaller chunk and text limit are kept")
    }

    private static func schemaIsBounded(_ suite: TestSuite) {
        let text = LuskoAISchema.string()
        let item: LuskoJSONValue = .object(["type": "object", "properties": .object(["why": text, "kind": .object(["type": "string", "enum": .array(["a", "b"])]), "rules": LuskoAISchema.array(of: text),
                                                                                  "short": .object(["type": "string", "maxLength": 20])])])
        let schema: LuskoJSONValue = .object(["type": "object", "properties": .object(["files": LuskoAISchema.array(of: item)])])
        let bounded = LuskoAIStrikeProvider.bounded(schema)
        let properties = bounded["properties"]?["files"]?["items"]?["properties"]
        suite.expect(properties?["why"]?["maxLength"]?.intValue == 400, "a free string gets the 400 character bound")
        suite.expect(properties?["rules"]?["maxItems"]?.intValue == 8 && properties?["rules"]?["items"]?["maxLength"]?.intValue == 400, "a list of strings gets 8 items of at most 400 characters")
        suite.expect(properties?["kind"]?["maxLength"] == nil, "a string with a fixed set of values gets none")
        suite.expect(properties?["short"]?["maxLength"]?.intValue == 20, "a bound already there is kept")
        suite.expect(bounded["properties"]?["files"]?["maxItems"] == nil, "a list of objects (the files) is not cut")
    }

    private static func runFitsTheWindowAndProposes(_ suite: TestSuite) {
        guard let e = env("fits") else { suite.expect(false, "the store opens"); return }
        defer { try? FileManager.default.removeItem(at: e.dir) }
        let engine = FakeEngine()
        guard let on = providers(engine, onDevice: true) else { suite.expect(false, "the gate builds Strike's model"); return }
        let result = runBench(e, setup: e.setup, providers: on)
        suite.expect(result.state == .done && result.rows.count == 3, "the run made a plan for the three files (\(result.state), \(result.rows.count) rows, \(result.reason))")
        suite.expect(result.rows.allSatisfy { $0.doing == .place && $0.problem == nil && $0.folder == "Documents/Letters" }, "every file is proposed into Documents/Letters, the folder the engine named")
        suite.expect(result.rows.sorted { $0.originalName < $1.originalName }.map(\.originalName) == ["a.txt", "b.txt", "long.txt"], "a proposal for each of the three files")
        let reads = engine.bodies.filter { (userText($0)).contains("READ each file") }
        suite.expect(reads.count == 3, "one read request per file, three in all (got \(reads.count))")
        suite.expect(reads.allSatisfy { occurrences(of: "<<<FILE", in: userText($0)) == 1 }, "no read request carries two files")
        let longRead = reads.map(userText).first { $0.contains("alpha") } ?? ""
        let alphas = occurrences(of: "alpha ", in: longRead)
        suite.expect(alphas >= 100 && alphas <= 400, "of the 12,000 bytes in the long file between 100 and 400 words are sent, about 2,400 bytes (got \(alphas))")
        let limits = engine.bodies.compactMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }.compactMap { $0["max_tokens"] as? Int }
        suite.expect(limits.count == engine.bodies.count && limits.allSatisfy { $0 <= 900 }, "every request asks for at most 900 tokens back (got \(limits))")
        let first = (try? JSONSerialization.jsonObject(with: engine.bodies.first ?? Data())) as? [String: Any]
        let format = first?["response_format"] as? [String: Any]
        suite.expect(format?["type"] as? String == "json_schema", "the reply shape goes out as json_schema, so the engine's grammar holds it")
        let whole = engine.bodies.map { String(decoding: $0, as: UTF8.self) }.joined()
        suite.expect(!whole.contains("image_url") && !whole.contains("base64"), "no picture or encoded data is in any request")
    }

    private static func otherProvidersKeepTheirSettings(_ suite: TestSuite) {
        guard let e = env("others") else { suite.expect(false, "the store opens"); return }
        defer { try? FileManager.default.removeItem(at: e.dir) }
        let engine = FakeEngine()
        guard let off = providers(engine, onDevice: false) else { suite.expect(false, "the gate builds the provider"); return }
        // Without the fitting the default estimate (0.6 tokens a byte, sized for a hosted window) leaves no room in Strike's 4,096 tokens, so this run
        // sets the sizing a person would set for a small window (the values before 2026-11-25). Everything else is the person's own setup.
        var setup = e.setup
        setup.organize.tokensPerByte = 0.25
        setup.organize.outputBase = 1_500
        setup.organize.outputPerFile = 300
        setup.organize.contextReserve = 0.1
        let result = runBench(e, setup: setup, providers: off)
        suite.expect(result.state == .done, "the same run without the fitting is done (\(result.state), \(result.reason))")
        let longRead = engine.bodies.map(userText).first { $0.contains("alpha") && $0.contains("READ each file") } ?? ""
        let alphas = occurrences(of: "alpha ", in: longRead)
        suite.expect(alphas >= 1_900, "without the fitting all 2,000 words of the long file go in the one request (got \(alphas))")
        suite.expect(!longRead.contains("Keep the record short"), "and the prompt is the person's own")
    }

    private static func unavailableStopsTheRunInWords(_ suite: TestSuite) {
        guard let e = env("down") else { suite.expect(false, "the store opens"); return }
        defer { try? FileManager.default.removeItem(at: e.dir) }
        let engine = FakeEngine()
        engine.state = .notDownloaded
        guard let on = providers(engine, onDevice: true) else { suite.expect(false, "the gate builds Strike's model"); return }
        let result = runBench(e, setup: e.setup, providers: on)
        suite.expect(result.state == .failed && result.rows.isEmpty, "a model that is not there ends the run with no plan (\(result.state))")
        suite.expect(result.reason.contains("Strike's model is not downloaded yet"), "and the run says why, in Strike's words (got \"\(result.reason)\")")
        suite.expect(engine.bodies.isEmpty, "nothing was sent")
    }

    // MARK: pictures

    private static func pictureRulesFollowTheChosenModel(_ suite: TestSuite) {
        let engine = FakeEngine()
        engine.readsPictures = false
        suite.expect(!FilerOnDevice.mayUsePictures(.strike, engine: engine), "a text-only model: no picture may go to Strike")
        engine.readsPictures = true
        suite.expect(FilerOnDevice.mayUsePictures(.strike, engine: engine), "the same provider once the chosen model reads pictures: pictures may go, with no agreement")
        suite.expect(!FilerOnDevice.mayUsePictures(.strike, engine: nil), "no engine, no pictures")
        suite.expect(!FilerOnDevice.mayUsePictures(nil, engine: engine), "no provider, no pictures")
        let cloud = LuskoAIProviderConfig(id: "cloud", kind: .openAICompatible, baseURL: "https://api.example.org/v1")
        suite.expect(!FilerOnDevice.mayUsePictures(cloud, engine: engine), "a hosted provider still needs its own agreement and picture switch, whatever Strike's model reads")
        suite.expect(FilerPictureGate.mayAttach(.strike), "Filer's picture gate lets Strike's model through (the engine decides whether it can look)")
        var off = FilerWorkbenchSetup()
        off.sendPictures = false
        engine.readsPictures = true
        suite.expect(appProviders(engine, setup: off)?.picturesAllowed == false, "the setup's own switch off still keeps pictures back")
        suite.expect(appProviders(engine, setup: FilerWorkbenchSetup())?.picturesAllowed == true, "with the switch on and a vision model, pictures are allowed")
    }

    private static func fitSizesPicturesForTheWindow(_ suite: TestSuite) {
        let setup = FilerWorkbenchSetup()
        let sees = FilerOnDevice.fit(setup, readsPictures: true)
        suite.expect(sees.sendPictures && sees.read.imageSide == 512 && sees.read.picturesPerRequest == 1 && sees.read.filesPerRequest == 1,
                     "with a vision model a picture is sent, cut to 512 pixels, one to a request (got \(sees.read.imageSide), \(sees.read.picturesPerRequest))")
        suite.expect(sees.read.textBytes == 1_200 && sees.read.pageImages == 0 && sees.read.videoFrames == 0, "its text is cut to 1,200 bytes, and no page images or video frames ride along")
        let blind = FilerOnDevice.fit(setup, readsPictures: false)
        suite.expect(!blind.sendPictures && blind.read.textBytes == 2_400 && blind.read.imageSide == 1_536, "a text-only model: no pictures, the 2,400-byte text cut, image size untouched")
        var small = FilerWorkbenchSetup()
        small.read.imageSide = 256
        small.read.textBytes = 800
        let kept = FilerOnDevice.fit(small, readsPictures: true)
        suite.expect(kept.read.imageSide == 256 && kept.read.textBytes == 800, "a setting already lower is kept")
        var off = FilerWorkbenchSetup()
        off.sendPictures = false
        suite.expect(!FilerOnDevice.fit(off, readsPictures: true).sendPictures, "fitting never turns a person's no-pictures switch on")
    }

    private static func visionModelGetsThePicture(_ suite: TestSuite) {
        guard let e = pictureEnv("vision") else { suite.expect(false, "the store opens"); return }
        defer { try? FileManager.default.removeItem(at: e.dir) }
        let engine = FakeEngine()
        engine.readsPictures = true
        guard let on = appProviders(engine, setup: e.setup) else { suite.expect(false, "the gate builds Strike's model"); return }
        let result = runBench(e, setup: e.setup, providers: on)
        suite.expect(result.state == .done && result.rows.count == 1 && result.rows.allSatisfy { $0.doing == .place && $0.problem == nil }, "a picture file with no text in it is placed (\(result.state), \(result.rows.count), \(result.reason))")
        let reads = engine.bodies.filter { userText($0).contains("READ each file") }
        let sent = reads.flatMap { pictures(in: $0) }
        suite.expect(reads.count == 1 && sent.count == 1, "the read request for it carries exactly one picture (requests \(reads.count), pictures \(sent.count))")
        if let size = sent.first.flatMap(pixelSize) {
            suite.expect(size.0 == 512 && size.1 == 384, "the picture was cut down from 1600 by 1200 to 512 by 384 (got \(size))")
        } else { suite.expect(false, "the picture in the request is a readable image") }
        suite.expect(engine.bodies.filter { !userText($0).contains("READ each file") }.allSatisfy { pictures(in: $0).isEmpty }, "the organize request carries no picture")
    }

    private static func textOnlyModelGetsNoPicture(_ suite: TestSuite) {
        guard let e = pictureEnv("blind") else { suite.expect(false, "the store opens"); return }
        defer { try? FileManager.default.removeItem(at: e.dir) }
        let engine = FakeEngine()
        engine.readsPictures = false
        guard let on = appProviders(engine, setup: e.setup) else { suite.expect(false, "the gate builds Strike's model"); return }
        let result = runBench(e, setup: e.setup, providers: on)
        suite.expect(result.state == .done && result.rows.count == 1 && result.rows.allSatisfy { $0.doing == .place }, "the picture is still placed, from the text Filer makes (\(result.state), \(result.reason))")
        let whole = engine.bodies.map { String(decoding: $0, as: UTF8.self) }.joined()
        suite.expect(!engine.bodies.isEmpty && !whole.contains("image_url") && !whole.contains("base64"), "and no picture was sent (\(engine.bodies.count) requests)")
    }

    private static func modelChangedMidRunDropsThePicture(_ suite: TestSuite) {
        guard let e = pictureEnv("swap") else { suite.expect(false, "the store opens"); return }
        defer { try? FileManager.default.removeItem(at: e.dir) }
        let engine = FakeEngine()
        engine.readsPictures = true
        guard let on = appProviders(engine, setup: e.setup) else { suite.expect(false, "the gate builds Strike's model"); return }
        // The person picks a text-only model after the run was set up and before the request is made.
        engine.readsPictures = false
        let result = runBench(e, setup: e.setup, providers: on)
        suite.expect(result.state == .done && result.rows.count == 1, "the run still finishes (\(result.state), \(result.reason))")
        suite.expect(engine.bodies.flatMap { pictures(in: $0) }.isEmpty, "the capability is read at the request: no picture went to a model that cannot read one")
    }

    private static func libraryPicturesFollowTheModel(_ suite: TestSuite) {
        var providers = FilerProviders()
        FilerOnDevice.fit(&providers, readsPictures: true)
        suite.expect(providers.privacy.imageMaxSide == 512 && providers.privacy.maxTextBytesPerFile == 1_200 && providers.chunk == 2,
                     "Library's reading sends pictures at 512 pixels with 1,200 bytes of text when the model reads pictures (got \(providers.privacy.imageMaxSide), \(providers.privacy.maxTextBytesPerFile))")
        var blind = FilerProviders()
        FilerOnDevice.fit(&blind, readsPictures: false)
        suite.expect(blind.privacy.imageMaxSide == 1_024 && blind.privacy.maxTextBytesPerFile == 2_400, "a text-only model: the picture size is left alone and the text is cut to 2,400 bytes")
        var cloudText = LuskoAIPrivacy()
        FilerOnDevice.fitPictures(&cloudText)
        suite.expect(cloudText.imageMaxSide == 512 && cloudText.imageJPEGQuality == 0.7, "when Strike is only the picture provider, the pictures are sized for it")
    }
}
