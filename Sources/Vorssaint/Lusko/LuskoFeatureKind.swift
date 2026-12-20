// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-A. THE interface every Lusko feature implements, and the one WP-C (web
// portal) and WP-D (status item registry) consume. Nothing here imports
// AppKit or SwiftUI: this file is compiled into the TEST binary as well as the
// app (see the `LUSKO:` marker in `build.sh`), so it must stay answerable
// without a running application.
//
// The surface half of a feature — the SwiftUI settings page, the panel section
// — lives in `Lusko/Bridge/LuskoSurfaces.swift` behind a SECOND protocol.
// That split is deliberate and is explained there.

import Foundation

// MARK: - Energy

/// Our own spelling of upstream's `FeatureEnergyProfile`, so this file does not
/// have to see `Core/FeaturePresets.swift` (which is not in the test build).
/// `Bridge/LuskoEnergyBridge.swift` maps one to the other in one line.
enum LuskoEnergyKind: String, Sendable, CaseIterable {
    /// Nothing at rest. Almost every Lusko feature is this: a settings page, a
    /// panel section or a web view that only exists while it is open.
    case idle
    /// Samples or polls on an interval while it is visible.
    case periodic

    /// The one-line map to upstream's vocabulary, which is the whole of the
    /// adapter's `energyProfile` arm.
    ///
    /// A separate enum of ours, rather than using `FeatureEnergyProfile`
    /// directly, so a descriptor stays answerable from a build that does not
    /// link `Core/FeaturePresets.swift`. Today that file happens to be in
    /// `build.sh`'s TEST_SOURCES — that is upstream's choice, not ours, and it
    /// can change on any rebase.
    var upstreamProfile: FeatureEnergyProfile {
        switch self {
        case .idle:     return .idle
        case .periodic: return .periodic
        }
    }
}

// MARK: - Descriptor

/// Everything upstream's per-feature switches ask about a feature, answered as
/// DATA instead of as a `case` arm in one of their files.
///
/// This is the whole point of the adapter: their switches get a `default:` that
/// reads this table, so adding a Lusko feature costs one appended line in their
/// enum and nothing else in their tree.
///
/// Every field here corresponds to exactly one upstream switch. When upstream
/// grows a new per-feature switch, a field is added here and a `default:` arm
/// is added there — and `LuskoRegistryIntegrity` is what tells you that
/// happened, because a missing arm is a compile error and a WRONG arm is not.
struct LuskoFeatureDescriptor: Sendable {
    /// Must equal the `AppFeature` raw value. This is persisted identity:
    /// `featureAvailable.<id>` is the hub's install flag. Add cases, never
    /// rename them.
    let id: String

    /// Which hub section the row appears in. Reuses upstream's groups on
    /// purpose — a Lusko-only group would be a second edit to their file and
    /// buys nothing.
    let group: FeatureGroup

    /// SF Symbol for the hub row and the status item.
    let symbolName: String

    /// Hub row title. English only, from `LuskoStrings`. We never edit their
    /// 13 localisation files (plan §2.4).
    let title: String

    /// Hub row description, same rules.
    let summary: String

    /// The feature's own enable keys. Empty means "works on demand", which is
    /// how upstream spells a feature that is engaged simply by being installed.
    let enabledKeys: [String]

    /// System permissions the feature can use. A pinned web app needs none,
    /// and that is a property worth protecting.
    let permissions: [AppPermission]

    /// What the feature keeps alive while it is on.
    let energy: LuskoEnergyKind

    /// Registered availability default. `true` means the feature is installed
    /// out of the box; `false` means it ships uninstalled and the user opts in
    /// from the hub.
    let availableByDefault: Bool

    /// Identity of our Settings page, or nil when the feature has none.
    /// Becomes `SettingsPage.mixer(settingsPageID)`.
    ///
    /// A NON-nil value here is a CLAIM, and `LuskoRegistryIntegrity` checks it
    /// against what the surface bridge actually returns. That is the guard
    /// against the failure this project has shipped three times: a feature that
    /// is correct and that nothing can reach.
    let settingsPageID: String?

    /// Identity of our menu panel section, or nil when the feature has none.
    /// Becomes the `PanelSectionID` raw value `mixer.panel/<panelSectionID>`.
    ///
    /// WP-D. Exactly the same kind of thing as `settingsPageID`, and checked
    /// the same way: a NON-nil value is a CLAIM that the feature conforms to
    /// `LuskoPanelSurface`, and `LuskoPanelIntegrity` fails in the real binary
    /// when it does not. The value is PERSISTED — it is half of the id that
    /// lands in the user's saved panel order — so add them, never rename them.
    let panelSectionID: String?

    /// True when this feature has many runtime instances, each owning its own
    /// menu bar item (plan §1.6). False means exactly one instance, always.
    ///
    /// It is declared rather than inferred from `instances().count` because an
    /// instanced feature with zero rows configured is normal, and "zero" must
    /// not be mistaken for "single".
    let isInstanced: Bool

    init(id: String,
         group: FeatureGroup,
         symbolName: String,
         title: String,
         summary: String,
         enabledKeys: [String] = [],
         permissions: [AppPermission] = [],
         energy: LuskoEnergyKind = .idle,
         availableByDefault: Bool = true,
         settingsPageID: String? = nil,
         panelSectionID: String? = nil,
         isInstanced: Bool = false) {
        self.id = id
        self.group = group
        self.symbolName = symbolName
        self.title = title
        self.summary = summary
        self.enabledKeys = enabledKeys
        self.permissions = permissions
        self.energy = energy
        self.availableByDefault = availableByDefault
        self.settingsPageID = settingsPageID
        self.panelSectionID = panelSectionID
        self.isInstanced = isInstanced
    }

    /// The hub's install flag, spelled exactly as upstream spells it.
    var availabilityKey: String { DefaultsKey.featureAvailable(id) }
}

// MARK: - Instances

/// One runtime instance of a feature.
///
/// A single-instance feature has exactly one, with id `soleID`. An instanced
/// feature has one per configured row — one per pinned web app, say — and each
/// one owns its own menu bar item, its own autosave slot and its own button
/// identifier.
///
/// This mirrors upstream's `metricStatusItems: [String: NSStatusItem]`
/// (`App/StatusItemController.swift:21`) deliberately rather than inventing a
/// second pattern: a declarative WANTED set, reconciled; per-instance
/// `autosaveName` so macOS remembers each item's position separately; and a
/// per-instance button identifier so a click can be traced back to the row that
/// owns it (`:649-671`, `:685-704`).
struct LuskoFeatureInstance: Hashable, Sendable, Identifiable {
    /// The instance id a single-instance feature uses. Stable and persisted:
    /// it appears in the autosave name that macOS keys the item's menu bar
    /// position off, so renaming it moves everybody's icon.
    static let soleID = "main"

    let id: String
    let title: String
    let symbolName: String
    /// Whether THIS instance wants a menu bar item. Per-instance because a
    /// pinned web app carries its own `showInMenuBar`.
    let wantsStatusItem: Bool

    init(id: String, title: String, symbolName: String, wantsStatusItem: Bool = false) {
        self.id = id
        self.title = title
        self.symbolName = symbolName
        self.wantsStatusItem = wantsStatusItem
    }

    /// The single instance implied by a descriptor.
    static func sole(_ descriptor: LuskoFeatureDescriptor,
                     wantsStatusItem: Bool = false) -> LuskoFeatureInstance {
        LuskoFeatureInstance(id: soleID,
                             title: descriptor.title,
                             symbolName: descriptor.symbolName,
                             wantsStatusItem: wantsStatusItem)
    }
}

// MARK: - The protocol

/// A Lusko feature.
///
/// Conformance is on the TYPE, not on an instance, for the same reason
/// upstream's bindings are closures: mentioning a feature must never build
/// anything. `sync()` is a static call, so a feature's service only comes to
/// life inside `sync()` and only when `sync()` is actually run — which
/// `FeatureRuntime` does for available features only.
///
/// `sync()` copies upstream's contract verbatim (`App/FeatureRuntime.swift:6-11`):
/// **idempotent, lazy, main thread.** It is called at launch for available
/// features, whenever availability flips, when a preset is applied, when the
/// first-run picker finishes, and when a permission changes. Write it so that
/// calling it twice in a row is the same as calling it once.
protocol LuskoFeatureKind {
    static var descriptor: LuskoFeatureDescriptor { get }

    /// The live instances, newest state each time it is asked. A
    /// single-instance feature does not implement this.
    ///
    /// An INSTANCED feature returns one entry per configured row, in a stable
    /// order, and may legitimately return none. It is read on every reconcile,
    /// so keep it cheap and make it a pure function of config.
    static func instances() -> [LuskoFeatureInstance]

    /// The `FeatureRuntime` binding body. Default is a no-op, which is correct
    /// for a feature that owns no background resource — most of upstream's
    /// catalog has no binding either.
    static func sync()
}

extension LuskoFeatureKind {
    static var id: String { descriptor.id }

    static func instances() -> [LuskoFeatureInstance] {
        [LuskoFeatureInstance.sole(descriptor)]
    }

    static func sync() {}
}
