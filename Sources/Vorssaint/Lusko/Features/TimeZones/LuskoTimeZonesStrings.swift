// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Time Zones: its visible words, in English and German. One field per string, so a language that misses one does not
// build. A field ending in `Format` takes the same values as its English (`LuskoTimeZonesTests` checks it).
// TEST-LINKED.

import Foundation

struct LuskoTimeZonesStrings {
    // The tool
    let title: String
    let summary: String

    // The panel
    let clocks: String
    let findTime: String
    let viewLabel: String
    let copyTimes: String
    let copied: String
    let edit: String
    let done: String
    let settings: String
    let fieldPrompt: String
    let fieldLabel: String
    let clearField: String
    let here: String
    let today: String
    let tomorrow: String
    let yesterday: String
    let addFormat: String
    let removeFormat: String
    let moveUpFormat: String
    let moveDownFormat: String
    let added: String
    let nothingFoundFormat: String
    let unknownPlaceFormat: String
    let full: String
    let empty: String

    // Clock changes
    let forwardFormat: String
    let backFormat: String
    let askedFormat: String
    let askedHereFormat: String
    let skippedFormat: String
    let twiceFormat: String
    let firstTimeFormat: String
    let secondTimeFormat: String

    // The slider
    let slider: String
    let now: String
    let typedTime: String
    let laterFormat: String
    let earlierFormat: String
    let backToNow: String

    // Hours of the day
    let working: String
    let awake: String
    let night: String
    let daylightTime: String

    // Finding a time
    let date: String
    let previousWeek: String
    let nextWeek: String
    let startTime: String
    let everyoneFormat: String
    let spanFormat: String
    let spanJoiner: String
    let noShared: String
    let compromise: String
    let compromiseNoneFormat: String
    let compromiseFormat: String
    let passed: String
    let tryTomorrow: String
    let tooFew: String
    let tooFewTicked: String
    let includeFormat: String

    // The settings page
    let openTitle: String
    let openDetail: String
    let openButton: String
    let citiesHeader: String
    let citiesFooter: String
    let citiesEmpty: String
    let addCity: String
    let addCityPrompt: String
    let menuBarHeader: String
    let menuBarShows: String
    let menuBarIcon: String
    let menuBarOne: String
    let menuBarTwo: String
    let menuBarFooter: String
    let statusClock: String
    let hoursHeader: String
    let workingHours: String
    let workingHoursDetail: String
    let awakeHours: String
    let awakeHoursDetail: String
    let from: String
    let until: String
    let stepTitle: String
    let minutesFormat: String
    let resetHoursFormat: String
    let shortcutHeader: String
    let shortcutToggle: String
    let shortcutDetail: String
    let shortcutReset: String
    let shortcutConflict: String
    let shortcutTaken: String

    static let en = LuskoTimeZonesStrings(
        title: "Time Zones",
        summary: "See the time in the cities you work with, read \"3pm Berlin\" in your own time, and find a time everyone can meet. Works offline.",
        clocks: "Clocks",
        findTime: "Find a time",
        viewLabel: "View",
        copyTimes: "Copy times",
        copied: "Copied",
        edit: "Edit cities",
        done: "Done",
        settings: "Time Zones settings",
        fieldPrompt: "3pm Berlin, or a city to add",
        fieldLabel: "Convert a time or add a city",
        clearField: "Clear",
        here: "Here",
        today: "Today",
        tomorrow: "Tomorrow",
        yesterday: "Yesterday",
        addFormat: "Add %@",
        removeFormat: "Remove %@",
        moveUpFormat: "Move %@ up",
        moveDownFormat: "Move %@ down",
        added: "Added",
        nothingFoundFormat: "No city or time matches \"%@\".",
        unknownPlaceFormat: "No city called \"%@\". Try a larger one nearby.",
        full: "12 cities is the limit. Remove one to add another.",
        empty: "Add the cities you work with. Type a name above, or start with one of these.",
        forwardFormat: "Clocks go forward %1$@ on %2$@",
        backFormat: "Clocks go back %1$@ on %2$@",
        askedFormat: "%1$@ in %2$@, %3$@",
        askedHereFormat: "%1$@ here, %2$@",
        skippedFormat: "%1$@ does not exist in %2$@ on %3$@: the clocks go forward. Showing %4$@ instead.",
        twiceFormat: "%1$@ happens twice in %2$@ on %3$@: the clocks go back.",
        firstTimeFormat: "First (%@)",
        secondTimeFormat: "Second (%@)",
        slider: "Time travel",
        now: "Now",
        typedTime: "Typed time",
        laterFormat: "%@ later",
        earlierFormat: "%@ earlier",
        backToNow: "Back to now",
        working: "Working hours",
        awake: "Outside working hours",
        night: "Night",
        daylightTime: "daylight saving time",
        date: "Date",
        previousWeek: "Previous week",
        nextWeek: "Next week",
        startTime: "Start time",
        everyoneFormat: "Working hours overlap %@.",
        spanFormat: "%1$@ to %2$@",
        spanJoiner: " and ",
        noShared: "Working hours don't overlap.",
        compromise: "Compromise",
        compromiseNoneFormat: "%1$@ is the best fit: everyone is awake, not everyone is at work.",
        compromiseFormat: "%1$@ is the best fit: only %2$@ of %3$@ outside %4$@.",
        passed: "The shared hours are over for today.",
        tryTomorrow: "Try tomorrow",
        tooFew: "Add a city under Clocks to compare working hours.",
        tooFewTicked: "Tick at least two cities to compare working hours.",
        includeFormat: "Include %@",
        openTitle: "Clocks and meeting finder",
        openDetail: "Convert a time like \"3pm Berlin\", or find a time that works for everyone.",
        openButton: "Open",
        citiesHeader: "Cities",
        citiesFooter: "The top of the list shows in the menu bar. You can add up to 12 cities.",
        citiesEmpty: "No cities yet. Add one below.",
        addCity: "Add a city",
        addCityPrompt: "City name",
        menuBarHeader: "Menu bar",
        menuBarShows: "Show",
        menuBarIcon: "Icon only",
        menuBarOne: "One city",
        menuBarTwo: "Two cities",
        menuBarFooter: "Click it for all your cities. The width stays the same all day, so nothing beside it moves.",
        statusClock: "On. The menu bar clock updates once a minute.",
        hoursHeader: "Hours",
        workingHours: "Working hours",
        workingHoursDetail: "In each city's own time.",
        awakeHours: "Compromise hours",
        awakeHoursDetail: "Used when working hours don't overlap.",
        from: "From",
        until: "Until",
        stepTitle: "Offer start times every",
        minutesFormat: "%@ minutes",
        resetHoursFormat: "Reset to %@",
        shortcutHeader: "Shortcut",
        shortcutToggle: "Open with a shortcut",
        shortcutDetail: "Shows the clocks from any app.",
        shortcutReset: "Reset",
        shortcutConflict: "Something else already uses that shortcut.",
        shortcutTaken: "Another app uses this shortcut, so it does not open the clocks.")

    static let de = LuskoTimeZonesStrings(
        title: "Zeitzonen",
        summary: "Zeigt die Uhrzeit in den Städten, mit denen du arbeitest, rechnet \"15 Uhr Berlin\" in deine Zeit um und findet eine Zeit, zu der sich alle treffen können. Funktioniert offline.",
        clocks: "Uhren",
        findTime: "Zeit finden",
        viewLabel: "Ansicht",
        copyTimes: "Zeiten kopieren",
        copied: "Kopiert",
        edit: "Städte bearbeiten",
        done: "Fertig",
        settings: "Einstellungen für Zeitzonen",
        fieldPrompt: "15 Uhr Berlin oder eine Stadt",
        fieldLabel: "Zeit umrechnen oder Stadt hinzufügen",
        clearField: "Leeren",
        here: "Hier",
        today: "Heute",
        tomorrow: "Morgen",
        yesterday: "Gestern",
        addFormat: "%@ hinzufügen",
        removeFormat: "%@ entfernen",
        moveUpFormat: "%@ nach oben",
        moveDownFormat: "%@ nach unten",
        added: "Hinzugefügt",
        nothingFoundFormat: "Keine Stadt oder Zeit passt zu \"%@\".",
        unknownPlaceFormat: "Keine Stadt namens \"%@\". Versuche eine größere in der Nähe.",
        full: "Mehr als 12 Städte gehen nicht. Entferne eine, um eine andere hinzuzufügen.",
        empty: "Füge die Städte hinzu, mit denen du arbeitest. Tippe oben einen Namen ein oder beginne mit einer von diesen.",
        forwardFormat: "Uhren gehen am %2$@ um %1$@ vor",
        backFormat: "Uhren gehen am %2$@ um %1$@ zurück",
        askedFormat: "%1$@ in %2$@, %3$@",
        askedHereFormat: "%1$@ hier, %2$@",
        skippedFormat: "%1$@ gibt es in %2$@ am %3$@ nicht: Die Uhren werden vorgestellt. Angezeigt wird %4$@.",
        twiceFormat: "%1$@ gibt es in %2$@ am %3$@ zweimal: Die Uhren werden zurückgestellt.",
        firstTimeFormat: "Erstes Mal (%@)",
        secondTimeFormat: "Zweites Mal (%@)",
        slider: "Zeitreise",
        now: "Jetzt",
        typedTime: "Eingegebene Zeit",
        laterFormat: "%@ später",
        earlierFormat: "%@ früher",
        backToNow: "Zurück zu jetzt",
        working: "Arbeitszeit",
        awake: "Außerhalb der Arbeitszeit",
        night: "Nacht",
        daylightTime: "Sommerzeit",
        date: "Datum",
        previousWeek: "Vorherige Woche",
        nextWeek: "Nächste Woche",
        startTime: "Beginn",
        everyoneFormat: "Gemeinsame Arbeitszeit %@.",
        spanFormat: "von %1$@ bis %2$@",
        spanJoiner: " und ",
        noShared: "Keine gemeinsame Arbeitszeit.",
        compromise: "Kompromiss",
        compromiseNoneFormat: "%1$@ passt am besten: Alle sind wach, aber nicht alle in der Arbeitszeit.",
        compromiseFormat: "%1$@ passt am besten: nur %2$@ von %3$@ außerhalb von %4$@.",
        passed: "Die gemeinsamen Stunden sind für heute vorbei.",
        tryTomorrow: "Morgen versuchen",
        tooFew: "Füge unter Uhren eine Stadt hinzu, um Arbeitszeiten zu vergleichen.",
        tooFewTicked: "Wähle mindestens zwei Städte aus, um Arbeitszeiten zu vergleichen.",
        includeFormat: "%@ einbeziehen",
        openTitle: "Uhren und Terminfinder",
        openDetail: "Rechne eine Zeit wie \"15 Uhr Berlin\" um oder finde einen Termin, der für alle passt.",
        openButton: "Öffnen",
        citiesHeader: "Städte",
        citiesFooter: "Die obersten stehen in der Menüleiste. Bis zu 12 Städte sind möglich.",
        citiesEmpty: "Noch keine Städte. Füge unten eine hinzu.",
        addCity: "Stadt hinzufügen",
        addCityPrompt: "Name der Stadt",
        menuBarHeader: "Menüleiste",
        menuBarShows: "Anzeigen",
        menuBarIcon: "Nur Symbol",
        menuBarOne: "Eine Stadt",
        menuBarTwo: "Zwei Städte",
        menuBarFooter: "Ein Klick zeigt alle Städte. Die Breite bleibt den ganzen Tag gleich, damit sich daneben nichts verschiebt.",
        statusClock: "Ein. Die Uhr in der Menüleiste stellt sich jede Minute.",
        hoursHeader: "Stunden",
        workingHours: "Arbeitszeit",
        workingHoursDetail: "In der Ortszeit jeder Stadt.",
        awakeHours: "Kompromisszeit",
        awakeHoursDetail: "Gilt, wenn es keine gemeinsame Arbeitszeit gibt.",
        from: "Von",
        until: "Bis",
        stepTitle: "Beginn vorschlagen alle",
        minutesFormat: "%@ Minuten",
        resetHoursFormat: "Zurücksetzen auf %@",
        shortcutHeader: "Kurzbefehl",
        shortcutToggle: "Mit einem Kurzbefehl öffnen",
        shortcutDetail: "Zeigt die Uhren in jeder App.",
        shortcutReset: "Zurücksetzen",
        shortcutConflict: "Dieser Kurzbefehl wird schon verwendet.",
        shortcutTaken: "Eine andere App verwendet diesen Kurzbefehl, deshalb öffnet er die Uhren nicht.")

    static var current: LuskoTimeZonesStrings { LuskoLocale.language == .de ? .de : .en }

    // MARK: Put together

    func day(_ day: LuskoClockRow.Day) -> String {
        switch day {
        case .yesterday: return yesterday
        case .today: return today
        case .tomorrow: return tomorrow
        case .date(let text): return text
        }
    }

    func phase(_ phase: LuskoClockHours.Phase) -> String {
        switch phase {
        case .working: return working
        case .awake: return awake
        case .night: return night
        }
    }

    /// "Berlin, 3:00 PM, Tomorrow, UTC+01:00, daylight saving time", for VoiceOver.
    func spoken(_ row: LuskoClockRow) -> String {
        var parts = [row.city.name, row.time, day(row.day), row.offset]
        if row.isDaylightTime { parts.append(daylightTime) }
        parts.append(phase(row.phase))
        return parts.joined(separator: ", ")
    }

    /// "5 h 15 min", "30 min".
    func duration(minutes: Int) -> String {
        let hours = abs(minutes) / 60, rest = abs(minutes) % 60
        return [hours > 0 ? "\(hours) h" : nil, rest > 0 || hours == 0 ? "\(rest) min" : nil]
            .compactMap { $0 }.joined(separator: " ")
    }

    /// Where the slider is: "Now", "5 h later".
    func scrub(minutes: Int) -> String {
        if minutes == 0 { return now }
        return String(format: minutes > 0 ? laterFormat : earlierFormat, duration(minutes: minutes))
    }

    /// "Clocks go forward 1 h on Sun, Mar 8".
    func change(_ change: LuskoClockChange, in zone: TimeZone, format: LuskoClockFormat) -> String {
        String(format: change.minutes > 0 ? forwardFormat : backFormat, duration(minutes: change.minutes),
               format.day(change.date, in: zone))
    }

    func span(_ interval: DateInterval, in zone: TimeZone, format: LuskoClockFormat) -> String {
        String(format: spanFormat, format.time(interval.start, in: zone), format.time(interval.end, in: zone))
    }

    /// "Everyone is at work 8:00 AM to 12:00 PM."
    func everyone(_ spans: [DateInterval], in zone: TimeZone, format: LuskoClockFormat) -> String {
        String(format: everyoneFormat, spans.map { span($0, in: zone, format: format) }.joined(separator: spanJoiner))
    }

    func compromise(_ compromise: LuskoMeetingPlan.Compromise, hours: LuskoClockHours, in zone: TimeZone,
                    format: LuskoClockFormat) -> String {
        let start = format.time(compromise.start, in: zone)
        guard compromise.outside > 0 else { return String(format: compromiseNoneFormat, start) }
        return String(format: compromiseFormat, start, String(compromise.outside), String(compromise.of),
                      hoursText(hours.awakeStart, hours.awakeEnd, format: format))
    }

    /// "7:00 AM–10:00 PM" from minutes after midnight, kept on one line across the dash.
    func hoursText(_ start: Int, _ end: Int, format: LuskoClockFormat) -> String {
        clock(start, format: format) + "\u{2013}\u{2060}" + clock(end, format: format)
    }

    func clock(_ minute: Int, format: LuskoClockFormat) -> String {
        format.time(Date(timeIntervalSince1970: Double(minute % 1440) * 60), in: .gmt)
    }

    func filled(_ format: String, _ value: String) -> String { String(format: format, value) }
}
