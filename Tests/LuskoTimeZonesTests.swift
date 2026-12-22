// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Time Zones: `./build.sh --test-suite=lusko-time-zones`. The clock, this Mac's zone and the locale are always fixed, and
// every expected time is written out by hand from the published zone rules, never computed by the code under test.
//
// The clock changes used below: United States 2026-03-08 and 2026-11-01, United Kingdom 2026-03-29 and 2026-10-25,
// Lord Howe (half an hour) 2026-04-05 and 2026-10-04. Iran has kept one time all year since 2022.

import AppKit
import Foundation

enum LuskoTimeZonesTests {
    static func run(_ suite: TestSuite) {
        offsets(suite)
        rows(suite)
        clockChanges(suite)
        skippedAndRepeated(suite)
        search(suite)
        commandBar(suite)
        typedTimes(suite)
        meetingShared(suite)
        meetingCompromise(suite)
        menuBar(suite)
        strings(suite)
        precondition(Thread.isMainThread)
        MainActor.assumeIsolated {
            settings(suite)
            header(suite)
            slider(suite)
            cities(suite)
            typedInPanel(suite)
            meetingInPanel(suite)
            copying(suite)
        }
    }

    // MARK: Fixtures

    private static let newYork = TimeZone(identifier: "America/New_York")!
    private static let format = LuskoClockFormat(locale: Locale(identifier: "en_US"))

    private static func utc(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private static func city(_ name: String, _ suite: TestSuite) -> LuskoCity {
        let found = LuskoCityIndex.match(name)
        suite.expect(found != nil, "the index knows \(name)")
        return found ?? LuskoCity(name: name, zoneID: "GMT")
    }

    private static func row(_ name: String, at date: Date, now: Date? = nil, home: TimeZone, _ suite: TestSuite) -> String {
        let row = LuskoClockRow(city: city(name, suite), at: date, now: now ?? date, home: home, format: format)
        return "\(row.city.name) | \(row.time) | \(LuskoTimeZonesStrings.en.day(row.day)) | \(row.offset)"
    }

    /// A scratch defaults domain with the shipped values in it, as the app registers them, and nothing global touched.
    @MainActor private static func scratch(_ body: @MainActor (UserDefaults) -> Void) {
        let name = "com.vorssaint.tests.timezones"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        body(defaults)
        defaults.removePersistentDomain(forName: name)
    }

    // MARK: Offsets

    private static func offsets(_ suite: TestSuite) {
        let january = utc(2026, 1, 15, 12), july = utc(2026, 7, 15, 12)
        let expected: [(String, String, String)] = [
            ("Asia/Kolkata", "UTC+05:30", "UTC+05:30"),
            ("Asia/Kathmandu", "UTC+05:45", "UTC+05:45"),
            ("Australia/Adelaide", "UTC+10:30", "UTC+09:30"),
            ("America/St_Johns", "UTC\u{2212}03:30", "UTC\u{2212}02:30"),
            ("Australia/Lord_Howe", "UTC+11:00", "UTC+10:30"),
            ("Asia/Tehran", "UTC+03:30", "UTC+03:30"),
            ("Europe/London", "UTC+00:00", "UTC+01:00"),
            ("Pacific/Chatham", "UTC+13:45", "UTC+12:45"),
        ]
        for (id, winter, summer) in expected {
            let zone = TimeZone(identifier: id)!
            let got = (LuskoClockTimes.offsetText(zone, at: january), LuskoClockTimes.offsetText(zone, at: july))
            suite.expect(got == (winter, summer), "\(id) is \(winter) in January and \(summer) in July: got \(got)")
        }
        // 09:00 in Kathmandu is 08:45 in Kolkata.
        let nine = LuskoLocalTime.resolve(year: 2026, month: 1, day: 15, hour: 9, minute: 0,
                                          in: TimeZone(identifier: "Asia/Kathmandu")!)
        suite.expect(nine == .once(utc(2026, 1, 15, 3, 15)), "09:00 in Kathmandu is 03:15 UTC: got \(String(describing: nine))")
        suite.expect(format.time(utc(2026, 1, 15, 3, 15), in: TimeZone(identifier: "Asia/Kolkata")!) == "8:45 AM",
                     "and 8:45 AM in Kolkata")
    }

    // MARK: Rows

    private static func rows(_ suite: TestSuite) {
        // Thursday 15 January 2026, 12:30 in New York.
        let now = utc(2026, 1, 15, 17, 30)
        let expected = [
            "New York | 12:30 PM | Today | UTC\u{2212}05:00",
            "London | 5:30 PM | Today | UTC+00:00",
            "Kolkata | 11:00 PM | Today | UTC+05:30",
            "Kathmandu | 11:15 PM | Today | UTC+05:45",
            "Tokyo | 2:30 AM | Tomorrow | UTC+09:00",
            "St. John's | 2:00 PM | Today | UTC\u{2212}03:30",
            "Lord Howe | 4:30 AM | Tomorrow | UTC+11:00",
        ]
        for line in expected {
            let name = line.components(separatedBy: " | ")[0]
            let got = row(name, at: now, home: newYork, suite)
            suite.expect(got == line, "row for \(name): expected \(line), got \(got)")
        }
        // The other way round the date line: 03:00 Thursday in London is still Wednesday in New York.
        let early = row("New York", at: utc(2026, 1, 15, 3), home: TimeZone(identifier: "Europe/London")!, suite)
        suite.expect(early == "New York | 10:00 PM | Yesterday | UTC\u{2212}05:00", "yesterday: got \(early)")
        // Pago Pago is 25 hours behind Kiritimati, so a date can be two days ahead.
        let far = row("Kiritimati", at: utc(2026, 1, 16, 10, 30), home: TimeZone(identifier: "Pacific/Pago_Pago")!, suite)
        suite.expect(far == "Kiritimati | 12:30 AM | Sat, Jan 17 | UTC+14:00", "two days ahead shows its date: got \(far)")
        // A 24 hour clock.
        let german = LuskoClockFormat(locale: Locale(identifier: "de_DE"))
        suite.expect(german.time(now, in: newYork) == "12:30" && german.time(now, in: TimeZone(identifier: "Europe/London")!) == "17:30",
                     "a 24 hour locale shows 17:30")
        suite.expect(format.timeParts(now, in: newYork) == ("12:30", "PM") && german.timeParts(now, in: newYork) == ("12:30", ""),
                     "the figures and AM or PM come apart, and a 24 hour clock has nothing to take off")

        let hours = LuskoClockHours.standard
        suite.expect(hours.workStart == 480 && hours.workEnd == 1020, "working hours are 08:00 to 17:00")
        suite.expect(hours.phase(atMinute: 479) == .awake && hours.phase(atMinute: 480) == .working
                        && hours.phase(atMinute: 1019) == .working && hours.phase(atMinute: 1020) == .awake
                        && hours.phase(atMinute: 419) == .night && hours.phase(atMinute: 1320) == .night,
                     "08:00 is working time and 17:00 is not; 07:00 to 22:00 is awake")

        let spoken = LuskoClockRow(city: city("Berlin", suite), at: utc(2026, 7, 15, 13), now: utc(2026, 7, 15, 13),
                                   home: newYork, format: format)
        suite.expect(LuskoTimeZonesStrings.en.spoken(spoken) == "Berlin, 3:00 PM, Today, UTC+02:00, daylight saving time, Working hours",
                     "VoiceOver hears the city, time, day, offset and daylight time: got \(LuskoTimeZonesStrings.en.spoken(spoken))")
    }

    // MARK: Clock changes

    private static func clockChanges(_ suite: TestSuite) {
        func note(_ id: String, _ date: Date) -> String? {
            let zone = TimeZone(identifier: id)!
            return LuskoClockTimes.change(in: zone, after: date).map {
                LuskoTimeZonesStrings.en.change($0, in: zone, format: format)
            }
        }
        let cases: [(String, Date, String?)] = [
            ("America/New_York", utc(2026, 2, 20), "Clocks go forward 1 h on Sun, Mar 8"),
            ("America/New_York", utc(2026, 2, 1), nil),
            ("America/New_York", utc(2026, 10, 20), "Clocks go back 1 h on Sun, Nov 1"),
            ("Europe/London", utc(2026, 3, 9), "Clocks go forward 1 h on Sun, Mar 29"),
            ("Europe/London", utc(2026, 10, 1), "Clocks go back 1 h on Sun, Oct 25"),
            ("Australia/Lord_Howe", utc(2026, 3, 20), "Clocks go back 30 min on Sun, Apr 5"),
            ("Asia/Kolkata", utc(2026, 3, 1), nil),
            ("Asia/Tehran", utc(2026, 3, 1), nil),
        ]
        for (id, date, expected) in cases {
            let got = note(id, date)
            suite.expect(got == expected, "\(id) from \(date): expected \(expected ?? "no note"), got \(got ?? "no note")")
        }
        let change = LuskoClockTimes.change(in: newYork, after: utc(2026, 2, 20))
        suite.expect(change == LuskoClockChange(date: utc(2026, 3, 8, 7), minutes: 60),
                     "New York's change is at 07:00 UTC on 8 March: got \(String(describing: change))")
        // The row uses the offset of the moment it shows, not of now.
        suite.expect(row("New York", at: utc(2026, 3, 8, 7), now: utc(2026, 3, 8, 6), home: newYork, suite)
                        == "New York | 3:00 AM | Today | UTC\u{2212}04:00", "an hour later it is 3 AM, not 2 AM")
    }

    private static func skippedAndRepeated(_ suite: TestSuite) {
        func resolve(_ id: String, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> LuskoLocalTime? {
            LuskoLocalTime.resolve(year: 2026, month: month, day: day, hour: hour, minute: minute,
                                   in: TimeZone(identifier: id)!)
        }
        let cases: [(String, LuskoLocalTime?, LuskoLocalTime)] = [
            ("02:30 on 8 March in New York does not exist; 03:30 EDT is next",
             resolve("America/New_York", 3, 8, 2, 30), .skipped(next: utc(2026, 3, 8, 7, 30))),
            ("01:59 that night is ordinary", resolve("America/New_York", 3, 8, 1, 59), .once(utc(2026, 3, 8, 6, 59))),
            ("and so is 03:00", resolve("America/New_York", 3, 8, 3, 0), .once(utc(2026, 3, 8, 7))),
            ("01:30 on 1 November in New York happens twice",
             resolve("America/New_York", 11, 1, 1, 30), .twice(first: utc(2026, 11, 1, 5, 30), second: utc(2026, 11, 1, 6, 30))),
            ("02:00 that night is ordinary", resolve("America/New_York", 11, 1, 2, 0), .once(utc(2026, 11, 1, 7))),
            ("01:30 on 29 March in London does not exist",
             resolve("Europe/London", 3, 29, 1, 30), .skipped(next: utc(2026, 3, 29, 1, 30))),
            ("01:30 on 25 October in London happens twice",
             resolve("Europe/London", 10, 25, 1, 30), .twice(first: utc(2026, 10, 25, 0, 30), second: utc(2026, 10, 25, 1, 30))),
            ("Lord Howe skips only half an hour: 02:15 becomes 02:45",
             resolve("Australia/Lord_Howe", 10, 4, 2, 15), .skipped(next: utc(2026, 10, 3, 15, 45))),
            ("and repeats only half an hour",
             resolve("Australia/Lord_Howe", 4, 5, 1, 45), .twice(first: utc(2026, 4, 4, 14, 45), second: utc(2026, 4, 4, 15, 15))),
        ]
        for (what, got, expected) in cases {
            suite.expect(got == expected, "\(what): got \(String(describing: got))")
        }
        suite.expect(resolve("Europe/London", 2, 30, 9, 0) == nil, "30 February is not a date")
    }

    // MARK: Search

    private static func search(_ suite: TestSuite) {
        func names(_ query: String) -> [String] { LuskoCityIndex.search(query).map(\.name) }
        let first: [(String, String, String)] = [
            ("chic", "Chicago", "America/Chicago"), ("nyc", "New York", "America/New_York"),
            ("NEW YORK", "New York", "America/New_York"), ("kolk", "Kolkata", "Asia/Kolkata"),
            ("calcutta", "Kolkata", "Asia/Kolkata"), ("la", "Los Angeles", "America/Los_Angeles"),
            ("sf", "San Francisco", "America/Los_Angeles"), ("saigon", "Ho Chi Minh City", "Asia/Ho_Chi_Minh"),
            ("bangalore", "Bengaluru", "Asia/Kolkata"), ("sao paulo", "São Paulo", "America/Sao_Paulo"),
            ("zurich", "Zürich", "Europe/Zurich"), ("st johns", "St. John's", "America/St_Johns"),
            ("lord howe", "Lord Howe", "Australia/Lord_Howe"), ("lon", "London", "Europe/London"),
            ("york", "New York", "America/New_York"), ("japan", "Tokyo", "Asia/Tokyo"), ("utc", "UTC", "UTC"),
            ("kathmandu", "Kathmandu", "Asia/Kathmandu"), ("buenos aires", "Buenos Aires", "America/Argentina/Buenos_Aires"),
        ]
        for (query, name, zone) in first {
            let got = LuskoCityIndex.search(query).first
            suite.expect(got == LuskoCity(name: name, zoneID: zone),
                         "\"\(query)\" finds \(name) first: got \(names(query))")
        }
        suite.expect(names("indianapolis") == ["Indianapolis"], "one Indianapolis, not its old identifier too: got \(names("indianapolis"))")
        suite.expect(names("kiev") == ["Kyiv"] && names("katmandu") == ["Kathmandu"] && names("rangoon") == ["Yangon"],
                     "a former name finds the city once, under its name today")
        suite.expect(names("a").count == 8, "eight results at most: got \(names("a").count)")
        suite.expect(names("qqqq").isEmpty && names("  ").isEmpty, "nothing for nonsense or nothing")
        suite.expect(!names("es").contains("New York"), "a zone code counts only when typed whole")
        suite.expect(names("est").first == "New York", "\"est\" is New York")
        let doubled = Dictionary(grouping: LuskoCityIndex.entries, by: \.foldedName).filter { $0.value.count > 1 }.keys.sorted()
        suite.expect(LuskoCityIndex.entries.count > 400 && doubled.isEmpty, "every name is in the index once: got \(doubled)")
        suite.expect(LuskoCityIndex.city(forZone: "Asia/Calcutta").name == "Kolkata"
                        && LuskoCityIndex.city(forZone: "America/Los_Angeles").name == "Los Angeles"
                        && LuskoCityIndex.city(forZone: "GMT").name == "UTC",
                     "this Mac's zone is named after its own city")
        suite.expect(LuskoCityIndex.country(of: city("Munich", suite), locale: Locale(identifier: "en_US")) == "Germany",
                     "a city knows its country")
        let codes = ["New York", "San Francisco", "London", "Ho Chi Minh City", "UTC"].map { city($0, suite).code }
        suite.expect(codes == ["NY", "SF", "LON", "HCM", "UTC"], "the menu bar's short codes: got \(codes)")
    }

    private static func commandBar(_ suite: TestSuite) {
        let now = utc(2026, 1, 15, 17, 30)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = newYork
        func ask(_ text: String) -> String? {
            CommandBarDates.evaluate(text, now: now, calendar: calendar, locale: Locale(identifier: "en_US")).map {
                "\($0.formatted.replacingOccurrences(of: "\u{202F}", with: " ")) \($0.detail.components(separatedBy: " · ")[0])"
            }
        }
        let cases = [("time in tokyo", "2:30 AM Tokyo"), ("time in nyc", "12:30 PM New York"),
                     ("time in san francisco", "9:30 AM San Francisco"), ("time in bangalore", "11:00 PM Bengaluru"),
                     ("hora em londres", "5:30 PM London"), ("hora em pequim", "1:30 AM Beijing")]
        for (question, answer) in cases {
            suite.expect(ask(question) == answer, "Command Bar, \"\(question)\": expected \(answer), got \(ask(question) ?? "nothing")")
        }
        suite.expect(ask("time is est") == nil, "a short code at the end of other words is not a place")
    }

    // MARK: Typed times

    private static func typedTimes(_ suite: TestSuite) {
        // Thursday 15 January 2026, 12:30 in New York.
        let now = utc(2026, 1, 15, 17, 30)
        func moment(_ text: String) -> Date? { LuskoTimeQuery.parse(text, now: now, home: newYork)?.local.date }
        let cases: [(String, Date?)] = [
            ("3pm berlin", utc(2026, 1, 15, 14)),
            ("berlin 3pm", utc(2026, 1, 15, 14)),
            ("3 p.m. in Berlin", utc(2026, 1, 15, 14)),
            ("15:00 berlin", utc(2026, 1, 15, 14)),
            ("1500 berlin", utc(2026, 1, 15, 14)),
            ("3pm berl", utc(2026, 1, 15, 14)),
            ("15 uhr berlin", utc(2026, 1, 15, 14)),
            ("morgen 15:30 Uhr berlin", utc(2026, 1, 16, 14, 30)),
            ("9 o'clock", utc(2026, 1, 15, 14)),
            ("9 berlin", utc(2026, 1, 15, 8)),
            ("12am berlin", utc(2026, 1, 14, 23)),
            ("12pm berlin", utc(2026, 1, 15, 11)),
            ("noon london", utc(2026, 1, 15, 12)),
            // It is already Friday in Tokyo.
            ("9:30 tokyo", utc(2026, 1, 16, 0, 30)),
            // Tomorrow is counted from the date here, so this is Friday in Tokyo too.
            ("tomorrow 9:30 tokyo", utc(2026, 1, 16, 0, 30)),
            ("yesterday 9:30 tokyo", utc(2026, 1, 14, 0, 30)),
            ("fri 5pm london", utc(2026, 1, 16, 17)),
            ("thursday noon", utc(2026, 1, 15, 17)),
            ("next thursday noon", utc(2026, 1, 22, 17)),
            ("mar 15 10am new york", utc(2026, 3, 15, 14)),
            ("15 march 10am new york", utc(2026, 3, 15, 14)),
            ("2026-03-15 10am nyc", utc(2026, 3, 15, 14)),
            ("jan 3 10am nyc", utc(2027, 1, 3, 15)),
            ("3pm", utc(2026, 1, 15, 20)),
            ("3pm est", utc(2026, 1, 15, 20)),
            ("5pm kathmandu", utc(2026, 1, 15, 11, 15)),
            ("11 amsterdam", utc(2026, 1, 15, 10)),
            // Not a time.
            ("berlin", nil), ("9", nil), ("25:00 berlin", nil), ("13pm berlin", nil), ("3:75 berlin", nil),
            ("feb 30 3pm berlin", nil), ("", nil), ("tomorrow", nil),
        ]
        for (text, expected) in cases {
            let got = moment(text)
            suite.expect(got == expected, "\"\(text)\": expected \(expected.map(String.init(describing:)) ?? "no time"), "
                            + "got \(got.map(String.init(describing:)) ?? "no time")")
        }

        // Between the American and the British change the two are four hours apart, in spring and in autumn.
        let london = TimeZone(identifier: "Europe/London")!
        for text in ["2026-03-15 10am new york", "2026-10-28 10:00 new york"] {
            let date = moment(text)
            suite.expect(date.map { format.time($0, in: london) } == "2:00 PM", "\(text) is 14:00 in London, not 15:00")
        }
        suite.expect(moment("2026-04-14 10:00 new york").map { format.time($0, in: london) } == "3:00 PM",
                     "and 15:00 once both have changed")

        let gap = LuskoTimeQuery.parse("2026-03-08 02:30 new york", now: now, home: newYork)
        suite.expect(gap?.local == .skipped(next: utc(2026, 3, 8, 7, 30)) && gap?.hour == 2 && gap?.minute == 30,
                     "a time that does not exist is reported, with 3:30 AM offered")
        let twice = LuskoTimeQuery.parse("2026-11-01 1:30 am new york", now: now, home: newYork)
        suite.expect(twice?.local == .twice(first: utc(2026, 11, 1, 5, 30), second: utc(2026, 11, 1, 6, 30)),
                     "a time that happens twice gives both")

        let route = LuskoTimeQuery.parse("3pm new york to london", now: now, home: newYork)
        suite.expect(route?.city?.name == "New York" && route?.target?.name == "London" && route?.local == .once(utc(2026, 1, 15, 20)),
                     "\"3pm new york to london\" reads both cities")
        let unknown = LuskoTimeQuery.parse("3pm qqqq", now: now, home: newYork)
        suite.expect(unknown?.unknownPlace == "qqqq" && unknown?.city == nil, "a place nobody knows is named, not guessed")
    }

    // MARK: Meetings

    private static func clock(_ date: Date?, _ id: String) -> String {
        date.map { format.time($0, in: TimeZone(identifier: id)!) } ?? "none"
    }

    private static func meetingShared(_ suite: TestSuite) {
        let two = [city("New York", suite), city("London", suite)]
        let plan = LuskoMeetingPlan.make(on: utc(2026, 4, 14, 16), home: newYork, cities: two)
        suite.expect(plan.sharedSpans == [DateInterval(start: utc(2026, 4, 14, 12), end: utc(2026, 4, 14, 16))],
                     "New York and London share 12:00 to 16:00 UTC on 14 April: got \(plan.sharedSpans)")
        guard case .shared(let starts, let best) = plan.answer else {
            return suite.expect(false, "New York and London have shared hours: got \(plan.answer)")
        }
        suite.expect(starts.count == 16 && starts.first == utc(2026, 4, 14, 12) && starts.last == utc(2026, 4, 14, 15, 45),
                     "sixteen starts, 12:00 to 15:45 UTC: got \(starts.count), \(String(describing: starts.first)) to \(String(describing: starts.last))")
        suite.expect(clock(starts.first, "America/New_York") == "8:00 AM" && clock(starts.first, "Europe/London") == "1:00 PM",
                     "the first is 8 AM in New York and 1 PM in London")
        suite.expect(clock(best, "America/New_York") == "10:00 AM" && clock(best, "Europe/London") == "3:00 PM",
                     "the suggestion is on the hour, near the middle: got \(clock(best, "America/New_York"))")
        suite.expect(plan.starts.count == 96, "a day is 96 quarter hours")

        // The same two cities on the days around the changes.
        func shared(_ day: Date) -> [DateInterval] { LuskoMeetingPlan.make(on: day, home: newYork, cities: two).sharedSpans }
        suite.expect(shared(utc(2026, 3, 3, 17)) == [DateInterval(start: utc(2026, 3, 3, 13), end: utc(2026, 3, 3, 17))],
                     "3 March, both on winter time: four hours")
        suite.expect(shared(utc(2026, 3, 17, 17)) == [DateInterval(start: utc(2026, 3, 17, 12), end: utc(2026, 3, 17, 17))],
                     "17 March, only New York has changed: five hours")
        suite.expect(shared(utc(2026, 10, 28, 17)) == [DateInterval(start: utc(2026, 10, 28, 12), end: utc(2026, 10, 28, 17))],
                     "28 October, only London has changed back: five hours")
        suite.expect(LuskoMeetingPlan.make(on: utc(2026, 3, 8, 17), home: newYork, cities: two).starts.count == 92
                        && LuskoMeetingPlan.make(on: utc(2026, 11, 1, 17), home: newYork, cities: two).starts.count == 100,
                     "the days the clocks change have 23 and 25 hours")

        // Quarter-hour zones: 08:00 to 17:00 in Kathmandu is 02:15 to 11:15 UTC, in London (January) 08:00 to 17:00.
        let quarter = LuskoMeetingPlan.make(on: utc(2026, 1, 15, 12), home: TimeZone(identifier: "Europe/London")!,
                                            cities: [city("Kathmandu", suite), city("London", suite)])
        suite.expect(quarter.sharedSpans == [DateInterval(start: utc(2026, 1, 15, 8), end: utc(2026, 1, 15, 11, 15))],
                     "Kathmandu and London share 08:00 to 11:15: got \(quarter.sharedSpans)")
        // Half-hour steps: a start must fit whole, so 11:00 is out where 11:15 ends the day.
        let halves = LuskoMeetingPlan.make(on: utc(2026, 1, 15, 12), home: TimeZone(identifier: "Europe/London")!,
                                           cities: [city("Kathmandu", suite), city("London", suite)], step: 30)
        if case .shared(let starts, _) = halves.answer {
            suite.expect(starts.count == 6 && starts.last == utc(2026, 1, 15, 10, 30), "six half-hour starts, the last 10:30: got \(starts.count)")
        } else { suite.expect(false, "half-hour steps still find the shared hours") }

        // Today: what is over is not offered.
        let later = LuskoMeetingPlan.make(on: utc(2026, 4, 14, 14, 10), home: newYork, cities: two, now: utc(2026, 4, 14, 14, 10))
        if case .shared(let starts, _) = later.answer {
            suite.expect(starts.first == utc(2026, 4, 14, 14, 15) && starts.count == 7, "at 14:10 UTC the next start is 14:15: got \(String(describing: starts.first))")
        } else { suite.expect(false, "there are still shared hours at 14:10 UTC") }
        suite.expect(LuskoMeetingPlan.make(on: utc(2026, 4, 14, 18), home: newYork, cities: two, now: utc(2026, 4, 14, 18)).answer == .passed,
                     "at 18:00 UTC they are over")
        suite.expect(LuskoMeetingPlan.make(on: utc(2026, 4, 14, 18), home: newYork, cities: [two[0]]).answer == .tooFew,
                     "one city is not a meeting")

        // Other working hours move the answer: 09:00 to 17:00 gives 13:00 to 16:00 UTC.
        var hours = LuskoClockHours.standard
        hours.workStart = 540
        suite.expect(LuskoMeetingPlan.make(on: utc(2026, 4, 14, 16), home: newYork, cities: two, hours: hours).sharedSpans
                        == [DateInterval(start: utc(2026, 4, 14, 13), end: utc(2026, 4, 14, 16))],
                     "a 9 AM start leaves 13:00 to 16:00 UTC")
    }

    private static func meetingCompromise(_ suite: TestSuite) {
        let losAngeles = TimeZone(identifier: "America/Los_Angeles")!
        let three = ["Los Angeles", "London", "Tokyo"].map { city($0, suite) }
        let plan = LuskoMeetingPlan.make(on: utc(2026, 4, 14, 19), home: losAngeles, cities: three)
        suite.expect(plan.shared.isEmpty, "Los Angeles, London and Tokyo share no working hours")
        // 7 AM, 3 PM and 11 PM: only Tokyo is outside 07:00 to 22:00, by an hour.
        let expected = LuskoMeetingPlan.Compromise(start: utc(2026, 4, 14, 14), outside: 1, of: 3)
        suite.expect(plan.answer == .compromise(expected), "the compromise is 14:00 UTC with one of three outside: got \(plan.answer)")
        let words = LuskoTimeZonesStrings.en.compromise(expected, hours: .standard, in: losAngeles, format: format)
        suite.expect(words == "7:00 AM is the best fit: only 1 of 3 outside 7:00 AM\u{2013}\u{2060}10:00 PM.",
                     "and it says so: got \(words)")

        // No shared working hours, but everyone awake: 8 AM in Los Angeles is 5 PM in Berlin, minutes after work.
        let near = LuskoMeetingPlan.make(on: utc(2026, 4, 14, 19), home: losAngeles, cities: [three[0], city("Berlin", suite)])
        suite.expect(near.answer == .compromise(.init(start: utc(2026, 4, 14, 15), outside: 0, of: 2)),
                     "nobody in the night when it can be helped: got \(near.answer)")
    }

    // MARK: Settings

    @MainActor private static func settings(_ suite: TestSuite) {
        scratch { defaults in
            let fresh = LuskoTimeZonesSettings.read(defaults)
            suite.expect(fresh.cities.isEmpty && fresh.menuBar == .one && fresh.step == 15 && fresh.hours == .standard,
                         "a new install: no cities, one in the menu bar, 08:00 to 17:00, 15 minutes: got \(fresh)")
            var chosen = fresh
            chosen.cities = [city("San Francisco", suite), city("Kolkata", suite)]
            chosen.menuBar = .two
            chosen.hours.workStart = 540
            chosen.hours.awakeEnd = 1260
            chosen.step = 30
            chosen.write(to: defaults)
            suite.expect(LuskoTimeZonesSettings.read(defaults) == chosen, "what was chosen comes back after a relaunch")
            suite.expect(defaults.stringArray(forKey: "mixer.timeZones.cities") == ["America/Los_Angeles|San Francisco", "Asia/Kolkata|Kolkata"],
                         "cities are kept by zone and name")

            defaults.set(["Nowhere/Atlantis|Atlantis", "Europe/Paris|Paris", "Europe/Paris|Paris", "Europe/Rome"], forKey: "mixer.timeZones.cities")
            defaults.set(1200, forKey: "mixer.timeZones.workStart")
            defaults.set(7, forKey: "mixer.timeZones.step")
            defaults.set("sideways", forKey: "mixer.timeZones.menuBar")
            let repaired = LuskoTimeZonesSettings.read(defaults)
            suite.expect(repaired.cities.map(\.name) == ["Paris", "Rome"], "an unknown zone and a repeat are dropped: got \(repaired.cities)")
            suite.expect(repaired.hours.workStart == 480 && repaired.hours.workEnd == 1020 && repaired.step == 15 && repaired.menuBar == .one,
                         "a day that ends before it starts, a 7 minute step and an unknown style read as the defaults")
        }
        let registered = LuskoTimeZonesDefaults.registered
        suite.expect(Set(registered.keys) == Set(LuskoTimeZonesDefaults.allKeys) && registered["mixer.timeZones.hotkeyEnabled"] as? Bool == false,
                     "every preference is registered, and the shortcut is off until chosen")
    }

    /// The settings header says what is running: the clock while it ticks, and nothing special without it.
    @MainActor private static func header(_ suite: TestSuite) {
        scratch { defaults in
            func sentence(_ language: AppLanguage = .enUS) -> String? { LuskoTimeZonesSettings.runningSentence(language: language, in: defaults) }
            var settings = LuskoTimeZonesSettings.read(defaults)
            _ = LuskoMenuPlacement.set(.ownIcon, for: LuskoTimeZonesFeature.id, in: defaults, persistentDomain: nil)
            suite.expect(sentence() == nil, "header: an icon with no city shows no time, so nothing is running")
            settings.cities = [city("Tokyo", suite)]
            settings.write(to: defaults)
            suite.expect(sentence() == "On. The menu bar clock updates once a minute.",
                         "header: a city in the menu bar is a running clock (got \(sentence() ?? "nil"))")
            suite.expect(sentence(.de) == "Ein. Die Uhr in der Menüleiste stellt sich jede Minute.",
                         "header: the running clock in German")
            settings.menuBar = .icon
            settings.write(to: defaults)
            suite.expect(sentence() == nil, "header: icon only is not a clock")
            settings.menuBar = .two
            settings.write(to: defaults)
            suite.expect(sentence() != nil, "header: two cities are a clock")
            let removed = LuskoMenuPlacement.set(.off, for: LuskoTimeZonesFeature.id, in: defaults, persistentDomain: nil)
            suite.expect(removed && sentence() == nil, "header: without its icon no clock ticks")
        }
    }

    // MARK: Menu bar

    private static func menuBar(_ suite: TestSuite) {
        var settings = LuskoTimeZonesSettings()
        suite.expect(LuskoTimeZonesMenuBarText.make(settings: settings, now: utc(2026, 1, 15), format: format) == nil,
                     "no city pinned shows the icon")
        settings.cities = ["New York", "Tokyo", "London"].map { city($0, suite) }
        func text(_ hour: Int, _ minute: Int, _ format: LuskoClockFormat = format) -> LuskoTimeZonesMenuBarText {
            LuskoTimeZonesMenuBarText.make(settings: settings, now: utc(2026, 1, 15, hour, minute), format: format)!
        }
        // 15:59, 16:00 and 14:59 UTC are 10:59, 11:00 and 9:59 in New York.
        suite.expect(text(15, 59).lines == [.init(code: "NY", time: "10:59 AM")] && text(16, 0).lines == [.init(code: "NY", time: "11:00 AM")],
                     "one city: its code and time")
        suite.expect(text(15, 59).spoken == "New York, 10:59 AM", "VoiceOver hears the whole name")
        func width(_ hour: Int, _ minute: Int) -> CGFloat { LuskoTimeZonesMenuBarImage.size(of: text(hour, minute)).width }
        suite.expect(width(15, 59) == width(16, 0) && width(14, 59) == width(16, 0) && width(23, 0) == width(16, 0),
                     "10:59 AM, 11:00 AM, 9:59 AM and 6:00 PM take the same width")
        settings.menuBar = .two
        suite.expect(text(16, 0).lines == [.init(code: "NY", time: "11:00 AM"), .init(code: "TOK", time: "1:00 AM")], "two cities, two lines")
        suite.expect(width(15, 59) == width(16, 0) && LuskoTimeZonesMenuBarImage.size(of: text(16, 0)).height <= 22, "still one width, and it fits the menu bar")
        settings.menuBar = .icon
        suite.expect(LuskoTimeZonesMenuBarText.make(settings: settings, now: utc(2026, 1, 15), format: format) == nil, "icon only shows the icon")

        suite.expect(LuskoClockTimes.nextMinute(after: utc(2026, 1, 15, 10, 59).addingTimeInterval(12.4)) == utc(2026, 1, 15, 11, 0),
                     "the text changes on the minute, not 60 seconds after launch")
        suite.expect(LuskoClockTimes.nextMinute(after: utc(2026, 1, 15, 11, 0)) == utc(2026, 1, 15, 11, 1), "and once a minute")
    }

    private static func strings(_ suite: TestSuite) {
        let english = Dictionary(uniqueKeysWithValues: Mirror(reflecting: LuskoTimeZonesStrings.en).children.map { ($0.label!, $0.value as? String ?? "") })
        let german = Dictionary(uniqueKeysWithValues: Mirror(reflecting: LuskoTimeZonesStrings.de).children.map { ($0.label!, $0.value as? String ?? "") })
        suite.expect(english.count > 80 && german.count == english.count, "both languages have every string")
        for (key, text) in english {
            func values(_ text: String) -> Int { text.components(separatedBy: "%").count - 1 }
            suite.expect(!text.isEmpty && !(german[key] ?? "").isEmpty && values(text) == values(german[key] ?? ""),
                         "\(key) is filled in both languages and takes the same values")
        }
        let words = LuskoTimeZonesStrings.en
        suite.expect([0, 300, -45, 315].map(words.scrub(minutes:)) == ["Now", "5 h later", "45 min earlier", "5 h 15 min later"],
                     "the slider says where it is")
    }

    // MARK: The panel

    @MainActor private static func model(_ defaults: UserDefaults, now: Date, home: TimeZone = newYork, cities: [String],
                                         _ suite: TestSuite) -> LuskoTimeZonesModel {
        let model = LuskoTimeZonesModel(defaults: defaults, now: now, home: home, locale: Locale(identifier: "en_US"))
        for name in cities { model.add(city(name, suite)) }
        return model
    }

    @MainActor private static func slider(_ suite: TestSuite) {
        scratch { defaults in
            let model = model(defaults, now: utc(2026, 1, 15, 17, 30), home: TimeZone(identifier: "Europe/London")!,
                              cities: ["New York", "Kathmandu"], suite)
            @MainActor func times() -> [String] { model.rows.map { "\($0.city.name) \($0.time) \(LuskoTimeZonesStrings.en.day($0.day))" } }
            suite.expect(times() == ["London 5:30 PM Today", "New York 12:30 PM Today", "Kathmandu 11:15 PM Today"], "now: got \(times())")
            suite.expect(model.rows.map(\.isHere) == [true, false, false], "this Mac's own row comes first")
            model.scrub(to: 300)
            suite.expect(times() == ["London 10:30 PM Today", "New York 5:30 PM Today", "Kathmandu 4:15 AM Tomorrow"], "five hours on: got \(times())")
            model.scrub(bySteps: 1)
            suite.expect(times()[1] == "New York 5:45 PM Today" && model.scrubMinutes == 315, "an arrow key is 15 minutes")
            model.scrub(to: 5000)
            suite.expect(model.scrubMinutes == 1440 && times()[1] == "New York 12:30 PM Tomorrow", "it stops a day ahead: got \(times())")
            model.scrub(to: -5000)
            suite.expect(model.scrubMinutes == -1440 && times()[1] == "New York 12:30 PM Yesterday", "and a day back")
            model.scrub(to: 97)
            suite.expect(model.scrubMinutes == 90, "it lands on whole steps")
            model.backToNow()
            suite.expect(model.isNow && times()[1] == "New York 12:30 PM Today", "Now goes back")
            model.scrub(to: 60)
            model.update(now: utc(2026, 1, 15, 17, 31))
            suite.expect(times()[1] == "New York 1:31 PM Today", "the moved clocks still tick")
            // The Mac lands in Tokyo.
            model.backToNow()
            model.update(now: utc(2026, 1, 15, 17, 31), home: TimeZone(identifier: "Asia/Tokyo")!)
            suite.expect(times() == ["Tokyo 2:31 AM Today", "New York 12:31 PM Yesterday", "Kathmandu 11:16 PM Yesterday"], "a new zone, new days: got \(times())")
        }
    }

    @MainActor private static func cities(_ suite: TestSuite) {
        scratch { defaults in
            let model = model(defaults, now: utc(2026, 1, 15, 17, 30), cities: ["London", "Tokyo", "Kolkata"], suite)
            func names() -> [String] { LuskoTimeZonesSettings.read(defaults).cities.map(\.name) }
            suite.expect(names() == ["London", "Tokyo", "Kolkata"], "added cities are saved in order")
            suite.expect(!model.add(city("Tokyo", suite)) && names().count == 3, "a city is pinned once")
            model.move(city("Kolkata", suite), by: -1)
            suite.expect(names() == ["London", "Kolkata", "Tokyo"], "up one: got \(names())")
            model.move(city("London", suite), by: -1)
            model.move(city("Tokyo", suite), by: 1)
            suite.expect(names() == ["London", "Kolkata", "Tokyo"], "past either end nothing moves")
            model.remove(city("Kolkata", suite))
            suite.expect(names() == ["London", "Tokyo"], "removed")
            model.add(city("San Francisco", suite))
            model.add(city("Los Angeles", suite))
            suite.expect(names().suffix(2) == ["San Francisco", "Los Angeles"], "two cities may share a zone")
            for name in ["Paris", "Rome", "Madrid", "Dubai", "Seoul", "Sydney", "Lima", "Cairo", "Oslo"] { model.add(city(name, suite)) }
            suite.expect(names().count == 12 && model.isFull && !names().contains("Oslo"), "twelve is the limit: got \(names().count)")
            suite.expect(model.rows.count == 13 && model.rows[0].city.name == "New York", "and this Mac's row besides")

            // The home city pinned by hand is the Here row; there is no second one.
            model.remove(city("Cairo", suite))
            model.add(city("New York", suite))
            suite.expect(model.rows.count == 12 && model.rows.filter(\.isHere).map(\.city.name) == ["New York"], "no second row for here")
        }
    }

    @MainActor private static func typedInPanel(_ suite: TestSuite) {
        scratch { defaults in
            let model = model(defaults, now: utc(2026, 1, 15, 17, 30), cities: ["London"], suite)
            @MainActor func times() -> [String] { model.rows.map { "\($0.city.name) \($0.time) \(LuskoTimeZonesStrings.en.day($0.day))" } }
            model.text = "tok"
            suite.expect(model.matches.first?.name == "Tokyo" && model.query == nil, "letters search cities")
            model.text = "3pm berlin"
            suite.expect(model.matches.isEmpty && times() == ["New York 9:00 AM Today", "Berlin 3:00 PM Today", "London 2:00 PM Today"],
                         "a time moves every row, and the city asked about gets one: got \(times())")
            model.scrub(bySteps: 4)
            suite.expect(times()[1] == "Berlin 4:00 PM Today", "the slider moves on from the typed time")
            suite.expect(model.askedMoment == model.reference.addingTimeInterval(-3600), "and still knows the time that was typed")
            model.text = "3pm qqqq"
            suite.expect(model.scrubMinutes == 0 && times() == ["New York 12:30 PM Today", "London 5:30 PM Today"], "an unknown place changes nothing: got \(times())")
            model.text = "2026-11-01 1:30am new york"
            suite.expect(times().last == "London 5:30 AM Sun, Nov 1", "the first 1:30: got \(times())")
            model.showsSecond = true
            suite.expect(times().last == "London 6:30 AM Sun, Nov 1", "the second 1:30: got \(times())")
            model.backToNow()
            suite.expect(model.isNow && model.text.isEmpty && !model.showsSecond, "Now clears the field too")
        }
    }

    @MainActor private static func meetingInPanel(_ suite: TestSuite) {
        scratch { defaults in
            // Tuesday 14 April 2026, 11:00 in New York.
            let model = model(defaults, now: utc(2026, 4, 14, 15), cities: ["London", "Berlin"], suite)
            model.page = .meeting
            suite.expect(model.participants.map(\.name) == ["New York", "London", "Berlin"], "this Mac is in the meeting too")
            // Berlin stops at 15:00 UTC, so for today the shared hours are over and the finder opens on tomorrow.
            suite.expect(model.isMeetingDay(utc(2026, 4, 15, 16)), "it opens on the day that can still help")
            suite.expect(model.meeting.sharedSpans == [DateInterval(start: utc(2026, 4, 15, 12), end: utc(2026, 4, 15, 15))], "three hours: got \(model.meeting.sharedSpans)")
            suite.expect(model.meetingStart == utc(2026, 4, 15, 13), "9 AM here is suggested: got \(model.meetingStart)")
            model.moveMeetingStart(bySteps: 2)
            suite.expect(model.meetingStart == utc(2026, 4, 15, 13, 30), "an arrow key moves the start")
            model.toggle(city("Berlin", suite))
            suite.expect(model.participants.map(\.name) == ["New York", "London"]
                            && model.meeting.sharedSpans == [DateInterval(start: utc(2026, 4, 15, 12), end: utc(2026, 4, 15, 16))],
                         "without Berlin there is an hour more")
            suite.expect(model.meetingDays.count == 7 && model.meetingDays[0] == utc(2026, 4, 14, 4), "the strip starts today")
            model.moveMeetingDay(byDays: 7)
            suite.expect(model.isMeetingDay(utc(2026, 4, 22, 16)) && model.meetingDays[0] == utc(2026, 4, 21, 4), "a week on")
            model.chooseMeetingDay(utc(2026, 4, 1))
            suite.expect(model.isMeetingDay(utc(2026, 4, 14, 16)), "days gone by are not offered")
        }
    }

    @MainActor private static func copying(_ suite: TestSuite) {
        scratch { defaults in
            let model = model(defaults, now: utc(2026, 4, 14, 12), cities: ["London", "Tokyo"], suite)
            suite.expect(model.copyText == "New York: Tue, Apr 14, 8:00 AM\nLondon: Tue, Apr 14, 1:00 PM\nTokyo: Tue, Apr 14, 9:00 PM",
                         "one line per city: got \(model.copyText)")
            model.scrub(to: 240)
            suite.expect(model.copyText.hasSuffix("Tokyo: Wed, Apr 15, 1:00 AM"), "each city with its own date: got \(model.copyText)")
            model.page = .meeting
            model.toggle(city("Tokyo", suite))
            suite.expect(model.copyText == "New York: Tue, Apr 14, 10:00 AM\nLondon: Tue, Apr 14, 3:00 PM",
                         "the meeting's people at the meeting's time: got \(model.copyText)")
        }
    }
}
