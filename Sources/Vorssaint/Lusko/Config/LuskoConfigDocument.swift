// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The shape of `config.json`.
//
// Ported from `Sources/LuskoKit/Config/LuskoConfig.swift` in the pre-fork
// repository, with the module table dropped: the hub's install flags live in
// `UserDefaults` now (that is what makes our features first-class citizens of
// upstream's lifecycle), so this file is for the things `UserDefaults` is bad
// at — lists of records a person or a script wants to read, diff and edit.
//
// The host knows about exactly two keys, `schemaVersion` and `webApps`, and
// preserves everything else verbatim in `extras`. That is not laziness: it is
// the mechanism by which a feature can store its own configuration in the same
// human-readable file without this type learning what it is, and it is what
// stops an older build from silently deleting a newer build's section.

import Foundation

struct LuskoConfigDocument: Equatable, Sendable {
    /// Bumped only by a migration. A config from the future refuses to load
    /// rather than guessing what changed.
    static let currentSchemaVersion = 1

    /// The key a web app record list lives under. Named here, once.
    static let webAppsKey = "webApps"

    /// WP-F. The key a float record list lives under.
    static let floatsKey = "floats"

    /// The old `folderRules` and `organizer` keys (the rules engine and Organizer before Filer). No code reads them as records any more:
    /// they are unknown keys now, so `extras` writes them back verbatim and config.json stays whole (docs/lusko/WPN-FILER-REBUILD.md Slice 12).
    /// The one thing still read from `organizer` is its `ai` block, once, so a person's providers carry over to Filer (`legacyOrganizerAI`).
    static let legacyOrganizerKey = "organizer"

    /// Filer. The key the Filer rebuild's configuration lives under (docs/lusko/WPN-FILER-REBUILD.md §6.1).
    static let filerKey = "filer"

    /// Clipboard Organizer. The key its AI switches and consent live under (docs/lusko/WPQ-CLIPBOARD.md §8.1).
    static let clipboardOrganizerKey = "clipboardOrganizer"

    /// One place for AI models (docs/lusko/PLAN-CENTRAL-AI-MODELS.md). The providers, defaults and each tool's model and agreements.
    static let centralAIKey = "ai"

    var schemaVersion: Int
    var webApps: [LuskoWebAppRecord]
    /// WP-F. Pinned window floats (docs/lusko/WPF-FLOAT.md §4.8).
    var floats: [LuskoFloatRecord]
    /// Filer. nil = the key is absent. A value that fails to decode stays here as `.invalid`, kept verbatim.
    var filerEntry: FilerEntry?
    /// Clipboard Organizer. Same contract as `filerEntry`: nil = absent, `.invalid` = raw JSON kept, reported, never run.
    var clipboardOrganizerEntry: LuskoClipOrganizerEntry?
    /// The central AI section. nil = the key is absent (see `LuskoAIMigration`). Same contract as `filerEntry`.
    var aiEntry: LuskoAICentralEntry?
    /// Every key this build does not recognise, written back untouched.
    var extras: [String: LuskoJSONValue]

    init(schemaVersion: Int = LuskoConfigDocument.currentSchemaVersion,
         webApps: [LuskoWebAppRecord] = [],
         floats: [LuskoFloatRecord] = [],
         filerEntry: FilerEntry? = nil,
         clipboardOrganizerEntry: LuskoClipOrganizerEntry? = nil,
         aiEntry: LuskoAICentralEntry? = nil,
         extras: [String: LuskoJSONValue] = [:]) {
        self.schemaVersion = schemaVersion
        self.webApps = webApps
        self.floats = floats
        self.filerEntry = filerEntry
        self.clipboardOrganizerEntry = clipboardOrganizerEntry
        self.aiEntry = aiEntry
        self.extras = extras
    }

    static let knownKeys: Set<String> = ["schemaVersion", webAppsKey, floatsKey, filerKey, clipboardOrganizerKey, centralAIKey]

    // MARK: - Errors

    enum LoadError: Error, Equatable, CustomStringConvertible {
        case notAnObject
        case fromTheFuture(found: Int, supported: Int)
        case webAppsNotAnArray
        case floatsNotAnArray
        case floatUndecodable(index: Int, reason: String)
        case webAppUndecodable(index: Int, reason: String)

        var description: String {
            switch self {
            case .notAnObject:
                return "config.json is not a JSON object. The whole file must be "
                    + "wrapped in { … }."
            case .fromTheFuture(let found, let supported):
                return """
                    config.json declares schemaVersion \(found) but this build of \
                    Lusko understands up to \(supported). Refusing to load it rather \
                    than guessing what changed.
                    """
            case .webAppsNotAnArray:
                return "\"webApps\" is present but is not an array."
            case .webAppUndecodable(let index, let reason):
                return "webApps[\(index)] could not be read: \(reason)"
            case .floatsNotAnArray:
                return "\"floats\" is present but is not an array."
            case .floatUndecodable(let index, let reason):
                return "floats[\(index)] could not be read: \(reason)"
            }
        }
    }

    // MARK: - Round trip

    init(document: LuskoJSONValue) throws {
        guard let object = document.objectValue else { throw LoadError.notAnObject }

        let version = object["schemaVersion"]?.intValue
            ?? LuskoConfigDocument.currentSchemaVersion
        guard version <= LuskoConfigDocument.currentSchemaVersion else {
            throw LoadError.fromTheFuture(found: version,
                                          supported: LuskoConfigDocument.currentSchemaVersion)
        }
        schemaVersion = version

        if let raw = object[LuskoConfigDocument.webAppsKey] {
            guard let entries = raw.arrayValue else { throw LoadError.webAppsNotAnArray }
            var records: [LuskoWebAppRecord] = []
            for (index, entry) in entries.enumerated() {
                do {
                    records.append(try entry.decoded(as: LuskoWebAppRecord.self))
                } catch {
                    throw LoadError.webAppUndecodable(index: index,
                                                      reason: String(describing: error))
                }
            }
            webApps = records
        } else {
            webApps = []
        }

        if let raw = object[LuskoConfigDocument.floatsKey] {
            guard let entries = raw.arrayValue else { throw LoadError.floatsNotAnArray }
            var records: [LuskoFloatRecord] = []
            for (index, entry) in entries.enumerated() {
                do {
                    records.append(try entry.decoded(as: LuskoFloatRecord.self))
                } catch {
                    throw LoadError.floatUndecodable(index: index,
                                                     reason: String(describing: error))
                }
            }
            floats = records
        } else {
            floats = []
        }

        if let raw = object[LuskoConfigDocument.filerKey] {
            do {
                filerEntry = .config(try raw.decoded(as: FilerConfig.self))
            } catch {
                filerEntry = .invalid(raw: raw, reason: LuskoConfigDocument.describe(error))
            }
        } else {
            filerEntry = nil
        }

        if let raw = object[LuskoConfigDocument.clipboardOrganizerKey] {
            do {
                clipboardOrganizerEntry = .config(try raw.decoded(as: LuskoClipOrganizerConfig.self))
            } catch {
                clipboardOrganizerEntry = .invalid(raw: raw, reason: LuskoConfigDocument.describe(error))
            }
        } else {
            clipboardOrganizerEntry = nil
        }

        if let raw = object[LuskoConfigDocument.centralAIKey] {
            do {
                aiEntry = .config(try raw.decoded(as: LuskoAICentralConfig.self))
            } catch {
                aiEntry = .invalid(raw: raw, reason: LuskoConfigDocument.describe(error))
            }
        } else {
            aiEntry = nil
        }

        extras = object.filter { !LuskoConfigDocument.knownKeys.contains($0.key) }
    }

    var document: LuskoJSONValue {
        var object = extras
        object["schemaVersion"] = .int(schemaVersion)
        // Only written when there is something to write, so an untouched config
        // stays as short as the person who typed it left it.
        if !webApps.isEmpty,
           let encoded = try? LuskoJSONValue.encoding(webApps) {
            object[LuskoConfigDocument.webAppsKey] = encoded
        }
        if !floats.isEmpty,
           let encoded = try? LuskoJSONValue.encoding(floats) {
            object[LuskoConfigDocument.floatsKey] = encoded
        }
        switch filerEntry {
        case .config(let config)?:
            if let encoded = try? LuskoJSONValue.encoding(config) { object[LuskoConfigDocument.filerKey] = encoded }
        case .invalid(let raw, _)?:
            object[LuskoConfigDocument.filerKey] = raw
        case nil:
            break
        }
        switch clipboardOrganizerEntry {
        case .config(let config)?:
            if let encoded = try? LuskoJSONValue.encoding(config) { object[LuskoConfigDocument.clipboardOrganizerKey] = encoded }
        case .invalid(let raw, _)?:
            object[LuskoConfigDocument.clipboardOrganizerKey] = raw
        case nil:
            break
        }
        switch aiEntry {
        case .config(let config)?:
            if let encoded = try? LuskoJSONValue.encoding(config) { object[LuskoConfigDocument.centralAIKey] = encoded }
        case .invalid(let raw, _)?:
            object[LuskoConfigDocument.centralAIKey] = raw
        case nil:
            break
        }
        return .object(object)
    }

    /// Filer's configuration when it decoded; nil when absent or unreadable.
    var filer: FilerConfig? { filerEntry?.config }

    /// The old Organizer's `ai` block (providers and consent), when the verbatim `organizer` section has one that decodes. Read to carry a person's
    /// providers over to Filer; nothing writes it.
    var legacyOrganizerAI: LuskoAIConfig? {
        extras[LuskoConfigDocument.legacyOrganizerKey]?.objectValue?["ai"].flatMap { try? $0.decoded(as: LuskoAIConfig.self) }
    }

    /// Filer's configuration with Organizer's providers carried over when Filer has none yet. Every reader of the shared provider list uses
    /// this, so the Clipboard Organizer sees the same providers before Filer has started and written the carry-over itself.
    var filerWithLegacyProviders: FilerConfig? {
        let base = filer ?? (filerEntry == nil ? FilerConfig() : nil)
        return base.map { $0.adoptingProviders(from: legacyOrganizerAI) ?? $0 }
    }

    /// The one provider list Filer and the Clipboard Organizer share.
    var sharedAI: LuskoAIConfig { filerWithLegacyProviders?.ai ?? LuskoAIConfig() }

    /// Clipboard Organizer's configuration when it decoded; nil when absent or unreadable.
    var clipboardOrganizer: LuskoClipOrganizerConfig? { clipboardOrganizerEntry?.config }

    /// The central AI section when it decoded; nil when absent or unreadable. `LuskoAICentralStore.effective` is what the gates read.
    var centralAI: LuskoAICentralConfig? { aiEntry?.config }

    /// A decode error as one readable sentence (Swift's own description is a struct dump).
    static func describe(_ error: Error) -> String {
        if let decoding = error as? DecodingError {
            switch decoding {
            case .dataCorrupted(let ctx): return ctx.debugDescription
            case .keyNotFound(let key, _): return "missing \"\(key.stringValue)\""
            case .typeMismatch(_, let ctx), .valueNotFound(_, let ctx):
                let path = ctx.codingPath.map(\.stringValue).joined(separator: ".")
                return "\(ctx.debugDescription) (at \(path))"
            @unknown default: break
            }
        }
        return String(describing: error)
    }

    func serialized() throws -> Data {
        var data = try LuskoJSONValue.canonicalEncoder().encode(document)
        // A trailing newline, because this is a file people open in an editor
        // and diff, and a missing one shows up as "\ No newline at end of file"
        // on every single diff forever.
        if data.last != 0x0A { data.append(0x0A) }
        return data
    }

    init(serialized data: Data) throws {
        let document = try JSONDecoder().decode(LuskoJSONValue.self, from: data)
        try self.init(document: document)
    }

    // MARK: - Validation

    /// Everything wrong with this document that is not a parse failure.
    ///
    /// A parse failure is reported separately, by the store, because the store
    /// is the only thing that knows whether the unreadable original survived.
    var problems: [LuskoConfigProblem] {
        var found = webApps.flatMap(\.problems)
        for duplicate in LuskoWebAppRecord.duplicates(in: webApps.map(\.id)) {
            found.append(LuskoConfigProblem(
                scope: LuskoConfigDocument.webAppsKey, severity: .error,
                detail: "Two web apps share the id \"\(duplicate)\". Only the first "
                    + "is reachable; rename the other."))
        }
        found.append(contentsOf: floats.flatMap(\.problems))
        for duplicate in LuskoWebAppRecord.duplicates(in: floats.map(\.id)) {
            found.append(LuskoConfigProblem(
                scope: LuskoConfigDocument.floatsKey, severity: .error,
                detail: "Two floats share the id \"\(duplicate)\". Only the first "
                    + "is used; rename the other."))
        }
        found.append(contentsOf: filerProblems)
        found.append(contentsOf: clipboardOrganizerProblems)
        found.append(contentsOf: centralAIProblems)
        return found
    }

    /// Everything wrong with the `filer` key: an unreadable value, then duplicate ids and folders Filer will not watch.
    var filerProblems: [LuskoConfigProblem] {
        switch filerEntry {
        case nil:
            return []
        case .invalid(_, let reason)?:
            return [LuskoConfigProblem(
                scope: LuskoConfigDocument.filerKey, severity: .error,
                detail: "The filer section cannot be read and will not run: \(reason). "
                    + "Fix it in config.json; it is kept as written until you do.")]
        case .config(let config)?:
            return config.problems()
        }
    }

    /// Everything wrong with the `clipboardOrganizer` key: an unreadable value, then its structural problems and any provider it names that
    /// Filer's list (the app's one list of providers, `filer.ai.providers`) does not hold.
    var clipboardOrganizerProblems: [LuskoConfigProblem] {
        switch clipboardOrganizerEntry {
        case nil:
            return []
        case .invalid(_, let reason)?:
            return [LuskoConfigProblem(
                scope: LuskoConfigDocument.clipboardOrganizerKey, severity: .error,
                detail: "The clipboardOrganizer section cannot be read and will not run: \(reason). "
                    + "Fix it in config.json; it is kept as written until you do.")]
        case .config(let config)?:
            return config.problems(providers: sharedAI.providers)
        }
    }

    /// Everything wrong with the `ai` key: an unreadable value, then its structural problems. While it is absent and Filer is unreadable,
    /// the migration waits and says so.
    var centralAIProblems: [LuskoConfigProblem] {
        switch aiEntry {
        case nil:
            if case .invalid? = filerEntry {
                return [LuskoConfigProblem(scope: LuskoConfigDocument.centralAIKey, severity: .warning,
                    detail: "Your AI models will move to Lusko settings once the filer section can be read.")]
            }
            return []
        case .invalid(_, let reason)?:
            return [LuskoConfigProblem(
                scope: LuskoConfigDocument.centralAIKey, severity: .error,
                detail: "The ai section cannot be read, so no AI tool will run: \(reason). "
                    + "Fix it in config.json; it is kept as written until you do.")]
        case .config(let config)?:
            return config.problems(scope: LuskoConfigDocument.centralAIKey)
        }
    }

    // MARK: - Identity assignment

    /// Fills in any missing `dataStoreIdentifier` and reports whether anything
    /// changed, so the caller knows it must persist the result.
    ///
    /// This is mutating and explicit rather than lazy-on-read for one reason:
    /// a lazily generated identifier is a DIFFERENT identifier every launch,
    /// and the user is silently signed out of that environment each time. The
    /// value only means anything once it is on disk.
    ///
    /// `make` is injectable so a test can assert which identifiers were written
    /// rather than asserting that a random value is non-nil.
    mutating func assignMissingDataStoreIdentifiers(
        make: () -> UUID = UUID.init
    ) -> Bool {
        var changed = false
        for appIndex in webApps.indices {
            for environmentIndex in webApps[appIndex].environments.indices
            where webApps[appIndex].environments[environmentIndex].dataStoreIdentifier == nil {
                webApps[appIndex].environments[environmentIndex].dataStoreIdentifier = make()
                changed = true
            }
        }
        return changed
    }

    // MARK: - Convenience

    subscript(webApp id: String) -> LuskoWebAppRecord? {
        get { webApps.first(where: { $0.id == id }) }
        set {
            guard let index = webApps.firstIndex(where: { $0.id == id }) else {
                if let newValue { webApps.append(newValue) }
                return
            }
            if let newValue { webApps[index] = newValue } else { webApps.remove(at: index) }
        }
    }
}
