// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The refusals Filer's folder policy and discovery stand on (`LuskoRuleSafety`): folders that may never be watched, the standard home folders that are never
// moved themselves, and files that are not finished arriving. They were proved through the rules planner until Slice 12 removed it; these cases ask the
// functions directly, with hand-worked values. The folder policy that uses them is in `LuskoFilerTests`.

import Foundation

enum LuskoRulesSafetyTests {
    private static let home = "/Users/tester"

    static func run(_ suite: TestSuite) {
        suite.run("RulesSafety.refusedFolders") { refusedFolders(suite) }
        suite.run("RulesSafety.protectedItems_neverActedOn") { protectedItems(suite) }
        suite.run("RulesSafety.unfinishedDownloadsAndSettling") { unfinished(suite) }
    }

    private static func refusedFolders(_ suite: TestSuite) {
        let n = "RulesSafety.refusedFolders"
        func why(_ p: String, depth: Int = 0) -> String? { LuskoRuleSafety.refusedReason(forFolder: p, depth: depth, home: home) }
        for bad in ["/", "/System", "/System/Library/x", "/Library", "/Library/Application Support", "/Applications", "/Applications/Foo",
                    "/usr/local", "/bin", "/etc", "/Users", "/Volumes", "/private", "/tmp", "/dev",
                    "~/Library", "~/Library/Application Support/Mixer", "~/Library/Mail", "~/.Trash", "~/.ssh", "/Applications/Safari.app/Contents",
                    "~/Downloads/Thing.app", "~/Pictures/Photos Library.photoslibrary/originals"] {
            suite.expect(why(bad) != nil, "\(n): \(bad) is refused")
        }
        for good in ["~/Downloads", "~/Desktop", "~/Documents/Inbox", "/tmp/lusko-rules-1/in", "~/Library/Mobile Documents/com~apple~CloudDocs/Inbox", "~/Library/CloudStorage/OneDrive-HaloMD/Downloads", "/Volumes/Data/Inbox", "~"] {
            suite.expect(why(good) == nil, "\(n): \(good) is allowed: \(String(describing: why(good)))")
        }
        suite.expect(why("~", depth: 1)?.contains("home folder") == true, "\(n): the home root with subfolders is refused")
        suite.expect(why("~/../../System") != nil, "\(n): .. cannot sneak into /System")
        suite.expect(LuskoRuleSafety.refusedReason(forFolder: "~/Documents/LuskoData", home: home, appSupport: "~/Documents/LuskoData")?.contains("Lusko's own") == true,
                     "\(n): Lusko's own data folder is refused")
    }

    private static func protectedItems(_ suite: TestSuite) {
        let n = "RulesSafety.protectedItems_neverActedOn"
        for name in ["Documents", "Downloads", "Desktop", "Library", "Pictures", "Movies", "Music", "Public"] {
            suite.expect(LuskoRuleSafety.protectedItemReason(path: "\(home)/\(name)", isFolder: true, home: home)?.contains("is one of your standard folders") == true, "\(n): ~/\(name) is protected")
            suite.expect(LuskoRuleSafety.protectedItemReason(path: "\(home)/\(name)", isFolder: false, home: home) == nil, "\(n): a FILE named \(name) is only a file")
        }
        suite.expect(LuskoRuleSafety.protectedItemReason(path: "\(home)/Projects", isFolder: true, home: home) == nil, "\(n): the person's own folder is not protected")
        suite.expect(LuskoRuleSafety.protectedItemReason(path: "\(home)/Work/Documents", isFolder: true, home: home) == nil, "\(n): ~/Work/Documents is not ~/Documents")
        suite.expect(LuskoRuleSafety.protectedItemReason(path: "/Library", isFolder: true, home: home) != nil, "\(n): /Library is protected")
        suite.expect(LuskoRuleSafety.isStandardHomeFolder(path: "\(home)/Documents", home: home) && !LuskoRuleSafety.isStandardHomeFolder(path: "\(home)/Projects", home: home),
                     "\(n): the standard-folder test")
    }

    private static func unfinished(_ suite: TestSuite) {
        let n = "RulesSafety.unfinishedDownloadsAndSettling"
        for ext in ["download", "part", "partial", "crdownload", "tmp", "PART"] {
            suite.expect(LuskoRuleSafety.isIncomplete(fullName: "movie.\(ext)"), "\(n): .\(ext) is an unfinished download")
        }
        suite.expect(!LuskoRuleSafety.isIncomplete(fullName: "movie.mp4") && !LuskoRuleSafety.isIncomplete(fullName: "part"), "\(n): a finished file and a bare name are not")
        let now = Date(timeIntervalSince1970: 1_000_000)
        var fresh = LuskoRuleFacts(path: "/work/in/a.pdf")
        fresh.size = 10
        fresh.dateModified = now.addingTimeInterval(-1)
        suite.expect(!LuskoRuleSafety.isSettled(fresh, previous: nil, requiresObservation: false, now: now), "\(n): modified a second ago is still changing")
        var old = fresh
        old.dateModified = now.addingTimeInterval(-10)
        suite.expect(LuskoRuleSafety.isSettled(old, previous: nil, requiresObservation: false, now: now), "\(n): ten seconds old is settled when no earlier look is required")
        suite.expect(!LuskoRuleSafety.isSettled(old, previous: nil, requiresObservation: true, now: now), "\(n): a first look never settles when a second is required")
        suite.expect(LuskoRuleSafety.isSettled(old, previous: LuskoRuleObservation(old), requiresObservation: true, now: now), "\(n): two equal looks settle")
        var grown = old
        grown.size = 11
        suite.expect(!LuskoRuleSafety.isSettled(grown, previous: LuskoRuleObservation(old), requiresObservation: true, now: now), "\(n): a file that grew between looks is not settled")
        var partial = old
        partial = LuskoRuleFacts(path: "/work/in/a.pdf.part")
        partial.dateModified = now.addingTimeInterval(-10)
        suite.expect(!LuskoRuleSafety.isSettled(partial, previous: nil, requiresObservation: false, now: now), "\(n): an unfinished download never settles")
    }
}
