// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner, what the screens use. `shared` is run by `LuskoCleanerEngine`. A store made with a sample holds the approved
// mockup's data instead, for drawing screens: it reads, moves and saves nothing on this Mac. TEST-LINKED.

import Combine
import Foundation

/// Which state of the mockup the sample store starts in, so every screen state can be built.
enum LuskoCleanerSample: CaseIterable, Sendable {
    case beforeScan, scanning, results, empty, needsAccess, cleaning
    /// Results, with each job carrying what its last cleanup did, one item left behind.
    case cleaned
    /// Results, after an Undo that brought back all but one item.
    case undone
    /// A scan that has finished Junk and App leftovers and is on the Trash.
    case partway
}

/// What the screens use.
///
/// `section` by job: junk is `loginItems`, `safeCaches`, `logs`, `developer` or `otherCaches`; leftovers the owner's
/// bundle identifier; duplicates and photos the group; screenshots the month (`2026-10`); projects the project's folder;
/// browsers the browser and its profile. Everything else is empty.
@MainActor
final class LuskoCleanerStore: ObservableObject {
    /// Nil for a sample store.
    private var engine: LuskoCleanerEngine?

    /// The real thing. The app's `shared` is made this way (`LuskoCleanerJunkAdapter.swift`).
    init(engine: LuskoCleanerEngine) {
        self.engine = engine
        engine.changed = { [weak self] in self?.mirror() }
        mirror()
    }

    private func mirror() {
        guard let engine else { return }
        jobs = engine.jobs
        disk = engine.disk
        passes = engine.passes
        undoResult = engine.undoResult
        rules = engine.rules
    }

    @Published private(set) var jobs: [LuskoCleanerJob: LuskoCleanerJobState] = [:]
    @Published private(set) var disk: (total: Int64, free: Int64)?
    /// Newest first.
    @Published private(set) var passes: [LuskoCleanerPass] = []
    @Published private(set) var undoResult: LuskoCleanupUndoResult?
    @Published private(set) var rules = LuskoCleanerRules()

    /// The rows each cleanup took off the screen, for Undo.
    private var undoable: [UUID: [LuskoCleanerItem]] = [:]
    /// Rows cleaned away, which a new scan must not bring back.
    private var gone: Set<String> = []

    init(sample: LuskoCleanerSample = .results) {
        disk = (total: 494_400_000_000, free: 41_700_000_000)
        for job in LuskoCleanerJob.allCases {
            var state = LuskoCleanerJobState()
            switch sample {
            case .beforeScan: break
            case .scanning:
                state.phase = .scanning
                state.progress = LuskoCleanerSampleData.progress[job]
            case .empty: state.phase = .ready
            case .partway where job != .junk && job != .leftovers: state.phase = .scanning
            case .results, .needsAccess, .cleaning, .cleaned, .undone, .partway:
                state.phase = .ready
                state.items = LuskoCleanerSampleData.items(job)
                if job == .large { state.skippedByRules = 3 }
            }
            if sample == .needsAccess, job == .backups { state = LuskoCleanerJobState(phase: .needsAccess) }
            if sample == .needsAccess, job == .docker {
                state = LuskoCleanerJobState(phase: .unavailable("Docker is not running."))
            }
            if sample == .cleaning, job == .junk { state.phase = .cleaning(done: 4, of: 12) }
            if sample == .cleaned {
                state.last = LuskoCleanerPassResult(
                    removed: 3, bytes: 1_240_000_000,
                    left: [.init(title: state.items.first?.title ?? job.rawValue,
                                 reason: "It changed since the scan, so it was left alone.")])
            }
            jobs[job] = state
        }
        guard sample != .beforeScan else { return }
        for (pass, items) in LuskoCleanerSampleData.passes() {
            passes.append(pass)
            undoable[pass.id] = items
        }
        if sample == .undone, let last = passes.first {
            undo(last.id)
            if let kept = undoResult?.restored.popLast() { undoResult?.kept = [.init(entry: kept, reason: .occupied)] }
        }
    }

    func scan(_ jobs: Set<LuskoCleanerJob>) {
        if let engine { return engine.scan(jobs) }
        undoResult = nil
        for job in jobs {
            let items = LuskoCleanerSampleData.items(job).filter { !gone.contains($0.id) }
            self.jobs[job] = LuskoCleanerJobState(phase: .ready, items: items, skippedByRules: job == .large ? 3 : 0)
        }
    }

    /// Ends every scan with what it has.
    func stop() {
        if let engine { return engine.stop() }
        let running = Set(jobs.filter { $0.value.phase == .scanning }.keys)
        scan(running)
        for job in running where LuskoCleanerSampleData.progress[job] != nil {
            jobs[job]?.notes = [LuskoCleanupStrings.enUS.stopped]
        }
    }

    /// A box that cannot be ticked is skipped, so one copy of a group always stays.
    func setTicked(_ on: Bool, ids: Set<String>, in job: LuskoCleanerJob) {
        if let engine { return engine.setTicked(on, ids: ids, in: job) }
        guard var items = jobs[job]?.items else { return }
        // The suggested copy goes last, so ticking a whole group leaves that one.
        let chosen = items.indices.filter { ids.contains(items[$0].id) }
        for index in chosen.filter({ !items[$0].marks.contains(.suggestedKeep) })
            + chosen.filter({ items[$0].marks.contains(.suggestedKeep) }) {
            if on, !items[index].canTick { continue }
            items[index].ticked = on
            Self.guardLastCopies(&items, job: job)
        }
        jobs[job]?.items = items
    }

    /// Without Full Disk Access: Finder empties the Trash. Only after the person confirmed.
    func emptyTrashUnseen() { engine?.emptyTrashUnseen() }

    /// Exactly what the review showed, from this job only.
    func clean(_ job: LuskoCleanerJob, reviewed ids: Set<String>) {
        if let engine { return engine.clean(job, reviewed: ids) }
        guard var state = jobs[job], state.phase == .ready else { return }
        var removed = state.items.filter { ids.contains($0.id) }
        var left: [LuskoCleanerPassResult.Left] = []
        if Self.isGrouped(job) {
            for group in Dictionary(grouping: state.items, by: \.section).values
            where group.allSatisfy({ ids.contains($0.id) }) {
                guard let keeper = group.first(where: { $0.marks.contains(.suggestedKeep) }) ?? group.first else { continue }
                removed.removeAll { $0.id == keeper.id }
                left.append(.init(title: keeper.title, reason: "The last copy stays."))
            }
        }
        guard !removed.isEmpty || !left.isEmpty else { return }
        let taken = Set(removed.map(\.id))
        state.items.removeAll { taken.contains($0.id) }
        gone.formUnion(taken)

        // A group of one is no longer a group; its row leaves with the pass and returns with Undo.
        var alone: [LuskoCleanerItem] = []
        if Self.isGrouped(job) {
            let counts = Dictionary(grouping: state.items, by: \.section).mapValues(\.count)
            alone = state.items.filter { counts[$0.section] == 1 }
            state.items.removeAll { counts[$0.section] == 1 }
        }

        let bytes = removed.reduce(Int64(0)) { $0 + $1.bytes }
        state.last = LuskoCleanerPassResult(removed: removed.count, bytes: bytes, left: left)
        jobs[job] = state
        undoResult = nil

        let freed = removed.filter(\.permanent).reduce(Int64(0)) { $0 + $1.bytes }
        if let now = disk { disk = (total: now.total, free: now.free + freed) }
        let kept = removed.filter { !$0.permanent }
        guard !kept.isEmpty else { return }
        let pass = LuskoCleanerPass(id: UUID(), date: Date(), job: job, count: kept.count,
                                    bytes: kept.reduce(0) { $0 + $1.bytes })
        passes.insert(pass, at: 0)
        // The moved rows come first: `pass.count` of them.
        undoable[pass.id] = kept + alone
    }

    func undo(_ pass: UUID) {
        if let engine { return engine.undo(pass) }
        guard let found = passes.first(where: { $0.id == pass }),
              let items = undoable.removeValue(forKey: pass) else { return }
        passes.removeAll { $0.id == pass }
        gone.subtract(items.map(\.id))
        if jobs[found.job]?.phase == .ready {
            var all = jobs[found.job]?.items ?? []
            let present = Set(all.map(\.id))
            all += items.filter { !present.contains($0.id) }.map {
                var item = $0
                item.ticked = false
                item.canTick = true
                return item
            }
            let order = Dictionary(uniqueKeysWithValues:
                LuskoCleanerSampleData.items(found.job).enumerated().map { ($1.id, $0) })
            all.sort { (order[$0.id] ?? .max) < (order[$1.id] ?? .max) }
            Self.guardLastCopies(&all, job: found.job)
            jobs[found.job]?.items = all
        }
        // Only the rows the pass moved; a group's lone survivor never left the disk.
        undoResult = LuskoCleanupUndoResult(restored: items.prefix(found.count).map {
            LuskoCleanupMoved(from: $0.path ?? $0.id, to: NSHomeDirectory() + "/.Trash/" + $0.title, bytes: $0.bytes)
        })
    }

    /// Refused entries and why. The rest are taken.
    func setRules(_ rules: LuskoCleanerRules) -> [String: String] {
        if let engine { return engine.setRules(rules) }
        var refused: [String: String] = [:]
        let home = NSHomeDirectory()
        let closed = [home + "/Library", "/Library", "/System", "/Applications"]
        for entry in rules.includeFolders {
            let path = entry.hasPrefix("~") ? home + entry.dropFirst() : entry
            if closed.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) {
                refused[entry] = "Cleaner never looks for files in this folder."
            }
        }
        var taken = rules
        taken.includeFolders.removeAll { refused[$0] != nil }
        self.rules = taken
        return refused
    }

    private static func isGrouped(_ job: LuskoCleanerJob) -> Bool { job == .duplicates || job == .photos }

    private static func guardLastCopies(_ items: inout [LuskoCleanerItem], job: LuskoCleanerJob) {
        guard isGrouped(job) else { return }
        let unticked = Dictionary(grouping: items.filter { !$0.ticked }, by: \.section).mapValues(\.count)
        for index in items.indices {
            items[index].canTick = items[index].ticked || unticked[items[index].section] != 1
        }
    }
}

/// The mockup's sample rows. Sizes are in decimal megabytes, as Finder counts.
private enum LuskoCleanerSampleData {
    private static func row(_ job: LuskoCleanerJob, _ title: String, _ folder: String, _ mb: Double, section: String = "",
                            name: String? = nil, id: String? = nil, days: Int? = nil,
                            marks: Set<LuskoCleanerItem.Mark> = [], ticked: Bool = false, permanent: Bool = false,
                            detail: String? = nil) -> LuskoCleanerItem {
        let shown = folder.isEmpty ? nil : folder + "/" + (name ?? title)
        let path = shown.map { $0.hasPrefix("~") ? NSHomeDirectory() + $0.dropFirst() : $0 }
        return LuskoCleanerItem(id: id ?? path ?? title, job: job, section: section, title: title,
                                detail: detail ?? folder, path: path, bytes: Int64((mb * 1_000_000).rounded()),
                                date: days.map { Date(timeIntervalSinceNow: Double(-$0) * 86_400) },
                                marks: marks, ticked: ticked, permanent: permanent)
    }

    static let progress: [LuskoCleanerJob: LuskoCleanerJobState.Progress] =
        [.large: .init(done: 182_340), .duplicates: .init(done: 312, of: 480), .photos: .init(done: 128, of: 412)]

    static func items(_ job: LuskoCleanerJob) -> [LuskoCleanerItem] {
        switch job {
        case .junk: return junk
        case .trash: return [row(.trash, "Trash", "~", 9840, name: ".Trash", permanent: true)]
        case .large: return large
        case .duplicates: return duplicates
        case .photos: return photos
        case .screenshots: return screenshots
        case .backups: return backups
        case .leftovers: return leftovers
        case .installers: return installers
        case .projects: return projects
        case .docker: return docker
        case .browsers: return browsers
        }
    }

    private static var junk: [LuskoCleanerItem] {
        let groups: [(String, Bool, String, [(String, String, Double)])] = [
            ("developer", true, "~/Library/Developer", [
                ("Xcode build products", "Xcode/DerivedData", 5840),
                ("iPhone debug symbols", "Xcode/iOS DeviceSupport", 4310),
                ("Simulator caches", "CoreSimulator/Caches", 1220),
                ("Apple Watch debug symbols", "Xcode/watchOS DeviceSupport", 640),
                ("Xcode documentation cache", "Xcode/DocumentationCache", 318)]),
            ("safeCaches", true, "~/Library/Caches", [
                ("Google Chrome", "Google", 2410), ("Homebrew downloads", "Homebrew", 1860),
                ("Slack", "com.tinyspeck.slackmacgap", 734),
                ("Visual Studio Code updates", "com.microsoft.VSCode.ShipIt", 612), ("Yarn", "Yarn", 388),
                ("pip", "pip", 214), ("Docker Desktop", "com.docker.docker", 148), ("Zoom", "us.zoom.xos", 96),
                ("node-gyp", "node-gyp", 61), ("Raycast", "com.raycast.macos", 57), ("TypeScript", "typescript", 43)]),
            ("logs", true, "~/Library/Logs", [
                ("JetBrains", "JetBrains", 171), ("Crash reports", "DiagnosticReports", 118), ("Zoom", "zoom.us", 64),
                ("Simulator", "CoreSimulator", 37), ("Homebrew", "Homebrew", 22)]),
            ("loginItems", true, "~/Library/LaunchAgents", [
                ("com.skype.skypeupdate", "com.skype.skypeupdate.plist", 0.004),
                ("com.evernote.EvernoteHelper", "com.evernote.EvernoteHelper.plist", 0.004),
                ("com.loom.updater", "com.loom.updater.plist", 0.004)]),
            ("otherCaches", false, "~/Library/Caches", [
                ("Playwright browsers", "ms-playwright", 1620), ("Apple Music", "com.apple.Music", 1410),
                ("Brave", "BraveSoftware", 540), ("Maps tiles", "GeoServices", 212),
                ("Xcode Python", "com.apple.python", 88)])]
        return groups.flatMap { section, safe, root, rows in
            rows.map { row(.junk, $0.0, root, $0.2, section: section, name: $0.1, ticked: safe) }
        }
    }

    private static var leftovers: [LuskoCleanerItem] {
        let apps: [(String, String, [(String, Double)])] = [
            ("Skype", "com.skype.skype", [("Application Support", 1120), ("Caches", 64), ("Preferences", 0.012)]),
            ("Evernote", "com.evernote.Evernote",
             [("Containers", 612), ("Saved Application State", 1.2), ("HTTPStorages", 4.1)]),
            ("Postman", "com.postmanlabs.mac", [("Application Support", 388), ("Caches", 24), ("Logs", 3.4)]),
            ("Loom", "com.loom.desktop", [("Application Support", 217), ("Preferences", 0.008)]),
            ("TablePlus", "com.tinyapp.TablePlus",
             [("Application Support", 88), ("WebKit", 7.5), ("Preferences", 0.012)]),
            ("Alfred", "com.runningwithcrayons.Alfred", [("Application Support", 41), ("Caches", 2.2)])]
        return apps.flatMap { app, bundle, parts in
            parts.map {
                row(.leftovers, app, "~/Library/" + $0.0, $0.1, section: bundle, name: bundle, detail: $0.0)
            }
        }
    }

    private static var large: [LuskoCleanerItem] {
        let files: [(String, String, Double, Int, Bool)] = [
            ("wedding-4k-master.mov", "~/Movies", 14_800, 412, false),
            ("vm-backup-sonoma.tar", "~/Backups", 12_200, 388, false),
            ("qwen3-14b-q4.gguf", "~/Models", 9000, 62, false),
            ("drone-footage-lake.mov", "~/Movies/Drone", 8900, 533, false),
            ("Windows11_ARM64.iso", "~/Downloads", 6700, 301, false),
            ("kids-soccer-final.mov", "~/Movies", 5100, 41, true),
            ("lightroom-export-2023.zip", "~/Pictures", 4400, 905, false),
            ("DaVinci_Resolve_19.zip", "~/Downloads", 3200, 244, false),
            ("podcast-ep12-session.aif", "~/Music", 2600, 198, false),
            ("house-scan.zip", "~/Documents/House", 1300, 820, true),
            ("screen-recording-onboarding.mov", "~/Desktop", 740, 233, false),
            ("tax-scans-2021.pdf", "~/Documents/Taxes", 162, 1288, true)]
        return files.map { row(.large, $0.0, $0.1, $0.2, days: $0.3, marks: $0.4 ? [.synced] : []) }
    }

    /// The first folder of each group is the copy suggested to keep.
    private static var duplicates: [LuskoCleanerItem] {
        let groups: [(String, Double, [(String, Int, Bool)])] = [
            ("family-trip-2024.mov", 1840,
             [("~/Movies", 96, false), ("~/Desktop/Old", 402, false), ("~/Downloads", 540, false)]),
            ("Backup Photos.zip", 1120, [("~/Documents/Archive", 210, true), ("~/Downloads", 611, false)]),
            ("design-assets.zip", 486,
             [("~/Documents/Work/Brand", 33, true), ("~/Downloads", 188, false), ("~/Desktop", 190, false)]),
            ("keynote-final.key", 212, [("~/Documents/Talks", 74, false), ("~/Desktop/Old", 402, false)]),
            ("IMG_4471.mov", 164, [("~/Pictures/2024", 130, false), ("~/Downloads", 377, false)]),
            // The mockup's third template is a shared-blocks copy, which frees nothing; it is not listed here.
            ("invoice-templates.zip", 38, [("~/Documents/Templates", 12, false), ("~/Downloads", 95, false)]),
            ("house-plans.pdf", 22, [("~/Documents/House", 260, true), ("~/Downloads", 415, false)]),
            ("ringtone-master.m4a", 4, [("~/Music", 640, false), ("~/Downloads", 702, false)])]
        return groups.enumerated().flatMap { group, entry in
            entry.2.enumerated().map { copy, file in
                var marks: Set<LuskoCleanerItem.Mark> = file.2 ? [.synced] : []
                if copy == 0 { marks.insert(.suggestedKeep) }
                return row(.duplicates, entry.0, file.0, entry.1, section: "d\(group)", days: file.1, marks: marks)
            }
        }
    }

    /// The first photo of each group is the one suggested to keep; `date` is when it was taken.
    private static var photos: [LuskoCleanerItem] {
        let groups: [(String, Int, [(String, Double)])] = [
            ("Beach", 194, [("dog0", 11.8), ("dog1", 12.1), ("dog0b", 11.4), ("dog2", 9.2)]),
            ("Birthday", 110, [("cake0", 10.6), ("cake1", 10.9), ("cake0b", 10.2)]),
            ("Lake", 145, [("lake0", 13.4), ("lake0b", 13.1), ("lake0c", 13.2)]),
            ("Bike", 230, [("bike0", 12.7), ("bike0b", 12.5)]),
            ("Dinner", 68, [("food0", 9.8), ("food0b", 9.6)])]
        return groups.flatMap { group, days, shots in
            shots.enumerated().map { index, shot in
                row(.photos, shot.0 + ".jpg", "~/Pictures/2026", shot.1, section: group, days: days,
                    marks: index == 0 ? [.suggestedKeep] : [])
            }
        }
    }

    private static var screenshots: [LuskoCleanerItem] {
        let months: [(String, Int, [Int])] = [
            ("2026-10", 56, [28, 27, 27, 22, 19, 14, 9, 9, 3]),
            ("2026-09", 86, [30, 24, 18, 18, 11, 6, 2]),
            ("2026-08", 117, [29, 21, 20, 13, 5, 1])]
        let sizes = [1.8, 3.4, 0.9, 2.6, 5.1, 1.2, 4.3]
        var rows: [LuskoCleanerItem] = []
        for (month, start, days) in months {
            for day in days {
                let number = rows.count
                rows.append(row(.screenshots, "Screenshot", "~/Desktop", sizes[number % sizes.count], section: month,
                                name: "Screenshot \(month)-\(day) \(number).png", days: start + 30 - day))
            }
        }
        return rows
    }

    private static var backups: [LuskoCleanerItem] {
        let devices: [(String, String, Double, Int)] = [
            ("iPhone 17 Pro", "sample-iphone-17", 38_400, 23), ("iPhone 14", "sample-iphone-14", 27_900, 1019),
            ("iPad Air", "sample-ipad-air", 11_600, 1223)]
        return devices.map {
            row(.backups, $0.0, "~/Library/Application Support/MobileSync/Backup", $0.2, name: $0.1, days: $0.3)
        }
    }

    private static var installers: [LuskoCleanerItem] {
        let files: [(String, Double, Int)] = [
            ("Docker.dmg", 690, 201), ("Xcode_16.xip", 3100, 340), ("old-installer.dmg", 418, 569),
            ("GoogleChrome.pkg", 214, 45)]
        return files.map { row(.installers, $0.0, "~/Downloads", $0.1, days: $0.2) }
    }

    /// As the finder writes them: the project's folder is the section, and is in the title too.
    private static var projects: [LuskoCleanerItem] {
        let folders: [(String, String, Double, Int)] = [
            ("shop-web", "node_modules", 840, 96), ("shop-web", ".next", 310, 96), ("MacTool", ".build", 1960, 4),
            ("parser", "target", 2430, 210)]
        return folders.map {
            row(.projects, $0.0 + "/" + $0.1, "~/Developer/" + $0.0, $0.2, section: "~/Developer/" + $0.0, name: $0.1, days: $0.3,
                marks: $0.3 < 14 ? [.recentlyUsed] : [], detail: "~/Developer/" + $0.0 + "/" + $0.1)
        }
    }

    private static var docker: [LuskoCleanerItem] {
        let images: [(String, String, Double, Int, Bool)] = [
            ("node:20-bookworm", "9f1c2a7d4e05", 1100, 92, false), ("postgres:15", "3b9c0a1d2e4f", 432, 180, false),
            ("myapp:dev", "c0ffee12ab34", 780, 12, true)]
        return images.map {
            row(.docker, $0.0 + " · " + $0.1, "", $0.2, id: "docker:sha256:" + $0.1, days: $0.3, marks: $0.4 ? [.builtHere] : [],
                permanent: true, detail: $0.0)
        }
    }

    /// Chrome is closed, Firefox (whose history has no size of its own) too, and Safari is open.
    private static var browsers: [LuskoCleanerItem] {
        let data: [(String, String, String, String, String, Double, String)] = [
            ("Chrome", "com.google.Chrome", "Default", "History", "history", 84, ""),
            ("Chrome", "com.google.Chrome", "Default", "Tracking cookies", "cookies", 0, "Cookies: 38"),
            ("Chrome", "com.google.Chrome", "Profile 1", "History", "history", 12, ""),
            ("Firefox", "org.mozilla.firefox", "x7k2.default-release", "History", "history", 0, ""),
            ("Firefox", "org.mozilla.firefox", "x7k2.default-release", "Tracking cookies", "cookies", 0, "Cookies: 9"),
            ("Safari", "com.apple.Safari", "", "History", "history", 42, "Quit Safari first")]
        return data.map { name, bundle, profile, label, part, size, detail in
            let section = profile.isEmpty ? name : "\(name) (\(profile))"
            var item = row(.browsers, section + " · " + label, "", size, section: section, id: "browser:\(bundle)/\(profile)/\(part)",
                           permanent: true, detail: detail)
            item.canTick = !detail.hasPrefix("Quit")
            return item
        }
    }

    /// Earlier cleanups for the Undo list, newest first. Their rows are not in the current results.
    static func passes() -> [(LuskoCleanerPass, [LuskoCleanerItem])] {
        let earlier: [(Int, [LuskoCleanerItem])] = [
            (0, [row(.junk, "Figma", "~/Library/Caches", 2900, section: "safeCaches", name: "com.figma.Desktop"),
                 row(.junk, "Spotify", "~/Library/Caches", 1200, section: "safeCaches", name: "com.spotify.client")]),
            (6, [row(.large, "old-render.mov", "~/Movies", 7400)]),
            (21, [row(.screenshots, "Screenshot", "~/Desktop", 2.2, section: "2026-07", name: "Screenshot 07-30.png"),
                  row(.screenshots, "Screenshot", "~/Desktop", 1.4, section: "2026-07", name: "Screenshot 07-12.png")])]
        return earlier.map { days, items in
            (LuskoCleanerPass(id: UUID(), date: Date(timeIntervalSinceNow: Double(-days) * 86_400), job: items[0].job,
                              count: items.count, bytes: items.reduce(0) { $0 + $1.bytes }), items)
        }
    }
}
