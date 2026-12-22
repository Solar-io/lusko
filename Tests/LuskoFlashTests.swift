// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I: entry point of the `lusko-flash` suite (`./build.sh --test-suite=lusko-flash`). It runs
// Flash's pure core only; the device tests live in Tests/LuskoFlashDeviceTests.sh (a test Mac).

import Foundation

enum LuskoFlashTests {
    /// How many named cases the suite must run. A runner that silently skips a group (or a
    /// refactor that drops one) fails here instead of reporting a smaller green.
    static let expectedCases = 287  // +1 legacy .mixer.json sidecar,  +1 FlashSync fallback, +4 the Flash window, +2 disk images apart from drives

    static func run(_ suite: TestSuite) {
        var total = 0
        total += LuskoFlashPolicyTests.run(suite)
        total += LuskoFlashProtocolTests.run(suite)
        total += LuskoFlashEngineTests.run(suite)
        total += LuskoFlashSourcesTests.run(suite)
        total += LuskoFlashDrivesTests.run(suite)
        total += LuskoFlashProgressTests.run(suite)
        total += LuskoFlashFlowTests.run(suite)
        total += LuskoFlashURLSourceTests.run(suite) + LuskoFlashLogTests.run(suite)  // I7.4
        total += LuskoFlashArchiveTests.run(suite)  // WP-I I7.3
        total += LuskoFlashBackupTests.run(suite)  // WP-I I7.5
        total += LuskoFlashRestoreTests.run(suite)  // WP-I I7.6
        total += LuskoFlashScreensTests.run(suite)  // WP-I I7.7 + I8.3 (the screens)
        suite.run("FlashSuite.testTheExpectedNumberOfCasesRan") {
            suite.expect(total == expectedCases, "the lusko-flash suite ran \(total) named cases, expected \(expectedCases)")
        }
    }
}
