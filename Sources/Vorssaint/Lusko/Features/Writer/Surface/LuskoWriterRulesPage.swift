// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// "Advanced: prompt and rules" (2026-10-27: tweak them live), the Strike window's Prompt and Rules page. A workbench: the page's first
// line says what Strike is using now, the levers (the model's prompt, the six checks on its answer, the apply-or-offer limit) scroll above,
// and "Try a sentence" stays pinned at the bottom so every lever can be tried without scrolling. A switched check re-applies to the answer
// already in hand at once; a prompt edit marks it stale until the next Try. All values, defaults and the trial's logic live in
// `LuskoWriterRules` and `LuskoWriterRulesTrial` (pure, tested); this file only draws them. Every change is live for the next sentence
// typed. Safety rules are not listed. The text area and the trial hold the writer's own text; nothing here logs it.

import SwiftUI

struct LuskoWriterRulesPage: View {
    @ObservedObject private var service = LuskoWriterService.shared
    @State private var promptDraft = LuskoWriterRules.editablePrompt
    /// Bumped by every change, so the page re-reads `LuskoWriterRules` (which reads the defaults) and the trial re-applies the checks.
    @State private var revision = 0

    @State private var trialText = ""
    @State private var answer: LuskoWriterRulesTrial.Answer?
    @State private var trialMessage: String?
    @State private var asking = false

    private var engine: LuskoWriterEngineProcess? { service.engineForManual }
    /// The answer on show was asked for with an earlier prompt.
    private var isStale: Bool { answer.map(LuskoWriterRulesTrial.isStale) ?? false }

    var body: some View {
        let _ = revision
        VStack(spacing: 0) {
            LuskoWriterPageColumn {
                statusBlock
                promptSection
                checksSection
                sizeSection
                LuskoWriterCaption(LuskoWriterStrings.rulesSafety).padding(.horizontal, 2)
            }
            Rectangle().fill(LuskoTheme.hairline).frame(height: 1)
            tryBar
        }
    }

    // MARK: what Strike is using

    @ViewBuilder private var statusBlock: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(LuskoWriterRules.summary)
                .font(.system(size: 13))
                .foregroundStyle(LuskoTheme.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if LuskoWriterRules.anyChanged {
                Button(LuskoWriterStrings.rulesResetAll) { LuskoWriterRules.resetAll(); reload() }.controlSize(.small)
            }
        }
        .padding(.horizontal, 2)
        .padding(.top, 6)
        if engine == nil {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(LuskoWriterInk.warning).accessibilityHidden(true)
                Text(LuskoWriterStrings.rulesEngineOff).font(.strikeCaption).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(LuskoWriterStrings.rulesOpenModel) { LuskoWriterNavigation.shared.page = .model }.controlSize(.small)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(LuskoWriterInk.warning.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(LuskoWriterInk.warning.opacity(0.28), lineWidth: 0.5))
        }
    }

    // MARK: prompt

    private var promptSection: some View {
        let edited = LuskoWriterRules.promptDiffersFromDefault
        return LuskoWriterSection(title: LuskoWriterStrings.rulesPrompt) {
            if edited { LuskoWriterTag(title: LuskoWriterStrings.rulesEdited, color: LuskoTheme.accentInk) }
            Spacer(minLength: 0)
            if edited {
                Button(LuskoWriterStrings.rulesPromptReset) { LuskoWriterRules.resetPrompt(); reload() }.controlSize(.small)
            }
        } content: {
            TextEditor(text: Binding(get: { promptDraft }, set: { promptDraft = $0; LuskoWriterRules.setPromptOverride($0); revision += 1 }))
                .font(.system(size: 13))
                .lineSpacing(3)
                .autocorrectionDisabled()
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 9).padding(.vertical, 8)
                .frame(height: 160)
                .background(LuskoTheme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(LuskoTheme.line, lineWidth: 0.5))
                .luskoFocusRing(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityLabel(LuskoWriterStrings.rulesPrompt)
            LuskoWriterCaption(LuskoWriterStrings.rulesPromptDetail).padding(.horizontal, 2)
            if edited {
                LuskoWriterCaption(LuskoWriterStrings.rulesFraming(LuskoWriterRules.framingSentence)).padding(.horizontal, 2)
            }
        }
    }

    // MARK: checks

    private var checksSection: some View {
        LuskoWriterSection(title: LuskoWriterStrings.rulesHeader) {
            Spacer(minLength: 0)
            if LuskoWriterRules.rulesOn.count < LuskoWriterRules.Rule.allCases.count {
                Button(LuskoWriterStrings.rulesChecksReset) {
                    for rule in LuskoWriterRules.Rule.allCases { LuskoWriterRules.setOn(rule, true) }
                    revision += 1
                }
                .controlSize(.small)
            }
        } content: {
            LuskoWriterGroup {
                ForEach(Array(LuskoWriterRules.Rule.allCases.enumerated()), id: \.element) { index, rule in
                    if index > 0 { LuskoWriterRowDivider() }
                    LuskoWriterRow(title: rule.title, detail: rule.detail) {
                        LuskoWriterSwitch(title: rule.title, isOn: Binding(get: { LuskoWriterRules.isOn(rule) },
                                                                           set: { LuskoWriterRules.setOn(rule, $0); revision += 1 }))
                    }
                }
            }
        }
    }

    // MARK: apply or offer

    private var sizeSection: some View {
        LuskoWriterSection(title: LuskoWriterStrings.rulesSizeHeader) {
            LuskoWriterGroup {
                LuskoWriterRow(title: LuskoWriterStrings.rulesThresholdLabel,
                               detail: LuskoWriterStrings.rulesThresholdDetail(minimumWords: LuskoWriterL2.minimumAutoWords)) {
                    HStack(spacing: 6) {
                        TextField(LuskoWriterStrings.rulesThresholdLabel,
                                  value: Binding(get: { LuskoWriterRules.autoSharePercent }, set: { setPercent($0) }), format: .number)
                            .labelsHidden()
                            .textFieldStyle(.plain)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .frame(width: 34)
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(LuskoTheme.well, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(LuskoTheme.hairline, lineWidth: 1))
                            .luskoFocusRing(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        Text(verbatim: "%").foregroundStyle(LuskoTheme.muted)
                        Stepper(LuskoWriterStrings.rulesThresholdLabel,
                                value: Binding(get: { LuskoWriterRules.autoSharePercent }, set: { setPercent($0) }),
                                in: LuskoWriterRules.autoSharePercentRange, step: 5)
                            .labelsHidden()
                    }
                }
            }
        }
    }

    // MARK: try a sentence

    private var tryBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(LuskoWriterStrings.rulesTryHeader).fontWeight(.semibold)
                LuskoWriterCaption(LuskoWriterStrings.rulesTryDetail).lineLimit(1)
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
                TextField(LuskoWriterStrings.rulesTryPlaceholder, text: $trialText)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 9).padding(.vertical, 6)
                    .background(LuskoTheme.surface, in: shape)
                    .overlay(shape.strokeBorder(LuskoTheme.line, lineWidth: 0.5))
                    .luskoFocusRing(shape)
                    .onSubmit(tryIt)
                    .disabled(engine == nil)
                Button(isStale ? LuskoWriterStrings.rulesTryAgain : LuskoWriterStrings.rulesTry, action: tryIt)
                    .buttonStyle(.luskoProminent)
                    .disabled(engine == nil || asking || trialText.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            trialResult
        }
        .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LuskoTheme.sunk)
    }

    @ViewBuilder private var trialResult: some View {
        if engine == nil {
            LuskoWriterCaption(LuskoWriterStrings.rulesTryNoEngine)
        } else if asking {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                LuskoWriterCaption(LuskoWriterStrings.rulesTryAsking)
            }
        } else if let trialMessage {
            LuskoWriterWarningText(trialMessage)
        } else if let answer {
            LuskoWriterRulesTrialView(answer: answer, outcome: LuskoWriterRulesTrial.outcome(answer),
                                      stale: isStale)
        }
    }

    private func tryIt() {
        let sentence = trialText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sentence.isEmpty, !asking else { return }
        guard let engine else { trialMessage = LuskoWriterStrings.rulesTryNoEngine; return }
        asking = true
        trialMessage = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let result: Result<LuskoWriterRulesTrial.Answer, LuskoWriterRulesTrial.Failure>
            if engine.startAndWait(timeout: 30) == nil {
                result = .failure(.noAnswer)
            } else {
                result = LuskoWriterRulesTrial.ask(sentence, engine: engine, timeout: 10)
            }
            DispatchQueue.main.async {
                asking = false
                switch result {
                case .success(let next):
                    answer = next
                case .failure(let failure):
                    answer = nil
                    switch failure {
                    case .nothingToTry: trialMessage = LuskoWriterStrings.rulesTryNothing
                    case .noAnswer: trialMessage = LuskoWriterStrings.rulesTryNoAnswer
                    case .unreadable: trialMessage = LuskoWriterStrings.rulesTryUnreadable
                    }
                }
            }
        }
    }

    private func setPercent(_ value: Int) {
        let range = LuskoWriterRules.autoSharePercentRange
        LuskoWriterRules.setAutoSharePercent(min(max(value, range.lowerBound), range.upperBound))
        revision += 1
    }

    private func reload() {
        promptDraft = LuskoWriterRules.editablePrompt
        revision += 1
    }
}

/// The trial's answer: the model's sentence and Strike's, the changed words bold, a tag for what Strike would do, and a line for each change
/// a check took out. Re-drawn from the same answer whenever a check is switched.
private struct LuskoWriterRulesTrialView: View {
    let answer: LuskoWriterRulesTrial.Answer
    let outcome: LuskoWriterRulesTrial.Outcome
    /// Asked for with an earlier prompt: the lines dim and say so, and the Try button reads Try again.
    let stale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 4) {
                GridRow {
                    label(LuskoWriterStrings.rulesTryModel)
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        marked(outcome.model).foregroundStyle(LuskoTheme.ink2)
                        if stale { LuskoWriterTag(title: LuskoWriterStrings.rulesTryStale, color: LuskoWriterInk.warning) }
                    }
                }
                GridRow {
                    label(LuskoWriterStrings.rulesTryStrike)
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        marked(outcome.strike)
                        LuskoWriterTag(title: verdictTitle, color: verdictColor)
                    }
                }
            }
            ForEach(Array(outcome.dropped.enumerated()), id: \.offset) { _, note in
                (Text(note.rule.title).fontWeight(.semibold) + Text(LuskoWriterStrings.rulesTryTookOut(note.change)))
                    .font(.strikeCaption).foregroundStyle(LuskoTheme.muted)
            }
            if let reason = outcome.ignoredReason {
                ((outcome.ignoredBy.map { Text($0.title + ": ").fontWeight(.semibold) } ?? Text("")) + Text(reason))
                    .font(.strikeCaption).foregroundStyle(LuskoWriterInk.warning).fixedSize(horizontal: false, vertical: true)
            }
        }
        .opacity(stale ? 0.75 : 1)
        .font(.system(size: 13))
        .textSelection(.enabled)
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.strikeCaption).fontWeight(.semibold).foregroundStyle(LuskoTheme.muted).gridColumnAlignment(.leading)
    }

    /// `text` with the words that differ from what was typed in bold.
    private func marked(_ text: String) -> Text {
        LuskoWriterFixParts.parts(before: answer.sentence, after: text).after.reduce(Text("")) { line, run in
            line + (run.changed ? Text(run.text).fontWeight(.semibold).foregroundColor(LuskoTheme.ink) : Text(run.text))
        }
    }

    private var verdictTitle: String {
        switch outcome.verdict {
        case .applies: return LuskoWriterStrings.rulesVerdictApplies
        case .offered: return LuskoWriterStrings.rulesVerdictOffered
        case .unchanged: return LuskoWriterStrings.rulesVerdictUnchanged
        case .ignored: return LuskoWriterStrings.rulesVerdictIgnored
        }
    }

    private var verdictColor: Color {
        switch outcome.verdict {
        case .applies: return LuskoWriterInk.positive
        case .offered: return LuskoTheme.accentInk
        case .unchanged: return LuskoTheme.muted
        case .ignored: return LuskoWriterInk.warning
        }
    }
}
