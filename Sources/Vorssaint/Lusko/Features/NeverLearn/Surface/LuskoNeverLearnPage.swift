// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Lusko settings › Never learn from these apps (docs/plans/app-exclusions.md, "Settings page"). One page, changed in place and at once; the
// only things that open over it are the app picker the other app lists use and the question before deleting. APP-ONLY: the list and its rule
// are `LuskoNeverLearn`'s, what is saved is `LuskoNeverLearnSaved`'s.
//
// Top to bottom: what the page promises; the person's apps, with Add app; the password managers on this Mac, which have no control; and,
// only when there is something, what Lusko saved from these apps before.
//
// Every row is at least 48 points high, and Add app and Delete are whole rows, so nothing here is a small target.

import AppKit
import SwiftUI

// MARK: - Model

@MainActor
final class LuskoNeverLearnModel: ObservableObject {
    struct Row: Identifiable, Equatable {
        let id: String
        let name: String
        let icon: NSImage
        let isInstalled: Bool

        /// The icon is made anew on every read, so it is left out: comparing it would animate a list that did not change.
        static func == (a: Row, b: Row) -> Bool { a.id == b.id && a.name == b.name && a.isInstalled == b.isInstalled }
    }

    enum Saved: Equatable {
        case none
        case waiting(Int)
        case deleting
        case deleted(Int)
    }

    @Published private(set) var apps: [Row] = []
    @Published private(set) var builtIn: [Row] = []
    @Published private(set) var saved = Saved.none
    /// Some items were still there after a delete.
    @Published private(set) var deleteFailed = false
    /// Why the app just picked is not in the list.
    @Published var addNote: String?

    private var countRequest = 0

    func load() {
        loadApps()
        recount()
        // The captures are read from disk when first needed; the count follows when they arrive.
        RecentCaptureService.shared.reload()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let ids = LuskoNeverLearnSaved.installedPasswordManagers()
            DispatchQueue.main.async { self?.builtIn = Self.rows(ids) }
        }
    }

    /// The list changed, here or anywhere else.
    func listChanged() {
        loadApps()
        recount()
    }

    private func loadApps() { apps = Self.rows(LuskoNeverLearn.apps()) }

    private static func rows(_ ids: [String]) -> [Row] {
        ids.map {
            Row(id: $0, name: InstalledApps.name(for: $0), icon: InstalledApps.icon(for: $0), isInstalled: InstalledApps.url(for: $0) != nil)
        }
        .sorted {
            let byName = $0.name.localizedCaseInsensitiveCompare($1.name)
            return byName == .orderedSame ? $0.id < $1.id : byName == .orderedAscending
        }
    }

    // MARK: Adding and removing

    /// `identity` is what macOS calls the app while it runs. Only a bundle identifier can be recognized, so anything else says why it is
    /// not added: on this page a silent miss would read as "left out".
    func add(identity: String?, url: URL, words: LuskoNeverLearnStrings) {
        let name = InstalledApps.displayName(fromFinderName: FileManager.default.displayName(atPath: url.path))
        guard let identity, !MouseAppExceptionSupport.isExecutablePathIdentity(identity) else {
            addNote = String(format: words.cannotAddFormat, name)
            return
        }
        addNote = LuskoNeverLearn.isPasswordManager(identity) ? String(format: words.alreadyOnFormat, name) : nil
        LuskoNeverLearn.add(identity)
    }

    func remove(_ id: String) {
        addNote = nil
        LuskoNeverLearn.remove(id)
    }

    // MARK: Already saved

    /// Counts again; the last request wins. `then` gets the fresh number, so the question never states an old one.
    func recount(then: ((Int) -> Void)? = nil) {
        guard saved != .deleting else { return }
        countRequest += 1
        let request = countRequest
        LuskoNeverLearnSaved.count { [weak self] count in
            guard let self, request == self.countRequest, self.saved != .deleting else { return }
            if count > 0 {
                self.saved = .waiting(count)
            } else if case .deleted = self.saved {
                // Keeps saying what was deleted until the page is left.
            } else {
                self.saved = .none
            }
            then?(count)
        }
    }

    func delete() {
        guard case .waiting(let asked) = saved else { return }
        saved = .deleting
        deleteFailed = false
        LuskoNeverLearnSaved.delete { [weak self] in self?.settle(asked: asked, tries: 10) }
    }

    /// Recent Captures lets go a moment after the rest, so what is left is counted a few times before anything is called deleted, or failed.
    private func settle(asked: Int, tries: Int) {
        LuskoNeverLearnSaved.count { [weak self] left in
            guard let self else { return }
            if left == 0 {
                self.saved = .deleted(asked)
            } else if tries > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.settle(asked: asked, tries: tries - 1) }
            } else {
                self.saved = .waiting(left)
                self.deleteFailed = true
            }
        }
    }
}

// MARK: - Page

struct LuskoNeverLearnPage: View {
    @StateObject private var model = LuskoNeverLearnModel()
    @ObservedObject private var l10n = L10n.shared
    @State private var pickingApp = false
    @State private var confirmingDelete = false

    private var words: LuskoNeverLearnStrings { .for(l10n.language) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                hero
                yourApps
                alwaysOn
                if model.saved != .none { alreadySaved.transition(.opacity) }
            }
            .padding(.horizontal, 24)
            .padding(.top, 4)
            .padding(.bottom, 28)
            .frame(maxWidth: LuskoTheme.utilityColumnWidth + 48)
            .frame(maxWidth: .infinity)
            .animation(.easeOut(duration: 0.2), value: model.apps)
            .animation(.easeOut(duration: 0.2), value: model.saved)
        }
        .onAppear { model.load() }
        .onReceive(NotificationCenter.default.publisher(for: LuskoNeverLearn.didChangeNotification)) { _ in model.listChanged() }
        // Published before the new value is in place, so the count waits for the next turn.
        .onReceive(ClipboardHistoryService.shared.$entries.dropFirst().receive(on: DispatchQueue.main)) { _ in model.recount() }
        .onReceive(RecentCaptureService.shared.$entries.dropFirst().receive(on: DispatchQueue.main)) { _ in model.recount() }
        .sheet(isPresented: $pickingApp) { picker }
        .alert(confirmTitle, isPresented: $confirmingDelete) {
            Button(words.delete, role: .destructive) { model.delete() }
            Button(words.cancel, role: .cancel) {}
        } message: {
            Text(words.confirmMessage)
        }
    }

    private var hero: some View {
        HStack(spacing: 14) {
            LuskoCircledGlyph(symbolName: "hand.raised", size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(words.pageTitle)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(LuskoTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(words.pageCaption)
                    .font(.system(size: 12.5))
                    .foregroundStyle(LuskoTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 6)
    }

    // MARK: Your apps

    private var yourApps: some View {
        LuskoNeverLearnGroup(words.yourApps) {
            if model.apps.isEmpty {
                Text(words.noApps)
                    .font(.system(size: 13))
                    .foregroundStyle(LuskoTheme.muted)
                    .padding(.horizontal, LuskoNeverLearnMetrics.edge)
                    .frame(maxWidth: .infinity, minHeight: LuskoNeverLearnMetrics.row, alignment: .leading)
                LuskoHairline(inset: LuskoNeverLearnMetrics.edge)
            }
            ForEach(model.apps) { app in
                LuskoNeverLearnAppRow(app: app, detail: app.isInstalled ? nil : words.notOnThisMac) {
                    LuskoNeverLearnRemoveButton(label: String(format: words.removeFormat, app.name)) { model.remove(app.id) }
                }
                LuskoHairline(inset: LuskoNeverLearnMetrics.textInset)
            }
            LuskoNeverLearnActionRow(symbol: "plus", title: words.addApp, ink: LuskoTheme.accentInk, tile: LuskoTheme.accentSoft) {
                model.addNote = nil
                pickingApp = true
            }
            if let note = model.addNote {
                LuskoHairline(inset: LuskoNeverLearnMetrics.edge)
                LuskoNeverLearnNote(symbol: "info.circle", text: note, tint: LuskoTheme.muted)
            }
        }
    }

    /// The picker the other app lists open, reaching every app: installed, running or chosen from a folder. What the rule already covers
    /// is left out, and a search that finds nothing says so.
    private var picker: some View {
        AppPickerView(canBrowseApplications: true, emptyNote: words.pickerNote) {
            pickingApp = false
        } onSelect: { url in
            pickingApp = false
            model.add(identity: MouseAppExceptionSupport.pickedIdentity(for: url), url: url, words: words)
        } onSelectApp: { app in
            pickingApp = false
            model.add(identity: app.explicitIdentity ?? MouseAppExceptionSupport.pickedIdentity(for: app.url), url: app.url, words: words)
        } loadApps: {
            InstalledApps.installedBundleApplications(excluding: [], includeRunningApplications: true)
                .filter { !LuskoNeverLearn.covers($0.identity) }
        }
    }

    // MARK: Always on

    private var alwaysOn: some View {
        LuskoNeverLearnGroup(words.alwaysOn, footer: words.limits) {
            ForEach(model.builtIn) { app in
                LuskoNeverLearnAppRow(app: app, detail: nil) { lock }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(app.name)
                    .accessibilityValue(words.alwaysOn)
                LuskoHairline(inset: LuskoNeverLearnMetrics.textInset)
            }
            HStack(spacing: LuskoNeverLearnMetrics.gap) {
                LuskoNeverLearnTile(symbol: "key", ink: LuskoTheme.muted, fill: LuskoTheme.sunk)
                Text(words.everyOther)
                    .font(.system(size: 13))
                    .foregroundStyle(LuskoTheme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                lock
            }
            .padding(.leading, LuskoNeverLearnMetrics.edge)
            .padding(.trailing, LuskoNeverLearnMetrics.trailing)
            .frame(maxWidth: .infinity, minHeight: LuskoNeverLearnMetrics.row, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }

    /// Where the rows above have their remove button.
    private var lock: some View {
        Image(systemName: "lock")
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(LuskoTheme.muted)
            .frame(width: LuskoNeverLearnMetrics.target, height: LuskoNeverLearnMetrics.target)
            .accessibilityHidden(true)
    }

    // MARK: Already saved

    private var confirmTitle: String {
        if case .waiting(let count) = model.saved { return words.confirmTitle(count) }
        return words.alreadySaved
    }

    private var alreadySaved: some View {
        LuskoNeverLearnGroup(words.alreadySaved, footer: savedFooter) {
            switch model.saved {
            case .none:
                EmptyView()
            case .waiting(let count):
                LuskoNeverLearnActionRow(symbol: "trash", title: words.deleteTitle(count), ink: LuskoTheme.bad,
                                         tile: LuskoTheme.bad.opacity(0.12)) {
                    model.recount { if $0 > 0 { confirmingDelete = true } }
                }
                if model.deleteFailed {
                    LuskoHairline(inset: LuskoNeverLearnMetrics.edge)
                    LuskoNeverLearnNote(symbol: "exclamationmark.triangle", text: words.deleteFailed, tint: LuskoTheme.warn)
                }
            case .deleting:
                HStack(spacing: LuskoNeverLearnMetrics.gap) {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: LuskoNeverLearnMetrics.icon)
                    Text(words.deleting)
                        .font(.system(size: 13))
                        .foregroundStyle(LuskoTheme.ink2)
                }
                .padding(.horizontal, LuskoNeverLearnMetrics.edge)
                .frame(maxWidth: .infinity, minHeight: LuskoNeverLearnMetrics.row, alignment: .leading)
            case .deleted(let count):
                LuskoNeverLearnNote(symbol: "checkmark.circle", text: words.deletedText(count), tint: LuskoTheme.ok)
            }
        }
    }

    private var savedFooter: String? {
        if case .waiting = model.saved { return words.savedWhere }
        return nil
    }
}

// MARK: - Pieces

private enum LuskoNeverLearnMetrics {
    static let row: CGFloat = 48
    /// A remove button's square, and the lock's in the same place.
    static let target: CGFloat = 44
    static let icon: CGFloat = 28
    static let gap: CGFloat = 12
    static let edge: CGFloat = 14
    static let trailing: CGFloat = 4
    static let textInset = edge + icon + gap
}

/// A section: a heading above a card, a caption below, as on AI Models.
private struct LuskoNeverLearnGroup<Content: View>: View {
    let title: String
    let footer: String?
    @ViewBuilder var content: Content

    init(_ title: String, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(LuskoTheme.ink)
                .padding(.horizontal, 4)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content }
                .luskoCardBackground()
            if let footer {
                Text(footer)
                    .font(.system(size: 12))
                    .foregroundStyle(LuskoTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
    }
}

/// One app: its icon, its name and, at the end, its remove button or a lock.
private struct LuskoNeverLearnAppRow<Trailing: View>: View {
    let app: LuskoNeverLearnModel.Row
    let detail: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: LuskoNeverLearnMetrics.gap) {
            Image(nsImage: app.icon)
                .resizable()
                .frame(width: LuskoNeverLearnMetrics.icon, height: LuskoNeverLearnMetrics.icon)
                .opacity(app.isInstalled ? 1 : 0.5)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(LuskoTheme.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let detail {
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(LuskoTheme.muted)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.leading, LuskoNeverLearnMetrics.edge)
        .padding(.trailing, LuskoNeverLearnMetrics.trailing)
        .frame(minHeight: LuskoNeverLearnMetrics.row)
    }
}

private struct LuskoNeverLearnRemoveButton: View {
    let label: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: LuskoTheme.rowRadius, style: .continuous).inset(by: 4)
        Button(action: action) {
            Image(systemName: "minus.circle")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(hovering ? LuskoTheme.ink : LuskoTheme.muted)
                .frame(width: LuskoNeverLearnMetrics.target, height: LuskoNeverLearnMetrics.target)
                .background(shape.fill(hovering ? LuskoTheme.well : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .luskoFocusRing(shape)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// A whole row that is one button. Its tile sits where the rows above have their app icon.
private struct LuskoNeverLearnActionRow: View {
    let symbol: String
    let title: String
    let ink: Color
    let tile: Color
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: LuskoTheme.rowRadius, style: .continuous).inset(by: 4)
        Button(action: action) {
            HStack(spacing: LuskoNeverLearnMetrics.gap) {
                LuskoNeverLearnTile(symbol: symbol, ink: ink, fill: tile)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, LuskoNeverLearnMetrics.edge)
            .frame(maxWidth: .infinity, minHeight: LuskoNeverLearnMetrics.row, alignment: .leading)
            .background(shape.fill(hovering ? LuskoTheme.well : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .luskoFocusRing(shape)
    }
}

private struct LuskoNeverLearnTile: View {
    let symbol: String
    let ink: Color
    let fill: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(ink)
            .frame(width: LuskoNeverLearnMetrics.icon, height: LuskoNeverLearnMetrics.icon)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(fill))
            .accessibilityHidden(true)
    }
}

/// A line inside a card: what was deleted, or why an app was not added.
private struct LuskoNeverLearnNote: View {
    let symbol: String
    let text: String
    let tint: Color

    var body: some View {
        HStack(spacing: LuskoNeverLearnMetrics.gap) {
            Image(systemName: symbol)
                .font(.system(size: 15))
                .foregroundStyle(tint)
                .frame(width: LuskoNeverLearnMetrics.icon)
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(LuskoTheme.ink2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, LuskoNeverLearnMetrics.edge)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: LuskoNeverLearnMetrics.row, alignment: .leading)
    }
}
