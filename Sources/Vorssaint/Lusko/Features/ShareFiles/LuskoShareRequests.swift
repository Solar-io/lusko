// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The way in for requests that come from outside Lusko (`LuskoShareQuestion` says why they are not trusted). It holds
// the one open question and starts a share only from its answer. TEST-LINKED.

import Foundation

/// One request at a time, and no upload before its answer.
@MainActor
final class LuskoShareRequests {
    struct Environment {
        var isInstalled: () -> Bool
        /// Offers to turn the tool on. Its answer only turns the tool on; the question about the files still follows.
        var offerToTurnOn: (_ done: @escaping (Bool) -> Void) -> Void
        /// Where the copies would go, or nil while something is still missing (`showSetup` says what).
        var account: () -> LuskoShareAccount?
        var showSetup: () -> Void
        /// Called again when the same question changes. nil takes it away.
        var show: (LuskoShareQuestion?) -> Void
        var refuse: (LuskoShareError) -> Void
        /// The engine checks every item's `identity` once more, right before it reads.
        var share: (_ items: [LuskoShareQuestion.Item], _ accountID: String) -> Void
    }

    private let environment: Environment
    private(set) var question: LuskoShareQuestion?
    private var isOffering = false
    private var count = 0

    init(_ environment: Environment) { self.environment = environment }

    func receive(_ urls: [URL]) {
        guard !isOffering else { return }
        if var open = question {
            guard !open.turnedAnotherAway else { return }
            open.turnedAnotherAway = true
            question = open
            environment.show(open)
            return
        }
        guard !urls.isEmpty else { return environment.refuse(.nothingToShare) }
        guard urls.count <= LuskoShareSource.maxFiles else { return environment.refuse(.tooManyFiles) }
        guard environment.isInstalled() else {
            isOffering = true
            environment.offerToTurnOn { [weak self] turnedOn in
                self?.isOffering = false
                if turnedOn { self?.receive(urls) }
            }
            return
        }
        guard let account = environment.account() else { return environment.showSetup() }
        var items: [LuskoShareQuestion.Item] = []
        for url in urls {
            guard let item = LuskoShareQuestion.Item(url) else {
                return environment.refuse(.unreadable(LuskoShareQuestion.readable(url.lastPathComponent)))
            }
            items.append(item)
        }
        count += 1
        let asked = LuskoShareQuestion(id: count, items: items, account: account)
        question = asked
        environment.show(asked)
    }

    /// `id` is the question that was on screen, so a late click cannot answer the next one.
    func answer(_ id: Int, share: Bool) {
        guard let asked = question, asked.id == id else { return }
        question = nil
        environment.show(nil)
        guard share else { return }
        // Yes was said to what was shown. If a path leads somewhere else by now, or the account changed, it does not count.
        guard asked.items.allSatisfy({ LuskoShareQuestion.Item($0.url) == $0 }), environment.account() == asked.account else {
            return environment.refuse(.changedWhileAsking)
        }
        environment.share(asked.items, asked.account.id)
    }
}
