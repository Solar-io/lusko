// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleanup, what the Cleaner page shows for the new groups: the start-screen switch, the found files, the pass and Undo.
// APP ONLY.

import AppKit
import SwiftUI

private func luskoBytes(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

private func luskoShortPath(_ path: String) -> String {
    let home = FilerDiscovery.realPath(NSHomeDirectory())
    return path == home || path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
}

private func luskoCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 6, content: content)
        .padding(11)
        .frame(maxWidth: 380, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(LuskoWash(0.05)))
}

/// The start screen: the switch, and Undo for the last pass when there is one.
struct LuskoCleanupStartCards: View {
    @ObservedObject var files: LuskoCleanupModel
    let words: LuskoCleanupStrings
    @AppStorage(DefaultsKey.cleanerLooksInFiles) private var looksInFiles = true

    var body: some View {
        luskoCard {
            Toggle(words.toggle, isOn: $looksInFiles)
                .font(.system(size: 12, weight: .medium))
            Text(words.toggleCaption)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if !files.undoable.isEmpty || files.undoResult != nil {
            luskoCard {
                if !files.undoable.isEmpty {
                    HStack {
                        Text(String(format: words.lastPassFormat, "\(files.undoable.count)"))
                            .font(.system(size: 12))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button(words.undo) { files.undo() }
                            .disabled(files.busy)
                    }
                }
                LuskoCleanupUndoReport(result: files.undoResult, words: words)
            }
        }
    }
}

/// What Undo cannot do for the Cleaner's part of a pass.
struct LuskoCleanupUndoNotes: View {
    let note: LuskoCleanupCleanerNote
    let words: LuskoCleanupStrings

    var body: some View {
        VStack(spacing: 4) {
            if note.unrecorded > 0 { Text(words.unrecordedNote).foregroundStyle(.orange) }
            if note.administrator > 0 { Text(words.administratorNote).foregroundStyle(.secondary) }
        }
        .font(.caption)
        .multilineTextAlignment(.center)
        .frame(maxWidth: 340)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The Cleaner's done screen after a clean with no files of yours in it: Undo, and what it did.
struct LuskoCleanupDoneUndo: View {
    @ObservedObject var files: LuskoCleanupModel
    let note: LuskoCleanupCleanerNote
    let words: LuskoCleanupStrings

    var body: some View {
        VStack(spacing: 8) {
            LuskoCleanupUndoNotes(note: note, words: words)
            LuskoCleanupUndoReport(result: files.undoResult, words: words)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: 340)
            if note.recorded > 0, !files.undoable.isEmpty {
                Button(words.undo) { files.undo() }
                    .controlSize(.large)
                    .disabled(files.busy)
            }
        }
    }
}

/// The menu bar panel's one row: what the last scan of your files found, and the way to the page where they are reviewed.
/// It never starts a scan.
struct LuskoCleanupPanelRow: View {
    @ObservedObject var files: LuskoCleanupModel
    let words: LuskoCleanupStrings
    /// Paths the Cleaner already lists.
    let claimed: [String]
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(DefaultsKey.cleanerLooksInFiles) private var looksInFiles = true

    var body: some View {
        let found = files.scan == .none ? 0
            : files.list.visible(excluding: claimed + files.duplicates.paths + files.similar.paths).reduce(0) { $0 + $1.bytes }
            + (files.duplicates.visible(excluding: claimed) + files.similar.visible(excluding: claimed)).reduce(0) { $0 + $1.reclaimable }
        if looksInFiles {
            HStack(spacing: 8) {
                Image(systemName: "externaldrive").foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(words.yourFiles).font(.system(size: 12, weight: .medium))
                    if found > 0 {
                        Text("\(luskoBytes(found)) \(l10n.s.uninstallerFoundTitle)")
                            .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                Spacer()
                Button(words.openCleaner) {
                    SettingsRouter.shared.cleanerTool = "system"
                    SettingsRouter.shared.request(FeatureSettingsDestination(.cleaner))
                    appDelegate()?.openSettingsWindow()
                }
                .controlSize(.small)
            }
            .padding(11)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(LuskoWash(0.05)))
        }
    }
}

/// What Undo did: how many came back, and each one that did not, with the reason.
struct LuskoCleanupUndoReport: View {
    let result: LuskoCleanupUndoResult?
    let words: LuskoCleanupStrings

    var body: some View {
        if let result {
            VStack(alignment: .leading, spacing: 3) {
                Text(String(format: words.restoredFormat, "\(result.restored.count)"))
                    .font(.system(size: 11.5))
                if !result.kept.isEmpty {
                    Text(words.notRestored).font(.system(size: 11.5)).foregroundStyle(.orange)
                    LuskoCleanupReasonList(lines: result.kept.map { ($0.entry.from, reason($0.reason)) })
                }
            }
        }
    }

    private func reason(_ reason: LuskoCleanupUndoReason) -> String {
        switch reason {
        case .occupied: return words.undoOccupied
        case .folderGone(let folder): return String(format: words.undoFolderGoneFormat, luskoShortPath(folder))
        case .emptied: return words.undoEmptied
        case .replaced: return words.undoReplaced
        case .blocked: return words.undoBlocked
        case .failed: return words.undoFailed
        }
    }
}

private struct LuskoCleanupReasonList: View {
    let lines: [(path: String, reason: String)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(lines, id: \.path) { line in
                    VStack(alignment: .leading, spacing: 0) {
                        Text((line.path as NSString).lastPathComponent)
                            .font(.system(size: 11, weight: .medium)).lineLimit(1).truncationMode(.middle)
                        Text(line.reason)
                            .font(.system(size: 10.5)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .help(luskoShortPath(line.path))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 120)
        .fixedSize(horizontal: false, vertical: lines.count < 4)
    }
}

/// The "Large and old files" group in the results list.
struct LuskoCleanupLargeSection: View {
    @ObservedObject var files: LuskoCleanupModel
    let words: LuskoCleanupStrings
    /// Paths the Cleaner already lists.
    let claimed: [String]
    /// The Trash row is ticked, which rules out ticking files.
    let blocked: Bool

    private var rows: [LuskoCleanupRow] { files.list.visible(excluding: claimed) }

    var body: some View {
        Section(words.yourFiles) {
            if files.scan == .running && !files.walked {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(String(format: words.scanningFormat, "\(files.progress.checked)"))
                        .font(.system(size: 11.5)).foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                    Button(words.stop) { files.stop() }
                }
            }
            if rows.isEmpty {
                if files.walked || files.scan == .finished {
                    Text(words.none).font(.system(size: 12)).foregroundStyle(.secondary)
                }
            } else {
                DisclosureGroup {
                    if blocked {
                        Text(words.filesBlocked).font(.caption2).foregroundStyle(.orange)
                    }
                    ForEach(rows) { row in fileRow(row) }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "externaldrive")
                            .font(.system(size: 14)).foregroundStyle(.secondary).frame(width: 20)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(words.groupTitle).font(.system(size: 13, weight: .medium))
                            Text(words.groupCaption)
                                .font(.system(size: 10.5)).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Text(luskoBytes(rows.reduce(0) { $0 + $1.bytes }))
                            .font(.system(size: 11.5)).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .padding(.vertical, 3)
                }
            }
            notes
        }
    }

    @ViewBuilder
    private var notes: some View {
        VStack(alignment: .leading, spacing: 4) {
            if files.progress.stopped { Text(words.stopped).foregroundStyle(.orange) }
            if !files.progress.denied.isEmpty {
                Text(String(format: words.deniedFormat, files.progress.denied.prefix(5).joined(separator: ", ")))
                    .foregroundStyle(.orange)
                Button(words.openSettings) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .controlSize(.small)
            }
            if !files.progress.stalled.isEmpty {
                Text(String(format: words.stalledFormat, files.progress.stalled.joined(separator: ", ")))
                    .foregroundStyle(.orange)
            }
            if files.incomplete { Text(words.incomplete).foregroundStyle(.orange) }
            Text(words.leftOut).foregroundStyle(.secondary)
        }
        .font(.caption2)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func fileRow(_ row: LuskoCleanupRow) -> some View {
        Toggle(isOn: Binding(
            get: { files.list.rows.first(where: { $0.path == row.path })?.include ?? false },
            set: { files.setInclude($0, path: row.path) }
        )) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.name).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                    Text(luskoShortPath((row.path as NSString).deletingLastPathComponent))
                        .font(.system(size: 10)).foregroundStyle(.tertiary)
                        .lineLimit(1).truncationMode(.head)
                    if let days = row.days, days >= LuskoLargeOldFiles.oldDays {
                        Text(String(format: words.untouchedFormat, "\(days)"))
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if row.synced {
                    Image(systemName: "icloud").foregroundStyle(.secondary).help(words.syncedMark)
                        .accessibilityLabel(words.syncedMark)
                }
                Text(luskoBytes(row.bytes))
                    .font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
            }
            .contentShape(Rectangle())
        }
        .toggleStyle(.checkbox)
        .disabled(blocked)
        .padding(.leading, 8)
        .padding(.vertical, 1)
        .help(luskoShortPath(row.path))
        .contextMenu {
            Button(L10n.shared.s.cleanerRevealInFinder) {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: row.path)])
            }
        }
    }
}

/// The "Duplicate files" group: each set of identical files, one of which always stays.
struct LuskoCleanupDuplicateSection: View {
    @ObservedObject var files: LuskoCleanupModel
    let words: LuskoCleanupStrings
    let claimed: [String]
    let blocked: Bool

    private var groups: [LuskoCleanupGroup] { files.duplicates.visible(excluding: claimed) }

    var body: some View {
        Section(words.duplicatesTitle) {
            if files.scan == .running && !files.comparedFiles {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    let comparing = files.comparingFiles ?? (0, 0)
                    Text(String(format: words.comparingFilesFormat, "\(comparing.done)", "\(comparing.of)"))
                        .font(.system(size: 11.5)).foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                    Button(words.stop) { files.stop() }
                }
            }
            if groups.isEmpty {
                if files.comparedFiles || files.scan == .finished {
                    Text(words.duplicatesNone).font(.system(size: 12)).foregroundStyle(.secondary)
                }
            } else {
                HStack(spacing: 8) {
                    Text(words.duplicatesCaption)
                        .font(.system(size: 10.5)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(words.selectExtras) { files.selectExtras(duplicates: nil, excluding: claimed) }
                        .disabled(blocked)
                }
                if blocked { Text(words.filesBlocked).font(.caption2).foregroundStyle(.orange) }
                ForEach(groups) { group in
                    DisclosureGroup {
                        ForEach(group.rows) { row in
                            LuskoCleanupGroupRow(files: files, groups: files.duplicates, words: words, row: row, claimed: claimed,
                                                 suggested: row.path == group.suggested, blocked: blocked)
                        }
                    } label: {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(group.rows[0].name).font(.system(size: 13, weight: .medium))
                                    .lineLimit(1).truncationMode(.middle)
                                Text(String(format: words.copiesFormat, "\(group.rows.count)"))
                                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(luskoBytes(group.reclaimable))
                                .font(.system(size: 11.5)).foregroundStyle(.secondary).monospacedDigit()
                            Button(words.selectExtras) { files.selectExtras(duplicates: group.id, excluding: claimed) }
                                .controlSize(.small)
                                .disabled(blocked)
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
        }
    }
}

/// The "Similar photos" group: each set of look-alikes with thumbnails and its own Select extras.
struct LuskoCleanupSimilarSection: View {
    @ObservedObject var files: LuskoCleanupModel
    let words: LuskoCleanupStrings
    let claimed: [String]
    let blocked: Bool

    private var groups: [LuskoCleanupGroup] { files.similar.visible(excluding: claimed) }

    var body: some View {
        Section(words.similarTitle) {
            if files.scan == .running {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    let comparing = files.comparingPhotos ?? (0, 0)
                    Text(String(format: words.comparingPhotosFormat, "\(comparing.done)", "\(comparing.of)"))
                        .font(.system(size: 11.5)).foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                    Button(words.stop) { files.stop() }
                }
            }
            if groups.isEmpty {
                if files.scan == .finished {
                    Text(words.similarNone).font(.system(size: 12)).foregroundStyle(.secondary)
                }
            } else {
                Text(words.similarCaption)
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if blocked { Text(words.filesBlocked).font(.caption2).foregroundStyle(.orange) }
                ForEach(groups) { group in
                    DisclosureGroup {
                        ForEach(group.rows) { row in
                            LuskoCleanupGroupRow(files: files, groups: files.similar, words: words, row: row, claimed: claimed,
                                                 suggested: row.path == group.suggested, blocked: blocked, thumbnail: true)
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Text(String(format: words.photosFormat, "\(group.rows.count)"))
                                .font(.system(size: 13, weight: .medium))
                            Spacer()
                            Text(luskoBytes(group.reclaimable))
                                .font(.system(size: 11.5)).foregroundStyle(.secondary).monospacedDigit()
                            Button(words.selectExtras) { files.selectExtras(similar: group.id, excluding: claimed) }
                                .controlSize(.small)
                                .disabled(blocked)
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
        }
    }
}

/// One file of a group. The last unticked one cannot be ticked.
struct LuskoCleanupGroupRow: View {
    @ObservedObject var files: LuskoCleanupModel
    /// Which of the page's groups the row is in.
    let groups: LuskoCleanupGroups
    let words: LuskoCleanupStrings
    let row: LuskoCleanupRow
    let claimed: [String]
    let suggested: Bool
    let blocked: Bool
    var thumbnail = false

    private var included: Bool { groups.groups.contains { $0.rows.contains { $0.path == row.path && $0.include } } }

    var body: some View {
        let canTick = groups.canTick(row.path, excluding: claimed)
        Toggle(isOn: Binding(get: { included },
                             set: { files.setInclude($0, path: row.path, excluding: claimed) })) {
            HStack(spacing: 8) {
                if thumbnail { LuskoCleanupThumbnail(path: row.path) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.name).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                    Text(luskoShortPath((row.path as NSString).deletingLastPathComponent))
                        .font(.system(size: 10)).foregroundStyle(.tertiary)
                        .lineLimit(1).truncationMode(.head)
                    if suggested {
                        Text(words.suggestedMark).font(.system(size: 10, weight: .medium)).foregroundStyle(.green)
                    }
                    if !row.offered {
                        Text(words.sharedMark).font(.system(size: 10)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer()
                if row.synced {
                    Image(systemName: "icloud").foregroundStyle(.secondary).help(words.syncedMark)
                        .accessibilityLabel(words.syncedMark)
                }
                Text(luskoBytes(row.bytes))
                    .font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
            }
            .contentShape(Rectangle())
        }
        .toggleStyle(.checkbox)
        .disabled(blocked || !canTick)
        .padding(.leading, 8)
        .padding(.vertical, 1)
        .help(canTick ? luskoShortPath(row.path) : (row.offered ? words.lastCopyNote : words.sharedMark))
        .contextMenu {
            Button(L10n.shared.s.cleanerRevealInFinder) {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: row.path)])
            }
        }
    }
}

/// Read only when its row comes on screen, on a thread that may not download.
private struct LuskoCleanupThumbnail: View {
    let path: String
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5).fill(LuskoWash(0.08))
            if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fit) }
        }
        .frame(width: 84, height: 64)
        .onAppear {
            guard image == nil else { return }
            let path = path
            // A thread of its own, since the rule against downloading stays on it.
            Thread.detachNewThread {
                LuskoCleanupThreads.forbidDownloads()
                guard let small = LuskoSimilarPhotos.thumbnail(path, side: 168) else { return }
                let made = NSImage(cgImage: small, size: .zero)
                DispatchQueue.main.async { image = made }
            }
        }
    }
}

/// From the click on "Move to Trash" until the person leaves: progress, then what moved, what did not, and Undo.
struct LuskoCleanupPassView: View {
    @ObservedObject var files: LuskoCleanupModel
    let words: LuskoCleanupStrings
    let again: () -> Void
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        VStack(spacing: 12) {
            switch files.pass {
            case .finished(let result): finished(result)
            case .moving(let done, let total):
                ProgressView(value: Double(done), total: Double(max(total, 1))).frame(maxWidth: 260)
                Text(String(format: words.movingFormat, "\(done)", "\(total)")).foregroundStyle(.secondary)
            default:
                ProgressView()
                Text(l10n.s.cleanerCleaning).foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .padding(28)
        .frame(maxWidth: .infinity, minHeight: 320)
    }

    @ViewBuilder
    private func finished(_ result: LuskoCleanupPassResult) -> some View {
        let problem = !result.left.isEmpty || result.refused != nil
        Image(systemName: problem ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
            .font(.system(size: 46))
            .foregroundStyle(problem ? .orange : .green)
        Text(l10n.s.uninstallerDoneTitle).font(.system(size: 20, weight: .bold))
        if let cleaner = files.cleanerDone {
            Text(String(format: l10n.s.uninstallerFreedFormat, luskoBytes(cleaner.freed)))
                .font(.system(size: 13)).foregroundStyle(.secondary)
            if cleaner.failed > 0 {
                Text(l10n.s.uninstallerSomeFailed).font(.caption).foregroundStyle(.orange)
            }
        }
        Text(String(format: words.movedFormat, "\(result.moved.count)", luskoBytes(result.bytes)))
            .font(.system(size: 13, weight: .medium))
        Text(words.spaceNote).font(.caption).foregroundStyle(.secondary)
        if let refused = result.refused {
            Text(refused == .emptiesTrash ? words.bothKinds : words.noRecord)
                .font(.caption).foregroundStyle(.orange)
        }
        if !result.left.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(words.notMoved).font(.system(size: 11.5)).foregroundStyle(.orange)
                LuskoCleanupReasonList(lines: result.left.map { ($0.path, reason($0.reason)) })
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: 380, alignment: .leading)
        }
        LuskoCleanupUndoReport(result: files.undoResult, words: words)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: 380)
        LuskoCleanupUndoNotes(note: files.cleanerNote, words: words)
        HStack(spacing: 10) {
            // Nothing to offer when this pass moved things and none of them reached the record.
            if !files.undoable.isEmpty, !(files.cleanerNote.unrecorded > 0 && files.cleanerNote.recorded == 0) {
                Button(words.undo) { files.undo() }
                    .controlSize(.large)
                    .disabled(files.busy)
            }
            Button(l10n.s.cleanerAgain, action: again)
                .controlSize(.large)
                .disabled(files.busy)
        }
        .padding(.top, 6)
    }

    private func reason(_ reason: LuskoCleanupLeftReason) -> String {
        switch reason {
        case .moveFailed: return words.leftMoveFailed
        case .unconfirmed: return words.leftUnconfirmed
        case .noRecord: return words.noRecord
        case .lastCopy: return words.lastCopyNote
        case .keeperLost: return words.keeperLost
        case .refused(let why):
            switch why {
            case .gone: return words.leftGone
            case .changed: return words.leftChanged
            case .cloudOnly: return words.leftCloud
            case .link: return words.leftLink
            case .hardLink: return words.leftHardLink
            case .protected: return words.leftProtected
            case .notAFile, .otherVolume, .hidden, .inTrash, .system, .package: return words.leftNotOffered
            }
        }
    }
}
