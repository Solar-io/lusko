// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The Filer window's contents (docs/lusko/WPN-FILER-REBUILD.md §8, docs/lusko/filer-design/Main.dc.html for the sidebar). APP-ONLY. The
// sidebar is 188 wide, inset 8, with its destinations grouped as Work and Set up (decision 41); each page shows an honest empty state until
// it has something to show. Every control carries a stable `filer.*` accessibility identifier (see `FilerIdentifiers` and `FilerPage`).

import AppKit
import SwiftUI

struct FilerRootView: View {
    @ObservedObject private var navigation = FilerNavigation.shared
    @ObservedObject private var service = FilerService.shared

    var body: some View {
        Group {
            if let firstRun = service.firstRun {
                FilerFirstRunView(model: firstRun, service: service)
            } else {
                VStack(spacing: 0) {
                    FilerTitleBar(service: service, page: navigation.page)
                    // Below the title bar, not inside it: the hairline keeps the columns out of the title bar's safe area, where a scroll
                    // view or a background would run up over the name, the search and the gear and take their clicks.
                    Rectangle().fill(FilerTheme.hair).frame(height: 1)
                    HStack(spacing: 0) {
                        // The sidebar runs flush to the window's edge; its width is the old floating one's, inset included.
                        FilerSidebar(page: $navigation.page, service: service)
                            .frame(width: FilerWindowRules.sidebarWidth + 2 * FilerWindowRules.sidebarInset)
                        // Settings are Filer's page in Lusko's window (`FilerFeature.openSettings`), so the window only ever shows its pages.
                        FilerPageView(page: navigation.page, service: service)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .clipped()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(FilerTheme.win)
        .foregroundStyle(FilerTheme.t1)
        .ignoresSafeArea()
        .luskoChrome()
    }
}

// MARK: - pages

private struct FilerPageView: View {
    let page: FilerPage
    @ObservedObject var service: FilerService
    @StateObject private var add = FilerAddFlow()
    @ObservedObject private var navigation = FilerNavigation.shared

    var body: some View {
        Group {
            // Inbox and Rules lay out their own header and footer (their right-hand panes run the height of the window). Until the library is open
            // there is no model to draw, so they show the plain page.
            if page == .inbox, let inbox = service.inbox {
                FilerInboxView(inbox: inbox, service: service)
            } else if page == .history, let history = service.history {
                FilerHistoryView(history: history, service: service)
            } else if page == .rules, let rules = service.rules {
                FilerRulesView(rules: rules, service: service)
            } else if page == .prompt, let prompt = service.prompt {
                FilerPromptView(prompt: prompt, service: service)
            } else if page == .templates, let templates = service.templates {
                FilerTemplatesView(templates: templates, service: service)
            } else if page == .workbench, let workbench = service.workbench {
                FilerWorkbenchView(bench: workbench, service: service)
            } else if page == .preview, let preview = service.preview {
                FilerPreviewView(preview: preview, service: service)
            } else if page == .library, let library = service.libraryModel, service.snapshot.totalFiles > 0 || !library.query.isEmpty || library.smartFolder != nil {
                FilerLibraryPage(library: library, service: service)
            } else {
                standardPage
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(page.pageID)
        .sheet(isPresented: $add.isPresented) { FilerAddFolderSheet(flow: add, service: service) }
        // Add Folder asked for from the sidebar or the empty page: the flow is this page's, so it starts here.
        .onChange(of: navigation.wantsAddFolder, initial: true) { _, wants in
            guard wants else { return }
            navigation.wantsAddFolder = false
            DispatchQueue.main.async { add.begin(service: service) }
        }
    }

    private var standardPage: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(page.title)
                    .font(.system(size: 15, weight: .semibold))
                    .accessibilityIdentifier(FilerIdentifiers.title)
                if let subtitle = page.subtitle {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(FilerTheme.t2)
                        .lineLimit(2)
                        .accessibilityIdentifier(FilerIdentifiers.subtitle)
                }
                Spacer(minLength: 0)
                if page == .watched { FilerWatchedActions(service: service, add: add) }
            }
            .padding(.leading, 14)
            .padding(.trailing, 12)
            .frame(height: 52)
            Divider().overlay(FilerTheme.hair)
            Group {
                if page == .watched, !service.snapshot.folders.isEmpty {
                    FilerWatchedView(service: service)
                } else {
                    FilerEmptyState(page: page, service: service)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            FilerStatusBar(page: page, service: service)
        }
    }
}

/// The line under every page: what Filer is and is not doing, said in one place.
private struct FilerStatusBar: View {
    let page: FilerPage
    @ObservedObject var service: FilerService

    var body: some View {
        VStack(spacing: 0) {
            Divider().overlay(FilerTheme.hair)
            HStack {
                Spacer(minLength: 0)
                Text(service.statusLine)
                    .font(.system(size: 11))
                    .foregroundStyle(FilerTheme.t3)
                    .accessibilityIdentifier(FilerIdentifiers.status)
            }
            .padding(.horizontal, 14)
            .frame(height: 26)
        }
    }
}

struct FilerEmptyState: View {
    let page: FilerPage
    @ObservedObject var service: FilerService

    var body: some View {
        VStack(spacing: 4) {
            Spacer(minLength: 0)
            VStack(spacing: 4) {
                Text(page.emptyTitle(waiting: service.inboxWaiting))
                    .font(.system(size: 15, weight: .semibold))
                    .accessibilityIdentifier(page.emptyTitleID)
                if page == .inbox, let stuck = service.inboxStuckLine {
                    // Files are waiting: say why, here, and not only in the small line at the foot.
                    Text(stuck)
                        .font(.system(size: 12))
                        .foregroundStyle(FilerTheme.t1)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                        .accessibilityIdentifier("filer.empty.inbox.stuck")
                } else {
                    Text(page.emptyDetail)
                        .font(.system(size: 12))
                        .foregroundStyle(FilerTheme.t2)
                        .multilineTextAlignment(.center)
                }
                if page == .watched {
                    Button {
                        FilerNavigation.shared.requestAddFolder()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus").font(.system(size: 11, weight: .semibold))
                            Text(FilerStrings.addFolder)
                        }
                    }
                    .buttonStyle(FilerPillButtonStyle(prominent: true))
                    .padding(.top, 12)
                    .accessibilityIdentifier(FilerIdentifiers.emptyAddFolder)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(page.emptyID)
            Spacer(minLength: 0)
            if page == .inbox, !service.devChosenFiles.isEmpty {
                FilerDevChosen(paths: service.devChosenFiles)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 24)
    }
}

/// Developer builds only: the files handed over with `--filer-dev-file`, listed and not read.
private struct FilerDevChosen: View {
    let paths: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(FilerStrings.devChosen(paths.count))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(FilerTheme.warn)
                .accessibilityIdentifier(FilerIdentifiers.devChosen)
            ForEach(Array(paths.prefix(8).enumerated()), id: \.offset) { index, path in
                Text((path as NSString).lastPathComponent)
                    .font(.system(size: 11))
                    .foregroundStyle(FilerTheme.t3)
                    .accessibilityIdentifier(FilerIdentifiers.devFile(index))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 14)
    }
}
