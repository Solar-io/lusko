// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Strike window's title bar and its Today page (Lusko app windows, docs/design/apps, "Strike"). APP-ONLY, PRESENTATIONAL.
//
// Strike works inside other apps, so its window is a record and a control panel, not an editor. What you see first is today's fixes set
// like a proof: the struck word, then what it became, a solid strike for spelling and grammar and a dashed one for a sentence rewrite.
// Beside the record, how Strike acts in each app and the shortcuts, so "why did it change that in Mail" and "turn it off in Mail" are in
// one place. The record is `LuskoWriterToday` (pure, tested), held in memory by the service under the last fix's rules (§9).
//
// There is no Undo button here, on purpose, as on the Overview: Undo needs the app the fix was made in to be in front, and with this window
// in front it never is. The newest fix says where its Undo lives instead.

import AppKit
import SwiftUI

enum LuskoWriterTitleBarMetrics {
    static let height: CGFloat = 52
    /// Room for the traffic lights.
    static let lightsInset: CGFloat = 84
    static let sideWidth: CGFloat = 300
}

// MARK: - Title bar

/// In the transparent title bar, beside the traffic lights: the app's tile and name, then the state, Pause, the master switch and the gear
/// that brings up Strike's settings on its page in Lusko's window.
struct LuskoWriterTitleBar: View {
    let model: LuskoWriterPanelModel
    @Binding var enabled: Bool
    let togglePause: () -> Void
    let openSettings: () -> Void
    @State private var gearHovering = false

    var body: some View {
        HStack(spacing: 10) {
            LuskoAppTile(symbolName: "text.badge.checkmark")
            Text(LuskoWriterStrings.title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(LuskoTheme.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 12)
            if model.showsPause {
                Button(model.pauseTitle, action: togglePause)
                    .buttonStyle(LuskoWriterPillStyle())
                    .accessibilityIdentifier("strike.titlebar.pause")
            }
            Toggle(isOn: $enabled) {
                Text(model.headline)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(model.tone == .needsAccess ? LuskoTheme.warn : LuskoTheme.ink)
                    .lineLimit(1)
            }
            .toggleStyle(LuskoSwitchStyle())
            .fixedSize()
            .help(LuskoWriterStrings.masterToggle)
            .accessibilityLabel(LuskoWriterStrings.masterToggle)
            .accessibilityIdentifier("strike.titlebar.switch")
            Button(action: openSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(gearHovering ? LuskoTheme.ink : LuskoTheme.muted)
                    .frame(width: 28, height: 26)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(gearHovering ? LuskoTheme.well : Color.clear))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { gearHovering = $0 }
            .help(LuskoWriterStrings.todaySettings)
            .accessibilityLabel(LuskoWriterStrings.todaySettings)
            .accessibilityIdentifier("strike.titlebar.settings")
        }
        .padding(.leading, LuskoWriterTitleBarMetrics.lightsInset)
        .padding(.trailing, 16)
        .frame(height: LuskoWriterTitleBarMetrics.height)
    }
}

/// A small pill button on the window's ground: Pause, Keep my spelling.
struct LuskoWriterPillStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        LuskoWriterPill(configuration: configuration)
    }

    private struct LuskoWriterPill: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(LuskoTheme.ink)
                .lineLimit(1)
                .padding(.horizontal, 11)
                .frame(height: 26)
                .background(Capsule(style: .continuous).fill(configuration.isPressed || hovering ? LuskoTheme.well : LuskoTheme.surface))
                .overlay(Capsule(style: .continuous).strokeBorder(LuskoTheme.line, lineWidth: 1))
                .opacity(isEnabled ? 1 : 0.5)
                .contentShape(Capsule(style: .continuous))
                .onHover { hovering = $0 }
        }
    }
}

// MARK: - Today

struct LuskoWriterTodayPage: View {
    @ObservedObject private var service = LuskoWriterService.shared
    let model: LuskoWriterPanelModel
    let togglePause: () -> Void
    let openPage: (LuskoWriterPage) -> Void

    var body: some View {
        let today = service.today.asOf(Date())
        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    counts(today)
                    if model.tone != .on { stateCard.padding(.top, 16) }
                    if let notice = service.panelNotice { LuskoWriterCaption(notice).padding(.top, 12) }
                    if let card = model.hostTypingCard { LuskoWriterHostTypingCard(card: card).padding(.top, 16) }
                    record(today)
                }
                .padding(.horizontal, 26)
                .padding(.top, 6)
                .padding(.bottom, 22)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            LuskoWriterTodaySide(today: today, model: model, openPage: openPage)
                .frame(width: LuskoWriterTitleBarMetrics.sideWidth)
        }
        .accessibilityIdentifier("strike.today")
    }

    // MARK: the three numbers

    private func counts(_ today: LuskoWriterToday) -> some View {
        HStack(alignment: .bottom, spacing: 34) {
            count(today.fixes, LuskoWriterStrings.todayFixes(today.fixes))
            count(today.undone, LuskoWriterStrings.todayUndone)
            count(today.rewrites, LuskoWriterStrings.todayRewrites(today.rewrites))
            Spacer(minLength: 12)
            Text(LuskoWriterStrings.todayPrivacy)
                .font(.system(size: 12.5))
                .lineSpacing(3)
                .multilineTextAlignment(.trailing)
                .foregroundStyle(LuskoTheme.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 16)
        .overlay(alignment: .bottom) { Rectangle().fill(LuskoTheme.line).frame(height: 1) }
    }

    private func count(_ value: Int, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value.formatted())
                .font(.system(size: 36, weight: .light))
                .tracking(-0.9)
                .monospacedDigit()
                .foregroundStyle(LuskoTheme.ink)
            Text(label).font(.system(size: 12)).foregroundStyle(LuskoTheme.muted)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: off, paused, needs Accessibility

    private var stateCard: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: model.tone.symbol)
                .font(.system(size: 18))
                .foregroundStyle(model.tone == .needsAccess ? LuskoTheme.warn : LuskoTheme.muted)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(model.headline).font(.system(size: 14, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                if let detail = model.overviewDetail {
                    Text(detail).font(.system(size: 12.5)).foregroundStyle(LuskoTheme.ink2).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if model.tone == .needsAccess {
                Button(LuskoWriterStrings.openSystemSettings) { Permissions.shared.openAccessibilitySettings() }
                    .buttonStyle(.luskoProminent)
            } else if model.tone == .paused {
                Button(model.pauseTitle, action: togglePause).buttonStyle(LuskoWriterPillStyle())
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .luskoCardBackground(radius: 12, fill: model.tone == .needsAccess ? LuskoTheme.warn.opacity(0.08) : LuskoTheme.surface)
        .accessibilityIdentifier("strike.today.state")
    }

    // MARK: the record

    @ViewBuilder
    private func record(_ today: LuskoWriterToday) -> some View {
        Text(LuskoWriterStrings.today.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(LuskoTheme.muted)
            .padding(.top, 18)
            .padding(.bottom, 2)
            .accessibilityLabel(LuskoWriterStrings.today)
            .accessibilityAddTraits(.isHeader)
        if today.records.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(LuskoWriterStrings.todayEmpty).font(.system(size: 18)).foregroundStyle(LuskoTheme.ink)
                Text(LuskoWriterStrings.todayEmptyDetail).font(.system(size: 12.5)).foregroundStyle(LuskoTheme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 14)
            .accessibilityIdentifier("strike.today.empty")
        } else {
            ForEach(Array(today.records.enumerated()), id: \.element.id) { index, record in
                LuskoWriterProofRow(record: record, undoHint: undoHint(record, newest: index == 0))
            }
        }
        if let forgotten = today.forgottenAt {
            LuskoWriterCaption(LuskoWriterStrings.todayForgotten(forgotten.formatted(date: .omitted, time: .shortened))).padding(.top, 12)
        }
        Text(LuskoWriterStrings.todayMemory)
            .font(.system(size: 11.5))
            .foregroundStyle(LuskoTheme.muted)
            .padding(.top, 12)
    }

    /// Only the newest fix can be undone, in its own app, while Strike still holds its undo.
    private func undoHint(_ record: LuskoWriterFixRecord, newest: Bool) -> String? {
        guard newest, !record.undone, let last = service.lastFix, last.bundleID == record.bundleID else { return nil }
        return LuskoWriterStrings.todayUndoHint(InstalledApps.name(for: record.bundleID))
    }
}

/// One fix, set like a proof: where and when, then the line with the struck word and what it became.
struct LuskoWriterProofRow: View {
    @ObservedObject private var service = LuskoWriterService.shared
    let record: LuskoWriterFixRecord
    let undoHint: String?

    private var appName: String { InstalledApps.name(for: record.bundleID) }

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    LuskoWriterAppIcon(pattern: record.bundleID, size: 16)
                    Text(source).font(.system(size: 12)).foregroundStyle(LuskoTheme.muted).lineLimit(1)
                }
                LuskoWriterProofText(proof: record.proof, rewrite: record.isRewrite, undone: record.undone)
                    .font(.system(size: 18))
                    .lineSpacing(5)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(record.proof.spoken)
                if let undoHint {
                    Text(undoHint).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted)
                }
            }
            actions
        }
        .padding(.vertical, 14)
        .overlay(alignment: .bottom) { Rectangle().fill(LuskoTheme.line).frame(height: 1) }
        .accessibilityElement(children: .contain)
    }

    private var source: String {
        let time = record.at.formatted(date: .omitted, time: .shortened)
        return [appName, time, record.kind].compactMap { $0 }.joined(separator: " \u{00B7} ")
    }

    @ViewBuilder
    private var actions: some View {
        let _ = service.dictionaryRevision
        HStack(spacing: 8) {
            if record.undone {
                LuskoWriterOutlineTag(text: LuskoWriterStrings.todayYouUndid, color: LuskoTheme.muted)
            } else if record.isRewrite {
                LuskoWriterOutlineTag(text: LuskoWriterStrings.todayRewriteTag, color: LuskoTheme.accentInk)
            }
            if !record.isRewrite { keepSpelling }
        }
        .fixedSize()
    }

    /// "Keep my spelling": the word as typed goes into the dictionary, so Strike leaves it alone next time.
    @ViewBuilder
    private var keepSpelling: some View {
        let dictionary = service.dictionary.snapshot
        let words = LuskoWriterDictionaryOffer.candidates(changedWords: record.changedWords, dictionary: dictionary)
        if words.count == 1, let word = words.first {
            Button(LuskoWriterStrings.todayKeepSpelling) { _ = service.addToDictionary(word) }
                .buttonStyle(LuskoWriterPillStyle())
                .help(LuskoWriterStrings.todayKeepSpellingHelp(word))
                .accessibilityLabel(LuskoWriterStrings.todayKeepSpellingHelp(word))
        } else if words.count > 1 {
            Menu {
                ForEach(words, id: \.self) { word in
                    Button(LuskoWriterStrings.panelAddWord(word)) { _ = service.addToDictionary(word) }
                }
            } label: {
                Text(LuskoWriterStrings.todayKeepSpelling)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .buttonStyle(LuskoWriterPillStyle())
            .fixedSize()
        } else if let kept = record.changedWords.first(where: { dictionary.contains($0) }) {
            Label(LuskoWriterStrings.todayKept(kept), systemImage: "checkmark")
                .font(.system(size: 11.5))
                .foregroundStyle(LuskoTheme.ok)
                .lineLimit(1)
        }
    }
}

/// The proof line itself: kept words in ink, the struck word muted under Strike's red line (dashed for a rewrite), the new word in
/// semibold over an amber rule.
struct LuskoWriterProofText: View {
    let proof: LuskoWriterProofLine
    let rewrite: Bool
    let undone: Bool

    var body: some View {
        proof.pieces.indices.reduce(Text("")) { line, index in
            line + piece(index)
        }
        .foregroundStyle(undone ? LuskoTheme.ink2 : LuskoTheme.ink)
    }

    private func piece(_ index: Int) -> Text {
        switch proof.pieces[index] {
        case .kept(let text):
            return Text(text)
        case .struck(let text):
            let struck = Text(text)
                .foregroundStyle(LuskoTheme.muted)
                .strikethrough(true, pattern: rewrite ? .dash : .solid, color: LuskoWriterInk.strike)
            return needsSpace(after: index) ? struck + Text(" ") : struck
        case .added(let text):
            return Text(text)
                .fontWeight(.semibold)
                .underline(true, color: undone ? LuskoTheme.line : LuskoTheme.accent)
        }
    }

    /// A word replaced by a word reads "arround around"; a mark added after a struck one needs no gap.
    private func needsSpace(after index: Int) -> Bool {
        guard index + 1 < proof.pieces.count, case .added(let next) = proof.pieces[index + 1],
              case .struck(let this) = proof.pieces[index] else { return false }
        let wordy: (String) -> Bool = { $0.unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) } }
        return wordy(this) && wordy(next)
    }
}

/// A status in a thin outline: short capitals, the colour on the text and border only (the style guide, section 6).
struct LuskoWriterOutlineTag: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
            .tracking(0.5)
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .frame(height: 18)
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(color, lineWidth: 1))
            .accessibilityLabel(text)
    }
}

// MARK: - beside the record

/// How Strike acts in each app, and the shortcuts and spelling. Each line opens the section of Strike's settings page that changes it.
struct LuskoWriterTodaySide: View {
    @ObservedObject private var service = LuskoWriterService.shared
    let today: LuskoWriterToday
    let model: LuskoWriterPanelModel
    let openPage: (LuskoWriterPage) -> Void

    private static let ownBundleID = Bundle.main.bundleIdentifier ?? ""

    var body: some View {
        let all = entries
        let shown = LuskoWriterTodayApps.pick(all, first: firstApps)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                heading(LuskoWriterStrings.todayAppsHeader)
                ForEach(shown) { entry in appRow(entry) }
                if all.count > shown.count {
                    Button(LuskoWriterStrings.todayAllApps(all.count)) { openPage(.apps) }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LuskoTheme.accentInk)
                        .padding(.top, 10)
                        .accessibilityIdentifier("strike.today.allApps")
                }
                heading(LuskoWriterStrings.todayShortcutsHeader).padding(.top, 20)
                shortcuts
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 18)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(LuskoTheme.sunk)
        .overlay(alignment: .leading) { Rectangle().fill(LuskoTheme.line).frame(width: 1) }
        .accessibilityIdentifier("strike.today.side")
    }

    private func heading(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(LuskoTheme.muted)
            .padding(.bottom, 6)
            .accessibilityLabel(text)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: apps

    /// The app the person was last in, then the apps fixed today, newest first.
    private var firstApps: [String] {
        var ids = [String]()
        if let app = service.externalApp { ids.append(app.bundleID) }
        for record in today.records where !ids.contains(record.bundleID) { ids.append(record.bundleID) }
        return ids
    }

    /// The Apps page's rows, with the apps above listed even when no rule names them.
    private var entries: [LuskoWriterAppsEntry] {
        let _ = service.capabilityRevision
        let stored = (UserDefaults.standard.dictionary(forKey: LuskoWriterDefaults.appRulesKey) as? [String: String]) ?? [:]
        let rows = LuskoWriterAppRules.rows(userRules: LuskoWriterAppRules.parseUserRules(stored), ownBundleID: Self.ownBundleID,
                                            autoSwitched: service.capabilities.downgradedBundleIDs,
                                            globalDefault: LuskoWriterSettings.load().defaultMode,
                                            listed: firstApps.filter { $0 != Self.ownBundleID })
        return LuskoWriterAppsModel.entries(
            rows: rows, name: { InstalledApps.name(for: $0) },
            status: { row in
                guard !row.pattern.hasSuffix("*"), !row.isLocked else { return LuskoWriterAppStatus(badge: nil, autoSwitchReason: nil) }
                return LuskoWriterAppStatus.status(for: service.capabilities.capability(for: row.pattern))
            },
            chromium: { _ in false })
    }

    private func appRow(_ entry: LuskoWriterAppsEntry) -> some View {
        HStack(spacing: 10) {
            LuskoWriterAppIcon(pattern: entry.pattern, size: 20)
            Text(entry.name).font(.system(size: 13)).foregroundStyle(LuskoTheme.ink).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 8)
            mode(entry)
        }
        .frame(height: 38)
        .overlay(alignment: .bottom) { Rectangle().fill(LuskoTheme.line).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func mode(_ entry: LuskoWriterAppsEntry) -> some View {
        switch entry.modeControl {
        case .locked:
            Label(LuskoWriterStrings.appsLocked, systemImage: "lock")
                .font(.system(size: 12))
                .foregroundStyle(LuskoTheme.muted)
                .help(LuskoWriterStrings.appsLockedHelp)
        case .switchedManual:
            Menu {
                Button(LuskoWriterStrings.appsResetAutoSwitchItem) { service.resetAutoSwitch(for: entry.pattern) }
                Divider()
                ForEach(entry.switchedModes, id: \.rawValue) { choice in
                    Button { service.setMode(choice, for: entry.pattern) } label: { Text(choice.title) }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(LuskoWriterStrings.modeManualAuto).font(.system(size: 12))
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 8.5, weight: .semibold))
                }
                .foregroundStyle(LuskoTheme.ink2)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help([entry.autoSwitchReason, LuskoWriterStrings.appsAutoSwitchedHelp].compactMap { $0 }.joined(separator: "\n"))
            .accessibilityLabel("\(entry.name): \(LuskoWriterStrings.modeManualAuto)")
        case .picker(let modes):
            Menu {
                ForEach(modes, id: \.rawValue) { choice in
                    Button {
                        service.setMode(choice, for: entry.pattern)
                    } label: {
                        if choice == entry.mode { Label(choice.title, systemImage: "checkmark") } else { Text(choice.title) }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(entry.mode.title).font(.system(size: 12))
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 8.5, weight: .semibold))
                }
                .foregroundStyle(entry.mode == .off ? LuskoTheme.muted : LuskoTheme.ink2)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("\(entry.name): \(entry.mode.title)")
        }
    }

    // MARK: shortcuts and spelling

    @ViewBuilder
    private var shortcuts: some View {
        let settings = LuskoWriterSettings.load()
        let _ = service.dictionaryRevision
        line(LuskoWriterStrings.todayFixSelection, page: .behavior) { keys(settings.hotkeyBindings[.fix] ?? .none) }
        line(LuskoWriterStrings.todayRewriteSelection, page: .behavior) { keys(settings.hotkeyBindings[.rewrite] ?? .none) }
        line(LuskoWriterStrings.dialectLabel, page: .behavior) {
            Text(settings.dialect == .enGB ? LuskoWriterStrings.dialectGB : LuskoWriterStrings.dialectUS)
                .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
        }
        line(LuskoWriterStrings.todayDictionary, page: .dictionary) {
            Text(LuskoWriterStrings.todayWords(service.dictionary.snapshot.words.count))
                .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
        }
        modelLine
    }

    /// The model is chosen in Lusko settings, AI Models. This row shows whether Strike has one and opens that page.
    private var modelLine: some View {
        Button { LuskoAIModelsRoute.open() } label: {
            HStack(spacing: 8) {
                Text(LuskoWriterStrings.modelHeader).font(.system(size: 12.5)).foregroundStyle(LuskoTheme.muted).lineLimit(1)
                Spacer(minLength: 8)
                if service.modelState.isReady {
                    LuskoWriterOutlineTag(text: LuskoWriterStrings.todayModelOnMac, color: LuskoTheme.ok)
                } else {
                    Text(LuskoWriterStrings.todayModelRulesOnly).font(.system(size: 12.5)).foregroundStyle(LuskoTheme.ink2)
                }
            }
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { Rectangle().fill(LuskoTheme.line).frame(height: 1) }
        .help(LuskoAIModelLine.place)
    }

    private func line<Value: View>(_ title: String, page: LuskoWriterPage, @ViewBuilder value: () -> Value) -> some View {
        Button { openPage(page) } label: {
            HStack(spacing: 8) {
                Text(title).font(.system(size: 12.5)).foregroundStyle(LuskoTheme.muted).lineLimit(1)
                Spacer(minLength: 8)
                value()
            }
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { Rectangle().fill(LuskoTheme.line).frame(height: 1) }
        .help(page.title)
    }

    @ViewBuilder
    private func keys(_ binding: LuskoWriterHotkeyBinding) -> some View {
        let caps = Self.caps(binding)
        if caps.isEmpty {
            Text(LuskoWriterStrings.todayNoShortcut).font(.system(size: 12.5)).foregroundStyle(LuskoTheme.ink2)
        } else {
            HStack(spacing: 4) {
                ForEach(Array(caps.enumerated()), id: \.offset) { _, cap in
                    Text(cap)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(LuskoTheme.ink2)
                        .frame(minWidth: 20, minHeight: 20)
                        .padding(.horizontal, cap.count > 1 ? 4 : 0)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(LuskoTheme.surface))
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(LuskoTheme.line, lineWidth: 1))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(LuskoWriterOfferPreview.keyName(binding))
        }
    }

    static func caps(_ binding: LuskoWriterHotkeyBinding) -> [String] {
        switch binding {
        case .none: return []
        case .chord(let shortcut): return shortcut.keyCaps
        case .doubleTap: return (binding.doubleTapGlyph ?? "").split(separator: " ").map(String.init)
        }
    }
}
