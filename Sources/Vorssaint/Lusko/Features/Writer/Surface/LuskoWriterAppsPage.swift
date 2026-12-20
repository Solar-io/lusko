// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-3 (docs/lusko/WPW-WRITER.md §7, §8). The Strike window's Apps page: a table of every app with a rule (icon, name, Access badge,
// mode, profile), the suggested exclusions, Add app, a search and Restore defaults, and an inspector for the selected app with where its
// rule came from, the auto-switch reason and its Reset, its Chromium accessibility switch and Exclude. What the rows say comes from
// `LuskoWriterAppRules.rows` and `LuskoWriterAppsModel` (pure, tested); this file only draws them and writes the person's rules back to
// the defaults store.

import AppKit
import SwiftUI

struct LuskoWriterAppsPage: View {
    @ObservedObject private var service = LuskoWriterService.shared
    @State private var rules: [String: String] = Self.stored()
    @State private var axOptIns: [String: Bool] = (UserDefaults.standard.dictionary(forKey: LuskoWriterDefaults.axOptInKey) as? [String: Bool]) ?? [:]
    @State private var selection: String?
    @State private var query = ""
    @State private var showingPicker = false
    @State private var confirmRestore = false
    @State private var showSuggestions = false
    @State private var notice: String?

    private static let ownBundleID = Bundle.main.bundleIdentifier ?? ""
    private static let inspectorWidth: CGFloat = 238
    /// Under this, with the inspector open, the Profile column gives way: the inspector has the same control.
    private static let widthForProfileColumn: CGFloat = 400
    private static let accessWidth: CGFloat = 48
    private static let modeWidth: CGFloat = 106
    private static let profileWidth: CGFloat = 96

    private static func stored() -> [String: String] {
        (UserDefaults.standard.dictionary(forKey: LuskoWriterDefaults.appRulesKey) as? [String: String]) ?? [:]
    }

    /// The installed Chromium browsers, listed even with no rule: the accessibility switch is on an app's row, so it must have one.
    private var installedBrowsers: [String] {
        ["com.brave.Browser", "com.google.Chrome", "com.microsoft.edgemac", "company.thebrowser.Browser", "org.chromium.Chromium",
         "com.vivaldi.Vivaldi", "com.operasoftware.Opera"]
            .filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
    }

    private var entries: [LuskoWriterAppsEntry] {
        let _ = service.capabilityRevision
        let rows = LuskoWriterAppRules.rows(userRules: LuskoWriterAppRules.parseUserRules(rules), ownBundleID: Self.ownBundleID,
                                            autoSwitched: service.capabilities.downgradedBundleIDs,
                                            globalDefault: LuskoWriterSettings.load().defaultMode,
                                            listed: installedBrowsers + Array(axOptIns.keys).sorted())
        return LuskoWriterAppsModel.entries(
            rows: rows, name: { InstalledApps.name(for: $0) }, status: status(for:),
            chromium: { LuskoWriterAXOptIn.isChromiumFamilyBundle($0) || LuskoWriterAXOptInController.isElectron(bundleID: $0) })
    }

    /// What Strike has learned about the app in this row (rows that stand for a prefix have nothing learned).
    private func status(for row: LuskoWriterAppRules.Row) -> LuskoWriterAppStatus {
        guard !row.pattern.hasSuffix("*"), !row.isLocked else { return LuskoWriterAppStatus(badge: nil, autoSwitchReason: nil) }
        return LuskoWriterAppStatus.status(for: service.capabilities.capability(for: row.pattern))
    }

    var body: some View {
        let all = entries
        let selected = all.first { $0.id == selection }
        GeometryReader { proxy in
            let tableWidth = proxy.size.width - (selected == nil ? 0 : Self.inspectorWidth)
            HStack(spacing: 0) {
                table(LuskoWriterAppsModel.filtered(all, query: query), showsProfile: tableWidth >= Self.widthForProfileColumn)
                if let selected {
                    Divider()
                    inspector(selected).frame(width: Self.inspectorWidth)
                }
            }
        }
        .sheet(isPresented: $showingPicker) {
            AppPickerView(canBrowseApplications: true) {
                showingPicker = false
            } onSelect: { url in
                showingPicker = false
                if let id = Bundle(url: url)?.bundleIdentifier { add(id) }
            } onSelectApp: { app in
                showingPicker = false
                if let id = app.bundleID { add(id) }
            }
        }
        .alert(LuskoWriterStrings.appsRestoreConfirmTitle, isPresented: $confirmRestore) {
            Button(LuskoWriterStrings.appsRestoreDefaults, role: .destructive) { write([:]); selection = nil }
        } message: {
            Text(LuskoWriterStrings.appsRestoreConfirmBody)
        }
        .onAppear { rules = Self.stored() }
    }

    // MARK: the table

    private func table(_ shown: [LuskoWriterAppsEntry], showsProfile: Bool) -> some View {
        VStack(spacing: 0) {
            LuskoWriterCaption(LuskoWriterStrings.appsDetail)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
            Divider()
            if !pendingSuggestions.isEmpty { suggestions; Divider() }
            header(showsProfile: showsProfile)
            Divider()
            if shown.isEmpty {
                LuskoWriterCaption(LuskoWriterStrings.appsNoMatch)
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                List(selection: $selection) {
                    ForEach(shown) { entry in
                        row(entry, showsProfile: showsProfile)
                            .tag(entry.id)
                            .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
                            .listRowSeparator(.visible)
                            .listRowSeparatorTint(LuskoTheme.hairline)
                    }
                }
                .listStyle(.plain)
                // On the window's own colour with a hairline between rows, as Today lists them; the system's grey bands read as a
                // different app.
                .scrollContentBackground(.hidden)
            }
            if let notice { LuskoWriterWarningText(notice).padding(.horizontal, 12).padding(.top, 6) }
            Divider()
            HStack(spacing: 8) {
                Button { showingPicker = true } label: { Image(systemName: "plus") }
                    .help(LuskoWriterStrings.appsAdd)
                    .accessibilityLabel(LuskoWriterStrings.appsAdd)
                TextField(LuskoWriterStrings.appsSearch, text: $query)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel(LuskoWriterStrings.appsSearch)
                Button(LuskoWriterStrings.appsRestoreDefaults) { confirmRestore = true }
            }
            .padding(.horizontal, 10)
            .frame(height: 38)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func header(showsProfile: Bool) -> some View {
        HStack(spacing: 8) {
            Text(LuskoWriterStrings.appsColumnName).frame(maxWidth: .infinity, alignment: .leading)
            Text(LuskoWriterStrings.appsColumnAccess).frame(width: Self.accessWidth, alignment: .leading)
            Text(LuskoWriterStrings.appsColumnMode).frame(width: Self.modeWidth, alignment: .leading)
            if showsProfile { Text(LuskoWriterStrings.appsColumnProfile).frame(width: Self.profileWidth, alignment: .leading) }
        }
        .font(.strikeCaption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .frame(height: 26)
    }

    private func row(_ entry: LuskoWriterAppsEntry, showsProfile: Bool) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 7) {
                LuskoWriterAppIcon(pattern: entry.pattern)
                Text(entry.name).lineLimit(1).truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if let badge = entry.badge { LuskoWriterTag(title: badge.title).help(badge.help) } else { Color.clear.frame(height: 1) }
            }
            .frame(width: Self.accessWidth, alignment: .leading)
            mode(entry).frame(width: Self.modeWidth, alignment: .leading)
            if showsProfile {
                Group {
                    if entry.showsProfileInTable {
                        LuskoWriterProfilePicker(bundleID: entry.pattern, width: Self.profileWidth, borderless: true)
                    } else {
                        Color.clear.frame(height: 1)
                    }
                }
                .frame(width: Self.profileWidth, alignment: .leading)
            }
        }
        .frame(height: 28)
    }

    @ViewBuilder
    private func mode(_ entry: LuskoWriterAppsEntry) -> some View {
        switch entry.modeControl {
        case .locked:
            Label(LuskoWriterStrings.appsLocked, systemImage: "lock.fill")
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .help(LuskoWriterStrings.appsLockedHelp)
        case .switchedManual:
            Menu {
                Button(LuskoWriterStrings.appsResetAutoSwitchItem) { service.resetAutoSwitch(for: entry.pattern) }
                Divider()
                ForEach(entry.switchedModes, id: \.rawValue) { choice in
                    Button(choice.title) { set(choice, for: entry.pattern) }
                }
            } label: {
                Text(LuskoWriterStrings.modeManualAuto).font(.system(size: 12))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(LuskoWriterStrings.appsAutoSwitchedHelp)
        case .picker(let modes):
            Picker(LuskoWriterStrings.appsColumnMode, selection: Binding(get: { entry.mode }, set: { set($0, for: entry.pattern) })) {
                ForEach(modes, id: \.rawValue) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .modifier(LuskoWriterQuietPopup(active: true))
        }
    }

    // MARK: suggested exclusions

    private var pendingSuggestions: [LuskoWriterExclusions.Suggestion] {
        let dismissed = Set(UserDefaults.standard.stringArray(forKey: LuskoWriterExclusions.dismissedKey) ?? [])
        return LuskoWriterExclusions.pending(userRules: LuskoWriterAppRules.parseUserRules(rules), dismissed: dismissed)
    }

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Button { showSuggestions.toggle() } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(showSuggestions ? 90 : 0))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(LuskoWriterStrings.appsSuggestedHeader)
                Text(LuskoWriterStrings.appsSuggestedHeader).fontWeight(.semibold)
                LuskoWriterCaption(LuskoWriterStrings.appsSuggestedCount(pendingSuggestions.count))
                Spacer(minLength: 0)
                Button(LuskoWriterStrings.appsDismiss) { dismissAllSuggestions() }.controlSize(.small)
            }
            .frame(height: 32)
            if showSuggestions {
                VStack(alignment: .leading, spacing: 4) {
                    LuskoWriterCaption(LuskoWriterStrings.appsSuggestedDetail)
                    ForEach(pendingSuggestions, id: \.bundleID) { suggestion in
                        HStack(spacing: 8) {
                            LuskoWriterAppIcon(pattern: suggestion.bundleID)
                            Text(suggestion.name).lineLimit(1)
                            Spacer(minLength: 8)
                            Button(LuskoWriterStrings.appsExclude) { set(.off, for: suggestion.bundleID) }.controlSize(.small)
                            Button(LuskoWriterStrings.appsDismiss) { dismiss(suggestion.bundleID) }.controlSize(.small)
                        }
                        .frame(minHeight: 26)
                    }
                }
                .padding(.leading, 28).padding(.bottom, 8)
            }
        }
        .padding(.leading, 8).padding(.trailing, 10)
        .background(LuskoWriterInk.warning.opacity(0.08))
    }

    // MARK: the inspector

    private func inspector(_ entry: LuskoWriterAppsEntry) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 9) {
                    LuskoWriterAppIcon(pattern: entry.pattern, size: 34)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.name).fontWeight(.semibold).lineLimit(2)
                        Text(entry.pattern)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    pair(LuskoWriterStrings.appsOrigin) { Text(entry.originText) }
                    if let badge = entry.badge {
                        pair(LuskoWriterStrings.appsColumnAccess) { LuskoWriterTag(title: badge.title) }
                        LuskoWriterCaption(badge.help)
                    }
                }
                if entry.isLocked { LuskoWriterCaption(LuskoWriterStrings.appsLockedHelp) }
                if let reason = entry.autoSwitchReason {
                    inspectorGroup {
                        HStack {
                            Text(LuskoWriterStrings.appsAutoSwitchedLabel).fontWeight(.semibold)
                            Spacer(minLength: 8)
                            Button(LuskoWriterStrings.appsResetAutoSwitch) { service.resetAutoSwitch(for: entry.pattern) }.controlSize(.small)
                        }
                        LuskoWriterCaption(reason)
                        LuskoWriterCaption(LuskoWriterStrings.appsAutoSwitchedHelp)
                    }
                }
                if entry.canChooseProfile {
                    pair(LuskoWriterStrings.appsColumnProfile) {
                        LuskoWriterProfilePicker(bundleID: entry.pattern, width: 128).id(entry.pattern)
                    }
                }
                if entry.chromium {
                    inspectorGroup {
                        HStack {
                            Text(LuskoWriterStrings.appsChromiumAccessibility)
                            Spacer(minLength: 8)
                            LuskoWriterSwitch(title: LuskoWriterStrings.appsChromiumAccessibility,
                                              isOn: Binding(get: { axOptIns[entry.pattern] ?? true },
                                                            set: { setChromiumAccessibility($0, for: entry.pattern) }))
                        }
                        LuskoWriterCaption(LuskoWriterStrings.appsChromiumAccessibilityHelp)
                    }
                }
                if entry.hasActions {
                    inspectorGroup {
                        if entry.canExclude {
                            Button(LuskoWriterStrings.appsExclude) { set(.off, for: entry.pattern) }.controlSize(.small)
                            LuskoWriterCaption(LuskoWriterStrings.appsExcludeHelp)
                        }
                        if entry.canReset {
                            Button(LuskoWriterStrings.appsReset) { remove(entry.pattern) }.controlSize(.small)
                        }
                        if entry.canRemove {
                            Button(LuskoWriterStrings.appsRemove, role: .destructive) { remove(entry.pattern); selection = nil }
                                .controlSize(.small)
                        }
                    }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func pair<Value: View>(_ title: String, @ViewBuilder value: () -> Value) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12)).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            value()
        }
        .frame(minHeight: 24)
    }

    private func inspectorGroup<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider().padding(.bottom, 6)
            content()
        }
    }

    // MARK: actions

    private func setChromiumAccessibility(_ on: Bool, for bundleID: String) {
        axOptIns[bundleID] = on
        UserDefaults.standard.set(axOptIns, forKey: LuskoWriterDefaults.axOptInKey)
    }

    private func dismiss(_ bundleID: String) {
        var dismissed = UserDefaults.standard.stringArray(forKey: LuskoWriterExclusions.dismissedKey) ?? []
        if !dismissed.contains(bundleID) { dismissed.append(bundleID) }
        UserDefaults.standard.set(dismissed, forKey: LuskoWriterExclusions.dismissedKey)
        rules = Self.stored()  // re-read so the view redraws without the suggestion
    }

    private func dismissAllSuggestions() {
        for suggestion in pendingSuggestions { dismiss(suggestion.bundleID) }
    }

    private func set(_ mode: LuskoWriterMode, for pattern: String) {
        // Lift the switch first: the downgrade sits on top of the rule, so even a pick that leaves the rule as it was must take effect.
        if service.capabilities.liftDowngrade(pattern) { service.objectWillChange.send() }
        guard let next = LuskoWriterAppRules.setting(mode, forPattern: pattern, in: rules) else { return }
        notice = nil
        write(next)
    }

    private func add(_ bundleID: String) {
        if LuskoWriterAppRules.isLocked(bundleID) {
            notice = LuskoWriterStrings.appsAddLockedRefused
            return
        }
        // A new app starts Off: the person added it to change it, and Off is the safe place to start.
        set(.off, for: bundleID)
        selection = bundleID
    }

    private func remove(_ pattern: String) {
        write(LuskoWriterAppRules.removing(pattern, from: rules))
    }

    private func write(_ next: [String: String]) {
        rules = next
        UserDefaults.standard.set(next, forKey: LuskoWriterDefaults.appRulesKey)
    }
}
