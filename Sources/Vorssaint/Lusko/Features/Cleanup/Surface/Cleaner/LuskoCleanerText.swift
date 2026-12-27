// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner's window, how it says a size, a count, an age and a date in the language the app speaks. TEST-LINKED.

import Foundation

struct LuskoCleanerText: Sendable {
    let language: AppLanguage
    let s: LuskoCleanerStrings
    /// Words the old page already had in every language.
    let old: LuskoCleanupStrings
    let locale: Locale

    /// `locale` arranges dates and times, in the app the way System Settings asks: region, 12 or 24 hours, first day.
    init(_ language: AppLanguage, locale: Locale? = nil) {
        self.language = language
        s = .localized(language)
        old = .localized(language)
        self.locale = locale ?? Locale(identifier: language.rawValue)
    }

    // MARK: Numbers

    func number(_ value: Int) -> String { value.formatted(.number.locale(locale)) }

    func count(_ forms: KeyPath<LuskoCleanerStrings, String>, _ value: Int) -> String {
        fill(LuskoCleanerStrings.form(s[keyPath: forms], value, language.countAgreement), number(value))
    }

    /// Puts the arguments into `%@`, or `%1$@` and `%2$@` in whichever order the sentence has them.
    func fill(_ format: String, _ arguments: String...) -> String {
        var text = format
        for (index, argument) in arguments.enumerated() {
            text = text.replacingOccurrences(of: "%\(index + 1)$@", with: argument)
        }
        return arguments.first.map { text.replacingOccurrences(of: "%@", with: $0) } ?? text
    }

    func pair(_ first: String, _ second: String) -> String { fill(s.pair, first, second) }

    /// Decimal units, as Finder counts: one decimal under 100 GB and under 10 MB, none otherwise.
    func sizeParts(_ bytes: Int64) -> (number: String, unit: String) {
        let units = s.units.components(separatedBy: "|")
        let mega = Double(max(0, bytes)) / 1_000_000
        func shown(_ value: Double, _ digits: Int) -> String {
            value.formatted(.number.precision(.fractionLength(digits)).locale(locale))
        }
        if mega >= 999_500 { return (shown(mega / 1_000_000, 1), units[3]) }
        if mega >= 999.5 { return (shown(mega / 1000, mega >= 99_950 ? 0 : 1), units[2]) }
        if mega >= 0.9995 { return (shown(mega, mega >= 9.95 ? 0 : 1), units[1]) }
        return (number(bytes <= 0 ? 0 : max(1, Int((mega * 1000).rounded()))), units[0])
    }

    func size(_ bytes: Int64) -> String {
        let (number, unit) = sizeParts(bytes)
        return number + "\u{a0}" + unit
    }

    // MARK: Ages and dates

    /// "1 yr 2 mo": for a table cell.
    func shortAge(days: Int) -> String {
        if days < 60 { return count(\.nDays, max(0, days)) }
        if days < 365 { return count(\.nMonths, Int((Double(days) / 30.4).rounded())) }
        let months = Int((Double(days) / 30.4).rounded())
        let years = count(\.yearsShort, months / 12)
        return months % 12 == 0 ? years : years + " " + count(\.monthsShort, months % 12)
    }

    /// "2 years 9 months": where there is room to say it.
    func longAge(days: Int) -> String {
        if days < 14 { return count(\.nDays, max(0, days)) }
        if days < 60 { return count(\.nWeeks, days / 7) }
        if days < 365 { return count(\.nMonths, Int((Double(days) / 30.4).rounded())) }
        let months = Int((Double(days) / 30.4).rounded())
        let years = count(\.nYears, months / 12)
        return months % 12 == 0 ? years : years + " " + count(\.nMonths, months % 12)
    }

    /// "5 minutes", "1 hour".
    func minutes(_ minutes: Int) -> String {
        Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .wide).locale(locale))
    }

    private func formatter(_ calendar: Calendar) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        return formatter
    }

    /// `template` in the order the language writes it.
    func date(_ date: Date, _ template: String, calendar: Calendar = .current) -> String {
        let formatter = formatter(calendar)
        formatter.setLocalizedDateFormatFromTemplate(template)
        return Self.spaced(formatter.string(from: date))
    }

    func day(_ date: Date, calendar: Calendar = .current) -> String { self.date(date, "yMMMMd", calendar: calendar) }

    /// "Tomorrow", else "Sunday, Dec 27".
    func nearDay(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                           to: calendar.startOfDay(for: date)).day ?? 0
        guard abs(days) < 2 else { return sentenceCased(self.date(date, "EEEEMMMd", calendar: calendar)) }
        let formatter = formatter(calendar)
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        formatter.doesRelativeDateFormatting = true
        return sentenceCased(formatter.string(from: date))
    }

    func time(hour: Int, minute: Int, calendar: Calendar = .current) -> String {
        let parts = DateComponents(year: 2026, month: 1, day: 5, hour: hour, minute: minute)
        return time(calendar.date(from: parts) ?? Date(), calendar: calendar)
    }

    func time(_ date: Date, calendar: Calendar = .current) -> String {
        let formatter = formatter(calendar)
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return Self.spaced(formatter.string(from: date))
    }

    /// "yesterday at 6:20 PM": a day and a time inside a sentence.
    func moment(_ date: Date, calendar: Calendar = .current) -> String {
        let formatter = formatter(calendar)
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        formatter.formattingContext = .middleOfSentence
        return Self.spaced(formatter.string(from: date))
    }

    /// The thin space macOS puts before AM and PM closes up in bold and large text.
    private static func spaced(_ text: String) -> String { text.replacingOccurrences(of: "\u{202f}", with: "\u{a0}") }

    private var gregorian: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        return calendar
    }

    /// 1 is Sunday, as in `Calendar`.
    func weekday(_ index: Int) -> String { gregorian.weekdaySymbols[min(max(index, 1), 7) - 1] }

    /// The letter in the round day button.
    func weekdayLetter(_ index: Int) -> String {
        gregorian.veryShortStandaloneWeekdaySymbols[min(max(index, 1), 7) - 1]
    }

    /// "2026-10" as "October 2026".
    func month(_ section: String) -> String {
        let parts = section.split(separator: "-").compactMap { Int($0) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        guard parts.count == 2, (1...12).contains(parts[1]),
              let first = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: 1)) else { return section }
        return sentenceCased(date(first, "yyyyLLLL", calendar: calendar))
    }

    /// When the automatic cleanup runs, inside a sentence.
    func runs(weekly: Bool, weekday: Int, hour: Int, minute: Int) -> String {
        let time = time(hour: hour, minute: minute)
        return weekly ? fill(s.everyWeekday, self.weekday(weekday), time) : fill(s.everyDay, time)
    }

    func sentenceCased(_ text: String) -> String { text.prefix(1).uppercased(with: locale) + text.dropFirst() }

    // MARK: Sentences

    /// A heading from a line that ended in a colon.
    static func heading(_ line: String) -> String {
        line.trimmingCharacters(in: CharacterSet(charactersIn: ":： "))
    }

    /// The runs of a sentence, `**` marking the bold ones.
    static func bolded(_ sentence: String) -> [(text: String, bold: Bool)] {
        sentence.components(separatedBy: "**").enumerated().filter { !$1.isEmpty }.map { ($1, $0 % 2 == 1) }
    }

    static func plain(_ sentence: String) -> String { sentence.replacingOccurrences(of: "**", with: "") }
}
