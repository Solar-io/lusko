// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Templates on folders (docs/lusko/WPN-FILER-REBUILD.md §0.6). PURE and TEST-LINKED: Foundation and Combine.
//
// A template is a saved bundle a folder runs with. This file says which template a folder has, what may be a place, what a folder run is set up with, and how a template
// is edited. `FilerTemplate` itself is the data. A place is never seeded: a run with no place stops and asks for one.

import Combine
import Foundation

enum FilerTemplatePolicy {
    /// The template a folder runs: its own, or the first there is.
    static func template(for folder: FilerFolder, in config: FilerConfig) -> FilerTemplate? {
        config.templates.first { $0.id == folder.templateID } ?? config.templates.first
    }

    static func folders(using id: String, in config: FilerConfig) -> [FilerFolder] {
        config.folders.filter { template(for: $0, in: config)?.id == id }
    }

    /// Why a folder may not be a place, or nil. It must be there, and pass what a watched folder passes: no link, nothing the safety rules refuse.
    static func placeRefusal(path: String, home: String = NSHomeDirectory(), appSupport: String? = nil, isLink: (String) -> Bool = FilerFolderPolicy.isLink) -> String? {
        if let why = FilerFolderPolicy.refusal(path: path, home: home, appSupport: appSupport, isLink: isLink) { return why }
        return FilerDiscovery.isDirectory(LuskoRulePaths.expand(path, home: home)) ? nil : LuskoToolWords.text("it is not a folder this Mac can see")
    }

    /// Why this template cannot run this folder automatically, or nil. A place inside the folder would feed what Filer files back in as new arrivals (§0.6).
    static func autoRefusal(folder: FilerFolder, template: FilerTemplate, home: String = NSHomeDirectory()) -> String? {
        let root = FilerDiscovery.realPath(LuskoRulePaths.expand(folder.path, home: home))
        for place in template.places where FilerRelativePath.contains(place: root, path: FilerDiscovery.realPath(LuskoRulePaths.expand(place.path, home: home))) {
            let name = FilerFolderPolicy.displayName(for: place.path), source = FilerFolderPolicy.displayName(for: folder.path)
            return String(format: LuskoToolWords.text("%@ sits inside %@, so what Filer files there would arrive in %@ again"), "\(name)", "\(source)", "\(source)")
        }
        return nil
    }
}

/// Why a folder cannot run now, in plain words.
struct FilerFolderRunProblem: Error, Equatable, Sendable {
    var words: String
}

enum FilerFolderRun {
    static let purpose = "folder"

    /// What a Run Now of `folder` uses: everything from its template, with the prompt version the template names (a pin holds it, no pin follows the latest).
    /// `version` is a prompt version that overrides the template's: an Auto folder runs the version its switch was turned on with, whatever the template follows now.
    static func setup(folder: FilerFolder, config: FilerConfig, prompts: FilerPromptStore, home: String = NSHomeDirectory(), appSupport: String? = nil, version pinned: Int? = nil) -> Result<FilerWorkbenchSetup, FilerFolderRunProblem> {
        guard let template = FilerTemplatePolicy.template(for: folder, in: config) else { return .failure(FilerFolderRunProblem(words: LuskoToolWords.text("There is no template yet. Save one in Workbench or on Templates."))) }
        guard !template.places.isEmpty else { return .failure(FilerFolderRunProblem(words: String(format: LuskoToolWords.text("%@ has no place to put files. Add one on Templates."), LuskoToolWords.shownName(template.name)))) }
        for place in template.places {
            if let why = FilerTemplatePolicy.placeRefusal(path: place.path, home: home, appSupport: appSupport) {
                return .failure(FilerFolderRunProblem(words: String(format: LuskoToolWords.text("Filer will not use %@: %@."), "\(FilerFolderPolicy.displayName(for: place.path))", "\(why)")))
            }
        }
        let version: FilerPromptVersion?
        if let pinned = pinned ?? template.prompt.version { version = try? prompts.version(id: template.prompt.id, pinned) } else { version = (try? prompts.latest(id: template.prompt.id)) ?? nil }
        guard let version else { return .failure(FilerFolderRunProblem(words: String(format: LuskoToolWords.text("%@ names a prompt version that is not there. Choose another on Templates."), LuskoToolWords.shownName(template.name)))) }
        var setup = FilerWorkbenchSetup()
        setup.folder = folder.path
        setup.folderID = folder.id
        setup = setup.loading(template, organizing: version.organizing, reading: version.reading, version: version.n)
        if setup.providerID.isEmpty { setup.providerID = config.ai.textProvider ?? config.ai.providers.first?.id ?? "" }
        return .success(setup.fillingModels(from: config.ai))
    }

    /// How an arrival is set up. A watched folder runs its own template (and the version its Auto switch was turned on with); a drop belongs to no folder, so it takes the first template there is.
    static func arrivalSetup(folder: FilerFolder?, config: FilerConfig, prompts: FilerPromptStore, home: String = NSHomeDirectory(), appSupport: String? = nil) -> Result<FilerWorkbenchSetup, FilerFolderRunProblem> {
        let stand = folder ?? FilerFolder(id: "", path: "")
        return setup(folder: stand, config: config, prompts: prompts, home: home, appSupport: appSupport, version: folder?.mode == .auto ? folder?.autoVersion : nil)
    }
}

enum FilerTemplateEditing {
    enum Rejection: Error, Equatable {
        case noName, unknown, lastOne
        /// The folders that use it, by name.
        case inUse([String])
        case badPlace(String)

        var words: String {
            switch self {
            case .noName: return LuskoToolWords.text("A template needs a name.")
            case .unknown: return LuskoToolWords.text("That template is not there any more.")
            case .lastOne: return LuskoToolWords.text("Filer needs one template to run with. Add another before removing this one.")
            case .inUse(let folders): return String(format: folders.count == 1 ? LuskoToolWords.text("%@ uses this template. Choose another for it first.") : LuskoToolWords.text("%@ use this template. Choose another for them first."), "\(folders.formatted(.list(type: .and)))")
            case .badPlace(let why): return String(format: LuskoToolWords.text("Filer can't use that folder: %@."), "\(why)")
            }
        }
    }

    /// A copy, named so, unique among the others.
    static func duplicating(id: String, in config: FilerConfig) -> Result<(config: FilerConfig, id: String), Rejection> {
        guard let original = config.templates.first(where: { $0.id == id }) else { return .failure(.unknown) }
        var copy = original
        var name = String(format: LuskoToolWords.text("%@ copy"), original.name)
        var n = 2
        while config.templates.contains(where: { $0.name == name }) { name = String(format: LuskoToolWords.text("%@ copy %@"), "\(original.name)", "\(n)"); n += 1 }
        copy.name = name
        copy.id = FilerTemplate.newID(name: name, existing: config.templates)
        var next = config
        next.templates.append(copy)
        return .success((next, copy.id))
    }

    /// Refused while a folder uses it, naming the folders, and for the last one there is.
    static func deleting(id: String, in config: FilerConfig) -> Result<FilerConfig, Rejection> {
        guard config.templates.contains(where: { $0.id == id }) else { return .failure(.unknown) }
        let users = FilerTemplatePolicy.folders(using: id, in: config).map { FilerFolderPolicy.displayName(for: $0.path) }
        guard users.isEmpty else { return .failure(.inUse(users)) }
        guard config.templates.count > 1 else { return .failure(.lastOne) }
        var next = config
        next.templates.removeAll { $0.id == id }
        return .success(next)
    }

    /// A key the template has not used: `o1`, `o2`.
    static func newPlaceID(in template: FilerTemplate) -> String {
        var n = 1
        while template.places.contains(where: { $0.id == "o\(n)" }) { n += 1 }
        return "o\(n)"
    }

    static func addingPlace(_ path: String, to id: String, in config: FilerConfig, home: String = NSHomeDirectory(), appSupport: String? = nil,
                            isLink: (String) -> Bool = FilerFolderPolicy.isLink) -> Result<FilerConfig, Rejection> {
        guard let index = config.templates.firstIndex(where: { $0.id == id }) else { return .failure(.unknown) }
        if let why = FilerTemplatePolicy.placeRefusal(path: path, home: home, appSupport: appSupport, isLink: isLink) { return .failure(.badPlace(why)) }
        if config.templates[index].places.contains(where: { $0.path == path }) { return .success(config) }
        var next = config
        next.templates[index].places.append(FilerTemplate.Place(id: newPlaceID(in: next.templates[index]), path: path))
        return .success(next)
    }
}

/// The model the Templates page binds to, shaped like `FilerRulesModel`: one edit at a time, each accepted result handed to `save`, a refusal left in `notice`.
final class FilerTemplatesModel: ObservableObject {
    @Published private(set) var config: FilerConfig
    @Published var selectedID: String?
    @Published private(set) var notice: String?
    private let save: (FilerConfig) -> Void
    private let home: String
    private let appSupport: String?

    init(config: FilerConfig, home: String = NSHomeDirectory(), appSupport: String? = nil, save: @escaping (FilerConfig) -> Void) {
        self.config = config
        self.home = home
        self.appSupport = appSupport
        self.save = save
        selectedID = config.templates.first?.id
    }

    var templates: [FilerTemplate] { config.templates }
    var selected: FilerTemplate? { config.templates.first { $0.id == selectedID } ?? config.templates.first }

    /// The configuration changed somewhere else: show it.
    func refresh(config next: FilerConfig) {
        config = next
        if !next.templates.contains(where: { $0.id == selectedID }) { selectedID = next.templates.first?.id }
    }

    func select(_ id: String) {
        selectedID = id
        notice = nil
    }

    func clearNotice() { notice = nil }

    func folderNames(using id: String) -> [String] { FilerTemplatePolicy.folders(using: id, in: config).map { FilerFolderPolicy.displayName(for: $0.path) } }

    /// What a place means for the folders this template runs: the reason a folder could not go automatic, one line each.
    func autoNotes(for template: FilerTemplate) -> [String] {
        FilerTemplatePolicy.folders(using: template.id, in: config).compactMap { folder in
            FilerTemplatePolicy.autoRefusal(folder: folder, template: template, home: home).map { String(format: LuskoToolWords.text("%@, so %@ can't go automatic."), "\($0)", "\(FilerFolderPolicy.displayName(for: folder.path))") }
        }
    }

    private func apply(_ next: FilerConfig) {
        notice = nil
        guard next != config else { return }
        config = next
        save(next)
    }

    /// Changes the selected template.
    func update(_ change: (inout FilerTemplate) -> Void) {
        guard let id = selected?.id, let index = config.templates.firstIndex(where: { $0.id == id }) else { return }
        var next = config
        change(&next.templates[index])
        apply(next)
    }

    func setName(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { notice = Rejection.noName.words; return }
        update { $0.name = trimmed }
    }

    private typealias Rejection = FilerTemplateEditing.Rejection

    func duplicateSelected() {
        guard let id = selected?.id else { return }
        switch FilerTemplateEditing.duplicating(id: id, in: config) {
        case .success(let made):
            apply(made.config)
            selectedID = made.id
        case .failure(let why): notice = why.words
        }
    }

    func deleteSelected() {
        guard let id = selected?.id else { return }
        switch FilerTemplateEditing.deleting(id: id, in: config) {
        case .success(let next):
            apply(next)
            selectedID = next.templates.first?.id
        case .failure(let why): notice = why.words
        }
    }

    func addPlace(_ path: String) {
        guard let id = selected?.id else { return }
        switch FilerTemplateEditing.addingPlace(path, to: id, in: config, home: home, appSupport: appSupport) {
        case .success(let next): apply(next)
        case .failure(let why): notice = why.words
        }
    }

    func removePlace(_ id: String) { update { $0.places.removeAll { $0.id == id } } }

    func setKind(_ kind: String, on: Bool) {
        update { template in
            let chosen = Set(template.actions).union(on ? [kind] : []).subtracting(on ? [] : [kind])
            template.actions = FilerActionRegistry.standard.enabled(chosen).map { $0.id }
        }
    }
}
