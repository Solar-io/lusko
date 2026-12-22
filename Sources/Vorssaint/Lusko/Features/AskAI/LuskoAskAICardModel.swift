// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The state of Ask AI's card: which phase it is in, the answer it holds while open, and the choices it offers. PURE, TEST-LINKED. The card
// view and its window are in `Surface/LuskoAskAICard.swift`. Closing the card (`reset`) drops the answer.

import Combine
import Foundation

@MainActor
final class LuskoAskAICardModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case choosing
        case working(LuskoAskAIAction)
        case answer(String, LuskoAskAIAction, replaceOffered: Bool)
        case message(String, openModels: Bool)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var language = "en"
    @Published private(set) var notice: String?

    var onChoose: ((LuskoAskAIAction) -> Void)?
    var onReplace: (() -> Void)?
    var onCopy: (() -> Void)?
    var onClose: (() -> Void)?
    var onOpenModels: (() -> Void)?
    var onLanguage: ((String) -> Void)?

    var isChoosing: Bool { phase == .choosing }
    var answerText: String? { if case .answer(let text, _, _) = phase { return text } else { return nil } }
    var answerAction: LuskoAskAIAction? { if case .answer(_, let action, _) = phase { return action } else { return nil } }
    var replaceOffered: Bool { if case .answer(_, _, let offered) = phase { return offered } else { return false } }

    func showChoices(language code: String) {
        language = code
        notice = nil
        phase = .choosing
    }

    func showWorking(_ action: LuskoAskAIAction) {
        notice = nil
        phase = .working(action)
    }

    func showAnswer(_ text: String, action: LuskoAskAIAction, replaceOffered: Bool) {
        notice = nil
        phase = .answer(text, action, replaceOffered: replaceOffered)
    }

    func showMessage(_ text: String, openModels: Bool) {
        notice = nil
        phase = .message(text, openModels: openModels)
    }

    func note(_ text: String) { notice = text }

    func setLanguage(_ code: String) {
        language = code
        onLanguage?(code)
    }

    /// Drops everything the card held: the answer, the messages and the language it was working in.
    func reset() {
        phase = .idle
        notice = nil
    }
}
