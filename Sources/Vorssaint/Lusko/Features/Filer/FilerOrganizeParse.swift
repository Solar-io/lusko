// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The organize pass: the reply (docs/lusko/WPN-FILER-REBUILD.md §0.2, §0.9). PURE and TEST-LINKED: Foundation and the AI client.
//
// A reply is parsed into plain row values and nothing else. `FilerOrganizeParse` takes exactly the fields a row has, from the ids it asked
// about, and drops every other key unread, so a reply that adds `path`, `trash` or `command` adds nothing. Each row is checked on its own: a
// bad value makes THAT row a problem row (it waits for the person) and the other rows are untouched. This file holds no reference to anything
// that can move, copy, rename or delete a file; it produces values, and Swift's mover (a later slice) is the only thing that acts on them.

import Foundation

struct FilerPlanRow: Equatable, Sendable {
    enum Doing: String, Sendable { case place, hold, noHome = "no_home" }

    var fileID: Int64
    var fileKey = ""
    var forHash = ""
    var fromPath = ""
    var originalName = ""
    var recordID: Int64?
    var doing: Doing = .hold
    var placeKey = ""
    /// The folder inside the place, as the reply gave it (checked, not reshaped). Empty is the place itself.
    var folder = ""
    /// The file's name after the move: the reply's name, or the file's own when the reply gave none.
    var name = ""
    /// Where it would go: the absolute directory and path. nil unless `doing == .place` and nothing is wrong.
    var directory: String?
    var destination: String?
    var newFolder = false
    var why = ""
    var group = ""
    var rules: [String] = []
    /// The kinds the reply named in its `actions`.
    var actions: [String] = []
    /// What each kind the row uses made of it, checked.
    var planned: [FilerPlannedAction] = []
    var sure = ""
    var date = ""
    var dateFrom = ""
    var summary = ""
    /// Plain words saying why this row cannot go ahead. The row then waits for the person.
    var problem: String?
    /// Whether Apply would take this row. A row that can go is ticked until a person says otherwise.
    var ticked = false
    /// A person changed its name or folder in Preview.
    var handEdited = false
}

struct FilerPlanNotes: Equatable, Sendable {
    var summary = ""
    var attention: [String] = []
    /// Why a run ended before its plan was made, in plain words. Empty for a run that finished.
    var stopped = ""
}

enum FilerOrganizeParse {
    /// What a reply says about each file it names, from the ids asked about only, first answer wins. A file the reply does not name is simply
    /// absent: the caller asks again.
    static func rows(_ json: LuskoJSONValue?, asked: [FilerOrganizeItem], places: [FilerPlace], ruleIDs: Set<String>, enabledActions: Set<String>,
                     settings: FilerOrganizeSettings, registry: FilerActionRegistry = .standard) -> [String: FilerPlanRow] {
        guard let entries = json?.objectValue?["files"]?.arrayValue else { return [:] }
        let askedByID = Dictionary(asked.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var out: [String: FilerPlanRow] = [:]
        for entry in entries {
            guard let object = entry.objectValue, let id = object["id"]?.stringValue, let item = askedByID[id], out[id] == nil else { continue }
            out[id] = check(object, item: item, places: places, ruleIDs: ruleIDs, enabledActions: enabledActions, settings: settings, registry: registry)
        }
        return out
    }

    static func cleaned(_ raw: String?, limit: Int) -> String { FilerDeepReadPrompt.cleanText(raw ?? "", limit: limit) }

    static func base(_ item: FilerOrganizeItem, settings: FilerOrganizeSettings = FilerOrganizeSettings()) -> FilerPlanRow {
        var row = FilerPlanRow(fileID: item.fileID, fileKey: item.fileKey, forHash: item.forHash, fromPath: item.path, originalName: item.name, recordID: item.record?.id, name: item.name)
        row.date = item.record?.date ?? ""
        row.dateFrom = item.record?.dateFrom ?? ""
        row.summary = String((item.record?.text ?? "").prefix(max(0, settings.summaryCharacters)))
        return row
    }

    static func problemRow(_ item: FilerOrganizeItem, _ words: String, settings: FilerOrganizeSettings = FilerOrganizeSettings()) -> FilerPlanRow {
        var row = base(item, settings: settings)
        row.doing = .hold
        row.problem = words
        return row
    }

    static func check(_ reply: [String: LuskoJSONValue], item: FilerOrganizeItem, places: [FilerPlace], ruleIDs: Set<String>, enabledActions: Set<String>,
                      settings: FilerOrganizeSettings, registry: FilerActionRegistry = .standard) -> FilerPlanRow {
        var object = reply
        // A place the reply names by its folder or path is read as its key before any kind checks the reply (`FilerPlace.key(for:in:)`).
        if let named = object["place"]?.stringValue, let key = FilerPlace.key(for: named, in: places), key != named { object["place"] = .string(key) }
        func text(_ key: String) -> String { object[key]?.stringValue ?? "" }
        var row = base(item, settings: settings)
        row.why = cleaned(text("why"), limit: settings.reasonCharacters)
        row.group = cleaned(text("group"), limit: settings.groupCharacters)
        row.sure = cleaned(text("sure"), limit: settings.sureCharacters)
        // Unknown rule ids are dropped, not errors: a reply may list the rules it followed, and a wrong id says nothing about the file.
        row.rules = (object["rules"]?.arrayValue ?? []).compactMap { $0.stringValue }.filter { ruleIDs.contains($0) }
        let actions = (object["actions"]?.arrayValue ?? []).compactMap { $0.stringValue }
        row.actions = actions.filter { enabledActions.contains($0) }
        guard let doing = FilerPlanRow.Doing(rawValue: text("do")) else {
            row.doing = .hold
            row.problem = LuskoToolWords.text("Filer's answer did not say what to do with this file.")
            return row
        }
        // A kind that is off may not be used, by name or by filling in its fields.
        let reply = LuskoJSONValue.object(object)
        let context = FilerRunContext(places: places, originalName: item.name)
        if row.actions.count != actions.count || registry.kinds.contains(where: { !enabledActions.contains($0.id) && $0.isUsed(reply, context) }) {
            row.doing = .hold
            row.problem = LuskoToolWords.text("Filer used an action that is not turned on.")
            return row
        }
        row.doing = doing
        guard doing == .place else { return row }
        // A note alone (Slice 5A): the reply asked for a synced note and gave the file no place. The file stays where it is, and the row has no destination.
        let noteOnly = enabledActions.contains(FilerSyncNoteAction.id) && FilerSyncNoteAction.isUsed(reply, context) && !FilerFileAction.isUsed(reply, context)
        // Filing is what gives a row somewhere to go, and §0.2 keeps every output inside a place. With it off a file stays where it is, and says so.
        guard enabledActions.contains(FilerFileAction.id) || noteOnly else {
            row.doing = .hold
            row.problem = LuskoToolWords.text("This template has File turned off, so this file has nowhere to go.")
            return row
        }

        // Each kind checks its own fields and refuses for itself. A kind the reply does not use has nothing to say, except File, which every placed row needs.
        for kind in registry.enabled(enabledActions) where (kind.id == FilerFileAction.id && !noteOnly) || kind.isUsed(reply, context) {
            switch kind.check(reply, context) {
            case .success(let action): row.planned.append(action)
            case .failure(let why):
                row.doing = .hold
                row.problem = why.words
                row.planned = []
                return row
            }
        }
        if noteOnly {
            // A note alone does not rename the file either.
            row.planned.removeAll { $0.kind == FilerRenameAction.id }
            return row
        }
        // The two that make one move. No name means the file keeps its name.
        let file = row.planned.first { $0.kind == FilerFileAction.id }
        let folder = file?.values["folder"] ?? ""
        let name = row.planned.first { $0.kind == FilerRenameAction.id }?.values["name"] ?? item.name
        guard let place = places.first(where: { $0.key == file?.values["place"] }) else { return failed(row, .noPlace) }
        switch FilerRelativePath.destination(place: place, folder: folder.isEmpty ? [] : folder.split(separator: "/").map(String.init), name: name) {
        case .success(let found):
            row.placeKey = place.key
            row.folder = folder
            row.name = name
            row.directory = found.directory
            row.destination = found.path
            return row
        case .failure(let why):
            var held = failed(row, why)
            // The file kept its own name and that name is the trouble: say so, rather than blaming a suggestion Filer never made.
            if name == item.name, FilerRelativePath.problem(forComponent: name) != nil { held.problem = ownNameProblem }
            return held
        }
    }

    static var ownNameProblem: String { LuskoToolWords.text("This file's own name cannot be used as it is (it starts or ends with a space or a dot), so it stays put. Rename it in Finder, then run again.") }

    private static func failed(_ row: FilerPlanRow, _ why: FilerPathProblem) -> FilerPlanRow {
        var out = row
        out.doing = .hold
        out.problem = why.words
        out.planned = []
        return out
    }

    static func notes(_ json: LuskoJSONValue?, settings: FilerOrganizeSettings) -> FilerPlanNotes {
        guard let object = json?.objectValue?["notes"]?.objectValue else { return FilerPlanNotes() }
        return FilerPlanNotes(summary: cleaned(object["summary"]?.stringValue, limit: settings.noteCharacters),
                              attention: (object["attention"]?.arrayValue ?? []).compactMap { $0.stringValue }.map { cleaned($0, limit: settings.attentionCharacters) }.filter { !$0.isEmpty })
    }
}
