// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-C. One live web app: the warm/cold lifecycle, the environment selection,
// and the cold-restore snapshot.
//
// This is the port of `WebAppModule` from the pre-fork repository, minus
// everything that was an obligation to a host protocol that no longer exists
// (`Module`, `PanelProviding`, `BarItemProviding`, `HotkeyHandling`,
// `ResourceReporting` — all deleted with `LuskoKit`, plan §3.4). What survives
// is the part that was never about the host: ARCH §7.5's warm/cold policy and
// ARCH §9.3's teardown-and-rebuild environment switch.
//
// The `WKWebView` is behind `LuskoWebSurface` so every decision in this file is
// testable without WebKit. The object under test is this one, not a copy of it.

import Foundation
import os

@MainActor
@Observable
final class LuskoWebSession {

    private(set) var record: LuskoWebAppRecord
    private(set) var selectedEnvironmentID: String
    private(set) var controller: (any LuskoWebSurface)?
    /// Set while an environment swap is in flight, so the window can say
    /// "Switching to Home…" rather than flashing an empty view (ARCH §9.3).
    private(set) var switchingTo: String?
    /// What this web app's `WKWebView` is costing in WebContent processes
    /// (ARCH §7.5).
    private(set) var resourceUsage: LuskoWebResourceUsage = .idle

    /// The executable path fragment of the process WebKit starts for each live
    /// `WKWebView`. It lives with the web portal because it is the one
    /// feature-specific fact the accounting needs.
    static let helperProcessPathFragment = "WebKit.WebContent"

    private let defaults: UserDefaults
    private let processes: LuskoHelperProcessArbiter?
    private let makeSurface: (LuskoWebAppRecord, LuskoWebEnvironment) -> any LuskoWebSurface
    private let log: Logger

    private var teardownTask: Task<Void, Never>?
    private var isVisible = false

    init(record: LuskoWebAppRecord,
         defaults: UserDefaults = .standard,
         processes: LuskoHelperProcessArbiter? = nil,
         log: Logger = Logger(subsystem: LuskoConfigPaths.logSubsystem, category: "web"),
         makeSurface: ((LuskoWebAppRecord, LuskoWebEnvironment) -> any LuskoWebSurface)? = nil) {
        self.record = record
        self.defaults = defaults
        self.processes = processes
        self.log = log
        let captured = log
        self.makeSurface = makeSurface ?? { record, environment in
            LuskoWebViewController(record: record, environment: environment, log: captured)
        }
        let stored = defaults.string(
            forKey: LuskoWebPortalKeys.selectedEnvironment(record.id))
        // selected → declared default → first, through the record's own
        // resolution so there is exactly one implementation of that order.
        self.selectedEnvironmentID = record.environment(selected: stored)?.id
            ?? record.defaultEnvironmentID
    }

    var environment: LuskoWebEnvironment? {
        record.environment(selected: selectedEnvironmentID)
    }

    // MARK: - Start / stop

    /// Why this session cannot run, if it cannot. Empty means it can.
    ///
    /// The pre-fork code threw `WebModuleError` out of `Module.start()`. There
    /// is no `start()` to throw from any more, and a thrown error the host
    /// swallows is a blank window — so the same two conditions are reported as
    /// problems the settings page and `--config-validate` both render.
    var problems: [LuskoConfigProblem] {
        var found: [LuskoConfigProblem] = []
        let scope = "webApps[\(record.id)]"
        if record.environments.isEmpty {
            found.append(LuskoConfigProblem(
                scope: scope, severity: .error,
                detail: "\"\(record.displayName)\" has no environments configured. "
                    + "Add at least one with a \"url\"."))
        } else if environment == nil {
            found.append(LuskoConfigProblem(
                scope: scope, severity: .error,
                detail: "\"\(record.displayName)\" has no environment named "
                    + "\"\(selectedEnvironmentID)\" and no usable default."))
        }
        return found
    }

    /// `.always` is the ONE policy that warms without being opened; everything
    /// else waits, so an installed-but-untouched web app costs no WebContent
    /// process.
    func start() {
        guard problems.isEmpty else {
            for problem in problems {
                log.error("web app cannot start — \(problem.line, privacy: .public)")
            }
            return
        }
        if record.keepWarm == .always { warm() }
    }

    func stop() async {
        teardownTask?.cancel()
        teardownTask = nil
        await snapshotAndTeardown()
    }

    // MARK: - Warm / cold (ARCH §7.5)

    func warm() {
        guard let environment else { return }
        teardownTask?.cancel()
        teardownTask = nil

        if controller?.environment.id != environment.id {
            releaseController()
        }

        let live = controller ?? makeSurface(record, environment)
        controller = live

        // Open the claim BEFORE building the view, so the baseline cannot
        // contain the process this session is about to cause.
        //
        // Measured in the pre-fork repository on 2026-09-20: opening it AFTER
        // `ensureWebView` also works today, because WebKit starts the
        // WebContent process asynchronously and it is not in the table yet when
        // that call returns. So this ordering is DEFENSIVE rather than
        // load-bearing, and the mutation that swaps the two lines is an
        // EQUIVALENT MUTANT — no test here or in the live check can tell them
        // apart, and it is reported as such rather than counted as coverage.
        // Opening first is still the right line, because it stays correct if
        // WebKit ever spawns synchronously.
        if !live.isWarm { processes?.openClaim(for: record.id) }

        let snapshot = storedSnapshot(for: environment.id)
        live.ensureWebView(restoringURL: snapshot?.url, restoringScroll: snapshot?.scrollY)
        if let snapshot { live.setZoom(snapshot.zoom) }
    }

    /// Drops the live web view and gives up the attribution that went with it.
    /// EVERY teardown path goes through here, so the ledger cannot be left
    /// holding a process that nothing is keeping alive.
    private func releaseController() {
        controller?.teardown()
        controller = nil
        processes?.closeClaim(for: record.id)
        resourceUsage = .idle
    }

    func windowDidAppear() {
        isVisible = true
        warm()
    }

    func windowDidDisappear() {
        isVisible = false
        scheduleTeardown()
    }

    var isVisibleToUser: Bool { isVisible }

    /// Returns the task so a test can await the teardown it scheduled instead
    /// of sleeping and hoping.
    @discardableResult
    func scheduleTeardown() -> Task<Void, Never>? {
        guard let grace = record.keepWarm.graceSeconds else { return nil }  // .always
        teardownTask?.cancel()
        let task = Task { @MainActor [weak self] in
            if grace > 0 {
                try? await Task.sleep(for: .seconds(grace))
            }
            guard !Task.isCancelled, let self, !self.isVisible else { return }
            await self.snapshotAndTeardown()
        }
        teardownTask = task
        return task
    }

    func snapshotAndTeardown() async {
        guard let controller, controller.isWarm else { return }
        let snapshot = await controller.snapshot()
        store(snapshot, for: controller.environment.id)
        releaseController()
    }

    // MARK: - Snapshot persistence

    func store(_ snapshot: LuskoWebSnapshot, for environmentID: String) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults.set(data, forKey: LuskoWebPortalKeys.snapshot(record.id,
                                                               environment: environmentID))
    }

    func storedSnapshot(for environmentID: String) -> LuskoWebSnapshot? {
        guard let data = defaults.data(
            forKey: LuskoWebPortalKeys.snapshot(record.id, environment: environmentID))
        else { return nil }
        return try? JSONDecoder().decode(LuskoWebSnapshot.self, from: data)
    }

    // MARK: - Environments (ARCH §9.3)

    /// A **teardown and rebuild**, not a navigation. Anything less leaks
    /// session state across the boundary the environments exist to create.
    ///
    /// Returns the task so a caller — or a test — can await the swap rather
    /// than guess at its duration.
    @discardableResult
    func selectEnvironment(_ id: String) -> Task<Void, Never>? {
        guard id != selectedEnvironmentID, record.environment(id: id) != nil else { return nil }
        switchingTo = record.environment(id: id)?.name

        return Task { @MainActor [weak self] in
            guard let self else { return }
            await self.snapshotAndTeardown()
            self.selectedEnvironmentID = id
            self.defaults.set(id, forKey: LuskoWebPortalKeys
                .selectedEnvironment(self.record.id))
            self.warm()
            self.switchingTo = nil
        }
    }

    /// Applies an edited record without rebuilding the session — used by the
    /// settings editor so a zoom or user-agent change takes effect immediately.
    func apply(_ updated: LuskoWebAppRecord) {
        // Where a site sits in the menu bar, its name, its icon, its panel's size and whether the panel is kept on top change
        // how it is reached, labelled and framed, not the page; and saving one site re-applies every other one unchanged.
        // None of them reloads a page under the user.
        var asBefore = updated
        asBefore.menuBar = record.menuBar
        asBefore.displayName = record.displayName
        asBefore.iconStyle = record.iconStyle
        asBefore.symbolName = record.symbolName
        asBefore.panelSize = record.panelSize
        asBefore.keepOnTop = record.keepOnTop
        asBefore.panelTopLeft = record.panelTopLeft
        asBefore.panelOpen = record.panelOpen
        guard asBefore != record else {
            record = updated
            return
        }
        record = updated
        // `environment(id:)`, NOT `environment(selected:)`.
        //
        // This is a defect carried over from the pre-fork code and caught by a
        // test when it was ported: `environment(selected:)` RESOLVES — it falls
        // back to the declared default and then to the first — so it returns
        // nil only when the record has no environments at all. Written that
        // way, this branch was dead, and deleting the selected environment left
        // `selectedEnvironmentID` naming a row that no longer exists. The panel
        // would then show the resolved environment while the toolbar picker and
        // the persisted key both claimed the deleted one.
        if record.environment(id: selectedEnvironmentID) == nil {
            selectedEnvironmentID = record.environment(selected: nil)?.id
                ?? record.defaultEnvironmentID
        }
        releaseController()
        if isVisible || record.keepWarm == .always { warm() }
    }

    // MARK: - Resource reporting (ARCH §7.5)

    /// `isHolding` is this session's own answer to "am I keeping a web view
    /// alive". Without it an unattributable helper would be reported as zero,
    /// which is the direction of error that makes `.always` keep-warm look
    /// free.
    func refreshResourceUsage() {
        guard let processes else { return }
        processes.refresh()
        resourceUsage = processes.usage(for: record.id,
                                        isHolding: controller?.isWarm == true)
    }

    // MARK: - Chrome

    var windowTitle: String {
        environment.map { "\(record.displayName) — \($0.name)" } ?? record.displayName
    }

    var representedURL: URL? { environment?.url }

    /// The last theme colour and icon this web app showed, in this session's
    /// own defaults (`LuskoWebChrome.swift`).
    var chromeCache: LuskoWebChromeCache {
        LuskoWebChromeCache(defaults: defaults, recordID: record.id)
    }

    func zoomIn() -> Double { min(currentZoom + 0.1, 3.0) }
    func zoomOut() -> Double { max(currentZoom - 0.1, 0.5) }

    private var currentZoom: Double {
        (controller as? LuskoWebViewController)?.zoom ?? record.zoom
    }
}
