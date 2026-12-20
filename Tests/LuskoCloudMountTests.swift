// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H1: the pure core of Cloud Mount (docs/lusko/WPH-CLOUD-MOUNT.md §8,
// §11 H1). Run with `./build.sh --test-suite=lusko-cloud-mount`.
//
// Every expectation is a hardcoded value, never derived from the constant it pins.
// Each test names the §8 mechanism it guards. The mutation that turns it red is
// recorded in docs/lusko/WPH-CLOUD-MOUNT.md (as-built, §13).

import Foundation
import Security

enum LuskoCloudMountTests {
    static func run(_ suite: TestSuite) {
        suite.run("RegistrationTests.testRegisteredAndShipsUninstalled") { testRegistered(suite) }
        suite.run("RegistrationTests.testReleaseAndDeveloperPathSetsAreDisjoint") { testPathsDisjoint(suite) }
        suite.run("RegistrationTests.testReleasePathsAreExact") { testReleasePaths(suite) }
        suite.run("RegistrationTests.testDeveloperPathsAreExact") { testDeveloperPaths(suite) }
        suite.run("RegistrationTests.testSocketLengthRefused") { testSocketLength(suite) }
        suite.run("RegistrationTests.testMountRootAcceptsOnlyTildeOrAbsolute") { testMountRootRules(suite) }

        suite.run("ConfigTests.testRoundTripKeepsUnknownKeysAndRawEntries") { testConfigRoundTrip(suite) }
        suite.run("ConfigTests.testBadEntryIsAProblemNotACrash") { testBadEntry(suite) }
        suite.run("ConfigTests.testNewerVersionIsWrittenBackUntouched") { testNewerVersion(suite) }
        suite.run("ConfigTests.testThirtyThirdAccountIsRefused") { testAccountCap(suite) }
        suite.run("ConfigTests.testDuplicateIDIsKeptRawAndReported") { testDuplicateID(suite) }
        suite.run("ConfigTests.testMountNameCollisionIsResolvedOnLoad") { testMountNameCollisionOnLoad(suite) }
        suite.run("ConfigTests.testEncodedAccountHasNoSecretShapedKey") { testNoSecretKey(suite) }
        suite.run("ConfigTests.testAddAndRemoveAccount") { testAddRemove(suite) }

        suite.run("KeychainTests.testCreateOnlyOnItemNotFound") { testCreateOnlyOnNotFound(suite) }
        suite.run("KeychainTests.testFailedReadRefusesAndWritesNothing") { testFailedReadRefuses(suite) }
        suite.run("KeychainTests.testExistingPassphraseIsUsedNotReplaced") { testExistingUsed(suite) }
        suite.run("KeychainTests.testFailedAddRefuses") { testFailedAdd(suite) }
        suite.run("KeychainTests.testPassphraseIsThirtyTwoBytesBase64URL") { testPassphraseFormat(suite) }
        suite.run("KeychainTests.testNotFoundConstantMatchesSecurity") { testNotFoundConstant(suite) }
        suite.run("KeychainTests.testItemIsLocalAndNamedPerVariant") { testItemAttributes(suite) }

        suite.run("RedactionTests.testCloudSecretNamesAreRedacted") { testCloudSecretsRedacted(suite) }
        suite.run("RedactionTests.testRefreshTokenIsNamedExplicitly") { testRefreshToken(suite) }
        suite.run("RedactionTests.testJSONSecretsAreRedacted") { testJSONSecrets(suite) }
        suite.run("RedactionTests.testURLQueryStringsAreRemoved") { testURLQuery(suite) }

        suite.run("MountNameTests.testSanitiseRemovesSeparatorsAndDots") { testSanitise(suite) }
        suite.run("MountNameTests.testCollisionsAreCaseInsensitiveAndNumbered") { testCollisions(suite) }
        suite.run("MountNameTests.testLongNamesAreCapped") { testLongNames(suite) }

        suite.run("ProviderTests.testOAuthHostAllowListIsExact") { testHostAllowList(suite) }
        suite.run("ProviderTests.testOAuthURLMustBeHTTPSWithoutUserInfo") { testHTTPSOnly(suite) }
        suite.run("ProviderTests.testFormProvidersHaveNoOAuthURL") { testFormHasNoOAuth(suite) }

        suite.run("ClientIDTests.testUserSuppliedWinsOverBuildFileAndBuiltIn") { testClientOrder(suite) }
        suite.run("ClientIDTests.testBuildFileIsUsedWhenNoUserClient") { testBuildFileUsed(suite) }
        suite.run("ClientIDTests.testRcloneBuiltInWhenNothingElse") { testBuiltInFallback(suite) }
        suite.run("ClientIDTests.testBuildFileParsesKnownProvidersAndIgnoresUnknown") { testBuildParse(suite) }
        suite.run("ClientIDTests.testMalformedBuildFileRefusesWholeFile") { testBuildMalformed(suite) }

        suite.run("MountPlanTests.testMountArgvHasSoftLocallocksAndPortsAndNoNobrowse") { testMountArgv(suite) }
        suite.run("MountPlanTests.testReadOnlyAddsRdonly") { testReadOnlyArgv(suite) }
        suite.run("MountPlanTests.testUnmountUsesUmountNeverDiskutil") { testUnmountArgv(suite) }
        suite.run("MountPlanTests.testServeStartParams") { testServeParams(suite) }
        suite.run("MountPlanTests.testStaleRecoveryTable") { testStaleTable(suite) }
        suite.run("MountPlanTests.testServerStopRefusedWhileMounted") { testStopOrder(suite) }

        suite.run("SupervisorTests.testBackoffSequence") { testBackoff(suite) }
        suite.run("SupervisorTests.testFiveCrashesInFiveMinutesPark") { testPark(suite) }
        suite.run("SupervisorTests.testCrashesOutsideWindowDoNotCount") { testWindow(suite) }
        suite.run("SupervisorTests.testOrphanWithOurSocketAndExecutableIsAdopted") { testOrphanAdopt(suite) }
        suite.run("SupervisorTests.testForeignOrphansAreIgnored") { testOrphanIgnore(suite) }

        suite.run("RcTests.testLoginReasonsClassify") { testLoginReasons(suite) }
        suite.run("RcTests.testOnlyTheErrorFieldIsClassified") { testErrorFieldOnly(suite) }
        suite.run("RcTests.testStatusAndTextMapToRcCodes") { testRcCodes(suite) }

        suite.run("StatusTests.testChipPrecedence") { testChips(suite) }
        suite.run("QuitGateTests.testQueuedAndInProgressBothBlockQuit") { testQuitGate(suite) }
        suite.run("QuitGateTests.testQuitMessageCountsFiles") { testQuitMessage(suite) }

        LuskoCloudSupervisorTests.run(suite)   // WP-H H2

        LuskoCloudSetupTests.run(suite)  // WP-H H4: Tests/LuskoCloudSetupTests.swift
        LuskoCloudH7Tests.run(suite)     // WP-H H7: Tests/LuskoCloudH7Tests.swift
        LuskoCloudMountDriverTests.run(suite)  // WP-H H3: Tests/LuskoCloudMountDriverTests.swift
        LuskoCloudSurfaceTests.run(suite)  // WP-H H5: Tests/LuskoCloudSurfaceTests.swift
        LuskoMegaMountTests.run(suite)   // WP-H/MEGA M3 and M4: Tests/LuskoMegaMountTests.swift
        LuskoMegaListingGuardTests.run(suite)   // WP-H/MEGA M3: Tests/LuskoMegaListingGuardTests.swift
    }

    // MARK: Fixtures

    private static let home = "/Users/tester"

    private static func json(_ text: String) -> LuskoJSONValue? {
        try? JSONDecoder().decode(LuskoJSONValue.self, from: Data(text.utf8))
    }

    private static func section(_ text: String) -> LuskoCloudMountConfig {
        LuskoCloudMountConfig(json: json(text))
    }

    /// In-memory keychain. Records every add so the create rule is observable.
    private final class FakeKeychain: LuskoCloudKeychainStoring {
        var readResult: LuskoCloudKeychainRead
        var addStatus: Int32 = 0
        private(set) var addCount = 0

        init(read: LuskoCloudKeychainRead) { readResult = read }

        func read() -> LuskoCloudKeychainRead { readResult }
        func add(_ passphrase: Data) -> Int32 {
            addCount += 1
            return addStatus
        }
    }

    // MARK: Registration and paths (AC1)

    private static func testRegistered(_ suite: TestSuite) {
        let name = "RegistrationTests.testRegisteredAndShipsUninstalled"
        suite.expect(LuskoRegistry.claimedIDs.contains("cloudMount"),
                     "\(name): the registry claims cloudMount")
        guard let feature = AppFeature(rawValue: "cloudMount") else {
            suite.expect(false, "\(name): AppFeature has a cloudMount case")
            return
        }
        suite.expect(feature.availabilityKey == "featureAvailable.cloudMount",
                     "\(name): install flag spelled upstream's way: got \(feature.availabilityKey)")
        suite.expect(feature.group == .tools, "\(name): hub section is Tools")
        suite.expect((AppFeature.availabilityDefaults[feature.availabilityKey] as? Bool) == false,
                     "\(name): ships uninstalled")
        let descriptor = LuskoCloudMountFeature.descriptor
        suite.expect(descriptor.id == "cloudMount" && descriptor.availableByDefault == false,
                     "\(name): descriptor id and uninstalled default")
        suite.expect(descriptor.settingsPageID == "cloudMount" && descriptor.panelSectionID == "cloudMount",
                     "\(name): claims its Settings page and panel section (H5)")
        suite.expect(descriptor.enabledKeys.isEmpty && descriptor.permissions.isEmpty,
                     "\(name): no enable key and no permission of its own")
    }

    private static func testPathsDisjoint(_ suite: TestSuite) {
        let name = "RegistrationTests.testReleaseAndDeveloperPathSetsAreDisjoint"
        guard let release = LuskoCloudPaths.make(variant: .release, home: home),
              let developer = LuskoCloudPaths.make(variant: .developer, home: home) else {
            suite.expect(false, "\(name): both variants produce paths")
            return
        }
        let shared = Set(release.ownedNames).intersection(Set(developer.ownedNames))
        suite.expect(shared.isEmpty, "\(name): release and developer share nothing: shared \(shared.sorted())")
        suite.expect(release.keychainService != developer.keychainService,
                     "\(name): Keychain services differ")
        suite.expect(release.defaultMountRoot != developer.defaultMountRoot,
                     "\(name): mount roots differ")
        suite.expect(release.socket != developer.socket, "\(name): rc sockets differ")
    }

    private static func testReleasePaths(_ suite: TestSuite) {
        let name = "RegistrationTests.testReleasePathsAreExact"
        guard let paths = LuskoCloudPaths.make(variant: .release, home: home) else {
            suite.expect(false, "\(name): release paths exist")
            return
        }
        suite.expect(paths.supportDirectory == "/Users/tester/Library/Application Support/cloud.noet.lusko/cloud",
                     "\(name): support directory: got \(paths.supportDirectory)")
        suite.expect(paths.configFile == "/Users/tester/Library/Application Support/cloud.noet.lusko/cloud/rclone.conf",
                     "\(name): config file: got \(paths.configFile)")
        suite.expect(paths.keychainService == "cloud.noet.lusko.cloud", "\(name): Keychain service: got \(paths.keychainService)")
        suite.expect(paths.defaultMountRoot == "/Users/tester/Cloud", "\(name): mount root: got \(paths.defaultMountRoot)")
        suite.expect(paths.vfsCacheDirectory(accountID: "dropbox-personal")
                        == "/Users/tester/Library/Application Support/cloud.noet.lusko/cloud/vfs/dropbox-personal",
                     "\(name): per-account VFS cache")
    }

    private static func testDeveloperPaths(_ suite: TestSuite) {
        let name = "RegistrationTests.testDeveloperPathsAreExact"
        guard let paths = LuskoCloudPaths.make(variant: .developer, home: home) else {
            suite.expect(false, "\(name): developer paths exist")
            return
        }
        suite.expect(paths.supportDirectory == "/Users/tester/Library/Application Support/cloud.noet.lusko.dev/cloud",
                     "\(name): support directory: got \(paths.supportDirectory)")
        suite.expect(paths.keychainService == "cloud.noet.lusko.dev.cloud", "\(name): Keychain service: got \(paths.keychainService)")
        suite.expect(paths.defaultMountRoot == "/Users/tester/Cloud (Developer)", "\(name): mount root: got \(paths.defaultMountRoot)")
    }

    private static func testSocketLength(_ suite: TestSuite) {
        let name = "RegistrationTests.testSocketLengthRefused"
        let short = LuskoCloudPaths.make(variant: .release, home: home)
        suite.expect(short?.socket == "/Users/tester/Library/Application Support/cloud.noet.lusko/cloud/rc.sock",
                     "\(name): a short home gives the rc socket path: got \(String(describing: short?.socket))")
        let longHome = "/Users/" + String(repeating: "a", count: 60)
        suite.expect(LuskoCloudPaths.make(variant: .release, home: longHome) == nil,
                     "\(name): a path over 103 bytes is refused")
        suite.expect(LuskoCloudPaths.maxSocketPathBytes == 103, "\(name): limit is 103 bytes")
    }

    private static func testMountRootRules(_ suite: TestSuite) {
        let name = "RegistrationTests.testMountRootAcceptsOnlyTildeOrAbsolute"
        suite.expect(LuskoCloudPaths.mountRoot(configured: nil, variant: .release, home: home) == "/Users/tester/Cloud",
                     "\(name): absent means the variant default")
        suite.expect(LuskoCloudPaths.mountRoot(configured: "~/Cloud", variant: .release, home: home) == "/Users/tester/Cloud",
                     "\(name): tilde path expands")
        suite.expect(LuskoCloudPaths.mountRoot(configured: "relative/Cloud", variant: .release, home: home) == nil,
                     "\(name): relative path refused")
        suite.expect(LuskoCloudPaths.mountRoot(configured: "/", variant: .release, home: home) == nil,
                     "\(name): the root folder refused")
        suite.expect(LuskoCloudPaths.mountRoot(configured: "~/", variant: .release, home: home) == nil,
                     "\(name): a bare ~/ refused, not expanded to the home folder")
        suite.expect(LuskoCloudMountConfig.isUsableMountRoot("~") == false, "\(name): bare tilde refused")
    }

    // MARK: Config (AC2)

    private static let twoAccounts = """
    {"version":1,"mountRoot":"~/Cloud","future":{"x":1},"accounts":[
      {"id":"dropbox-personal","label":"Dropbox","type":"dropbox","readOnly":false,"cacheMode":"full",
       "cacheMaxGB":5,"mountAtLaunch":true,"mountName":"Dropbox","createdAt":"2026-10-13T18:00:00Z",
       "vendorNote":"keep me"},
      {"id":"BAD ID","label":"x","type":"dropbox"},
      "junk"
    ]}
    """

    private static func testConfigRoundTrip(_ suite: TestSuite) {
        let name = "ConfigTests.testRoundTripKeepsUnknownKeysAndRawEntries"
        guard let original = json(twoAccounts), let object = original.objectValue else {
            suite.expect(false, "\(name): fixture decodes")
            return
        }
        let config = LuskoCloudMountConfig(json: original)
        suite.expect(config.accounts.map(\.id) == ["dropbox-personal"], "\(name): one usable account: got \(config.accounts.map(\.id))")
        suite.expect(config.entries.count == 3, "\(name): three entries kept in file order: got \(config.entries.count)")
        let out = config.json()
        guard let outObject = out.objectValue else {
            suite.expect(false, "\(name): output is an object")
            return
        }
        suite.expect(outObject["future"] == object["future"], "\(name): unknown section key survives")
        let outAccounts = outObject["accounts"]?.arrayValue ?? []
        let inAccounts = object["accounts"]?.arrayValue ?? []
        suite.expect(outAccounts.count == 3, "\(name): three entries written back: got \(outAccounts.count)")
        suite.expect(outAccounts.first?.objectValue?["vendorNote"]?.stringValue == "keep me",
                     "\(name): unknown account key survives")
        suite.expect(outAccounts.count == 3 && inAccounts.count == 3 && outAccounts[1] == inAccounts[1],
                     "\(name): an unusable entry is written back verbatim")
        suite.expect(outAccounts.count == 3 && outAccounts[2] == .string("junk"),
                     "\(name): a non-object entry is written back verbatim")
        let reread = LuskoCloudMountConfig(json: out)
        suite.expect(reread.entries == config.entries && reread.extras == config.extras,
                     "\(name): a second round trip is stable")
    }

    private static func testBadEntry(_ suite: TestSuite) {
        let name = "ConfigTests.testBadEntryIsAProblemNotACrash"
        let config = section(#"{"accounts":[{"id":"ok-one","label":"A","type":"nope"},{"id":"ok-two","label":"B","type":"sftp","cacheMaxGB":99999,"readOnly":"yes"}]}"#)
        suite.expect(config.accounts.map(\.id) == ["ok-two"], "\(name): the unknown type is not used: got \(config.accounts.map(\.id))")
        suite.expect(config.accounts.first?.cacheMaxGB == 5, "\(name): an out-of-range cache size uses the default")
        suite.expect(config.decodeProblems.contains { $0.severity == .error && $0.scope.hasSuffix("accounts[0].type") },
                     "\(name): the unknown type is an error problem")
        suite.expect(config.decodeProblems.contains { $0.severity == .warning && $0.scope.hasSuffix("cacheMaxGB") },
                     "\(name): the out-of-range cache size is a warning")
        suite.expect(config.decodeProblems.contains { $0.scope.hasSuffix("readOnly") },
                     "\(name): a string where a boolean belongs is reported")
    }

    private static func testNewerVersion(_ suite: TestSuite) {
        let name = "ConfigTests.testNewerVersionIsWrittenBackUntouched"
        guard let original = json(#"{"version":2,"newThing":true,"accounts":[{"id":"a1","label":"A","type":"drive"}]}"#) else {
            suite.expect(false, "\(name): fixture decodes")
            return
        }
        let config = LuskoCloudMountConfig(json: original)
        suite.expect(config.isNewerVersion, "\(name): version 2 is newer than this build")
        suite.expect(config.json() == original, "\(name): a newer section is returned byte-for-byte equal")
        var document = LuskoConfigDocument()
        config.store(into: &document)
        suite.expect(document.extras["cloudMount"] == original, "\(name): storing does not rewrite a newer section")
        var refused = config
        suite.expect((try? refused.add(LuskoCloudAccount(id: "b2", label: "B", type: .drive, mountName: "B"))) == nil,
                     "\(name): adding to a newer section is refused")
    }

    private static func testAccountCap(_ suite: TestSuite) {
        let name = "ConfigTests.testThirtyThirdAccountIsRefused"
        let items = (0..<33).map { #"{"id":"acct-\#($0)","label":"Account \#($0)","type":"drive"}"# }
        let config = section(#"{"accounts":["# + items.joined(separator: ",") + "]}")
        suite.expect(config.accounts.count == 32, "\(name): 32 accounts are used: got \(config.accounts.count)")
        suite.expect(config.entries.last == .raw(json(items[32]) ?? .null),
                     "\(name): the 33rd is kept verbatim")
        suite.expect(config.decodeProblems.contains { $0.severity == .error && $0.scope.contains("accounts[32]") },
                     "\(name): the 33rd is reported")
        var full = config
        suite.expect((try? full.add(LuskoCloudAccount(id: "extra-one", label: "E", type: .s3, mountName: "E")))
                        == nil, "\(name): add refuses at the cap")
    }

    private static func testDuplicateID(_ suite: TestSuite) {
        let name = "ConfigTests.testDuplicateIDIsKeptRawAndReported"
        let config = section(#"{"accounts":[{"id":"same","label":"A","type":"drive"},{"id":"same","label":"B","type":"s3"}]}"#)
        suite.expect(config.accounts.map(\.label) == ["A"], "\(name): the first wins: got \(config.accounts.map(\.label))")
        suite.expect(config.decodeProblems.contains { $0.severity == .error && $0.scope.hasSuffix("accounts[1].id") },
                     "\(name): the duplicate is an error problem")
    }

    private static func testMountNameCollisionOnLoad(_ suite: TestSuite) {
        let name = "ConfigTests.testMountNameCollisionIsResolvedOnLoad"
        let config = section(#"{"accounts":[{"id":"a1","label":"Dropbox","type":"dropbox"},{"id":"a2","label":"dropbox","type":"dropbox"}]}"#)
        suite.expect(config.accounts.map(\.mountName) == ["Dropbox", "dropbox 2"],
                     "\(name): second name is numbered: got \(config.accounts.map(\.mountName))")
    }

    private static func testNoSecretKey(_ suite: TestSuite) {
        let name = "ConfigTests.testEncodedAccountHasNoSecretShapedKey"
        var account = LuskoCloudAccount(id: "s3-main", label: "S3", type: .s3, mountName: "S3")
        account.oauthClientID = "public-client-id"
        account.clientSource = .userSupplied
        guard let object = account.json().objectValue else {
            suite.expect(false, "\(name): account encodes as an object")
            return
        }
        let forbidden = #"(?i)pass|secret|session|token|code"#
        let bad = object.keys.filter { $0.range(of: forbidden, options: .regularExpression) != nil }
        suite.expect(bad.isEmpty, "\(name): no credential-shaped key: got \(bad.sorted())")
        suite.expect(object["oauthClientID"]?.stringValue == "public-client-id",
                     "\(name): the non-secret client id is kept")
    }

    private static func testAddRemove(_ suite: TestSuite) {
        let name = "ConfigTests.testAddAndRemoveAccount"
        var config = LuskoCloudMountConfig()
        do {
            let first = try config.add(LuskoCloudAccount(id: "dropbox-a", label: "Dropbox", type: .dropbox, mountName: "Dropbox"))
            suite.expect(first.mountName == "Dropbox", "\(name): first name kept")
            let second = try config.add(LuskoCloudAccount(id: "dropbox-b", label: "Dropbox", type: .dropbox, mountName: "Dropbox"))
            suite.expect(second.mountName == "Dropbox 2", "\(name): second name numbered: got \(second.mountName)")
        } catch {
            suite.expect(false, "\(name): adds succeed: got \(error)")
        }
        suite.expect((try? config.add(LuskoCloudAccount(id: "dropbox-a", label: "X", type: .s3, mountName: "X"))) == nil,
                     "\(name): a duplicate id is refused")
        config.remove(id: "dropbox-a")
        suite.expect(config.accounts.map(\.id) == ["dropbox-b"], "\(name): remove by id: got \(config.accounts.map(\.id))")
    }

    // MARK: Keychain (AC3)

    private static func testCreateOnlyOnNotFound(_ suite: TestSuite) {
        let name = "KeychainTests.testCreateOnlyOnItemNotFound"
        let store = FakeKeychain(read: .notFound)
        var generated = 0
        let result = try? LuskoCloudPassphrase.loadOrCreate(store: store) {
            generated += 1
            return Data("fresh".utf8)
        }
        suite.expect(result == Data("fresh".utf8), "\(name): a not-found read yields the new passphrase")
        suite.expect(store.addCount == 1 && generated == 1, "\(name): exactly one create: adds \(store.addCount), generated \(generated)")
        suite.expect(LuskoCloudKeychainRule.decide(.notFound) == .create, "\(name): the rule creates on not-found")
    }

    private static func testFailedReadRefuses(_ suite: TestSuite) {
        let name = "KeychainTests.testFailedReadRefusesAndWritesNothing"
        // -25308 is errSecInteractionNotAllowed: a locked keychain. It must never mint a key.
        let store = FakeKeychain(read: .failed(-25308))
        var generated = 0
        var thrown: LuskoCloudPassphrase.LoadError?
        do {
            _ = try LuskoCloudPassphrase.loadOrCreate(store: store) { generated += 1; return Data() }
        } catch let error as LuskoCloudPassphrase.LoadError {
            thrown = error
        } catch {}
        suite.expect(thrown == .refused(-25308), "\(name): a read failure is refused: got \(String(describing: thrown))")
        suite.expect(store.addCount == 0 && generated == 0, "\(name): nothing is written or generated")
        suite.expect(LuskoCloudKeychainRule.decide(.failed(-25308)) == .refuse(-25308),
                     "\(name): the rule refuses any non-not-found failure")
    }

    private static func testExistingUsed(_ suite: TestSuite) {
        let name = "KeychainTests.testExistingPassphraseIsUsedNotReplaced"
        let store = FakeKeychain(read: .found(Data("stored".utf8)))
        let result = try? LuskoCloudPassphrase.loadOrCreate(store: store) { Data("never".utf8) }
        suite.expect(result == Data("stored".utf8), "\(name): the stored passphrase is returned")
        suite.expect(store.addCount == 0, "\(name): no add when one exists")
    }

    private static func testFailedAdd(_ suite: TestSuite) {
        let name = "KeychainTests.testFailedAddRefuses"
        let store = FakeKeychain(read: .notFound)
        store.addStatus = -25299 // errSecDuplicateItem: a race with another writer
        var thrown: LuskoCloudPassphrase.LoadError?
        do {
            _ = try LuskoCloudPassphrase.loadOrCreate(store: store) { Data("x".utf8) }
        } catch let error as LuskoCloudPassphrase.LoadError {
            thrown = error
        } catch {}
        suite.expect(thrown == .addFailed(-25299), "\(name): a failed add throws: got \(String(describing: thrown))")
    }

    private static func testPassphraseFormat(_ suite: TestSuite) {
        let name = "KeychainTests.testPassphraseIsThirtyTwoBytesBase64URL"
        let zeros = LuskoCloudPassphrase.generate { count in Array(repeating: 0, count: count) }
        suite.expect(String(data: zeros, encoding: .utf8) == String(repeating: "A", count: 43),
                     "\(name): 32 zero bytes give 43 characters with no padding")
        suite.expect(LuskoCloudPassphrase.base64URL([0xfb, 0xff]) == "-_8",
                     "\(name): the base64url alphabet replaces + and /")
        var requested = 0
        _ = LuskoCloudPassphrase.generate { count in requested = count; return Array(repeating: 1, count: count) }
        suite.expect(requested == 32, "\(name): 32 random bytes are requested: got \(requested)")
    }

    private static func testNotFoundConstant(_ suite: TestSuite) {
        let name = "KeychainTests.testNotFoundConstantMatchesSecurity"
        suite.expect(LuskoCloudKeychainSpec.itemNotFound == Int32(errSecItemNotFound),
                     "\(name): the pinned -25300 equals Security's errSecItemNotFound")
        suite.expect(LuskoCloudKeychainSpec.itemNotFound == -25300, "\(name): the value is -25300")
    }

    private static func testItemAttributes(_ suite: TestSuite) {
        let name = "KeychainTests.testItemIsLocalAndNamedPerVariant"
        let identity = LuskoCloudKeychainSpec.identity(service: "cloud.noet.lusko.dev.cloud")
        suite.expect((identity[kSecAttrSynchronizable as String] as? Bool) == false,
                     "\(name): the item is never in iCloud Keychain")
        suite.expect((identity[kSecAttrService as String] as? String) == "cloud.noet.lusko.dev.cloud",
                     "\(name): the service is the variant's")
        suite.expect((identity[kSecAttrAccount as String] as? String) == "rclone-config",
                     "\(name): the account is rclone-config")
        let item = LuskoCloudKeychainSpec.newItem(service: "cloud.noet.lusko.cloud", passphrase: Data("p".utf8))
        suite.expect((item[kSecAttrLabel as String] as? String) == "Lusko — Cloud Mount config key",
                     "\(name): the label names Lusko, not Stash")
    }

    // MARK: Redaction (AC4)

    private static func testCloudSecretsRedacted(_ suite: TestSuite) {
        let name = "RedactionTests.testCloudSecretNamesAreRedacted"
        let cases: [(input: String, leaked: String)] = [
            ("access_token=ya29.AAA", "ya29.AAA"), // fake test fixture, not a credential. nosemgrep
            ("refresh_token=1//0gBBB", "1//0gBBB"),
            ("id_token=eyCCC", "eyCCC"),
            ("client_secret=GOCSPX-DDD", "GOCSPX-DDD"),
            ("pass=hunter2", "hunter2"),
            ("key=AKIAEEE", "AKIAEEE"),
        ]
        for testCase in cases {
            let out = LuskoRedaction.redact(testCase.input)
            suite.expect(!out.contains(testCase.leaked), "\(name): \(testCase.input) leaks nothing: got \(out)")
        }
    }

    private static func testRefreshToken(_ suite: TestSuite) {
        let name = "RedactionTests.testRefreshTokenIsNamedExplicitly"
        let out = LuskoRedaction.redact("refresh_token=zzz999&scope=drive")
        suite.expect(!out.contains("zzz999"), "\(name): refresh_token value removed: got \(out)")
        suite.expect(out.hasPrefix("refresh_token=…"), "\(name): the name stays, the value goes: got \(out)")
    }

    private static func testJSONSecrets(_ suite: TestSuite) {
        let name = "RedactionTests.testJSONSecretsAreRedacted"
        let out = LuskoRedaction.redact(#"{"refresh_token": "abcdef", "pass": "hunter3", "error": "x"}"#)
        suite.expect(!out.contains("abcdef") && !out.contains("hunter3"), "\(name): JSON values removed: got \(out)")
        suite.expect(out.contains(#""error": "x""#), "\(name): other JSON fields are untouched")
    }

    private static func testURLQuery(_ suite: TestSuite) {
        let name = "RedactionTests.testURLQueryStringsAreRemoved"
        let out = LuskoRedaction.redact("https://accounts.google.com/o/oauth2/auth?client_id=abc&state=XYZ")
        suite.expect(!out.contains("XYZ") && !out.contains("client_id"), "\(name): query removed: got \(out)")
        suite.expect(out.hasPrefix("https://accounts.google.com/o/oauth2/auth?"), "\(name): the URL host and path stay: got \(out)")
    }

    // MARK: Mount names

    private static func testSanitise(_ suite: TestSuite) {
        let name = "MountNameTests.testSanitiseRemovesSeparatorsAndDots"
        suite.expect(LuskoCloudMountName.sanitise("Dropbox/Work: 2024") == "Dropbox Work 2024",
                     "\(name): separators become spaces: got \(LuskoCloudMountName.sanitise("Dropbox/Work: 2024"))")
        suite.expect(LuskoCloudMountName.sanitise("  ..hidden  ") == "hidden", "\(name): leading dots and spaces dropped")
        suite.expect(LuskoCloudMountName.sanitise("") == "Account", "\(name): empty becomes Account")
        suite.expect(LuskoCloudMountName.sanitise("...") == "Account", "\(name): dots only becomes Account")
        suite.expect(LuskoCloudMountName.sanitise("a\u{0007}b") == "ab", "\(name): control characters dropped")
    }

    private static func testCollisions(_ suite: TestSuite) {
        let name = "MountNameTests.testCollisionsAreCaseInsensitiveAndNumbered"
        suite.expect(LuskoCloudMountName.resolve(preferred: "Dropbox", taken: ["dropbox", "Dropbox 2"]) == "Dropbox 3",
                     "\(name): case-insensitive, skips numbers in use")
        suite.expect(LuskoCloudMountName.resolve(preferred: "Drive", taken: []) == "Drive", "\(name): free name kept")
    }

    private static func testLongNames(_ suite: TestSuite) {
        let name = "MountNameTests.testLongNamesAreCapped"
        let long = String(repeating: "x", count: 100)
        suite.expect(LuskoCloudMountName.sanitise(long).count == 64, "\(name): capped at 64")
        let numbered = LuskoCloudMountName.resolve(preferred: long, taken: [String(repeating: "x", count: 64)])
        suite.expect(numbered.count == 64 && numbered.hasSuffix(" 2"), "\(name): a numbered name stays within 64: got \(numbered.count)")
    }

    // MARK: Providers

    private static func testHostAllowList(_ suite: TestSuite) {
        let name = "ProviderTests.testOAuthHostAllowListIsExact"
        let drive = URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        suite.expect(LuskoCloudProviders.isAllowedOAuthURL(drive, for: .drive), "\(name): Google's sign-in host is allowed")
        let spoof = URL(string: "https://accounts.google.com.evil.example/o/oauth2/auth")!
        suite.expect(!LuskoCloudProviders.isAllowedOAuthURL(spoof, for: .drive),
                     "\(name): accounts.google.com.evil.example is refused")
        let suffixSpoof = URL(string: "https://evilaccounts.google.com/o/oauth2/auth")!
        suite.expect(!LuskoCloudProviders.isAllowedOAuthURL(suffixSpoof, for: .drive),
                     "\(name): a host that merely ends with the allowed name is refused")
        let otherProvider = URL(string: "https://login.live.com/oauth20_authorize.srf")!
        suite.expect(!LuskoCloudProviders.isAllowedOAuthURL(otherProvider, for: .drive),
                     "\(name): OneDrive's host is refused for Drive")
        suite.expect(LuskoCloudProviders.isAllowedOAuthURL(otherProvider, for: .onedrive),
                     "\(name): both Microsoft hosts are allowed for OneDrive")
    }

    private static func testHTTPSOnly(_ suite: TestSuite) {
        let name = "ProviderTests.testOAuthURLMustBeHTTPSWithoutUserInfo"
        let plain = URL(string: "http://accounts.google.com/o/oauth2/auth")!
        suite.expect(!LuskoCloudProviders.isAllowedOAuthURL(plain, for: .drive), "\(name): plain HTTP refused")
        let userInfo = URL(string: "https://user:pw@accounts.google.com/")!
        suite.expect(!LuskoCloudProviders.isAllowedOAuthURL(userInfo, for: .drive), "\(name): user info refused")
    }

    private static func testFormHasNoOAuth(_ suite: TestSuite) {
        let name = "ProviderTests.testFormProvidersHaveNoOAuthURL"
        let s3 = URL(string: "https://s3.amazonaws.com/")!
        suite.expect(!LuskoCloudProviders.isAllowedOAuthURL(s3, for: .s3), "\(name): S3 has no sign-in page")
        if case .form(let fields) = LuskoCloudProviders.provider(for: .s3).auth {
            suite.expect(fields.filter(\.isSecret).map(\.key) == ["secret_access_key"],
                         "\(name): only the secret key is marked secret")
        } else {
            suite.expect(false, "\(name): S3 is a form provider")
        }
    }

    // MARK: Client ids (portability)

    private static func credentials(_ id: String, _ secret: String?) -> LuskoCloudClientCredentials {
        LuskoCloudClientCredentials(clientID: id, clientSecret: secret)
    }

    private static func buildClients(drive id: String) -> LuskoCloudBuildClients {
        LuskoCloudBuildClients(entries: ["drive": credentials(id, nil)])
    }

    private static func testClientOrder(_ suite: TestSuite) {
        let name = "ClientIDTests.testUserSuppliedWinsOverBuildFileAndBuiltIn"
        let client = LuskoCloudClientResolver.resolve(
            kind: .drive,
            userSupplied: credentials("user-client", "user-secret"),
            build: buildClients(drive: "build-client"))
        suite.expect(client.source == .userSupplied && client.clientID == "user-client" && client.clientSecret == "user-secret",
                     "\(name): the user's client wins: got \(client)")
    }

    private static func testBuildFileUsed(_ suite: TestSuite) {
        let name = "ClientIDTests.testBuildFileIsUsedWhenNoUserClient"
        let client = LuskoCloudClientResolver.resolve(kind: .drive, userSupplied: nil,
                                                      build: buildClients(drive: "build-client"))
        suite.expect(client.source == .buildFile && client.clientID == "build-client",
                     "\(name): the bundle file is second: got \(client)")
    }

    private static func testBuiltInFallback(_ suite: TestSuite) {
        let name = "ClientIDTests.testRcloneBuiltInWhenNothingElse"
        let absent = LuskoCloudClientResolver.resolve(kind: .dropbox, userSupplied: nil, build: nil)
        suite.expect(absent.source == .rcloneBuiltIn && absent.clientID == nil && absent.clientSecret == nil,
                     "\(name): no file means rclone's own ids: got \(absent)")
        let otherProvider = LuskoCloudClientResolver.resolve(kind: .onedrive, userSupplied: nil,
                                                             build: buildClients(drive: "build-client"))
        suite.expect(otherProvider.source == .rcloneBuiltIn,
                     "\(name): a file entry for another provider is not used")
    }

    private static func testBuildParse(_ suite: TestSuite) {
        let name = "ClientIDTests.testBuildFileParsesKnownProvidersAndIgnoresUnknown"
        let data = Data(#"{"drive":{"clientID":"123.apps.googleusercontent.com","clientSecret":"GOCSPX-x"},"future-provider":{"clientID":"zzz"}}"#.utf8)
        do {
            let parsed = try LuskoCloudBuildClients.parse(data)
            suite.expect(parsed.entries.keys.sorted() == ["drive"], "\(name): unknown providers ignored: got \(parsed.entries.keys.sorted())")
            suite.expect(parsed.entries["drive"] == credentials("123.apps.googleusercontent.com", "GOCSPX-x"),
                         "\(name): the Google entry is read")
        } catch {
            suite.expect(false, "\(name): a valid file parses: got \(error)")
        }
    }

    private static func testBuildMalformed(_ suite: TestSuite) {
        let name = "ClientIDTests.testMalformedBuildFileRefusesWholeFile"
        suite.expect((try? LuskoCloudBuildClients.parse(Data(#"{"drive":{"clientSecret":"x"}}"#.utf8))) == nil,
                     "\(name): an entry with no clientID refuses the file")
        suite.expect((try? LuskoCloudBuildClients.parse(Data(#"["drive"]"#.utf8))) == nil,
                     "\(name): a non-object root refuses the file")
        suite.expect((try? LuskoCloudBuildClients.parse(Data(#"{"drive":{"clientID":"has space"}}"#.utf8))) == nil,
                     "\(name): a client id with a space refuses the file")
    }

    // MARK: Mount plan (§6.4, E1–E7)

    private static func testMountArgv(_ suite: TestSuite) {
        let name = "MountPlanTests.testMountArgvHasSoftLocallocksAndPortsAndNoNobrowse"
        let argv = LuskoMountPlan.mountNFSArgv(port: 7, mountPoint: "/Users/tester/Cloud/Dropbox", readOnly: false)
        suite.expect(argv == ["/sbin/mount_nfs", "-o",
                              "port=7,mountport=7,tcp,soft,intr,timeo=30,retrans=3,locallocks",
                              "localhost:/", "/Users/tester/Cloud/Dropbox"],
                     "\(name): exact argv: got \(argv)")
        suite.expect(!argv.joined(separator: " ").contains("nobrowse"), "\(name): nobrowse is not set")
    }

    private static func testReadOnlyArgv(_ suite: TestSuite) {
        let name = "MountPlanTests.testReadOnlyAddsRdonly"
        let argv = LuskoMountPlan.mountNFSArgv(port: 9, mountPoint: "/m", readOnly: true)
        suite.expect(argv[2].hasSuffix(",locallocks,rdonly"), "\(name): rdonly is the last option: got \(argv[2])")
    }

    private static func testUnmountArgv(_ suite: TestSuite) {
        let name = "MountPlanTests.testUnmountUsesUmountNeverDiskutil"
        let attempts = LuskoNFSMountPolicy.unmountAttempts(mountPoint: "/Users/tester/Cloud/Dropbox")
        suite.expect(attempts == [["/sbin/umount", "/Users/tester/Cloud/Dropbox"],
                                  ["/sbin/umount", "-f", "/Users/tester/Cloud/Dropbox"]],
                     "\(name): plain, then -f: got \(attempts)")
        suite.expect(attempts.allSatisfy { $0.first == "/sbin/umount" && !$0.contains("diskutil") },
                     "\(name): every attempt is /sbin/umount")
    }

    private static func testServeParams(_ suite: TestSuite) {
        let name = "MountPlanTests.testServeStartParams"
        let params = LuskoMountPlan.serveStartParams(accountID: "dropbox-personal", cacheMode: .stream, readOnly: true,
                                                     nfsHandleDirectory: "/nfs/d")
        suite.expect(params["type"] == .string("nfs") && params["fs"] == .string("mixer-dropbox-personal:"),
                     "\(name): type and remote")
        suite.expect(params["addr"] == .string("127.0.0.1:0"), "\(name): loopback, ephemeral port")
        suite.expect(params["vfs_cache_mode"] == .string("writes"), "\(name): stream maps to writes")
        suite.expect(params["nfs_cache_type"] == .string("disk") && params["nfs_cache_dir"] == .string("/nfs/d"),
                     "\(name): disk handle cache")
        suite.expect(params["read_only"] == .bool(true), "\(name): read-only flag")
        let full = LuskoMountPlan.serveStartParams(accountID: "a", cacheMode: .cacheFiles, readOnly: false,
                                                   nfsHandleDirectory: "/n")
        suite.expect(full["vfs_cache_mode"] == .string("full") && full["read_only"] == nil,
                     "\(name): cache files maps to full and omits read_only")
    }

    private static func testStaleTable(_ suite: TestSuite) {
        let name = "MountPlanTests.testStaleRecoveryTable"
        let record = LuskoCloudMountRecord(accountID: "a", port: 9, serveID: "nfs-1",
                                           mountPoint: "/Users/tester/Cloud/A", mountedAt: "2026-10-13T18:00:00Z")
        func observe(mounted: Bool, answering: Bool, free: Bool) -> LuskoStaleAction {
            LuskoStaleRecovery.action(for: .init(record: record, mountedInTable: mounted,
                                                 serverAnswering: answering, recordedPortFree: free))
        }
        suite.expect(observe(mounted: false, answering: false, free: true) == .clearRecord,
                     "\(name): not in the mount table clears the record")
        suite.expect(observe(mounted: true, answering: true, free: false) == .unmount,
                     "\(name): a live server is unmounted normally")
        suite.expect(observe(mounted: true, answering: false, free: true) == .reviveThenUnmount(port: 9),
                     "\(name): stale and port free revives on the recorded port")
        suite.expect(observe(mounted: true, answering: false, free: false) == .forceUnmount,
                     "\(name): stale and port taken forces the unmount in a child")
        suite.expect(LuskoStaleRecovery.forceUnmountDeadline == 20, "\(name): forced unmount is bounded at 20 s")
    }

    private static func testStopOrder(_ suite: TestSuite) {
        let name = "MountPlanTests.testServerStopRefusedWhileMounted"
        suite.expect(LuskoServerStopPolicy.refuseStop(mountPoint: "/m/a", mountTable: ["/m/a", "/m/b"]),
                     "\(name): a stop is refused while the mount is in the table")
        suite.expect(!LuskoServerStopPolicy.refuseStop(mountPoint: "/m/a", mountTable: ["/m/b"]),
                     "\(name): a stop is allowed once the mount is gone")
    }

    // MARK: Supervisor policy (§5, §6.4.4)

    private static func testBackoff(_ suite: TestSuite) {
        let name = "SupervisorTests.testBackoffSequence"
        let now = Date(timeIntervalSince1970: 1_000_000)
        func delays(_ count: Int) -> LuskoRcloneSupervisorPolicy.NextStep {
            LuskoRcloneSupervisorPolicy.nextStep(crashes: Array(repeating: now, count: count))
        }
        suite.expect(delays(1) == .restart(after: 1), "\(name): first crash waits 1 s")
        suite.expect(delays(2) == .restart(after: 2), "\(name): second crash waits 2 s")
        suite.expect(delays(3) == .restart(after: 4), "\(name): third crash waits 4 s")
        suite.expect(delays(4) == .restart(after: 8), "\(name): fourth crash waits 8 s")
    }

    private static func testPark(_ suite: TestSuite) {
        let name = "SupervisorTests.testFiveCrashesInFiveMinutesPark"
        let now = Date(timeIntervalSince1970: 1_000_000)
        var crashes = LuskoRcloneSupervisorPolicy.recordCrash(previous: [], now: now)
        for offset in [10.0, 20, 30, 40] {
            crashes = LuskoRcloneSupervisorPolicy.recordCrash(previous: crashes, now: now.addingTimeInterval(offset))
        }
        suite.expect(crashes.count == 5, "\(name): five crashes are logged: got \(crashes.count)")
        suite.expect(LuskoRcloneSupervisorPolicy.nextStep(crashes: crashes) == .park, "\(name): the fifth parks")
    }

    private static func testWindow(_ suite: TestSuite) {
        let name = "SupervisorTests.testCrashesOutsideWindowDoNotCount"
        let now = Date(timeIntervalSince1970: 1_000_000)
        let old = now.addingTimeInterval(-400)
        let previous = [old, now.addingTimeInterval(-100), now.addingTimeInterval(-50), now.addingTimeInterval(-10)]
        let log = LuskoRcloneSupervisorPolicy.recordCrash(previous: previous, now: now)
        suite.expect(log.count == 4, "\(name): a crash older than five minutes is dropped: got \(log.count)")
        suite.expect(LuskoRcloneSupervisorPolicy.nextStep(crashes: log) == .restart(after: 8),
                     "\(name): four recent crashes restart, they do not park")
        suite.expect(LuskoRcloneSupervisorPolicy.parkThreshold == 5 && LuskoRcloneSupervisorPolicy.crashWindow == 300,
                     "\(name): five crashes in 300 s is the rule")
    }

    private static let expectation = LuskoRcloneSupervisorPolicy.OrphanExpectation(
        recordedPID: 4242, ourUID: 501,
        socketPath: "/Users/tester/Library/Application Support/cloud.noet.lusko.dev/cloud/rc.sock",
        helperPath: "/Applications/Lusko.app/Contents/Helpers/lusko-rclone")

    private static func ourProcess() -> LuskoRcloneSupervisorPolicy.ProcessFacts {
        .init(pid: 4242, uid: 501,
              argv: ["/Applications/Lusko.app/Contents/Helpers/lusko-rclone", "rcd",
                     "--rc-unix-socket", "/Users/tester/Library/Application Support/cloud.noet.lusko.dev/cloud/rc.sock"],
              executablePath: "/Applications/Lusko.app/Contents/Helpers/lusko-rclone")
    }

    private static func testOrphanAdopt(_ suite: TestSuite) {
        let name = "SupervisorTests.testOrphanWithOurSocketAndExecutableIsAdopted"
        suite.expect(LuskoRcloneSupervisorPolicy.decideOrphan(ourProcess(), expecting: expectation) == .adopt,
                     "\(name): every fact matches, so adopt")
    }

    private static func testOrphanIgnore(_ suite: TestSuite) {
        let name = "SupervisorTests.testForeignOrphansAreIgnored"
        let base = ourProcess()
        let stashSocket = LuskoRcloneSupervisorPolicy.ProcessFacts(
            pid: 4242, uid: 501,
            argv: ["rcd", "--rc-unix-socket", "/Users/tester/Library/Application Support/online.noet.stash/rclone/rc.sock"],
            executablePath: base.executablePath)
        suite.expect(LuskoRcloneSupervisorPolicy.decideOrphan(stashSocket, expecting: expectation) == .ignore,
                     "\(name): Stash's socket is not ours")
        let prefixOnly = LuskoRcloneSupervisorPolicy.ProcessFacts(
            pid: 4242, uid: 501, argv: ["rcd", "--rc-unix-socket", expectation.socketPath + ".bak"],
            executablePath: base.executablePath)
        suite.expect(LuskoRcloneSupervisorPolicy.decideOrphan(prefixOnly, expecting: expectation) == .ignore,
                     "\(name): a socket that only starts with ours is not ours")
        let otherUser = LuskoRcloneSupervisorPolicy.ProcessFacts(pid: 4242, uid: 502, argv: base.argv,
                                                                 executablePath: base.executablePath)
        suite.expect(LuskoRcloneSupervisorPolicy.decideOrphan(otherUser, expecting: expectation) == .ignore,
                     "\(name): another uid is not ours")
        let stashBinary = LuskoRcloneSupervisorPolicy.ProcessFacts(
            pid: 4242, uid: 501, argv: base.argv,
            executablePath: "/Applications/stash.app/Contents/Resources/bin/rclone")
        suite.expect(LuskoRcloneSupervisorPolicy.decideOrphan(stashBinary, expecting: expectation) == .ignore,
                     "\(name): Stash's executable is not ours, even with our socket")
        let otherPID = LuskoRcloneSupervisorPolicy.ProcessFacts(pid: 9999, uid: 501, argv: base.argv,
                                                                executablePath: base.executablePath)
        suite.expect(LuskoRcloneSupervisorPolicy.decideOrphan(otherPID, expecting: expectation) == .ignore,
                     "\(name): a pid that is not the recorded one is not ours")
    }

    // MARK: rc errors (§3)

    private static func testLoginReasons(_ suite: TestSuite) {
        let name = "RcTests.testLoginReasonsClassify"
        suite.expect(LuskoRcError.loginReason(for: "oauth: invalid_grant") == .authExpired, "\(name): invalid_grant is an expired sign-in")
        suite.expect(LuskoRcError.loginReason(for: "couldn't login: refused") == .badCredentials, "\(name): a refused login is bad credentials")
        suite.expect(LuskoRcError.loginReason(for: "429 Too Many Requests") == .rateLimited, "\(name): 429 is rate limited")
        suite.expect(LuskoRcError.loginReason(for: "dial tcp: lookup host: no such host") == .network, "\(name): no route is network")
        suite.expect(LuskoRcError.loginReason(for: "x509: certificate signed by unknown authority") == .certUntrusted,
                     "\(name): an untrusted certificate is named")
        suite.expect(LuskoRcError.loginReason(for: "object not found") == nil, "\(name): not-found is not a sign-in failure")
    }

    private static func testErrorFieldOnly(_ suite: TestSuite) {
        let name = "RcTests.testOnlyTheErrorFieldIsClassified"
        let echoed = #"{"error":"something odd","input":{"error":"couldn't login: nope","pass":"hunter2"}}"#
        let error = LuskoRcError.classify(status: 500, body: echoed)
        suite.expect(error.loginReason == nil, "\(name): an echoed input does not classify the call: got \(String(describing: error.loginReason))")
        let html = LuskoRcError.classify(status: 504, body: "<html>couldn't login:</html>")
        suite.expect(html.loginReason == nil, "\(name): a non-JSON body does not classify the call")
    }

    private static func testRcCodes(_ suite: TestSuite) {
        let name = "RcTests.testStatusAndTextMapToRcCodes"
        suite.expect(LuskoRcError.classify(status: 507, body: #"{"error":"storage full"}"#).code == .quota,
                     "\(name): storage full is quota")
        suite.expect(LuskoRcError.classify(status: 404, body: "").code == .notFound, "\(name): 404 is not found")
        suite.expect(LuskoRcError.classify(status: 403, body: "").code == .writeDenied, "\(name): 403 is write denied")
        suite.expect(LuskoRcError.classify(status: 500, body: "").code == .remoteUnavailable,
                     "\(name): anything else is remote unavailable")
        let request = LuskoRcRequest(.serveStart, ["type": .string("nfs")])
        suite.expect(LuskoRcMethod.serveStart.rawValue == "serve/start" && LuskoRcMethod.vfsStats.rawValue == "vfs/stats",
                     "\(name): rclone method names match Stash's table")
        suite.expect((try? request.body()).flatMap { String(data: $0, encoding: .utf8) } == #"{"type":"nfs"}"#,
                     "\(name): the request body is the params object")
    }

    // MARK: Status and quit (§6.5, §6.6)

    private static func testChips(_ suite: TestSuite) {
        let name = "StatusTests.testChipPrecedence"
        suite.expect(LuskoCloudStatus.chip(for: .init(mounted: true)) == .mounted, "\(name): mounted and clean")
        suite.expect(LuskoCloudStatus.chip(for: .init(mounted: true, pendingUploads: 3)) == .uploading(3),
                     "\(name): uploading shows the count")
        suite.expect(LuskoCloudStatus.chip(for: .init(pendingUploads: 2)) == .finishingUploads(2),
                     "\(name): not mounted with dirty writes is finishing")
        suite.expect(LuskoCloudStatus.chip(for: .init()) == .notMounted, "\(name): nothing is not mounted")
        suite.expect(LuskoCloudStatus.chip(for: .init(mounted: true, offline: true)) == .offline, "\(name): offline while mounted")
        suite.expect(LuskoCloudStatus.chip(for: .init(mounted: true, loginReason: .authExpired)) == .signedOut,
                     "\(name): an expired sign-in outranks mounted")
        suite.expect(LuskoCloudStatus.chip(for: .init(mounted: true, pendingUploads: 3, storageFull: true)) == .storageFull,
                     "\(name): storage full outranks uploading")
        suite.expect(LuskoCloudStatus.chip(for: .init(mounted: true, loginReason: .rateLimited)) == .rateLimited,
                     "\(name): rate limiting is named")
        suite.expect(LuskoCloudStatus.chip(for: .init(mounted: true, loginReason: .authExpired, helperParked: true)) == .stopped,
                     "\(name): a parked helper outranks everything")
    }

    private static func testQuitGate(_ suite: TestSuite) {
        let name = "QuitGateTests.testQueuedAndInProgressBothBlockQuit"
        suite.expect(LuskoCloudQuitGate.decide(.init(uploadsQueued: 2, uploadsInProgress: 1)) == .confirm(pending: 3),
                     "\(name): queued and in progress are both counted")
        suite.expect(LuskoCloudQuitGate.decide(.init(uploadsQueued: 2, uploadsInProgress: 0)) == .confirm(pending: 2),
                     "\(name): queued alone blocks quit")
        suite.expect(LuskoCloudQuitGate.decide(.init(uploadsQueued: 0, uploadsInProgress: 0)) == .quitNow,
                     "\(name): nothing pending quits now")
    }

    private static func testQuitMessage(_ suite: TestSuite) {
        let name = "QuitGateTests.testQuitMessageCountsFiles"
        suite.expect(LuskoCloudQuitGate.message(pending: 3).hasPrefix("3 files are still uploading."),
                     "\(name): plural wording")
        suite.expect(LuskoCloudQuitGate.message(pending: 1).hasPrefix("1 file is still uploading."),
                     "\(name): singular wording")
    }
}
