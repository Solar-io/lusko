// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Filer's configuration: the `filer` key of config.json (docs/lusko/WPN-FILER-REBUILD.md §6.1). PURE and TEST-LINKED: Foundation and
// CryptoKit only. What a person authors lives here (rules as sentences, watched folders, what happens when nothing fits, the AI provider
// block); what Filer learns and does lives in `FilerStore`.
//
// Decoding follows the repo pattern: an unknown key is a named error, so a typo is never ignored, and a section that fails to decode is
// kept verbatim (`FilerEntry.invalid`) so saving the config cannot erase what the person typed. Nothing here can name an action outside
// these enums.

import CryptoKit
import Foundation

/// `ask`: new files wait for the person. `auto`: files may move on their own when Filer is sure (a later slice; nothing moves yet).
enum FilerFolderMode: String, Codable, Equatable, Sendable, CaseIterable {
    case ask, auto
}

struct FilerFolder: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var path: String
    var mode: FilerFolderMode = .ask
    var paused = false
    /// The "Also propose places for the files here" tick in the Add Folder confirm (decision 3). Stored as the person chose it. Inbox does
    /// not exist before Slice 4, so nothing reads this yet: it is a choice kept, not a result produced.
    var proposeExisting = false
    /// The template this folder runs. nil is the first template there is.
    var templateID: String?
    /// The prompt version the folder's Auto switch was turned on with (§0.7). Slice 6 sets it.
    var autoVersion: Int?
    /// Decision 30: whether Auto also covers files already here. Off, it covers arrivals only.
    var autoExisting = false

    init(id: String, path: String, mode: FilerFolderMode = .ask, paused: Bool = false, proposeExisting: Bool = false, templateID: String? = nil) {
        self.id = id
        self.path = path
        self.mode = mode
        self.paused = paused
        self.proposeExisting = proposeExisting
        self.templateID = templateID
    }

    private enum CodingKeys: String, CodingKey { case id, path, mode, paused, proposeExisting, templateID, autoVersion, autoExisting }

    init(from decoder: Decoder) throws {
        try LuskoRuleDecoding.rejectUnknownKeys(decoder, allowed: ["id", "path", "mode", "paused", "proposeExisting", "templateID", "autoVersion", "autoExisting"], what: "filer.folders")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        path = try c.decode(String.self, forKey: .path)
        let modeText = try c.decodeIfPresent(String.self, forKey: .mode) ?? FilerFolderMode.ask.rawValue
        guard let parsed = FilerFolderMode(rawValue: modeText) else {
            throw LuskoRuleDecoding.fail(decoder, "folder \"\(id)\": mode must be \"ask\" or \"auto\", got \"\(modeText)\"")
        }
        mode = parsed
        paused = try c.decodeIfPresent(Bool.self, forKey: .paused) ?? false
        proposeExisting = try c.decodeIfPresent(Bool.self, forKey: .proposeExisting) ?? false
        templateID = try c.decodeIfPresent(String.self, forKey: .templateID)
        autoVersion = try c.decodeIfPresent(Int.self, forKey: .autoVersion)
        autoExisting = try c.decodeIfPresent(Bool.self, forKey: .autoExisting) ?? false
    }
}

enum FilerRuleKind: String, Codable, Equatable, Sendable { case filing, naming }

/// A rule is a sentence that guides the model, and it may say what it does (§0.3). The first shape of a rule, a `kind` with a `folder` or an `example`, loads as actions.
struct FilerRule: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var text: String
    var on = true
    var actions: [FilerRuleAction] = []

    init(id: String, text: String, on: Bool = true, actions: [FilerRuleAction]) {
        self.id = id
        self.text = text
        self.on = on
        self.actions = actions
    }

    /// A rule in its first shape. A folder is a `file` action and an example a `rename`, in the order that says which the rule is about.
    init(id: String, kind: FilerRuleKind, text: String, folder: String? = nil, example: String? = nil, on: Bool = true) {
        self.id = id
        self.text = text
        self.on = on
        let file = FilerRuleAction(kind: FilerFileAction.id, values: folder.map { ["folder": $0] } ?? [:])
        let rename = FilerRuleAction(kind: FilerRenameAction.id, values: example.map { ["example": $0] } ?? [:])
        switch kind {
        case .filing: actions = example == nil ? [file] : [file, rename]
        case .naming: actions = folder == nil ? [rename] : [rename, file]
        }
    }

    /// What Decide reads until Slice M8, and what the first of its actions says the rule is about.
    var kind: FilerRuleKind { actions.first?.kind == FilerRenameAction.id ? .naming : .filing }

    var folder: String? {
        get { actions.first { $0.kind == FilerFileAction.id }?.values["folder"] }
        set { setValue(newValue, key: "folder", kind: FilerFileAction.id) }
    }

    var example: String? {
        get { actions.first { $0.kind == FilerRenameAction.id }?.values["example"] }
        set { setValue(newValue, key: "example", kind: FilerRenameAction.id) }
    }

    private mutating func setValue(_ value: String?, key: String, kind: String) {
        if let index = actions.firstIndex(where: { $0.kind == kind }) { actions[index].values[key] = value } else if let value { actions.append(FilerRuleAction(kind: kind, values: [key: value])) }
    }

    private enum CodingKeys: String, CodingKey { case id, kind, text, folder, example, on, actions }

    init(from decoder: Decoder) throws {
        try LuskoRuleDecoding.rejectUnknownKeys(decoder, allowed: ["id", "kind", "text", "folder", "example", "on", "actions"], what: "filer.rules")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        text = try c.decode(String.self, forKey: .text)
        on = try c.decodeIfPresent(Bool.self, forKey: .on) ?? true
        if let listed = try c.decodeIfPresent([FilerRuleAction].self, forKey: .actions) { actions = listed; return }
        guard let kindText = try c.decodeIfPresent(String.self, forKey: .kind) else { actions = []; return }
        guard let parsed = FilerRuleKind(rawValue: kindText) else {
            throw LuskoRuleDecoding.fail(decoder, "rule \"\(id)\": kind must be \"filing\" or \"naming\", got \"\(kindText)\"")
        }
        self = FilerRule(id: id, kind: parsed, text: text, folder: try c.decodeIfPresent(String.self, forKey: .folder), example: try c.decodeIfPresent(String.self, forKey: .example), on: on)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(text, forKey: .text)
        try c.encode(on, forKey: .on)
        try c.encode(actions, forKey: .actions)
    }
}

struct FilerWhenNothingFits: Codable, Equatable, Sendable {
    enum Unsure: String, Codable, Sendable { case inbox, archive }
    enum NoRule: String, Codable, Sendable { case archive, trash }

    var unsure: Unsure = .inbox
    var noRule: NoRule = .archive
    var archiveFolder = "~/Archive"
    var archivePattern = "MMMM yyyy"
    var trashAfterDays = 30

    init() {}

    private enum CodingKeys: String, CodingKey { case unsure, noRule, archiveFolder, archivePattern, trashAfterDays }

    init(from decoder: Decoder) throws {
        try LuskoRuleDecoding.rejectUnknownKeys(decoder, allowed: ["unsure", "noRule", "archiveFolder", "archivePattern", "trashAfterDays"],
                                                what: "filer.whenNothingFits")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        unsure = try c.decodeIfPresent(Unsure.self, forKey: .unsure) ?? .inbox
        noRule = try c.decodeIfPresent(NoRule.self, forKey: .noRule) ?? .archive
        archiveFolder = try c.decodeIfPresent(String.self, forKey: .archiveFolder) ?? "~/Archive"
        archivePattern = try c.decodeIfPresent(String.self, forKey: .archivePattern) ?? "MMMM yyyy"
        trashAfterDays = try c.decodeIfPresent(Int.self, forKey: .trashAfterDays) ?? 30
    }
}

struct FilerReadSettings: Codable, Equatable, Sendable {
    var filesPerHour = 500
    var pauseOnBattery = true
    /// How long a folder may stay silent before a read of it is given up, in seconds. A folder can stop answering while macOS waits on a permission question.
    var folderTimeout = FilerReadSettings.defaultFolderTimeout

    static let defaultFolderTimeout: TimeInterval = 60
    static let folderTimeoutRange: ClosedRange<TimeInterval> = 5...3_600

    init() {}


    private enum CodingKeys: String, CodingKey { case filesPerHour, pauseOnBattery, folderTimeout }

    init(from decoder: Decoder) throws {
        try LuskoRuleDecoding.rejectUnknownKeys(decoder, allowed: ["filesPerHour", "pauseOnBattery", "folderTimeout"], what: "filer.read")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        filesPerHour = try c.decodeIfPresent(Int.self, forKey: .filesPerHour) ?? 500
        pauseOnBattery = try c.decodeIfPresent(Bool.self, forKey: .pauseOnBattery) ?? true
        folderTimeout = try c.decodeIfPresent(TimeInterval.self, forKey: .folderTimeout) ?? Self.defaultFolderTimeout
    }
}

struct FilerConfig: Codable, Equatable, Sendable {
    var instructions: String?
    var rules: [FilerRule] = []
    var whenNothingFits = FilerWhenNothingFits()
    var folders: [FilerFolder] = []
    var ai = LuskoAIConfig()
    var read = FilerReadSettings()
    /// "Places Filer may suggest" (Slice 4A, decision 22): folders, besides the rules' own, where Decide may propose putting a file no rule covers. Each is `~/…` or
    /// absolute. nil means `defaultSuggestPlaces`; an empty list means "only the folders my rules name". Places belong to templates now, so `seedingDefaults` empties this
    /// once (§0.6: no seeded destinations), and it goes with Decide in Slice M8.
    var suggestPlaces: [String]?
    /// The person's prompts (`FilerPromptStore` holds the texts and their versions). Filled once, when the library first opens.
    var prompts: [FilerPromptEntry] = []
    /// Saved bundles of prompt, models, budgets and places (§0.6), made on Templates or in Workbench and run by folders.
    var templates: [FilerTemplate] = []
    /// Where synced notes go (Slice 5A). nil until the person sets the sync server up, so a config that never did is saved as it was.
    var sync: FilerSyncSettings?
    /// Library's "Why it came up" (decision 11). nil until the person changes it, for the same reason.
    var library: FilerLibrarySettings?

    /// What a config that never set the list offers: the person's Documents folder.
    static let defaultSuggestPlaces = ["~/Documents"]

    init() {}

    private enum LegacyKeys: String, CodingKey { case thunk }

    private enum CodingKeys: String, CodingKey { case instructions, rules, whenNothingFits, folders, ai, read, suggestPlaces, prompts, templates, sync, library }

    init(from decoder: Decoder) throws {
        try LuskoRuleDecoding.rejectUnknownKeys(decoder, allowed: ["instructions", "rules", "whenNothingFits", "folders", "ai", "read", "suggestPlaces", "prompts", "templates", "sync", "library", "thunk"], what: "filer")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        instructions = try c.decodeIfPresent(String.self, forKey: .instructions)
        rules = try c.decodeIfPresent([FilerRule].self, forKey: .rules) ?? []
        whenNothingFits = try c.decodeIfPresent(FilerWhenNothingFits.self, forKey: .whenNothingFits) ?? FilerWhenNothingFits()
        folders = try c.decodeIfPresent([FilerFolder].self, forKey: .folders) ?? []
        ai = try c.decodeIfPresent(LuskoAIConfig.self, forKey: .ai) ?? LuskoAIConfig()
        read = try c.decodeIfPresent(FilerReadSettings.self, forKey: .read) ?? FilerReadSettings()
        suggestPlaces = try c.decodeIfPresent([String].self, forKey: .suggestPlaces)
        prompts = try c.decodeIfPresent([FilerPromptEntry].self, forKey: .prompts) ?? []
        templates = try c.decodeIfPresent([FilerTemplate].self, forKey: .templates) ?? []
        // `thunk` is the key an earlier build wrote. It is still read so a saved config loads; saving writes `sync`.
        sync = try c.decodeIfPresent(FilerSyncSettings.self, forKey: .sync) ?? decoder.container(keyedBy: LegacyKeys.self).decodeIfPresent(FilerSyncSettings.self, forKey: .thunk)
        library = try c.decodeIfPresent(FilerLibrarySettings.self, forKey: .library)
    }

    /// What a plan takes from "When nothing fits", so a change there makes a stored plan stale.
    var catchAllKey: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(whenNothingFits)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// The folders Filer may suggest besides the rules' own: the person's list, or the default when they never set one.
    var placesFilerMaySuggest: [String] { suggestPlaces ?? Self.defaultSuggestPlaces }

    func folder(id: String) -> FilerFolder? { folders.first { $0.id == id } }

    /// The provider block copied from Organizer's `ai` once (section 5.2): it holds the person's consent and choices, not rules. Returns
    /// nil when Filer already has providers, or Organizer has none. The key stays in the Keychain under the provider id, so it follows.
    func adoptingProviders(from organizer: LuskoAIConfig?) -> FilerConfig? {
        guard ai.providers.isEmpty, let organizer, !organizer.providers.isEmpty else { return nil }
        var copy = self
        copy.ai = organizer
        return copy
    }

    // MARK: ruleset hash

    /// SHA-256 of the canonical JSON of what decides where a file goes: the instructions, the rules that are on (id, kind, text, folder,
    /// example), `whenNothingFits` and the places Filer may suggest. Watched folders and scan results are NOT part of it: they do not change a decision, and a
    /// destination that has since vanished is caught when the move is planned.
    var rulesetHash: String { SHA256.hash(data: Data(rulesetJSON.utf8)).map { String(format: "%02x", $0) }.joined() }

    /// The canonical JSON the hash is taken over. It is kept in the `ruleset` table, so a proposal's `ruleset_hash` can be explained later.
    var rulesetJSON: String {
        struct Hashed: Encodable {
            struct Rule: Encodable { var id: String; var kind: String; var text: String; var folder: String?; var example: String? }
            var instructions: String
            var rules: [Rule]
            var whenNothingFits: FilerWhenNothingFits
            /// Only when the person set it: a config that never did hashes as it always did.
            var suggestPlaces: [String]?
        }
        let hashed = Hashed(instructions: instructions ?? "",
                            rules: rules.filter(\.on).map { Hashed.Rule(id: $0.id, kind: $0.kind.rawValue, text: $0.text, folder: $0.folder, example: $0.example) },
                            whenNothingFits: whenNothingFits, suggestPlaces: suggestPlaces)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: (try? encoder.encode(hashed)) ?? Data(), as: UTF8.self)
    }

    // MARK: problems

    /// Everything wrong with this configuration, as problems the config store reports.
    func problems(home: String = NSHomeDirectory(), appSupport: String? = nil) -> [LuskoConfigProblem] {
        var found: [LuskoConfigProblem] = []
        var seen = Set<String>()
        for folder in folders {
            let scope = "filer.folders[\(folder.id)]"
            if !seen.insert(folder.id).inserted {
                found.append(LuskoConfigProblem(scope: scope, severity: .error, detail: "Two watched folders share the id \"\(folder.id)\". Only the first is used; rename the other."))
            }
            if let why = FilerFolderPolicy.refusal(path: folder.path, home: home, appSupport: appSupport) {
                found.append(LuskoConfigProblem(scope: scope, severity: .error, detail: "Filer will not watch \"\(folder.path)\": \(why)."))
            }
            if let wanted = folder.templateID, !templates.contains(where: { $0.id == wanted }) {
                found.append(LuskoConfigProblem(scope: scope, severity: .error, detail: "This folder names a template that is not there, \"\(wanted)\"."))
            }
            if folder.mode == .auto, let template = FilerTemplatePolicy.template(for: folder, in: self), let why = FilerTemplatePolicy.autoRefusal(folder: folder, template: template, home: home) {
                found.append(LuskoConfigProblem(scope: scope, severity: .error, detail: "This folder can't go automatic: \(why)."))
            }
        }
        var promptsSeen = Set<String>()
        for prompt in prompts {
            if !FilerPromptStore.validID(prompt.id) {
                found.append(LuskoConfigProblem(scope: "filer.prompts[\(prompt.id)]", severity: .error, detail: "\"\(prompt.id)\" is not a usable prompt id. Use letters, digits, _ and -."))
            } else if !promptsSeen.insert(prompt.id).inserted {
                found.append(LuskoConfigProblem(scope: "filer.prompts[\(prompt.id)]", severity: .error, detail: "Two prompts share the id \"\(prompt.id)\". Rename one."))
            }
        }
        var templatesSeen = Set<String>()
        for template in templates where !templatesSeen.insert(template.id).inserted {
            found.append(LuskoConfigProblem(scope: "filer.templates[\(template.id)]", severity: .error, detail: "Two templates share the id \"\(template.id)\". Rename one."))
        }
        var rulesSeen = Set<String>()
        for rule in rules where !rulesSeen.insert(rule.id).inserted {
            found.append(LuskoConfigProblem(scope: "filer.rules[\(rule.id)]", severity: .error, detail: "Two rules share the id \"\(rule.id)\". Rename one."))
        }
        return found
    }
}

/// What the document holds under the `filer` key.
enum FilerEntry: Equatable, Sendable {
    case config(FilerConfig)
    /// The raw JSON is preserved so saving the config does not delete what the person typed.
    case invalid(raw: LuskoJSONValue, reason: String)

    var config: FilerConfig? {
        if case .config(let c) = self { return c }
        return nil
    }
}

/// Which folders Filer may be asked to watch, and what stops a new one. Pure: the link check takes the file system as a closure.
enum FilerFolderPolicy {
    /// Why this folder may not be watched, or nil. Re-judged whenever a scan starts, not only when the folder is added.
    static func refusal(path: String, home: String = NSHomeDirectory(), appSupport: String? = nil,
                        isLink: (String) -> Bool = FilerFolderPolicy.isLink) -> String? {
        guard LuskoRulePaths.isAbsoluteOrHome(path) else { return LuskoToolWords.text("the folder must start with / or ~") }
        if let why = LuskoRuleSafety.refusedReason(forFolder: path, depth: 8, home: home, appSupport: appSupport) { return why }
        if isLink(LuskoRulePaths.expand(path, home: home)) { return LuskoToolWords.text("this folder is a link; watch the real folder instead") }
        return nil
    }

    /// Why a NEW folder cannot be added next to the ones already watched, or nil. A folder inside another (or the same one) would put
    /// every file in it into Library twice, so it is refused with the folder that already covers it named.
    static func addRefusal(path: String, existing: [FilerFolder], home: String = NSHomeDirectory(), appSupport: String? = nil,
                           isLink: (String) -> Bool = FilerFolderPolicy.isLink) -> String? {
        if let why = refusal(path: path, home: home, appSupport: appSupport, isLink: isLink) { return why }
        for other in existing where overlaps(path, other.path, home: home) {
            return String(format: LuskoToolWords.text("it is already covered by %@ (%@)"), "\(displayName(for: other.path))", "\(other.path)")
        }
        return nil
    }

    /// True when the two folders are the same, or one contains the other (after `~` and symlinks).
    static func overlaps(_ a: String, _ b: String, home: String = NSHomeDirectory()) -> Bool {
        func variants(_ raw: String) -> Set<String> {
            let path = LuskoRulePaths.expand(raw, home: home)
            return [path, URL(fileURLWithPath: path).resolvingSymlinksInPath().path]
        }
        for x in variants(a) {
            for y in variants(b) where x == y || x.hasPrefix(y + "/") || y.hasPrefix(x + "/") { return true }
        }
        return false
    }

    /// Is this a real folder (not a link, not missing)?
    static func isRealDirectory(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
    }

    static func displayName(for path: String) -> String {
        let name = (path as NSString).lastPathComponent
        return name.isEmpty ? path : name
    }

    /// A readable id for a new folder: `f_` and the folder's name, made unique among `existing`.
    static func newID(for path: String, existing: [FilerFolder]) -> String {
        let letters = displayName(for: path).lowercased().filter { $0.isLetter || $0.isNumber }
        let base = "f_" + (letters.isEmpty ? "folder" : String(letters.prefix(16)))
        var candidate = base
        var n = 2
        while existing.contains(where: { $0.id == candidate }) { candidate = "\(base)\(n)"; n += 1 }
        return candidate
    }

    static func isLink(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFLNK
    }
}

// MARK: - The central model choice (docs/lusko/PLAN-CENTRAL-AI-MODELS.md §3.2, Track C1)

extension FilerConfig {
    /// What the AI gate reads for Filer: the models, keys' ids and Filer's own agreements come from the central `ai` section; the switch, privacy
    /// and batch size stay Filer's (`filer.ai`). A section that cannot be read gives a closed gate. Never written back: it is a view of two places.
    func gateAI(from store: LuskoConfigStore) -> LuskoAIConfig {
        LuskoAICentralStore.gateConfig(store, tool: .filer, toolEnabled: ai.enabled, privacy: ai.privacy, batch: ai.batch)
    }

    /// This configuration with `ai` replaced by `gateAI`, for everything that asks the gate or lists providers. Not for saving.
    func readingModels(from store: LuskoConfigStore) -> FilerConfig {
        var copy = self
        copy.ai = gateAI(from: store)
        return copy
    }
}
