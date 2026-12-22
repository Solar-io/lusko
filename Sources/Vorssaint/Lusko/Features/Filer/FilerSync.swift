// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The the sync server connection (docs/lusko/FILER-WRAP-UP-PLAN.md section 7, decision D4 option 2). PURE up to the network: TEST-LINKED, Foundation only.
//
// Filer uploads to the sync server's sync service itself, the way the sync server apps do, holding its OWN the sync server sign-in (`FilerSyncAuth`: a session of its own, never another device's).
// `FilerSyncConnecting` is the whole of what Filer asks of the sync server. The tests give it a fake, or run the sync server's real sync service on this Mac in test mode, and never touch the person's
// own the sync server. Nothing in this file decides to make a note: `FilerNoteApplier` does, and only with a grant.

import Foundation

/// `filer.sync` in config.json. Every number and every sentence here is the person's to change.
struct FilerSyncSettings: Codable, Equatable, Sendable {
    /// Off unless the person turns it on. While off, Filer makes no note and contacts no server.
    var enabled = false
    /// the sync server's sync service. https on a `*.ts.net` host or this Mac only, because the sign-in's token goes there.
    var syncURL = FilerSyncSettings.defaultSyncURL
    /// The sign-in service and its public client key. Both are public by design (the sync server apps ship them); they are settings so nothing is buried in code.
    var signInURL = FilerSyncSettings.defaultSignInURL
    var signInKey = FilerSyncSettings.defaultSignInKey
    /// Where the sign-in page sends the person back, as `scheme://host`. The scheme is caught by the system sign-in sheet; the server's sign-in must allow this address.
    var signInRedirect = FilerSyncSettings.defaultSignInRedirect
    /// The sync folder a note goes in when its reply and rule name none. Empty leaves it to the sync server.
    var defaultFolder = ""
    /// the sync server's own cap on one attachment, in bytes. A picture over it is resized; anything else over it is reported.
    var attachmentLimitBytes: Int64 = 20 * 1_024 * 1_024
    /// Characters of one file's text the Write step is given.
    var textCharacters = 60_000
    /// Pictures the Write step is shown for one note, and the longest side of each.
    var picturesPerNote = 12
    var pictureSide = 1_536
    /// Frames of a video the Write step may choose from (spread over the note's videos), the frames the note may keep, and the moments compared to find scene changes.
    var candidateFrames = 16
    var framesPerNote = 8
    var frameProbes = 48
    var timeout: TimeInterval = 120
    /// The Write step's instructions. The person tunes them; the fence around file content is code, not part of this text.
    var writePrompt = FilerSyncSettings.defaultWritePrompt
    /// Words that mark a medical, tax or ID file. A file whose name or record holds one is read and filed on this Mac and never sent to the Write step. nil is the built-in list;
    /// a list of the person's own replaces it.
    var heldBackWords: [String]?

    /// No server is built in. Blank means sync is off until the person sets one.
    static let defaultSyncURL = ""
    static let defaultSignInURL = ""
    static let defaultSignInKey = ""
    static let defaultSignInRedirect = ""

    static let defaultWritePrompt = """
    Write a note for the person from the files below. Keep every fact the files state (names, model numbers, IDs, amounts, dates, addresses, links) exactly as written. \
    Say "not stated" for anything the files do not say, and never invent it. Use short Markdown: a few headed sections or a list. Do not describe each picture; the pictures are attached \
    to the note by the app. When frames of a video are offered, name the ones the note should show in "frames", following what the person asked for.
    """

    init() {}

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case enabled, syncURL, signInURL, signInKey, signInRedirect, defaultFolder, attachmentLimitBytes, textCharacters, picturesPerNote, pictureSide, candidateFrames, framesPerNote, frameProbes, timeout, writePrompt, heldBackWords
    }

    /// `url` and `keyAccount` were the connector's address and key item. They are read and ignored, so a config.json written before the direct upload still loads; saving drops them.
    static let legacyKeys: Set<String> = ["url", "keyAccount"]

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(syncURL, forKey: .syncURL)
        try c.encode(signInURL, forKey: .signInURL)
        try c.encode(signInKey, forKey: .signInKey)
        try c.encode(signInRedirect, forKey: .signInRedirect)
        try c.encode(defaultFolder, forKey: .defaultFolder)
        try c.encode(attachmentLimitBytes, forKey: .attachmentLimitBytes)
        try c.encode(textCharacters, forKey: .textCharacters)
        try c.encode(picturesPerNote, forKey: .picturesPerNote)
        try c.encode(pictureSide, forKey: .pictureSide)
        try c.encode(candidateFrames, forKey: .candidateFrames)
        try c.encode(framesPerNote, forKey: .framesPerNote)
        try c.encode(frameProbes, forKey: .frameProbes)
        try c.encode(timeout, forKey: .timeout)
        try c.encode(writePrompt, forKey: .writePrompt)
        try c.encodeIfPresent(heldBackWords, forKey: .heldBackWords)
    }

    init(from decoder: Decoder) throws {
        try LuskoRuleDecoding.rejectUnknownKeys(decoder, allowed: Set(CodingKeys.allCases.map(\.rawValue)).union(Self.legacyKeys), what: "filer.sync")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        syncURL = try c.decodeIfPresent(String.self, forKey: .syncURL) ?? syncURL
        signInURL = try c.decodeIfPresent(String.self, forKey: .signInURL) ?? signInURL
        signInKey = try c.decodeIfPresent(String.self, forKey: .signInKey) ?? signInKey
        signInRedirect = try c.decodeIfPresent(String.self, forKey: .signInRedirect) ?? signInRedirect
        defaultFolder = try c.decodeIfPresent(String.self, forKey: .defaultFolder) ?? defaultFolder
        attachmentLimitBytes = try c.decodeIfPresent(Int64.self, forKey: .attachmentLimitBytes) ?? attachmentLimitBytes
        textCharacters = try c.decodeIfPresent(Int.self, forKey: .textCharacters) ?? textCharacters
        picturesPerNote = try c.decodeIfPresent(Int.self, forKey: .picturesPerNote) ?? picturesPerNote
        pictureSide = try c.decodeIfPresent(Int.self, forKey: .pictureSide) ?? pictureSide
        candidateFrames = try c.decodeIfPresent(Int.self, forKey: .candidateFrames) ?? candidateFrames
        framesPerNote = try c.decodeIfPresent(Int.self, forKey: .framesPerNote) ?? framesPerNote
        frameProbes = try c.decodeIfPresent(Int.self, forKey: .frameProbes) ?? frameProbes
        timeout = try c.decodeIfPresent(TimeInterval.self, forKey: .timeout) ?? timeout
        writePrompt = try c.decodeIfPresent(String.self, forKey: .writePrompt) ?? writePrompt
        heldBackWords = try c.decodeIfPresent([String].self, forKey: .heldBackWords)
    }
}

/// Why the sync server could not do something, in words for the row. `unreachable` is a the sync server that did not answer: the row waits and nothing was made. `authNeeded` is a sign-in that is
/// missing or no longer good: the row waits too, and the words say where to sign in. `deleted` is a note the person deleted in the sync server: nothing is written to it.
struct FilerSyncFailure: Error, Equatable, Sendable {
    enum Kind: String, Sendable { case notSetUp, unreachable, refused, authNeeded, deleted }
    var kind: Kind
    var words: String

    // The words are looked up when the failure is made, so they follow the language of the app. The English is the key.
    static var notSetUp: FilerSyncFailure {
        FilerSyncFailure(kind: .notSetUp, words: LuskoToolWords.text("Note sync is off or has no server address. Turn it on and add the address in Filer's settings."))
    }
    static var signInNeeded: FilerSyncFailure {
        FilerSyncFailure(kind: .authNeeded, words: LuskoToolWords.text("Sign in to the sync server in Filer's settings first."))
    }
    static var signInExpired: FilerSyncFailure {
        FilerSyncFailure(kind: .authNeeded, words: LuskoToolWords.text("Sign in to the sync server again in Filer's settings."))
    }
    static func unreachable(_ detail: String = "") -> FilerSyncFailure {
        FilerSyncFailure(kind: .unreachable, words: LuskoToolWords.text("The sync server did not answer, so nothing was made.") + (detail.isEmpty ? "" : " (\(detail))"))
    }
    /// `detail` is English text that is a key of the German table when it is a fixed sentence; one with a value in it is formatted first.
    static func refused(_ detail: String) -> FilerSyncFailure {
        FilerSyncFailure(kind: .refused, words: String(format: LuskoToolWords.text("The sync server refused it: %@"), LuskoToolWords.text(detail)))
    }
    static var deleted: FilerSyncFailure {
        FilerSyncFailure(kind: .deleted, words: LuskoToolWords.text("The note was deleted in the sync server, so nothing was written to it."))
    }

    /// The same failure when what was asked for was archiving a note that is already there, which is not "nothing was made".
    var whenArchiving: String {
        words.replacingOccurrences(of: LuskoToolWords.text("so nothing was made"), with: LuskoToolWords.text("so it was not archived"))
    }
}

/// The the sync server account Filer is signed in as. `id` is the sync server's user id; `name` is for words only.
struct FilerSyncAccount: Codable, Equatable, Sendable {
    var id: String
    var name: String
}

/// A note Filer asks the sync server to make. The id and stamp are Filer's own and are written to History BEFORE the first try, so a retry sends exactly the same note.
struct FilerSyncNewNote: Equatable, Sendable {
    var id: String
    /// Milliseconds since 1970, as the sync server keeps them.
    var updated: Int64
    var title: String
    var markdown: String
    var folder: String?
}

struct FilerSyncNoteInfo: Equatable, Sendable {
    var id: String
    var title: String
    var folder: String
    var body: String
    var attachmentNames: [String]
    var archived: Bool
}

/// What Filer asks of the sync server. There is no delete: undo archives, and an archived note can come back.
protocol FilerSyncConnecting: Sendable {
    /// The account Filer is signed in as, or a failure that says to sign in.
    func account() async throws -> FilerSyncAccount
    func listFolders() async throws -> [String]
    /// Makes the note, or finds it already made (a retry of the same id and stamp). Never makes a second note for one id.
    func createNote(_ note: FilerSyncNewNote) async throws
    /// Appends the file's bytes to the note. The sync server puts a picture in the note's pictures and shows anything else as an attachment chip. The connector never sees a path.
    func addAttachment(noteID: String, data: Data, name: String, type: String) async throws
    func archiveNote(id: String) async throws
    func getNote(id: String) async throws -> FilerSyncNoteInfo
}
