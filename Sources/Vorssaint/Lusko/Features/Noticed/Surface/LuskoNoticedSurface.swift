// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Lusko noticed: its one settings page and its menu panel section. APP-ONLY.

import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension LuskoNoticedFeature: LuskoSettingsSurface {
    @MainActor
    static func settingsView(instanceID: String) -> AnyView {
        AnyView(LuskoNoticedSettingsPage(model: LuskoNoticedService.shared.model)
            .onAppear { LuskoNoticedService.shared.sync() })
    }
}

extension LuskoNoticedFeature: LuskoPanelSurface {
    @MainActor
    static func panelBody(panelSectionID: String) -> AnyView {
        AnyView(LuskoNoticedPanel(model: LuskoNoticedService.shared.model))
    }
}

/// One suggestion and its three answers.
private struct LuskoNoticedRow: View {
    let model: LuskoNoticedModel
    let suggestion: LuskoNoticedSuggestion
    private let words = LuskoNoticedStrings.current

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch suggestion.offer {
            case .moveRule(let move):
                Text(words.rule(move)).font(.system(size: 13, weight: .medium)).foregroundStyle(LuskoTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(move.from + " → " + move.to)
            case .snippet(let text):
                Text(text).font(.system(size: 13, weight: .medium)).foregroundStyle(LuskoTheme.ink)
                    .lineLimit(2).truncationMode(.middle)
                    .help(text)
            }
            Text(words.count(suggestion)).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button(words.makeIt) { LuskoNoticedService.shared.make(suggestion) }
                    .buttonStyle(.borderedProminent)
                    .help(suggestion.source == .moved ? words.makeRuleHelp : words.makeHelp)
                Button(words.notNow) { model.notNow(suggestion.id) }.help(words.notNowHelp)
                Button(words.never) { model.never(suggestion.id) }.help(words.neverHelp)
            }
            .controlSize(.large)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }
}

/// "Move this file?", or why it could not be moved.
private struct LuskoNoticedWaitingRow: View {
    let model: LuskoNoticedModel
    let waiting: LuskoNoticedWaiting
    private let words = LuskoNoticedStrings.current

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(words.question(waiting)).font(.system(size: 13, weight: .medium)).foregroundStyle(LuskoTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .help(waiting.path + " → " + waiting.to)
            if let problem = waiting.problem {
                Text(words.problem(problem)).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Button(words.moveIt) { model.moveWaiting(waiting.id) }
                    .buttonStyle(.borderedProminent)
                    .help(words.moveItHelp)
                Button(words.leaveIt) { model.leave(waiting.id) }.help(words.leaveItHelp)
            }
            .controlSize(.large)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }
}

private struct LuskoNoticedMovedRow: View {
    let model: LuskoNoticedModel
    let moved: LuskoNoticedMoved
    private let words = LuskoNoticedStrings.current

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(words.moved(moved.op)).font(.system(size: 12.5)).foregroundStyle(LuskoTheme.ink)
                    .lineLimit(2).truncationMode(.middle)
                    .help((moved.op.from ?? "") + " → " + (moved.op.to ?? ""))
                if let problem = moved.problem {
                    Text(words.problem(problem)).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Button(words.undo) { model.undo(moved.id) }
                .controlSize(.large)
                .help(words.undoHelp)
        }
    }
}

private struct LuskoNoticedRuleRow: View {
    let model: LuskoNoticedModel
    let rule: LuskoNoticedMoveRule
    private let words = LuskoNoticedStrings.current

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(words.rule(rule.move)).font(.system(size: 13)).foregroundStyle(LuskoTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(rule.move.from + " → " + rule.move.to)
                Spacer(minLength: 8)
                Button {
                    model.removeRule(rule.id)
                    LuskoNoticedService.shared.sync()
                } label: {
                    Image(systemName: "minus.circle").font(.system(size: 16)).frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(words.removeRule)
                .accessibilityLabel(words.removeRule)
            }
            Picker(words.ruleMode, selection: Binding(get: { rule.auto }, set: { model.setAuto(rule.id, $0) })) {
                Text(words.askEachTime).tag(false)
                Text(words.moveOnItsOwn).tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.large)
            .disabled(rule.move.word == nil)
            .help(rule.move.word == nil ? words.alwaysAsks : words.ruleMode)
        }
    }
}

/// "You said Never three times. Stop watching?"
private struct LuskoNoticedStreakAsk: View {
    let model: LuskoNoticedModel
    let source: LuskoNoticedSource
    private let words = LuskoNoticedStrings.current

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(words.streak(source))
                .font(.system(size: 12.5)).foregroundStyle(LuskoTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button(words.streakOff) {
                    model.answerStreak(source, switchOff: true)
                    LuskoNoticedService.shared.sync()
                }
                Button(words.streakKeep) { model.answerStreak(source, switchOff: false) }
            }
            .controlSize(.large)
        }
    }
}

struct LuskoNoticedPanel: View {
    @ObservedObject var model: LuskoNoticedModel
    @AppStorage(LuskoNoticedDefaults.enabledKey) private var enabled = false
    private let words = LuskoNoticedStrings.current

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(model.ledger.sourcesToAskAbout, id: \.self) { LuskoNoticedStreakAsk(model: model, source: $0) }
            ForEach(model.book.waiting.suffix(3).reversed()) { LuskoNoticedWaitingRow(model: model, waiting: $0) }
            ForEach(model.ledger.suggestions.suffix(3).reversed()) { LuskoNoticedRow(model: model, suggestion: $0) }
            ForEach(model.book.moved.suffix(3).reversed()) { LuskoNoticedMovedRow(model: model, moved: $0) }
            if model.ledger.suggestions.isEmpty, model.book.waiting.isEmpty, model.book.moved.isEmpty {
                Text(enabled ? words.listEmpty : words.listOff)
                    .font(.system(size: 12)).foregroundStyle(LuskoTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(words.openSettings) { _ = LuskoNavRoute.openPage(forItemID: LuskoNoticedFeature.id) }
                .controlSize(.large)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct LuskoNoticedSettingsPage: View {
    @ObservedObject var model: LuskoNoticedModel
    @ObservedObject private var permissions = Permissions.shared
    @AppStorage(LuskoNoticedDefaults.enabledKey) private var enabled = false
    @AppStorage(LuskoNoticedDefaults.typedKey) private var typed = false
    @AppStorage(LuskoNoticedDefaults.copiedKey) private var copied = false
    @AppStorage(LuskoNoticedDefaults.movedKey) private var moved = false
    @State private var folders = LuskoNoticedDefaults.fromFolders()
    @State private var apps = LuskoNoticedDefaults.excludedApps()
    @State private var confirmingForget = false

    private let words = LuskoNoticedStrings.current

    var body: some View {
        Form {
            Section {
                toggle(words.masterToggle, words.masterDetail, $enabled)
            }
            Section {
                toggle(words.typedToggle, words.typedDetail, $typed)
                if enabled, typed, !permissions.accessibility {
                    PermissionRow(kind: .accessibility)
                }
                toggle(words.copiedToggle, words.copiedDetail, $copied)
                toggle(words.movedToggle, words.movedDetail, $moved)
            } header: {
                Text(words.sourcesHeader)
            }
            .disabled(!enabled)
            Section {
                ForEach(model.ledger.sourcesToAskAbout, id: \.self) { LuskoNoticedStreakAsk(model: model, source: $0) }
                ForEach(model.book.waiting.reversed()) { LuskoNoticedWaitingRow(model: model, waiting: $0) }
                if model.ledger.suggestions.isEmpty, model.book.waiting.isEmpty {
                    Text(enabled && (typed || copied || moved) ? words.listEmpty : words.listOff)
                        .font(.system(size: 13)).foregroundStyle(LuskoTheme.muted)
                }
                ForEach(model.ledger.suggestions.reversed()) { LuskoNoticedRow(model: model, suggestion: $0) }
            } header: {
                Text(words.listHeader)
            }
            files
            held
            excluded
        }
        .formStyle(.mixer)
        .onChange(of: enabled) { changed(on: enabled) }
        .onChange(of: typed) { changed(on: typed) }
        .onChange(of: copied) { changed(on: copied) }
        .onChange(of: moved) { changed(on: moved) }
    }

    private func changed(on: Bool) {
        if on { Notifier.requestPermission() }
        LuskoNoticedService.shared.sync()
    }

    private func toggle(_ title: String, _ detail: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13)).foregroundStyle(LuskoTheme.ink)
                Text(detail).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var files: some View {
        if !model.book.rules.isEmpty {
            Section {
                ForEach(model.book.rules) { LuskoNoticedRuleRow(model: model, rule: $0) }
            } header: {
                Text(words.rulesHeader)
            } footer: {
                Text(words.rulesDetail)
            }
        }
        if !model.book.moved.isEmpty {
            Section {
                ForEach(model.book.moved.reversed()) { LuskoNoticedMovedRow(model: model, moved: $0) }
            } header: {
                Text(words.movedHeader)
            }
        }
        if moved {
            Section {
                ForEach(folders, id: \.self) { folder in
                    let remove = words.removeAppFormat.replacingOccurrences(of: "%@", with: folder)
                    HStack {
                        Text(folder).font(.system(size: 13)).foregroundStyle(LuskoTheme.ink)
                        Spacer(minLength: 8)
                        Button {
                            storeFolders(folders.filter { $0 != folder })
                        } label: {
                            Image(systemName: "minus.circle").font(.system(size: 16)).frame(width: 34, height: 34)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(remove)
                        .accessibilityLabel(remove)
                    }
                }
                Button(words.addFolder, action: addFolder).controlSize(.large)
            } header: {
                Text(words.foldersHeader)
            }
            .disabled(!enabled)
        }
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.beginOnKeyWindow { response in
            guard response == .OK else { return }
            let added = panel.urls.map { ($0.path as NSString).abbreviatingWithTildeInPath }
                .filter { !folders.contains($0) && LuskoRuleSafety.refusedReason(forFolder: $0) == nil }
            storeFolders(folders + added)
        }
    }

    private func storeFolders(_ list: [String]) {
        folders = list
        UserDefaults.standard.set(list, forKey: LuskoNoticedDefaults.fromFoldersKey)
        LuskoNoticedService.shared.sync()
    }

    private var held: some View {
        Section {
            number(words.heldSuggestionsFormat, model.ledger.suggestions.count)
            number(words.heldCountingFormat, model.ledger.counting.count)
            number(words.heldNeverFormat, model.ledger.never.count)
            Button(words.forget) { confirmingForget = true }
                .controlSize(.large)
                .confirmationDialog(words.forgetQuestion, isPresented: $confirmingForget) {
                    Button(words.forget, role: .destructive) { model.forgetEverything() }
                    Button(words.cancel, role: .cancel) {}
                } message: {
                    Text(words.forgetMessage)
                }
        } header: {
            Text(words.heldHeader)
        } footer: {
            Text(words.heldDetail)
        }
    }

    private func number(_ format: String, _ value: Int) -> some View {
        Text(format.replacingOccurrences(of: "%@", with: String(value)))
            .font(.system(size: 13).monospacedDigit()).foregroundStyle(LuskoTheme.ink)
    }

    private var excluded: some View {
        Section {
            ForEach(apps, id: \.self) { bundleID in
                let name = appName(bundleID)
                let remove = words.removeAppFormat.replacingOccurrences(of: "%@", with: name)
                HStack {
                    Text(name).font(.system(size: 13)).foregroundStyle(LuskoTheme.ink)
                    Spacer(minLength: 8)
                    Button {
                        store(apps.filter { $0 != bundleID })
                    } label: {
                        Image(systemName: "minus.circle").font(.system(size: 16)).frame(width: 34, height: 34)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(remove)
                    .accessibilityLabel(remove)
                }
            }
            Button(words.addApp, action: addApp).controlSize(.large)
        } header: {
            Text(words.appsHeader)
        } footer: {
            Text(words.appsDetail)
        }
    }

    private func appName(_ bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: url.path)
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        panel.beginOnKeyWindow { response in
            guard response == .OK else { return }
            let added = panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }.filter { !apps.contains($0) }
            store(apps + added)
        }
    }

    private func store(_ list: [String]) {
        apps = list
        UserDefaults.standard.set(list, forKey: LuskoNoticedDefaults.excludedAppsKey)
    }
}
