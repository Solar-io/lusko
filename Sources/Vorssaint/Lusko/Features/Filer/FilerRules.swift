// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Rules, Instructions and "When nothing fits": editing them, and the state the Rules page binds to (docs/lusko/WPN-FILER-REBUILD.md §5.2, §6.1).
// PURE and TEST-LINKED. Rule storage starts FRESH: nothing is converted from the old Organizer rule sets, and nothing here knows they exist.
//
// A rule is a SENTENCE that guides the model. It cannot widen the folders Filer may use, reach Trash or change an extension: those limits are in
// code. Nothing in this file can write a script, a pattern or an action.

import Foundation

enum FilerRuleEditing {
    /// §0.12: 1,000 rules of 4,000 characters. The real limit is the size of a request, and the count shows on screen.
    static let maxRules = 1_000
    static let maxTextCharacters = 4_000
    /// A file name, at the APFS limit.
    static let maxExampleCharacters = 255
    static let maxInstructionCharacters = 2_000

    enum Rejection: Error, Equatable {
        case empty, tooLong, tooMany, unknownRule
        case badFolder(String)
        case badAction(String)
        /// Trash for "no rule fits" is only ever written by the Trash setup sheet (decision 5, Slice 9), never from a plain setting.
        case trashNeedsSetup
        /// The Trash sheet's agreement box was not ticked.
        case trashNeedsAgreement
        case badTrashDays

        /// Plain words for the line under the field.
        var words: String {
            switch self {
            case .empty: return LuskoToolWords.text("Write a sentence first.")
            case .tooLong: return LuskoToolWords.text("That is too long. Keep a rule to a sentence or two.")
            case .tooMany: return LuskoToolWords.text("That is the most rules Filer can read together. Turn one off or remove one first.")
            case .unknownRule: return LuskoToolWords.text("That rule is not there any more.")
            case .badFolder(let why): return String(format: LuskoToolWords.text("Filer can't use that folder: %@."), "\(why)")
            case .badAction(let why): return why
            case .trashNeedsSetup: return LuskoToolWords.text("Trash is set up from its own sheet, so a misread can't throw things away.")
            case .trashNeedsAgreement: return LuskoToolWords.text("Tick the box to say you understand before Trash can be set up.")
            case .badTrashDays: return LuskoToolWords.text("Pick one of the waiting periods in the list.")
            }
        }
    }

    /// `r_` and six letters or digits, unique among `existing`.
    static func newID(existing: [FilerRule], random: () -> UInt32 = { UInt32.random(in: 0...UInt32.max) }) -> String {
        while true {
            let candidate = "r_" + String(format: "%06x", random() & 0xffffff)
            if !existing.contains(where: { $0.id == candidate }) { return candidate }
        }
    }

    /// A folder written into a sentence the way people write it, "Documents/Home/Receipts" or "~/Documents/Home", as the `~/` folder it means.
    /// Only a phrase of two or more names with a slash between them counts (one name when the person wrote the `~/`), and only words (no
    /// spaces, no leading slash, no link): "Software projects go in Developer" names no folder here, and a person picks one for it.
    static func inferFolder(from text: String) -> String? {
        for raw in text.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }) {
            var token = String(raw)
            while let last = token.last, ".,;:!?)\"'’”".contains(last) { token.removeLast() }
            while let first = token.first, "(\"'‘“".contains(first) { token.removeFirst() }
            // "~/Documents/Home" is the person's own way of writing a folder in their home: one name is enough. "Documents/Home" needs two.
            let explicit = token.hasPrefix("~/")
            if explicit { token.removeFirst(2) }
            guard token.contains("/") || explicit, !token.hasPrefix("/"), !token.hasPrefix("~"), !token.lowercased().hasPrefix("http"), !token.contains("://"), !token.contains("..") else { continue }
            let parts = token.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= (explicit ? 1 : 2), parts.count <= 4, parts.allSatisfy({ part in part.first.map { $0.isLetter || $0.isNumber } ?? false }) else { continue }
            guard parts.allSatisfy({ $0.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "&-_'+")).contains($0) } }) else { continue }
            return "~/" + parts.joined(separator: "/")
        }
        return nil
    }

    /// The folder a rule files into: the one it names, or the one its sentence names. A rule with no `file` action has none.
    static func effectiveFolder(_ rule: FilerRule) -> String? {
        guard rule.actions.contains(where: { $0.kind == FilerFileAction.id }) else { return nil }
        if let folder = rule.folder?.trimmingCharacters(in: .whitespaces), !folder.isEmpty { return folder }
        return inferFolder(from: rule.text)
    }

    /// Why a folder may not be a rule's folder, or nil.
    static func folderProblem(_ folder: String, home: String = NSHomeDirectory(), appSupport: String? = nil) -> String? {
        guard LuskoRulePaths.isAbsoluteOrHome(folder) else { return LuskoToolWords.text("it must start with / or ~") }
        return LuskoRuleSafety.refusedReason(forFolder: folder, home: home, appSupport: appSupport)
    }

    private static func clean(_ text: String, limit: Int) -> Result<String, Rejection> {
        let trimmed = FilerDescribePrompt.clean(text, limit: limit + 1)
        if trimmed.isEmpty { return .failure(.empty) }
        if trimmed.count > limit { return .failure(.tooLong) }
        return .success(trimmed)
    }

    static func adding(kind: FilerRuleKind, text: String, folder: String? = nil, example: String? = nil, to config: FilerConfig,
                       home: String = NSHomeDirectory(), id: String? = nil) -> Result<(config: FilerConfig, rule: FilerRule), Rejection> {
        guard config.rules.count < maxRules else { return .failure(.tooMany) }
        let sentence: String
        switch clean(text, limit: maxTextCharacters) { case .success(let ok): sentence = ok; case .failure(let why): return .failure(why) }
        var chosenFolder = folder?.trimmingCharacters(in: .whitespaces)
        if chosenFolder?.isEmpty == true { chosenFolder = nil }
        if let chosenFolder, let why = folderProblem(chosenFolder, home: home) { return .failure(.badFolder(why)) }
        var exampleText = example?.trimmingCharacters(in: .whitespacesAndNewlines)
        if exampleText?.isEmpty == true { exampleText = nil }
        if let exampleText, exampleText.count > maxExampleCharacters { return .failure(.tooLong) }
        var rule = FilerRule(id: id ?? newID(existing: config.rules), kind: kind, text: sentence, folder: kind == .filing ? chosenFolder : nil,
                             example: kind == .naming ? exampleText : nil)
        // A filing rule that names no folder gets the one its sentence names, so it shows on the chip and the model has somewhere to file.
        if rule.kind == .filing, rule.folder == nil, let inferred = inferFolder(from: sentence), folderProblem(inferred, home: home) == nil { rule.folder = inferred }
        var next = config
        next.rules.append(rule)
        return .success((next, rule))
    }

    /// A sentence typed into the list. It does what its words name, or nothing beyond guiding the model.
    static func addingSentence(_ text: String, to config: FilerConfig, home: String = NSHomeDirectory(), id: String? = nil) -> Result<(config: FilerConfig, rule: FilerRule), Rejection> {
        guard config.rules.count < maxRules else { return .failure(.tooMany) }
        let sentence: String
        switch clean(text, limit: maxTextCharacters) { case .success(let ok): sentence = ok; case .failure(let why): return .failure(why) }
        var actions: [FilerRuleAction] = []
        if let inferred = inferFolder(from: sentence), folderProblem(inferred, home: home) == nil { actions = [FilerRuleAction(kind: FilerFileAction.id, values: ["folder": inferred])] }
        let rule = FilerRule(id: id ?? newID(existing: config.rules), text: sentence, actions: actions)
        var next = config
        next.rules.append(rule)
        return .success((next, rule))
    }

    /// Why an action cannot be kept on a rule, or nil. A folder is a relative folder inside a place, or a folder of the person's own in `~/…` or `/…`.
    static func actionProblem(_ action: FilerRuleAction, registry: FilerActionRegistry = .standard, home: String = NSHomeDirectory()) -> Rejection? {
        guard registry.kind(action.kind) != nil else { return .badAction(String(format: LuskoToolWords.text("Filer has no action called %@."), "\(action.kind)")) }
        if let folder = action.values["folder"], !folder.isEmpty {
            if LuskoRulePaths.isAbsoluteOrHome(folder) {
                if let why = folderProblem(folder, home: home) { return .badFolder(why) }
            } else if case .failure(let why) = FilerRelativePath.components(of: folder) {
                return .badAction(LuskoLocale.language == .de ? why.handWords : why.words.replacingOccurrences(of: "Filer suggested", with: "That is"))
            }
        }
        if let example = action.values["example"], example.count > maxExampleCharacters { return .tooLong }
        return nil
    }

    /// The Rule Sheet's Save: a rule's sentence and actions, or a new rule when `id` is nil. An empty value leaves the action's field out.
    static func saving(id: String?, text: String, actions: [FilerRuleAction], in config: FilerConfig, home: String = NSHomeDirectory(), newID chosen: String? = nil) -> Result<(config: FilerConfig, rule: FilerRule), Rejection> {
        let sentence: String
        switch clean(text, limit: maxTextCharacters) { case .success(let ok): sentence = ok; case .failure(let why): return .failure(why) }
        var kept: [FilerRuleAction] = []
        for action in actions {
            var tidy = action
            tidy.values = action.values.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.value.isEmpty }
            if let why = actionProblem(tidy, home: home) { return .failure(why) }
            kept.append(tidy)
        }
        var next = config
        if let id {
            guard let index = next.rules.firstIndex(where: { $0.id == id }) else { return .failure(.unknownRule) }
            next.rules[index].text = sentence
            next.rules[index].actions = kept
            return .success((next, next.rules[index]))
        }
        guard next.rules.count < maxRules else { return .failure(.tooMany) }
        let rule = FilerRule(id: chosen ?? newID(existing: config.rules), text: sentence, actions: kept)
        next.rules.append(rule)
        return .success((next, rule))
    }

    static func editing(id: String, text: String? = nil, folder: String?? = nil, example: String?? = nil, in config: FilerConfig,
                        home: String = NSHomeDirectory()) -> Result<FilerConfig, Rejection> {
        guard let index = config.rules.firstIndex(where: { $0.id == id }) else { return .failure(.unknownRule) }
        var next = config
        if let text {
            switch clean(text, limit: maxTextCharacters) { case .success(let ok): next.rules[index].text = ok; case .failure(let why): return .failure(why) }
        }
        if let folder {
            let chosen = folder?.trimmingCharacters(in: .whitespaces)
            if let chosen, !chosen.isEmpty {
                if let why = folderProblem(chosen, home: home) { return .failure(.badFolder(why)) }
                next.rules[index].folder = chosen
            } else { next.rules[index].folder = nil }
        }
        if let example {
            let chosen = example?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let chosen, chosen.count > maxExampleCharacters { return .failure(.tooLong) }
            next.rules[index].example = (chosen?.isEmpty ?? true) ? nil : chosen
        }
        return .success(next)
    }

    static func setOn(id: String, on: Bool, in config: FilerConfig) -> Result<FilerConfig, Rejection> {
        guard let index = config.rules.firstIndex(where: { $0.id == id }) else { return .failure(.unknownRule) }
        var next = config
        next.rules[index].on = on
        return .success(next)
    }

    static func removing(id: String, from config: FilerConfig) -> Result<FilerConfig, Rejection> {
        guard config.rules.contains(where: { $0.id == id }) else { return .failure(.unknownRule) }
        var next = config
        next.rules.removeAll { $0.id == id }
        return .success(next)
    }

    static func setInstructions(_ text: String?, in config: FilerConfig) -> Result<FilerConfig, Rejection> {
        var next = config
        let trimmed = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { next.instructions = nil; return .success(next) }
        guard trimmed.count <= maxInstructionCharacters else { return .failure(.tooLong) }
        next.instructions = trimmed
        return .success(next)
    }

    static func setUnsure(_ value: FilerWhenNothingFits.Unsure, in config: FilerConfig) -> FilerConfig {
        var next = config
        next.whenNothingFits.unsure = value
        return next
    }

    /// "No rule fits" can be Archive from here. Trash is never set from a plain setting.
    static func setNoRule(_ value: FilerWhenNothingFits.NoRule, in config: FilerConfig) -> Result<FilerConfig, Rejection> {
        if value == .trash { return .failure(.trashNeedsSetup) }
        var next = config
        next.whenNothingFits.noRule = value
        return .success(next)
    }

    /// Trash, from its own sheet and nowhere else (Slice 9). It needs the agreement box ticked, and a wait from the list. Off is always allowed.
    static func settingUpTrash(afterDays days: Int, agreed: Bool, in config: FilerConfig) -> Result<FilerConfig, Rejection> {
        guard agreed else { return .failure(.trashNeedsAgreement) }
        guard FilerTrashSettings.waitChoices.contains(days) else { return .failure(.badTrashDays) }
        var next = config
        next.whenNothingFits.noRule = .trash
        next.whenNothingFits.trashAfterDays = days
        return .success(next)
    }

    static func turningOffTrash(in config: FilerConfig) -> FilerConfig {
        var next = config
        next.whenNothingFits.noRule = .archive
        return next
    }

    /// Places Filer may suggest (Slice 4A), besides the rules' own folders: at most this many in the person's list.
    static let maxPlaces = 20

    private static func tidy(place folder: String) -> String {
        var text = folder.trimmingCharacters(in: .whitespaces)
        while text.count > 1, text.hasSuffix("/") { text.removeLast() }
        return text
    }

    /// Adds a folder to the places Filer may suggest. The list starts from the default (Documents) when the person never set one, so adding keeps it.
    /// The same checks as a rule's folder apply: it must start with / or ~, and nothing the safety rules refuse.
    static func addingPlace(_ folder: String, to config: FilerConfig, home: String = NSHomeDirectory()) -> Result<FilerConfig, Rejection> {
        let chosen = tidy(place: folder)
        if let why = folderProblem(chosen, home: home) { return .failure(.badFolder(why)) }
        var places = config.placesFilerMaySuggest
        if places.contains(chosen) { return .success(config) }
        guard places.count < maxPlaces else { return .failure(.tooMany) }
        places.append(chosen)
        var next = config
        next.suggestPlaces = places
        return .success(next)
    }

    /// Takes a folder off the list. Removing the default leaves an empty list, which means "only the folders my rules name", not the default.
    static func removingPlace(_ folder: String, from config: FilerConfig) -> FilerConfig {
        let chosen = tidy(place: folder)
        var places = config.placesFilerMaySuggest
        guard places.contains(chosen) else { return config }
        places.removeAll { $0 == chosen }
        var next = config
        next.suggestPlaces = places
        return next
    }

    static func setArchive(folder: String, in config: FilerConfig, home: String = NSHomeDirectory()) -> Result<FilerConfig, Rejection> {
        let chosen = folder.trimmingCharacters(in: .whitespaces)
        if let why = folderProblem(chosen, home: home) { return .failure(.badFolder(why)) }
        var next = config
        next.whenNothingFits.archiveFolder = chosen
        return .success(next)
    }
}

// MARK: what the Rules page shows

struct FilerRuleRow: Identifiable, Equatable, Sendable {
    var id: String
    var kind: FilerRuleKind
    var text: String
    /// The folder chip, as the person would read it ("Documents/Home/Receipts"), or nil.
    var folderChip: String?
    /// The folder as stored or inferred (`~/…`), for the editor.
    var folder: String?
    var example: String?
    var on: Bool
    var actions: [FilerRuleAction] = []
    /// What the rule does, one chip for each action that has something to show.
    var chips: [FilerRuleChip] = []
}

/// One of a rule's actions on its row.
struct FilerRuleChip: Identifiable, Equatable, Sendable {
    var kind: String
    var text: String
    var id: String { kind }
}

struct FilerPlaceRow: Identifiable, Equatable, Sendable {
    /// The folder as stored (`~/…`).
    var id: String
    /// "Documents/Home" for the chip.
    var chip: String
    /// True for a rule's own folder: Filer always may suggest it while the rule is on, so it has no remove button.
    var fromRule: Bool
}

struct FilerRulePlaceChoice: Identifiable, Equatable, Sendable {
    var key: String
    var name: String
    var id: String { key }
}

struct FilerChoice<Value: Equatable & Sendable>: Equatable, Sendable {
    var value: Value
    var label: String
    var chosen: Bool
    /// False when the choice exists on the board but cannot be taken from this page (Trash, until its setup sheet exists).
    var enabled: Bool
}

struct FilerRulesState: Equatable, Sendable {
    var instructions: String
    /// Every rule, in the person's order: filing and naming are one list now.
    var rows: [FilerRuleRow] = []
    var filing: [FilerRuleRow]
    var naming: [FilerRuleRow]
    /// The places templates hold, for the sheet's File action: a key and the folder's name.
    var placeChoices: [FilerRulePlaceChoice] = []
    var ruleCount: Int
    var onCount: Int
    var unsureChoices: [FilerChoice<FilerWhenNothingFits.Unsure>]
    var noRuleChoices: [FilerChoice<FilerWhenNothingFits.NoRule>]
    /// Trash was set up from its sheet, and the days a file must go untouched first.
    var trashOn = false
    var trashAfterDays = 30
    /// "Places Filer may suggest": the folders of the rules that are on (fixed), then the person's own list (removable).
    var places: [FilerPlaceRow] = []
    /// "~/Archive/October 2026": where Archive files go this month.
    var archivePath: String
    var archiveNote: String
    /// Board copy that does not change.
    static var unsureNote: String { LuskoToolWords.text("Trash is never an option here, so a misread form can’t be thrown away.") }
    static var nothingFitsNote: String { LuskoToolWords.text("These always run last, after Filer has read the file.") }
    /// What the section says now that a prompt decides where things go (decision 35).
    static var trashNote: String { LuskoToolWords.text("Your prompt decides where a file goes when nothing fits. A file Filer could not read waits for you. Filer never throws anything away unless you set that up here.") }
    static var trashLater: String { LuskoToolWords.text("Trash setup arrives in a later update.") }
    static var trashIsOn: String { LuskoToolWords.text("Trash is on. Filer lists files it can find no place for, once they have gone untouched, and nothing goes to the Trash until you click.") }
    /// Decision 38: Filer does not suggest rules from watching the person work. A rule starts from an Inbox row, when the person asks for it.
    static var suggestionsLater: String { LuskoToolWords.text("Nothing here yet. In Inbox, Make This a Rule turns a file and its folder into a rule you can edit. Filer does not write rules on its own.") }
    static var ruleNote: String { LuskoToolWords.text("Filer weighs this alongside your other rules and your prompt. No need to be exact.") }
    static var actionsNote: String { LuskoToolWords.text("Optional. What the rule asks for. The AI may use any action its template turns on, with a rule or without one.") }
    static var guidance: String { LuskoToolWords.text("Filer reads all of these together and uses judgement.") }
    /// "Places Filer may suggest": the copy under its title.
    static var placesTitle: String { LuskoToolWords.text("Places Filer may suggest") }
    static var placesNote: String { LuskoToolWords.text("Rules come first. With no rule, Filer may suggest a folder in these places, or one new folder in them, and it always waits for you.") }

    init(config: FilerConfig, now: Date = Date(), home: String = NSHomeDirectory(), locale: Locale = Locale(identifier: "en_US_POSIX"), timeZone: TimeZone = .current) {
        func row(_ rule: FilerRule) -> FilerRuleRow {
            let folder = FilerRuleEditing.effectiveFolder(rule)
            let chips = rule.actions.compactMap { action -> FilerRuleChip? in
                guard let kind = FilerActionRegistry.standard.kind(action.kind) else { return nil }
                if action.kind == FilerFileAction.id, let folder { return FilerRuleChip(kind: action.kind, text: FilerRulesState.chip(folder)) }
                return kind.chip(action).map { FilerRuleChip(kind: action.kind, text: $0) } ?? (kind == FilerRenameAction.self ? nil : FilerRuleChip(kind: action.kind, text: kind.title))
            }
            return FilerRuleRow(id: rule.id, kind: rule.kind, text: rule.text, folderChip: folder.map { FilerRulesState.chip($0) }, folder: folder, example: rule.example, on: rule.on, actions: rule.actions, chips: chips)
        }
        instructions = config.instructions ?? ""
        rows = config.rules.map(row)
        var keys = Set<String>()
        placeChoices = config.templates.flatMap(\.places).compactMap { place in keys.insert(place.id).inserted ? FilerRulePlaceChoice(key: place.id, name: FilerFolderPolicy.displayName(for: place.path)) : nil }
        filing = config.rules.filter { $0.kind == .filing }.map(row)
        naming = config.rules.filter { $0.kind == .naming }.map(row)
        ruleCount = config.rules.count
        onCount = config.rules.filter(\.on).count
        let unsure = config.whenNothingFits.unsure
        unsureChoices = [FilerChoice(value: .inbox, label: LuskoToolWords.text("Stay in Inbox"), chosen: unsure == .inbox, enabled: true),
                         FilerChoice(value: .archive, label: LuskoToolWords.text("Archive folder"), chosen: unsure == .archive, enabled: true)]
        let noRule = config.whenNothingFits.noRule
        trashOn = noRule == .trash
        trashAfterDays = config.whenNothingFits.trashAfterDays
        noRuleChoices = [FilerChoice(value: .archive, label: LuskoToolWords.text("Archive"), chosen: noRule == .archive, enabled: true),
                         FilerChoice(value: .trash, label: LuskoToolWords.text("Trash…"), chosen: noRule == .trash, enabled: false)]
        // The rules' own folders cannot be taken off here (they go when the rule does); a place the person listed that a rule also names is shown once.
        var seenPlaces = Set<String>()
        var placeRows: [FilerPlaceRow] = []
        for rule in config.rules where rule.on {
            if let folder = FilerRuleEditing.effectiveFolder(rule), seenPlaces.insert(folder).inserted {
                placeRows.append(FilerPlaceRow(id: folder, chip: FilerRulesState.chip(folder), fromRule: true))
            }
        }
        for folder in config.placesFilerMaySuggest where seenPlaces.insert(folder).inserted {
            placeRows.append(FilerPlaceRow(id: folder, chip: FilerRulesState.chip(folder), fromRule: false))
        }
        places = placeRows
        archivePath = FilerCatchAll.archiveDestination(settings: config.whenNothingFits, date: now, locale: locale, timeZone: timeZone)
        archiveNote = LuskoToolWords.text("New folder each month. Automatic folders archive without asking.")
        _ = home
    }

    /// "~/Documents/Home/Receipts" as "Documents/Home/Receipts".
    static func chip(_ folder: String) -> String { folder.hasPrefix("~/") ? String(folder.dropFirst(2)) : folder }
}
