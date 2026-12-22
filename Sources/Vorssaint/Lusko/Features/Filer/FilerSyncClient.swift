// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Filer's direct upload to the sync server's sync service (docs/lusko/FILER-WRAP-UP-PLAN.md section 7.2 and 7.3). TEST-LINKED, Foundation only.
//
// Everything goes to the sync service with Filer's own sign-in: folders and notes through `/sync`, a note through `PUT /note`, a file's BYTES through `PUT /att`. The relay and its MCP
// are not used. The rules that protect the person's real notes are here, in code:
//   - Filer writes only notes it made (their ids start `n-filer-`), and every `PUT /note` carries `baseRev`, so a note changed elsewhere is merged, never overwritten.
//   - Before a write it asks whether the note was deleted; a `PUT` on a deleted note brings it back, so a deleted note gets no `PUT` at all.
//   - A conflict (409) is merged onto the server's row and retried, at most three times. A retry of a create sends the same id and stamp, so there is never a second note.
// The transport sets no cookies and follows no redirects (`LuskoAIHTTPSending`), and the bearer token only ever goes to the sync address.

import Foundation

final class FilerSyncClient: FilerSyncConnecting, @unchecked Sendable {
    /// The prefix of every note id Filer makes. Anything else is somebody else's note.
    static let noteIDPrefix = "n-filer-"
    static let pageSize = 500
    static let conflictRetries = 3

    /// One note as the service keeps it. Fields Filer does not touch are carried through unchanged.
    struct Row: Equatable, Sendable {
        var id: String
        var rev: Int
        var updated: Int64
        var title: String
        var html: String
        var folder: String?
        var attachments: [LuskoJSONValue]
        var deleted: Bool
        var fontSize: LuskoJSONValue
        var archived: Bool
        var icon: LuskoJSONValue
        var favorite: Bool

        init(id: String, rev: Int, updated: Int64, title: String, html: String, folder: String?, attachments: [LuskoJSONValue] = [], deleted: Bool = false,
             fontSize: LuskoJSONValue = .null, archived: Bool = false, icon: LuskoJSONValue = .null, favorite: Bool = false) {
            self.id = id; self.rev = rev; self.updated = updated; self.title = title; self.html = html; self.folder = folder; self.attachments = attachments
            self.deleted = deleted; self.fontSize = fontSize; self.archived = archived; self.icon = icon; self.favorite = favorite
        }

        init?(server object: [String: LuskoJSONValue]) {
            guard let id = object["id"]?.stringValue, let rev = object["rev"]?.intValue, let updated = object["updated"]?.intValue else { return nil }
            func flag(_ key: String) -> Bool { object[key]?.boolValue ?? ((object[key]?.intValue ?? 0) != 0) }
            var list: [LuskoJSONValue] = []
            switch object["attachments"] {
            case .some(.array(let items)): list = items
            case .some(.string(let text)): list = (try? JSONDecoder().decode(LuskoJSONValue.self, from: Data(text.utf8)))?.arrayValue ?? []
            default: break
            }
            self.init(id: id, rev: rev, updated: Int64(updated), title: object["title"]?.stringValue ?? "", html: object["html"]?.stringValue ?? "", folder: object["folder"]?.stringValue,
                      attachments: list, deleted: flag("deleted"), fontSize: object["fontSize"] ?? .null, archived: flag("archived"), icon: object["icon"] ?? .null, favorite: flag("favorite"))
        }

        func body(baseRev: Int) -> LuskoJSONValue {
            .object(["id": .string(id), "updated": .int(Int(updated)), "title": .string(title), "html": .string(html), "folder": folder.map { .string($0) } ?? .null,
                     "attachments": .array(attachments), "fontSize": fontSize, "icon": icon, "favorite": .bool(favorite), "archived": .bool(archived), "baseRev": .int(baseRev)])
        }
    }

    private struct Folder: Sendable { var id: String; var name: String; var parent: String?; var deleted: Bool }
    private enum State { case missing, deleted, live(archived: Bool) }
    private enum Written { case ok(Int), conflict(Row) }

    private let address: String
    private let auth: FilerSyncAuth
    private let transport: LuskoAIHTTPSending
    private let timeout: TimeInterval
    private let attachmentLimit: Int64
    private let now: @Sendable () -> Date
    private let lock = NSLock()
    private var cursor = 0
    private var folders: [String: Folder] = [:]
    private var rows: [String: Row] = [:]
    private var watched: Set<String> = []

    init(address: String, auth: FilerSyncAuth, timeout: TimeInterval = 60, attachmentLimit: Int64 = 20 * 1_024 * 1_024, transport: LuskoAIHTTPSending = LuskoAIURLSessionTransport(),
         now: @escaping @Sendable () -> Date = { Date() }) {
        self.address = address
        self.auth = auth
        self.timeout = timeout
        self.attachmentLimit = attachmentLimit
        self.transport = transport
        self.now = now
    }

    private var stamp: Int64 { Int64(now().timeIntervalSince1970 * 1_000) }

    // MARK: the protocol

    func account() async throws -> FilerSyncAccount {
        guard let account = auth.signedIn() else { throw FilerSyncFailure.signInNeeded }
        return account
    }

    func listFolders() async throws -> [String] {
        try await pull(full: false)
        return lock.withLock { folders.values.filter { !$0.deleted && $0.parent == nil }.map(\.name).sorted() }
    }

    func createNote(_ note: FilerSyncNewNote) async throws {
        try mine(note.id)
        switch try await state(of: note.id) {
        case .deleted: throw FilerSyncFailure.deleted
        case .live:
            // A try that already landed: adopt the row, write nothing.
            try await ensureRow(note.id)
            return
        case .missing: break
        }
        var folderID: String?
        if let name = note.folder?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            try await pull(full: false)
            folderID = try await folder(named: name)
        }
        watch(note.id)
        let row = Row(id: note.id, rev: 0, updated: note.updated, title: note.title, html: FilerSyncMarkdown.html(from: note.markdown), folder: folderID)
        switch try await write(row, baseRev: 0) {
        case .ok(let rev): store(Row(id: row.id, rev: rev, updated: row.updated, title: row.title, html: row.html, folder: row.folder))
        case .conflict(let server): store(server)   // the same note, already there
        }
    }

    func addAttachment(noteID: String, data: Data, name: String, type: String) async throws {
        try mine(noteID)
        guard Int64(data.count) <= attachmentLimit else { throw FilerSyncFailure.refused(String(format: LuskoToolWords.text("the file is over the sync server's %d MB limit"), Int(attachmentLimit / 1_048_576))) }
        var row = try await rowForWrite(noteID)
        let id = UUID().uuidString.lowercased()
        let taken = Set(row.attachments.compactMap { $0["name"]?.stringValue })
        let clean = Self.disambiguated(Self.cleanName(name), among: taken)
        var meta: [String: LuskoJSONValue] = ["id": .string(id), "name": .string(clean), "type": .string(type), "size": .int(data.count), "added": .int(Int(stamp))]
        let isImage = type.lowercased().hasPrefix("image/")
        if isImage { meta["inline"] = .bool(true) }
        // The bytes go first, so the note never points at a blob the service lacks.
        let (_, status, answer) = try await call("PUT", "/att", query: [("id", id), ("name", clean)], body: data, contentType: "application/octet-stream")
        guard status == 200 else { throw Self.failure(status, answer) }
        let tag = "<img data-thunk-att=\"\(id)\" alt=\"\(FilerSyncMarkdown.attributeEscape(clean))\" style=\"max-width:100%;border-radius:8px;margin:4px 6px 4px 0;\">"
        try await change(&row) { next in
            next.attachments.append(.object(meta))
            if isImage { next.html = Self.placing(tag, in: next.html) }
        } alreadyDone: { $0.attachments.contains { $0["id"]?.stringValue == id } }
    }

    func archiveNote(id: String) async throws {
        try mine(id)
        switch try await state(of: id) {
        case .missing: throw FilerSyncFailure.refused("this account has no such note")
        case .deleted: throw FilerSyncFailure.deleted
        case .live(let archived): if archived { return }
        }
        var row = try await rowForWrite(id, checked: true)
        try await change(&row) { $0.archived = true } alreadyDone: { $0.archived }
    }

    func getNote(id: String) async throws -> FilerSyncNoteInfo {
        try await ensureRow(id, refresh: true)
        guard let row = lock.withLock({ rows[id] }), !row.deleted else { throw FilerSyncFailure.refused("this account has no such note") }
        let folderName = row.folder.flatMap { id in lock.withLock { folders[id]?.name } } ?? ""
        return FilerSyncNoteInfo(id: id, title: row.title, folder: folderName, body: FilerSyncMarkdown.text(from: row.html), attachmentNames: row.attachments.compactMap { $0["name"]?.stringValue }, archived: row.archived)
    }

    // MARK: writing a note

    /// Applies `edit` to the row and writes it with `baseRev`. A 409 hands back the server's row: the edit is applied to THAT and tried again, three times at most.
    private func change(_ row: inout Row, _ edit: (inout Row) -> Void, alreadyDone: (Row) -> Bool) async throws {
        var base = row
        for attempt in 0...Self.conflictRetries {
            var next = base
            edit(&next)
            next.updated = max(stamp, base.updated + 1)
            switch try await write(next, baseRev: base.rev) {
            case .ok(let rev):
                next.rev = rev
                store(next)
                row = next
                return
            case .conflict(let server):
                if server.deleted { throw FilerSyncFailure.deleted }
                if alreadyDone(server) { store(server); row = server; return }
                base = server
                if attempt == Self.conflictRetries { store(server) }
            }
        }
        throw FilerSyncFailure.refused("the note kept changing in the sync server, so it was left as it is")
    }

    private func write(_ row: Row, baseRev: Int) async throws -> Written {
        let body = try JSONEncoder().encode(row.body(baseRev: baseRev))
        let (_, status, answer) = try await call("PUT", "/note", body: body, contentType: "application/json")
        if status == 200 {
            guard let rev = answer["rev"]?.intValue else { throw FilerSyncFailure.refused("its answer had no revision") }
            return .ok(rev)
        }
        if status == 409, let server = answer["note"]?.objectValue.flatMap({ Row(server: $0) }) { return .conflict(server) }
        throw Self.failure(status, answer)
    }

    private func mine(_ id: String) throws {
        guard id.hasPrefix(Self.noteIDPrefix) else { throw FilerSyncFailure.refused("Filer only writes notes it made") }
    }

    /// Whether the note is there, gone, or never was. Asked before every write: a `PUT` on a deleted note would bring it back.
    private func state(of id: String) async throws -> State {
        let (_, status, answer) = try await call("GET", "/note", query: [("id", id)])
        if status == 404 { return .missing }
        guard status == 200 else { throw Self.failure(status, answer) }
        if (answer["deleted"]?.boolValue ?? ((answer["deleted"]?.intValue ?? 0) != 0)) { return .deleted }
        return .live(archived: answer["archived"]?.boolValue ?? ((answer["archived"]?.intValue ?? 0) != 0))
    }

    /// The row to write to: the one Filer holds, or one read from the sync server. A note that was deleted since is not written to.
    private func rowForWrite(_ id: String, checked: Bool = false) async throws -> Row {
        if !checked {
            switch try await state(of: id) {
            case .missing: throw FilerSyncFailure.refused("this account has no such note")
            case .deleted: throw FilerSyncFailure.deleted
            case .live: break
            }
        }
        try await ensureRow(id)
        guard let row = lock.withLock({ rows[id] }) else { throw FilerSyncFailure.refused("this account has no such note") }
        if row.deleted { throw FilerSyncFailure.deleted }
        return row
    }

    // MARK: reading

    private func watch(_ id: String) { lock.withLock { _ = watched.insert(id) } }
    private func store(_ row: Row) { lock.withLock { rows[row.id] = row } }

    /// Makes sure the row is held. One Filer made this run is already there from its own write; any other is read from the sync server (the first read is the whole library, once).
    private func ensureRow(_ id: String, refresh: Bool = false) async throws {
        watch(id)
        if lock.withLock({ rows[id] }) == nil { try await pull(full: true) } else if refresh { try await pull(full: false) }
    }

    /// Reads the changes since the cursor (or everything), a page at a time. Folders are all kept; of the notes only those Filer is watching.
    private func pull(full: Bool) async throws {
        var since = full ? 0 : lock.withLock { cursor }
        while true {
            let (_, status, answer) = try await call("GET", "/sync", query: [("since", String(since)), ("limit", String(Self.pageSize))])
            guard status == 200 else { throw Self.failure(status, answer) }
            let rev = answer["rev"]?.intValue ?? since
            lock.withLock {
                for object in answer["folders"]?.arrayValue ?? [] {
                    guard let o = object.objectValue, let id = o["id"]?.stringValue, let name = o["name"]?.stringValue else { continue }
                    folders[id] = Folder(id: id, name: name, parent: o["parent"]?.stringValue, deleted: o["deleted"]?.boolValue ?? ((o["deleted"]?.intValue ?? 0) != 0))
                }
                for object in answer["notes"]?.arrayValue ?? [] {
                    guard let o = object.objectValue, let id = o["id"]?.stringValue, watched.contains(id), let row = Row(server: o) else { continue }
                    rows[id] = row
                }
            }
            since = rev
            if answer["more"]?.boolValue != true { break }
        }
        lock.withLock { cursor = max(cursor, since) }
    }

    /// The first live top-level folder with that exact name, otherwise a new one (as the sync server's own connector does).
    private func folder(named name: String) async throws -> String {
        if let found = lock.withLock({ folders.values.filter { !$0.deleted && $0.parent == nil && $0.name == name }.map(\.id).sorted().first }) { return found }
        let id = "f-filer-" + UUID().uuidString.lowercased()
        let body = try JSONEncoder().encode(LuskoJSONValue.object(["id": .string(id), "name": .string(name), "parent": .null, "updated": .int(Int(stamp))]))
        let (_, status, answer) = try await call("PUT", "/folder", body: body, contentType: "application/json")
        guard status == 200 else { throw Self.failure(status, answer) }
        lock.withLock { folders[id] = Folder(id: id, name: name, parent: nil, deleted: false) }
        return id
    }

    // MARK: HTTP

    private func baseAddress() throws -> String {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw FilerSyncFailure.notSetUp }
        if let problem = LuskoAIEndpoints.baseURLProblem(text) { throw FilerSyncFailure.refused(String(format: LuskoToolWords.text("the sync server's address cannot be used. %@"), problem)) }
        let host = LuskoAIEndpoints.normalizedHost(text) ?? ""
        guard !host.isEmpty else { throw FilerSyncFailure.refused("the sync address has no host.") }
        var base = text
        while base.hasSuffix("/") { base.removeLast() }
        return base
    }

    static func encoded(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")) ?? ""
    }

    /// One call with the access token. A 401 gets one refresh and one retry; a 5xx or a service that does not answer is `unreachable`.
    private func call(_ method: String, _ path: String, query: [(String, String)] = [], body: Data? = nil, contentType: String? = nil) async throws -> (Data, Int, [String: LuskoJSONValue]) {
        let base = try baseAddress()
        let tail = query.isEmpty ? "" : "?" + query.map { "\($0.0)=\(Self.encoded($0.1))" }.joined(separator: "&")
        guard let url = URL(string: base + path + tail) else { throw FilerSyncFailure.refused("the sync server's address is not valid.") }
        var token = try await auth.accessToken()
        var refreshed = false
        while true {
            var request = URLRequest(url: url)
            request.httpMethod = method
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            if let contentType { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
            request.httpBody = body
            let data: Data, response: HTTPURLResponse
            do { (data, response) = try await transport.send(request, timeout: timeout) } catch { throw FilerSyncFailure.unreachable() }
            if response.statusCode == 401 {
                if refreshed { throw FilerSyncFailure.signInExpired }
                token = try await auth.refreshed(rejecting: token)
                refreshed = true
                continue
            }
            if response.statusCode >= 500 { throw FilerSyncFailure.unreachable("HTTP \(response.statusCode)") }
            let object = (try? JSONDecoder().decode(LuskoJSONValue.self, from: data))?.objectValue ?? [:]
            return (data, response.statusCode, object)
        }
    }

    private static func failure(_ status: Int, _ answer: [String: LuskoJSONValue]) -> FilerSyncFailure {
        if status == 413 { return .refused("the file is too large for the sync server") }
        let reason = answer["error"]?.stringValue.map { ": " + String($0.prefix(80)) } ?? ""
        return .refused("HTTP \(status)\(reason)")
    }

    // MARK: what a note holds

    /// The name as the sync server's service and connector clean it: no path or reserved characters, at most 120 characters from the end, never empty.
    static func cleanName(_ name: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\?%*:|\"<>").union(CharacterSet(charactersIn: UnicodeScalar(0)...UnicodeScalar(31)))
        let replaced = String(String.UnicodeScalarView(name.unicodeScalars.map { bad.contains($0) ? "_" : $0 })).trimmingCharacters(in: .whitespacesAndNewlines)
        let cut = String(replaced.suffix(120))
        return cut.isEmpty ? "file" : cut
    }

    /// A name the note does not already hold: `a.jpg`, `a-2.jpg`, `a-3.jpg`.
    static func disambiguated(_ name: String, among taken: Set<String>) -> String {
        guard taken.contains(name) else { return name }
        let ns = name as NSString
        let ext = ns.pathExtension.isEmpty ? "" : "." + ns.pathExtension
        let stem = ns.pathExtension.isEmpty ? name : ns.deletingPathExtension
        var n = 2
        while taken.contains("\(stem)-\(n)\(ext)") { n += 1 }
        return "\(stem)-\(n)\(ext)"
    }

    /// A picture goes under the note's Pictures heading when it has one, otherwise at the top (the sync server's own placement).
    static func placing(_ tag: String, in html: String) -> String {
        if let range = html.range(of: "<h2[^>]*>\\s*Pictures\\s*</h2>", options: [.regularExpression, .caseInsensitive]) {
            return String(html[..<range.upperBound]) + "<div><br></div><div>" + tag + "</div>" + String(html[range.upperBound...])
        }
        return tag + html
    }

    /// The file's type from its first bytes, then its name. The sync server shows a picture in the note only when the type says it is one.
    static func mimeType(data: Data, name: String) -> String {
        let b = [UInt8](data.prefix(12))
        if b.count >= 3, b[0] == 0xFF, b[1] == 0xD8, b[2] == 0xFF { return "image/jpeg" }
        if b.count >= 8, Array(b[0..<8]) == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] { return "image/png" }
        if b.count >= 4, Array(b[0..<4]) == [0x47, 0x49, 0x46, 0x38] { return "image/gif" }
        if b.count >= 12, Array(b[0..<4]) == [0x52, 0x49, 0x46, 0x46], Array(b[8..<12]) == [0x57, 0x45, 0x42, 0x50] { return "image/webp" }
        let types = ["jpg": "image/jpeg", "jpeg": "image/jpeg", "png": "image/png", "gif": "image/gif", "webp": "image/webp", "heic": "image/heic", "pdf": "application/pdf", "txt": "text/plain",
                     "md": "text/markdown", "json": "application/json", "mp4": "video/mp4", "mov": "video/quicktime", "m4a": "audio/mp4", "mp3": "audio/mpeg", "zip": "application/zip"]
        return types[(name as NSString).pathExtension.lowercased()] ?? "application/octet-stream"
    }
}
