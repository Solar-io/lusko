// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F additions. Auto-unpin timers (modelled on the Floaty app's "auto-unpin
// after N minutes").
//
// PURE and TEST-LINKED. Every function that needs the time takes it as an
// argument, either a `Date` or a `clock` closure, so a test can say what time
// it is. The deadline is WALL-CLOCK on purpose: a float pinned for 30 minutes
// is released 30 minutes later whether the Mac slept in between or the app was
// relaunched; the record carries the deadline in `config.json`.

import Foundation

enum LuskoFloatAutoUnpin {
    /// The quick choices in the float menu and the Settings picker.
    static let presetMinutes = [15, 30, 60]

    /// One day. A larger custom value is clamped to it rather than refused, so
    /// a typo never silently becomes "never".
    static let maxMinutes = 24 * 60

    /// Off is `nil`. Zero, negatives and non-numbers all mean off; anything
    /// past a day becomes a day.
    static func sanitize(_ minutes: Int?) -> Int? {
        guard let minutes, minutes > 0 else { return nil }
        return min(minutes, maxMinutes)
    }

    /// Arms the timer from `clock()`. A `nil` or non-positive setting clears
    /// both fields.
    static func arm(_ record: inout LuskoFloatRecord, minutes: Int?, clock: () -> Date) {
        guard let minutes = sanitize(minutes) else {
            record.unpinMinutes = nil
            record.unpinAt = nil
            return
        }
        record.unpinMinutes = minutes
        record.unpinAt = clock().addingTimeInterval(TimeInterval(minutes) * 60).timeIntervalSince1970
    }

    /// True once the deadline has been reached (not merely approached).
    static func isExpired(_ record: LuskoFloatRecord, clock: () -> Date) -> Bool {
        guard let at = record.unpinAt else { return false }
        return clock().timeIntervalSince1970 >= at
    }

    /// Ids whose timer has run out, in record order.
    static func expiredIDs(in records: [LuskoFloatRecord], clock: () -> Date) -> [String] {
        records.filter { isExpired($0, clock: clock) }.map(\.id)
    }

    /// The earliest deadline among the records that have one.
    static func nextDeadline(in records: [LuskoFloatRecord]) -> Date? {
        records.compactMap(\.unpinAt).min().map { Date(timeIntervalSince1970: $0) }
    }

    /// Whole minutes left, rounded UP so "0 min left" never shows while the
    /// float is still on screen. Nil when no timer is armed.
    static func minutesRemaining(_ record: LuskoFloatRecord, clock: () -> Date) -> Int? {
        guard let at = record.unpinAt else { return nil }
        let seconds = at - clock().timeIntervalSince1970
        return max(0, Int((seconds / 60).rounded(.up)))
    }

    /// "45", "45m", "45 min", "2h", "1.5h". Anything else is nil. The result
    /// is sanitised, so "0" and "-5" are nil too.
    static func parseCustom(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !trimmed.isEmpty else { return nil }
        let digits = CharacterSet(charactersIn: "0123456789.")
        let scalars = trimmed.unicodeScalars
        let numberPart = String(String.UnicodeScalarView(scalars.prefix { digits.contains($0) }))
        let suffix = String(String.UnicodeScalarView(scalars.dropFirst(numberPart.unicodeScalars.count)))
            .trimmingCharacters(in: .whitespaces)
        guard let value = Double(numberPart), value.isFinite else { return nil }
        let multiplier: Double
        switch suffix {
        case "", "m", "min", "mins", "minute", "minutes": multiplier = 1
        case "h", "hr", "hrs", "hour", "hours": multiplier = 60
        default: return nil
        }
        let minutes = (value * multiplier).rounded()
        guard minutes.isFinite, minutes <= Double(Int.max) / 2 else { return nil }
        return sanitize(Int(minutes))
    }
}
