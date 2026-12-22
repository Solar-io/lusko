// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike RW1 (the Strike design notes sections 6.2 and 7). A rewrite PROFILE is the person's chosen
// language style: a short instruction, how far the model may go, optional example sentences. PURE and TEST-LINKED.
//
//   * One JSON file per profile in a 0700 folder, files 0600, written atomically. A corrupt file is skipped, never fatal.
//   * Seven built-ins (Improve, Spelling only, Spelling and Grammar, Professional, Friendly, Concise, Plain) are ordinary profiles: editable, deletable, and
//     restorable to their default text.
//   * One Custom profile, the person's own. It has a fixed id, so there can only be one, and no setting that picks a profile
//     touches its file: choosing another profile and coming back finds it unchanged.
//   * Export drops the writing samples (exemplars) unless asked. Import validates, never trusts, and comes in DISABLED so the
//     person reads the instruction before it can run (imported text is untrusted).
//   * The per-app mapping is data only here (LuskoWriterProfileBindings); the Apps table wiring comes later.
//
// Nothing in this file logs or prints text.

import Foundation

/// What the gate (LuskoWriterRewriteGate) measures a sentence against. A custom profile inherits one from the profile it was
/// made from, so "Professional (me)" is judged like Professional.
enum LuskoWriterProfileBasis: String, Codable, CaseIterable {
    case improve, professional, friendly, concise, plain
    case spelling
    case spellingGrammar = "spelling-grammar"
}

enum LuskoWriterProfileStrength: String, Codable, CaseIterable {
    case light, standard, strong
}

enum LuskoWriterProfileModel: String, Codable, CaseIterable {
    case auto, fast, best
}

enum LuskoWriterProfileContractions: String, Codable, CaseIterable {
    case keep, expand, any
}

struct LuskoWriterExemplar: Codable, Equatable {
    var id: String
    /// Already masked: digits, URLs, emails and names are `⟦n⟧` placeholders, so a sample carries phrasing, not facts.
    var text: String
    var addedAt: Date

    init(id: String = UUID().uuidString.lowercased(), text: String, addedAt: Date = Date()) {
        self.id = id; self.text = text; self.addedAt = addedAt
    }
}

struct LuskoWriterProfile: Codable, Equatable {
    static let schema = "strike.profile/1"
    static let maxExemplars = 5
    static let maxInstruction = 400
    static let maxName = 60
    static let maxExemplarWords = 120

    var schema: String = LuskoWriterProfile.schema
    var id: String
    var name: String
    /// What the page shows: the shipped names and the starter "Custom" in the language of the app, any name the person gave as typed.
    var shownName: String { builtIn != nil || (id == Self.customID && name == "Custom") ? LuskoToolWords.text(name) : name }
    var instruction: String
    var strength: LuskoWriterProfileStrength
    var model: LuskoWriterProfileModel
    var exemplars: [LuskoWriterExemplar]
    var enabled: Bool
    /// L3 lands on its own for this profile. Defaults off: it is switched on only for a profile whose evaluation passed.
    var autoApply: Bool
    var allowExclamation: Bool
    var contractions: LuskoWriterProfileContractions
    var basis: LuskoWriterProfileBasis
    /// Set on the five shipped profiles (their raw value); nil on anything the person made.
    var builtIn: String?
    var createdAt: Date
    var updatedAt: Date

    init(id: String = UUID().uuidString.lowercased(), name: String, instruction: String,
         strength: LuskoWriterProfileStrength = .standard, model: LuskoWriterProfileModel = .auto,
         exemplars: [LuskoWriterExemplar] = [], enabled: Bool = true, autoApply: Bool = false,
         allowExclamation: Bool = false, contractions: LuskoWriterProfileContractions = .any,
         basis: LuskoWriterProfileBasis = .improve, builtIn: String? = nil,
         createdAt: Date = Date(), updatedAt: Date = Date()) {
        self.id = id; self.name = name; self.instruction = instruction; self.strength = strength; self.model = model
        self.exemplars = exemplars; self.enabled = enabled; self.autoApply = autoApply
        self.allowExclamation = allowExclamation; self.contractions = contractions; self.basis = basis
        self.builtIn = builtIn; self.createdAt = createdAt; self.updatedAt = updatedAt
    }

    // MARK: built-ins

    static let improveID = "builtin-improve"
    static let defaultProfileID = improveID
    static let customID = "custom"

    /// Custom before the person has written anything: Improve's wording, so it works the moment it is chosen.
    static func starterCustomProfile(now: Date = Date()) -> LuskoWriterProfile {
        let improve = builtInProfiles(now: now)[0]
        return LuskoWriterProfile(id: customID, name: "Custom", instruction: improve.instruction, strength: improve.strength,
                                  contractions: improve.contractions, basis: improve.basis, createdAt: now, updatedAt: now)
    }

    /// Fixed ids, so a bound app keeps its profile across a Restore default or a reinstall.
    static func builtInProfiles(now: Date = Date()) -> [LuskoWriterProfile] {
        func make(_ key: LuskoWriterProfileBasis, _ name: String, _ instruction: String, strength: LuskoWriterProfileStrength,
                  exclaim: Bool = false, contractions: LuskoWriterProfileContractions) -> LuskoWriterProfile {
            LuskoWriterProfile(id: "builtin-" + key.rawValue, name: name, instruction: instruction, strength: strength,
                               allowExclamation: exclaim, contractions: contractions, basis: key, builtIn: key.rawValue,
                               createdAt: now, updatedAt: now)
        }
        return [
            make(.improve, "Improve", "Make the sentence clearer and more direct. Fix grammar and awkward wording. Keep the same tone, the same voice and the same level of formality.",
                 strength: .light, contractions: .any),
            make(.spelling, "Spelling only", "Fix every misspelled word (like recieve or seperate). Every real word stays exactly as typed, even when it is the wrong word or the wrong form, like 'there' for 'they're' or 'he go'. Do not touch grammar, punctuation or capital letters.",
                 strength: .light, contractions: .any),
            make(.spellingGrammar, "Spelling and Grammar", "Fix every misspelled word and every grammar mistake, such as verb forms ('he go' becomes 'he goes') and agreement. Do not rephrase, reorder or swap words for synonyms. Punctuation and capital letters stay as typed.",
                 strength: .light, contractions: .any),
            make(.professional, "Professional", "Professional and direct. Polite, plain business wording; no slang, no filler, no corporate buzzwords. Keep it short.",
                 strength: .standard, contractions: .keep),
            make(.friendly, "Friendly", "Warm, relaxed and approachable, like a helpful colleague. Contractions are fine. Keep it natural, not gushing.",
                 strength: .standard, exclaim: true, contractions: .any),
            make(.concise, "Concise", "Say the same thing in as few words as possible. Cut filler, hedging and repetition. Keep every fact and request.",
                 strength: .strong, contractions: .any),
            make(.plain, "Plain", "Plain everyday English. Short sentences and common words. Replace jargon and long words with simple ones.",
                 strength: .standard, contractions: .any),
        ]
    }

    // MARK: validation

    enum Problem: Equatable {
        case wrongSchema(String)
        case emptyName, nameTooLong
        case emptyInstruction, instructionTooLong
        case tooManyExemplars
        case exemplarTooLong
        case emptyExemplar
        case exemplarNotMasked
        case markup           // angle brackets in the instruction or an exemplar could close the prompt's own tags
        case notSaved         // valid, but the file could not be written
    }

    /// Problems that make a profile unusable. Empty = valid. `requireMaskedExemplars` is on for anything that came from outside.
    func problems(requireMaskedExemplars: Bool) -> [Problem] {
        var out = [Problem]()
        if schema != LuskoWriterProfile.schema { out.append(.wrongSchema(schema)) }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedName.isEmpty { out.append(.emptyName) } else if trimmedName.count > Self.maxName { out.append(.nameTooLong) }
        let trimmedInstruction = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedInstruction.isEmpty { out.append(.emptyInstruction) } else if trimmedInstruction.count > Self.maxInstruction { out.append(.instructionTooLong) }
        if instruction.contains("<") || instruction.contains(">") || name.contains("<") || name.contains(">") { out.append(.markup) }
        if exemplars.count > Self.maxExemplars { out.append(.tooManyExemplars) }
        for exemplar in exemplars {
            let text = exemplar.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { out.append(.emptyExemplar); continue }
            if LuskoWriterText.words(in: text).count > Self.maxExemplarWords { out.append(.exemplarTooLong) }
            if text.contains("<") || text.contains(">") { out.append(.markup) }
            if requireMaskedExemplars, !LuskoWriterMasking.isMasked(text) { out.append(.exemplarNotMasked) }
        }
        return out
    }
}

// MARK: - JSON

enum LuskoWriterProfileCoding {
    static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}

// MARK: - store

/// One JSON file per profile. Never throws to the caller: a file that cannot be read is skipped and counted.
final class LuskoWriterProfileStore {
    struct Loaded: Equatable {
        var profiles: [LuskoWriterProfile]
        /// Files that were present but unusable (bad JSON, wrong schema, invalid fields). They are left on disk untouched.
        var skipped: Int
    }

    private let directory: URL
    private let fileManager: FileManager
    private let lock = NSLock()
    private let seededMarker = ".seeded"
    private let spellingMarker = ".seeded-spelling"

    /// `directory` is `<writer dir>/profiles`.
    init(directory: URL, fileManager: FileManager = .default) {
        self.directory = directory
        self.fileManager = fileManager
    }

    var folder: URL { directory }

    private func file(for id: String) -> URL? {
        // ids come from files and from imports; only a plain token may become a file name
        guard !id.isEmpty, id.count <= 80, id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) else { return nil }
        return directory.appendingPathComponent(id + ".json")
    }

    private func ensureDirectory() -> Bool {
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            return true
        } catch { return false }
    }

    func load() -> Loaded {
        lock.lock(); defer { lock.unlock() }
        return loadLocked()
    }

    private func loadLocked() -> Loaded {
        guard let names = try? fileManager.contentsOfDirectory(atPath: directory.path) else { return Loaded(profiles: [], skipped: 0) }
        var profiles = [LuskoWriterProfile](), skipped = 0
        var seen = Set<String>()
        for name in names.sorted() where name.hasSuffix(".json") {
            let url = directory.appendingPathComponent(name)
            guard let data = fileManager.contents(atPath: url.path),
                  let profile = try? LuskoWriterProfileCoding.decoder().decode(LuskoWriterProfile.self, from: data),
                  profile.problems(requireMaskedExemplars: false).isEmpty,
                  file(for: profile.id)?.lastPathComponent == name,
                  seen.insert(profile.id).inserted else { skipped += 1; continue }
            profiles.append(profile)
        }
        profiles.sort { ($0.createdAt, $0.name) < ($1.createdAt, $1.name) }
        return Loaded(profiles: profiles, skipped: skipped)
    }

    func profile(id: String) -> LuskoWriterProfile? { load().profiles.first { $0.id == id } }

    /// Atomic write: a temporary file with its final 0600 mode, then a rename. Returns false when it could not be saved.
    @discardableResult
    func save(_ profile: LuskoWriterProfile) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return saveLocked(profile)
    }

    private func saveLocked(_ profile: LuskoWriterProfile) -> Bool {
        guard profile.problems(requireMaskedExemplars: false).isEmpty, let url = file(for: profile.id), ensureDirectory(),
              let data = try? LuskoWriterProfileCoding.encoder().encode(profile) else { return false }
        let temporary = directory.appendingPathComponent(".tmp-" + UUID().uuidString.lowercased())
        guard fileManager.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]) else { return false }
        do {
            if fileManager.fileExists(atPath: url.path) {
                _ = try fileManager.replaceItemAt(url, withItemAt: temporary)
            } else {
                try fileManager.moveItem(at: temporary, to: url)
            }
            try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch {
            try? fileManager.removeItem(at: temporary)
            return false
        }
    }

    @discardableResult
    func delete(id: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let url = file(for: id), fileManager.fileExists(atPath: url.path) else { return false }
        return (try? fileManager.removeItem(at: url)) != nil
    }

    /// First open: copies the built-ins into the folder, once. A built-in the person later deletes stays deleted.
    @discardableResult
    func seedIfNeeded(now: Date = Date()) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard ensureDirectory() else { return false }
        let marker = directory.appendingPathComponent(seededMarker)
        if fileManager.fileExists(atPath: marker.path) { return false }
        for profile in LuskoWriterProfile.builtInProfiles(now: now) where file(for: profile.id).map({ !fileManager.fileExists(atPath: $0.path) }) ?? false {
            _ = saveLocked(profile)
        }
        // a fresh install already holds the spelling profiles, so they are not offered a second time
        _ = fileManager.createFile(atPath: directory.appendingPathComponent(spellingMarker).path, contents: Data(), attributes: [.posixPermissions: 0o600])
        return fileManager.createFile(atPath: marker.path, contents: Data(), attributes: [.posixPermissions: 0o600])
    }

    /// Adds "Spelling only" and "Spelling and Grammar" to a folder seeded before they existed, once. The marker records that the offer was
    /// made, so a profile the person later deletes stays deleted, and an existing file (edited or not) is never replaced. Runs on every open.
    @discardableResult
    func ensureSpellingProfiles(now: Date = Date()) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard ensureDirectory() else { return false }
        let marker = directory.appendingPathComponent(spellingMarker)
        if fileManager.fileExists(atPath: marker.path) { return false }
        for profile in LuskoWriterProfile.builtInProfiles(now: now) where profile.basis == .spelling || profile.basis == .spellingGrammar {
            guard let url = file(for: profile.id) else { return false }
            if !fileManager.fileExists(atPath: url.path), !saveLocked(profile) { return false }
        }
        return fileManager.createFile(atPath: marker.path, contents: Data(), attributes: [.posixPermissions: 0o600])
    }

    /// Adds Custom when it is missing. Runs on every open because a folder seeded before Custom existed already has its marker.
    /// An existing file is never replaced, not even an unreadable one: it may hold the person's wording.
    @discardableResult
    func ensureCustom(now: Date = Date()) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard ensureDirectory(), let url = file(for: LuskoWriterProfile.customID), !fileManager.fileExists(atPath: url.path) else { return false }
        return saveLocked(LuskoWriterProfile.starterCustomProfile(now: now))
    }

    /// Stores the person's wording. Returns what is wrong, or nothing when it saved. A refused edit writes nothing, so the last good
    /// text stays in the file.
    @discardableResult
    func saveCustom(instruction: String, strength: LuskoWriterProfileStrength, now: Date = Date()) -> [LuskoWriterProfile.Problem] {
        lock.lock(); defer { lock.unlock() }
        var custom = loadLocked().profiles.first { $0.id == LuskoWriterProfile.customID } ?? LuskoWriterProfile.starterCustomProfile(now: now)
        custom.instruction = instruction
        custom.strength = strength
        custom.updatedAt = now
        let problems = custom.problems(requireMaskedExemplars: false)
        if !problems.isEmpty { return problems }
        return saveLocked(custom) ? [] : [.notSaved]
    }

    /// Puts a built-in back to its shipped text, keeping the person's samples.
    @discardableResult
    func restoreDefault(builtIn key: String, now: Date = Date()) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard var fresh = LuskoWriterProfile.builtInProfiles(now: now).first(where: { $0.builtIn == key }) else { return false }
        if let existing = loadLocked().profiles.first(where: { $0.id == fresh.id }) {
            fresh.exemplars = existing.exemplars
            fresh.createdAt = existing.createdAt
        }
        return saveLocked(fresh)
    }

    /// Copy with a new id and name; samples are copied too. A copy is never a built-in.
    func duplicate(id: String, name: String, now: Date = Date()) -> LuskoWriterProfile? {
        lock.lock(); defer { lock.unlock() }
        guard var copy = loadLocked().profiles.first(where: { $0.id == id }) else { return nil }
        copy.id = UUID().uuidString.lowercased()
        copy.name = name
        copy.builtIn = nil
        copy.createdAt = now
        copy.updatedAt = now
        return saveLocked(copy) ? copy : nil
    }
}

// MARK: - import / export

enum LuskoWriterProfileExchange {
    enum ImportFailure: Error, Equatable {
        case notJSON
        case unsupportedSchema(String)
        case invalid([LuskoWriterProfile.Problem])
        case tooLarge
    }

    struct Imported: Equatable {
        /// Disabled, with a fresh id and no built-in marker, and `autoApply` off. The caller shows `instruction` before enabling.
        var profile: LuskoWriterProfile
        /// Reasons to read the instruction twice (a link, or wording that tries to steer the model beyond a style).
        var warnings: [String]
        let requiresReview = true
    }

    static let maxBytes = 64 * 1024

    /// A plain JSON file. Ids, dates and the built-in marker are never exported; samples only when asked.
    static func export(_ profile: LuskoWriterProfile, includeExemplars: Bool = false) -> Data? {
        struct Wire: Codable {
            var schema: String, name: String, instruction: String
            var strength: LuskoWriterProfileStrength, model: LuskoWriterProfileModel
            var allowExclamation: Bool, contractions: LuskoWriterProfileContractions, basis: LuskoWriterProfileBasis
            var exemplars: [String]
        }
        let wire = Wire(schema: LuskoWriterProfile.schema, name: profile.name, instruction: profile.instruction, strength: profile.strength,
                        model: profile.model, allowExclamation: profile.allowExclamation, contractions: profile.contractions,
                        basis: profile.basis, exemplars: includeExemplars ? profile.exemplars.map { $0.text } : [])
        return try? LuskoWriterProfileCoding.encoder().encode(wire)
    }

    static func importProfile(_ data: Data, now: Date = Date()) -> Result<Imported, ImportFailure> {
        guard data.count <= maxBytes else { return .failure(.tooLarge) }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .failure(.notJSON) }
        let schema = object["schema"] as? String ?? ""
        // a v1 reader refuses v2 (and anything else it does not know) rather than guessing
        guard schema == LuskoWriterProfile.schema else { return .failure(.unsupportedSchema(schema)) }
        func raw<T: RawRepresentable>(_ key: String, _ fallback: T) -> T where T.RawValue == String {
            (object[key] as? String).flatMap { T(rawValue: $0) } ?? fallback
        }
        let samples = (object["exemplars"] as? [Any])?.compactMap { item -> String? in
            if let s = item as? String { return s }
            return (item as? [String: Any])?["text"] as? String
        } ?? []
        let profile = LuskoWriterProfile(
            name: (object["name"] as? String) ?? "", instruction: (object["instruction"] as? String) ?? "",
            strength: raw("strength", .standard), model: raw("model", .auto),
            exemplars: samples.map { LuskoWriterExemplar(text: $0, addedAt: now) }, enabled: false, autoApply: false,
            allowExclamation: (object["allowExclamation"] as? Bool) ?? false, contractions: raw("contractions", .any),
            basis: raw("basis", .improve), builtIn: nil, createdAt: now, updatedAt: now)
        let problems = profile.problems(requireMaskedExemplars: true)
        guard problems.isEmpty else { return .failure(.invalid(problems)) }
        var warnings = [String]()
        if !LuskoWriterText.protectedSpans(in: profile.instruction).filter({ $0.kind == .url || $0.kind == .email }).isEmpty {
            warnings.append("the instruction contains a link or an address")
        }
        if LuskoWriterRewriteGuards.looksInstructionShaped(profile.instruction) {
            warnings.append("the instruction contains wording that tries to override the model's rules")
        }
        return .success(Imported(profile: profile, warnings: warnings))
    }
}

// MARK: - per-app mapping (data only)

/// Which profile an app uses. Lives next to the profiles, never inside one, so an export cannot carry app bindings.
struct LuskoWriterProfileBindings: Codable, Equatable {
    var defaultProfileID: String = LuskoWriterProfile.defaultProfileID
    var perApp: [String: String] = [:]

    func profileID(forApp bundleID: String?) -> String {
        guard let bundleID, let id = perApp[bundleID] else { return defaultProfileID }
        return id
    }

    /// The bound profile when it exists and is enabled, else the default's, else Improve's id.
    func resolve(forApp bundleID: String?, in profiles: [LuskoWriterProfile]) -> LuskoWriterProfile? {
        func usable(_ id: String) -> LuskoWriterProfile? { profiles.first { $0.id == id && $0.enabled } }
        return usable(profileID(forApp: bundleID)) ?? usable(defaultProfileID) ?? usable(LuskoWriterProfile.defaultProfileID)
    }

    static func load(from url: URL, fileManager: FileManager = .default) -> LuskoWriterProfileBindings {
        guard let data = fileManager.contents(atPath: url.path),
              let value = try? JSONDecoder().decode(LuskoWriterProfileBindings.self, from: data) else { return LuskoWriterProfileBindings() }
        return value
    }

    @discardableResult
    func save(to url: URL, fileManager: FileManager = .default) -> Bool {
        guard let data = try? JSONEncoder().encode(self) else { return false }
        do {
            try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let temporary = url.deletingLastPathComponent().appendingPathComponent(".tmp-" + UUID().uuidString.lowercased())
            guard fileManager.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]) else { return false }
            if fileManager.fileExists(atPath: url.path) { _ = try fileManager.replaceItemAt(url, withItemAt: temporary) } else { try fileManager.moveItem(at: temporary, to: url) }
            try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch { return false }
    }
}
