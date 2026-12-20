// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Settings card for "Apps in the Menu Bar", shown on the Monitor page next
// to the other menu bar options. Add from the installed-app list (or browse),
// remove, reorder. Plain English strings, like the other fork-only pages.

import AppKit
import SwiftUI

struct LuskoMenuBarAppsSettingsCard: View {
    @State private var list: [String] = LuskoMenuBarApps.storedList()
    @State private var installed: [InstalledApps.InstalledApp] = []

    var body: some View {
        SettingsCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Pick apps to keep one click away. Each gets its own icon in the menu bar: click to open it or bring it to the front, right-click for more. Lusko's own tools get an icon from their own page, under Show in menu bar.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if list.isEmpty {
                    Text("No apps added yet.").foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 6) {
                        ForEach(Array(list.enumerated()), id: \.element) { index, identity in
                            row(index: index, identity: identity)
                        }
                    }
                }

                HStack {
                    addMenu
                    Button("Choose\u{2026}") { LuskoMenuBarApps.presentAddPanel(); reload() }
                    Spacer()
                }
            }
        }
        .onAppear {
            reload()
            if installed.isEmpty {
                installed = InstalledApps.installedApplications()
                    .filter { $0.bundleID != nil }
                    .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            reload()
        }
    }

    private var addMenu: some View {
        Menu("Add App") {
            ForEach(installed.filter { app in !list.contains(app.bundleID ?? "") }) { app in
                Button(app.name) {
                    LuskoMenuBarApps.add(url: app.url)
                    reload()
                }
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    @ViewBuilder
    private func rowIcon(identity: String, url: URL?) -> some View {
        if let tool = LuskoMenuBarApps.tool(for: identity) {
            Image(systemName: tool.symbolName)
                .resizable().scaledToFit().padding(3).frame(width: 22, height: 22)
        } else {
            Image(nsImage: icon(for: url))
                .resizable().frame(width: 22, height: 22)
        }
    }

    private func row(index: Int, identity: String) -> some View {
        let url = LuskoMenuBarApps.url(for: identity)
        let isTool = LuskoMenuBarTools.isToolEntry(identity)
        let missing = isTool ? !LuskoMenuBarApps.isPresent(identity) : url == nil
        return HStack(spacing: 10) {
            rowIcon(identity: identity, url: url)
            VStack(alignment: .leading, spacing: 1) {
                Text(LuskoMenuBarApps.displayName(for: identity))
                if missing {
                    Text(isTool ? "Not available. It is kept in case the tool is turned back on."
                                : "Not found. It is kept in case the app comes back.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button { move(index, -1) } label: { Image(systemName: "chevron.up") }
                .disabled(index == 0)
            Button { move(index, 1) } label: { Image(systemName: "chevron.down") }
                .disabled(index == list.count - 1)
            Button { LuskoMenuBarApps.remove(identity); reload() } label: { Image(systemName: "minus.circle") }
                .help("Remove from the menu bar")
        }
        .buttonStyle(.borderless)
    }

    private func icon(for url: URL?) -> NSImage {
        guard let url else { return NSWorkspace.shared.icon(for: .applicationBundle) }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    private func move(_ index: Int, _ delta: Int) {
        LuskoMenuBarApps.reorder(LuskoMenuBarAppsModel.moving(at: index, by: delta, in: list))
        reload()
    }

    private func reload() {
        let stored = LuskoMenuBarApps.storedList()
        if stored != list { list = stored }
    }
}
