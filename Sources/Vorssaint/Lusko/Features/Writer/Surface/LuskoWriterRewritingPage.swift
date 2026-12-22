// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike RW3 (plan section 7, decisions 1, 3, 4c). The Strike window's Rewriting page: the profiles, each with its instruction and whether an
// automatic rewrite may land without a key; the default profile; and the manual rewrite's preview. Only Custom is edited here; the
// shipped profiles are read.

import SwiftUI

struct LuskoWriterRewritingPage: View {
    @AppStorage(LuskoWriterDefaults.rewritePreviewKey) private var preview = false
    @State private var profiles: [LuskoWriterProfile] = []
    @State private var selectedID = ""
    @State private var defaultID = ""
    @State private var autoApply: [String: Bool] = LuskoWriterSettings.load().rewriteAutoApply
    /// Custom's text as typed. It can differ from the file only while `customNotice` says why it was refused.
    @State private var customDraft = ""
    @State private var customNotice: String?

    private var directory: URL { LuskoWriterService.writerDirectory }
    private var selected: LuskoWriterProfile? { profiles.first { $0.id == selectedID } ?? profiles.first }

    var body: some View {
        LuskoWriterPageColumn {
            LuskoWriterSection(title: LuskoWriterStrings.profilesHeader) {
                LuskoWriterGroup {
                    HStack(alignment: .top, spacing: 0) {
                        profileList
                        Divider()
                        if let profile = selected { detail(profile) }
                    }
                    .frame(minHeight: 262)
                }
            }
            LuskoWriterGroup {
                LuskoWriterRow(title: LuskoWriterStrings.profileDefaultLabel) {
                    LuskoWriterProfilePicker(bundleID: nil, width: 138, onChange: reload)
                }
                LuskoWriterRowDivider()
                LuskoWriterRow(title: LuskoWriterStrings.rewritePreviewToggle, detail: LuskoWriterStrings.rewritePreviewDetail) {
                    LuskoWriterSwitch(title: LuskoWriterStrings.rewritePreviewToggle, isOn: $preview)
                }
            }
        }
        .onAppear(perform: reload)
    }

    private var profileList: some View {
        VStack(spacing: 1) {
            ForEach(profiles, id: \.id) { profile in
                let on = profile.id == selected?.id
                Button { selectedID = profile.id } label: {
                    HStack(spacing: 8) {
                        Text(profile.shownName).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        if profile.id == defaultID {
                            LuskoWriterTag(title: LuskoWriterStrings.modelDefaultTag, color: on ? .white : .secondary)
                        }
                    }
                    .foregroundStyle(on ? Color.white : Color.primary)
                    .padding(.horizontal, 8)
                    .frame(height: 28)
                    .background(on ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(6)
        .frame(width: 186)
    }

    private func detail(_ profile: LuskoWriterProfile) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(profile.shownName).font(.system(size: 15, weight: .semibold))
            if profile.id == LuskoWriterProfile.customID {
                customEditor(profile)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    LuskoWriterCaption(LuskoWriterStrings.rewriteInstruction)
                    Text(profile.instruction)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .padding(.horizontal, 12).padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(LuskoWriterInk.fill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
            Spacer(minLength: 0)
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(LuskoWriterStrings.rewriteApplyWithoutKey)
                    LuskoWriterCaption(LuskoWriterStrings.autoApplyDetail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                LuskoWriterSwitch(title: LuskoWriterStrings.rewriteApplyWithoutKey, isOn: Binding(
                    get: { autoApply[profile.id] ?? LuskoWriterStrikeSentence.autoApplies(profile) },
                    set: { on in
                        autoApply[profile.id] = on
                        UserDefaults.standard.set(autoApply, forKey: LuskoWriterDefaults.rewriteAutoApplyKey)
                    }))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Each change saves against the last good values, so a refused instruction never blocks a change to the strength.
    private func customEditor(_ profile: LuskoWriterProfile) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                LuskoWriterCaption(LuskoWriterStrings.rewriteInstruction)
                TextEditor(text: Binding(
                    get: { customDraft },
                    set: { text in
                        customDraft = text
                        saveCustom(instruction: text, strength: profile.strength)
                    }))
                    .font(.system(size: 13))
                    .scrollContentBackground(.hidden)
                    .accessibilityLabel(LuskoWriterStrings.rewriteInstruction)
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .frame(height: 92)
                    .background(LuskoWriterInk.fill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                if let customNotice {
                    LuskoWriterWarningText(customNotice)
                } else {
                    LuskoWriterCaption(LuskoWriterStrings.customProfileDetail)
                }
            }
            HStack(spacing: 14) {
                Text(LuskoWriterStrings.customStrengthLabel).frame(maxWidth: .infinity, alignment: .leading)
                Picker(LuskoWriterStrings.customStrengthLabel, selection: Binding(
                    get: { profile.strength },
                    set: { saveCustom(instruction: profile.instruction, strength: $0) })) {
                    ForEach(LuskoWriterProfileStrength.allCases, id: \.self) { Text(LuskoWriterStrings.strengthTitle($0)).tag($0) }
                }
                .labelsHidden()
                .frame(width: 120)
            }
        }
    }

    private func saveCustom(instruction: String, strength: LuskoWriterProfileStrength) {
        let problems = LuskoWriterProfileResolution.saveCustom(instruction: instruction, strength: strength, in: directory)
        if instruction == customDraft { customNotice = LuskoWriterStrings.customProfileProblem(problems) }
        reload()
    }

    private func reload() {
        profiles = LuskoWriterProfileResolution.displayOrder(LuskoWriterProfileResolution.profiles(in: directory))
        defaultID = LuskoWriterProfileResolution.bindings(in: directory).defaultProfileID
        if selectedID.isEmpty { selectedID = defaultID }
        if customNotice == nil, let custom = profiles.first(where: { $0.id == LuskoWriterProfile.customID }) { customDraft = custom.instruction }
    }
}
