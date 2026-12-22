// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Filer in the menu bar panel (docs/lusko/filer-design/Panel.dc.html; docs/lusko/WPN-FILER-REBUILD.md §8). APP-ONLY. What needs a person comes first after the status line: files to review,
// a folder stopped at its hourly limit, a run that stopped. Then the drop target, the last run with Undo, Search and the pinned Smart Folders. Reviewing happens in the window; this is
// the glance and the way in.
// No section header here: `LuskoRegistry.panelView` wraps this in the panel's own. Undo and Redo go through the service, which owns the mover.

import AppKit
import SwiftUI

struct FilerPanelSection: View {
    @ObservedObject private var service = FilerService.shared

    private var problem: String? { service.unreadableConfig ?? service.snapshot.libraryProblem }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            statusRow
            if let problem {
                Text(problem).font(.system(size: 12)).foregroundStyle(FilerTheme.warn).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("filer.panel.problem")
            }
            FilerPanelDrop(service: service)
            if let inbox = service.inbox { FilerPanelReview(inbox: inbox) }
            ForEach(service.autoStoppedFolders) { folder in
                FilerPanelAttention(words: FilerPanelLook.stopped(FilerFolderPolicy.displayName(for: folder.path)), warns: true, button: LuskoToolWords.text("Resume"), identifier: "filer.panel.resume.\(folder.id)") {
                    service.resumeAuto(folderID: folder.id)
                }
            }
            ForEach(service.stoppedRuns.keys.sorted(), id: \.self) { id in
                if let stopped = service.stoppedRuns[id] {
                    FilerPanelAttention(words: stopped.headline, warns: stopped.state != "stopped", button: LuskoToolWords.text("Continue"), identifier: "filer.panel.continue.\(id)") {
                        service.openStoppedRun(folderID: id)
                        FilerFeature.openWindow()
                    }
                }
            }
            if let history = service.history { FilerPanelLastRun(history: history, service: service) }
            VStack(spacing: 2) {
                FilerPanelLink(symbol: "magnifyingglass", words: LuskoToolWords.text("Search Files"), identifier: "filer.panel.search") { FilerPanelLink.openSearch() }
                ForEach(service.pinnedSmartFolders) { folder in
                    FilerPanelLink(symbol: "pin", words: folder.title, identifier: "filer.panel.smartFolder.\(folder.id)") { FilerPanelLink.open(smartFolder: folder.id, service: service) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            service.history?.reload()
            service.refreshStoppedRuns()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("filer.panel")
    }

    private var statusRow: some View {
        HStack(spacing: 8) {
            Text(FilerPanelLook.status(folders: service.watchedCount, paused: service.snapshot.paused, problem: problem))
                .font(.system(size: 12))
                .foregroundStyle(FilerTheme.t2)
                .lineLimit(1)
                .accessibilityIdentifier("filer.panel.status")
            Spacer(minLength: 0)
            if service.watchedCount > 0 {
                Button { service.setAllPaused(!service.snapshot.paused) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: service.snapshot.paused ? "play.fill" : "pause.fill").font(.system(size: 9)).accessibilityHidden(true)
                        Text(service.snapshot.paused ? LuskoToolWords.text("Resume") : LuskoToolWords.text("Pause"))
                    }
                }
                .buttonStyle(FilerPillButtonStyle(small: true))
                .accessibilityIdentifier("filer.panel.pause")
            } else {
                Button(LuskoToolWords.text("Add Folder")) { FilerFeature.openWindow(page: .watched) }
                    .buttonStyle(FilerPillButtonStyle(small: true))
                    .accessibilityIdentifier("filer.panel.addFolder")
            }
        }
    }
}

/// The drop target: files read ahead of everything else, and a thin bar while Filer is at work. A click chooses files instead.
private struct FilerPanelDrop: View {
    @ObservedObject var service: FilerService
    @State private var targeted = false

    var body: some View {
        let busy = FilerPanelLook.busy(service.activity)
        Button(action: choose) {
            VStack(spacing: 3) {
                if let busy {
                    Text(busy).font(.system(size: 13, weight: .medium)).foregroundStyle(FilerTheme.t1).accessibilityIdentifier("filer.panel.busy")
                    Capsule().fill(FilerTheme.acc.opacity(0.45)).frame(width: 120, height: 3).padding(.top, 4).accessibilityHidden(true)
                } else {
                    Image(systemName: "square.and.arrow.down").font(.system(size: 16)).foregroundStyle(FilerTheme.t2).accessibilityHidden(true)
                    Text(LuskoToolWords.text("Drop files here")).font(.system(size: 13, weight: .medium)).foregroundStyle(FilerTheme.t1)
                    Text(LuskoToolWords.text("Filer reads them, then they wait in Inbox.")).font(.system(size: 12)).foregroundStyle(FilerTheme.t3)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 88)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(targeted ? FilerTheme.sel : .clear))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(targeted ? FilerTheme.acc : FilerTheme.line, style: StrokeStyle(lineWidth: targeted ? 2 : 1, dash: [4, 3])))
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
        .accessibilityLabel(LuskoToolWords.text("Drop files here"))
        .accessibilityHint(FilerStrings.dropWellHelp)
        .accessibilityIdentifier("filer.panel.drop")
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = LuskoToolWords.text("Read")
        panel.message = LuskoToolWords.text("Choose files or a folder for Filer to read now.")
        panel.begin { response in
            if response == .OK { let paths = panel.urls.map(\.path); Task { @MainActor in service.drop(paths: paths) } }
        }
    }
}

/// "12 to review", the panel's way into the Inbox.
private struct FilerPanelReview: View {
    @ObservedObject var inbox: FilerInboxModel
    @State private var hovering = false

    var body: some View {
        Button { FilerFeature.openWindow(page: .inbox) } label: {
            HStack(spacing: 8) {
                Text(FilerPanelLook.review(inbox.total)).font(.system(size: 13, weight: .semibold)).foregroundStyle(FilerTheme.t1).lineLimit(1)
                Spacer(minLength: 0)
                if let look = FilerPanelLook.needLook(inbox.needLook) { Text(look).font(.system(size: 12)).foregroundStyle(FilerTheme.t2).lineLimit(1) }
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(FilerTheme.t3).accessibilityHidden(true)
            }
            .padding(.horizontal, 8)
            .frame(height: 40)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(hovering ? FilerTheme.ctl2 : FilerTheme.ctl))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityIdentifier("filer.panel.review")
    }
}

/// Something that needs a person, with the one thing to do about it. A stop or a failure warns. A run someone stopped on purpose is only waiting.
private struct FilerPanelAttention: View {
    let words: String
    let warns: Bool
    let button: String
    let identifier: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            if warns { Image(systemName: "exclamationmark.triangle").font(.system(size: 11)).foregroundStyle(FilerTheme.warn).accessibilityHidden(true) }
            Text(words).font(.system(size: 12)).foregroundStyle(FilerTheme.t1).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(button, action: action)
                .buttonStyle(FilerPillButtonStyle(small: true))
                .accessibilityIdentifier(identifier)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(warns ? FilerTheme.warnbg : FilerTheme.ctl))
    }
}

/// A way into something the panel does not show.
private struct FilerPanelLink: View {
    let symbol: String
    let words: String
    let identifier: String
    let action: () -> Void
    @State private var hovering = false

    /// Library's search is the one that keeps up with the files.
    @MainActor
    static func openSearch() {
        FilerNavigation.shared.wantsSearch = true
        FilerFeature.openWindow(page: .library)
    }

    /// A pinned Smart Folder: Library, on its files.
    @MainActor
    static func open(smartFolder id: String, service: FilerService) {
        service.openSmartFolder(id: id)
        FilerFeature.openWindow(page: .library)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(FilerTheme.t2).frame(width: 15).accessibilityHidden(true)
                Text(words).font(.system(size: 13)).foregroundStyle(FilerTheme.t1).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(FilerTheme.t3).accessibilityHidden(true)
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(hovering ? FilerTheme.hov : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityIdentifier(identifier)
    }
}

/// The last run, and the way to take it back. Its title opens it in History.
private struct FilerPanelLastRun: View {
    @ObservedObject var history: FilerHistoryModel
    @ObservedObject var service: FilerService

    var body: some View {
        if let run = history.newest {
            HStack(spacing: 8) {
                Button {
                    service.openHistory(run: run.id)
                    FilerFeature.openWindow()
                } label: {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(run.title).font(.system(size: 13)).foregroundStyle(FilerTheme.t1).lineLimit(1).truncationMode(.tail)
                        Text(FilerPanelLook.when(run.started, now: Date())).font(.system(size: 12)).foregroundStyle(FilerTheme.t3).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("filer.panel.lastRun")
                if run.canUndo {
                    Button(LuskoToolWords.text("Undo")) { history.undo(run.id) }
                        .buttonStyle(FilerPillButtonStyle(small: true))
                        .disabled(history.busy)
                        .accessibilityLabel(String(format: LuskoToolWords.text("Undo %@"), "\(run.title)"))
                        .accessibilityIdentifier("filer.panel.undo")
                } else if run.canRedo {
                    Button(LuskoToolWords.text("Redo")) { history.redo(run.id) }
                        .buttonStyle(FilerPillButtonStyle(small: true))
                        .disabled(history.busy)
                        .accessibilityLabel(String(format: LuskoToolWords.text("Redo %@"), "\(run.title)"))
                        .accessibilityIdentifier("filer.panel.redo")
                }
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 40)
        }
    }
}
