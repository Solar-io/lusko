// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Templates: a saved bundle of prompt, rules, actions, places, models and budgets (docs/lusko/WPN-FILER-REBUILD.md §0.6). PURE and TEST-LINKED:
// Foundation only. This is `filer.templates[]` in config.json: Save as Template writes one, loading it gives back the same setup, and a folder runs one
// (`FilerTemplates.swift` holds those rules).
//
// A template holds no destination of its own until the person gives it one, and nothing here can name an action outside the kinds the reply parser
// knows. Decoding is strict, as for the rest of the `filer` key.

import Foundation

struct FilerTemplate: Codable, Equatable, Identifiable, Sendable {
    struct PromptRef: Codable, Equatable, Sendable {
        var id: String
        /// nil follows the latest version. A number pins it.
        var version: Int?

        init(id: String, version: Int? = nil) { self.id = id; self.version = version }

        private enum CodingKeys: String, CodingKey { case id, version }

        init(from decoder: Decoder) throws {
            try LuskoRuleDecoding.rejectUnknownKeys(decoder, allowed: ["id", "version"], what: "filer.templates[].prompt")
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            version = try c.decodeIfPresent(Int.self, forKey: .version)
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(id, forKey: .id)
            // `version: null` is what "follows the latest" looks like in the file, so it stays visible there.
            try c.encode(version, forKey: .version)
        }
    }

    struct Place: Codable, Equatable, Sendable {
        var id: String
        var path: String

        init(id: String, path: String) { self.id = id; self.path = path }

        private enum CodingKeys: String, CodingKey { case id, path }

        init(from decoder: Decoder) throws {
            try LuskoRuleDecoding.rejectUnknownKeys(decoder, allowed: ["id", "path"], what: "filer.templates[].places")
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            path = try c.decode(String.self, forKey: .path)
        }
    }

    /// Empty means the provider's own model for that job.
    struct Models: Codable, Equatable, Sendable {
        var provider = ""
        var read = ""
        var readPictures = ""
        var organize = ""

        init(provider: String = "", read: String = "", readPictures: String = "", organize: String = "") {
            self.provider = provider
            self.read = read
            self.readPictures = readPictures
            self.organize = organize
        }

        private enum CodingKeys: String, CodingKey { case provider, read, readPictures, organize }

        init(from decoder: Decoder) throws {
            try LuskoRuleDecoding.rejectUnknownKeys(decoder, allowed: ["provider", "read", "readPictures", "organize"], what: "filer.templates[].models")
            let c = try decoder.container(keyedBy: CodingKeys.self)
            provider = try c.decodeIfPresent(String.self, forKey: .provider) ?? ""
            read = try c.decodeIfPresent(String.self, forKey: .read) ?? ""
            readPictures = try c.decodeIfPresent(String.self, forKey: .readPictures) ?? ""
            organize = try c.decodeIfPresent(String.self, forKey: .organize) ?? ""
        }
    }

    var id: String
    var name: String
    var prompt: PromptRef
    /// The rules this template uses, by id. nil is every rule that is on.
    var rules: [String]?
    var actions: [String] = FilerTemplate.defaultActions
    var places: [Place] = []
    /// `copy` or `move`, for Slice 5. The default copies, so tuning is safe (decision 27).
    var apply = "copy"
    var mapping = true
    var models = Models()
    var read = FilerDeepReadSettings()
    var organize = FilerOrganizeSettings()

    init(id: String, name: String, prompt: PromptRef, rules: [String]? = nil) {
        self.id = id
        self.name = name
        self.prompt = prompt
        self.rules = rules
    }

    private enum CodingKeys: String, CodingKey { case id, name, prompt, rules, actions, places, apply, mapping, models, read, organize }

    init(from decoder: Decoder) throws {
        try LuskoRuleDecoding.rejectUnknownKeys(decoder, allowed: ["id", "name", "prompt", "rules", "actions", "places", "apply", "mapping", "models", "read", "organize"], what: "filer.templates")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        prompt = try c.decode(PromptRef.self, forKey: .prompt)
        rules = try c.decodeIfPresent([String].self, forKey: .rules)
        actions = (try c.decodeIfPresent([String].self, forKey: .actions) ?? Self.defaultActions).map(FilerActionRegistry.canonical)
        for word in actions where FilerActionRegistry.standard.kind(word) == nil { throw LuskoRuleDecoding.fail(decoder, "template \"\(id)\": \"\(word)\" is not an action this build knows") }
        places = try c.decodeIfPresent([Place].self, forKey: .places) ?? []
        apply = try c.decodeIfPresent(String.self, forKey: .apply) ?? "copy"
        guard apply == "copy" || apply == "move" else { throw LuskoRuleDecoding.fail(decoder, "template \"\(id)\": apply must be \"copy\" or \"move\", got \"\(apply)\"") }
        mapping = try c.decodeIfPresent(Bool.self, forKey: .mapping) ?? true
        models = try c.decodeIfPresent(Models.self, forKey: .models) ?? Models()
        read = try c.decodeIfPresent(FilerDeepReadSettings.self, forKey: .read) ?? FilerDeepReadSettings()
        organize = try c.decodeIfPresent(FilerOrganizeSettings.self, forKey: .organize) ?? FilerOrganizeSettings()
    }

    static let defaultActions = [FilerFileAction.id, FilerRenameAction.id]

    /// The one template made once, with the person's prompt and no places (§0.6).
    static let defaultID = "t_main"
    static func makeDefault() -> FilerTemplate { FilerTemplate(id: defaultID, name: FilerDefaultPrompt.name, prompt: PromptRef(id: FilerDefaultPrompt.id)) }

    /// A readable id, unique among `existing`.
    static func newID(name: String, existing: [FilerTemplate]) -> String {
        let letters = name.lowercased().filter { $0.isLetter || $0.isNumber }
        let base = "t_" + (letters.isEmpty ? "template" : String(letters.prefix(16)))
        var candidate = base
        var n = 2
        while existing.contains(where: { $0.id == candidate }) { candidate = "\(base)\(n)"; n += 1 }
        return candidate
    }
}

extension FilerConfig {
    static let instructionsRuleID = "r_instructions"

    /// `prompts` and `templates` as they should be once the prompt's first version exists, or nil when nothing needs writing. A person's own entries are
    /// never changed: only a missing default is added, once.
    func seedingDefaults(prompt entry: FilerPromptEntry) -> FilerConfig? {
        var next = self
        if !prompts.contains(where: { $0.id == entry.id }) { next.prompts.append(entry) }
        if templates.isEmpty { next.templates = [FilerTemplate.makeDefault()] }
        // §0.6: no seeded destinations. A place is something a person chose.
        if suggestPlaces == nil { next.suggestPlaces = [] }
        // §0.4: what was written as instructions is a rule that does nothing but guide the model.
        if let words = instructions?.trimmingCharacters(in: .whitespacesAndNewlines), !words.isEmpty {
            next.rules.insert(FilerRule(id: FilerConfig.instructionsRuleID, text: words, actions: []), at: 0)
            next.instructions = nil
        }
        return next == self ? nil : next
    }
}
