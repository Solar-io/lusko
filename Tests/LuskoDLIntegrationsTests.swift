// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, D6 hookup: the Settings page's "Browser extension" and "Clipboard" sections
// (LuskoDLIntegrationsModel). Part of `./build.sh --test-suite=lusko-downloader`
// (LuskoDLTests.run calls LuskoDLIntegrationsTests.run). Expectations are hardcoded values.

import Foundation

enum LuskoDLIntegrationsTests {
    private final class World {
        let dir = NSTemporaryDirectory() + "lusko-integrations-\(UUID().uuidString)"
        let suiteName = "vorss.tests.lusko-downloader.integrations-\(UUID().uuidString)"
        var copied: [String] = []
        var events: [String] = []
        lazy var store = LuskoDLIntakeTokenStore(path: dir + "/downloader/intake-token")
        lazy var defaults = UserDefaults(suiteName: suiteName)!

        func backend() -> LuskoDLIntegrationsModel.Backend {
            LuskoDLIntegrationsModel.Backend(
                loadToken: { self.store.load() },
                resetToken: { self.store.regenerate() },
                copy: { self.copied.append($0) },
                loadClipboard: { LuskoDLClipboardSettings.decode(self.defaults.data(forKey: "k")) },
                saveClipboard: { self.defaults.set($0.encoded(), forKey: "k"); self.events.append("save") },
                syncClipboard: { self.events.append("sync") })
        }

        func cleanUp() {
            try? FileManager.default.removeItem(atPath: dir)
            UserDefaults.standard.removePersistentDomain(forName: suiteName)
        }
    }

    static func run(_ suite: TestSuite) {
        suite.run("IntegrationsTests.testShowsTheStoredTokenAndCopiesAllOfIt") { testToken(suite) }
        suite.run("IntegrationsTests.testResetMakesADifferentTokenAndSavesIt") { testReset(suite) }
        suite.run("IntegrationsTests.testClipboardDefaultsOffAndTogglePersistsAndSyncs") { testClipboard(suite) }
    }

    private static func testToken(_ suite: TestSuite) {
        let w = World(); defer { w.cleanUp() }
        let model = LuskoDLIntegrationsModel(backend: w.backend())
        suite.expect(model.token == w.store.load() && model.token.count == 64, "shows the stored 64 character token")
        suite.expect(model.displayToken.count == 17 && model.displayToken.hasPrefix(String(model.token.prefix(8)))
                     && model.displayToken.hasSuffix(String(model.token.suffix(8))), "display is first 8, an ellipsis, last 8: \(model.displayToken)")
        suite.expect(!model.justCopied, "nothing copied yet")
        model.copyToken()
        suite.expect(w.copied == [model.token], "Copy hands the whole token, not the shortened one")
        suite.expect(model.justCopied, "Copy is acknowledged")
    }

    private static func testReset(_ suite: TestSuite) {
        let w = World(); defer { w.cleanUp() }
        let model = LuskoDLIntegrationsModel(backend: w.backend())
        let old = model.token
        model.copyToken()
        model.resetToken()
        suite.expect(model.token != old, "a new token is shown")
        suite.expect(LuskoDLIntakeToken.isWellFormed(model.token), "and it is well formed")
        suite.expect(w.store.load() == model.token, "and it is the one on disk, so the old pairing ends")
        suite.expect(!model.justCopied, "the Copied note goes away")
        model.copyToken()
        suite.expect(w.copied.last == model.token && w.copied.last != old, "Copy now carries the new token")
    }

    private static func testClipboard(_ suite: TestSuite) {
        let w = World(); defer { w.cleanUp() }
        let model = LuskoDLIntegrationsModel(backend: w.backend())
        suite.expect(!model.clipboardEnabled, "off by default")
        suite.expect(w.events.isEmpty, "building the model starts nothing")

        model.setClipboardEnabled(true)
        suite.expect(model.clipboardEnabled, "the model shows on")
        suite.expect(w.events == ["save", "sync"], "saved first, then synced, so the controller sees the new value: \(w.events)")
        suite.expect(LuskoDLClipboardSettings.decode(w.defaults.data(forKey: "k")).enabled, "persisted")

        // A fresh model, as after a relaunch, reads ON back.
        let relaunched = LuskoDLIntegrationsModel(backend: w.backend())
        suite.expect(relaunched.clipboardEnabled, "ON survives a relaunch")

        // Mode and sites the owner chose are kept when the switch moves.
        var custom = LuskoDLClipboardSettings.decode(w.defaults.data(forKey: "k"))
        custom.mode = .anyLink
        custom.sites = ["example.org"]
        w.defaults.set(custom.encoded(), forKey: "k")
        relaunched.setClipboardEnabled(false)
        let after = LuskoDLClipboardSettings.decode(w.defaults.data(forKey: "k"))
        suite.expect(!after.enabled && after.mode == .anyLink && after.sites == ["example.org"], "only enabled changed")
        suite.expect(!relaunched.clipboardEnabled && w.events.suffix(2) == ["save", "sync"], "turning off also syncs")
    }
}
