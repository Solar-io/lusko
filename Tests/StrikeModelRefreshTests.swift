// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io

import Combine
import Foundation

/// The production model refresh over a fake disk. Views call it from their bodies, so what it publishes redraws them.
enum StrikeModelRefreshContract {
    enum LuskoWriterModelManifest {
        struct Model { let id: String }
        static let all = [Model(id: "small"), Model(id: "large")]
    }
    enum LuskoWriterModelStore {
        static var onDisk: [String: Bool] = [:]
        static func state(for model: LuskoWriterModelManifest.Model, paths: Int) -> Bool { onDisk[model.id] ?? false }
    }

    class ServiceState: ObservableObject {
        let paths = 0
        let manifest = LuskoWriterModelManifest.all[0]
        @Published var modelState = false
        @Published var modelStates: [String: Bool] = [:]
    }
}

enum StrikeModelRefreshTests {
    private typealias Context = StrikeModelRefreshContract

    static func run(_ suite: TestSuite) {
        Context.LuskoWriterModelStore.onDisk = [:]
        let service = Context.Service()
        service.refreshModel()
        var published = 0
        let watching = service.objectWillChange.sink { _ in published += 1 }
        service.refreshModel()
        service.refreshModel()
        suite.expect(published == 0, "asking about an unchanged model redraws nothing (published \(published) times)")
        Context.LuskoWriterModelStore.onDisk = ["small": true]
        service.refreshModel()
        suite.expect(published > 0 && service.modelState && service.modelStates["small"] == true,
                     "a model that arrived is still published")
        watching.cancel()
    }
}
