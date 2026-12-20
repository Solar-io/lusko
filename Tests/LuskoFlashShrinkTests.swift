// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I8: entry point of the `lusko-flash-shrink` suite (`./build.sh --test-suite=lusko-flash-shrink`).
// Core cases are pure. Session cases run the real pinned e2fsck/resize2fs on fixture images
// (Tests/Fixtures/shrink/make-fixtures.sh) and are reported SKIPPED, loudly, on a machine that
// has not built them; LUSKO_SHRINK_REQUIRE_HELPERS=1 turns a skip into a failure (the mutation
// script sets it, so a mutation can never "survive" because nothing ran).

import Foundation

enum LuskoFlashShrinkTests {
    /// How many named cases the suite must run. A runner that silently skips a group (or a
    /// refactor that drops one) fails here instead of reporting a smaller green.
    static let expectedCases = 68  // 38 (I8.1/I8.2) + 22 (I8.4 expand) + 8 (I7.5 backup with shrink)

    static func run(_ suite: TestSuite) {
        var total = 0
        total += LuskoFlashShrinkCoreTests.run(suite)
        total += LuskoFlashShrinkSessionTests.run(suite)
        total += LuskoFlashExpandTests.run(suite)
        total += LuskoFlashBackupShrinkTests.run(suite)  // WP-I I7.5
        suite.run("ShrinkSuite.testTheExpectedNumberOfCasesRan") {
            suite.expect(total == expectedCases, "the lusko-flash-shrink suite ran \(total) named cases, expected \(expectedCases)")
        }
    }
}
