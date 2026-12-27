// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner's window, every state of the approved mockup by name, from sample data, for `--preview-cleaner <state>` and for
// Tools/lusko-cleaner-render.sh. Developer builds only.

#if VORSSAINT_DEVELOPMENT

import Foundation

@MainActor
struct LuskoCleanerPreview {
    let store: LuskoCleanerStore
    let nav: LuskoCleanerNav
    let settings: LuskoCleanerSettings
    let whatsApp: LuskoCleanerWhatsApp

    static let names = [
        "overview-before", "overview-scanning", "overview", "overview-clean", "overview-empty",
        "junk-before", "junk-scanning", "junk", "junk-review", "junk-moving", "junk-done", "junk-empty",
        "trash-before", "trash", "trash-review", "trash-done", "trash-empty",
        "large-before", "large-scanning", "large", "large-review", "large-done", "large-partial",
        "duplicates-before", "duplicates", "duplicates-review", "duplicates-done",
        "photos-before", "photos", "photos-review", "photos-done",
        "screenshots-before", "screenshots", "screenshots-review", "screenshots-done", "screenshots-off",
        "backups-before", "backups", "backups-review", "backups-done", "backups-locked", "backups-empty",
        "leftovers-before", "leftovers", "leftovers-review", "leftovers-done",
        "installers-before", "installers", "installers-review", "installers-done",
        "projects-before", "projects", "projects-review", "projects-done", "projects-empty",
        "docker-before", "docker", "docker-review", "docker-done", "docker-locked",
        "browsers-before", "browsers", "browsers-review", "browsers-done",
        "schedule", "schedule-daily", "schedule-off",
        "whatsapp-off", "whatsapp", "whatsapp-ask", "whatsapp-review", "whatsapp-done", "whatsapp-file",
        "options", "options-locked", "options-rules",
        "undo", "undo-done", "undo-partial", "undo-empty", "uninstall",
        "startup", "diskusage"
    ]

    init(_ name: String) {
        let parts = name.split(separator: "-").map(String.init)
        let state = parts.dropFirst().joined(separator: "-")
        let job = LuskoCleanerJob(rawValue: parts.first ?? "")

        var sample = LuskoCleanerSample.results
        switch state {
        case "before": sample = .beforeScan
        case "scanning": sample = parts.first == "overview" ? .partway : .scanning
        case "empty": sample = parts.first == "undo" ? .beforeScan : .empty
        case "locked": sample = job == .backups || job == .docker ? .needsAccess : .results
        case "moving": sample = .cleaning
        case "partial": sample = job == nil ? .undone : .cleaned
        default: break
        }
        store = LuskoCleanerStore(sample: sample)

        var schedule = LuskoCleanerSettings.Schedule(frequency: .weekly, lastRun: Self.lastSunday, lastFreed: 3_200_000_000)
        if name == "schedule-daily" { schedule.frequency = .daily }
        if name == "schedule-off" { schedule.frequency = .off }
        settings = LuskoCleanerSettings(
            schedule: schedule,
            options: .init(screenshotDays: name == "screenshots-off" ? 0 : 30),
            access: name == "options-locked" ? .init(fullDisk: false, folders: true, notifications: false) : .init())

        let on = job == nil && parts.first == "whatsapp" && state != "off"
        whatsApp = LuskoCleanerWhatsApp(
            files: on ? Self.downloads : [], rules: .init(on: on, daily: false),
            filing: .init(on: state == "file", canUndo: true, last: .init(date: Date(timeIntervalSinceNow: -86_400), moved: 12, repeats: 2)),
            nextCheck: Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date(timeIntervalSinceNow: 86_400)),
            step: state == "ask" ? .asking : .list, tab: state == "file" ? .file : .clearOut)

        let route: LuskoCleanerRoute
        switch parts.first {
        case "schedule": route = .schedule
        case "whatsapp": route = .whatsApp
        case "options": route = .options
        case "undo": route = .undo
        case "uninstall": route = .uninstall(nil)
        case "startup": route = .startup
        case "diskusage": route = .diskUsage
        default: route = job.map { .job($0) } ?? .overview
        }
        nav = LuskoCleanerNav(route: route, steps: job != nil && state == "partial" ? [job ?? .junk: .result] : [:])

        // One cleanup less, so part of the Trash is not Lusko's.
        if job == .trash, state != "done", store.passes.count > 1 { store.undo(store.passes[1].id) }
        if let job, ["", "review", "done"].contains(state) { tick(job) }
        if let job, ["review", "done"].contains(state) { nav.review(job, store: store) }
        if let job, state == "done" { nav.clean(job, store: store) }
        if name == "overview-clean" {
            nav.review(.junk, store: store)
            nav.clean(.junk, store: store)
            nav.go(.overview, store: store)
        }
        if name == "whatsapp-review" || name == "whatsapp-done" { whatsApp.review() }
        if name == "whatsapp-done" { whatsApp.move() }
        if name == "undo-done", let last = store.passes.first { store.undo(last.id) }
        if name == "options-rules" {
            _ = store.setRules(.init(includeFolders: ["~", "/Volumes/Media"], excludeFolders: ["~/Work", "*backup*"],
                                     includeTypes: ["*"], excludeTypes: ["iso", "vmdk"]))
            nav.rulesWantScan = true
        }
    }

    /// What the mockup's shots have ticked.
    private func tick(_ job: LuskoCleanerJob) {
        let items = store.jobs[job]?.items ?? []
        func ids(_ places: [Int]) -> Set<String> { Set(places.filter(items.indices.contains).map { items[$0].id }) }
        switch job {
        case .large: store.setTicked(true, ids: ids([4, 5, 6]), in: job)
        case .duplicates: nav.tickExtras(LuskoCleanerFacts.groups(items), in: job, store: store)
        case .photos: store.setTicked(true, ids: ids([1, 2, 3]), in: job)
        case .screenshots: store.setTicked(true, ids: Set(items.filter { $0.section != "2026-10" }.map(\.id)), in: job)
        case .backups: store.setTicked(true, ids: ids([1]), in: job)
        case .leftovers:
            let apps = LuskoCleanerFacts.groups(items).prefix(4).flatMap(\.items)
            store.setTicked(true, ids: Set(apps.map(\.id)), in: job)
        case .installers: store.setTicked(true, ids: Set(items.map(\.id)), in: job)
        case .projects: store.setTicked(true, ids: Set(LuskoCleanerProject.quiet(items).map(\.id)), in: job)
        case .docker: store.setTicked(true, ids: ids([0, 1]), in: job)
        case .browsers: store.setTicked(true, ids: ids([0, 1, 4]), in: job)
        default: break
        }
    }

    private static var lastSunday: Date {
        let now = Date()
        return Calendar.current.nextDate(after: now, matching: DateComponents(hour: 9, weekday: 1), matchingPolicy: .nextTime,
                                         direction: .backward) ?? now
    }

    private static var downloads: [LuskoCleanerWhatsApp.File] {
        let files: [(String, WhatsAppDownloadCategory, Int, Double, Bool)] = [
            ("IMG-20261223-WA0002.jpg", .image, 2, 5.6, false), ("Boarding pass.pdf", .document, 2, 0.4, false),
            ("VID-20261202-WA0007.mp4", .video, 23, 148, true), ("VID-20261130-WA0012.mp4", .video, 25, 96, true),
            ("IMG-20261128-WA0031.jpg", .image, 27, 4.2, true), ("IMG-20261128-WA0032.jpg", .image, 27, 3.9, true),
            ("PTT-20261126-WA0003.opus", .audio, 29, 1.1, true), ("Lease draft.pdf", .document, 31, 2.4, false),
            ("Team photos.zip", .archive, 34, 212, false)]
        return files.map {
            .init(id: $0.0, name: $0.0, kind: $0.1, date: Date(timeIntervalSinceNow: Double(-$0.2) * 86_400),
                  bytes: Int64($0.3 * 1_000_000), matches: $0.4, ticked: $0.4)
        }
    }
}

#endif
