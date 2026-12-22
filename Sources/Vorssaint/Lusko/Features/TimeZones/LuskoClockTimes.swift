// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Time Zones: what one city's clock says at one moment. TEST-LINKED, Foundation only, and pure: the moment, the Mac's
// own zone and the locale are always passed in, so a test can name every value. Offsets come from macOS's zone data
// for the moment shown, never from "now", so a time after a clock change is already right before the change.

import Foundation

/// Hours of the day that matter for a meeting, in minutes after midnight, local to each city.
struct LuskoClockHours: Equatable, Sendable {
    var workStart = 8 * 60
    var workEnd = 17 * 60
    /// Outside these is the middle of someone's night. Used only when no shared working time exists.
    var awakeStart = 7 * 60
    var awakeEnd = 22 * 60

    static let standard = LuskoClockHours()

    enum Phase: Equatable { case working, awake, night }

    /// The phase of a slot that starts `minute` minutes after midnight and lasts `length`. A slot counts as working or
    /// awake only when all of it is.
    func phase(atMinute minute: Int, length: Int = 1) -> Phase {
        if minute >= workStart, minute + length <= workEnd { return .working }
        if minute >= awakeStart, minute + length <= awakeEnd { return .awake }
        return .night
    }

    /// How far a slot is from the working day, in minutes, the short way round the clock. 0 inside it.
    func minutesFromWork(atMinute minute: Int, length: Int) -> Int {
        Self.distance(minute, length, from: workStart, to: workEnd)
    }

    /// How deep a slot is into the night, in minutes. 0 while awake.
    func minutesIntoNight(atMinute minute: Int, length: Int) -> Int {
        Self.distance(minute, length, from: awakeStart, to: awakeEnd)
    }

    private static func distance(_ minute: Int, _ length: Int, from start: Int, to end: Int) -> Int {
        guard minute < start || minute + length > end else { return 0 }
        let day = 24 * 60
        let tooEarly = ((start - minute) % day + day) % day
        let tooLate = ((minute + length - end) % day + day) % day
        return min(tooEarly, tooLate)
    }
}

/// The next clock change of a zone, when it is near.
struct LuskoClockChange: Equatable, Sendable {
    /// The first moment on the new time.
    let date: Date
    /// How much the clocks move, in minutes. Positive is forward. Lord Howe moves 30.
    let minutes: Int
}

enum LuskoClockTimes {
    static let changeNoticeDays = 30

    static func calendar(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    /// "UTC+05:45", "UTC\u{2212}03:30", "UTC+00:00".
    static func offsetText(_ zone: TimeZone, at date: Date) -> String {
        let seconds = zone.secondsFromGMT(for: date)
        let minutes = abs(seconds) / 60
        return String(format: "UTC%@%02d:%02d", seconds < 0 ? "\u{2212}" : "+", minutes / 60, minutes % 60)
    }

    static func minuteOfDay(_ date: Date, in zone: TimeZone) -> Int {
        let local = floor((date.timeIntervalSince1970 + Double(zone.secondsFromGMT(for: date))) / 60)
        return Int(local - floor(local / 1440) * 1440)
    }

    /// Whole calendar days between the day it is in `zone` at `date` and the day it is in `home` at `reference`:
    /// 1 is tomorrow, -1 yesterday.
    static func dayOffset(of date: Date, in zone: TimeZone, from reference: Date, home: TimeZone) -> Int {
        // The local date read as if it were UTC, so a 23 or 25 hour day does not round to the wrong count.
        func number(_ date: Date, _ zone: TimeZone) -> Int {
            Int(floor((date.timeIntervalSince1970 + Double(zone.secondsFromGMT(for: date))) / 86_400))
        }
        return number(date, zone) - number(reference, home)
    }

    /// The first real clock change within `days` of `date`, or nil. Zones whose rules changed (Tehran keeps one time all
    /// year since 2022) return nil because macOS's data says so.
    static func change(in zone: TimeZone, after date: Date, within days: Int = changeNoticeDays) -> LuskoClockChange? {
        let limit = date.addingTimeInterval(Double(days) * 86_400)
        var from = date
        while let next = zone.nextDaylightSavingTimeTransition(after: from), next > from, next <= limit {
            let moved = zone.secondsFromGMT(for: next) - zone.secondsFromGMT(for: next.addingTimeInterval(-1))
            if moved != 0 { return LuskoClockChange(date: next, minutes: moved / 60) }
            from = next
        }
        return nil
    }

    /// The next whole minute, when the menu bar text changes. A moment that is a whole minute gives the one after it.
    static func nextMinute(after date: Date) -> Date {
        Date(timeIntervalSince1970: (floor(date.timeIntervalSince1970 / 60) + 1) * 60)
    }

    /// `date` moved back to a whole step of the clock (10:07 to 10:00 with 15 minutes). Every zone's offset is a whole
    /// number of quarter hours today, so one step is a step in every city.
    static func floored(_ date: Date, toMinutes step: Int) -> Date {
        let seconds = Double(max(1, step) * 60)
        return Date(timeIntervalSince1970: floor(date.timeIntervalSince1970 / seconds) * seconds)
    }
}

// MARK: - Local times on a clock-change day

/// The moments at which a city's clock shows a given date and time.
enum LuskoLocalTime: Equatable, Sendable {
    /// The usual case.
    case once(Date)
    /// The clocks skip it. `next` is the same reading plus the skipped hour: 02:30 becomes 03:30.
    case skipped(next: Date)
    /// The clocks go back over it. The first is still on the old time, the second on the new.
    case twice(first: Date, second: Date)

    /// The moment to show: the first, or the one after a gap.
    var date: Date {
        switch self {
        case .once(let date): return date
        case .skipped(let next): return next
        case .twice(let first, _): return first
        }
    }

    static func resolve(year: Int, month: Int, day: Int, hour: Int, minute: Int, in zone: TimeZone) -> LuskoLocalTime? {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        let parts = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
        // Checked back, because a calendar reads February 30 as March 2.
        guard let wall = utc.date(from: parts),
              utc.component(.month, from: wall) == month, utc.component(.day, from: wall) == day else { return nil }
        // The offsets in force around that day. A reading exists at every offset that is really in force at the
        // moment it gives.
        let before = zone.secondsFromGMT(for: wall.addingTimeInterval(-86_400))
        let after = zone.secondsFromGMT(for: wall.addingTimeInterval(86_400))
        let moments = Set([before, after])
            .map { (offset: $0, date: wall.addingTimeInterval(-Double($0))) }
            .filter { zone.secondsFromGMT(for: $0.date) == $0.offset }
            .map(\.date)
            .sorted()
        switch moments.count {
        case 0: return .skipped(next: wall.addingTimeInterval(-Double(before)))
        case 1: return .once(moments[0])
        default: return .twice(first: moments[0], second: moments[1])
        }
    }
}

// MARK: - Text

/// Times and dates in the person's own style: the system's 12 or 24 hour clock, their language. One formatter per zone,
/// kept, because scrubbing redraws every row many times a second. Main thread only, like the views that use it.
final class LuskoClockFormat {
    let locale: Locale
    private var formatters: [String: DateFormatter] = [:]

    init(locale: Locale = .current) {
        self.locale = locale
    }

    /// "3:45 PM" or "15:45".
    func time(_ date: Date, in zone: TimeZone) -> String {
        text(date, zone, "time") { $0.timeStyle = .short; $0.dateStyle = .none }
    }

    /// "Tue, Apr 14".
    func day(_ date: Date, in zone: TimeZone) -> String {
        text(date, zone, "day") { $0.setLocalizedDateFormatFromTemplate("EEEMMMd") }
    }

    /// "Tue" and "14" for a day button.
    func weekday(_ date: Date, in zone: TimeZone) -> String {
        text(date, zone, "weekday") { $0.setLocalizedDateFormatFromTemplate("EEE") }
    }

    func dayNumber(_ date: Date, in zone: TimeZone) -> String {
        text(date, zone, "number") { $0.setLocalizedDateFormatFromTemplate("d") }
    }

    /// "April 2026" above the days.
    func monthAndYear(_ date: Date, in zone: TimeZone) -> String {
        text(date, zone, "month") { $0.setLocalizedDateFormatFromTemplate("MMMMy") }
    }

    /// "6 AM" or "06" under the timeline.
    func hour(_ date: Date, in zone: TimeZone) -> String {
        text(date, zone, "hour") { $0.setLocalizedDateFormatFromTemplate("j") }
    }

    /// The time as big figures and a small "PM", where the locale writes it last. Nothing small on a 24 hour clock.
    func timeParts(_ date: Date, in zone: TimeZone) -> (figures: String, suffix: String) {
        let whole = time(date, in: zone)
        guard let last = whole.lastIndex(where: \.isNumber) else { return (whole, "") }
        let figures = String(whole[...last])
        let suffix = whole[whole.index(after: last)...].trimmingCharacters(in: .whitespaces)
        return (figures, suffix)
    }

    private func text(_ date: Date, _ zone: TimeZone, _ style: String, _ configure: (DateFormatter) -> Void) -> String {
        let key = style + zone.identifier
        let formatter: DateFormatter
        if let kept = formatters[key] {
            formatter = kept
        } else {
            formatter = DateFormatter()
            formatter.locale = locale
            formatter.timeZone = zone
            configure(formatter)
            formatters[key] = formatter
        }
        // macOS puts a narrow no-break space before AM and PM; a plain one pastes cleanly everywhere.
        return formatter.string(from: date).replacingOccurrences(of: "\u{202F}", with: " ")
    }
}

// MARK: - Rows

/// Everything one row of the panel shows.
struct LuskoClockRow: Equatable, Identifiable {
    enum Day: Equatable {
        case yesterday, today, tomorrow
        case date(String)
    }

    let city: LuskoCity
    let isHere: Bool
    let time: String
    let figures: String
    let suffix: String
    let day: Day
    let offset: String
    let isDaylightTime: Bool
    let phase: LuskoClockHours.Phase
    let change: LuskoClockChange?

    var id: String { city.id }

    /// - Parameters:
    ///   - reference: the moment every row shows.
    ///   - now: the real time, which decides what "Today" means.
    init(city: LuskoCity, isHere: Bool = false, at reference: Date, now: Date, home: TimeZone,
         hours: LuskoClockHours = .standard, format: LuskoClockFormat) {
        let zone = city.timeZone
        self.city = city
        self.isHere = isHere
        time = format.time(reference, in: zone)
        (figures, suffix) = format.timeParts(reference, in: zone)
        switch LuskoClockTimes.dayOffset(of: reference, in: zone, from: now, home: home) {
        case -1: day = .yesterday
        case 0: day = .today
        case 1: day = .tomorrow
        default: day = .date(format.day(reference, in: zone))
        }
        offset = LuskoClockTimes.offsetText(zone, at: reference)
        isDaylightTime = zone.isDaylightSavingTime(for: reference)
        phase = hours.phase(atMinute: LuskoClockTimes.minuteOfDay(reference, in: zone))
        change = LuskoClockTimes.change(in: zone, after: reference)
    }
}
