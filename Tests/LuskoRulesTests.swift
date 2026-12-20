// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The safety core Filer keeps from the rules engine (docs/lusko/WPN-FILER-REBUILD.md §4.1): file facts, the refusals, the undo decision, the strict-decoding
// helpers, and Filer's registration. Run with `./build.sh --test-suite=lusko-rules`. Expectations are hand-worked values, never read back from the constant
// they pin. The engine, planner, executor, ledger and editor that sat beside it were removed in Slice 12; what stands in their place is proved by
// `lusko-filer` and its mutations (`Tests/LuskoFilerMutations.sh`, `docs/lusko/FILER-SAFETY-MAP.md`).

import Foundation

enum LuskoRulesTests {
    static func run(_ suite: TestSuite) {
        let before = suite.checks
        LuskoRulesModelTests.run(suite)
        LuskoRulesFactsTests.run(suite)
        LuskoRulesSafetyTests.run(suite)
        LuskoRulesUndoTests.run(suite)
        LuskoRulesFeatureTests.run(suite)
        suite.run("RulesSuite.testTheExpectedNumberOfCasesRan") { testCaseCount(suite, before: before) }
    }

    private static func testCaseCount(_ suite: TestSuite, before: Int) {
        // The cases above run before this one, so `checks` already includes them: a runner that skipped them lands below the hand-counted floor.
        suite.expect(suite.checks - before >= 130, "RulesSuite.testTheExpectedNumberOfCasesRan: only \(suite.checks - before) checks ran")
    }
}
