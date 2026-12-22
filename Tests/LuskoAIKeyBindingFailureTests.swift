// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The key binding when the Keychain fails (docs/lusko/PLAN-CENTRAL-AI-MODELS.md, Track A item d). Runs inside `--test-suite=lusko-ai-client`.
// An unreadable or empty binding is never "no binding", and no failed save may leave the old key sendable to a new address.

import Foundation

enum LuskoAIKeyBindingFailureTests {
    private static let home = "https://models.example.test/v1"
    private static let elsewhere = "https://evil.example.test/v1"
    private static let bindingAccount = LuskoAIKeyBinding.account(providerID: "remote")

    static func run(_ suite: TestSuite) {
        suite.run("AIKeyBindingFailure.unreadableBindingIsNotUnbound") { unreadableBinding(suite) }
        suite.run("AIKeyBindingFailure.emptyBindingIsNotUnbound") { emptyBinding(suite) }
        suite.run("AIKeyBindingFailure.migrationNeverRebindsAnUnreadableBinding") { migrationUnreadable(suite) }
        suite.run("AIKeyBindingFailure.saveNeverLeavesTheOldKeyBoundToTheNewAddress") { savePartialFailures(suite) }
        suite.run("AIKeyBindingFailure.failedSaveToTheSameAddressKeepsTheOldKey") { saveSameAddressFails(suite) }
        suite.run("AIKeyBindingFailure.words") { words(suite) }
    }

    private static func provider(_ address: String = home) -> LuskoAIProviderConfig {
        LuskoAIProviderConfig(id: "remote", kind: .openAICompatible, baseURL: address, models: ["text": "m-text", "vision": "m-vision"])
    }

    private static func ask(_ gate: LuskoAIGate, _ config: LuskoAIConfig) -> Result<LuskoAIResponse, LuskoAIError> {
        switch gate.provider(config: config, capability: .text) {
        case .failure(let error): return .failure(error)
        case .success(let built):
            return miAwait { do { return .success(try await built.complete(LuskoAIFixtures.request())) } catch let e as LuskoAIError { return .failure(e) } catch { return .failure(.cancelled) } }
        }
    }

    /// True when asking for the key for `config` hands back `key`.
    private static func sends(_ key: String, to config: LuskoAIProviderConfig, _ keys: LuskoAIKeyStoring) -> Bool {
        ((try? LuskoAIKeyBinding.sendableKey(for: config, keys: keys)) ?? nil) == key
    }

    private static func unreadableBinding(_ suite: TestSuite) {
        let n = "AIKeyBindingFailure.unreadableBindingIsNotUnbound"
        LuskoCountingURLProtocol.reset()
        let store = LuskoScriptedFailureKeyStore()
        try? LuskoAIKeyManager(store: store).save(LuskoAIFixtures.key, for: provider())
        store.failReads = [bindingAccount]
        store.log = []
        // The same address and a changed one: both are refused, because the record cannot be read at all.
        for address in [home, elsewhere] {
            let result = ask(LuskoAIGate(keys: store, makeTransport: { LuskoAIURLSessionTransport(protocolClasses: [LuskoCountingURLProtocol.self]) }), LuskoAIFixtures.cloudConfig(baseURL: address))
            let expected = LuskoAIKeyBinding.unverifiableMessage(provider: "remote")
            suite.expect(result == .failure(.policyBlocked(expected)), "\(n): \(address) is refused with the could-not-check message, got \(result)")
            suite.expect(!sends(LuskoAIFixtures.key, to: provider(address), store), "\(n): the adapters refuse \(address) too")
        }
        suite.expect(LuskoCountingURLProtocol.count == 0, "\(n): nothing was sent")
        suite.expect(store.log.isEmpty, "\(n): no binding (or anything) was written, got \(store.log)")
        suite.expect(!LuskoAIKeyBinding.isHeld(provider(), keys: store) && LuskoAIKeyBinding.isUnverifiable(provider(), keys: store), "\(n): it is unverifiable, not 'changed'")
        suite.expect(!LuskoAIKeyBinding.unverifiableMessage(provider: "remote").contains("different address"), "\(n): the message does not claim the address changed")
    }

    private static func emptyBinding(_ suite: TestSuite) {
        let n = "AIKeyBindingFailure.emptyBindingIsNotUnbound"
        let store = LuskoScriptedFailureKeyStore()
        try? store.write(LuskoAIFixtures.key, providerID: "remote")
        try? store.write("", providerID: bindingAccount)
        store.log = []
        suite.expect(!sends(LuskoAIFixtures.key, to: provider(), store) && !sends(LuskoAIFixtures.key, to: provider(elsewhere), store), "\(n): an empty record holds the key")
        suite.expect(LuskoAIKeyBinding.refusal(for: provider(), keys: store) == .policyBlocked(LuskoAIKeyBinding.unverifiableMessage(provider: "remote")), "\(n): the gate agrees")
        suite.expect(store.log.isEmpty && store.inner.snapshot[bindingAccount] == "", "\(n): the empty record was not rewritten")
    }

    private static func migrationUnreadable(_ suite: TestSuite) {
        let n = "AIKeyBindingFailure.migrationNeverRebindsAnUnreadableBinding"
        let store = LuskoScriptedFailureKeyStore()
        try? LuskoAIKeyManager(store: store).save("key-a", for: provider())
        store.failReads = [bindingAccount]
        store.log = []
        let report = LuskoAIKeyBinding.migrate(providers: [provider(elsewhere)], keys: store)
        suite.expect(report == LuskoAIKeyBinding.MigrationReport(recorded: 0, alreadyBound: 0, failed: 1), "\(n): reported as failed, got \(report)")
        suite.expect(store.log.isEmpty, "\(n): nothing written, got \(store.log)")
        try? store.write("", providerID: bindingAccount)
        store.failReads = []
        store.log = []
        let again = LuskoAIKeyBinding.migrate(providers: [provider(elsewhere)], keys: store)
        suite.expect(again.recorded == 0 && again.failed == 1 && store.log.isEmpty, "\(n): an empty record is not rewritten either, got \(again)")
    }

    /// The old key is saved for `home`; the person then saves a new key for `elsewhere` while one operation fails. Whatever failed, the old key
    /// must not be sendable to `elsewhere`.
    private static func savePartialFailures(_ suite: TestSuite) {
        let n = "AIKeyBindingFailure.saveNeverLeavesTheOldKeyBoundToTheNewAddress"
        let old = "key-OLD"
        let moved = provider(elsewhere)
        let failures: [(String, (LuskoScriptedFailureKeyStore) -> Void)] = [
            ("key write fails", { $0.failWrites = ["remote"] }),
            ("binding write fails", { $0.failWrites = [bindingAccount] }),
            ("old key delete fails", { $0.failDeletes = ["remote"] }),
            ("binding unreadable and key write fails", { $0.failReads = [bindingAccount]; $0.failWrites = ["remote"] }),
            ("binding unreadable and binding write fails", { $0.failReads = [bindingAccount]; $0.failWrites = [bindingAccount] }),
        ]
        for (name, fail) in failures {
            let store = LuskoScriptedFailureKeyStore()
            try? LuskoAIKeyManager(store: store).save(old, for: provider())
            fail(store)
            var threw = false
            do { try LuskoAIKeyManager(store: store).save("key-NEW", for: moved) } catch { threw = true }
            store.failReads = []; store.failWrites = []; store.failDeletes = []
            suite.expect(threw, "\(n) [\(name)]: the failure is reported")
            suite.expect(!sends(old, to: moved, store), "\(n) [\(name)]: the old key is not sendable to the new address")
            suite.expect(!sends("key-NEW", to: moved, store) || store.inner.snapshot[bindingAccount] == moved.endpointKey, "\(n) [\(name)]: the new key is never sendable under a binding that is not its own")
        }
        // A save that fully works still ends bound to the new address.
        let ok = LuskoScriptedFailureKeyStore()
        try? LuskoAIKeyManager(store: ok).save(old, for: provider())
        try? LuskoAIKeyManager(store: ok).save("key-NEW", for: moved)
        suite.expect(sends("key-NEW", to: moved, ok) && !sends("key-NEW", to: provider(), ok), "\(n): a good save binds the new key to the new address only")
    }

    private static func saveSameAddressFails(_ suite: TestSuite) {
        let n = "AIKeyBindingFailure.failedSaveToTheSameAddressKeepsTheOldKey"
        let store = LuskoScriptedFailureKeyStore()
        try? LuskoAIKeyManager(store: store).save("key-OLD", for: provider())
        store.failWrites = ["remote"]
        var threw = false
        do { try LuskoAIKeyManager(store: store).save("key-NEW", for: provider()) } catch { threw = true }
        store.failWrites = []
        suite.expect(threw && sends("key-OLD", to: provider(), store), "\(n): the old key still works at its address")
        // An old key with no binding (an older build's) and a failed key write: still the old key, still unbound.
        let legacy = LuskoScriptedFailureKeyStore()
        try? legacy.write("key-OLD", providerID: "remote")
        legacy.failWrites = ["remote"]
        legacy.log = []
        threw = false
        do { try LuskoAIKeyManager(store: legacy).save("key-NEW", for: provider()) } catch { threw = true }
        suite.expect(threw && legacy.inner.snapshot["remote"] == "key-OLD" && legacy.inner.snapshot[bindingAccount] == nil && legacy.log.isEmpty, "\(n): an unbound old key is untouched when the new one cannot be written")
    }

    private static func words(_ suite: TestSuite) {
        let n = "AIKeyBindingFailure.words"
        let en = LuskoAIModelsStrings.en
        let de = LuskoAIModelsStrings.de
        suite.expect(en.format(en.keyUnverifiedFormat, "Acme") == "Lusko could not check which address the saved key for Acme belongs to, so it did not send it. Try again. If this keeps happening, enter the key again.", "\(n): English")
        suite.expect(de.format(de.keyUnverifiedFormat, "Acme") == "Lusko konnte nicht prüfen, zu welcher Adresse der gesicherte Schlüssel für Acme gehört, und hat ihn deshalb nicht gesendet. Versuche es noch einmal. Wenn das so bleibt, gib den Schlüssel erneut ein.", "\(n): German")
        suite.expect(en.format(en.keyNoModelFormat, "Acme") == "The key was not saved: Acme is no longer in your model list." && de.format(de.keyNoModelFormat, "Acme").contains("Acme"), "\(n): the not-saved note")
    }
}

/// An in-memory key store that fails the reads, writes and deletes of chosen accounts, and logs every write and delete that went through.
final class LuskoScriptedFailureKeyStore: LuskoAIKeyStoring, @unchecked Sendable {
    let inner = LuskoInMemoryAIKeyStore()
    var failReads: Set<String> = []
    var failWrites: Set<String> = []
    var failDeletes: Set<String> = []
    var log: [String] = []

    func read(providerID: String) throws -> String? {
        if failReads.contains(providerID) { throw LuskoKeychainError(status: -25308) }
        return try inner.read(providerID: providerID)
    }
    func write(_ key: String, providerID: String) throws {
        if failWrites.contains(providerID) { throw LuskoKeychainError(status: -25308) }
        log.append("write \(providerID)")
        try inner.write(key, providerID: providerID)
    }
    func delete(providerID: String) throws {
        if failDeletes.contains(providerID) { throw LuskoKeychainError(status: -25308) }
        log.append("delete \(providerID)")
        try inner.delete(providerID: providerID)
    }
}
