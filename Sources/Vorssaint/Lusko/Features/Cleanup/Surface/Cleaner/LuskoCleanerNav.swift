// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner's window, where the person is: which screen, and for each job whether it shows its list, the review of what is
// about to go, or what the last cleanup did. The review is the only door to `clean`. TEST-LINKED.

import Combine
import Foundation

@MainActor
final class LuskoCleanerNav: ObservableObject {
    enum Step: Equatable {
        case list
        /// The rows shown for a last look, by id. Unticking one keeps it on the screen, so it can be ticked again.
        case review(Set<String>)
        case result
    }

    @Published private(set) var route: LuskoCleanerRoute
    @Published private(set) var steps: [LuskoCleanerJob: Step] = [:]
    /// The rules now look in more places than the last scan did.
    @Published var rulesWantScan = false
    /// The open category of Junk and the open group of Duplicates.
    @Published var junkSection: String?
    /// The photo shown large over the list.
    @Published var viewing: LuskoCleanerItem?
    @Published var duplicateGroup: String?
    @Published var largeFilter = LuskoCleanerLargeFilter.all
    /// A short word about what a click did not do: "The last copy stays".
    @Published private(set) var toast: String?

    /// What the Trash held when the last cleanup began.
    private var trashBefore: Int64 = 0
    /// The cleanups there were when this last measured the Trash. Another one, or an Undo, changes what it holds.
    private var trashMeasured: [UUID]?

    init(route: LuskoCleanerRoute = .overview, steps: [LuskoCleanerJob: Step] = [:]) {
        self.route = route
        self.steps = steps
    }

    func step(_ job: LuskoCleanerJob) -> Step { steps[job] ?? .list }

    /// Coming to a job shows its list, unless it is being cleaned.
    func go(_ route: LuskoCleanerRoute, store: LuskoCleanerStore) {
        if case let .job(job) = route {
            if case .cleaning = store.jobs[job]?.phase {} else { steps[job] = nil }
            // What is about to be erased for good is measured, not worked out.
            if job == .trash, store.jobs[job]?.phase == .ready, let trashMeasured, trashMeasured != store.passes.map(\.id) {
                scan([.trash], store: store)
            }
        }
        self.route = route
    }

    func scan(_ jobs: Set<LuskoCleanerJob>, store: LuskoCleanerStore) {
        for job in jobs { steps[job] = nil }
        // Reading one job again is not the scan new rules wait for.
        if jobs.count > 1 { rulesWantScan = false }
        if jobs.contains(.trash) { trashMeasured = store.passes.map(\.id) }
        store.scan(jobs)
    }

    // MARK: Review

    /// The ticked rows of a job, or the ones given. Nothing to show means no review.
    func review(_ job: LuskoCleanerJob, only ids: Set<String>? = nil, store: LuskoCleanerStore) {
        // The Trash is one thing, all of it or none, so opening its review is what ticks it.
        if job == .trash { store.setTicked(true, ids: Set((store.jobs[job]?.items ?? []).map(\.id)), in: job) }
        let shown = ids ?? Set((store.jobs[job]?.items ?? []).filter(\.ticked).map(\.id))
        guard store.jobs[job]?.phase == .ready, !shown.isEmpty else { return }
        steps[job] = .review(shown)
        route = .job(job)
    }

    func back(_ job: LuskoCleanerJob) { steps[job] = nil }

    /// The rows of the open review, in the store's order.
    func reviewed(_ job: LuskoCleanerJob, store: LuskoCleanerStore) -> [LuskoCleanerItem] {
        guard case let .review(ids) = step(job) else { return [] }
        return (store.jobs[job]?.items ?? []).filter { ids.contains($0.id) }
    }

    /// Only what the review shows and is still ticked there. The store must leave `.ready` before `clean` returns, or
    /// have the new result by then, so the screen never shows an older one.
    func clean(_ job: LuskoCleanerJob, store: LuskoCleanerStore) {
        let going = reviewed(job, store: store).filter(\.ticked)
        guard !going.isEmpty else { return }
        trashBefore = LuskoCleanerFacts.bytes(.trash, store.jobs)
        steps[job] = .result
        store.clean(job, reviewed: Set(going.map(\.id)))
    }

    // MARK: Ticks

    /// Ticks a copy or a photo, or says why the last one stays.
    func tick(_ on: Bool, _ item: LuskoCleanerItem, store: LuskoCleanerStore, lastStays: String) {
        if on, !item.canTick { say(lastStays) } else { store.setTicked(on, ids: [item.id], in: item.job) }
    }

    /// Ticks every copy but the one to keep, whatever was ticked before.
    func tickExtras(_ groups: [LuskoCleanerGroup], in job: LuskoCleanerJob, store: LuskoCleanerStore) {
        let keepers = Set(groups.compactMap { $0.keeper?.id })
        store.setTicked(false, ids: keepers, in: job)
        store.setTicked(true, ids: Set(groups.flatMap(\.items).map(\.id)).subtracting(keepers), in: job)
    }

    func say(_ line: String) {
        toast = line
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.4))
            if self?.toast == line { self?.toast = nil }
        }
    }

    /// What the Trash holds after a cleanup: as measured, or as it was plus what just went in, until it is measured again.
    func trash(after result: LuskoCleanerPassResult, store: LuskoCleanerStore) -> Int64 {
        max(LuskoCleanerFacts.bytes(.trash, store.jobs), trashBefore + result.bytes)
    }
}
