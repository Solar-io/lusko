// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Time Zones: reading "3pm berlin" and "tomorrow 9:30 tokyo". TEST-LINKED, Foundation only. One field takes a time, a
// day and a city in any order; what is missing has a plain default: no day is today in that city, no city is this Mac.
// Text without a time in it is not a question here (`parse` gives nil) and the panel searches cities with it instead.

import Foundation

struct LuskoTimeQuery: Equatable {
    /// The city the time is in. Nil is this Mac's own zone.
    let city: LuskoCity?
    /// "3pm new york to london": the city asked about, so its row can be shown even when it is not pinned.
    let target: LuskoCity?
    let local: LuskoLocalTime
    /// The reading that was asked for, which a clock change can make impossible: 02:30 on the night clocks go forward.
    let hour: Int
    let minute: Int
    /// Words that name no city Lusko knows.
    let unknownPlace: String?

    /// - Parameter home: this Mac's zone. "Tomorrow" and weekdays count from the date here; without a day word the time
    ///   is on the date it is now in the city asked about.
    static func parse(_ text: String, now: Date, home: TimeZone) -> LuskoTimeQuery? {
        var rest = " " + prepare(text) + " "
        guard rest.count <= 80 else { return nil }

        let written = takeWrittenDate(&rest)
        guard let clock = takeClock(&rest) else { return nil }
        let word = written == nil ? takeDayWord(&rest) : nil

        let places = rest.components(separatedBy: " to ").map(placeName)
        let from = places.first ?? ""
        let to = places.count > 1 ? places[1] : ""
        // "9 berlin" is a time, a bare "9" is not yet.
        if clock.isBare, from.isEmpty, to.isEmpty, written == nil, word == nil { return nil }

        let city = from.isEmpty ? nil : find(from)
        let target = to.isEmpty ? nil : find(to)
        let unknown = !from.isEmpty && city == nil ? from : (!to.isEmpty && target == nil ? to : nil)

        let zone = city?.timeZone ?? home
        guard let day = date(written: written, word: word, zone: zone, now: now, home: home),
              let local = LuskoLocalTime.resolve(year: day.year, month: day.month, day: day.day,
                                                 hour: clock.hour, minute: clock.minute, in: zone) else { return nil }
        return LuskoTimeQuery(city: city, target: target, local: local, hour: clock.hour, minute: clock.minute,
                              unknownPlace: unknown)
    }

    // MARK: Parts

    private struct Clock { var hour: Int; var minute: Int; var isBare = false }
    private struct Day { var year: Int; var month: Int; var day: Int }
    private struct Written { var year: Int?; var month: Int; var day: Int }
    private struct DayWord { var offset: Int?; var weekday: Int?; var skipsToday = false }

    private static func prepare(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .lowercased()
            .replacingOccurrences(of: "a.m.", with: "am").replacingOccurrences(of: "p.m.", with: "pm")
            .replacingOccurrences(of: "@", with: " ").replacingOccurrences(of: ",", with: " ")
            .replacingOccurrences(of: "?", with: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The first match of `pattern`, removed from the text. The groups come back, nil where one did not take part.
    private static func take(_ pattern: String, from text: inout String) -> [String?]? {
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let whole = Range(match.range, in: text) else { return nil }
        let groups = (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
        text.replaceSubrange(whole, with: " ")
        return groups
    }

    private static func number(_ text: String?) -> Int? { text.flatMap { Int($0) } }

    // MARK: Dates

    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    private static let monthPattern = "(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|"
        + "sept?(?:ember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)"

    /// "2026-03-15", "mar 15", "15 march 2026".
    private static func takeWrittenDate(_ text: inout String) -> Written? {
        if let found = take(#"(?<!\d)(\d{4})-(\d{1,2})-(\d{1,2})(?!\d)"#, from: &text),
           let year = number(found[1]), let month = number(found[2]), let day = number(found[3]) {
            return valid(Written(year: year, month: month, day: day))
        }
        // The day must not be the hour of a time that follows: "mar 3pm".
        let day = #"(\d{1,2})(?:st|nd|rd|th)?(?![\d:.]| ?[ap]m?\b)"#
        if let found = take(#"\b"# + monthPattern + " " + day + #"(?: (\d{4})(?!\d))?"#, from: &text),
           let month = monthNumber(found[1]), let day = number(found[2]) {
            return valid(Written(year: number(found[3]), month: month, day: day))
        }
        if let found = take(#"(?<![\d:.])(\d{1,2})(?:st|nd|rd|th)? "# + monthPattern + #"\b(?: (\d{4})(?!\d))?"#,
                            from: &text),
           let month = monthNumber(found[2]), let day = number(found[1]) {
            return valid(Written(year: number(found[3]), month: month, day: day))
        }
        return nil
    }

    private static func monthNumber(_ name: String?) -> Int? {
        name.flatMap { months.firstIndex(of: String($0.prefix(3))) }.map { $0 + 1 }
    }

    private static func valid(_ date: Written) -> Written? {
        (1...12).contains(date.month) && (1...31).contains(date.day) ? date : nil
    }

    // MARK: Times

    private static func takeClock(_ text: inout String) -> Clock? {
        if take(#"\b(?:noon|midday)\b"#, from: &text) != nil { return Clock(hour: 12, minute: 0) }
        if take(#"\bmidnight\b"#, from: &text) != nil { return Clock(hour: 0, minute: 0) }
        // 3:30pm, 15:00, 9.30 am
        if let found = take(#"(?<![\d:.])(\d{1,2})[:.](\d{2})(?!\d)(?: ?(am|pm|a|p)\b)?"#, from: &text),
           let hour = number(found[1]), let minute = number(found[2]) {
            return clock(hour, minute, found[3])
        }
        // 3pm, 11 am
        if let found = take(#"(?<![\d:.])(\d{1,2}) ?(am|pm|a|p)\b"#, from: &text), let hour = number(found[1]) {
            return clock(hour, 0, found[2])
        }
        // 0930, 1545
        if let found = take(#"(?<![\d:.])(\d{2})(\d{2})(?![\d:.])"#, from: &text),
           let hour = number(found[1]), let minute = number(found[2]) {
            return clock(hour, minute, nil)
        }
        // "9 berlin": a bare hour. "9 o'clock" and "15 Uhr" say they are a time.
        if let found = take(#"(?<![\d:.])(\d{1,2})(?![\d:.])(?: ?(o'?clock|uhr)\b)?"#, from: &text),
           let hour = number(found[1]) {
            var bare = clock(hour, 0, nil)
            bare?.isBare = found[2] == nil
            return bare
        }
        return nil
    }

    private static func clock(_ hour: Int, _ minute: Int, _ half: String?) -> Clock? {
        guard (0..<60).contains(minute) else { return nil }
        guard let half else { return (0..<24).contains(hour) ? Clock(hour: hour, minute: minute) : nil }
        guard (1...12).contains(hour) else { return nil }
        return Clock(hour: hour % 12 + (half.hasPrefix("p") ? 12 : 0), minute: minute)
    }

    // MARK: Day words

    private static func takeDayWord(_ text: inout String) -> DayWord? {
        if take(#"\b(?:tomorrow|tomorow|tmrw|tmr|morgen)\b"#, from: &text) != nil { return DayWord(offset: 1) }
        if take(#"\b(?:yesterday|gestern)\b"#, from: &text) != nil { return DayWord(offset: -1) }
        if take(#"\b(?:today|tonight|heute)\b"#, from: &text) != nil { return DayWord(offset: 0) }
        let pattern = #"\b(next )?(sun(?:day)?|mon(?:day)?|tue(?:s(?:day)?)?|wed(?:nesday)?|thu(?:r(?:s(?:day)?)?)?|"#
            + #"fri(?:day)?|sat(?:urday)?)\b"#
        guard let found = take(pattern, from: &text), let name = found[2] else { return nil }
        let names = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
        return DayWord(weekday: names.firstIndex(of: String(name.prefix(3))).map { $0 + 1 },
                       skipsToday: found[1] != nil)
    }

    private static func date(written: Written?, word: DayWord?, zone: TimeZone, now: Date, home: TimeZone) -> Day? {
        func parts(_ date: Date, _ calendar: Calendar) -> Day? {
            let found = calendar.dateComponents([.year, .month, .day], from: date)
            guard let year = found.year, let month = found.month, let day = found.day else { return nil }
            return Day(year: year, month: month, day: day)
        }
        if let written {
            if let year = written.year { return Day(year: year, month: written.month, day: written.day) }
            // No year: this one, or the next when the date has gone by.
            guard let today = parts(now, LuskoClockTimes.calendar(home)) else { return nil }
            let passed = (written.month, written.day) < (today.month, today.day)
            return Day(year: today.year + (passed ? 1 : 0), month: written.month, day: written.day)
        }
        guard let word else { return parts(now, LuskoClockTimes.calendar(zone)) }
        let calendar = LuskoClockTimes.calendar(home)
        var days = word.offset ?? 0
        if let weekday = word.weekday {
            days = (weekday - calendar.component(.weekday, from: now) + 7) % 7
            if days == 0, word.skipsToday { days = 7 }
        }
        // Noon, so adding days never lands on the wrong side of a clock change.
        guard let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: now),
              let day = calendar.date(byAdding: .day, value: days, to: noon) else { return nil }
        return parts(day, calendar)
    }

    // MARK: Places

    private static let filler: Set<String> = ["in", "at", "on", "the", "time", "is", "it", "what", "whats", "what's",
                                              "when", "its", "it's", "for", "to", "here", "local", "from", "this", "uhr"]

    private static func placeName(_ text: String) -> String {
        text.split(separator: " ").map(String.init).filter { !filler.contains($0) }.joined(separator: " ")
    }

    /// The city as typed, or the best match for a name still being typed ("3pm berl").
    private static func find(_ name: String) -> LuskoCity? {
        LuskoCityIndex.match(name) ?? (name.count > 1 ? LuskoCityIndex.search(name, limit: 1).first : nil)
    }
}
