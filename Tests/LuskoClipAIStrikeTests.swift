// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer: Strike's on-device model as the one extra AI provider (kind `.strike`). Run with `./build.sh --test-suite=lusko-clip-ai-strike`.
// The provider is built by the SHIPPED gate from the copy `LuskoClipAIConfig.gateConfig` makes, over a fake `LuskoAIStrikeEngine` (the real one is the app-only
// `LuskoWriterStrikeBridge`); the network is a counting transport, so "nothing left the Mac" is counted, not asserted of a flag. Expectations are hand-worked values.

import Foundation
import ImageIO

enum LuskoClipAIStrikeTests {
    static let expectedCases = 12

    private static var ran = 0

    static func run(_ suite: TestSuite) {
        ran = 0
        func named(_ name: String, _ body: @escaping () -> Void) { ran += 1; suite.run(name, body) }

        named("ClipAIStrike.kindDecodesAndIsLocal") { kindDecodesAndIsLocal(suite) }
        named("ClipAIStrike.pickerOffersItOnce") { pickerOffersItOnce(suite) }
        named("ClipAIStrike.gateConfigAddsItOnlyWhenChosen") { gateConfigAddsItOnlyWhenChosen(suite) }
        named("ClipAIStrike.gateAsksNoConsentAndSendsStructuredBody") { gateAsksNoConsentAndSendsStructuredBody(suite) }
        named("ClipAIStrike.unavailableIsSaidPlainly") { unavailableIsSaidPlainly(suite) }
        named("ClipAIStrike.batchClassifiesThroughTheEngine") { batchClassifiesThroughTheEngine(suite) }
        named("ClipAIStrike.problemsKnowTheBuiltIn") { problemsKnowTheBuiltIn(suite) }
        named("ClipAIStrike.engineFailuresMap") { engineFailuresMap(suite) }
        named("ClipAIStrike.picturesOnlyWhenTheModelReadsThem") { picturesOnlyWhenTheModelReadsThem(suite) }
        named("ClipAIStrike.copiedPictureGoesToAVisionModel") { copiedPictureGoesToAVisionModel(suite) }
        named("ClipAIStrike.copiedPictureStaysHomeFromATextOnlyModel") { copiedPictureStaysHomeFromATextOnlyModel(suite) }
        named("ClipAIStrike.pictureRulesStillApply") { pictureRulesStillApply(suite) }
        suite.expect(ran == expectedCases, "ClipAIStrike ran \(ran) cases, expected \(expectedCases)")
    }

    // MARK: Fixtures

    private static let base = Date(timeIntervalSince1970: 1_700_000_000)

    /// Answers by script and keeps every body it was sent.
    private final class FakeEngine: LuskoAIStrikeEngine, @unchecked Sendable {
        private let lock = NSLock()
        private var sent: [Data] = []
        var result: LuskoAIStrikeResult = .text(#"{"items":[]}"#)
        var script: ((Data) -> String)?
        var state: LuskoAIStrikeAvailability = .ready
        /// Whether this fake model reads pictures (a model with a vision projector).
        var pictures = false

        var bodies: [Data] { lock.lock(); defer { lock.unlock() }; return sent }
        func availability() async -> LuskoAIStrikeAvailability { state }
        func acceptsImages() async -> Bool { pictures }
        func chat(body: Data, timeout: TimeInterval) async -> LuskoAIStrikeResult {
            lock.lock(); sent.append(body); lock.unlock()
            if let script { return .text(script(body)) }
            return result
        }
    }

    private static func gate(_ engine: LuskoAIStrikeEngine?) -> LuskoAIGate {
        LuskoAIGate(keys: LuskoInMemoryAIKeyStore(), makeTransport: { LuskoAIURLSessionTransport(protocolClasses: [LuskoCountingURLProtocol.self]) },
                    strikeEngine: engine)
    }

    private static func ours() -> LuskoClipAIConfig {
        var ours = LuskoClipAIConfig()
        ours.enabled = true
        ours.provider = LuskoAIProviderConfig.strikeID
        return ours
    }

    private static func withStore(_ body: (LuskoClipStore) -> Void) {
        let root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("lusko-clip-ai-strike-\(UUID().uuidString)", isDirectory: true).resolvingSymlinksInPath()
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        guard let store = try? LuskoClipStore(directory: root.appendingPathComponent("clipboard-organizer", isDirectory: true)) else {
            print("ClipAIStrike: the scratch store did not open")
            return
        }
        defer { store.close() }
        body(store)
    }

    @discardableResult
    private static func add(_ store: LuskoClipStore, _ text: String, at offset: Double) -> String {
        let item = LuskoClipNewItem(origin: .capture, kind: .text, column: "text", classifierVersion: 1, contentHash: LuskoClipStore.contentHash(text: text), body: text,
                                    preview: String(text.prefix(160)), cleanURL: nil, sourceBundleID: nil, copiedAt: base.addingTimeInterval(offset))
        return (try? store.upsert(item).id) ?? ""
    }

    /// A 1600 by 1200 PNG, stored the way a copied picture is.
    @discardableResult
    private static func addPicture(_ store: LuskoClipStore, at offset: Double, source: String? = nil, never: Bool = false) -> String {
        let width = 1_600, height = 1_200
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return "" }
        context.setFillColor(CGColor(red: Double(offset) / 10, green: 0.5, blue: 0.2, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        guard let image = context.makeImage(), let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return "" }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
        guard let kept = try? store.storeImage(pngData: data as Data) else { return "" }
        let item = LuskoClipNewItem(origin: .capture, kind: .image, column: "media", classifierVersion: 1, contentHash: kept.hash, body: nil, preview: "Image 1600 x 1200",
                                    imageName: kept.name, imageWidth: width, imageHeight: height, cleanURL: nil, sourceBundleID: source, copiedAt: base.addingTimeInterval(offset))
        let id = (try? store.upsert(item).id) ?? ""
        if never { try? store.setAINever(id, true) }
        return id
    }

    /// Answers every item key it finds in the user turn, the way the model is asked to.
    private static func answerEveryItem(_ body: Data) -> String {
        let messages = (object(body)["messages"] as? [[String: Any]]) ?? []
        let content = messages.last?["content"]
        let user = (content as? String) ?? ((content as? [[String: Any]]) ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
        var keys: [String] = []
        for line in user.components(separatedBy: "\n") where line.hasPrefix("<<<ITEM ") {
            if let start = line.range(of: "id=\""), let end = line[start.upperBound...].firstIndex(of: "\"") { keys.append(String(line[start.upperBound..<end])) }
        }
        let items = keys.map { ["id": $0, "collection": "none", "newCollectionName": "Photos", "confidence": 0.8, "reason": "a copied picture"] as [String: Any] }
        return String(decoding: (try? JSONSerialization.data(withJSONObject: ["items": items])) ?? Data(), as: UTF8.self)
    }

    private static func pictureBatch(_ store: LuskoClipStore, engine: FakeEngine, provider: String? = LuskoAIProviderConfig.strikeID) -> LuskoClipAIBatch {
        let config = ours()
        return LuskoClipAIBatch(store: store, settings: LuskoClipAIRunSettings(config),
                                provider: { gate(engine).provider(config: config.gateConfig(base: LuskoAIConfig()), capability: .text) },
                                pictures: LuskoClipAIPictures.stored(in: store, engine: engine, provider: provider), now: { base })
    }

    private static func pictureParts(_ body: Data) -> [[String: Any]] {
        ((object(body)["messages"] as? [[String: Any]]) ?? []).flatMap { ($0["content"] as? [[String: Any]]) ?? [] }.filter { $0["type"] as? String == "image_url" }
    }

    private static func call(_ provider: any LuskoAIProvider, _ request: LuskoAIRequest) -> Result<LuskoAIResponse, Error> {
        miAwait { do { return .success(try await provider.complete(request)) } catch { return .failure(error) } }
    }

    private static func object(_ data: Data) -> [String: Any] { (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:] }

    // MARK: cases

    private static func kindDecodesAndIsLocal(_ suite: TestSuite) {
        let json = #"{"id":"s","kind":"strike"}"#
        let decoded = try? JSONDecoder().decode(LuskoAIProviderConfig.self, from: Data(json.utf8))
        suite.expect(decoded?.kind == .strike, "kind \"strike\" decodes, got \(String(describing: decoded?.kind))")
        suite.expect(LuskoAIProviderKind(rawValue: "strike") == .strike && LuskoAIProviderKind.allCases.contains(.strike), "strike is a provider kind")
        suite.expect(decoded?.isLocal == true && decoded?.hasValidConsent == true, "it is on this Mac, so it needs no consent")
        suite.expect(decoded?.endpointKey == "strike|on-device", "its destination is the fixed on-device key, got \(String(describing: decoded?.endpointKey))")
        let encoded = decoded.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) } ?? ""
        suite.expect(encoded.contains("\"kind\":\"strike\"") && !encoded.contains("baseURL") && !encoded.contains("consent"), "it encodes with no address and no consent, got \(encoded)")
        let wrong = try? JSONDecoder().decode(LuskoAIProviderConfig.self, from: Data(#"{"id":"s","kind":"strik"}"#.utf8))
        suite.expect(wrong == nil, "a misspelt kind is still a named error")
        let built = LuskoAIProviderConfig.strike
        suite.expect(built.id == "strike" && built.kind == .strike && built.title == "On-device: Strike's model", "the built-in is one provider titled for the picker, got \(built.title)")
    }

    private static func pickerOffersItOnce(_ suite: TestSuite) {
        suite.expect(LuskoClipAIConfig.choices(from: []).map(\.id) == ["strike"], "with no stored providers the picker still has one choice")
        let remote = LuskoAIProviderConfig(id: "remote", kind: .openAICompatible, baseURL: "https://models.example.test/v1")
        suite.expect(LuskoClipAIConfig.choices(from: [remote]).map(\.id) == ["remote", "strike"], "Organizer's providers first, then Strike's model")
        let mine = LuskoAIProviderConfig(id: "strike", kind: .strike, displayName: "Mine")
        suite.expect(LuskoClipAIConfig.choices(from: [remote, mine]).map(\.title) == ["remote", "Mine"], "a stored provider with that id is not shown twice")
    }

    private static func gateConfigAddsItOnlyWhenChosen(_ suite: TestSuite) {
        var organizer = LuskoAIConfig()
        organizer.providers = [LuskoAIProviderConfig(id: "remote", kind: .openAICompatible, baseURL: "https://models.example.test/v1")]
        var chosenRemote = LuskoClipAIConfig()
        chosenRemote.enabled = true
        chosenRemote.provider = "remote"
        suite.expect(chosenRemote.gateConfig(base: organizer).providers.map(\.id) == ["remote"], "another provider chosen: Organizer's list is passed through unchanged")
        let withStrike = ours().gateConfig(base: organizer)
        suite.expect(withStrike.providers.map(\.id) == ["remote", "strike"] && withStrike.textProvider == "strike" && withStrike.visionProvider == nil,
                     "Strike chosen: it is added to the copy and is the text provider, got \(withStrike.providers.map(\.id)) / \(String(describing: withStrike.textProvider))")
        suite.expect(withStrike.enabled && organizer.providers.count == 1, "our switch is the one used, and Organizer's own list is not touched")
        var off = ours()
        off.enabled = false
        suite.expect(off.gateConfig(base: organizer).enabled == false, "switch off: the gate is closed even for Strike")
    }

    private static func gateAsksNoConsentAndSendsStructuredBody(_ suite: TestSuite) {
        let engine = FakeEngine()
        engine.result = .text(#"{"items":[{"id":"i1","collection":"none","confidence":0.5,"reason":"x"}]}"#)
        LuskoCountingURLProtocol.reset()
        let config = ours().gateConfig(base: LuskoAIConfig())
        guard case .success(let provider) = gate(engine).provider(config: config, capability: .text) else {
            suite.expect(false, "the gate builds Strike's provider with no consent, no key and no address")
            return
        }
        let schema = LuskoClipAIPrompt.schema(itemKeys: ["i1"], collectionKeys: [])
        var request = LuskoAIRequest(messages: [LuskoAIMessage(role: .system, text: "SYSTEM"), LuskoAIMessage(role: .user, text: "USER")], schema: schema)
        request.maxOutputTokens = 4_000
        let response = try? call(provider, request).get()
        suite.expect(response?.json != nil && response?.modelUsed == "strike", "the engine's reply comes back parsed as JSON, attributed to strike")
        suite.expect(LuskoCountingURLProtocol.count == 0, "nothing reached the network layer, got \(LuskoCountingURLProtocol.count)")
        let sent = object(engine.bodies.first ?? Data())
        suite.expect(engine.bodies.count == 1, "exactly one call reached the engine, got \(engine.bodies.count)")
        suite.expect(sent["max_tokens"] as? Int == 1_024, "the output is capped to fit Strike's window, got \(String(describing: sent["max_tokens"]))")
        suite.expect(sent["stream"] as? Bool == false && sent["temperature"] as? Double == 0, "no streaming, temperature 0")
        let format = sent["response_format"] as? [String: Any]
        let inner = format?["json_schema"] as? [String: Any]
        let sentSchema = inner?["schema"] as? [String: Any]
        suite.expect(format?["type"] as? String == "json_schema" && (sentSchema?["required"] as? [String]) == ["items"],
                     "the batch's JSON schema goes out as response_format json_schema, got \(String(describing: format))")
        let messages = sent["messages"] as? [[String: Any]]
        suite.expect(messages?.map { $0["role"] as? String ?? "" } == ["system", "user"] && messages?.last?["content"] as? String == "USER", "system then user, text unchanged")
    }

    private static func unavailableIsSaidPlainly(_ suite: TestSuite) {
        let config = ours().gateConfig(base: LuskoAIConfig())
        let request = LuskoAIRequest(messages: [LuskoAIMessage(role: .user, text: "hi")])
        // No engine at all (a build or a context without Strike).
        if case .success(let provider) = gate(nil).provider(config: config, capability: .text) {
            suite.expect(failure(call(provider, request)).map(LuskoAIStrings.message(for:)) == LuskoAIStrikeAvailability.off.message, "no engine says Strike is off")
        } else {
            suite.expect(false, "the gate still builds the provider so the reason can be said")
        }
        for (state, words) in [(LuskoAIStrikeAvailability.notDownloaded, "not downloaded"), (.off, "Strike is off"), (.noHelper, "no on-device language model")] {
            let engine = FakeEngine()
            engine.result = .unavailable(state)
            guard case .success(let provider) = gate(engine).provider(config: config, capability: .text) else { suite.expect(false, "provider for \(state)"); continue }
            let said = failure(call(provider, request)).map(LuskoAIStrings.message(for:)) ?? ""
            suite.expect(said.contains(words), "\(state) is said as \"\(words)\", got \"\(said)\"")
        }
        let ready = FakeEngine()
        guard case .success(let provider) = gate(ready).provider(config: config, capability: .text) else { suite.expect(false, "provider for ready"); return }
        if case .success = miAwait({ await provider.test() }) { suite.expect(true, "Test succeeds when the model is ready") } else { suite.expect(false, "Test succeeds when the model is ready") }
        let engineless = FakeEngine()
        engineless.state = .notDownloaded
        guard case .success(let blocked) = gate(engineless).provider(config: config, capability: .text) else { return }
        if case .failure = miAwait({ await blocked.test() }) { suite.expect(true, "Test fails when the model is not downloaded") } else { suite.expect(false, "Test fails when the model is not downloaded") }
    }

    private static func failure(_ result: Result<LuskoAIResponse, Error>) -> LuskoAIError? {
        if case .failure(let error) = result { return error as? LuskoAIError }
        return nil
    }

    private static func batchClassifiesThroughTheEngine(_ suite: TestSuite) {
        withStore { store in
            let long = String(repeating: "invoice total due ", count: 200)   // 3,600 characters
            add(store, "meeting notes about the quarterly budget review", at: 0)
            add(store, "func parse(_ text: String) -> Int { return text.count }", at: 1)
            add(store, long, at: 2)
            add(store, "remember to buy oat milk and eggs tomorrow", at: 3)
            add(store, "the quick brown fox jumps over the lazy dog", at: 4)
            let engine = FakeEngine()
            engine.script = { body in
                // Answers every item key it finds in the user turn, the way the model is asked to.
                let messages = (object(body)["messages"] as? [[String: Any]]) ?? []
                let user = messages.last?["content"] as? String ?? ""
                var keys: [String] = []
                for line in user.components(separatedBy: "\n") where line.hasPrefix("<<<ITEM ") {
                    if let start = line.range(of: "id=\""), let end = line[start.upperBound...].firstIndex(of: "\"") { keys.append(String(line[start.upperBound..<end])) }
                }
                let items = keys.map { ["id": $0, "collection": "none", "confidence": 0.4, "reason": "a copied note"] as [String: Any] }
                let data = (try? JSONSerialization.data(withJSONObject: ["items": items])) ?? Data()
                return String(decoding: data, as: UTF8.self)
            }
            let organizer = LuskoAIConfig()
            let config = ours()
            let batch = LuskoClipAIBatch(store: store, settings: LuskoClipAIRunSettings(config), provider: { gate(engine).provider(config: config.gateConfig(base: organizer), capability: .text) },
                                         now: { base })
            let outcome = miAwait { await batch.run() }
            suite.expect(outcome.blocked == nil && outcome.failure == nil, "the run is not refused and does not fail, got \(outcome)")
            suite.expect(outcome.requests == 2 && outcome.sent == 5, "five items go in two requests of at most three, got \(outcome.requests) requests / \(outcome.sent) sent")
            suite.expect(outcome.noSuggestion == 5 && store.proposalCount(status: .none) == 5, "every item the model answered is recorded, got \(outcome.noSuggestion)")
            let longest = engine.bodies.flatMap { ((object($0)["messages"] as? [[String: Any]]) ?? []).compactMap { $0["content"] as? String } }.map(\.count).max() ?? 0
            suite.expect(longest < 3_600, "the 3,600-character clip is cut for the small window (largest message \(longest) characters)")
            let settings = LuskoClipAIRunSettings(config, batchSize: 10)
            suite.expect(settings.batchSize == 3 && settings.maxCharsPerItem == 600, "Strike's run settings are 3 items of 600 characters, got \(settings.batchSize) / \(settings.maxCharsPerItem)")
            var remote = LuskoClipAIConfig()
            remote.provider = "remote"
            let hosted = LuskoClipAIRunSettings(remote, batchSize: 10)
            suite.expect(hosted.batchSize == 10 && hosted.maxCharsPerItem == 2_000, "another provider keeps the person's batch size and character limit")
        }
    }

    private static func problemsKnowTheBuiltIn(_ suite: TestSuite) {
        let found = ours().problems(providers: [])
        suite.expect(!found.contains { $0.detail.contains("not among Organizer's providers") }, "choosing Strike with an empty Organizer list is not a problem, got \(found.map(\.detail))")
        var ghost = ours()
        ghost.provider = "ghost"
        suite.expect(ghost.problems(providers: []).contains { $0.detail.contains("\"ghost\" is not among Organizer's providers") }, "an unknown id still warns")
        // The key round-trips through config.json's strict decoder with the provider in it.
        let text = #"{"ai":{"enabled":true,"provider":"strike"}}"#
        let decoded = try? JSONDecoder().decode(LuskoClipOrganizerConfig.self, from: Data(text.utf8))
        suite.expect(decoded?.ai.provider == "strike" && decoded?.ai.enabled == true && decoded?.ai.consent == nil, "clipboardOrganizer.ai.provider \"strike\" decodes with no consent record")
    }

    private static func picturesOnlyWhenTheModelReadsThem(_ suite: TestSuite) {
        let config = ours().gateConfig(base: LuskoAIConfig())
        let image = LuskoAIImage(data: Data([0xFF, 0xD8, 0xFF]), mediaType: "image/jpeg")
        let blindEngine = FakeEngine()
        guard case .success(let blind) = gate(blindEngine).provider(config: config, capability: .text) else { suite.expect(false, "provider for a text-only model"); return }
        let refused = failure(call(blind, LuskoAIRequest(messages: [LuskoAIMessage(role: .user, text: "look", images: [image])])))
        suite.expect(refused?.logLabel == "unsupported" && blindEngine.bodies.isEmpty, "a text-only model refuses a picture and is never called")

        let seeing = FakeEngine()
        seeing.pictures = true
        seeing.result = .text("a grey square")
        guard case .success(let provider) = gate(seeing).provider(config: config, capability: .text) else { suite.expect(false, "provider for a vision model"); return }
        let request = LuskoAIRequest(messages: [LuskoAIMessage(role: .system, text: "SYSTEM"), LuskoAIMessage(role: .user, text: "what is this", images: [image])])
        let response = try? call(provider, request).get()
        suite.expect(response?.text == "a grey square", "a vision model answers a picture, got \(String(describing: response?.text))")
        let sent = object(seeing.bodies.first ?? Data())
        let messages = sent["messages"] as? [[String: Any]] ?? []
        let parts = messages.last?["content"] as? [[String: Any]] ?? []
        let url = (parts.last?["image_url"] as? [String: Any])?["url"] as? String ?? ""
        suite.expect(parts.first?["type"] as? String == "text" && parts.first?["text"] as? String == "what is this"
                        && url == "data:image/jpeg;base64," + image.data.base64EncodedString(),
                     "the picture goes out as an image part beside its text")
        suite.expect(messages.first?["content"] as? String == "SYSTEM", "a text-only message keeps its plain string content")
    }

    private static func engineFailuresMap(_ suite: TestSuite) {
        let config = ours().gateConfig(base: LuskoAIConfig())
        let cases: [(LuskoAIStrikeResult, String)] = [(.timedOut, "timedOut"), (.failed, "http(0)"), (.badResponse, "badOutput")]
        for (result, label) in cases {
            let engine = FakeEngine()
            engine.result = result
            guard case .success(let provider) = gate(engine).provider(config: config, capability: .text) else { suite.expect(false, "provider for \(result)"); continue }
            var request = LuskoAIRequest(messages: [LuskoAIMessage(role: .user, text: "hi")])
            request.timeout = 7
            suite.expect(failure(call(provider, request))?.logLabel == label, "\(result) maps to \(label)")
        }
        let image = LuskoAIMessage(role: .user, text: "look", images: [LuskoAIImage(data: Data([1]), mediaType: "image/png")])
        guard case .success(let provider) = gate(FakeEngine()).provider(config: config, capability: .text) else { suite.expect(false, "provider for pictures"); return }
        suite.expect(failure(call(provider, LuskoAIRequest(messages: [image])))?.logLabel == "unsupported", "a picture is refused: Strike's model reads text only")
    }

    private static func copiedPictureGoesToAVisionModel(_ suite: TestSuite) {
        withStore { store in
            addPicture(store, at: 1)
            add(store, "meeting notes about the quarterly budget review", at: 2)
            let engine = FakeEngine()
            engine.pictures = true
            engine.script = answerEveryItem
            let outcome = miAwait { await pictureBatch(store, engine: engine).run() }
            suite.expect(outcome.blocked == nil && outcome.failure == nil, "the run is not refused and does not fail, got \(outcome)")
            suite.expect(outcome.requests == 2 && outcome.sent == 2 && outcome.proposed == 2, "the note goes in one request and the picture in its own (requests \(outcome.requests), sent \(outcome.sent), proposed \(outcome.proposed))")
            let withPicture = engine.bodies.filter { !pictureParts($0).isEmpty }
            suite.expect(withPicture.count == 1 && pictureParts(withPicture[0]).count == 1, "exactly one request carries a picture, and it carries one")
            let url = (pictureParts(withPicture.first ?? Data()).first?["image_url"] as? [String: Any])?["url"] as? String ?? ""
            let bytes = url.range(of: ",").flatMap { Data(base64Encoded: String(url[$0.upperBound...])) }
            let source = bytes.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }
            let props = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] }
            suite.expect(url.hasPrefix("data:image/jpeg;base64,") && props?[kCGImagePropertyPixelWidth] as? Int == 512 && props?[kCGImagePropertyPixelHeight] as? Int == 384,
                         "the picture is sent as a 512 by 384 JPEG, cut down from 1600 by 1200 (got \(String(describing: props?[kCGImagePropertyPixelWidth])) by \(String(describing: props?[kCGImagePropertyPixelHeight])))")
            let text = engine.bodies.filter { pictureParts($0).isEmpty }
            suite.expect(text.count == 1 && !String(decoding: text[0], as: UTF8.self).contains("A copied picture"), "the text request does not mention the picture")
            suite.expect(store.proposalCount(status: .pending) == 2, "both are left as proposals for the person to read")
        }
    }

    private static func copiedPictureStaysHomeFromATextOnlyModel(_ suite: TestSuite) {
        withStore { store in
            let picture = addPicture(store, at: 1)
            add(store, "meeting notes about the quarterly budget review", at: 2)
            let engine = FakeEngine()
            engine.pictures = false
            engine.script = answerEveryItem
            let outcome = miAwait { await pictureBatch(store, engine: engine).run() }
            suite.expect(outcome.requests == 1 && outcome.sent == 1, "only the note is sent (requests \(outcome.requests), sent \(outcome.sent))")
            let whole = engine.bodies.map { String(decoding: $0, as: UTF8.self) }.joined()
            suite.expect(!whole.contains("image_url") && !whole.contains("base64") && !whole.contains("A copied picture"), "nothing about the picture reached the model")
            suite.expect(store.proposalCount(status: .pending) == 1 && store.proposalCount(status: .none) == 0, "and the picture was not recorded as looked at, so a later run with a vision model still takes it")
            // The model is switched to one that reads pictures: the same store, the next run, takes it.
            engine.pictures = true
            let again = miAwait { await pictureBatch(store, engine: engine).run() }
            suite.expect(again.sent == 1 && engine.bodies.contains { !pictureParts($0).isEmpty }, "after the switch the next run sends the picture (\(picture.isEmpty ? "no id" : "id ok"), sent \(again.sent))")
            // Another chosen provider never gets pictures, whatever Strike's model reads.
            suite.expect(LuskoClipAIPictures.stored(in: store, engine: engine, provider: "some-cloud") == nil && LuskoClipAIPictures.stored(in: store, engine: engine, provider: nil) == nil,
                         "for any provider but Strike's model there are no pictures to offer")
        }
    }

    private static func pictureRulesStillApply(_ suite: TestSuite) {
        withStore { store in
            addPicture(store, at: 1, source: "com.1password.1password")
            addPicture(store, at: 2, never: true)
            addPicture(store, at: 3)
            suite.expect(((try? store.aiRows(pictures: false))?.count ?? -1) == 0 && ((try? store.aiRows(pictures: true))?.count ?? -1) == 3,
                         "a run without pictures selects none of the three, a run with pictures selects all three")
            let engine = FakeEngine()
            engine.pictures = true
            engine.script = answerEveryItem
            let outcome = miAwait { await pictureBatch(store, engine: engine).run() }
            suite.expect(outcome.sent == 1 && outcome.requests == 1, "of three pictures only the one with no rule against it is sent (sent \(outcome.sent), requests \(outcome.requests))")
            suite.expect(outcome.excluded["passwordManager"] == 1 && outcome.excluded["aiNever"] == 1, "a password manager's picture and a never-send picture are kept out, with their reasons (got \(outcome.excluded))")
        }
    }
}
