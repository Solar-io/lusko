// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AVFoundation
import Darwin
import Foundation

/// Where recordings live before they become a file the person keeps.
///
/// A recording is a small folder holding the untouched master, so the editor
/// can always start over from the original pixels instead of from an already
/// rendered result. The person never sees the folder: they see a recording,
/// and then a video file wherever they chose to save it. Whether the folder
/// outlives its editor is the person's choice (`LuskoEditRetention`).
final class RecorderTakeStore: @unchecked Sendable {
    static let shared = RecorderTakeStore()

    enum AudioContainer: String, Sendable {
        case m4a, mov

        init(systemAudio: Bool, microphone: Bool) {
            self = systemAudio && microphone ? .mov : .m4a
        }
    }

    struct Take: Equatable, Sendable {
        let id: UUID
        let folder: URL
        let audioContainer: AudioContainer?

        init(id: UUID, folder: URL, audioContainer: AudioContainer? = nil) {
            self.id = id
            self.folder = folder
            self.audioContainer = audioContainer
        }

        var videoURL: URL {
            folder.appendingPathComponent(audioContainer.map { "audio." + $0.rawValue }
                ?? RecorderSupport.takeVideoName)
        }
        var pointerURL: URL { folder.appendingPathComponent(RecorderSupport.takePointerName) }
        var typingURL: URL { folder.appendingPathComponent(RecorderSupport.takeTypingName) }
        var editURL: URL { folder.appendingPathComponent(RecorderSupport.takeEditName) }

        /// Opened from a file, so there is no pointer track to keep in step.
        var isImported: Bool {
            FileManager.default.fileExists(atPath: importedURL.path)
        }

        /// What the opened file is called. Nil for a recording.
        var originalName: String? {
            guard let name = importedLines?.first,
                  !name.isEmpty, !name.contains("/"),
                  name.rangeOfCharacter(from: .controlCharacters) == nil
            else { return nil }
            return name
        }

        /// The folder a file opened by Edit File came from, for a copy that is saved next to it. Nil for anything else.
        var originalFolder: URL? {
            guard let lines = importedLines, lines.count == 2, lines[1].hasPrefix("/") else { return nil }
            return URL(fileURLWithPath: lines[1], isDirectory: true)
        }

        /// The name, and under it the folder when there is one to remember.
        private var importedLines: [String]? {
            guard let data = try? Data(contentsOf: importedURL), let text = String(data: data, encoding: .utf8)
            else { return nil }
            return text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        }

        fileprivate var importedURL: URL {
            folder.appendingPathComponent(RecorderSupport.takeImportedName)
        }

        /// The file the edit works from: the take's own copy, or a joined master
        /// this take wrote. Any other name in an edit is ignored.
        func masterURL(named name: String?) -> URL {
            guard let name, RecorderEditDocument.isJoinedMasterName(name) else { return videoURL }
            return folder.appendingPathComponent(name)
        }
    }

    private let manager = FileManager.default
    private let root: URL?
    private let lock = NSLock()
    private var audioLeases: [UUID: Int32] = [:]
    /// Takes an editor is working on, or is about to. Never expired and never listed as kept.
    private var held: Set<UUID> = []
    private static let keptName = "kept"

    init(root: URL? = PrivateFileStore.containerURL?
        .appendingPathComponent("Recordings", isDirectory: true)) {
        self.root = root
    }

    deinit {
        for descriptor in audioLeases.values { close(descriptor) }
    }

    // MARK: - Location

    /// Space left where recordings are written, the way the system reports it
    /// for something the person actually wants to keep.
    func freeBytes() -> Int64 {
        guard let root else { return 0 }
        let probe = manager.fileExists(atPath: root.path)
            ? root
            : manager.homeDirectoryForCurrentUser
        let values = try? probe.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }

    // MARK: - Lifecycle

    func makeTake(audioContainer: AudioContainer? = nil) -> Take? {
        lock.withLock {
            guard let root, !isSymbolicLink(root), !isSymbolicLink(root.deletingLastPathComponent())
            else { return nil }
            let id = UUID()
            let folder = root.appendingPathComponent(RecorderSupport.takeFolderName(id: id),
                                                     isDirectory: true)
            guard PrivateFileStore.createDirectory(at: folder, container: root.deletingLastPathComponent())
            else { return nil }
            let take = Take(id: id, folder: folder, audioContainer: audioContainer)
            if audioContainer != nil {
                guard let descriptor = try? lease(take) else {
                    try? manager.removeItem(at: folder)
                    return nil
                }
                audioLeases[id] = descriptor
            }
            // In use until deleted or its editor closes: a recording being written is never listed or expired.
            held.insert(id)
            return take
        }
    }

    func finishAudioCapture(_ take: Take, written: Bool) {
        lock.withLock {
            held.remove(take.id)
            guard let descriptor = audioLeases.removeValue(forKey: take.id) else { return }
            defer { close(descriptor) }
            if written, owns(take) {
                // Discovery can still recover a readable master if the app
                // stops before this marker is written or storage is full.
                PrivateFileStore.write(Data([1]), to: take.folder.appendingPathComponent("audio-ready"))
            }
        }
    }

    /// A directory lease needs no mutable lockfile and dies with the process.
    /// A second app instance cannot sweep or discard a live audio take.
    private func lease(_ take: Take) throws -> Int32 {
        guard ownsFolder(take) else { throw CocoaError(.fileNoSuchFile) }
        let descriptor = open(take.folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            let error = errno
            close(descriptor)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(error))
        }
        return descriptor
    }

    private func isSymbolicLink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
    }

    /// Gives an ordinary movie the same private, disposable master a screen
    /// recording gets. The copy is intentionally independent: edits or
    /// external changes to either file can never affect the other one.
    /// `name` is what the person opened, when that is a link to the file, and
    /// `folder` the one to remember for a copy saved next to it.
    func importVideo(at sourceURL: URL, named name: String? = nil, from folder: URL? = nil) -> Take? {
        guard let take = makeTake() else { return nil }
        guard importVideo(at: sourceURL, named: name, from: folder, into: take) else {
            delete(take)
            return nil
        }
        return take
    }

    /// The file operation is separate from choosing the private folder so the
    /// transactional contract can be exercised without touching app storage.
    func importVideo(at sourceURL: URL, named name: String? = nil, from folder: URL? = nil, into take: Take) -> Bool {
        guard let values = try? sourceURL.resourceValues(
            forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true,
              values.isSymbolicLink != true,
              let fileSize = values.fileSize,
              fileSize > 0,
              Self.canImport(fileSize: Int64(fileSize), availableBytes: freeBytes(at: take.folder))
        else { return false }

        do {
            try manager.copyItem(at: sourceURL, to: take.videoURL)
            let lines = [name ?? sourceURL.lastPathComponent] + (folder.map { [$0.path] } ?? [])
            PrivateFileStore.write(Data(lines.joined(separator: "\n").utf8), to: take.importedURL)
            return true
        } catch {
            try? manager.removeItem(at: take.videoURL)
            return false
        }
    }

    static func canImport(fileSize: Int64, availableBytes: Int64) -> Bool {
        guard fileSize > 0, availableBytes >= fileSize else { return false }
        return availableBytes - fileSize >= RecorderSupport.minimumFreeBytesToContinue
    }

    /// Keep one independent file for both preview and export. Its folder lives
    /// until the take closes, including while undo can still restore the image.
    func importImage(at sourceURL: URL, into take: Take) -> URL? {
        copyImage(at: sourceURL, into: take.folder)
    }

    /// The same private image copy is used by recordings and saved presets.
    /// The destination must already exist, so a closed recording stays closed.
    func copyImage(at sourceURL: URL, into directory: URL) -> URL? {
        guard let values = try? sourceURL.resourceValues(
            forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let fileSize = values.fileSize,
              Self.canImport(fileSize: Int64(fileSize), availableBytes: freeBytes(at: directory))
        else { return nil }

        let folder = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let destination = folder.appendingPathComponent(sourceURL.lastPathComponent)
        do {
            // Never recreate a take that closed while this import was queued.
            try manager.createDirectory(at: folder, withIntermediateDirectories: false,
                                        attributes: [.posixPermissions: 0o700])
            try manager.copyItem(at: sourceURL, to: destination)
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
            guard MediaSupport.imageThumbnail(at: destination, maxPixel: 1) != nil else {
                try? manager.removeItem(at: folder)
                return nil
            }
            return destination
        } catch {
            try? manager.removeItem(at: folder)
            return nil
        }
    }

    func freeBytes(at url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }

    /// Sharing never accepts a raw caller-supplied URL. The staged master must
    /// still be the regular file inside the exact private recording folder
    /// this store assigned to its id, with no symbolic-link escape.
    func owns(_ take: Take) -> Bool {
        guard ownsFolder(take), let videoValues = try? take.videoURL.resourceValues(
                forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              videoValues.isRegularFile == true,
              videoValues.isSymbolicLink != true,
              (videoValues.fileSize ?? 0) > 0
        else { return false }
        return true
    }

    private func ownsFolder(_ take: Take) -> Bool {
        guard let root, !isSymbolicLink(root), !isSymbolicLink(root.deletingLastPathComponent())
        else { return false }
        let expected = root.appendingPathComponent(RecorderSupport.takeFolderName(id: take.id),
                                                    isDirectory: true)
        guard take.folder.standardizedFileURL == expected.standardizedFileURL,
              let values = try? expected.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        else { return false }
        return values.isDirectory == true && values.isSymbolicLink != true
    }

    func delete(_ take: Take) {
        lock.withLock {
            try? manager.removeItem(at: take.folder)
            held.remove(take.id)
            if let descriptor = audioLeases.removeValue(forKey: take.id) { close(descriptor) }
        }
    }

    /// Turns a finished take into the file the person keeps. The take stays
    /// intact if either step fails, so the editor can still recover it.
    func saveDirectly(_ take: Take, to destination: URL) throws {
        try manager.copyItem(at: take.videoURL, to: destination)
        do {
            try manager.removeItem(at: take.folder)
        } catch {
            try? manager.removeItem(at: destination)
            throw error
        }
    }

    /// A completed audio file is its own recovery record. This also finds
    /// legacy audio-only takes named take.mov and fragments readable after
    /// interruption, with no registration gap after AVAssetWriter finishes.
    func recoverableAudioTakes() async -> [Take] {
        var result: [Take] = []
        for take in takes() {
            guard await audioStatus(take) == .audio,
                  let descriptor = try? lease(take) else { continue }
            if owns(take) { result.append(take) }
            close(descriptor)
        }
        return result.sorted { (finishedAt($0) ?? .distantPast) > (finishedAt($1) ?? .distantPast) }
    }

    func saveAudio(_ take: Take, to destination: URL) async throws {
        let descriptor = try lease(take)
        defer { close(descriptor) }
        guard await audioStatus(take) == .audio else { throw CocoaError(.fileReadCorruptFile) }
        let parent = destination.deletingLastPathComponent().resolvingSymlinksInPath().path
        guard let recordings = root?.resolvingSymlinksInPath().path,
              owns(take), destination.isFileURL,
              destination.pathExtension.lowercased() == take.videoURL.pathExtension,
              parent.caseInsensitiveCompare(recordings) != .orderedSame,
              !parent.lowercased().hasPrefix(recordings.lowercased() + "/")
        else { throw CocoaError(.fileWriteInvalidFileName) }

        let stagingFolder = RecorderSupport.stagingURL(for: destination)
        try manager.createDirectory(at: stagingFolder, withIntermediateDirectories: false,
                                    attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: stagingFolder) }
        let staged = stagingFolder.appendingPathComponent(destination.lastPathComponent)
        try manager.copyItem(at: take.videoURL, to: staged)
        // Same-volume publication never clobbers an item that appeared after
        // the caller picked its destination.
        guard renamex_np(staged.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        // The published copy belongs to the user. If the original could not
        // be removed, report failure and retain both copies.
        try manager.removeItem(at: take.videoURL)
        try? manager.removeItem(at: take.folder)
    }

    func discardAudio(_ take: Take) async throws {
        let descriptor = try lease(take)
        defer { close(descriptor) }
        guard await audioStatus(take) == .audio, owns(take) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try manager.removeItem(at: take.videoURL)
        try? manager.removeItem(at: take.folder)
    }

    func takes() -> [Take] {
        guard let root, !isSymbolicLink(root), !isSymbolicLink(root.deletingLastPathComponent()),
              let names = try? manager.contentsOfDirectory(atPath: root.path)
        else { return [] }
        return names.compactMap { name in
            guard let id = RecorderSupport.takeID(fromFolderName: name) else { return nil }
            let folder = root.appendingPathComponent(name, isDirectory: true)
            let ordinary = Take(id: id, folder: folder)
            guard ownsFolder(ordinary) else { return nil }
            for container in [AudioContainer.m4a, .mov] {
                let audio = Take(id: id, folder: folder, audioContainer: container)
                if manager.fileExists(atPath: audio.videoURL.path) || isSymbolicLink(audio.videoURL) {
                    return audio
                }
            }
            return ordinary
        }
    }

    /// When a take stopped being written, read from the master itself so no
    /// extra bookkeeping file has to stay in sync with reality.
    func finishedAt(_ take: Take) -> Date? {
        let values = try? take.videoURL.resourceValues(forKeys: [.contentModificationDateKey])
        return values?.contentModificationDate
    }

    private enum AudioStatus {
        case audio, other, uncertain
    }

    private func audioStatus(_ take: Take) async -> AudioStatus {
        guard ownsFolder(take) else { return .uncertain }
        do {
            let values = try take.videoURL.resourceValues(
                forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else { return .other }
            guard let size = values.fileSize else { return .uncertain }
            guard size > 0 else { return .other }
        } catch {
            let error = error as NSError
            if error.domain == NSCocoaErrorDomain,
               [CocoaError.fileNoSuchFile.rawValue, CocoaError.fileReadNoSuchFile.rawValue].contains(error.code) {
                return .other
            }
            if error.domain == NSPOSIXErrorDomain, error.code == Int(ENOENT) { return .other }
            return .uncertain
        }
        let marker = take.folder.appendingPathComponent("audio-ready")
        if take.audioContainer != nil,
           let values = try? marker.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
           values.isRegularFile == true, values.isSymbolicLink != true, values.fileSize == 1,
           (try? Data(contentsOf: marker)) == Data([1]) {
            return .audio
        }
        guard manager.isReadableFile(atPath: take.videoURL.path) else { return .uncertain }
        let asset = AVURLAsset(url: take.videoURL)
        do {
            let tracks = try await asset.load(.tracks)
            guard tracks.contains(where: { $0.mediaType == .audio }),
                  !tracks.contains(where: { $0.mediaType == .video }),
                  try await asset.load(.isPlayable),
                  try await asset.load(.duration).seconds > 0 else { return .other }
            return .audio
        } catch {
            let error = error as NSError
            if error.domain == AVFoundationErrorDomain,
               [AVError.fileFormatNotRecognized.rawValue, AVError.fileFailedToParse.rawValue,
                AVError.invalidSourceMedia.rawValue].contains(error.code) {
                return .other
            }
            // Access or service failures do not establish that a nonempty
            // audio file is disposable. Retry inspection on the next sweep.
            // Pre-upgrade audio also used take.mov. An inspection failure
            // cannot prove that one is a disposable video take.
            return .uncertain
        }
    }

    // MARK: - Kept after the editor closed

    struct KeptTake: Equatable, Sendable {
        let take: Take
        /// When its editor last closed it.
        let lastUsed: Date
        let bytes: Int64
    }

    func hold(_ take: Take) {
        lock.withLock { _ = held.insert(take.id) }
    }

    func isKept(_ take: Take) -> Bool {
        keptDate(take) != nil
    }

    /// Marks a take as one to keep, dated from now.
    func keep(_ take: Take, now: Date = Date()) {
        lock.withLock {
            guard ownsFolder(take) else { return }
            PrivateFileStore.write(Data(String(now.timeIntervalSince1970).utf8),
                                   to: take.folder.appendingPathComponent(Self.keptName))
        }
    }

    /// The editor is gone: the take is kept, or deleted with everything in it. Only the private copy is ever
    /// deleted, never the file that was opened or one that was saved.
    @discardableResult
    func finishEditing(_ take: Take, deleting: Bool, wasKept: Bool, imported: Bool, edited: Bool,
                       retention: LuskoEditRetention?, now: Date = Date()) -> Bool {
        guard !deleting, LuskoKeptEditPolicy.keepsOnClose(retention: retention, wasKept: wasKept,
                                                         imported: imported, edited: edited) else {
            delete(take)
            return false
        }
        keep(take, now: now)
        lock.withLock { _ = held.remove(take.id) }
        return true
    }

    /// Every video no editor has open, newest first. An unmarked one was left by a crash or a quit.
    func keptTakes(excluding owned: Set<UUID> = []) async -> [KeptTake] {
        let open = lock.withLock { held.union(owned) }
        var result: [KeptTake] = []
        for take in takes() where take.audioContainer == nil && !open.contains(take.id) && owns(take) {
            if !isKept(take) {
                let tracks = try? await AVURLAsset(url: take.videoURL).loadTracks(withMediaType: .video)
                guard tracks?.isEmpty == false else { continue }
            }
            result.append(KeptTake(take: take, lastUsed: lastUsed(take), bytes: size(of: take)))
        }
        return result.sorted { $0.lastUsed > $1.lastUsed }
    }

    private func keptDate(_ take: Take) -> Date? {
        guard let data = try? Data(contentsOf: take.folder.appendingPathComponent(Self.keptName)),
              let seconds = Double(String(decoding: data, as: UTF8.self)), seconds.isFinite
        else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    /// The last close, or a later edit that a crash or quit never closed. Without a mark, the newest of what
    /// the folder can say: an opened file's copy carries the original's date, so that alone is not enough.
    /// URLs are rebuilt because a URL remembers the dates it has already read.
    private func lastUsed(_ take: Take) -> Date {
        func modified(_ url: URL) -> Date? {
            try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.contentModificationDateKey])
                .contentModificationDate
        }
        let edited = modified(take.editURL)
        if let kept = keptDate(take) { return max(kept, edited ?? kept) }
        let created = try? URL(fileURLWithPath: take.folder.path).resourceValues(forKeys: [.creationDateKey])
            .creationDate
        return [modified(take.videoURL), edited, created].compactMap { $0 }.max() ?? .distantPast
    }

    private func size(of take: Take) -> Int64 {
        let files = manager.enumerator(at: take.folder, includingPropertiesForKeys: [.fileSizeKey])
        var total: Int64 = 0
        while let file = files?.nextObject() as? URL {
            total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    /// Looks and deletes under one lock, so a take an editor has just opened stays.
    private func expire(_ take: Take, if stillDue: () -> Bool = { true }) {
        lock.withLock {
            guard !held.contains(take.id), ownsFolder(take), stillDue() else { return }
            try? manager.removeItem(at: take.folder)
        }
    }

    // MARK: - Sweep

    /// Eligible abandoned and incomplete takes expire. Recoverable audio runs
    /// through the same filesystem discovery the settings view uses. A video
    /// follows the person's choice, and is left alone until they have made one.
    func sweep(keeping owned: Set<UUID> = [], now: Date = Date(),
               retention: LuskoEditRetention? = LuskoKeptEditDefaults.retention(),
               limit: Int64? = LuskoKeptEditDefaults.limitBytes()) async {
        let open = lock.withLock { held.union(owned) }
        for take in takes() where !open.contains(take.id) {
            let finished = finishedAt(take)
            let created = try? take.folder.resourceValues(forKeys: [.creationDateKey]).creationDate
            let isVideo = take.audioContainer == nil && owns(take)
            let orphaned = !RecorderSupport.orphanTakeIDs([(take.id, finished, created)], now: now).isEmpty
            guard orphaned || (isVideo && isKept(take)),
                  let descriptor = try? lease(take) else { continue }
            defer { close(descriptor) }
            guard finishedAt(take) == finished, await audioStatus(take) == .other,
                  ownsFolder(take), finishedAt(take) == finished else { continue }
            let marked = isKept(take)
            guard isVideo, marked || retention != .never else {
                expire(take)
                continue
            }
            guard retention != nil else { continue }
            let used = lastUsed(take)
            if LuskoKeptEditPolicy.isExpired(lastUsed: used, retention: retention, now: now) {
                expire(take) {
                    LuskoKeptEditPolicy.isExpired(lastUsed: lastUsed(take), retention: retention, now: now)
                }
            } else if !marked {
                keep(take, now: used)
            }
        }
        guard retention != nil, retention != .never, limit != nil else { return }
        let kept = await keptTakes(excluding: owned).filter { isKept($0.take) }
        let over = Set(LuskoKeptEditPolicy.overLimit(
            kept.map { (id: $0.take.id, lastUsed: $0.lastUsed, bytes: $0.bytes) },
            retention: retention, limit: limit))
        for item in kept where over.contains(item.take.id) {
            expire(item.take) { lastUsed(item.take) == item.lastUsed }
        }
    }
}
