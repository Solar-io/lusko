// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Set Up Trash (docs/lusko/WPN-FILER-REBUILD.md §8 "Trash-Setup", Slice 9). APP-ONLY. It draws `FilerTrashModel`: the safety list sentence by sentence, how many files each wait period would list,
// and the agreement box that keeps the button off until it is ticked. The button turns Trash on; it does not move a file. Nothing goes to the Trash until a person clicks Move to Trash in Inbox.
// DESIGN NOTE: there is no board for this sheet, so it is built plainly from the pieces the other pages use. A designer can take it from here.

import SwiftUI

struct FilerTrashSheet: View {
    @ObservedObject var rules: FilerRulesModel
    @ObservedObject var service: FilerService
    @Binding var isPresented: Bool
    @StateObject private var model: FilerTrashModel

    init(rules: FilerRulesModel, service: FilerService, isPresented: Binding<Bool>) {
        self.rules = rules
        self.service = service
        _isPresented = isPresented
        let days = rules.state.trashAfterDays
        _model = StateObject(wrappedValue: FilerTrashModel(days: days, count: { [weak service] days in MainActor.assumeIsolated { service?.trashCount(olderThanDays: days) ?? 0 } },
                                                          apply: { [weak rules] chosen in rules?.setUpTrash(afterDays: chosen, agreed: true) ?? false }))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(LuskoToolWords.text("Set up Trash")).font(.system(size: 15, weight: .semibold))
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(FilerTrashModel.safety.enumerated()), id: \.offset) { _, sentence in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\u{2022}").font(.system(size: 12)).foregroundStyle(FilerTheme.t3)
                        Text(sentence).font(.system(size: 12)).foregroundStyle(FilerTheme.t1).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                FilerInspectorLabel(LuskoToolWords.text("List a file after it has gone untouched for"))
                Picker("", selection: $model.days) {
                    ForEach(FilerTrashSettings.waitChoices, id: \.self) { Text(String(format: LuskoToolWords.text("%@ days"), "\($0)")).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel(LuskoToolWords.text("Days untouched before a file is listed"))
                Text(model.countLabel(model.days)).font(.system(size: 12)).foregroundStyle(FilerTheme.t2)
                Text(LuskoToolWords.text("Not opened or changed, as far as macOS can tell. Filer lists only the ones it also finds no place for.")).font(.system(size: 11)).foregroundStyle(FilerTheme.t3)
            }
            Text(model.finderNote).font(.system(size: 11)).foregroundStyle(FilerTheme.t3).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(FilerIdentifiers.trashFooter)
            Toggle(FilerTrashModel.agreement, isOn: $model.agreed)
                .font(.system(size: 12))
                .accessibilityIdentifier(FilerIdentifiers.trashAgree)
            HStack {
                Spacer()
                Button(LuskoToolWords.text("Cancel")) { isPresented = false }
                    .buttonStyle(FilerPillButtonStyle())
                    .accessibilityIdentifier(FilerIdentifiers.trashCancel)
                Button(LuskoToolWords.text("Set Up Trash")) {
                    if model.setUp() { isPresented = false }
                }
                .buttonStyle(FilerPillButtonStyle(prominent: true))
                .disabled(!model.canSetUp)
                .accessibilityIdentifier(FilerIdentifiers.trashConfirm)
            }
        }
        .padding(18)
        .frame(width: 480)
        .accessibilityIdentifier(FilerIdentifiers.trashSheet)
    }
}
