// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io

import Foundation

/// The production way out of First Run, with the library and Workbench faked.
enum FilerFirstRunFinishContract {
    final class Workbench {
        var providerID = "strike"
        func chooseFolder(_: String) {}
        func chooseOutput(_: String) {}
        func chooseProvider(_ id: String) { providerID = id }
    }
    final class Store { func setMeta(_: String, _: String) {} }
    struct Run { var folder = ""; var output = "" }
    struct Summary { var ready = false }
    struct Config {
        struct AI { var textProvider: String? }
        var ai = AI()
    }
    final class FilerNavigation {
        static let shared = FilerNavigation()
        var page = FilerPage.inbox
    }

    class ServiceState {
        var store: Store? = Store()
        var firstRun: Run? = Run()
        var workbench: Workbench? = Workbench()
        var providerSummary = Summary()
        var effectiveConfig = Config()
    }
}

enum FilerFirstRunFinishTests {
    private typealias Context = FilerFirstRunFinishContract

    static func run(_ suite: TestSuite) {
        let confirmed = Context.Service()
        confirmed.providerSummary.ready = true
        confirmed.effectiveConfig.ai.textProvider = "ollama"
        confirmed.finishFirstRun()
        suite.expect(confirmed.workbench?.providerID == "ollama",
                     "Workbench runs the model First Run said is set up, not the on-device one it held")

        let unready = Context.Service()
        unready.effectiveConfig.ai.textProvider = "ollama"
        unready.finishFirstRun(landing: .watched)
        suite.expect(unready.workbench?.providerID == "strike", "a model that was never confirmed changes nothing")
    }
}
