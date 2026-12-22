// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Filer window's frame (Lusko app windows, docs/design/apps, "Filer: a sorting desk"). APP-ONLY. A title bar beside the traffic lights with the
// app's tile and name, a search across the library and Settings; a sidebar of pages, the watched folders with whether each files on its own or asks
// first, and the drop zone at its foot. The pages themselves are `FilerPageView`'s.

import AppKit
import SwiftUI

// MARK: - title bar

/// The window's empty unified toolbar makes the title bar `height` tall, so the traffic lights sit centred beside the tile.
struct FilerTitleBar: View {
    @ObservedObject var service: FilerService
    let page: FilerPage

    var body: some View {
        ZStack {
            HStack(spacing: 9) {
                LuskoAppTile(symbolName: "tray.full")
                Text(FilerStrings.windowTitle)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(FilerTheme.t1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                FilerSettingsButton()
            }
            // The Library page has its own, larger search field.
            if let library = service.libraryModel, page != .library {
                FilerTitleSearch(library: library)
                    .frame(maxWidth: 380)
                    .padding(.horizontal, 150)
            }
        }
        // The search belongs to Library: leaving it empties the box, so it does not follow the person around.
        .onChange(of: page) { old, new in
            if old == .library, new != .library { service.libraryModel?.query = "" }
        }
        .padding(.leading, FilerTitleBarMetrics.lightsInset)
        .padding(.trailing, 14)
        .frame(height: FilerTitleBarMetrics.height)
    }
}

enum FilerTitleBarMetrics {
    /// The unified title bar's height, and room for the traffic lights.
    static let height: CGFloat = 52
    static let lightsInset: CGFloat = 84
}

/// "Search your files by what is in them": the Library's own search, from any page. Typing goes to Library.
private struct FilerTitleSearch: View {
    @ObservedObject var library: FilerLibraryModel
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 12.5)).foregroundStyle(FilerTheme.t3)
            TextField("", text: $library.query, prompt: Text(LuskoToolWords.text("Search your files by what is in them")).foregroundStyle(FilerTheme.t3))
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($focused)
                .onSubmit { FilerNavigation.shared.page = .library }
                .onChange(of: library.query) { _, query in
                    if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { FilerNavigation.shared.page = .library }
                }
                .accessibilityLabel(LuskoToolWords.text("Search your files"))
                .accessibilityIdentifier("filer.title.search")
        }
        .padding(.horizontal, 11)
        .frame(height: 32)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(FilerTheme.side))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(focused ? FilerTheme.acc : FilerTheme.line, lineWidth: 1))
    }
}

/// The gear: Filer's settings, on its page in Lusko's window.
private struct FilerSettingsButton: View {
    @State private var hovering = false

    var body: some View {
        Button {
            FilerFeature.openSettings()
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 14))
                .foregroundStyle(FilerTheme.t2)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(hovering ? FilerTheme.hov : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(FilerStrings.settingsLabel)
        .accessibilityLabel(FilerStrings.settingsLabel)
        .accessibilityIdentifier(FilerIdentifiers.settings)
    }
}

// MARK: - sidebar

struct FilerSidebar: View {
    @Binding var page: FilerPage
    @ObservedObject var service: FilerService

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(FilerPage.sidebarGroups.enumerated()), id: \.offset) { index, group in
                        FilerSidebarHeading(text: group.title).padding(.top, index == 0 ? 0 : 14)
                        ForEach(group.pages) { item in
                            FilerNavRow(page: item, selected: page == item, count: count(for: item)) { go(item) }
                        }
                    }
                    FilerWatchingGroup(service: service, selected: page == .watched) { go(.watched) }
                        .padding(.top, 14)
                }
                .padding(.top, 12)
            }
            .scrollBounceBehavior(.basedOnSize)
            FilerDropWell(service: service)
                .padding(.top, 8)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 12)
        .frame(maxHeight: .infinity)
        .background(FilerTheme.side)
        .overlay(alignment: .trailing) { Rectangle().fill(FilerTheme.hair).frame(width: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(FilerIdentifiers.sidebar)
    }

    private func go(_ item: FilerPage) {
        page = item
    }

    private func count(for page: FilerPage) -> Int {
        switch page {
        case .inbox: return service.inboxCount
        case .watched: return service.watchedCount
        default: return 0
        }
    }
}

private struct FilerSidebarHeading: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.5)
            .foregroundStyle(FilerTheme.t3)
            .padding(.leading, 10)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct FilerNavRow: View {
    let page: FilerPage
    let selected: Bool
    let count: Int
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: page.symbol)
                    .font(.system(size: 13))
                    .frame(width: 16)
                    .foregroundStyle(selected ? FilerTheme.acct : FilerTheme.t3)
                Text(page.title)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(FilerTheme.t1)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if count > 0 {
                    Text(count.formatted())
                        .font(.system(size: 12, weight: selected ? .semibold : .regular))
                        .monospacedDigit()
                        .foregroundStyle(selected ? FilerTheme.acct : FilerTheme.t3)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(selected ? FilerTheme.sel : (hovering ? FilerTheme.hov : .clear)))
            .contentShape(Rectangle())
            .contentShape(.focusEffect, RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .keyboardShortcut(KeyEquivalent(Character(String(page.shortcutNumber))), modifiers: .command)
        .help(String(format: LuskoToolWords.text("%@, Command-%@"), page.title, "\(page.shortcutNumber)"))
        .accessibilityLabel(page.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(page.navID)
    }
}

/// "Watching": each watched folder and whether Filer files from it on its own (Auto) or asks first. Any of them opens Watched folders, where
/// they are set up; the heading is that page's own row, with its shortcut.
private struct FilerWatchingGroup: View {
    @ObservedObject var service: FilerService
    let selected: Bool
    let open: () -> Void
    @State private var hovering = false

    private static let shown = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button(action: open) {
                HStack(spacing: 6) {
                    Text(LuskoToolWords.text("WATCHING"))
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(0.5)
                        .foregroundStyle(selected ? FilerTheme.acct : FilerTheme.t3)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(FilerTheme.t3)
                        .opacity(hovering || selected ? 1 : 0)
                }
                .padding(.horizontal, 10)
                .frame(height: 22)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(selected ? FilerTheme.sel : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .keyboardShortcut(KeyEquivalent(Character(String(FilerPage.watched.shortcutNumber))), modifiers: .command)
            .help(String(format: LuskoToolWords.text("%@, Command-%@"), FilerPage.watched.title, "\(FilerPage.watched.shortcutNumber)"))
            .accessibilityLabel(FilerPage.watched.title)
            .accessibilityValue(service.watchedCount.formatted())
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier(FilerPage.watched.navID)
            let folders = service.config.folders
            if folders.isEmpty {
                // A direct action, not an instruction to go somewhere else (Astra j3y9e).
                FilerSidebarAddFolder()
                    .padding(.top, 2)
            } else {
                ForEach(folders.prefix(Self.shown)) { folder in
                    FilerWatchingRow(folder: folder, action: open)
                }
                if folders.count > Self.shown {
                    Button(String(format: LuskoToolWords.text("%@ more"), (folders.count - Self.shown).formatted()), action: open)
                        .buttonStyle(FilerLinkButtonStyle())
                        .padding(.leading, 10)
                        .padding(.top, 2)
                }
            }
        }
    }
}

/// The empty Watching group's one row: Add Folder, at the size of a sidebar row, starting the flow from here.
private struct FilerSidebarAddFolder: View {
    @State private var hovering = false

    var body: some View {
        Button {
            FilerNavigation.shared.requestAddFolder()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(FilerTheme.acct)
                    .accessibilityHidden(true)
                Text(FilerStrings.addFolder)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(FilerTheme.t1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(hovering ? FilerTheme.hov : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(LuskoToolWords.text("Choose a folder for Filer to watch. It lists the files by name; nothing moves."))
        .accessibilityIdentifier(FilerIdentifiers.sidebarAddFolder)
    }
}

private struct FilerWatchingRow: View {
    let folder: FilerFolder
    let action: () -> Void
    @State private var hovering = false

    private var name: String {
        let last = (folder.path as NSString).lastPathComponent
        return last.isEmpty ? folder.path : last
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: "folder").font(.system(size: 13)).frame(width: 16).foregroundStyle(FilerTheme.t3)
                // The tag sits beside the name only when both fit whole; otherwise it drops below, so the name has the row.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 9) {
                        nameText.fixedSize()
                        Spacer(minLength: 4)
                        modeTag
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        nameText
                        modeTag
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .frame(minHeight: 32)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(hovering ? FilerTheme.hov : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(folder.path)
        .accessibilityLabel("\(name), \(folder.paused ? "paused" : (folder.mode == .auto ? "files on its own" : "asks first"))")
    }

    private var nameText: some View {
        Text(name).font(.system(size: 13)).foregroundStyle(FilerTheme.t1).lineLimit(1).truncationMode(.middle)
    }

    @ViewBuilder
    private var modeTag: some View {
        if folder.paused {
            FilerOutlineTag(text: LuskoToolWords.text("Paused"), color: FilerTheme.warn)
        } else if folder.mode == .auto {
            FilerOutlineTag(text: LuskoToolWords.text("Auto"), color: FilerTheme.acct)
        } else {
            FilerOutlineTag(text: LuskoToolWords.text("Ask me"), color: FilerTheme.t3)
        }
    }
}

/// The drop zone. Files dropped here (or chosen with a click, or handed over by a developer build) are read AHEAD of everything else and wait in
/// Inbox: reading them moves nothing.
private struct FilerDropWell: View {
    @ObservedObject var service: FilerService
    @State private var targeted = false

    var body: some View {
        Button {
            if !service.devChosenFiles.isEmpty { service.drop(paths: service.devChosenFiles); return }
            let panel = NSOpenPanel()
            panel.canChooseFiles = true
            panel.canChooseDirectories = true
            panel.allowsMultipleSelection = true
            panel.prompt = LuskoToolWords.text("Read")
            panel.message = LuskoToolWords.text("Choose files or a folder for Filer to read now.")
            let take: (NSApplication.ModalResponse) -> Void = { response in
                if response == .OK { let paths = panel.urls.map(\.path); Task { @MainActor in service.drop(paths: paths) } }
            }
            if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: take) } else { panel.begin(completionHandler: take) }
        } label: {
            VStack(spacing: 5) {
                Image(systemName: "square.and.arrow.down").font(.system(size: 14)).foregroundStyle(targeted ? FilerTheme.acct : FilerTheme.t3)
                Text(FilerStrings.dropWellHelp)
                    .font(.system(size: 12))
                    .foregroundStyle(FilerTheme.t3)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(targeted ? FilerTheme.sel : .clear))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(targeted ? FilerTheme.acc : FilerTheme.line, style: StrokeStyle(lineWidth: targeted ? 2 : 1, dash: [4, 3])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    if let path = url?.path { Task { @MainActor in service.drop(paths: [path]) } }
                }
            }
            return true
        }
        .help(FilerStrings.dropWellHelp)
        .accessibilityLabel(FilerStrings.dropWellTitle)
        .accessibilityHint(FilerStrings.dropWellHelp)
        .accessibilityIdentifier(FilerIdentifiers.dropWell)
    }
}
