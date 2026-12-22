// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Actions (docs/lusko/WPN-FILER-REBUILD.md §0.3). PURE and TEST-LINKED: Foundation and the AI client.
//
// An action is what a row of a reply asks for, and a rule may say which it wants. A kind is ONE type behind `FilerActionKind`, listed in the registry, and that is all a
// new kind needs: the frame's list of allowed actions, the reply schema, the check on a reply, the rule sheet's fields and the line on a Preview row all read the registry.
// `file` and `rename` are the first two, and together they make one move.
//
// A template says which kinds the AI may use. Rules do not gate them: with a rule or without one, the AI may use any enabled kind. A reply that uses a kind that is off
// becomes a problem row, whether it does so by name or by filling in the kind's fields. Nothing here can act: a kind turns a reply into a plain value, and only Swift's
// mover (Slice 5) applies one.

import Foundation

/// What a kind may look at while it checks a row of a reply.
struct FilerRunContext: Sendable {
    /// The places offered to the model. Nothing outside them can be named.
    var places: [FilerPlace]
    /// The file's own name.
    var originalName = ""
}

struct FilerActionProblem: Error, Equatable, Sendable {
    var words: String
}

/// One thing a row will do, as a value. Every page shows it the same way, and a row keeps it in the store.
struct FilerPlannedAction: Codable, Equatable, Sendable {
    var kind: String
    /// A short upper case word for the row. Empty for a kind with columns of its own (`file`, `rename`).
    var tag = ""
    /// What it does, in a line.
    var line = ""
    var values: [String: String] = [:]

    init(kind: String, tag: String = "", line: String = "", values: [String: String] = [:]) {
        self.kind = kind
        self.tag = tag
        self.line = line
        self.values = values
    }
}

/// A field a rule's action of some kind holds, for config.json and the rule sheet.
struct FilerActionField: Equatable, Sendable {
    var key: String
    var label: String
    var hint: String
}

protocol FilerActionKind {
    /// `file`, `rename`: the word in config.json and in a reply.
    static var id: String { get }
    static var title: String { get }
    /// What it does, in a sentence, for the person choosing it.
    static var note: String { get }
    /// May it run in an auto folder.
    static var unattended: Bool { get }
    /// What a rule may say about it.
    static var ruleFields: [FilerActionField] { get }
    /// Its fields in a row of the reply, as JSON schema properties.
    static var replySchema: [String: LuskoJSONValue] { get }
    /// Its fields in the reply shape the frame shows, already JSON: `"name": "<file name>"`.
    static var replyShape: String { get }
    /// The frame's sentence about it.
    static func promptLine(_ context: FilerRunContext) -> String
    /// Whether this row of a reply uses it.
    static func isUsed(_ reply: LuskoJSONValue, _ context: FilerRunContext) -> Bool
    /// The checked value of this row of a reply, or why it cannot be used. Each kind refuses for itself: no other code reads its fields.
    static func check(_ reply: LuskoJSONValue, _ context: FilerRunContext) -> Result<FilerPlannedAction, FilerActionProblem>
    /// What a rule's action asks for, in a line of the request. Empty says nothing.
    static func ruleLine(_ action: FilerRuleAction) -> String
    /// The same for a chip on the Rules page. nil is no chip.
    static func chip(_ action: FilerRuleAction) -> String?
}

extension FilerActionKind {
    static func chip(_ action: FilerRuleAction) -> String? { ruleLine(action).isEmpty ? nil : ruleLine(action) }
}

enum FilerFileAction: FilerActionKind {
    static let id = "file"
    static var title: String { LuskoToolWords.sense("File", "action") }
    static var note: String { LuskoToolWords.text("Puts a file in a folder inside a place, and designs the folders it needs.") }
    static let unattended = true
    static var ruleFields: [FilerActionField] { [FilerActionField(key: "folder", label: LuskoToolWords.text("Folder"), hint: LuskoToolWords.text("Home-Improvement or ~/Documents/Home")), FilerActionField(key: "place", label: LuskoToolWords.text("Place"), hint: "o1")] }
    static var replySchema: [String: LuskoJSONValue] { ["place": LuskoAISchema.string(), "folder": LuskoAISchema.string()] }
    static let replyShape = #""place": "<place key>", "folder": "<relative folder>""#

    static func promptLine(_ context: FilerRunContext) -> String {
        #"To file it: "place" is a key from the PLACES list, the only places you may use, and "folder" is a folder inside that place, as a relative path with / between folders."#
    }

    static func isUsed(_ reply: LuskoJSONValue, _ context: FilerRunContext) -> Bool {
        !(reply["place"]?.stringValue ?? "").isEmpty || !(reply["folder"]?.stringValue ?? "").isEmpty
    }

    static func check(_ reply: LuskoJSONValue, _ context: FilerRunContext) -> Result<FilerPlannedAction, FilerActionProblem> {
        let key = reply["place"]?.stringValue ?? ""
        guard !key.isEmpty else { return .failure(FilerActionProblem(words: FilerPathProblem.noPlace.words)) }
        // Only a key that was offered.
        guard context.places.contains(where: { $0.key == key }) else { return .failure(FilerActionProblem(words: FilerPathProblem.unknownPlace.words)) }
        switch FilerRelativePath.components(of: reply["folder"]?.stringValue ?? "") {
        case .success(let parts): return .success(FilerPlannedAction(kind: id, values: ["place": key, "folder": parts.joined(separator: "/")]))
        case .failure(let why): return .failure(FilerActionProblem(words: why.words))
        }
    }

    static func ruleLine(_ action: FilerRuleAction) -> String {
        let folder = action.values["folder"] ?? "", place = action.values["place"] ?? ""
        if folder.isEmpty, place.isEmpty { return "" }
        return "File it in " + (folder.isEmpty ? "place \(place)" : place.isEmpty ? folder : "\(folder), in place \(place)")
    }

    static func chip(_ action: FilerRuleAction) -> String? {
        let folder = action.values["folder"] ?? "", place = action.values["place"] ?? ""
        if folder.isEmpty { return place.isEmpty ? nil : place }
        return FilerRulesState.chip(folder)
    }
}

enum FilerRenameAction: FilerActionKind {
    static let id = "rename"
    static var title: String { LuskoToolWords.text("Rename") }
    static var note: String { LuskoToolWords.text("Gives a file a new name. Its extension stays.") }
    static let unattended = true
    static var ruleFields: [FilerActionField] { [FilerActionField(key: "example", label: LuskoToolWords.text("Name them like"), hint: "2026-07-22_Vendor_Item_11290-USD.pdf")] }
    static var replySchema: [String: LuskoJSONValue] { ["name": LuskoAISchema.string()] }
    static let replyShape = #""name": "<file name with its extension>""#

    static func promptLine(_ context: FilerRunContext) -> String { #"To rename it: "name" is its new name, with its own extension."# }

    static func isUsed(_ reply: LuskoJSONValue, _ context: FilerRunContext) -> Bool {
        let name = reply["name"]?.stringValue ?? ""
        return !name.isEmpty && name != context.originalName
    }

    static func check(_ reply: LuskoJSONValue, _ context: FilerRunContext) -> Result<FilerPlannedAction, FilerActionProblem> {
        switch FilerRelativePath.fileName(reply["name"]?.stringValue ?? "", original: context.originalName) {
        case .success(let name): return .success(FilerPlannedAction(kind: id, values: ["name": name]))
        case .failure(let why): return .failure(FilerActionProblem(words: why.words))
        }
    }

    static func ruleLine(_ action: FilerRuleAction) -> String { (action.values["example"] ?? "").isEmpty ? "" : "Name it like \(action.values["example"] ?? "")" }
    static func chip(_ action: FilerRuleAction) -> String? { (action.values["example"] ?? "").isEmpty ? nil : action.values["example"] }
}

/// The kinds Filer knows. A new kind is one type and one more entry here.
struct FilerActionRegistry: @unchecked Sendable {
    let kinds: [any FilerActionKind.Type]

    static let standard = FilerActionRegistry(kinds: [FilerFileAction.self, FilerRenameAction.self, FilerSyncNoteAction.self])

    func adding(_ kind: any FilerActionKind.Type) -> FilerActionRegistry { FilerActionRegistry(kinds: kinds + [kind]) }
    func kind(_ id: String) -> (any FilerActionKind.Type)? { let id = Self.canonical(id); return kinds.first { $0.id == id } }

    /// Action ids an earlier build wrote, mapped to today's. A saved config, template, plan or History row that names
    /// the old word still loads as the new action.
    static let legacyIDs: [String: String] = ["thunkNote": "syncNote"]
    static func canonical(_ id: String) -> String { legacyIDs[id] ?? id }

    /// The kinds a template turned on, in the registry's order.
    func enabled<S: Sequence>(_ ids: S) -> [any FilerActionKind.Type] where S.Element == String {
        let wanted = Set(ids)
        return kinds.filter { wanted.contains($0.id) }
    }
}

/// One thing a rule asks for, as config.json holds it: `{"kind": "file", "place": "o1", "folder": "Home-Improvement"}`.
struct FilerRuleAction: Codable, Equatable, Sendable {
    var kind: String
    var values: [String: String]

    init(kind: String, values: [String: String] = [:]) {
        self.kind = kind
        self.values = values
    }

    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    /// An unknown kind, or a field its kind does not have, is a named error: the section stays as `.invalid` and the person's text is kept.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        guard let kindKey = Key(stringValue: "kind"), let word = try c.decodeIfPresent(String.self, forKey: kindKey) else { throw LuskoRuleDecoding.fail(decoder, "a rule's action needs a kind") }
        guard let known = FilerActionRegistry.standard.kind(word) else { throw LuskoRuleDecoding.fail(decoder, "\"\(word)\" is not an action this build knows") }
        kind = FilerActionRegistry.canonical(word)
        var found: [String: String] = [:]
        for key in c.allKeys where key.stringValue != "kind" {
            guard known.ruleFields.contains(where: { $0.key == key.stringValue }) else { throw LuskoRuleDecoding.fail(decoder, "a \(word) action has no \"\(key.stringValue)\"") }
            found[key.stringValue] = try c.decode(String.self, forKey: key)
        }
        values = found
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        if let key = Key(stringValue: "kind") { try c.encode(kind, forKey: key) }
        for (name, value) in values { if let key = Key(stringValue: name) { try c.encode(value, forKey: key) } }
    }
}
