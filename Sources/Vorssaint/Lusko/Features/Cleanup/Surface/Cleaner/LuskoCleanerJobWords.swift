// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner's window, what each job is called and says about itself. The eight jobs Cleaner already had are here; a job
// added later brings its own words with its screen (LuskoCleanerNewJobWords.swift). TEST-LINKED.

import Foundation

struct LuskoCleanerJobWords: Sendable {
    enum Risk: Sendable { case safe, look, permanent }

    var name: String
    /// Shorter, for the sidebar.
    var nav: String
    var symbol: String
    var risk: Risk
    /// Before a scan: an invitation, then what it finds, what it leaves alone and what starts ticked.
    var start: String
    var finds: String
    var leaves: String
    var ticks: String
    /// While it scans.
    var now: String
    /// When there is nothing to show.
    var nothing: String
    /// "3 backups".
    var count: @Sendable (Int) -> String
    /// One line for the Overview: "3 backups, oldest 2023".
    var say: @Sendable ([LuskoCleanerItem]) -> String
    /// What cannot be undone, in the job's own words, where "the files" would say it badly.
    var erase: String?
    /// Something to know once it is gone.
    var afterwards: String?

    static func of(_ job: LuskoCleanerJob, _ text: LuskoCleanerText, screenshotDays: Int) -> LuskoCleanerJobWords? {
        let s = text.s
        let days = text.count(\.nDays, screenshotDays)
        switch job {
        case .junk:
            return .init(name: s.junk, nav: s.junk, symbol: "broom", risk: .safe, start: s.junkStart, finds: s.junkFinds,
                         leaves: s.junkLeaves, ticks: s.junkTicks, now: s.junkNow, nothing: s.junkNothing,
                         count: { text.count(\.nItems, $0) }, say: { _ in s.safeNow })
        case .trash:
            return .init(name: s.trash, nav: s.trash, symbol: "trash", risk: .permanent, start: s.trashStart,
                         finds: s.trashFinds, leaves: s.trashLeaves, ticks: s.trashTicks, now: s.trashNow,
                         nothing: s.trashNothing, count: { text.count(\.nItems, $0) }, say: { _ in s.sayTrash })
        case .large:
            return .init(name: s.large, nav: s.largeShort, symbol: "externaldrive", risk: .look, start: s.largeStart,
                         finds: s.largeFinds, leaves: s.largeLeaves, ticks: s.largeTicks, now: s.largeNow,
                         nothing: s.largeNothing, count: { text.count(\.nFiles, $0) },
                         say: { items in
                             let old = items.filter { LuskoCleanerLargeFilter.old.matches($0) }.count
                             let files = text.count(\.nFiles, items.count)
                             return old == 0 ? files : text.fill(s.sayLarge, files, text.number(old))
                         })
        case .duplicates:
            return .init(name: s.duplicates, nav: s.duplicates, symbol: "square.on.square", risk: .look,
                         start: s.duplicatesStart, finds: s.duplicatesFinds, leaves: s.duplicatesLeaves,
                         ticks: s.duplicatesTicks, now: s.duplicatesNow, nothing: s.duplicatesNothing,
                         count: { text.count(\.nCopies, $0) },
                         say: { text.count(\.sayDuplicates, LuskoCleanerFacts.groups($0).count) })
        case .photos:
            return .init(name: s.photos, nav: s.photos, symbol: "photo", risk: .look, start: s.photosStart,
                         finds: s.photosFinds, leaves: s.photosLeaves, ticks: s.photosTicks, now: s.photosNow,
                         nothing: s.photosNothing, count: { text.count(\.nPhotos, $0) },
                         say: { text.count(\.sayPhotos, LuskoCleanerFacts.groups($0).count) })
        case .screenshots:
            return .init(name: s.screenshots, nav: s.screenshots, symbol: "dot.viewfinder", risk: .look,
                         start: s.screenshotsStart, finds: text.fill(s.screenshotsFinds, days),
                         leaves: s.screenshotsLeaves, ticks: s.screenshotsTicks, now: s.screenshotsNow,
                         nothing: s.screenshotsNothing, count: { text.count(\.nScreenshots, $0) },
                         say: { text.fill(s.sayScreenshots, text.number($0.count), days) })
        case .backups:
            return .init(name: s.backups, nav: s.backups, symbol: "iphone", risk: .look, start: s.backupsStart,
                         finds: s.backupsFinds, leaves: s.backupsLeaves, ticks: s.backupsTicks, now: s.backupsNow,
                         nothing: s.backupsNothing, count: { text.count(\.nBackups, $0) },
                         say: { items in
                             let backups = text.count(\.nBackups, items.count)
                             guard let oldest = items.compactMap(\.date).min() else { return backups }
                             return text.fill(s.sayBackups, backups, text.date(oldest, "y"))
                         })
        case .leftovers:
            return .init(name: s.leftovers, nav: s.leftovers, symbol: "puzzlepiece.extension", risk: .look,
                         start: s.leftoversStart, finds: s.leftoversFinds, leaves: s.leftoversLeaves,
                         ticks: s.leftoversTicks, now: s.leftoversNow, nothing: s.leftoversNothing,
                         count: { text.count(\.nItems, $0) },
                         say: { text.count(\.sayLeftovers, LuskoCleanerFacts.groups($0).count) })
        case .installers, .projects, .docker, .browsers:
            return nil
        }
    }

    /// A category of Junk, by the store's section.
    static func junk(_ section: String, _ s: LuskoCleanerStrings) -> (name: String, line: String) {
        switch section {
        case "safeCaches": return (s.caches, s.cachesText)
        case "developer": return (s.dev, s.devText)
        case "logs": return (s.logs, s.logsText)
        case "loginItems": return (s.orphans, s.orphansText)
        default: return (s.other, s.otherText)
        }
    }
}
