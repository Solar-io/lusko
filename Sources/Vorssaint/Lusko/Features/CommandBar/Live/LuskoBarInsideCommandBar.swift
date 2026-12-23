// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Command Bar rows for LuskoBarInsideSearch: it reads the clipboard history, the Clipboard Organizer and the Scratchpad,
// and turns what was found into rows. APP-ONLY. Main thread.

import AppKit
import Carbon.HIToolbox

final class LuskoBarInsideSources {
    struct Rows {
        /// Found by name: ranked with every other row.
        var names: [CommandBarEntry] = []
        /// Found inside: placed after them (LuskoBarInsideSearch.arrange).
        var inside: [LuskoBarInsideSearch.Inside<CommandBarEntry>] = []
    }

    /// Called when a slow answer for the text in the field is in.
    var onResult: (() -> Void)? {
        didSet {
            local.onResult = onResult
            stored.onResult = onResult
            files.onResult = onResult
        }
    }

    var isAwaiting: Bool { local.isAwaiting || stored.isAwaiting || files.isAwaiting }

    private let corpus = LuskoBarInsideSearch.Corpus()
    private let local = LuskoBarDeferredSearch<LuskoBarInsideSearch.LocalResult>()
    private let stored = LuskoBarDeferredSearch<[LuskoBarInsideSearch.StoreMatch]>()
    private let queue = DispatchQueue(label: "cloud.noet.lusko.bar-search", qos: .userInitiated)
    /// Saved screenshot files, through Spotlight. Empty folders: the person has not turned it on.
    private let files = CommandBarFileSearch(expression: LuskoBarScreenshotFiles.expression, newestFirst: true)
    private var fileFolders: [String] = []
    private var fileIgnores: [String] = []

    func cancel() {
        local.cancel()
        stored.cancel()
        files.cancelPending()
    }

    /// The Organizer rows made so far, by row id: enough of each to say whether a paste would be fitted.
    private var storedClips: [String: (id: String, clip: ClipboardHistoryEntry)] = [:]

    func storedClip(rowID: String) -> (id: String, clip: ClipboardHistoryEntry)? { storedClips[rowID] }

    func reset() {
        local.reset()
        stored.reset()
        files.reset()
        storedClips = [:]
    }

    /// The bar is opening: the pads are read, and a large history is folded before the first letter.
    func prepare(clips: Bool, notes: Bool, screenshots: Bool) {
        if screenshots { _ = RecentCaptureService.shared }  // Loads its list the first time.
        fileFolders = screenshots ? LuskoScreenshotFolders.granted() : []
        fileIgnores = CommandBarFileSearchSupport.shippedIgnores + CommandBarFileSearchSupport.decodeList(
            UserDefaults.standard.string(forKey: DefaultsKey.commandBarFileIgnores) ?? "")
        if notes, AppFeature.scratchpad.isAvailable { _ = ScratchpadService.shared.loadForEmbedding() }
        guard clips, AppFeature.clipboardHistory.isAvailable else { return }
        let history = ClipboardHistoryService.shared
        let entries = history.entries
        guard !LuskoBarInsideSearch.isSmall(entries: entries, notes: []) else { return }
        let revision = history.entriesRevision
        let imageLabel = FeatureStrings.clipboard(L10n.shared.language).imageEntryLabel
        queue.async { [corpus] in corpus.warm(entries: entries, revision: revision, imageLabel: imageLabel) }
    }

    /// `limit` is set inside the clipboard category, where every match is wanted rather than a few.
    func rows(for query: String, bar: CommandBarFeatureStrings, clips: Bool, notes: Bool, screenshots: Bool, limit: Int?,
              close: @escaping () -> Void, paste: @escaping (ClipboardHistoryEntry) -> Void) -> Rows {
        let history = ClipboardHistoryService.shared
        let clips = clips && AppFeature.clipboardHistory.isAvailable
        let usesHistory = clips && CommandBarClipboardAccess.canUseHistory(
            captureEnabled: UserDefaults.standard.bool(forKey: DefaultsKey.clipboardHistoryEnabled),
            hasSavedItems: !history.entries.isEmpty)
        let entries = usesHistory ? history.entries : []
        let pads = notes && AppFeature.scratchpad.isAvailable
            ? ScratchpadService.shared.pads.map {
                LuskoBarInsideSearch.Note(id: $0.id, name: $0.name, text: $0.text, modifiedAt: $0.modifiedAt ?? .distantPast)
            }
            : []
        let imageLabel = FeatureStrings.clipboard(L10n.shared.language).imageEntryLabel

        let found = localResult(query, entries: entries, revision: history.entriesRevision, imageLabel: imageLabel,
                                pads: pads, limit: limit)
        let store = clips ? storeMatches(query) : []

        var rows = Rows()
        // Looked up again, so an item deleted since it was found is not offered.
        let mirroredIDs = store.map { $0.upstreamID.flatMap(UUID.init(uuidString:)) }
        let current = LuskoBarInsideSearch.current(
            entries, ids: Set((found.clipNames + found.clipInside).map(\.id) + mirroredIDs.compactMap { $0 }))
        func clipRow(_ entry: ClipboardHistoryEntry) -> CommandBarEntry {
            CommandBarCatalog.clipboardRow(entry, imageLabel: imageLabel, bar: bar, paste: paste)
        }
        rows.names = found.clipNames.compactMap { current[$0.id].map(clipRow) }
        for match in found.clipInside {
            guard let entry = current[match.id] else { continue }
            let row = clipRow(entry)
            rows.inside.append(.init(row: row.withSubtitle("\(bar.kindClipboard) · \(match.snippet)"), id: row.id,
                                     kind: .clip, phrase: match.phrase, date: match.date))
        }
        for (match, mirrored) in zip(store, mirroredIDs) {
            // The history's own search has already answered for an item it still holds, unless the two texts differ.
            if let mirrored, let entry = current[mirrored], match.body == nil || entry.text == match.body { continue }
            let row = storedRow(match, bar: bar, close: close)
            if match.isName {
                rows.names.append(row)
            } else {
                let subtitle = match.snippet.isEmpty ? bar.kindClipboard : "\(bar.kindClipboard) · \(match.snippet)"
                rows.inside.append(.init(row: row.withSubtitle(subtitle), id: row.id, kind: .clip,
                                         phrase: match.phrase, date: match.row.lastCopiedAt))
            }
        }

        let title = FeatureStrings.scratchpad(L10n.shared.language).pageTitle
        let names = Dictionary(pads.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        for match in found.noteNames {
            guard let name = names[match.id] else { continue }
            rows.names.append(noteRow(match.id, name: name, subtitle: title))
        }
        for match in found.noteInside {
            guard let name = names[match.id] else { continue }
            let row = noteRow(match.id, name: name, subtitle: "\(title) · \(match.snippet)")
            rows.inside.append(.init(row: row, id: row.id, kind: .note, phrase: match.phrase, date: match.date))
        }
        var captured: [Date] = []
        if screenshots, AppFeature.screenshot.isAvailable {
            // A capture that is also a clip already listed is shown once, as the clip.
            let listed = Set(current.values.compactMap(\.imageHash))
            let captures = RecentCaptureService.shared.entries
            let filterSensitive = UserDefaults.standard.bool(forKey: DefaultsKey.clipboardHistoryFilterSensitiveText)
            for match in LuskoBarInsideSearch.captureMatches(query, captures: captures, filterSensitive: filterSensitive) {
                guard let capture = captures.first(where: { $0.id == match.id }),
                      !listed.contains(LuskoImageText.hex(capture.screenshotDigest)) else { continue }
                let row = captureRow(capture, subtitle: match.snippet, close: close)
                rows.inside.append(.init(row: row, id: row.id, kind: .screenshot, phrase: match.phrase, date: match.date))
                captured.append(match.date)
            }
        }
        if screenshots, !fileFolders.isEmpty, LuskoBarInsideSearch.searchesInside(query) {
            rows.inside += fileRows(query, captured: captured, close: close)
        } else {
            files.cancelPending()
        }
        return rows
    }

    /// Saved screenshot files with the words in them. Only the name is shown, and the file is not opened to draw its row.
    private func fileRows(_ query: String, captured: [Date],
                          close: @escaping () -> Void) -> [LuskoBarInsideSearch.Inside<CommandBarEntry>] {
        guard let paths = files.cachedPaths(for: query) else {
            files.schedule(query: query, scopes: fileFolders, patterns: fileIgnores)
            return []
        }
        files.cancelPending()
        let kind = FeatureStrings.recentCaptures(L10n.shared.language).screenshot
        let home = NSHomeDirectory()
        // The index only says every word is in the picture, so a phrase of several words is not claimed.
        let phrase = query.split(whereSeparator: \.isWhitespace).count == 1
        return paths.lazy.compactMap { path -> LuskoBarInsideSearch.Inside<CommandBarEntry>? in
            let made = self.files.created(path)
            // Already listed as Lusko's own capture of the same shot.
            guard !LuskoBarScreenshotFiles.isSameShot(made, as: captured) else { return nil }
            let url = URL(fileURLWithPath: path)
            let folder = CommandBarFileSearchSupport.abbreviating(url.deletingLastPathComponent().path, homeDirectory: home)
            let row = CommandBarEntry(
                id: LuskoBarScreenshotFiles.rowID(path),
                title: url.lastPathComponent,
                subtitle: "\(kind) · \(folder)",
                icon: .symbol("photo"),
                countsUsage: false,
                revealPath: path,
                run: { _ in
                    close()
                    guard FileManager.default.fileExists(atPath: path) else {
                        QuickToolHUD.show(icon: "doc.questionmark", message: url.lastPathComponent)
                        return
                    }
                    NSWorkspace.shared.open(url)
                })
            return .init(row: row, id: row.id, kind: .screenshot, phrase: phrase, date: made ?? .distantPast)
        }
        .prefix(LuskoBarInsideSearch.Kind.screenshot.limit)
        .map { $0 }
    }

    private func captureRow(_ capture: RecentCaptureEntry, subtitle snippet: String,
                            close: @escaping () -> Void) -> CommandBarEntry {
        let strings = FeatureStrings.recentCaptures(L10n.shared.language)
        let taken = DateFormatter.localizedString(from: capture.createdAt, dateStyle: .short, timeStyle: .short)
        return CommandBarEntry(
            id: "capture.\(capture.id.uuidString)",
            title: "\(strings.screenshot) · \(taken)",
            subtitle: snippet,
            icon: .symbol("camera.viewfinder"),
            countsUsage: false,
            run: { _ in
                close()
                RecentCaptureService.shared.open(capture)
            })
    }

    private func localResult(_ query: String, entries: [ClipboardHistoryEntry], revision: Int, imageLabel: String,
                             pads: [LuskoBarInsideSearch.Note], limit: Int?) -> LuskoBarInsideSearch.LocalResult {
        guard !entries.isEmpty || !pads.isEmpty else {
            local.cancel()
            return .init()
        }
        let nameLimit = limit ?? LuskoBarInsideSearch.clipNameLimit
        let clipLimit = limit ?? LuskoBarInsideSearch.Kind.clip.limit
        if LuskoBarInsideSearch.isSmall(entries: entries, notes: pads) {
            local.cancel()
            return corpus.search(query, entries: entries, revision: revision, imageLabel: imageLabel, notes: pads,
                                 nameLimit: nameLimit, clipLimit: clipLimit)
        }
        let changed = pads.map { "\($0.id)\($0.modifiedAt.timeIntervalSinceReferenceDate)\($0.name)" }.joined()
        let key = [query, "\(revision)", "\(entries.count)", "\(nameLimit)", imageLabel, changed].joined(separator: "\u{0}")
        if let value = local.value(for: key) {
            local.cancel()
            return value
        }
        local.schedule(key, on: queue) { [corpus] cancelled in
            corpus.search(query, entries: entries, revision: revision, imageLabel: imageLabel, notes: pads,
                          nameLimit: nameLimit, clipLimit: clipLimit, cancelled: cancelled)
        }
        return .init()
    }

    /// What the Organizer holds, when it is on and its store is open. Searched on its own queue.
    private func storeMatches(_ query: String) -> [LuskoBarInsideSearch.StoreMatch] {
        let engine = MainActor.assumeIsolated { LuskoClipService.shared.engine }
        guard LuskoBarInsideSearch.searchesInside(query), let engine, let store = engine.store else {
            stored.cancel()
            return []
        }
        if let value = stored.value(for: query) {
            stored.cancel()
            return value
        }
        let filterSensitive = UserDefaults.standard.bool(forKey: DefaultsKey.clipboardHistoryFilterSensitiveText)
        stored.schedule(query, on: engine.queue) { cancelled in
            LuskoBarInsideSearch.storeMatches(store, query: query, filterSensitive: filterSensitive, cancelled: cancelled)
        }
        return []
    }

    private func storedRow(_ match: LuskoBarInsideSearch.StoreMatch, bar: CommandBarFeatureStrings,
                           close: @escaping () -> Void) -> CommandBarEntry {
        let icon: CommandBarEntry.Icon
        switch match.row.kind {
        case .text: icon = .symbol("doc.on.clipboard")
        case .image: icon = .symbol("photo")
        case .files: icon = match.filePaths.first.map { .filePath($0) } ?? .symbol("folder")
        }
        let id = match.row.id
        // An image is never fitted; anything with a body is text.
        if match.row.kind != .image {
            storedClips["clipboard.organizer.\(id)"] = (id, ClipboardHistoryEntry(
                text: match.body ?? "", kind: match.row.kind == .files ? .files : .text, filePaths: match.filePaths))
        }
        return CommandBarEntry(
            id: "clipboard.organizer.\(id)",
            title: match.row.preview,
            subtitle: bar.kindClipboard,
            icon: icon,
            trouble: Permissions.shared.accessibility ? nil : .needsPermission,
            countsUsage: false,
            run: { _ in
                close()
                // The history's own rows refuse a password field the same way.
                guard !IsSecureEventInputEnabled() else {
                    NSSound.beep()
                    return
                }
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
                    NSSound.beep()
                    return
                }
                MainActor.assumeIsolated {
                    ClipboardHistoryService.shared.rememberPasteTarget()
                    LuskoClipPaste.paste(rowID: id, service: .shared)
                }
            })
    }

    private func noteRow(_ id: UUID, name: String, subtitle: String) -> CommandBarEntry {
        CommandBarEntry(
            id: "note.\(id.uuidString)",
            title: name,
            subtitle: subtitle,
            icon: .symbol("note.text"),
            countsUsage: false,
            run: { _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    let scratchpad = ScratchpadService.shared
                    guard scratchpad.loadForEmbedding() else { return }
                    scratchpad.selectPad(id)
                    scratchpad.show()
                }
            })
    }
}
