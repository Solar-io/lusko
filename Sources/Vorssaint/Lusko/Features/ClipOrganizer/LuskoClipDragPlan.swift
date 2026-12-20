// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R1 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.7, G34 and G35). What dragging rows out of the window carries, worked out for the whole
// selection and held by a test: one writer per file, one string per text row, one temporary copy per image. The AppKit view only turns this into a dragging
// session, so a plan that drops a file or a row cannot hide behind code no test links. Foundation only, TEST-LINKED.
//
// An image row is never dragged as the store's own `<sha256>.png`: a drop that moved it would take the stored picture away. It goes out as a copy with a name
// a person can read, in a private folder that is deleted when the session ends.

import Foundation

struct LuskoClipDragPlan: Equatable {
    enum Writer: Equatable {
        case text(String)
        case file(URL)
        /// The store's picture, to be copied under `name` before it travels.
        case image(store: URL, name: String)
    }

    let writers: [Writer]

    /// The rows in the order given. A row with nothing to drag (a text row without a body, an image whose file is gone) adds nothing. A link row travels as paste
    /// sends it (`LuskoClipLinkPaste.texts`, the setting and the rules as they are), so the drop is the address the row shows and not the tracker URL.
    static func make(rows: [LuskoClipItem], cleaning: Bool, rules: URLCleaning.Rules, imageURL: (String) -> URL?, timeZone: TimeZone = .current) -> LuskoClipDragPlan {
        var writers: [Writer] = []
        var used = Set<String>()
        let rewritten = LuskoClipLinkPaste.texts(items: rows, enabled: cleaning, other: false, rules: rules)
        for (index, item) in rows.enumerated() {
            switch item.row.kind {
            case .text:
                if let body = rewritten[index] ?? item.body { writers.append(.text(body)) }
            case .files:
                writers += item.filePaths.map { .file(URL(fileURLWithPath: $0)) }
            case .image:
                guard let stored = item.row.imageName, let url = imageURL(stored) else { continue }
                writers.append(.image(store: url, name: imageName(for: item.row.lastCopiedAt, timeZone: timeZone, used: &used)))
            }
        }
        return LuskoClipDragPlan(writers: writers)
    }

    /// "Image 2024-10-12 at 14.03.22.png", and "... 2.png" for a second one in the same second.
    static func imageName(for date: Date, timeZone: TimeZone, used: inout Set<String>) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let base = "Image " + formatter.string(from: date)
        var name = base + ".png"
        var number = 2
        while used.contains(name) {
            name = base + " \(number).png"
            number += 1
        }
        used.insert(name)
        return name
    }

    /// What goes on the pasteboard: text and file URLs, with every image already copied. The folder holds the copies and is removed by `finish`.
    struct Staged {
        enum Item: Equatable {
            case text(String)
            case file(URL)
        }

        var items: [Item]
        var folder: URL?

        /// The session is over: the copies go. The store's own files and the files of a file row are never in this folder.
        func finish() {
            guard let folder else { return }
            try? FileManager.default.removeItem(at: folder)
        }

        /// How long the copies outlive the session. A receiver reads a dropped file after `draggingSession(endedAt:)` has fired: removing it there made Finder fail
        /// with -8058 and TextEdit insert a dead path (live VM run). With 30 s both worked.
        static let removalDelay: TimeInterval = 30

        /// Removes the copies after `delay`, off the main thread. A folder this misses (the app quits first) is taken by `LuskoClipDragPlan.sweep`.
        func finishLater(after delay: TimeInterval = Staged.removalDelay) {
            guard folder != nil else { return }
            let staged = self
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay) { staged.finish() }
        }
    }

    /// Copies each image into a new private folder (`0700`) under `parent` and returns what travels. An image that cannot be copied is left out.
    func stage(in parent: URL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)) -> Staged {
        var items: [Staged.Item] = []
        var folder: URL?
        for writer in writers {
            switch writer {
            case .text(let text):
                items.append(.text(text))
            case .file(let url):
                items.append(.file(url))
            case .image(let store, let name):
                if folder == nil {
                    let made = parent.appendingPathComponent("lusko-clip-drag-" + UUID().uuidString, isDirectory: true)
                    guard (try? FileManager.default.createDirectory(at: made, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil else { continue }
                    folder = made
                }
                guard let folder else { continue }
                let target = folder.appendingPathComponent(name)
                if (try? FileManager.default.copyItem(at: store, to: target)) != nil { items.append(.file(target)) }
            }
        }
        return Staged(items: items, folder: folder)
    }

    /// Folders left by a session that never ended (a crash): any older than this are removed before the next one is made.
    static func sweep(in parent: URL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true), olderThan age: TimeInterval = 3_600, now: Date = Date()) {
        let fileManager = FileManager.default
        guard let names = try? fileManager.contentsOfDirectory(atPath: parent.path) else { return }
        for name in names where name.hasPrefix("lusko-clip-drag-") {
            let url = parent.appendingPathComponent(name, isDirectory: true)
            guard let modified = (try? fileManager.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date, now.timeIntervalSince(modified) > age else { continue }
            try? fileManager.removeItem(at: url)
        }
    }
}
