// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner's window, what the Schedule, WhatsApp files and Options screens show and change. Plain values: with nothing
// behind them they change only themselves (previews and tests); LuskoCleanerLive.swift puts the app's own services behind
// them. TEST-LINKED.

import Combine
import Foundation

@MainActor
final class LuskoCleanerSettings: ObservableObject {
    struct Schedule: Equatable {
        var frequency = CleanerSchedule.Frequency.off
        var hour = 9
        var minute = 0
        /// 1 is Sunday.
        var weekday = 1
        var notify = true
        var next: Date?
        var lastRun: Date?
        var lastFreed: Int64 = 0
        var lastFailed = 0
    }

    struct Options: Equatable {
        var looksInFiles = true
        /// 0 leaves screenshots out.
        var screenshotDays = CleanerPolicy.defaultScreenshotAgeDays
        var offersTrashedApps = true
        var inCommandBar = true
    }

    struct Access: Equatable {
        var fullDisk = true
        var folders = true
        var notifications = true
    }

    enum Ask { case fullDisk, folders, notifications }

    /// What saves a change and asks macOS for access.
    struct Live {
        var schedule: (Schedule) -> Void
        var options: (Options) -> Void
        var ask: (Ask) -> Void
    }

    @Published private(set) var schedule: Schedule
    @Published private(set) var options: Options
    @Published private(set) var access: Access
    var live: Live?

    init(schedule: Schedule = Schedule(), options: Options = Options(), access: Access = Access()) {
        self.schedule = schedule
        self.options = options
        self.access = access
        self.schedule.next = Self.next(schedule)
    }

    func change(schedule edit: (inout Schedule) -> Void) {
        var changed = schedule
        edit(&changed)
        guard changed != schedule else { return }
        changed.next = Self.next(changed)
        schedule = changed
        live?.schedule(changed)
    }

    func change(options edit: (inout Options) -> Void) {
        var changed = options
        edit(&changed)
        guard changed != options else { return }
        options = changed
        live?.options(changed)
    }

    func ask(_ access: Ask) { live?.ask(access) }

    /// What the services say now.
    func show(schedule: Schedule? = nil, options: Options? = nil, access: Access? = nil) {
        if let schedule, schedule != self.schedule { self.schedule = schedule }
        if let options, options != self.options { self.options = options }
        if let access, access != self.access { self.access = access }
    }

    private static func next(_ schedule: Schedule) -> Date? {
        CleanerSchedule.nextFireDate(after: Date(), frequency: schedule.frequency, hour: schedule.hour,
                                     minute: schedule.minute, weekday: schedule.weekday)
    }

    /// The jobs there is anything to say about: screenshots can be turned off.
    func listed(_ jobs: [LuskoCleanerJob]) -> [LuskoCleanerJob] {
        options.screenshotDays == 0 ? jobs.filter { $0 != .screenshots } : jobs
    }

    /// The jobs a full scan covers: what has a screen, less what the person turned off.
    func scanned(_ jobs: [LuskoCleanerJob]) -> Set<LuskoCleanerJob> {
        var jobs = Set(jobs)
        if !options.looksInFiles { jobs.subtract([.large, .duplicates, .photos, .installers, .projects]) }
        if options.screenshotDays == 0 { jobs.remove(.screenshots) }
        return jobs
    }
}

/// WhatsApp's files in Downloads: clear them out after a few days, or file them into a folder.
@MainActor
final class LuskoCleanerWhatsApp: ObservableObject {
    struct File: Identifiable, Equatable {
        let id: String
        let name: String
        let kind: WhatsAppDownloadCategory
        let date: Date
        let bytes: Int64
        /// Old enough, and of a kind the rules cover.
        let matches: Bool
        var ticked: Bool
        /// The person said to leave this one alone.
        var kept = false
    }

    struct Rules: Equatable {
        var on = false
        var kinds: Set<WhatsAppDownloadCategory> = WhatsAppDownloadSupport.defaultCategories
        var keepDays = 7
        var daily = false
        var notify = true
    }

    struct Filing: Equatable {
        struct Last: Equatable { var date: Date; var moved: Int; var repeats: Int }
        var on = false
        var folder = "~/Downloads/WhatsApp"
        var layout = WhatsAppOrganizerLayout.flat
        var delay = 5
        var repeated = WhatsAppDuplicateAction.trashNew
        var kinds = Set(WhatsAppDownloadCategory.allCases)
        var busy = false
        var canUndo = false
        var last: Last?
    }

    struct Moved: Equatable { var count: Int; var bytes: Int64; var failed: Int }

    enum Phase: Equatable { case looking, ready, moving, denied }
    enum Tab: Hashable, CaseIterable { case clearOut, file }
    enum Step: Equatable {
        case list
        /// Turning on "every day" while files already match: include them, or start with the next one.
        case asking
        case review(Set<String>)
        case result(Moved)
    }

    struct Live {
        var rules: (Rules) -> Void
        var filing: (Filing) -> Void
        /// Turns the daily check on; true lets it take the files already there.
        var startDaily: (Bool) -> Void
        var scan: () -> Void
        var tick: (Bool, String) -> Void
        var keep: (Bool, String) -> Void
        var tickByRules: () -> Void
        /// Exactly these files.
        var move: (Set<String>) -> Void
        var reveal: (String) -> Void
        var chooseFolder: () -> Void
        var fileNow: () -> Void
        var undoFiling: () -> Void
    }

    @Published private(set) var phase: Phase
    @Published private(set) var files: [File]
    @Published private(set) var rules: Rules
    @Published private(set) var filing: Filing
    @Published private(set) var nextCheck: Date?
    @Published private(set) var step: Step
    @Published var tab: Tab
    var live: Live?

    init(phase: Phase = .ready, files: [File] = [], rules: Rules = Rules(), filing: Filing = Filing(),
         nextCheck: Date? = nil, step: Step = .list, tab: Tab = .clearOut) {
        self.phase = phase
        self.files = files
        self.rules = rules
        self.filing = filing
        self.nextCheck = nextCheck
        self.step = step
        self.tab = tab
    }

    var going: [File] { files.filter { $0.ticked && !$0.kept } }
    /// What the rules would take today.
    var matching: [File] { files.filter { $0.matches && !$0.kept } }

    // MARK: Rules

    func change(rules edit: (inout Rules) -> Void) {
        var changed = rules
        edit(&changed)
        guard changed != rules else { return }
        if !changed.on { changed.daily = false }
        rules = changed
        step = .list
        live?.rules(changed)
        if changed.on, files.isEmpty { live?.scan() }
    }

    func change(filing edit: (inout Filing) -> Void) {
        var changed = filing
        edit(&changed)
        guard changed != filing else { return }
        filing = changed
        live?.filing(changed)
    }

    /// Files that match already are asked about first.
    func setDaily(_ on: Bool) {
        if !on { change { $0.daily = false } }
        else if matching.isEmpty { startDaily(includingExisting: false) }
        else { step = .asking }
    }

    func startDaily(includingExisting: Bool) {
        step = .list
        rules.daily = true
        live?.startDaily(includingExisting)
    }

    // MARK: Files

    func tick(_ on: Bool, _ id: String) {
        edit(id) { $0.ticked = on && !$0.kept }
        live?.tick(on, id)
    }

    func keep(_ on: Bool, _ id: String) {
        edit(id) { $0.kept = on; $0.ticked = !on && $0.matches }
        live?.keep(on, id)
    }

    func tickByRules() {
        for index in files.indices { files[index].ticked = files[index].matches && !files[index].kept }
        live?.tickByRules()
    }

    private func edit(_ id: String, _ change: (inout File) -> Void) {
        guard let index = files.firstIndex(where: { $0.id == id }) else { return }
        change(&files[index])
    }

    // MARK: Review

    func review() {
        let ids = Set(going.map(\.id))
        if !ids.isEmpty { step = .review(ids) }
    }

    var reviewed: [File] {
        guard case let .review(ids) = step else { return [] }
        return files.filter { ids.contains($0.id) }
    }

    func back() { step = .list }

    /// Coming to the page with nothing listed looks in Downloads again: something may have arrived since.
    func arrive() {
        if rules.on, phase == .ready, step == .list, files.isEmpty { live?.scan() }
    }

    /// Only what the review shows and is still ticked there.
    func move() {
        let chosen = reviewed.filter { $0.ticked && !$0.kept }
        guard !chosen.isEmpty else { return }
        guard let live else {
            files.removeAll { file in chosen.contains { $0.id == file.id } }
            step = .result(Moved(count: chosen.count, bytes: chosen.reduce(0) { $0 + $1.bytes }, failed: 0))
            return
        }
        phase = .moving
        live.move(Set(chosen.map(\.id)))
    }

    // MARK: What the services say now

    func show(phase: Phase, files: [File], moved: Moved? = nil) {
        if let moved, self.phase == .moving { step = .result(moved) }
        self.phase = phase
        if files != self.files { self.files = files }
    }

    func show(rules: Rules, filing: Filing, nextCheck: Date?) {
        if rules != self.rules { self.rules = rules }
        if filing != self.filing { self.filing = filing }
        if nextCheck != self.nextCheck { self.nextCheck = nextCheck }
    }
}

// MARK: - Folder and file-type rules

/// The four lists of the rules, and how an entry goes into or out of each. Pure.
enum LuskoCleanerRuleList: CaseIterable {
    case lookIn, leaveOut, onlyTypes, leaveTypes

    var path: WritableKeyPath<LuskoCleanerRules, [String]> {
        switch self {
        case .lookIn: return \.includeFolders
        case .leaveOut: return \.excludeFolders
        case .onlyTypes: return \.includeTypes
        case .leaveTypes: return \.excludeTypes
        }
    }

    var isFolders: Bool { self == .lookIn || self == .leaveOut }
    var isInclude: Bool { self == .lookIn || self == .onlyTypes }
    /// What an include list falls back to when the last entry goes: Home, or every type.
    var everything: String? { self == .lookIn ? "~" : self == .onlyTypes ? "*" : nil }

    /// Nil when there is nothing to add: empty, or already there.
    func adding(_ typed: String, to rules: LuskoCleanerRules) -> LuskoCleanerRules? {
        let entry = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !entry.isEmpty, !rules[keyPath: path].contains(where: { $0.caseInsensitiveCompare(entry) == .orderedSame }) else {
            return nil
        }
        var rules = rules
        // Naming one type means only that type, so "every type" makes way. Home stays: a folder can be outside it.
        if self == .onlyTypes { rules[keyPath: path].removeAll { $0 == "*" } }
        rules[keyPath: path].append(entry)
        return rules
    }

    func removing(_ entry: String, from rules: LuskoCleanerRules) -> LuskoCleanerRules {
        var rules = rules
        rules[keyPath: path].removeAll { $0 == entry }
        if rules[keyPath: path].isEmpty, let everything { rules[keyPath: path] = [everything] }
        return rules
    }

    /// Whether the entry is only standing in for "everything", so there is nothing to remove.
    func isDefault(_ entry: String, in rules: LuskoCleanerRules) -> Bool {
        entry == everything && rules[keyPath: path] == [entry]
    }
}
