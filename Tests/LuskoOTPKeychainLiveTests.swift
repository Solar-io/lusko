// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One-time codes (docs/lusko/WPO-OTP.md §10.2): the real store against the real login Keychain. OPT-IN: a one-line
// SKIP unless LUSKO_OTP_KEYCHAIN_LIVE=1, because it needs a logged-in GUI session with an unlocked login keychain
// (over plain SSH the Keychain answers errSecInteractionNotAllowed). It only ever touches the service
// `cloud.noet.lusko.test.otp`, and deletes everything under it at the start and at the end.
// `LUSKO_OTP_KEYCHAIN_LIVE=1 ./build.sh --test-suite=lusko-otp-keychain-live`

import Foundation
import Security

enum LuskoOTPKeychainLiveTests {
    static func run(_ suite: TestSuite) {
        let name = "OTPKeychainLive"
        guard ProcessInfo.processInfo.environment["LUSKO_OTP_KEYCHAIN_LIVE"] == "1" else {
            print("  SKIP \(name): set LUSKO_OTP_KEYCHAIN_LIVE=1 on a Mac with a logged-in session")
            suite.expect(true, "\(name): skipped, the Keychain was not touched")
            return
        }
        let service = LuskoOTPKeychainSpec.testService
        suite.expect(service == "cloud.noet.lusko.test.otp", "\(name): the test service string is exact")
        guard service == "cloud.noet.lusko.test.otp" else { return }
        purge(service)
        defer { purge(service) }
        walk(suite, name: name, service: service)
    }

    /// Everything under the test service, and nothing else.
    private static func purge(_ service: String) {
        for _ in 0..<100 {
            let status = SecItemDelete(LuskoOTPKeychainSpec.identity(service: service) as CFDictionary)
            if status != errSecSuccess { break }
        }
    }

    private static func walk(_ suite: TestSuite, name: String, service: String) {
        let store = LuskoKeychainOTPStore(service: service)
        let seed = Data("12345678901234567890".utf8)
        let draft = LuskoOTPDraft(issuer: "Example", accountName: "alice@example.com",
                                  parameters: .init(algorithm: .sha256, digits: 8, period: 60), secret: LuskoOTPSecret(bytes: seed))

        // The Keychain must answer without a prompt: a refusal here is the environment, not the code.
        let added: LuskoOTPAccount
        do { added = try store.add(draft) } catch {
            suite.expect(false, "\(name): add failed (\(error)); this needs a logged-in session with an unlocked login keychain")
            return
        }
        suite.expect(UUID(uuidString: added.id) != nil, "\(name): the account id is a UUID")

        // list() returns attributes and no data.
        var raw: CFTypeRef?
        let listStatus = SecItemCopyMatching(LuskoOTPKeychainSpec.listQuery(service: service) as CFDictionary, &raw)
        let rows = (raw as? [[String: Any]]) ?? []
        suite.expect(listStatus == errSecSuccess && rows.count == 1, "\(name): the raw list query finds one item (status \(listStatus))")
        if let row = rows.first {
            suite.expect(row[kSecValueData as String] == nil, "\(name): the list query returns no secret data")
            suite.expect(row[kSecAttrService as String] as? String == "cloud.noet.lusko.test.otp", "\(name): the service is exact")
            suite.expect(row[kSecAttrAccount as String] as? String == added.id, "\(name): the Keychain account is the UUID")
            suite.expect(row[kSecAttrLabel as String] as? String == "Lusko — one-time code", "\(name): the label")
            // The login keychain does not report the flag back, so prove it by query: the item is found when either
            // kind may match, and not found when only a synchronizable item may.
            var eitherQuery = LuskoOTPKeychainSpec.identity(service: service, account: added.id)
            eitherQuery[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
            var syncQuery = eitherQuery
            syncQuery[kSecAttrSynchronizable as String] = kCFBooleanTrue
            let eitherStatus = SecItemCopyMatching(eitherQuery as CFDictionary, nil)
            let syncStatus = SecItemCopyMatching(syncQuery as CFDictionary, nil)
            suite.expect(eitherStatus == errSecSuccess && syncStatus == errSecItemNotFound,
                         "\(name): the item does not sync (either \(eitherStatus), synchronizable-only \(syncStatus))")
            let generic = String(decoding: (row[kSecAttrGeneric as String] as? Data) ?? Data(), as: UTF8.self)
            suite.expect(!generic.contains("GEZDGNBV") && !generic.contains("12345678901234567890"), "\(name): the generic attribute holds no secret")
        }
        let listed = (try? store.list()) ?? []
        suite.expect(listed == [added], "\(name): list() returns the account just added, got \(listed.count) item(s)")

        // secret(for:) returns the bytes.
        suite.expect((try? store.secret(for: added.id))?.bytes == seed, "\(name): secret(for:) returns the raw bytes")
        suite.expect((try? store.secret(for: UUID().uuidString)) == nil, "\(name): an unknown id has no secret")

        // update changes the issuer and leaves the secret alone.
        var edited = added
        edited.issuer = "Renamed"
        edited.parameters = .init(algorithm: .sha512, digits: 6, period: 30)
        do { try store.update(edited) } catch { suite.expect(false, "\(name): update failed (\(error))") }
        suite.expect((try? store.list())?.first == edited, "\(name): update changed the attributes")
        suite.expect((try? store.secret(for: added.id))?.bytes == seed, "\(name): update left the secret alone")
        suite.expect({ () -> Bool in
            do { try store.update(LuskoOTPAccount(id: UUID().uuidString, issuer: "x", accountName: "y", parameters: .default, createdAt: Date())); return false }
            catch { return (error as? LuskoOTPStoreError) == .notFound }
        }(), "\(name): updating an unknown id is notFound")

        // An item whose generic blob is missing is listed as Unnamed, not hidden.
        let strayID = UUID().uuidString
        var stray = LuskoOTPKeychainSpec.identity(service: service, account: strayID)
        stray[kSecValueData as String] = Data("not a seed".utf8)
        let strayStatus = SecItemAdd(stray as CFDictionary, nil)
        let withStray = (try? store.list()) ?? []
        suite.expect(strayStatus == errSecSuccess && withStray.first(where: { $0.id == strayID })?.issuer == LuskoOTPAccount.unnamed,
                     "\(name): an item with no attributes is listed as Unnamed account")

        // delete removes it, and a second delete is notFound.
        do { try store.delete(id: added.id); try store.delete(id: strayID) } catch { suite.expect(false, "\(name): delete failed (\(error))") }
        suite.expect((try? store.list())?.isEmpty == true && (try? store.secret(for: added.id)) == nil, "\(name): delete removed the item and its key")
        suite.expect({ () -> Bool in
            do { try store.delete(id: added.id); return false } catch { return (error as? LuskoOTPStoreError) == .notFound }
        }(), "\(name): deleting twice is notFound")

        // An out-of-range key is refused before the Keychain sees it.
        suite.expect({ () -> Bool in
            do { _ = try store.add(LuskoOTPDraft(issuer: "x", accountName: "y", parameters: .default, secret: LuskoOTPSecret(bytes: Data(count: 4)))); return false }
            catch { return (error as? LuskoOTPStoreError) == .invalid }
        }(), "\(name): a 4-byte key is invalid")
        suite.expect((try? store.list())?.isEmpty == true, "\(name): nothing was left behind")
    }
}
