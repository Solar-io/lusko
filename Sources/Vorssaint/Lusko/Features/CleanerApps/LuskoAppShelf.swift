// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Uninstall, the installed apps: how big each is, when it was last opened, and the order they stand in. macOS keeps no
// record for some apps; that is said as it is, because an app without a record may well be in daily use. PURE and
// TEST-LINKED: `Surface/CleanerApps/LuskoAppLibrary.swift` reads the disk.

import Foundation

struct LuskoInstalledApp: Identifiable, Equatable, Sendable {
    enum Opened: Equatable, Sendable {
        /// macOS has no date for it. Not the same as never opened.
        case noRecord
        case on(Date)
        /// It is running.
        case now
    }

    /// The path of the bundle.
    var id: String
    var name: String
    var bundleID: String?
    var opened: Opened
    /// Nil until it is measured.
    var bytes: Int64?

    var url: URL { URL(fileURLWithPath: id) }
}

enum LuskoAppSort: String, CaseIterable, Sendable { case opened, size, name }

/// How long an app sat unopened, longest first. The same steps as the map of large files.
enum LuskoAppAge: Int, CaseIterable, Sendable {
    case twoYears, oneYear, halfYear, recent, noRecord

    /// Its colour in `LuskoCleanerInk.ages`; none without a record.
    var shade: Int? { self == .noRecord ? nil : 3 - rawValue }
}

enum LuskoAppShelf {
    /// Half a year without being opened makes an app worth a look.
    static let unopenedDays = 180

    struct Group: Identifiable, Equatable {
        let age: LuskoAppAge
        let apps: [LuskoInstalledApp]
        var id: Int { age.rawValue }
        var bytes: Int64 { LuskoAppShelf.bytes(apps) }
    }

    static func bytes(_ apps: [LuskoInstalledApp]) -> Int64 { apps.reduce(0) { $0 + ($1.bytes ?? 0) } }

    /// Whole days since it was opened, nil without a record. A date in the future counts as today.
    static func days(_ opened: LuskoInstalledApp.Opened, now: Date) -> Int? {
        switch opened {
        case .noRecord: return nil
        case .now: return 0
        case .on(let date): return max(0, Int(now.timeIntervalSince(date) / 86_400))
        }
    }

    static func age(_ opened: LuskoInstalledApp.Opened, now: Date) -> LuskoAppAge {
        guard let days = days(opened, now: now) else { return .noRecord }
        return days < unopenedDays ? .recent : days < 365 ? .halfYear : days < 730 ? .oneYear : .twoYears
    }

    /// The apps with a record that is at least half a year old.
    static func unopened(_ apps: [LuskoInstalledApp], now: Date) -> [LuskoInstalledApp] {
        apps.filter { (days($0.opened, now: now) ?? 0) >= unopenedDays }
    }

    /// Last opened: longest ago first, no record at the end. Size: biggest first, not measured yet at the end.
    static func sorted(_ apps: [LuskoInstalledApp], by sort: LuskoAppSort) -> [LuskoInstalledApp] {
        func date(_ app: LuskoInstalledApp) -> Date {
            switch app.opened {
            case .on(let date): return date
            case .now: return .distantFuture
            // After everything, running apps too.
            case .noRecord: return .distantFuture
            }
        }
        func byName(_ a: LuskoInstalledApp, _ b: LuskoInstalledApp) -> Bool {
            let order = a.name.localizedStandardCompare(b.name)
            return order == .orderedSame ? a.id < b.id : order == .orderedAscending
        }
        return apps.sorted { a, b in
            switch sort {
            case .name: return byName(a, b)
            case .size:
                let (x, y) = (a.bytes ?? -1, b.bytes ?? -1)
                return x == y ? byName(a, b) : x > y
            case .opened:
                let (x, y) = (a.opened == .noRecord, b.opened == .noRecord)
                if x != y { return y }
                let (dateA, dateB) = (date(a), date(b))
                return dateA == dateB ? byName(a, b) : dateA < dateB
            }
        }
    }

    /// In the order of `sorted(by: .opened)`, cut where the age steps. Empty groups are left out.
    static func groups(_ apps: [LuskoInstalledApp], now: Date) -> [Group] {
        let sorted = sorted(apps, by: .opened)
        return LuskoAppAge.allCases.compactMap { step in
            let own = sorted.filter { age($0.opened, now: now) == step }
            return own.isEmpty ? nil : Group(age: step, apps: own)
        }
    }

    /// Groups that fit side by side in so many columns, in order. What has no record explains itself, so it keeps its own row.
    static func rows(_ groups: [Group], columns: Int) -> [[Group]] {
        var rows: [[Group]] = [], left = 0
        for group in groups {
            if group.age != .noRecord, group.apps.count <= left, !rows.isEmpty {
                rows[rows.count - 1].append(group)
                left -= group.apps.count
            } else {
                rows.append([group])
                left = columns - group.apps.count
            }
        }
        return rows
    }

    static func matching(_ apps: [LuskoInstalledApp], _ search: String) -> [LuskoInstalledApp] {
        let needle = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return apps }
        return apps.filter {
            $0.name.localizedCaseInsensitiveContains(needle) || ($0.bundleID?.localizedCaseInsensitiveContains(needle) ?? false)
        }
    }
}

extension LuskoCleanerText {
    /// The words of Uninstall, Startup and Disk Usage.
    var a: LuskoCleanerAppsStrings { .localized(language) }

    /// The form for the count, with the count and then `more` put in.
    func counted(_ forms: String, _ value: Int, _ more: String = "") -> String {
        fill(LuskoCleanerStrings.form(forms, value, language.countAgreement), number(value), more)
    }

    /// "Open now", "Today", "8 months ago", "No record".
    func opened(_ opened: LuskoInstalledApp.Opened, now: Date) -> String {
        if opened == .now { return a.openNow }
        guard let days = LuskoAppShelf.days(opened, now: now) else { return a.noRecord }
        return days == 0 ? a.today : fill(a.ago, shortAge(days: days))
    }
}
