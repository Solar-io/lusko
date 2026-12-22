// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// A saved AI key is only sent to the endpoint it was saved for (docs/lusko/PLAN-CENTRAL-AI-MODELS.md, Track A item d). Runs inside
// `--test-suite=lusko-ai-client`. No network: `LuskoCountingURLProtocol` answers and counts. Expected values are hand-worked.

import Foundation

enum LuskoAIKeyBindingTests {
    private static let home = "https://models.example.test/v1"
    private static let elsewhere = "https://evil.example.test/v1"

    static func run(_ suite: TestSuite) {
        suite.run("AIKeyBinding.sentToItsRecordedEndpoint") { sentToRecorded(suite) }
        suite.run("AIKeyBinding.refusedForChangedEndpoint") { refusedForChanged(suite) }
        suite.run("AIKeyBinding.adapterRefusesEvenWithoutTheGate") { adapterRefuses(suite) }
        suite.run("AIKeyBinding.reenteringTheKeyRebinds") { reenter(suite) }
        suite.run("AIKeyBinding.refusalIsEnglishAndGerman") { words(suite) }
        suite.run("AIKeyBinding.migrationRecordsAndKeepsEveryKey") { migration(suite) }
        suite.run("AIKeyBinding.migrationIsIdempotent") { idempotent(suite) }
        suite.run("AIKeyBinding.unboundKeyIsBoundOnFirstUse") { firstUse(suite) }
        suite.run("AIKeyBinding.removingAKeyRemovesItsBinding") { removal(suite) }
    }

    private static func provider(_ id: String = "remote", _ address: String = home, kind: LuskoAIProviderKind = .openAICompatible) -> LuskoAIProviderConfig {
        LuskoAIProviderConfig(id: id, kind: kind, baseURL: address, models: ["text": "m-text", "vision": "m-vision"])
    }

    private static func ask(_ gate: LuskoAIGate, _ config: LuskoAIConfig) -> Result<LuskoAIResponse, LuskoAIError> {
        switch gate.provider(config: config, capability: .text) {
        case .failure(let error): return .failure(error)
        case .success(let built):
            return miAwait { do { return .success(try await built.complete(LuskoAIFixtures.request())) } catch let e as LuskoAIError { return .failure(e) } catch { return .failure(.cancelled) } }
        }
    }

    // (a)
    private static func sentToRecorded(_ suite: TestSuite) {
        let n = "AIKeyBinding.sentToItsRecordedEndpoint"
        LuskoCountingURLProtocol.reset()
        let keys = LuskoInMemoryAIKeyStore()
        try? LuskoAIKeyManager(store: keys).save(LuskoAIFixtures.key, for: provider())
        suite.expect(keys.snapshot[LuskoAIKeyBinding.account(providerID: "remote")] == "openAICompatible|https://models.example.test:443", "\(n): saving records the endpoint")
        let result = ask(LuskoAIFixtures.cloudGate(keys: keys), LuskoAIFixtures.cloudConfig(baseURL: home))
        guard case .success = result else { suite.expect(false, "\(n): the request goes through, got \(result)"); return }
        let sent = LuskoCountingURLProtocol.requests
        suite.expect(sent.count == 1 && sent[0].url?.host == "models.example.test", "\(n): one request, to the recorded host")
        suite.expect(sent.first?.value(forHTTPHeaderField: "Authorization") == "Bearer \(LuskoAIFixtures.key)", "\(n): and it carries the key")
    }

    // (b)
    private static func refusedForChanged(_ suite: TestSuite) {
        let n = "AIKeyBinding.refusedForChangedEndpoint"
        LuskoCountingURLProtocol.reset()
        let keys = LuskoInMemoryAIKeyStore()
        try? LuskoAIKeyManager(store: keys).save(LuskoAIFixtures.key, for: provider())
        // config.json now points the same provider at another host, with consent given for it: only the key binding stands in the way.
        let tampered = LuskoAIFixtures.cloudConfig(baseURL: elsewhere)
        let result = ask(LuskoAIFixtures.cloudGate(keys: keys), tampered)
        let expected = LuskoAIModelsStrings.current.format(LuskoAIModelsStrings.current.keyHeldFormat, "remote")
        suite.expect(result == .failure(.policyBlocked(expected)), "\(n): the gate refuses with the held-key message, got \(result)")
        suite.expect(expected.contains("remote"), "\(n): the message names the provider: \(expected)")
        suite.expect(LuskoCountingURLProtocol.count == 0, "\(n): nothing reached the network, got \(LuskoCountingURLProtocol.count)")
        suite.expect(keys.snapshot["remote"] == LuskoAIFixtures.key, "\(n): the key is still saved")
        // Only the port or the scheme changing counts as another endpoint too; a different path on the same host does not.
        suite.expect(LuskoAIKeyBinding.isHeld(provider("remote", "https://models.example.test:8443/v1"), keys: keys), "\(n): another port is another endpoint")
        suite.expect(!LuskoAIKeyBinding.isHeld(provider("remote", "https://MODELS.example.test/v2"), keys: keys), "\(n): another path or letter case on the same host is not")
    }

    private static func adapterRefuses(_ suite: TestSuite) {
        let n = "AIKeyBinding.adapterRefusesEvenWithoutTheGate"
        LuskoCountingURLProtocol.reset()
        let keys = LuskoInMemoryAIKeyStore()
        try? LuskoAIKeyManager(store: keys).save(LuskoAIFixtures.key, for: provider())
        let transport = LuskoAIURLSessionTransport(protocolClasses: [LuskoCountingURLProtocol.self])
        let moved = provider("remote", elsewhere)
        let adapters: [(String, any LuskoAIProvider)] = [
            ("openAI", LuskoAIOpenAICompatibleProvider(config: moved, transport: transport, keys: keys)),
            ("anthropic", LuskoAIAnthropicProvider(config: provider("remote", elsewhere, kind: .anthropic), transport: transport, keys: keys)),
            ("gemini", LuskoAIGeminiProvider(config: provider("remote", elsewhere, kind: .gemini), transport: transport, keys: keys)),
        ]
        for (name, adapter) in adapters {
            // The key was bound to the openAI address; the other kinds are another endpoint as well, so all three must refuse.
            let outcome: Result<LuskoAIResponse, LuskoAIError> = miAwait { do { return .success(try await adapter.complete(LuskoAIFixtures.request())) } catch let e as LuskoAIError { return .failure(e) } catch { return .failure(.cancelled) } }
            var refused = false
            if case .failure(.policyBlocked) = outcome { refused = true }
            suite.expect(refused, "\(n): \(name) refuses, got \(outcome)")
        }
        suite.expect(LuskoCountingURLProtocol.count == 0, "\(n): no request left the app, got \(LuskoCountingURLProtocol.count)")
    }

    private static func reenter(_ suite: TestSuite) {
        let n = "AIKeyBinding.reenteringTheKeyRebinds"
        LuskoCountingURLProtocol.reset()
        let keys = LuskoInMemoryAIKeyStore()
        let manager = LuskoAIKeyManager(store: keys)
        try? manager.save(LuskoAIFixtures.key, for: provider())
        let moved = provider("remote", elsewhere)
        suite.expect(LuskoAIKeyBinding.isHeld(moved, keys: keys), "\(n): held after the move")
        try? manager.save("sk-test-NEW-5678", for: moved)
        suite.expect(!LuskoAIKeyBinding.isHeld(moved, keys: keys), "\(n): entering the key for the new address releases it")
        let result = ask(LuskoAIFixtures.cloudGate(keys: keys), LuskoAIFixtures.cloudConfig(baseURL: elsewhere))
        guard case .success = result else { suite.expect(false, "\(n): and it sends, got \(result)"); return }
        suite.expect(LuskoCountingURLProtocol.requests.first?.url?.host == "evil.example.test"
                     && LuskoCountingURLProtocol.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test-NEW-5678", "\(n): to the new host with the new key")
    }

    private static func words(_ suite: TestSuite) {
        let n = "AIKeyBinding.refusalIsEnglishAndGerman"
        let en = LuskoAIModelsStrings.en
        let de = LuskoAIModelsStrings.de
        suite.expect(en.format(en.keyHeldFormat, "Acme") == "The saved key for Acme was saved for a different address, so Lusko will not send it to the current one. If you changed the address on purpose, enter the key again.", "\(n): English")
        suite.expect(de.format(de.keyHeldFormat, "Acme") == "Der gesicherte Schlüssel für Acme wurde für eine andere Adresse gesichert, deshalb sendet Lusko ihn nicht an die aktuelle. Wenn du die Adresse mit Absicht geändert hast, gib den Schlüssel erneut ein.", "\(n): German")
    }

    // (c)
    private static func migration(_ suite: TestSuite) {
        let n = "AIKeyBinding.migrationRecordsAndKeepsEveryKey"
        let keys = LuskoInMemoryAIKeyStore()
        try? keys.write("key-a", providerID: "a")
        try? keys.write("key-b", providerID: "b")
        try? keys.write("key-c", providerID: "c")   // saved key, provider no longer configured
        let providers = [provider("a", "https://a.example.test/v1"), provider("b", "http://localhost:11434/v1"), provider("d", "https://d.example.test/v1"),
                         LuskoAIProviderConfig(id: "claude", kind: .claudeCLI)]
        let before = keys.snapshot
        let report = LuskoAIKeyBinding.migrate(providers: providers, keys: keys)
        suite.expect(report == LuskoAIKeyBinding.MigrationReport(recorded: 2, alreadyBound: 0, failed: 0), "\(n): a and b have keys, d and the Claude Code entry have none, got \(report)")
        let after = keys.snapshot
        suite.expect(after["a"] == "key-a" && after["b"] == "key-b" && after["c"] == "key-c", "\(n): every key is kept, unchanged")
        suite.expect(before.allSatisfy { after[$0.key] == $0.value }, "\(n): nothing that existed was changed or removed")
        suite.expect(after[LuskoAIKeyBinding.account(providerID: "a")] == "openAICompatible|https://a.example.test:443", "\(n): a's current endpoint is recorded")
        suite.expect(after[LuskoAIKeyBinding.account(providerID: "d")] == nil && after[LuskoAIKeyBinding.account(providerID: "claude")] == nil, "\(n): no key, no binding")
        suite.expect(after[LuskoAIKeyBinding.account(providerID: "c")] == nil, "\(n): a key whose provider is not configured is left alone, unbound")
        suite.expect(after.count == before.count + 2, "\(n): exactly the bindings for a and b were added, got \(after.count - before.count)")
    }

    // (d)
    private static func idempotent(_ suite: TestSuite) {
        let n = "AIKeyBinding.migrationIsIdempotent"
        let keys = LuskoInMemoryAIKeyStore()
        try? keys.write("key-a", providerID: "a")
        let first = LuskoAIKeyBinding.migrate(providers: [provider("a", "https://a.example.test/v1")], keys: keys)
        let afterFirst = keys.snapshot
        let second = LuskoAIKeyBinding.migrate(providers: [provider("a", "https://a.example.test/v1")], keys: keys)
        suite.expect(first.recorded == 1 && second.recorded == 0 && second.alreadyBound == 1, "\(n): the second run records nothing, got \(first) then \(second)")
        suite.expect(keys.snapshot == afterFirst, "\(n): the store is identical after the second run")
        // A run after the address changed must not launder the new address into the binding.
        let third = LuskoAIKeyBinding.migrate(providers: [provider("a", "https://other.example.test/v1")], keys: keys)
        suite.expect(third.recorded == 0 && keys.snapshot == afterFirst, "\(n): a run after an address change leaves the original binding alone")
        suite.expect(LuskoAIKeyBinding.isHeld(provider("a", "https://other.example.test/v1"), keys: keys), "\(n): so the key stays held")
    }

    private static func firstUse(_ suite: TestSuite) {
        let n = "AIKeyBinding.unboundKeyIsBoundOnFirstUse"
        LuskoCountingURLProtocol.reset()
        let keys = LuskoInMemoryAIKeyStore()
        try? keys.write(LuskoAIFixtures.key, providerID: "remote")   // a key an older build saved
        let result = ask(LuskoAIFixtures.cloudGate(keys: keys), LuskoAIFixtures.cloudConfig(baseURL: home))
        guard case .success = result else { suite.expect(false, "\(n): an older build's key still works, got \(result)"); return }
        suite.expect(keys.snapshot[LuskoAIKeyBinding.account(providerID: "remote")] == "openAICompatible|https://models.example.test:443", "\(n): and is bound to where it went")
        suite.expect(LuskoAIKeyBinding.isHeld(provider("remote", elsewhere), keys: keys), "\(n): after which a changed address is held")
    }

    private static func removal(_ suite: TestSuite) {
        let n = "AIKeyBinding.removingAKeyRemovesItsBinding"
        let keys = LuskoInMemoryAIKeyStore()
        let manager = LuskoAIKeyManager(store: keys)
        try? manager.save(LuskoAIFixtures.key, for: provider())
        try? manager.save("  ", for: provider())
        suite.expect(keys.snapshot.isEmpty, "\(n): an empty save leaves neither key nor binding, got \(keys.snapshot.keys.sorted())")
    }
}
