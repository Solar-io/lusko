// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-C. The web portal, as a first-class Vorssaint feature.
//
// Becoming a feature costs exactly the three things WPA-ADAPTER §2.2 names:
// one appended case in `AppFeature`, one appended line in `LuskoRegistry.all`,
// and these files — which `build.sh:500` globs into the app with no build-file
// edit. Everything upstream's per-feature switches ask about the portal is
// answered by the descriptor below through their `default:` arms.
//
// It is `isInstanced` because one feature owns N pinned web apps: the hub
// installs or uninstalls the PORTAL, and each configured record is an instance
// with its own menu bar slot (WP-D) and its own panel. Zero records and
// "single instance" are different states, which is exactly why
// `LuskoFeatureDescriptor.isInstanced` is declared rather than inferred from
// `instances().count`.

import Foundation
import os

// MARK: - The service

/// The live half: one `LuskoWebSession` per configured record, created when the
/// feature is installed and torn down when it is not.
///
/// Installing the feature is what makes a web app exist; UNINSTALLING it tears
/// every session down, which is what makes the `WKWebView` helper processes
/// actually exit rather than merely become invisible.
@MainActor
final class LuskoWebPortalService {
    static let shared = LuskoWebPortalService()

    let store: LuskoConfigStore
    private let defaults: UserDefaults
    private let log: Logger

    /// ONE arbiter for every session, so two web apps warming at the same
    /// moment cannot each claim the other's WebContent process and report a
    /// number that is wrong in both directions.
    private let processes: LuskoHelperProcessArbiter

    private(set) var sessions: [String: LuskoWebSession] = [:]
    /// Registration order, so the settings page and the menu bar agree with
    /// the file and with each other.
    private(set) var order: [String] = []

    /// Posted after the session set changed (rebuild, or the feature stopping),
    /// so the menu bar items can reconcile without this file knowing AppKit.
    static let sessionsDidChange = Notification.Name("cloud.noet.lusko.web-sessions-changed")

    private(set) var isRunning = false
    private(set) var lastSweep: LuskoWebDataStores.SweepResult?

    private var configObserver: (any NSObjectProtocol)?

    init(store: LuskoConfigStore = .shared,
         defaults: UserDefaults = .standard,
         processes: LuskoHelperProcessArbiter? = nil,
         log: Logger = Logger(subsystem: LuskoConfigPaths.logSubsystem,
                              category: "web.portal")) {
        self.store = store
        self.defaults = defaults
        self.log = log
        self.processes = processes ?? LuskoHelperProcessArbiter(
            pathFragment: LuskoWebSession.helperProcessPathFragment)
    }

    /// The records the portal is configured from, in file order.
    var records: [LuskoWebAppRecord] { store.document.webApps }

    /// Idempotent, lazy, main thread — upstream's binding contract verbatim
    /// (`App/FeatureRuntime.swift:6-11`).
    func syncWithPreferences() {
        // `isAvailable(in:)` rather than `isAvailable`, so the availability
        // layer is read from the SAME domain the rest of this object writes to.
        // That is what lets a test drive the real function against a scratch
        // domain instead of the user's.
        let wanted = AppFeature(rawValue: LuskoWebPortalFeature.descriptor.id)?
            .isAvailable(in: defaults) ?? false
        wanted ? activate() : deactivate()
    }

    private func activate() {
        if !isRunning {
            isRunning = true
            seedAndAssignIdentifiers()
            // `self`, not `.shared`: an injected instance in a test must
            // observe its own store, and a hardcoded singleton here would make
            // every test secretly drive the user's real one.
            configObserver = NotificationCenter.default.addObserver(
                forName: LuskoConfigService.didChangeExternally,
                object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.rebuildSessions() }
                }
        }
        rebuildSessions()
    }

    private func deactivate() {
        guard isRunning else { return }
        isRunning = false
        if let configObserver {
            NotificationCenter.default.removeObserver(configObserver)
            self.configObserver = nil
        }
        let live = sessions
        sessions = [:]
        order = []
        // The panels go FIRST: they close on this notification, synchronously, before any session stops. A panel
        // left open over a stopped session would hold the `WKWebView`, so the WebContent process would survive the
        // uninstall, which is precisely what uninstalling is supposed to undo.
        NotificationCenter.default.post(name: Self.sessionsDidChange, object: self)
        // Awaited on the main actor: the snapshot has to be taken before the
        // web view goes, and the web view has to go for the WebContent process
        // to exit. Uninstalling from the hub must actually free the memory, not
        // merely hide the window.
        Task { @MainActor in
            for session in live.values { await session.stop() }
        }
    }

    /// Creates a session per record, keeps the ones that already exist, and
    /// drops the ones whose record is gone.
    func rebuildSessions() {
        let wanted = LuskoWebPortalFeature.uniqueRecords(records)
        let wantedIDs = Set(wanted.map(\.id))

        for (id, session) in sessions where !wantedIDs.contains(id) {
            sessions[id] = nil
            Task { @MainActor in await session.stop() }
        }

        for record in wanted {
            if let existing = sessions[record.id] {
                existing.apply(record)
            } else {
                let session = LuskoWebSession(record: record,
                                              defaults: defaults,
                                              processes: processes,
                                              log: log)
                sessions[record.id] = session
                session.start()
            }
        }
        order = wanted.map(\.id)
        NotificationCenter.default.post(name: Self.sessionsDidChange, object: self)
    }

    func session(for recordID: String) -> LuskoWebSession? { sessions[recordID] }

    /// Sessions in file order.
    var orderedSessions: [LuskoWebSession] { order.compactMap { sessions[$0] } }

    /// Offer every seed not yet offered (none ship), then make sure every environment has a
    /// PERSISTED data store identifier.
    ///
    /// Both write through the config store, because an identifier that only
    /// exists in memory is a different identifier next launch and the user is
    /// silently signed out.
    private func seedAndAssignIdentifiers() {
        var didChange = false
        store.mutate { document in
            if !LuskoWebSeed.seedMissing(into: &document, defaults: defaults).isEmpty {
                didChange = true
            }
            if document.assignMissingDataStoreIdentifiers() { didChange = true }
        }
        if didChange { store.saveNow() }
    }

    /// The launch sweep (ARCH §7.2 / P2-15): storage on disk with no config
    /// entry is leaked cookies and leaked bytes, and leaked storage nobody
    /// looks for accumulates forever.
    @discardableResult
    func runLaunchMaintenance() async -> String? {
        let problems = records.flatMap(\.problems) + orderedSessions.flatMap(\.problems)
        if let first = problems.first(where: { $0.severity == .error }) {
            let extra = problems.count > 1 ? String(format: LuskoToolWords.text(" (and %@ more)"), "\(problems.count - 1)") : ""
            return String(format: LuskoToolWords.text("Web app config problem — %@: %@%@"), "\(first.scope)", "\(first.detail)", "\(extra)")
        }
        let result = await LuskoWebDataStores.sweep(records: records)
        lastSweep = result
        if !result.failed.isEmpty {
            return String(format: LuskoToolWords.text("%@ unused storage jar(s) could not be removed because something is still using them."), "\(result.failed.count)")
        }
        guard !result.removed.isEmpty else { return nil }
        return String(format: LuskoToolWords.text("Removed %@ unused storage jar(s) left behind by deleted environments."), "\(result.removed.count)")
    }

    // MARK: Editing

    /// Writes a record back to `config.json` and re-applies it to its live
    /// session. Adding a web app is a config edit; this is the same edit made
    /// from a settings form instead of from `vim`.
    func save(_ record: LuskoWebAppRecord) {
        store.mutate { $0[webApp: record.id] = record }
        store.saveNow()
        rebuildSessions()
    }

    /// Remembers a site's panel for the next launch: whether it is open and where a pinned one was left. Written by the
    /// panel itself. It saves the file but does not rebuild sessions or reload a page, and leaves the rest of the record
    /// alone. Nothing is written when nothing changed.
    func rememberPanel(_ recordID: String, open: Bool? = nil, topLeft: CGPoint? = nil) {
        guard var record = records.first(where: { $0.id == recordID }) else { return }
        let before = record
        if let open { record.panelOpen = open }
        if let topLeft { record.panelTopLeft = LuskoWebPanelPoint(topLeft) }
        guard record != before else { return }
        store.mutate { $0[webApp: recordID] = record }
        store.saveNow()
        sessions[recordID]?.apply(record)
    }

    // MARK: Add (WEB-PORTAL-REDESIGN §6.3)

    enum AddOutcome: Equatable {
        case added(id: String, name: String)
        /// Not an http(s) address.
        case notWeb
        /// The check found nothing at the address; "Add anyway" retries with `anyway`.
        case unreachable(host: String)
    }

    /// Checks the address, derives the name and logo, and appends the site with its own icon in the menu bar and its
    /// own persistent storage. A name the user typed wins over the derived one. `anyway` skips the check (intranet
    /// hosts often fail off-network), which leaves the host as the name and a letter as the icon.
    func addSite(address: String, name typed: String = "", anyway: Bool = false,
                 check: (URL) async -> LuskoWebSiteCheckResult?) async -> AddOutcome {
        guard let url = LuskoWebURLInput.normalized(address),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host(), !host.isEmpty else { return .notWeb }
        var found: LuskoWebSiteCheckResult?
        if !anyway {
            found = await check(url)
            guard found != nil else { return .unreachable(host: host) }
        }
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = !trimmed.isEmpty ? trimmed : (found?.name ?? LuskoWebSiteMetadata.hostName(host))
        let id = LuskoWebSiteMetadata.recordID(forHost: host, taken: Set(records.map(\.id)))
        let record = LuskoWebAppRecord(
            id: id, displayName: name,
            environments: [LuskoWebEnvironment(id: "default", name: "Default", url: url)],
            menuBar: .own)
        if let icon = found?.iconData { LuskoWebChromeCache(defaults: defaults, recordID: id).storeIcon(icon) }
        store.mutate { document in
            document.webApps.append(record)
            // Cookies and sign-ins are kept by default (solar.io, 2026-12-20): the site gets its own persistent store now.
            _ = document.assignMissingDataStoreIdentifiers()
        }
        store.saveNow()
        rebuildSessions()
        return .added(id: id, name: name)
    }

    // MARK: Remove and Undo (§6.5)

    struct Removal: Equatable {
        let record: LuskoWebAppRecord
        let index: Int
    }

    /// Sites removed since launch. The storage sweep keeps their data stores, so Undo brings a site back signed in.
    private(set) var removedThisSession: [LuskoWebAppRecord] = []

    /// What the storage sweep must keep: every site, and every site removed since launch.
    var recordsKeptBySweep: [LuskoWebAppRecord] { records + removedThisSession }

    @discardableResult
    func removeSite(_ recordID: String) -> Removal? {
        guard let index = records.firstIndex(where: { $0.id == recordID }) else { return nil }
        let record = records[index]
        removedThisSession.append(record)
        store.mutate { $0.webApps.remove(at: index) }
        store.saveNow()
        rebuildSessions()
        return Removal(record: record, index: index)
    }

    /// Puts the identical record back where it was: same id, same storage, so the sign-in is intact.
    func restore(_ removal: Removal) {
        guard !records.contains(where: { $0.id == removal.record.id }) else { return }
        store.mutate { document in
            document.webApps.insert(removal.record, at: min(removal.index, document.webApps.count))
        }
        store.saveNow()
        rebuildSessions()
    }

    func removeRecord(_ recordID: String) { removeSite(recordID) }

    // MARK: Edit request (⋯ › Edit <site> in Settings…)

    static let editRequested = Notification.Name("cloud.noet.lusko.web-edit-requested")

    /// Set by the app: shows Settings › Web Portal. Kept out of this file because it is AppKit.
    var showSettingsPage: @MainActor () -> Void = {}

    private var pendingEditID: String?

    /// Opens the settings page with this site's row open.
    func requestEdit(_ recordID: String) {
        pendingEditID = recordID
        showSettingsPage()
        NotificationCenter.default.post(name: Self.editRequested, object: self)
    }

    func takeEditRequest() -> String? {
        defer { pendingEditID = nil }
        return pendingEditID
    }
}

// MARK: - The feature

enum LuskoWebPortalFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "webPortal",
        group: .tools,
        symbolName: "globe",
        title: LuskoWebStrings.featureTitle,
        summary: LuskoWebStrings.featureSummary,
        // No enable key: the portal is engaged simply by being installed, which
        // is how upstream spells a feature that works on demand.
        enabledKeys: [],
        // A pinned web app needs NO system permission. That is a design
        // outcome worth protecting (ARCH §11.2) and it is asserted, not
        // assumed.
        permissions: [],
        energy: .idle,
        availableByDefault: true,
        settingsPageID: "webPortal",
        isInstanced: true)

    /// The live instances: one per configured web app record.
    ///
    /// This is the one-line delegation to the shared service. The MAPPING is
    /// `uniqueRecords` + `instance`, which is pure and unit-tested; that this
    /// function reaches the real store is proven by `--config-validate` in the
    /// installed binary, where `menu bar items wanted` is produced from exactly
    /// this call. A unit test cannot prove it without writing to the user's
    /// real Application Support directory, which this suite refuses to do.
    static func instances() -> [LuskoFeatureInstance] {
        // Read straight from the config store rather than through the service,
        // because the store is not main-actor-bound and this is called from
        // whatever thread asks what the menu bar should contain. The service
        // would force an actor hop for data it does not own.
        instances(from: LuskoConfigStore.shared.document.webApps)
    }

    /// The pure mapping.
    ///
    /// A DUPLICATE ID IS DROPPED, first entry winning, exactly as the pre-fork
    /// factory did. Two records with one id would otherwise produce two
    /// instances with the same slot id: the second silently unreachable, its
    /// menu bar position fighting the first one's for the same autosave name.
    /// `LuskoConfigDocument.problems` is what tells the user about it.
    static func instances(from records: [LuskoWebAppRecord]) -> [LuskoFeatureInstance] {
        uniqueRecords(records).map(\.instance)
    }

    /// Records with duplicate ids removed, first occurrence kept, order
    /// preserved.
    static func uniqueRecords(_ records: [LuskoWebAppRecord]) -> [LuskoWebAppRecord] {
        var seen: Set<String> = []
        return records.filter { seen.insert($0.id).inserted }
    }

    /// WEB-PORTAL-REDESIGN §7.3: Web Portal itself no longer has an icon or a row in Lusko's menu (each site does).
    /// Clears a placement an older build stored, so its globe leaves the menu bar. Idempotent; true when it changed
    /// something.
    @discardableResult
    static func clearPortalPlacement(in defaults: UserDefaults) -> Bool {
        let portal = descriptor.id
        var changed = false
        let entries = defaults.stringArray(forKey: DefaultsKey.luskoMenuBarApps) ?? []
        let keptEntries = entries.filter { entry in
            guard let toolID = LuskoMenuBarTools.toolID(fromEntry: entry) else { return true }
            return toolID != portal && LuskoNavCatalog.item(forLegacyToolID: toolID)?.id != portal
        }
        if keptEntries != entries {
            defaults.set(keptEntries, forKey: DefaultsKey.luskoMenuBarApps)
            changed = true
        }
        let rows = defaults.stringArray(forKey: LuskoNavDefaults.menuItems) ?? []
        if rows.contains(portal) {
            defaults.set(rows.filter { $0 != portal }, forKey: LuskoNavDefaults.menuItems)
            changed = true
        }
        return changed
    }

    // `sync()` lives in `Live/LuskoWebMenuBarLive.swift`: it also starts the
    // menu bar items, which are AppKit and app-only (the CapturePlus pattern).
}
