// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Meetings on disk: one folder each under Application Support/Lusko/Meetings, readable by this user only. `meeting.json` and the
// two audio files, `me.caf` (microphone) and `others.caf` (the Mac's sound). Nothing here logs: titles and text are private.
// PURE, TEST-LINKED.

import Foundation

struct LuskoMeeting: Codable, Equatable, Identifiable, Sendable {
    enum State: String, Codable, Sendable { case recording, recorded, transcribed }

    let id: String
    var title: String
    var startedAt: Date
    var seconds: Double = 0
    var state: State = .recording
    /// The recording ended without the person pressing Stop (sleep, quit, a lost device, a crash).
    var interrupted = false
}

enum LuskoMeetingTrack: String, CaseIterable, Sendable {
    case me, others
    var fileName: String { rawValue + ".caf" }
}

struct LuskoMeetingStore: Sendable {
    let root: URL

    static var standard: LuskoMeetingStore {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return LuskoMeetingStore(root: support.appendingPathComponent("Lusko/Meetings", isDirectory: true))
    }

    /// A name that stays inside the meetings folder. An id also arrives from files a backup restored.
    static func isSafeID(_ id: String) -> Bool { !id.isEmpty && !id.hasPrefix(".") && !id.contains("/") }

    /// The shape `create` gives an id: yyyyMMdd-HHmmss-XXXXXX.
    static func isCreatedID(_ id: String) -> Bool {
        id.range(of: "^[0-9]{8}-[0-9]{6}-[0-9A-F]{6}\\z", options: .regularExpression) != nil
    }

    func folder(_ id: String) -> URL { root.appendingPathComponent(id, isDirectory: true) }
    func audio(_ id: String, _ track: LuskoMeetingTrack) -> URL { folder(id).appendingPathComponent(track.fileName) }
    func file(_ id: String, _ name: String) -> URL { folder(id).appendingPathComponent(name) }

    func hasAudio(_ id: String) -> Bool {
        LuskoMeetingTrack.allCases.contains { FileManager.default.fileExists(atPath: audio(id, $0).path) }
    }

    func create(title: String, at date: Date) throws -> LuskoMeeting {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyyMMdd-HHmmss"
        let meeting = LuskoMeeting(id: format.string(from: date) + "-" + String(UUID().uuidString.prefix(6)), title: title, startedAt: date)
        for directory in [root, folder(meeting.id)] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        }
        try save(meeting)
        return meeting
    }

    func save(_ meeting: LuskoMeeting) throws { try write(meeting, id: meeting.id, name: "meeting.json") }

    /// The folder's name is the meeting's id: a file that says otherwise is not a meeting, so its id can
    /// never send a write or a delete somewhere else.
    func meeting(_ id: String) -> LuskoMeeting? {
        guard let found = read(LuskoMeeting.self, id: id, name: "meeting.json"), found.id == id else { return nil }
        return found
    }

    /// Newest first.
    func list() -> [LuskoMeeting] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return names.compactMap { meeting($0) }.sorted { ($0.startedAt, $0.id) > ($1.startedAt, $1.id) }
    }

    func rename(_ id: String, to title: String) throws {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, var meeting = meeting(id) else { return }
        meeting.title = clean
        try save(meeting)
    }

    func delete(_ id: String) throws {
        guard meeting(id) != nil else { return }
        try FileManager.default.removeItem(at: folder(id))
    }

    func deleteAudio(_ id: String) throws {
        guard Self.isSafeID(id) else { return }
        for track in LuskoMeetingTrack.allCases where FileManager.default.fileExists(atPath: audio(id, track).path) {
            try FileManager.default.removeItem(at: audio(id, track))
        }
    }

    /// A meeting still marked as recording with nothing recording it was cut off (a crash, a power cut): keep what reached the disk.
    func recover(except live: String?) {
        for var meeting in list() where meeting.state == .recording && meeting.id != live {
            meeting.state = .recorded
            meeting.interrupted = true
            meeting.seconds = LuskoMeetingTrack.allCases.map { LuskoMeetingAudio.seconds(at: audio(meeting.id, $0)) }.max() ?? 0
            try? save(meeting)
        }
    }

    // MARK: Files

    /// Written beside itself with owner-only permissions, then moved into place.
    func write<T: Encodable>(_ value: T, id: String, name: String) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(value)
        guard Self.isSafeID(id) else { throw CocoaError(.fileWriteInvalidFileName) }
        let temporary = file(id, "." + name + ".new")
        try? FileManager.default.removeItem(at: temporary)
        guard FileManager.default.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]),
              Darwin.rename(temporary.path, file(id, name).path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    func read<T: Decodable>(_ type: T.Type, id: String, name: String) -> T? {
        guard Self.isSafeID(id), let data = try? Data(contentsOf: file(id, name)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(type, from: data)
    }
}
