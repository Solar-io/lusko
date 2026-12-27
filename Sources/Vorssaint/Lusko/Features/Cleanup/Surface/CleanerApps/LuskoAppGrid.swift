// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Uninstall, picking the app: how much sits in apps nobody opens, then every app with its size and when it was last
// opened. Sorted by that date the apps stand in groups, longest unopened first, in the colours of the file map.

import SwiftUI

/// The number at the top, and what it stands for.
struct LuskoAppGridTop: View {
    @ObservedObject var library: LuskoAppLibrary
    @Environment(\.cleanerText) private var text

    var body: some View {
        let unopened = LuskoAppShelf.unopened(library.apps, now: Date())
        let bytes = LuskoAppShelf.bytes(unopened)
        if bytes > 0 {
            LuskoCleanerTotal(bytes: bytes, line: text.counted(text.a.unopened, unopened.count))
        } else {
            // Only said when macOS has a date for every one of them.
            let all = library.isLoaded && !library.apps.isEmpty && unopened.isEmpty
                && !library.apps.contains { $0.opened == .noRecord }
            LuskoCleanerHeadline(all ? text.a.allOpened : text.a.removeLine)
        }
    }
}

/// Finding an app by name.
struct LuskoAppSearch: View {
    @Binding var search: String
    let prompt: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 9) {
            LuskoCleanerIcon(name: "magnifyingglass", size: 16).foregroundStyle(LuskoTheme.muted)
            TextField("", text: $search, prompt: Text(verbatim: prompt).foregroundColor(LuskoTheme.muted))
                .textFieldStyle(.plain).font(.system(size: 14)).focused($focused).accessibilityLabel(prompt)
                .onExitCommand { search = "" }
        }
        .padding(.horizontal, 14)
        .frame(width: 210, height: 38)
        .background(Capsule(style: .circular).fill(LuskoTheme.well))
        .overlay(Capsule(style: .circular).strokeBorder(focused ? LuskoTheme.accent : .clear, lineWidth: 1.5))
        .contentShape(Capsule(style: .circular))
        .onTapGesture { focused = true }
    }
}

struct LuskoAppGrid: View {
    @ObservedObject var library: LuskoAppLibrary
    @Binding var sort: LuskoAppSort
    let search: String
    let emptyNote: String
    let noneFound: String
    let pick: (URL) -> Void
    @Environment(\.cleanerText) private var text
    @State private var width: CGFloat = 0

    private static let gap: CGFloat = 10, least: CGFloat = 124
    private var columns: Int { max(1, Int((width + Self.gap) / (Self.least + Self.gap))) }

    var body: some View {
        let now = Date()
        let apps = LuskoAppShelf.matching(library.apps, search)
        HStack(spacing: 12) {
            Text(verbatim: text.count(\.nApps, apps.count)).font(.system(size: 14, weight: .semibold))
                .foregroundStyle(LuskoTheme.ink).monospacedDigit().cleanerHeading()
            if library.isMeasuring {
                LuskoCleanerSpinner(side: 13)
                Text(verbatim: text.a.measuring).font(.system(size: 13)).foregroundStyle(LuskoTheme.muted)
            }
            Spacer(minLength: 8)
            LuskoCleanerSegments(options: LuskoAppSort.allCases, selection: sort, label: text.a.sortBy, title: title) { sort = $0 }
        }
        .padding(.horizontal, 2)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }

        if apps.isEmpty {
            if library.isLoaded { LuskoCleanerFine(noneFound).padding(.horizontal, 2) }
        } else if sort == .opened {
            // Small groups stand beside each other, or a handful of apps would take a screen.
            ForEach(LuskoAppShelf.rows(LuskoAppShelf.groups(apps, now: now), columns: columns), id: \.first?.id) { row in
                HStack(alignment: .top, spacing: Self.gap) {
                    ForEach(row) { group in
                        VStack(alignment: .leading, spacing: 9) {
                            heading(group, stacked: row.count > 1)
                            tiles(group.apps, now: now, shaded: false)
                        }
                        .frame(width: row.count > 1 ? span(group.apps.count) : nil)
                    }
                }
            }
        } else {
            tiles(LuskoAppShelf.sorted(apps, by: sort), now: now, shaded: true)
        }
        if library.isLoaded { LuskoCleanerFine(emptyNote).padding(.horizontal, 2) }
    }

    private func title(_ sort: LuskoAppSort) -> String {
        switch sort {
        case .opened: return text.a.sortOpened
        case .size: return text.a.sortSize
        case .name: return text.a.sortName
        }
    }

    // MARK: Groups

    private func name(_ age: LuskoAppAge) -> String {
        switch age {
        case .twoYears: return text.s.over24
        case .oneYear: return text.s.to24
        case .halfYear: return text.s.to12
        case .recent: return text.s.under6
        case .noRecord: return text.a.noRecord
        }
    }

    /// The width of so many cells of the grid, so that groups side by side stand on its columns.
    private func span(_ cells: Int) -> CGFloat {
        let cell = (width - Self.gap * CGFloat(columns - 1)) / CGFloat(columns)
        return cell * CGFloat(cells) + Self.gap * CGFloat(cells - 1)
    }

    /// The name, how much it holds, and a line in the colour of its age over everything that belongs to it.
    private func heading(_ group: LuskoAppShelf.Group, stacked: Bool) -> some View {
        let count = text.count(\.nApps, group.apps.count)
        let parts = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 9))
        return VStack(alignment: .leading, spacing: 7) {
            parts {
                Text(verbatim: name(group.age)).font(.system(size: 14, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                    .cleanerHeading()
                Text(verbatim: group.bytes > 0 ? text.pair(count, text.size(group.bytes)) : count)
                    .font(.system(size: 13)).foregroundStyle(LuskoTheme.muted).monospacedDigit()
            }
            .lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 2)
            if group.age == .noRecord { LuskoCleanerFine(text.a.noRecordNote).padding(.horizontal, 2) }
            Capsule().fill(group.age.shade.map { LuskoCleanerInk.ages[$0] } ?? LuskoTheme.line).frame(height: 4).accessibilityHidden(true)
        }
        .padding(.top, 4)
    }

    private func tiles(_ apps: [LuskoInstalledApp], now: Date, shaded: Bool) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.least - 0.5, maximum: 200), spacing: Self.gap, alignment: .top)], alignment: .leading,
                  spacing: Self.gap) {
            ForEach(apps) { app in
                LuskoAppCell(app: app, opened: text.opened(app.opened, now: now),
                             shade: shaded ? LuskoAppShelf.age(app.opened, now: now).shade : nil) { pick(app.url) }
            }
        }
    }
}

private struct LuskoAppCell: View {
    let app: LuskoInstalledApp
    let opened: String
    let shade: Int?
    let action: () -> Void
    @Environment(\.cleanerText) private var text
    @State private var hovered = false

    private var card: RoundedRectangle { RoundedRectangle(cornerRadius: LuskoTheme.cardRadius, style: .continuous) }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                Image(nsImage: LuskoAppIcons.icon(app.id)).resizable().interpolation(.high).frame(width: 52, height: 52)
                Text(verbatim: app.name).font(.system(size: 13.5, weight: .medium)).foregroundStyle(LuskoTheme.ink)
                    .lineLimit(2).multilineTextAlignment(.center).truncationMode(.tail).padding(.top, 7)
                Spacer(minLength: 3)
                Text(verbatim: app.bytes.map(text.size) ?? "…").font(.system(size: 13, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(LuskoTheme.ink2)
                HStack(spacing: 5) {
                    if let shade {
                        RoundedRectangle(cornerRadius: 2, style: .continuous).fill(LuskoCleanerInk.ages[shade]).frame(width: 9, height: 9)
                    }
                    Text(verbatim: opened).font(.system(size: 12)).foregroundStyle(LuskoTheme.muted).monospacedDigit().lineLimit(1)
                }
                .padding(.top, 1)
            }
            .padding(.horizontal, 8).padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 156, alignment: .top)
            .background(card.fill(hovered ? LuskoTheme.well : LuskoTheme.surface))
            .overlay(card.strokeBorder(LuskoTheme.hairline, lineWidth: 1))
            .contentShape(card)
        }
        .buttonStyle(.plain)
        .cleanerFocusRing(card)
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.12), value: hovered)
        .help(app.id)
        .contextMenu {
            Button(text.fill(text.a.uninstallNamed, app.name), action: action)
            Button(text.s.showInFinder) { LuskoCleanerFinder.show(app.id) }
        }
        .accessibilityLabel([app.name, app.bytes.map(text.size), opened].compactMap { $0 }.joined(separator: ", "))
    }
}
