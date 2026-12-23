// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What Lusko asks before it shares files another app sent it. TEST-LINKED.
//
// WHY. Any app on this Mac can call the Finder menu item with paths it picked itself, and Lusko may be allowed to read
// files that app is not. Without a question, that app could have a private file uploaded and read its link from the
// clipboard. So nothing is opened, zipped or uploaded until a person has seen what it is and clicked Share. There is
// deliberately no way to remember the answer. Files dropped on the icon or shared from the Shelf do not come here:
// the person did that in Lusko.

import Foundation

/// Which file or folder a path leads to: its disk and its number on it. A path that is itself a link has none.
struct LuskoShareIdentity: Equatable, Sendable {
    let device: Int32
    let inode: UInt64
    let isFolder: Bool

    init?(_ url: URL) {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        self.init(info)
    }

    /// The file that is open, whatever is at its path by now.
    init?(descriptor: Int32) {
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { return nil }
        self.init(info)
    }

    private init?(_ info: stat) {
        guard info.st_mode & S_IFMT != S_IFLNK else { return nil }
        device = info.st_dev
        inode = info.st_ino
        isFolder = info.st_mode & S_IFMT == S_IFDIR
    }
}

struct LuskoShareQuestion: Identifiable, Equatable {
    struct Item: Equatable {
        /// With every link in its path already followed: what would really be uploaded, not what it was called.
        let url: URL
        let isFolder: Bool
        /// The very file on the disk, so another one put in its place later is not taken for it.
        let identity: LuskoShareIdentity

        var name: String { LuskoShareQuestion.readable(url.lastPathComponent) }
        /// The folder it is in, with the home folder as `~`.
        var place: String {
            let path = url.deletingLastPathComponent().path, home = LuskoShareQuestion.home
            let short = path == home ? "~" : path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
            return LuskoShareQuestion.readable(short)
        }

        /// nil when there is no file or folder there. Looks at the path only, never inside.
        init?(_ url: URL) {
            let real = url.resolvingSymlinksInPath()
            guard real.isFileURL, let identity = LuskoShareIdentity(real) else { return nil }
            self.url = real
            self.isFolder = identity.isFolder
            self.identity = identity
        }
    }

    let id: Int
    let items: [Item]
    let account: LuskoShareAccount
    /// Another request came while this one was open. It was turned away, never put in this one's place.
    var turnedAnotherAway = false

    /// Every item, for the list: one from each folder first, so a file from somewhere unexpected is seen without
    /// scrolling. Nothing is ever left out or summed up as "and 40 more", where a private file could hide.
    var listed: [Item] {
        var seen: Set<String> = [], first: [Item] = [], rest: [Item] = []
        for item in items { if seen.insert(item.place).inserted { first.append(item) } else { rest.append(item) } }
        return first + rest
    }

    private static let home = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().path

    /// A name can hold line breaks and marks that turn text around, which would let it pass for another one.
    static func readable(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { scalar in
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator: return "\u{FFFD}"
            case .format where scalar != "\u{200C}" && scalar != "\u{200D}": return "\u{FFFD}"   // joiners in real words, emoji
            default: return scalar
            }
        }))
    }
}
