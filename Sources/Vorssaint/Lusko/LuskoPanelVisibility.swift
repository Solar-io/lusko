// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-D. The one thing a Lusko panel section cannot inherit from upstream.
//
// Every upstream section's show/hide switch is observed in `MenuPanelView` by
// a literal `@AppStorage(DefaultsKey.panelShowX)` property — one per section,
// written by hand. A Lusko section's key is not known at compile time
// (`mixer.panelShow.<id>`, built from the registry), so there is no property
// to write and SwiftUI has nothing to depend on. Without something here, a
// Lusko section's switch would appear to do nothing until the panel was closed
// and reopened.
//
// This publishes ONLY when the visibility vector actually changes.
// `UserDefaults.didChangeNotification` fires for every write the app makes,
// and republishing on all of them would redraw the panel constantly for
// reasons that have nothing to do with it.

import AppKit
import Combine
import Foundation

@MainActor
final class LuskoPanelVisibility: ObservableObject {
    static let shared = LuskoPanelVisibility()

    /// Bumped when, and only when, some Lusko section's shown/hidden state
    /// differs from the last time we looked. A monotonic counter rather than a
    /// boolean because it is testable in a way that "did it publish" is not.
    @Published private(set) var revision = 0

    private var lastVector: [String: Bool]
    private var observer: NSObjectProtocol?
    private let defaults: UserDefaults

    private init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.lastVector = Self.vector(defaults: defaults)
        observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: defaults,
            queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    private func refresh() {
        let current = Self.vector(defaults: defaults)
        guard current != lastVector else { return }
        lastVector = current
        revision += 1
    }

    /// Shown/hidden for every Lusko section, keyed by its visibility key.
    /// A section with no stored value is shown, which is
    /// `PanelSectionID.shownByDefault` for every section upstream has too.
    private static func vector(defaults: UserDefaults) -> [String: Bool] {
        var built: [String: Bool] = [:]
        for section in LuskoPanelSections.all {
            built[section.visibilityKey] =
                defaults.object(forKey: section.visibilityKey) as? Bool ?? true
        }
        return built
    }
}

/// Which clicks inside Lusko put the menu panel away. The panel is `.applicationDefined`, so nothing closes
/// it by itself, and it stayed on top of whatever Lusko window the person had gone on to use.
enum LuskoPanelDismiss {
    /// For a click in one of Lusko's windows other than the panel itself: an ordinary one is titled and
    /// not an `NSPanel`. Alerts, file pickers, the panel's own popovers and the status items are panels or
    /// untitled, and belong to what the panel is doing.
    static func clickCloses(styleMask: NSWindow.StyleMask, isPanel: Bool) -> Bool {
        styleMask.contains(.titled) && !isPanel
    }
}
