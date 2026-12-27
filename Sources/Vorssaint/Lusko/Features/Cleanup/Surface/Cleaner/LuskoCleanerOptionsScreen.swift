// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner's window, Options, one level: what the scan looks at, the folder and file-type rules, how Uninstall is reached,
// and what macOS allows. An entry the rules refuse stays on the screen with the reason beside it.

import AppKit
import SwiftUI

struct LuskoCleanerOptionsScreen: View {
    @EnvironmentObject private var settings: LuskoCleanerSettings
    @Environment(\.cleanerText) private var text

    var body: some View {
        let s = text.s
        let options = settings.options
        LuskoCleanerPage {
            LuskoCleanerTitle(name: s.options, symbol: "slider.horizontal.3")
        } top: {
            LuskoCleanerHeadline(s.optionsTitle)
        } content: {
            LuskoCleanerScroll(spacing: 0) {
                VStack(spacing: 0) {
                    LuskoCleanerSetting(title: s.lookFiles, detail: s.lookFilesText) {
                        LuskoCleanerSwitch(on: options.looksInFiles, label: s.lookFiles) { on in
                            settings.change(options: { $0.looksInFiles = on })
                        }
                    }
                    LuskoCleanerRule()
                    LuskoCleanerSetting(title: s.listScreenshots, detail: s.listScreenshotsText) { LuskoCleanerScreenshotAge() }
                }
                .cleanerCard()

                LuskoCleanerSection(title: s.rulesTitle, detail: s.rulesText).padding(.top, 20).padding(.bottom, 8)
                LuskoCleanerRulesEditor()

                LuskoCleanerSection(title: s.uninstall).padding(.top, 20).padding(.bottom, 8)
                VStack(spacing: 0) {
                    LuskoCleanerSetting(title: s.offerTrashed, detail: s.offerTrashedText) {
                        LuskoCleanerSwitch(on: options.offersTrashedApps, label: s.offerTrashed) { on in
                            settings.change(options: { $0.offersTrashedApps = on })
                        }
                    }
                    LuskoCleanerRule()
                    LuskoCleanerSetting(title: s.commandBar, detail: s.commandBarText) {
                        LuskoCleanerSwitch(on: options.inCommandBar, label: s.commandBar) { on in
                            settings.change(options: { $0.inCommandBar = on })
                        }
                    }
                }
                .cleanerCard()

                LuskoCleanerSection(title: s.macAllows).padding(.top, 20).padding(.bottom, 8)
                VStack(spacing: 0) {
                    access(s.fullDisk, settings.access.fullDisk ? s.fullDiskOK : s.fullDiskNeeded, settings.access.fullDisk, .fullDisk)
                    LuskoCleanerRule()
                    access(s.threeFolders, s.threeFoldersText, settings.access.folders, .folders)
                    LuskoCleanerRule()
                    access(s.notifications, s.notificationsText, settings.access.notifications, .notifications)
                }
                .cleanerCard()
            }
        }
    }

    private func access(_ name: String, _ line: String, _ allowed: Bool, _ ask: LuskoCleanerSettings.Ask) -> some View {
        LuskoCleanerSetting(title: name, detail: line) {
            if allowed {
                LuskoCleanerTag(title: text.s.tagAllowed, tone: .ok)
            } else {
                LuskoCleanerButton(text.s.allowAccess, size: .small) { settings.ask(ask) }
                    .accessibilityLabel("\(text.s.allowAccess), \(name)")
            }
        }
    }
}

// MARK: - Folder and file-type rules

private struct LuskoCleanerRulesEditor: View {
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var nav: LuskoCleanerNav
    @EnvironmentObject private var settings: LuskoCleanerSettings
    @Environment(\.cleanerText) private var text
    @Environment(\.cleanerGuests) private var guests
    /// Entries that were refused, and why, until they are dismissed.
    @State private var refused: [LuskoCleanerRuleList: [String: String]] = [:]

    var body: some View {
        let s = text.s
        VStack(alignment: .leading, spacing: 12) {
            VStack(spacing: 0) {
                pair(.lookIn, s.lookIn, .leaveOut, s.leaveOut)
                LuskoCleanerRule()
                pair(.onlyTypes, s.onlyTypes, .leaveTypes, s.leaveTypes)
                if store.rules != LuskoCleanerRules() {
                    LuskoCleanerRule()
                    LuskoCleanerLink(s.resetRules) { apply(LuskoCleanerRules(), widens: true); refused = [:] }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 18).padding(.vertical, 14)
                }
            }
            .cleanerCard()
            if nav.rulesWantScan {
                LuskoCleanerNote(symbol: "arrow.clockwise", sentence: s.rescan, tone: .warn) {
                    LuskoCleanerButton(s.scanAgain, size: .small) {
                        nav.scan(settings.scanned(guests.shown(text)), store: store)
                    }
                }
            }
        }
    }

    private func pair(_ first: LuskoCleanerRuleList, _ firstTitle: String,
                      _ second: LuskoCleanerRuleList, _ secondTitle: String) -> some View {
        HStack(alignment: .top, spacing: 0) {
            LuskoCleanerRuleColumn(list: first, title: firstTitle, refused: refused[first] ?? [:], add: { add($0, to: first) },
                                   remove: { remove($0, from: first) })
            Rectangle().fill(LuskoTheme.hairline).frame(width: 1)
            LuskoCleanerRuleColumn(list: second, title: secondTitle, refused: refused[second] ?? [:], add: { add($0, to: second) },
                                   remove: { remove($0, from: second) })
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// True when it was taken, so the field can be cleared; a refused one shows below with its reason.
    private func add(_ entry: String, to list: LuskoCleanerRuleList) {
        guard let rules = list.adding(entry, to: store.rules) else { return }
        apply(rules, widens: list.isInclude)
    }

    private func remove(_ entry: String, from list: LuskoCleanerRuleList) {
        if refused[list]?.removeValue(forKey: entry) != nil { return }
        apply(list.removing(entry, from: store.rules), widens: !list.isInclude)
    }

    private func apply(_ rules: LuskoCleanerRules, widens: Bool) {
        let before = store.rules
        let answer = store.setRules(rules)
        for list in LuskoCleanerRuleList.allCases {
            for entry in rules[keyPath: list.path] {
                if let why = answer[entry] { refused[list, default: [:]][entry] = why }
            }
        }
        // Leaving something out hides it at once. Looking in more places needs a scan, once there has been one.
        if widens, store.rules != before, store.jobs.values.contains(where: { $0.phase == .ready }) { nav.rulesWantScan = true }
    }
}

private struct LuskoCleanerRuleColumn: View {
    let list: LuskoCleanerRuleList
    let title: String
    let refused: [String: String]
    let add: (String) -> Void
    let remove: (String) -> Void
    @EnvironmentObject private var store: LuskoCleanerStore
    @Environment(\.cleanerText) private var text
    @State private var typed = ""

    var body: some View {
        let s = text.s
        let entries = store.rules[keyPath: list.path]
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: title).font(.system(size: 15, weight: .semibold)).foregroundStyle(LuskoTheme.ink).cleanerHeading()
                .padding(.bottom, 6)
            if entries.isEmpty, refused.isEmpty {
                Text(verbatim: s.nothingOut).font(.system(size: 14)).foregroundStyle(LuskoTheme.muted).frame(minHeight: 34)
            }
            ForEach(entries, id: \.self) { entry in
                row(entry, why: nil, canRemove: !list.isDefault(entry, in: store.rules))
            }
            ForEach(refused.keys.sorted(), id: \.self) { entry in row(entry, why: refused[entry], canRemove: true) }
            Spacer(minLength: 10)
            field
            if list.isFolders {
                LuskoCleanerLink(s.addFolder, size: 13) { choose() }.padding(.top, 9)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func row(_ entry: String, why: String?, canRemove: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                LuskoCleanerIcon(name: why != nil ? "exclamationmark.triangle" : list.isFolders ? (entry == "~" ? "house" : "folder") : "doc",
                                 size: 17)
                    .foregroundStyle(why == nil ? LuskoTheme.muted : LuskoTheme.bad)
                Text(verbatim: name(entry)).font(.system(size: 14)).foregroundStyle(LuskoTheme.ink)
                    .lineLimit(1).truncationMode(.middle).help(entry)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if canRemove {
                    LuskoCleanerRound(symbol: "xmark", label: text.fill(text.s.remove, name(entry))) { remove(entry) }
                        .padding(.trailing, -8)
                }
            }
            .frame(minHeight: 34)
            if let why {
                Text(verbatim: why).font(.system(size: 13)).foregroundStyle(LuskoTheme.bad)
                    .fixedSize(horizontal: false, vertical: true).padding(.leading, 28).padding(.bottom, 6)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func name(_ entry: String) -> String {
        entry == "~" && list.isFolders ? text.s.home : entry == "*" && !list.isFolders ? text.s.allTypes : entry
    }

    private var field: some View {
        HStack(spacing: 8) {
            TextField(title, text: $typed, prompt: Text(verbatim: list.isFolders ? "~/Movies/*" : "mov, *.zip").foregroundStyle(LuskoTheme.muted))
                .textFieldStyle(.plain).font(.system(size: 14)).foregroundStyle(LuskoTheme.ink).labelsHidden()
                .padding(.horizontal, 12).frame(height: 34)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(LuskoTheme.sunk))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(LuskoTheme.line, lineWidth: 1))
                .onSubmit(submit)
            LuskoCleanerButton(text.s.add, size: .small, action: submit)
                .disabled(typed.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityLabel("\(text.s.add), \(title)")
        }
    }

    private func submit() {
        // Several types at once: "mov, zip".
        for entry in list.isFolders ? [typed] : typed.components(separatedBy: ",") { add(entry) }
        typed = ""
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { add(LuskoCleanerFinder.short(url.path)) }
    }
}
