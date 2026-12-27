// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Startup: how many things start with this Mac, and a switch for each one that is yours. What belongs to a missing app
// comes first, what only an administrator or System Settings can change comes last and has no switch.

import SwiftUI

struct LuskoStartupScreen: View {
    @StateObject private var model = LuskoStartupModel()
    @Environment(\.cleanerText) private var text

    var body: some View {
        LuskoCleanerPage {
            LuskoCleanerTitle(name: text.s.startup, symbol: "power")
        } top: {
            if model.isLoaded {
                LuskoCleanerHeadline(model.starting == 0 ? text.a.startsNone : text.counted(text.a.starts, model.starting))
                LuskoCleanerPara(text.a.startupPara)
            }
        } tools: {
            LuskoCleanerButton(text.a.openLoginItems, size: .small, action: Self.openLoginItems)
        } content: {
            if model.isLoaded {
                LuskoCleanerScroll(spacing: 22) {
                    let parts = LuskoStartup.sections(model.rows)
                    ForEach(parts.filter { $0.section != .locked }) { part($0.section, $0.rows) }
                    loginApps
                    ForEach(parts.filter { $0.section == .locked }) { part($0.section, $0.rows) }
                    LuskoCleanerFine(text.a.limitNote).padding(.horizontal, 2)
                }
            } else {
                HStack(spacing: 10) {
                    LuskoCleanerSpinner(side: 16)
                    Text(verbatim: text.s.lookingNow).font(.system(size: 14)).foregroundStyle(LuskoTheme.ink2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).padding(.bottom, 60)
            }
        }
        .onAppear { model.refresh() }
        // Something may have changed in System Settings.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.refresh() }
    }

    static func openLoginItems() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") { NSWorkspace.shared.open(url) }
    }

    // MARK: Jobs

    private func part(_ section: LuskoStartup.Section, _ rows: [LuskoStartupRow]) -> some View {
        let title: String, note: String?
        switch section {
        case .gone: (title, note) = (text.a.gone, text.a.goneNote)
        case .login: (title, note) = (text.a.atLogin, nil)
        case .needed: (title, note) = (text.a.whenNeeded, nil)
        case .locked: (title, note) = (text.a.locked, text.a.lockedNote)
        }
        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                LuskoCleanerSection(title: title, detail: text.number(rows.count))
                if let note { LuskoCleanerFine(note).padding(.horizontal, 2) }
            }
            LuskoCleanerRows(data: rows) { row in
                LuskoStartupRowView(row: row, busy: model.busy.contains(row.id), error: model.errors[row.id]) { model.turn($0, row) }
            }
        }
    }

    // MARK: Apps

    @ViewBuilder
    private var loginApps: some View {
        let apps = model.loginApps
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                LuskoCleanerSection(title: text.a.loginApps, detail: apps.isEmpty ? nil : text.number(apps.count))
                if !apps.isEmpty { LuskoCleanerFine(text.a.loginNote).padding(.horizontal, 2) }
            }
            if !apps.isEmpty {
                LuskoCleanerRows(data: apps) { app in
                    LuskoStartupLine(icon: app.path, symbol: "macwindow", title: app.name,
                                     detail: app.helper.map { text.pair(text.a.login, $0) } ?? text.a.login, path: app.path) { EmptyView() }
                }
            }
            switch model.told {
            case .notAsked:
                LuskoCleanerNote(symbol: "lock", sentence: text.a.loginAsk) {
                    LuskoCleanerButton(text.a.loginShow, size: .small) { model.ask(prompting: true) }
                }
            case .asking:
                HStack(spacing: 10) {
                    LuskoCleanerSpinner(side: 14)
                    LuskoCleanerFine(text.s.lookingNow)
                }
                .padding(.horizontal, 2)
            case .denied:
                LuskoCleanerNote(symbol: "lock", sentence: text.a.loginDenied) {
                    LuskoCleanerButton(text.a.openAutomation, size: .small) { Permissions.shared.openAutomationSettings() }
                }
            case .apps: if apps.isEmpty { LuskoCleanerFine(text.a.loginNone).padding(.horizontal, 2) }
            }
        }
    }
}

// MARK: - Rows

/// An icon, a name, a line under it, the way to its file, and what stands at the end.
private struct LuskoStartupLine<End: View>: View {
    /// The bundle whose icon to show; without one, `symbol`.
    let icon: String?
    let symbol: String
    let title: String
    let detail: String
    let path: String
    var faded = false
    @ViewBuilder let end: () -> End
    @Environment(\.cleanerText) private var text

    var body: some View {
        HStack(spacing: 13) {
            Group {
                if let icon {
                    Image(nsImage: LuskoAppIcons.icon(icon)).resizable().interpolation(.high).frame(width: 34, height: 34)
                } else {
                    LuskoCleanerIcon(name: symbol, size: 17).foregroundStyle(LuskoTheme.muted).frame(width: 34, height: 34)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(LuskoTheme.sunk))
                }
            }
            .opacity(faded ? 0.55 : 1).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title).font(.system(size: 14, weight: .medium)).foregroundStyle(faded ? LuskoTheme.ink2 : LuskoTheme.ink)
                    .lineLimit(1).truncationMode(.middle)
                Text(verbatim: detail).font(.system(size: 12.5)).foregroundStyle(LuskoTheme.muted).lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(path)
            .accessibilityElement(children: .combine)
            LuskoCleanerRound(symbol: "folder", label: text.s.showInFinder) { LuskoCleanerFinder.show(path) }
            end()
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .frame(minHeight: 56)
    }
}

private struct LuskoStartupRowView: View {
    let row: LuskoStartupRow
    let busy: Bool
    let error: String?
    let turn: (Bool) -> Void
    @Environment(\.cleanerText) private var text

    private var when: String {
        switch row.when {
        case .always: return text.a.always
        case .login: return text.a.login
        case .needed: return text.a.needed
        }
    }

    /// The app's bundle, when the program is inside one that is still there.
    private var bundle: String? {
        [row.item.program, row.item.plistPath].compactMap { $0 }
            .compactMap(LuskoProcessOriginClassifier.bundleContaining).first { FileManager.default.fileExists(atPath: $0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            LuskoStartupLine(icon: bundle, symbol: row.item.programMissing ? "questionmark.app" : "gearshape", title: row.title,
                             detail: text.pair(when, row.item.label), path: row.item.plistPath, faded: !row.isOn) {
                if row.item.isRunning, row.isOn { LuskoCleanerTag(title: text.a.running, tone: .ok) }
                if !row.canSwitch {
                    if !row.isOn { LuskoCleanerTag(title: text.a.off, tone: .muted) }
                } else if busy {
                    LuskoCleanerSpinner(side: 18).frame(width: 46, height: 28)
                } else {
                    LuskoCleanerSwitch(on: row.isOn, label: "\(row.title), \(when)", toggle: turn)
                }
            }
            if let error {
                Text(verbatim: text.fill(text.a.couldNot, error)).font(.system(size: 13)).foregroundStyle(LuskoTheme.bad)
                    .fixedSize(horizontal: false, vertical: true).padding(.leading, 61).padding(.trailing, 14).padding(.bottom, 10)
            }
        }
    }
}
