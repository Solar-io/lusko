// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Time Zones: the state behind the panel and the settings page, and every decision they make. TEST-LINKED: the clock,
// this Mac's zone, the locale and the preferences are all handed in, so a test sets the moment and reads the rows.
//
// One idea runs through it: every row shows the same moment. That moment is now, or the one typed in the field
// ("3pm berlin"), moved by the slider.

import Combine
import Foundation

@MainActor
final class LuskoTimeZonesModel: ObservableObject {
    enum Page: Hashable, CaseIterable { case clocks, meeting }

    static let scrubStep = 15
    static let scrubLimit = 24 * 60

    @Published private(set) var settings: LuskoTimeZonesSettings
    /// The real time, moved on by the live half each minute.
    @Published private(set) var now: Date
    @Published private(set) var home: TimeZone
    @Published var page: Page = .clocks {
        didSet {
            // Opened after the shared hours of today are over: tomorrow is the day that can still help.
            guard page == .meeting, oldValue != .meeting, pickedStart == nil, isMeetingDay(now),
                  meeting.answer == .passed else { return }
            moveMeetingDay(byDays: 1)
        }
    }
    @Published var isEditing = false

    /// What is in the field. A new text starts again from its own moment.
    @Published var text = "" {
        didSet {
            guard text != oldValue else { return }
            scrubMinutes = 0
            showsSecond = false
            query = LuskoTimeQuery.parse(text, now: now, home: home)
        }
    }
    @Published private(set) var query: LuskoTimeQuery?
    /// For a time that happens twice: show the second one.
    @Published var showsSecond = false
    /// Minutes the slider has moved the clocks, a whole number of steps.
    @Published private(set) var scrubMinutes = 0

    @Published private(set) var meetingDay: Date
    @Published private var pickedStart: Date?
    @Published private(set) var leftOut: Set<String> = []

    private let defaults: UserDefaults
    private(set) var format: LuskoClockFormat
    private var plan: (key: PlanKey, plan: LuskoMeetingPlan)?

    init(defaults: UserDefaults = .standard, now: Date = Date(), home: TimeZone = .current, locale: Locale = .current) {
        self.defaults = defaults
        self.now = now
        self.home = home
        settings = .read(defaults)
        format = LuskoClockFormat(locale: locale)
        meetingDay = now
    }

    // MARK: Time passing

    /// The clock moved, or the Mac woke, travelled or changed its language.
    func update(now: Date, home: TimeZone? = nil, locale: Locale? = nil) {
        let zoneChanged = home != nil && home != self.home
        if let locale { format = LuskoClockFormat(locale: locale) }
        if let home, zoneChanged { self.home = home }
        // "Today" in the finder follows midnight; a day someone chose stays.
        let calendar = LuskoClockTimes.calendar(self.home)
        let wasToday = calendar.isDate(meetingDay, inSameDayAs: self.now)
        if self.now != now { self.now = now }
        if wasToday, !calendar.isDate(meetingDay, inSameDayAs: now) { meetingDay = now }
        if zoneChanged || query != nil {
            let fresh = LuskoTimeQuery.parse(text, now: now, home: self.home)
            if fresh != query { query = fresh }
        }
    }

    /// The preferences changed from outside: a settings backup came in.
    func reload() {
        let fresh = LuskoTimeZonesSettings.read(defaults)
        if fresh != settings { settings = fresh }
    }

    /// The panel opens on the clocks as they are now, whatever was left in it.
    func reset() {
        text = ""
        scrubMinutes = 0
        isEditing = false
        page = .clocks
        meetingDay = now
        pickedStart = nil
    }

    // MARK: Cities

    var isFull: Bool { settings.cities.count >= LuskoTimeZonesSettings.maxCities }

    func isPinned(_ city: LuskoCity) -> Bool { settings.cities.contains(city) }

    @discardableResult
    func add(_ city: LuskoCity) -> Bool {
        guard !isFull, !isPinned(city) else { return false }
        change { $0.cities.append(city) }
        return true
    }

    func remove(_ city: LuskoCity) {
        change { $0.cities.removeAll { $0 == city } }
        leftOut.remove(city.id)
    }

    /// Moves a city `by` places: -1 is up. Past either end nothing happens.
    func move(_ city: LuskoCity, by places: Int) {
        guard let index = settings.cities.firstIndex(of: city),
              settings.cities.indices.contains(index + places) else { return }
        change { $0.cities.swapAt(index, index + places) }
    }

    func change(_ edit: (inout LuskoTimeZonesSettings) -> Void) {
        var fresh = settings
        edit(&fresh)
        guard fresh != settings else { return }
        settings = fresh
        fresh.write(to: defaults)
    }

    /// Cities to offer for what was typed, when it is not a time.
    var matches: [LuskoCity] {
        query == nil ? LuskoCityIndex.search(text) : []
    }

    /// Cities to start with, never the one this Mac is in.
    var suggestions: [LuskoCity] {
        ["New York", "London", "Berlin", "Tokyo", "Kolkata", "San Francisco", "Sydney"]
            .compactMap { LuskoCityIndex.match($0) }
            .filter { $0.zoneID != home.identifier && !isPinned($0) }
            .prefix(6).map { $0 }
    }

    // MARK: Clocks

    /// This Mac's own city.
    var here: LuskoCity { LuskoCityIndex.city(forZone: home.identifier) }

    /// Is this pinned city the one for this Mac's zone? Then there is no separate row for it.
    private var pinnedHere: LuskoCity? {
        settings.cities.first { $0 == here } ?? settings.cities.first { $0.zoneID == here.zoneID }
    }

    /// The moment the field asks for, before the slider. Nil when it asks for none.
    var askedMoment: Date? {
        guard let query, query.unknownPlace == nil else { return nil }
        if showsSecond, case .twice(_, let second) = query.local { return second }
        return query.local.date
    }

    /// The moment every row shows.
    var reference: Date { (askedMoment ?? now).addingTimeInterval(Double(scrubMinutes) * 60) }

    var isNow: Bool { reference == now && query == nil }

    /// This Mac first, then a city that was asked about and is not pinned, then the pinned ones in order.
    var rowCities: [LuskoCity] {
        var cities = pinnedHere == nil ? [here] : []
        for asked in [query?.city, query?.target].compactMap({ $0 })
        where !isPinned(asked) && !cities.contains(asked) {
            cities.append(asked)
        }
        return cities + settings.cities
    }

    var rows: [LuskoClockRow] {
        let reference = reference
        let hereCity = pinnedHere ?? here
        return rowCities.map {
            LuskoClockRow(city: $0, isHere: $0 == hereCity, at: reference, now: now, home: home,
                          hours: settings.hours, format: format)
        }
    }

    // MARK: Slider

    func scrub(to minutes: Int) {
        let step = Self.scrubStep
        let whole = Int((Double(minutes) / Double(step)).rounded()) * step
        let clamped = min(max(whole, -Self.scrubLimit), Self.scrubLimit)
        if clamped != scrubMinutes { scrubMinutes = clamped }
    }

    func scrub(bySteps steps: Int) { scrub(to: scrubMinutes + steps * Self.scrubStep) }

    /// The Now button: the slider back to the middle and the typed time gone.
    func backToNow() {
        text = ""
        scrub(to: 0)
    }

    // MARK: Finding a time

    /// Who the finder can compare: this Mac and every pinned city.
    var people: [LuskoCity] { (pinnedHere == nil ? [here] : []) + settings.cities }

    var participants: [LuskoCity] { people.filter { !leftOut.contains($0.id) } }

    func toggle(_ city: LuskoCity) {
        if leftOut.remove(city.id) == nil { leftOut.insert(city.id) }
        pickedStart = nil
    }

    func chooseMeetingDay(_ day: Date) {
        let calendar = LuskoClockTimes.calendar(home)
        // Days gone by have nothing left to offer.
        meetingDay = max(day, calendar.startOfDay(for: now))
        pickedStart = nil
    }

    func moveMeetingDay(byDays days: Int) {
        let calendar = LuskoClockTimes.calendar(home)
        guard let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: meetingDay),
              let day = calendar.date(byAdding: .day, value: days, to: noon) else { return }
        chooseMeetingDay(day)
    }

    /// The seven days of the strip: today and the six after it, or the seven that hold the chosen day.
    var meetingDays: [Date] {
        let calendar = LuskoClockTimes.calendar(home)
        let today = calendar.startOfDay(for: now)
        let chosen = calendar.startOfDay(for: meetingDay)
        let ahead = calendar.dateComponents([.day], from: today, to: chosen).day ?? 0
        let first = max(0, ahead / 7) * 7
        return (first..<(first + 7)).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
    }

    func isMeetingDay(_ day: Date) -> Bool {
        LuskoClockTimes.calendar(home).isDate(day, inSameDayAs: meetingDay)
    }

    var meeting: LuskoMeetingPlan {
        let calendar = LuskoClockTimes.calendar(home)
        let key = PlanKey(day: calendar.startOfDay(for: meetingDay), home: home.identifier, cities: participants,
                          hours: settings.hours, step: settings.step,
                          now: calendar.isDate(meetingDay, inSameDayAs: now) ? now : nil)
        if let plan, plan.key == key { return plan.plan }
        let made = LuskoMeetingPlan.make(on: meetingDay, home: home, cities: key.cities, hours: key.hours,
                                         step: key.step, now: key.now)
        plan = (key, made)
        return made
    }

    /// The start the marker is on: where it was put, else the one Lusko suggests.
    var meetingStart: Date {
        if let pickedStart { return pickedStart }
        switch meeting.answer {
        case .shared(_, let best): return best
        case .compromise(let compromise): return compromise.start
        case .passed: return meeting.sharedSpans.first?.start ?? meeting.starts[0]
        case .tooFew: return meeting.date(atStep: meeting.step(at: max(now, meeting.starts[0])))
        }
    }

    func pickMeetingStart(_ start: Date) {
        if start != meetingStart { pickedStart = start }
    }

    func moveMeetingStart(bySteps steps: Int) {
        let plan = meeting
        let step = plan.step(at: meetingStart) + steps
        guard plan.starts.indices.contains(step) else { return }
        pickedStart = plan.starts[step]
    }

    func phase(of city: LuskoCity, at start: Date) -> LuskoClockHours.Phase {
        settings.hours.phase(atMinute: LuskoClockTimes.minuteOfDay(start, in: city.timeZone), length: settings.step)
    }

    // MARK: Copying

    /// One line per city: "Berlin: Tue, Apr 14, 3:00 PM".
    static func copyText(_ cities: [LuskoCity], at moment: Date, format: LuskoClockFormat) -> String {
        cities.map { "\($0.name): \(format.day(moment, in: $0.timeZone)), \(format.time(moment, in: $0.timeZone))" }
            .joined(separator: "\n")
    }

    /// What Copy times puts on the clipboard for the page in view.
    var copyText: String {
        switch page {
        case .clocks: return Self.copyText(rowCities, at: reference, format: format)
        case .meeting: return Self.copyText(participants, at: meetingStart, format: format)
        }
    }

    private struct PlanKey: Equatable {
        let day: Date
        let home: String
        let cities: [LuskoCity]
        let hours: LuskoClockHours
        let step: Int
        let now: Date?
    }
}
