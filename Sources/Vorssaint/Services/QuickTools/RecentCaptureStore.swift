// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Darwin
import Foundation

struct RecentCaptureEntry: Codable, Equatable, Identifiable {
    enum Kind: String, Codable {
        case screenshot
        case recording
    }

    let id: UUID
    let kind: Kind
    let createdAt: Date
    let screenshotName: String?
    let recordingPath: String?
    let thumbnailName: String?
    let scale: Double?
    let anchorX: Double?
    let anchorY: Double?
    let anchorWidth: Double?
    let anchorHeight: Double?

    var audioOnly: Bool? = nil
    var screenshotDigest: Data?
    /// LUSKO: the text read in the picture (LuskoImageText). nil: not read yet; empty: read, nothing kept.
    var imageText: String?
    /// LUSKO: the app in front when it was taken, so an ignored app's capture is never read. nil: not known.
    var sourceBundleID: String?

    func screenshotURL(in root: URL?) -> URL? {
        guard kind == .screenshot, let screenshotName,
              screenshotName == "\(id.uuidString).png" else { return nil }
        return root?.appendingPathComponent(screenshotName)
    }

    var recordingURL: URL? {
        guard let recordingPath else { return nil }
        return URL(fileURLWithPath: recordingPath)
    }
}

/// Private capture files are immutable. A rename, replacement or in-place
/// edit must not turn a thumbnail into a copy of a different image.
struct RecentCaptureFileVersion: Equatable {
    private let device: dev_t
    private let inode: ino_t
    private let seconds: Int
    private let nanoseconds: Int

    private init?(_ descriptor: Int32) {
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_nlink == 1 else { return nil }
        device = info.st_dev
        inode = info.st_ino
        seconds = info.st_ctimespec.tv_sec
        nanoseconds = info.st_ctimespec.tv_nsec
    }

    static func at(_ url: URL) -> Self? {
        let fd = open(url.path, O_EVTONLY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        return Self(fd)
    }

    func read(_ url: URL) -> Data? {
        let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        guard Self(fd) == self, let bytes = try? file.readToEnd(),
              Self(fd) == self else { return nil }
        return bytes
    }
}

/// Queue-confined history storage. Only a readable index permits writes, and
/// only a committed index permits cleanup of the files it no longer references.
final class RecentCaptureStore {
    let directoryURL: URL?
    var entries: [RecentCaptureEntry] = []
    private var loaded = false
    private var persistedEntries: [RecentCaptureEntry]?
    private let manager = FileManager.default

    init(directoryURL: URL?) {
        self.directoryURL = directoryURL
    }

    func loadIfNeeded() -> Bool {
        if loaded { return true }
        guard let directoryURL else { return false }
        let indexURL = directoryURL.appendingPathComponent("history.json")
        do {
            try prepareRoot(directoryURL)
            let decoded: [RecentCaptureEntry]
            do {
                let values = try indexURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                decoded = try JSONDecoder().decode([RecentCaptureEntry].self,
                                                    from: Data(contentsOf: indexURL))
                persistedEntries = decoded
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                // A missing index with existing captures is also an unreadable
                // history, not permission to erase those captures on the next save.
                let files = try manager.contentsOfDirectory(atPath: directoryURL.path)
                guard !files.contains(where: ScreenshotSupport.isRecentCaptureCacheFileName) else {
                    return false
                }
                decoded = []
            }
            entries = decoded.sorted { $0.createdAt > $1.createdAt }
            loaded = true
            return true
        } catch {
            return false
        }
    }

    /// LUSKO: keeps what was read in a screenshot. False when it has gone while it was being read.
    @discardableResult
    func setImageText(_ text: String, for id: UUID) -> Bool {
        guard loaded, let index = entries.firstIndex(where: { $0.id == id && $0.kind == .screenshot }) else { return false }
        entries[index].imageText = text
        return persist()
    }

    @discardableResult
    func persist() -> Bool {
        guard loaded, let directoryURL else { return false }
        if entries != persistedEntries {
            do {
                try prepareRoot(directoryURL)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                try Self.write(encoder.encode(entries),
                               to: directoryURL.appendingPathComponent("history.json"))
                persistedEntries = entries
            } catch {
                return false
            }
        }
        removeOrphanedCacheFiles(in: directoryURL)
        return true
    }

    private func prepareRoot(_ root: URL) throws {
        try manager.createDirectory(at: root, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        let values = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
    }

    static func write(_ data: Data, to url: URL) throws {
        let manager = FileManager.default
        if manager.fileExists(atPath: url.path),
           (try url.resourceValues(forKeys: [.isSymbolicLinkKey])).isSymbolicLink == true {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        try data.write(to: url, options: .atomic)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func removeOrphanedCacheFiles(in root: URL) {
        let referenced = Set(entries.flatMap { entry in
            [entry.screenshotName, entry.thumbnailName].compactMap { $0 }
        })
        guard let files = try? manager.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]) else { return }
        for file in files where ScreenshotSupport.isRecentCaptureCacheFileName(
            file.lastPathComponent) && !referenced.contains(file.lastPathComponent) {
            if Self.isRegularFile(file) { try? manager.removeItem(at: file) }
        }
    }

    static func isRegularFile(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        else { return false }
        return values.isRegularFile == true && values.isSymbolicLink != true
    }
}

extension RecentCaptureStore {
    /// LUSKO: the "Recent captures" switch. Off means nothing is recorded, not only that the shortcut is off.
    /// On unless someone turned it off.
    static func keepsHistory(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: DefaultsKey.recentCapturesKeepHistory) as? Bool ?? true
    }

    /// LUSKO: whether anything may read the list. While the history is off, only someone who was asked at the
    /// switch keeps it on show: a restore or any other quiet path leaves the files on disk and lists nothing.
    /// The choice lasts until the history is on again.
    static func isListed(_ defaults: UserDefaults = .standard) -> Bool {
        guard keepsHistory(defaults) else { return defaults.bool(forKey: DefaultsKey.recentCapturesKeptByChoice) }
        defaults.removeObject(forKey: DefaultsKey.recentCapturesKeptByChoice)
        return true
    }
}

extension RecentCaptureStore {
    /// LUSKO: screenshots held only here or also saved elsewhere. Switching the history off asks about these.
    var screenshotCount: Int { entries.filter { $0.kind == .screenshot }.count }

    /// LUSKO: empties the list on the person's say-so, moving each screenshot to the Trash. A recording's
    /// file is wherever they saved it and is not touched. A screenshot that cannot be moved stays in the
    /// list; false then, or when the history cannot be read or written.
    func moveToTrash(_ trash: (URL) throws -> Void = {
        try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
    }) -> Bool {
        guard loadIfNeeded() else { return false }
        var stayed: [RecentCaptureEntry] = []
        for entry in entries {
            guard let url = entry.screenshotURL(in: directoryURL), Self.isRegularFile(url) else { continue }
            do { try trash(url) } catch { stayed.append(entry) }
        }
        entries = stayed
        return persist() && stayed.isEmpty
    }
}
