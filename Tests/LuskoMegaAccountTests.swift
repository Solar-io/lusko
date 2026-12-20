// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H M1 (docs/lusko/WPH-MEGA-MOUNT.md §3.1, §5.1 M1): the shared MEGA account owner and its
// consumer registry. Everything runs against `LuskoFakeMegaClient` and an in-memory store; the SDK
// is never linked into the test binary. Every expectation is a hardcoded value.

import Foundation

enum LuskoMegaAccountTests {
    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [String] = []
        func append(_ item: String) { lock.lock(); items.append(item); lock.unlock() }
        var value: [String] { lock.lock(); defer { lock.unlock() }; return items }
    }

    static func run(_ suite: TestSuite) {
        suite.run("MegaAccountTests.testOneClientOneSignInServesEveryConsumer") { testOneClient(suite) }
        suite.run("MegaAccountTests.testSignOutUnmountsTheMountBeforeLoggingOut") { testUnmountFirst(suite) }
        suite.run("MegaAccountTests.testRefusedUnmountKeepsTheSession") { testRefusedUnmount(suite) }
        suite.run("MegaAccountTests.testSecondAccountIsRefusedWhileAMountHoldsTheFirst") { testOtherAccountRefused(suite) }
        suite.run("MegaAccountTests.testSecondAccountReplacesTheFirstWhenNoMountHoldsIt") { testOtherAccountReplaces(suite) }
        suite.run("MegaAccountTests.testUninstallKeepsASignInOnlyWhileAMountUsesIt") { testUninstallGuard(suite) }
        suite.run("MegaAccountTests.testWarmUpResumesOnlyAStoredSession") { testWarmUp(suite) }
        suite.run("MegaAccountTests.testRegistryReplacesReleasesAndSortsMountsFirst") { testRegistry(suite) }
    }

    // MARK: Helpers

    private static func blocking<T: Sendable>(_ body: @escaping @Sendable () async -> T) -> T {
        let result = Log2<T?>(nil)
        let done = DispatchSemaphore(value: 0)
        Task {
            result.value = await body()
            done.signal()
        }
        done.wait()
        return result.value!
    }

    private final class Log2<T>: @unchecked Sendable {
        var value: T
        init(_ value: T) { self.value = value }
    }

    /// A signed-in fake account plus an owner built on it. `builds` counts how often the factory ran.
    private static func signedIn(_ builds: Log2<Int>? = nil) -> (LuskoMegaAccount, LuskoFakeMegaClient, LuskoInMemorySessionStore) {
        let fake = LuskoFakeMegaClient()
        fake.pin = nil
        let store = LuskoInMemorySessionStore()
        let owner = LuskoMegaAccount(store: store, basePath: nil, makeClient: {
            builds?.value += 1
            return fake
        })
        let step = blocking { await owner.signIn(email: "tester@example.com", password: fake.password, code: nil) }
        precondition(step == .step(.signedIn(email: "tester@example.com")), "fixture sign-in failed: \(step)")
        return (owner, fake, store)
    }

    // MARK: Tests

    private static func testOneClient(_ suite: TestSuite) {
        let name = "MegaAccountTests.testOneClientOneSignInServesEveryConsumer"
        let builds = Log2<Int>(0)
        let fake = LuskoFakeMegaClient()
        fake.pin = nil
        let store = LuskoInMemorySessionStore()
        let owner = LuskoMegaAccount(store: store, basePath: nil, makeClient: {
            builds.value += 1
            return fake
        })
        owner.claim(LuskoMegaClaim(consumer: .capturePlus, account: "tester@example.com", unmount: nil))
        owner.claim(LuskoMegaClaim(consumer: .cloudMount(id: "m1"), account: "tester@example.com", unmount: { true }))
        let step = blocking { await owner.signIn(email: "Tester@Example.com", password: fake.password, code: nil) }
        suite.expect(step == .step(.signedIn(email: "tester@example.com")), "\(name): the sign-in succeeds: got \(step)")
        let second = blocking { await owner.ensureSignedIn(account: "tester@example.com") }
        var resumed = false
        if case .success = second { resumed = true }
        suite.expect(resumed, "\(name): the second consumer finds the same session: got \(second)")
        suite.expect(fake.loginCalls.count == 1, "\(name): one login serves both consumers: got \(fake.loginCalls.count)")
        suite.expect(fake.resumeTokens.isEmpty, "\(name): nothing resumes a session that is already live: got \(fake.resumeTokens)")
        suite.expect(builds.value == 1, "\(name): the factory ran once for the process: got \(builds.value)")
        suite.expect(owner.liveClient() === owner.liveClient(), "\(name): every caller gets the same client")
        suite.expect(store.snapshot.keys.sorted() == ["tester@example.com"], "\(name): one stored session: got \(store.snapshot.keys.sorted())")
    }

    private static func testUnmountFirst(_ suite: TestSuite) {
        let name = "MegaAccountTests.testSignOutUnmountsTheMountBeforeLoggingOut"
        let (owner, fake, store) = signedIn()
        let order = Log()
        let logoutsSeenByUnmount = Log2<Int>(-1)
        owner.claim(LuskoMegaClaim(consumer: .cloudMount(id: "m1"), account: "tester@example.com", unmount: {
            logoutsSeenByUnmount.value = fake.logoutCalls
            order.append("unmount")
            return true
        }))
        owner.claim(LuskoMegaClaim(consumer: .capturePlus, account: "tester@example.com", unmount: nil))
        let outcome = blocking { await owner.signOut(account: "tester@example.com") }
        suite.expect(outcome == .signedOut, "\(name): the sign-out completes: got \(outcome)")
        suite.expect(logoutsSeenByUnmount.value == 0, "\(name): the unmount ran before the SDK logout: saw \(logoutsSeenByUnmount.value)")
        suite.expect(fake.logoutCalls == 1, "\(name): the account is logged out once: got \(fake.logoutCalls)")
        suite.expect(order.value == ["unmount"], "\(name): the mount was asked to unmount once: got \(order.value)")
        suite.expect(!owner.isHeldByMount(account: "tester@example.com"), "\(name): the mount claim is released after unmounting")
        suite.expect(store.snapshot.isEmpty, "\(name): the stored session is gone: got \(store.snapshot)")
    }

    private static func testRefusedUnmount(_ suite: TestSuite) {
        let name = "MegaAccountTests.testRefusedUnmountKeepsTheSession"
        let (owner, fake, store) = signedIn()
        owner.claim(LuskoMegaClaim(consumer: .cloudMount(id: "busy"), account: "tester@example.com", unmount: { false }))
        let outcome = blocking { await owner.signOut(account: "tester@example.com") }
        suite.expect(outcome == .refused(.cloudMount(id: "busy")), "\(name): the refusal names the mount: got \(outcome)")
        suite.expect(fake.logoutCalls == 0, "\(name): the SDK is not logged out: got \(fake.logoutCalls)")
        suite.expect(store.snapshot.count == 1, "\(name): the stored session is kept: got \(store.snapshot.count)")
        suite.expect(owner.isHeldByMount(account: "tester@example.com"), "\(name): the mount claim stands")
    }

    private static func testOtherAccountRefused(_ suite: TestSuite) {
        let name = "MegaAccountTests.testSecondAccountIsRefusedWhileAMountHoldsTheFirst"
        let (owner, fake, store) = signedIn()
        owner.claim(LuskoMegaClaim(consumer: .cloudMount(id: "m1"), account: "tester@example.com", unmount: { true }))
        fake.email = "other@example.com"
        fake.password = "other-password"
        let outcome = blocking { await owner.signIn(email: "other@example.com", password: "other-password", code: nil) }
        suite.expect(outcome == .otherAccount(current: "tester@example.com"), "\(name): the switch is refused: got \(outcome)")
        suite.expect(fake.loginCalls.count == 1, "\(name): no login is attempted: got \(fake.loginCalls.count)")
        suite.expect(store.snapshot.keys.sorted() == ["tester@example.com"], "\(name): the first session survives: got \(store.snapshot.keys.sorted())")
    }

    private static func testOtherAccountReplaces(_ suite: TestSuite) {
        let name = "MegaAccountTests.testSecondAccountReplacesTheFirstWhenNoMountHoldsIt"
        let (owner, fake, store) = signedIn()
        owner.claim(LuskoMegaClaim(consumer: .capturePlus, account: "tester@example.com", unmount: nil))
        fake.email = "other@example.com"
        fake.password = "other-password"
        let outcome = blocking { await owner.signIn(email: "other@example.com", password: "other-password", code: nil) }
        suite.expect(outcome == .step(.signedIn(email: "other@example.com")), "\(name): the second account signs in: got \(outcome)")
        suite.expect(store.snapshot.keys.sorted() == ["other@example.com"], "\(name): only the second session is stored: got \(store.snapshot.keys.sorted())")
        suite.expect(fake.loginCalls.count == 2, "\(name): the second login ran: got \(fake.loginCalls.count)")
    }

    private static func testUninstallGuard(_ suite: TestSuite) {
        let name = "MegaAccountTests.testUninstallKeepsASignInOnlyWhileAMountUsesIt"
        let (owner, _, _) = signedIn()
        suite.expect(owner.canRemoveSessionAfterUninstall(account: "tester@example.com"), "\(name): with nothing claiming it, the sign-in may be removed")
        owner.claim(LuskoMegaClaim(consumer: .capturePlus, account: "tester@example.com", unmount: nil))
        suite.expect(owner.canRemoveSessionAfterUninstall(account: "tester@example.com"), "\(name): a Capture+ claim never blocks removal")
        owner.claim(LuskoMegaClaim(consumer: .cloudMount(id: "m1"), account: "tester@example.com", unmount: { true }))
        suite.expect(!owner.canRemoveSessionAfterUninstall(account: "tester@example.com"), "\(name): a mount keeps the sign-in")
        owner.release(.cloudMount(id: "m1"), account: "tester@example.com")
        suite.expect(owner.canRemoveSessionAfterUninstall(account: "tester@example.com"), "\(name): released, it may be removed again")
    }

    private static func testWarmUp(_ suite: TestSuite) {
        let name = "MegaAccountTests.testWarmUpResumesOnlyAStoredSession"
        let fake = LuskoFakeMegaClient()
        let store = LuskoInMemorySessionStore()
        let owner = LuskoMegaAccount(store: store, basePath: nil, makeClient: { fake })
        let none = blocking { await owner.warmUp(account: "tester@example.com") }
        suite.expect(none == false, "\(name): nothing is stored, so nothing is resumed: got \(none)")
        suite.expect(fake.resumeTokens.isEmpty, "\(name): no resume call was made: got \(fake.resumeTokens)")
        suite.expect(owner.clientBuilds == 0, "\(name): with nothing stored, warm-up does not start the SDK: built \(owner.clientBuilds)")
        try? store.write(fake.sessionToken, account: "tester@example.com")
        let resumed = blocking { await owner.warmUp(account: "tester@example.com") }
        suite.expect(resumed == true, "\(name): a stored session resumes: got \(resumed)")
        suite.expect(fake.resumeTokens == [fake.sessionToken], "\(name): exactly the stored token was resumed: got \(fake.resumeTokens)")
    }

    private static func testRegistry(_ suite: TestSuite) {
        let name = "MegaAccountTests.testRegistryReplacesReleasesAndSortsMountsFirst"
        let owner = LuskoMegaAccount(store: LuskoInMemorySessionStore(), basePath: nil, makeClient: { LuskoFakeMegaClient() })
        owner.replaceClaims(of: .capturePlus, accounts: ["A@Example.com", "b@example.com"])
        suite.expect(owner.claims(on: "a@example.com").count == 1, "\(name): a claim is keyed by the normalised account")
        suite.expect(owner.consumers == [.capturePlus], "\(name): the consumer is listed: got \(owner.consumers)")
        owner.claim(LuskoMegaClaim(consumer: .cloudMount(id: "m1"), account: "a@example.com", unmount: { true }))
        let order = owner.claims(on: "a@example.com").map(\.consumer)
        suite.expect(order == [.cloudMount(id: "m1"), .capturePlus], "\(name): the mount sorts before Capture+: got \(order)")
        owner.replaceClaims(of: .capturePlus, accounts: ["b@example.com"])
        suite.expect(owner.claims(on: "a@example.com").map(\.consumer) == [.cloudMount(id: "m1")],
                     "\(name): replacing Capture+ leaves the mount's claim alone")
        suite.expect(owner.claims(on: "b@example.com").count == 1, "\(name): the new Capture+ account is claimed")
        owner.release(.cloudMount(id: "m1"), account: "A@EXAMPLE.COM")
        suite.expect(owner.claims(on: "a@example.com").isEmpty, "\(name): release matches the normalised account")
    }
}
