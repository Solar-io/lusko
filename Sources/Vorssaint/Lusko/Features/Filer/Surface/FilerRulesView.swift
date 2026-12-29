// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Rules (docs/lusko/filer-design/Rules.dc.html; docs/lusko/WPN-FILER-REBUILD.md §0.3). APP-ONLY. It draws `FilerRulesModel`. A rule is a sentence, edited where it stands,
// with a chip for each thing it asks for. The sheet edits the sentence and its actions, and every field in it comes from the action registry, so a new kind needs nothing
// here. Every accepted edit is saved; nothing moves. A refused edit changes nothing, and its reason stands under the field it came from.
//
// What is not here yet is said, not faked. "Suggested by Filer" says what is true: Filer writes no rules of its own (decision 38), and a rule can start from an Inbox row
// (Make This a Rule opens this sheet on a draft). Trash waits for its setup sheet.

import AppKit
import SwiftUI

/// Where the last refused edit came from.
private enum FilerRulesField: Equatable {
    case add
    case rule(String)
}

enum FilerRuleSheetTarget: Identifiable, Equatable {
    case new
    case edit(String)
    /// A rule Make This a Rule drafted from an Inbox row. Nothing is saved until Add Rule.
    case draft(FilerRuleDraft)

    var id: String {
        switch self {
        case .new: return "new"
        case .edit(let rule): return rule
        case .draft(let draft): return "draft:" + draft.id
        }
    }
}

struct FilerRulesView: View {
    @ObservedObject var rules: FilerRulesModel
    @ObservedObject var service: FilerService
    @State private var noticeField: FilerRulesField?
    @State private var sheet: FilerRuleSheetTarget?
    @FocusState private var addFocused: Bool

    var body: some View {
        GeometryReader { proxy in
            let hidden = FilerWindowRules.rulesPaneHidden(windowWidth: proxy.size.width + FilerWindowRules.sidebarWidth + 2 * FilerWindowRules.sidebarInset)
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    header
                    list
                    FilerTrashSetupView(rules: rules, service: service)
                    if hidden { statusBar }
                }
                .frame(maxWidth: .infinity)
                if !hidden {
                    FilerRulesPane(service: service)
                        .frame(width: 316)
                        .background(FilerTheme.pane)
                        .overlay(alignment: .leading) { Rectangle().fill(FilerTheme.hair).frame(width: 1) }
                }
            }
        }
        .sheet(item: $sheet) { target in FilerRuleSheet(target: target, rules: rules, service: service) }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text(FilerPage.rules.title)
                .font(.system(size: 15, weight: .semibold))
                .accessibilityIdentifier(FilerIdentifiers.title)
            Text(FilerRulesState.guidance)
                .font(.system(size: 12))
                .foregroundStyle(FilerTheme.t2)
                .lineLimit(1)
                .accessibilityIdentifier(FilerIdentifiers.subtitle)
            Spacer(minLength: 0)
            Button(FilerPage.rulesPreviewTitle) { FilerNavigation.shared.page = .preview }
                .buttonStyle(FilerPillButtonStyle())
                .accessibilityIdentifier(FilerIdentifiers.rulesPreview)
            Button { sheet = .new } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus").font(.system(size: 11, weight: .semibold))
                    Text(LuskoToolWords.text("Add Rule"))
                }
            }
            .buttonStyle(FilerPillButtonStyle())
            .accessibilityIdentifier(FilerIdentifiers.rulesAddButton)
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .frame(height: 52)
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if rules.state.rows.isEmpty {
                    Text(LuskoToolWords.text("No rules yet. A run still proposes for every file, from your prompt alone."))
                        .font(.system(size: 13))
                        .foregroundStyle(FilerTheme.t2)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 10)
                }
                ForEach(rules.state.rows) { row in
                    FilerRuleRowView(row: row, rules: rules, service: service, noticeField: $noticeField, open: { sheet = .edit(row.id) })
                }
                FilerAddRuleField(focused: $addFocused) { text in
                    noticeField = .add
                    return rules.addSentence(text) != nil
                }
                if noticeField == .add, let notice = rules.notice {
                    FilerInlineNotice(text: notice, identifier: FilerIdentifiers.rulesNotice).padding(.horizontal, 14).padding(.bottom, 4)
                }
            }
            .padding(.top, 6)
            .padding(.bottom, 8)
            .padding(.horizontal, 6)
        }
        .overlay(alignment: .top) { Rectangle().fill(FilerTheme.hair).frame(height: 1) }
    }

    private var statusBar: some View {
        HStack {
            Spacer(minLength: 0)
            Text(service.statusLine).font(.system(size: 11)).foregroundStyle(FilerTheme.t3).accessibilityIdentifier(FilerIdentifiers.status)
        }
        .padding(.horizontal, 14)
        .frame(height: 26)
        .overlay(alignment: .top) { Rectangle().fill(FilerTheme.hair).frame(height: 1) }
    }
}

// MARK: - one rule

private struct FilerRuleRowView: View {
    let row: FilerRuleRow
    @ObservedObject var rules: FilerRulesModel
    let service: FilerService
    @Binding var noticeField: FilerRulesField?
    let open: () -> Void
    @State private var draft: String
    @State private var hovering = false
    @FocusState private var focused: Bool

    init(row: FilerRuleRow, rules: FilerRulesModel, service: FilerService, noticeField: Binding<FilerRulesField?>, open: @escaping () -> Void) {
        self.row = row
        self.rules = rules
        self.service = service
        _noticeField = noticeField
        self.open = open
        _draft = State(initialValue: row.text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .top, spacing: 10) {
                // A field cannot set its own line height, and the board's sentence is 19 points a line. So the sentence is drawn as text until it is clicked.
                ZStack(alignment: .topLeading) {
                    TextField("", text: $draft, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .lineLimit(1...4)
                        .foregroundStyle(row.on ? FilerTheme.t1 : FilerTheme.t3)
                        .focused($focused)
                        .opacity(focused ? 1 : 0.001)
                    if !focused {
                        Text(draft)
                            .font(.system(size: 13))
                            .filerLines(19, size: 13)
                            .foregroundStyle(row.on ? FilerTheme.t1 : FilerTheme.t3)
                            .lineLimit(4)
                            .fixedSize(horizontal: false, vertical: true)
                            .allowsHitTesting(false)
                    }
                }
                    .padding(.horizontal, 5)
                    .padding(.vertical, 3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(focused ? FilerTheme.card : .clear)
                            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(focused ? FilerTheme.acc : .clear, lineWidth: 1))
                    }
                    .padding(.leading, -4)
                    .onSubmit { focused = false; commit() }
                    .onChange(of: focused) { _, now in if !now { commit() } }
                    .onChange(of: row.text) { _, saved in if !focused { draft = saved } }
                    .onExitCommand { draft = row.text; focused = false }
                    .accessibilityLabel(LuskoToolWords.text("Rule"))
                    .accessibilityIdentifier(FilerIdentifiers.rule(row.id))
                ForEach(row.chips) { chip in chipView(chip) }
                more
                if !row.on {
                    Text(LuskoToolWords.text("Off")).font(.system(size: 12)).foregroundStyle(FilerTheme.t3).frame(height: 24)
                }
                FilerSwitch(on: row.on, label: LuskoToolWords.text("Rule on or off"), identifier: FilerIdentifiers.ruleSwitch(row.id)) {
                    noticeField = .rule(row.id)
                    rules.setRule(id: row.id, on: !row.on)
                }
                .padding(.top, 4)
            }
            if noticeField == .rule(row.id), let notice = rules.notice {
                FilerInlineNotice(text: notice, identifier: FilerIdentifiers.rulesNotice).padding(.leading, 0).padding(.bottom, 2)
            }
        }
        .padding(.top, 6)
        .padding(.bottom, 6)
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovering ? FilerTheme.hov : .clear))
        .onHover { hovering = $0 }
    }

    private func commit() {
        guard draft.trimmingCharacters(in: .whitespacesAndNewlines) != row.text else { return }
        noticeField = .rule(row.id)
        rules.editRule(id: row.id, text: draft)
    }

    @ViewBuilder private func chipView(_ chip: FilerRuleChip) -> some View {
        if chip.kind == FilerFileAction.id {
            Button {
                FilerFolderPanel.choose(message: FilerStrings.chooseFolderMessage, service: service) { path in
                    noticeField = .rule(row.id)
                    rules.editRule(id: row.id, folder: .some(path))
                }
            } label: {
                FilerChip(symbol: "folder", text: row.folderChip ?? chip.text, dimmed: row.folderChip == nil)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: 162, alignment: .trailing)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityLabel(row.folderChip.map { String(format: LuskoToolWords.text("Change folder, now %@"), "\($0)") } ?? LuskoToolWords.text("Choose a folder for this rule"))
            .accessibilityIdentifier(FilerIdentifiers.ruleFolder(row.id))
        } else {
            Button(action: open) { FilerChip(text: chip.text, outlined: true) }
                .buttonStyle(.plain)
                .frame(maxWidth: 198, alignment: .trailing)
                .fixedSize(horizontal: true, vertical: false)
                .help(FilerActionRegistry.standard.kind(chip.kind)?.title ?? chip.kind)
                .accessibilityLabel("\(FilerActionRegistry.standard.kind(chip.kind)?.title ?? chip.kind): \(chip.text)")
        }
    }

    /// The board's three dots open the Rule Sheet. A rule with no chip has no other way in, so they stay in view, quieter until the row is hovered.
    private var more: some View {
        Button(action: open) {
            Image(systemName: "ellipsis").font(.system(size: 12, weight: .semibold)).foregroundStyle(hovering ? FilerTheme.t1 : FilerTheme.t3).frame(width: 24, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(LuskoToolWords.text("Edit this rule and what it does"))
        .accessibilityLabel(LuskoToolWords.text("Edit this rule"))
        .accessibilityIdentifier(FilerIdentifiers.ruleMore(row.id))
    }
}

// MARK: - adding

private struct FilerAddRuleField: View {
    var focused: FocusState<Bool>.Binding
    let add: (String) -> Bool
    @State private var draft = ""

    var body: some View {
        TextField("", text: $draft, prompt: Text(LuskoToolWords.text("Add a rule, then press Return")).foregroundStyle(FilerTheme.t3))
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .focused(focused)
            .padding(.horizontal, 14)
            .frame(height: 30)
            .onSubmit {
                guard !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                if add(draft) { draft = "" }
                focused.wrappedValue = true
            }
            .accessibilityLabel(LuskoToolWords.text("Add a rule"))
            .accessibilityIdentifier(FilerIdentifiers.rulesAdd)
    }
}

// MARK: - when nothing fits

/// Decision 35: where a file goes when nothing fits is the prompt's call, so this shrinks to the one thing that stays in Swift.
private struct FilerTrashSetupView: View {
    @ObservedObject var rules: FilerRulesModel
    @ObservedObject var service: FilerService
    @State private var setting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(LuskoToolWords.text("When nothing fits")).font(.system(size: 13, weight: .semibold)).filerLines(17.5, size: 13)
            Text(FilerRulesState.trashNote).font(.system(size: 12)).filerLines(16, size: 12).foregroundStyle(FilerTheme.t2).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Text(LuskoToolWords.text("Trash")).font(.system(size: 13, weight: .medium))
                FilerStatusTag(text: rules.state.trashOn ? LuskoToolWords.text("ON") : LuskoToolWords.text("OFF"))
                if rules.state.trashOn {
                    Text(String(format: LuskoToolWords.text("after %@ days untouched"), "\(rules.state.trashAfterDays)")).font(.system(size: 12)).foregroundStyle(FilerTheme.t3)
                }
                Spacer(minLength: 0)
                if rules.state.trashOn {
                    Button(LuskoToolWords.text("Turn Off")) { rules.turnOffTrash() }
                        .buttonStyle(FilerPillButtonStyle(small: true))
                        .accessibilityIdentifier(FilerIdentifiers.trashTurnOff)
                }
                Button(rules.state.trashOn ? LuskoToolWords.text("Change\u{2026}") : LuskoToolWords.text("Set Up Trash\u{2026}")) { setting = true }
                    .buttonStyle(FilerPillButtonStyle(small: true))
                    .accessibilityIdentifier(FilerIdentifiers.rulesTrash)
            }
            if rules.state.trashOn {
                Text(FilerRulesState.trashIsOn).font(.system(size: 12)).filerLines(16, size: 12).foregroundStyle(FilerTheme.t3).fixedSize(horizontal: false, vertical: true)
            }
        }
        .sheet(isPresented: $setting) { FilerTrashSheet(rules: rules, service: service, isPresented: $setting) }
        .padding(.top, 12)
        .padding(.bottom, 13)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(FilerTheme.pane)
        .overlay(alignment: .top) { Rectangle().fill(FilerTheme.line).frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(LuskoToolWords.text("When nothing fits"))
    }
}

// MARK: - the sheet

/// One rule: its sentence and what it asks for. The rows come from the registry.
struct FilerRuleSheet: View {
    let target: FilerRuleSheetTarget
    @ObservedObject var rules: FilerRulesModel
    @ObservedObject var service: FilerService
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    /// The kinds this rule asks for.
    @State private var kinds: Set<String> = []
    /// What each kind holds, whether or not it is ticked, so unticking loses nothing until Save.
    @State private var values: [String: [String: String]] = [:]
    @State private var problem: String?
    @State private var loaded = false

    private let registry = FilerActionRegistry.standard

    private var ruleID: String? {
        if case .edit(let id) = target { return id }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(ruleID == nil ? LuskoToolWords.text("New rule") : LuskoToolWords.text("Edit rule")).font(.system(size: 15, weight: .semibold))
            VStack(alignment: .leading, spacing: 5) {
                FilerInspectorLabel(LuskoToolWords.text("Tell Filer what you want"))
                TextEditor(text: $text)
                    .font(.system(size: 13))
                    .lineSpacing(4)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 8)
                    .frame(height: 104)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(FilerTheme.card))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(FilerTheme.line, lineWidth: 1))
                    .accessibilityLabel(LuskoToolWords.text("Tell Filer what you want"))
                    .accessibilityIdentifier(FilerIdentifiers.ruleSheetText)
                Text(FilerRulesState.ruleNote).font(.system(size: 12)).foregroundStyle(FilerTheme.t3)
            }
            VStack(alignment: .leading, spacing: 8) {
                FilerInspectorLabel(LuskoToolWords.text("What it does"))
                Text(FilerRulesState.actionsNote).font(.system(size: 12)).filerLines(16, size: 12).foregroundStyle(FilerTheme.t3).fixedSize(horizontal: false, vertical: true)
                ForEach(Array(registry.kinds.enumerated()), id: \.offset) { _, kind in actionRow(kind) }
            }
            if let problem { FilerInlineNotice(text: problem, identifier: FilerIdentifiers.rulesNotice) }
            HStack(spacing: 8) {
                Button(LuskoToolWords.text("Try in Workbench")) { if save() != nil { dismiss(); service.tryRules() } }
                    .buttonStyle(FilerLinkButtonStyle())
                    .help(LuskoToolWords.text("Saves this rule and opens Workbench, with your rules in the next run."))
                    .accessibilityIdentifier(FilerIdentifiers.ruleSheetTry)
                if let ruleID {
                    Button(LuskoToolWords.text("Remove Rule")) { rules.removeRule(id: ruleID); dismiss() }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(FilerTheme.dngt)
                        .accessibilityIdentifier(FilerIdentifiers.ruleSheetRemove)
                }
                Spacer(minLength: 0)
                Button(LuskoToolWords.text("Cancel")) { dismiss() }
                    .buttonStyle(FilerPillButtonStyle())
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier(FilerIdentifiers.ruleSheetCancel)
                Button(ruleID == nil ? LuskoToolWords.text("Add Rule") : LuskoToolWords.text("Save")) { if save() != nil { dismiss() } }
                    .buttonStyle(FilerPillButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier(FilerIdentifiers.ruleSheetSave)
            }
        }
        .padding(20)
        .frame(width: 560)
        .background(FilerTheme.win)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(FilerIdentifiers.ruleSheet)
        .onAppear(perform: load)
    }

    @ViewBuilder private func actionRow(_ kind: any FilerActionKind.Type) -> some View {
        let on = kinds.contains(kind.id)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                FilerCheckbox(on: on, label: kind.title, identifier: FilerIdentifiers.ruleSheetAction(kind.id)) {
                    if on { kinds.remove(kind.id) } else { kinds.insert(kind.id) }
                }
                Text(kind.title).font(.system(size: 13, weight: .medium))
                Text(kind.note).font(.system(size: 12)).foregroundStyle(FilerTheme.t3).fixedSize(horizontal: false, vertical: true)
            }
            if on {
                ForEach(kind.ruleFields, id: \.key) { field in fieldRow(kind, field) }
            }
        }
    }

    @ViewBuilder private func fieldRow(_ kind: any FilerActionKind.Type, _ field: FilerActionField) -> some View {
        if field.key == "place" {
            if !rules.state.placeChoices.isEmpty {
                HStack(spacing: 8) {
                    fieldLabel(field.label)
                    FilerMenuChip(text: placeWords(kind), identifier: FilerIdentifiers.ruleSheetField(kind.id, field.key), label: field.label) {
                        Button(LuskoToolWords.text("Any place")) { set(kind, field.key, "") }
                        ForEach(rules.state.placeChoices) { choice in
                            Button("\(choice.key): \(choice.name)") { set(kind, field.key, choice.key) }
                        }
                    }
                }
                .padding(.leading, 22)
            }
        } else {
            HStack(spacing: 8) {
                fieldLabel(field.label)
                TextField("", text: Binding(get: { values[kind.id]?[field.key] ?? "" }, set: { set(kind, field.key, $0) }),
                          prompt: Text(field.hint).foregroundStyle(FilerTheme.t3))
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .padding(.horizontal, 8)
                    .frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(FilerTheme.ctl))
                    .accessibilityLabel(field.label)
                    .accessibilityIdentifier(FilerIdentifiers.ruleSheetField(kind.id, field.key))
                if field.key == "folder" {
                    Button(FilerStrings.chooseEllipsis) {
                        FilerFolderPanel.choose(message: FilerStrings.chooseFolderMessage, service: service) { set(kind, field.key, $0) }
                    }
                    .buttonStyle(FilerPillButtonStyle(small: true))
                }
            }
            .padding(.leading, 22)
        }
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(FilerTheme.t2).frame(width: 96, alignment: .leading)
    }

    private func placeWords(_ kind: any FilerActionKind.Type) -> String {
        let key = values[kind.id]?["place"] ?? ""
        return rules.state.placeChoices.first { $0.key == key }.map { "\($0.key): \($0.name)" } ?? LuskoToolWords.text("Any place")
    }

    private func set(_ kind: any FilerActionKind.Type, _ key: String, _ value: String) { values[kind.id, default: [:]][key] = value }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if case .draft(let draft) = target {
            text = draft.text
            kinds = Set(draft.actions.map(\.kind))
            for action in draft.actions { values[action.kind] = action.values }
            return
        }
        guard let ruleID, let row = rules.state.rows.first(where: { $0.id == ruleID }) else { return }
        text = row.text
        kinds = Set(row.actions.map(\.kind))
        for action in row.actions { values[action.kind] = action.values }
    }

    /// Saves the rule. The id, or nil with the reason on the sheet.
    private func save() -> String? {
        let actions = registry.kinds.filter { kinds.contains($0.id) }.map { FilerRuleAction(kind: $0.id, values: values[$0.id] ?? [:]) }
        let saved = rules.saveRule(id: ruleID, text: text, actions: actions)
        problem = saved == nil ? rules.notice : nil
        return saved
    }
}

// MARK: - the right-hand pane

private struct FilerRulesPane: View {
    @ObservedObject var service: FilerService

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(LuskoToolWords.text("Suggested by Filer")).font(.system(size: 13, weight: .semibold)).frame(height: 52)
            Text(FilerRulesState.suggestionsLater)
                .font(.system(size: 12))
                .filerLines(17, size: 12)
                .foregroundStyle(FilerTheme.t2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 4)
                .accessibilityIdentifier(FilerIdentifiers.rulesSuggestions)
            Rectangle().fill(FilerTheme.hair).frame(height: 1).padding(.top, 16).padding(.bottom, 12)
            Text(LuskoToolWords.text("Preview")).font(.system(size: 13, weight: .semibold)).padding(.bottom, 4)
            Text(LuskoToolWords.text("See the new name and folder for each file before anything moves."))
                .font(.system(size: 12))
                .filerLines(17, size: 12)
                .foregroundStyle(FilerTheme.t2)
                .fixedSize(horizontal: false, vertical: true)
            Button(LuskoToolWords.text("Preview Files")) { FilerNavigation.shared.page = .preview }
                .buttonStyle(FilerPillButtonStyle(small: true))
                .padding(.top, 8)
                .accessibilityIdentifier(FilerIdentifiers.rulesPreviewFiles)
            Spacer(minLength: 12)
            // The one status line (plan §8.1 item 4). The board's pane has room for it and its main column does not.
            Text(service.statusLine)
                .font(.system(size: 12))
                .filerLines(17, size: 12)
                .foregroundStyle(FilerTheme.t2)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(FilerIdentifiers.status)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
