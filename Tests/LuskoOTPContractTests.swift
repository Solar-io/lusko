// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One-time codes, Track 0: the contract and the lock preferences' backup rules.
// `./build.sh --test-suite=lusko-otp-contract`. Expected values are written out by hand.

import Foundation

enum LuskoOTPContractTests {
    static func run(_ suite: TestSuite) {
        backup(suite)
        lockRead(suite)
        secretRedaction(suite)
    }

    private static func backup(_ suite: TestSuite) {
        let lock = "mixer.otp.requireUnlock"
        let window = "mixer.otp.lockWindowMinutes"
        suite.expect(LuskoOTPDefaults.backupExcluded == [lock, window],
                     "otp: the excluded set is the lock switch and the window")
        suite.expect(LuskoOTPDefaults.registered[lock] != nil && LuskoOTPDefaults.registered[window] != nil,
                     "otp: both lock keys are registered, so they are known preferences")
        suite.expect(!SettingsBackupSupport.exportKeys().contains(lock)
                        && !SettingsBackupSupport.exportKeys().contains(window),
                     "backup never carries the OTP lock (upstream half)")
        suite.expect(!LuskoSettingsBundle.includesDefaultsKey(lock)
                        && !LuskoSettingsBundle.includesDefaultsKey(window),
                     "backup never carries the OTP lock (Lusko half, export and import)")
        suite.expect(LuskoSettingsBundle.exportedDefaults(from: [lock: false, window: 15]).isEmpty,
                     "otp: an export of a domain holding the lock keys is empty of them")
    }

    private static func lockRead(_ suite: TestSuite) {
        func read(_ value: Any?) -> Bool {
            let name = "vorss.tests.lusko-otp-contract"
            let defaults = UserDefaults(suiteName: name)!
            defer { defaults.removePersistentDomain(forName: name) }
            if let value { defaults.set(value, forKey: LuskoOTPDefaults.requireUnlockKey) }
            return LuskoOTPLockSettings.read(defaults).requireUnlock
        }
        suite.expect(read(nil) == true, "otp: nothing stored means locked")
        suite.expect(read(false) == false, "otp: an explicit Boolean false turns the lock off")
        suite.expect(read(true) == true, "otp: true is locked")
        suite.expect(read(0) == true, "otp: an integer 0 does not read as lock-off")
        suite.expect(read("NO") == true, "otp: a string does not read as lock-off")
        suite.expect(read(0.0) == true, "otp: a real 0 does not read as lock-off")
    }

    private static func secretRedaction(_ suite: TestSuite) {
        let secret = LuskoOTPSecret(bytes: Data("12345678901234567890".utf8))
        let draft = LuskoOTPDraft(issuer: "Example", accountName: "a", parameters: .default, secret: secret)
        var dumped = ""
        dump(draft, to: &dumped)
        let texts = ["\(secret)", String(reflecting: secret), "\(draft)", dumped]
        suite.expect(texts.allSatisfy { !$0.contains("12345678901234567890") && !$0.contains("GEZDGNBV") },
                     "secret never prints")
        suite.expect("\(secret)" == "<secret>" && String(reflecting: secret) == "<secret>",
                     "otp: description and debugDescription are <secret>")
    }
}
