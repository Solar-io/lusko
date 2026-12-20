// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The first real Lusko feature, and the one that proves the adapter.
//
// It is not a demo. It is the human-facing half of the agent-editable config
// layer: where the file is, what Lusko made of it, what is wrong with it, and
// a way to reload it without quitting. An agent reads `config.problems.json`
// or runs `--config-validate`; a person opens this page. Same data.
//
// It is also the reason the hub toggle does something observable. Installing
// the feature starts the file watcher; uninstalling it STOPS the watcher and
// the page leaves the sidebar — which is exactly what WP-A's evidence clause
// asks a human to press.

import Foundation

/// The live state behind the feature. One object, main thread, same shape as
/// every upstream service.
final class LuskoConfigService {
    static let shared = LuskoConfigService()

    let store = LuskoConfigStore.shared
    private var watcher: LuskoConfigWatcher?

    /// Posted on the main queue whenever the document changes from OUTSIDE the
    /// app — a hand edit, a script, another process.
    ///
    /// A notification rather than a stored closure because there is more than
    /// one interested party (the settings page, and later any feature whose
    /// records live in the file), and a single `var onChange: (() -> Void)?`
    /// silently loses every subscriber but the last.
    static let didChangeExternally = Notification.Name("cloud.noet.lusko.config-changed")

    /// Bumped on every external change. A monotonic counter is testable in a
    /// way that "did the notification fire" is not.
    private(set) var externalChangeCount = 0

    private init() {
        store.onExternalChange = { [weak self] in
            guard let self else { return }
            externalChangeCount += 1
            NotificationCenter.default.post(name: LuskoConfigService.didChangeExternally,
                                            object: self)
        }
    }

    var isWatching: Bool { watcher?.isWatching ?? false }

    /// Idempotent, lazy, main thread — upstream's binding contract verbatim.
    func syncWithPreferences() {
        let wanted = AppFeature(rawValue: LuskoConfigFeature.descriptor.id)?.isAvailable ?? false
        if wanted {
            guard watcher == nil else { return }
            let watcher = LuskoConfigWatcher(store: store)
            watcher.start()
            self.watcher = watcher
        } else {
            watcher?.stop()
            watcher = nil
        }
    }

    /// The Reload button, and anything else that wants the file re-read now.
    func reload() {
        store.reload()
    }
}

enum LuskoConfigFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "mixerConfig",
        group: .tools,
        symbolName: "doc.badge.gearshape",
        title: LuskoStrings.configTitle,
        summary: LuskoStrings.configSummary,
        enabledKeys: [],
        permissions: [],
        energy: .idle,
        availableByDefault: true,
        settingsPageID: "config",
        // WP-D. A real menu panel section, not a demo: the state an agent
        // reads out of `config.problems.json` is the state a person most wants
        // one click from the menu bar. It is also what keeps the panel path
        // REACHABLE — a section nothing contributes is correct code nothing
        // calls, which is the failure this project has shipped three times.
        panelSectionID: "config",
        isInstanced: false)

    static func sync() {
        LuskoConfigService.shared.syncWithPreferences()
    }
}
