// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner, the contract between the window, the engine and the finders: one screen per job. Types and protocols only.
// TEST-LINKED. Parallel work builds against these: add to them freely, but changing or removing one is agreed first.

import Foundation

enum LuskoCleanerJob: String, CaseIterable, Codable, Sendable {
    case junk, trash, large, duplicates, photos, screenshots, backups, leftovers
    case installers, projects, docker, browsers
}

/// One row of a job's results.
struct LuskoCleanerItem: Identifiable, Equatable, Sendable {
    enum Mark: Hashable, Sendable { case synced, suggestedKeep, recentlyUsed, builtHere, needsAdministrator }

    /// The path, or "docker:<image>", "browser:<bundle id>/<profile>/<kind>".
    var id: String
    var job: LuskoCleanerJob
    /// Category, duplicate group, project or browser.
    var section: String
    /// The real app name where there is one.
    var title: String
    var detail: String
    var path: String?
    /// What the scan saw; required to move a file or folder.
    var identity: LuskoCleanupIdentity?
    var bytes: Int64
    /// Taken, last opened or backed up.
    var date: Date?
    var marks: Set<Mark> = []
    /// False for the last copy of a group.
    var canTick = true
    var ticked = false
    /// No Trash, no Undo.
    var permanent = false
}

struct LuskoCleanerJobState: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case notScanned, scanning, ready, cleaning(done: Int, of: Int)
        case needsAccess, unavailable(String)
    }
    var phase = Phase.notScanned
    var items: [LuskoCleanerItem] = []
    var skippedByRules = 0
    /// What the last cleanup of this job did.
    var last: LuskoCleanerPassResult?
    /// While scanning, once there is something to count.
    var progress: Progress?
    /// What the scan has to say about this list, in the app's language: stopped early, folders macOS refused.
    var notes: [String] = []

    /// Files looked at, or files compared out of a known number.
    struct Progress: Equatable, Sendable {
        var done: Int
        var of: Int?
    }
}

struct LuskoCleanerPassResult: Equatable, Sendable {
    struct Left: Equatable, Sendable { var title: String; var reason: String }
    var removed: Int
    var bytes: Int64
    var left: [Left]
}

/// One undoable cleanup.
struct LuskoCleanerPass: Identifiable, Equatable, Sendable {
    var id: UUID
    var date: Date
    var job: LuskoCleanerJob
    var count: Int
    var bytes: Int64
}

/// A finder for one job. A source implements this; the engine runs it. Both calls block, off the main thread.
protocol LuskoCleanerSource: Sendable {
    var job: LuskoCleanerJob { get }
    func scan(rules: LuskoCleanerRules, cancel: LuskoDUCancel,
              found: ([LuskoCleanerItem]) -> Void) -> LuskoCleanerJobState.Phase
    func clean(_ items: [LuskoCleanerItem], mover: any LuskoCleanerMoving,
               progress: (Int) -> Void) -> LuskoCleanerPassResult
}

/// The only way a source moves something to the Trash. The engine implements it, with the Undo record.
protocol LuskoCleanerMoving: Sendable {
    /// `stillAllowed` runs immediately before the move. Nil on success, else the reason.
    func trash(_ path: String, expected: LuskoCleanupIdentity, bytes: Int64,
               stillAllowed: () -> Bool) -> String?
}

/// Files the shared walk hands to a finder, so installers need no second walk.
protocol LuskoCleanerFileFinder: Sendable {
    var job: LuskoCleanerJob { get }
    func item(for file: LuskoCleanupFile) -> LuskoCleanerItem?
    /// Asked again just before each removal. False leaves the file where it is.
    func stillOffered(_ path: String) -> Bool
}

extension LuskoCleanerFileFinder {
    func stillOffered(_ path: String) -> Bool { true }
}

/// Where the window can be opened.
enum LuskoCleanerRoute: Hashable {
    case overview, job(LuskoCleanerJob), uninstall(URL?), startup, diskUsage, schedule, whatsApp, options, undo
}
