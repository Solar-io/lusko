// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Time Zones: when can everyone meet? TEST-LINKED, Foundation only, pure. One day of this Mac's calendar is cut into
// steps of 15 or 30 minutes; a step is a good start when it falls inside every city's working hours, at the offsets
// that day has. When there is none, the least bad start is named as a compromise, never dressed up as a match.

import Foundation

struct LuskoMeetingPlan: Equatable {
    /// One city's day, cut into runs of the same phase, for its timeline.
    struct Lane: Equatable {
        struct Run: Equatable {
            let phase: LuskoClockHours.Phase
            /// Steps from the start of the day, end not included.
            let range: Range<Int>
        }

        let city: LuskoCity
        let runs: [Run]
    }

    struct Compromise: Equatable {
        let start: Date
        /// How many cities would be outside the awake hours (07:00 to 22:00).
        let outside: Int
        let of: Int
    }

    enum Answer: Equatable {
        /// Every start where everyone is at work, and the one to suggest.
        case shared(starts: [Date], best: Date)
        case compromise(Compromise)
        /// There were shared hours today, and they are over.
        case passed
        /// Fewer than two cities to compare.
        case tooFew
    }

    /// The first moment of the day and one moment per step after it. A clock-change day has 92 or 100 quarter hours.
    let starts: [Date]
    let dayEnd: Date
    let lanes: [Lane]
    /// The steps in which everyone is at work, as runs, including any already past.
    let shared: [Range<Int>]
    let answer: Answer

    /// The shared hours as times: "8:00 AM to 12:00 PM".
    var sharedSpans: [DateInterval] {
        shared.map { DateInterval(start: date(atStep: $0.lowerBound), end: date(atStep: $0.upperBound)) }
    }

    func date(atStep step: Int) -> Date {
        step < starts.count ? starts[max(0, step)] : dayEnd
    }

    func step(at date: Date) -> Int {
        starts.lastIndex { $0 <= date } ?? 0
    }

    // MARK: Making one

    /// - Parameters:
    ///   - day: any moment of the day to look at, in this Mac's zone.
    ///   - now: starts before it are not offered. Nil offers the whole day.
    static func make(on day: Date, home: TimeZone, cities: [LuskoCity], hours: LuskoClockHours = .standard,
                     step: Int = 15, now: Date? = nil) -> LuskoMeetingPlan {
        let calendar = LuskoClockTimes.calendar(home)
        let dayStart = calendar.startOfDay(for: day)
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)
        let length = Double(step * 60)
        let starts = stride(from: dayStart.timeIntervalSince1970, to: dayEnd.timeIntervalSince1970, by: length)
            .map(Date.init(timeIntervalSince1970:))

        // Each city's minute of the day at each step, read from its own clock so a change during the day is right.
        let minutes = cities.map { city -> [Int] in
            let zone = city.timeZone
            return starts.map { LuskoClockTimes.minuteOfDay($0, in: zone) }
        }
        let phases = minutes.map { $0.map { hours.phase(atMinute: $0, length: step) } }
        let lanes = zip(cities, phases).map { Lane(city: $0, runs: runs($1)) }

        guard cities.count > 1 else {
            return LuskoMeetingPlan(starts: starts, dayEnd: dayEnd, lanes: lanes, shared: [], answer: .tooFew)
        }

        let isShared = starts.indices.map { index in phases.allSatisfy { $0[index] == .working } }
        let shared = runs(isShared).filter(\.value).map(\.range)
        let open = starts.indices.filter { now == nil || starts[$0] >= now! }
        let candidates = open.filter { isShared[$0] }

        let answer: Answer
        if !candidates.isEmpty {
            answer = .shared(starts: candidates.map { starts[$0] },
                             best: starts[best(of: candidates, shared: shared, starts: starts, home: home)])
        } else if !shared.isEmpty {
            answer = .passed
        } else {
            // Late in the day nothing may be left, so the whole day still counts then.
            let pool = open.isEmpty ? Array(starts.indices) : open
            func outside(_ index: Int) -> Int { phases.filter { $0[index] == .night }.count }
            // The fewest cities outside the awake hours decides. Among equals: on the hour here, then the shallowest
            // into anyone's night, then the least away from everyone's working day, then the earliest.
            let fewest = pool.map(outside).min() ?? 0
            let equals = pool.filter { outside($0) == fewest }
            let whole = equals.filter { LuskoClockTimes.minuteOfDay(starts[$0], in: home) % 60 == 0 }
            func cost(_ index: Int) -> (Int, Int, Int) {
                (minutes.map { hours.minutesIntoNight(atMinute: $0[index], length: step) }.max() ?? 0,
                 minutes.map { hours.minutesFromWork(atMinute: $0[index], length: step) }.reduce(0, +), index)
            }
            let chosen = (whole.isEmpty ? equals : whole).min { cost($0) < cost($1) } ?? 0
            answer = .compromise(Compromise(start: starts[chosen], outside: fewest, of: cities.count))
        }
        return LuskoMeetingPlan(starts: starts, dayEnd: dayEnd, lanes: lanes, shared: shared, answer: answer)
    }

    /// The start to suggest: on the hour here, near the middle of the shared time, so nobody meets at the very edge of
    /// their day. Without a whole hour in it, the first start.
    private static func best(of candidates: [Int], shared: [Range<Int>], starts: [Date], home: TimeZone) -> Int {
        let longest = shared.max { a, b in
            candidates.filter(a.contains).count < candidates.filter(b.contains).count
        } ?? 0..<starts.count
        let run = candidates.filter(longest.contains)
        guard let first = run.first, let last = run.last else { return candidates[0] }
        let middle = Double(first + last) / 2
        let whole = run.filter { LuskoClockTimes.minuteOfDay(starts[$0], in: home) % 60 == 0 }
        return whole.min { abs(Double($0) - middle) < abs(Double($1) - middle) } ?? first
    }

    private static func runs(_ phases: [LuskoClockHours.Phase]) -> [Lane.Run] {
        runs(phases).map { Lane.Run(phase: $0.value, range: $0.range) }
    }

    private static func runs<Value: Equatable>(_ values: [Value]) -> [(value: Value, range: Range<Int>)] {
        var out: [(value: Value, range: Range<Int>)] = []
        for (index, value) in values.enumerated() {
            if let last = out.last, last.value == value {
                out[out.count - 1].range = last.range.lowerBound..<(index + 1)
            } else {
                out.append((value, index..<(index + 1)))
            }
        }
        return out
    }
}
