// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The model the Rules page binds to. TEST-LINKED: Foundation and Combine only.
//
// It holds the configuration, applies one edit at a time through `FilerRuleEditing`, and hands each accepted result to `save`. A rejected edit
// changes nothing and leaves its reason, in plain words, in `notice`. Saving is the ONLY effect an edit has: the engine then re-checks open
// Inbox proposals against the new rules, and nothing moves.

import Combine
import Foundation

final class FilerRulesModel: ObservableObject {
    @Published private(set) var state: FilerRulesState
    /// The reason the last edit was refused, or nil.
    @Published private(set) var notice: String?
    private(set) var config: FilerConfig
    private let save: (FilerConfig) -> Void
    private let now: () -> Date

    init(config: FilerConfig, now: @escaping () -> Date = { Date() }, save: @escaping (FilerConfig) -> Void) {
        self.config = config
        self.save = save
        self.now = now
        state = FilerRulesState(config: config, now: now())
    }

    /// The configuration changed somewhere else (another page, the file on disk): show it.
    func refresh(config next: FilerConfig) {
        config = next
        state = FilerRulesState(config: next, now: now())
    }

    @discardableResult
    private func apply(_ result: Result<FilerConfig, FilerRuleEditing.Rejection>) -> Bool {
        switch result {
        case .success(let next):
            notice = nil
            guard next != config else { return true }
            config = next
            state = FilerRulesState(config: next, now: now())
            save(next)
            return true
        case .failure(let why):
            notice = why.words
            return false
        }
    }

    /// Adds a rule (Return in the add field). Returns its id, or nil with `notice` set.
    @discardableResult
    func addRule(kind: FilerRuleKind, text: String, folder: String? = nil, example: String? = nil) -> String? {
        switch FilerRuleEditing.adding(kind: kind, text: text, folder: folder, example: example, to: config) {
        case .success(let added):
            apply(.success(added.config))
            return added.rule.id
        case .failure(let why):
            notice = why.words
            return nil
        }
    }

    /// A sentence typed into the list. Returns its id, or nil with `notice` set.
    @discardableResult
    func addSentence(_ text: String) -> String? {
        switch FilerRuleEditing.addingSentence(text, to: config) {
        case .success(let added):
            apply(.success(added.config))
            return added.rule.id
        case .failure(let why):
            notice = why.words
            return nil
        }
    }

    /// The Rule Sheet's Save: a rule's sentence and actions, or a new rule when `id` is nil. Returns its id, or nil with `notice` set.
    @discardableResult
    func saveRule(id: String?, text: String, actions: [FilerRuleAction]) -> String? {
        switch FilerRuleEditing.saving(id: id, text: text, actions: actions, in: config) {
        case .success(let saved):
            apply(.success(saved.config))
            return saved.rule.id
        case .failure(let why):
            notice = why.words
            return nil
        }
    }

    func clearNotice() { notice = nil }

    @discardableResult func editRule(id: String, text: String? = nil, folder: String?? = nil, example: String?? = nil) -> Bool {
        apply(FilerRuleEditing.editing(id: id, text: text, folder: folder, example: example, in: config))
    }
    @discardableResult func setRule(id: String, on: Bool) -> Bool { apply(FilerRuleEditing.setOn(id: id, on: on, in: config)) }
    @discardableResult func removeRule(id: String) -> Bool { apply(FilerRuleEditing.removing(id: id, from: config)) }
    @discardableResult func setInstructions(_ text: String?) -> Bool { apply(FilerRuleEditing.setInstructions(text, in: config)) }
    @discardableResult func setUnsure(_ value: FilerWhenNothingFits.Unsure) -> Bool { apply(.success(FilerRuleEditing.setUnsure(value, in: config))) }
    @discardableResult func setNoRule(_ value: FilerWhenNothingFits.NoRule) -> Bool { apply(FilerRuleEditing.setNoRule(value, in: config)) }
    /// The Trash sheet's button. Refused without the agreement and without a listed wait.
    @discardableResult func setUpTrash(afterDays days: Int, agreed: Bool) -> Bool { apply(FilerRuleEditing.settingUpTrash(afterDays: days, agreed: agreed, in: config)) }
    @discardableResult func turnOffTrash() -> Bool { apply(.success(FilerRuleEditing.turningOffTrash(in: config))) }
    @discardableResult func setArchiveFolder(_ folder: String) -> Bool { apply(FilerRuleEditing.setArchive(folder: folder, in: config)) }
    @discardableResult func addPlace(_ folder: String) -> Bool { apply(FilerRuleEditing.addingPlace(folder, to: config)) }
    @discardableResult func removePlace(_ folder: String) -> Bool { apply(.success(FilerRuleEditing.removingPlace(folder, from: config))) }
}
