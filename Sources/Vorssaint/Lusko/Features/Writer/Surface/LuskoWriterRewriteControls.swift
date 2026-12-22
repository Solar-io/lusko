// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike RW3 (plan section 7, decisions 1, 3, 4c). The controls more than one Strike page shares: the profile picker (the Overview, the
// dropdown, the Apps table and the Rewriting page) and the table of Strike's four hotkeys on the Behavior page (a chord, a double tap or
// none, with the collision message, and the double-tap window). This file only draws and writes the defaults store and the profile
// bindings. The rules live in `LuskoWriterHotkeyBindings` and `LuskoWriterProfileResolution`.

import SwiftUI

/// The profile an app (or the default, when `bundleID` is nil) aims its rewrites at.
struct LuskoWriterProfilePicker: View {
    let bundleID: String?
    var width: CGFloat = 150
    /// The Apps table's quiet form: the control has no bezel until it is used.
    var borderless = false
    var onChange: (() -> Void)? = nil
    @State private var selection: String = ""
    @State private var profiles: [LuskoWriterProfile] = []

    private var directory: URL { LuskoWriterService.writerDirectory }

    var body: some View {
        Picker(bundleID == nil ? LuskoWriterStrings.profileDefaultLabel : LuskoWriterStrings.profileAppLabel, selection: Binding(
            get: { selection },
            set: { id in
                selection = id
                if let bundleID {
                    LuskoWriterProfileResolution.setBinding(id, forApp: bundleID, in: directory)
                } else {
                    LuskoWriterProfileResolution.setDefault(id, in: directory)
                }
                LuskoWriterService.shared.sync()
                onChange?()
            })) {
            ForEach(profiles, id: \.id) { Text($0.shownName).tag($0.id) }
        }
        .labelsHidden()
        .modifier(LuskoWriterQuietPopup(active: borderless))
        .frame(width: width, alignment: .leading)
        .onAppear(perform: reload)
    }

    private func reload() {
        profiles = LuskoWriterProfileResolution.displayOrder(LuskoWriterProfileResolution.profiles(in: directory))
        let bindings = LuskoWriterProfileResolution.bindings(in: directory)
        selection = bindings.profileID(forApp: bundleID)
        if bundleID != nil, bindings.perApp[bundleID!] == nil {
            selection = bindings.defaultProfileID
        }
    }
}

/// A popup with no bezel, for a column of them.
struct LuskoWriterQuietPopup: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        if active { content.buttonStyle(.borderless).controlSize(.small) } else { content }
    }
}

/// All four of Strike's hotkeys, each a trigger (a key combination, a double tap or off) and, for a combination, its keys. Saving goes
/// through the same conflict rules the driver uses.
struct LuskoWriterShortcutsTable: View {
    @ObservedObject private var service = LuskoWriterService.shared
    @AppStorage(LuskoWriterDefaults.doubleTapWindowKey) private var window = LuskoWriterDoubleTapRecogniser.defaultWindow
    @State private var bindings = LuskoWriterSettings.load().hotkeyBindings
    @State private var notice: String?
    /// The action whose trigger was just set to "Key combination" with no key to use. Nothing is stored until a key is pressed.
    @State private var recording: LuskoWriterHotkeyAction?
    /// Bumped to make that row's recorder start listening.
    @State private var recordRequest = 0

    private static let rows: [(action: LuskoWriterHotkeyAction, title: String, detail: String?)] = [
        (.fix, LuskoWriterStrings.hotkeyHeader, LuskoWriterStrings.hotkeyDetail),
        (.rewrite, LuskoWriterStrings.rewriteHotkeyLabel, nil),
        (.accept, LuskoWriterStrings.acceptHotkeyLabel, nil),
        (.toggle, LuskoWriterStrings.toggleHotkeyLabel, nil),
    ]

    private var anyDoubleTap: Bool { bindings.values.contains { $0.doubleTapGlyph != nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            LuskoWriterGroup {
                HStack(spacing: 10) {
                    Text(LuskoWriterStrings.shortcutsAction).frame(maxWidth: .infinity, alignment: .leading)
                    Text(LuskoWriterStrings.shortcutsTrigger).frame(width: 166, alignment: .leading)
                    Text(LuskoWriterStrings.shortcutsKeys).frame(width: 122, alignment: .leading)
                }
                .font(.strikeCaption).foregroundStyle(.secondary)
                .padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 2)
                ForEach(Self.rows, id: \.action) { row in
                    LuskoWriterRowDivider()
                    hotkeyRow(row.action, title: row.title, detail: row.detail)
                }
                LuskoWriterRowDivider()
                LuskoWriterRow(title: LuskoWriterStrings.doubleTapWindowLabel) {
                    Picker(LuskoWriterStrings.doubleTapWindowLabel, selection: $window) {
                        ForEach(LuskoWriterHotkeyConflicts.windowSteps, id: \.self) { step in
                            Text("\(Int((step * 1000).rounded())) ms").tag(step)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 100)
                    Button(LuskoWriterStrings.hotkeyReset, action: resetAll)
                }
            }
            if let notice { LuskoWriterWarningText(notice).padding(.horizontal, 2) }
            if anyDoubleTap { LuskoWriterCaption(LuskoWriterStrings.doubleTapPermissionNote).padding(.horizontal, 2) }
        }
        .onAppear { bindings = LuskoWriterSettings.load().hotkeyBindings }
    }

    private func hotkeyRow(_ action: LuskoWriterHotkeyAction, title: String, detail: String?) -> some View {
        let current = bindings[action] ?? .none
        let pending = recording == action
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail { LuskoWriterCaption(detail) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Picker(title, selection: Binding(get: { pending ? LuskoWriterHotkeyBinding.chordTag : current.kindTag },
                                             set: { choose($0, for: action) })) {
                ForEach(LuskoWriterHotkeyBinding.kindChoices, id: \.tag) { Text($0.title).tag($0.tag) }
            }
            .labelsHidden()
            .frame(width: 166)
            keys(action, current: current, pending: pending)
                .frame(width: 122)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(minHeight: 38)
    }

    @ViewBuilder
    private func keys(_ action: LuskoWriterHotkeyAction, current: LuskoWriterHotkeyBinding, pending: Bool) -> some View {
        if pending {
            recorder(action, shortcut: LuskoWriterDefaults.defaultHotkey, emptyTitle: LuskoWriterStrings.shortcutsRecord, request: recordRequest)
        } else if case .chord(let shortcut) = current {
            recorder(action, shortcut: shortcut, emptyTitle: nil, request: 0)
        } else if let glyph = current.doubleTapGlyph {
            Text(glyph).foregroundStyle(.secondary).frame(maxWidth: .infinity)
        } else {
            Color.clear.frame(height: 1)
        }
    }

    private func recorder(_ action: LuskoWriterHotkeyAction, shortcut: GlobalShortcut, emptyTitle: String?, request: Int) -> some View {
        ShortcutRecorderButton(
            shortcut: shortcut,
            isEnabled: true,
            waitingTitle: L10n.shared.s.shortcutPressKeys,
            emptyTitle: emptyTitle,
            recordRequest: request,
            invalidAction: { notice = L10n.shared.s.shortcutInvalid },
            captureAction: { save($0, for: action) })
    }

    private func choose(_ tag: String, for action: LuskoWriterHotkeyAction) {
        recording = nil
        switch LuskoWriterHotkeyConflicts.kindChange(tag: tag, for: action, in: bindings) {
        case .bind(let binding):
            store(binding, for: action)
        case .record:
            notice = nil
            recordRequest += 1
            recording = action
        case .refused(let message):
            notice = message
        }
    }

    private func save(_ chord: GlobalShortcut, for action: LuskoWriterHotkeyAction) {
        if let other = GlobalShortcutRole.conflict(for: chord, excluding: nil, includeInactive: false) {
            notice = String(format: L10n.shared.s.shortcutConflictFormat, other.title(L10n.shared.s))
            return
        }
        var next = bindings
        next[action] = .chord(chord)
        if let message = LuskoWriterHotkeyConflicts.collisionMessage(for: action, in: next) {
            notice = message
            return
        }
        recording = nil
        store(.chord(chord), for: action)
    }

    private func store(_ binding: LuskoWriterHotkeyBinding, for action: LuskoWriterHotkeyAction) {
        notice = nil
        bindings[action] = binding
        UserDefaults.standard.set(binding.storageValue, forKey: LuskoWriterDefaults.storageKey(for: action))
        service.sync()
    }

    private func resetAll() {
        recording = nil
        for (action, binding) in LuskoWriterHotkeyConflicts.defaults() { store(binding, for: action) }
        window = LuskoWriterDoubleTapRecogniser.defaultWindow
    }
}
