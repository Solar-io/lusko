// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Add Downloads and the saved screenshot files switch on the Command Bar's settings page. Each asks macOS for its folders on
// the person's click, so no prompt appears later while typing in the bar. APP-ONLY.

import SwiftUI

enum LuskoScreenshotFolders {
    /// Where screenshots are saved now.
    static func wanted() -> [String] {
        CFPreferencesAppSynchronize("com.apple.screencapture" as CFString)
        return LuskoBarScreenshotFiles.folders(
            luskoFolder: UserDefaults.standard.string(forKey: DefaultsKey.screenshotSaveFolder) ?? "",
            systemFolder: CFPreferencesCopyAppValue("location" as CFString, "com.apple.screencapture" as CFString) as? String ?? "",
            home: NSHomeDirectory(),
            isDirectory: CommandBarFileSearch.isSearchableDirectory)
    }

    /// The ones the bar may search.
    static func granted() -> [String] {
        let asked = UserDefaults.standard.string(forKey: DefaultsKey.commandBarScreenshotFileFolders) ?? ""
        return asked.isEmpty ? [] : LuskoBarScreenshotFiles.granted(wanted(), asked: asked)
    }

    /// Lists each folder, which is what makes macOS ask. Off the main thread: the call waits for the answer.
    static func ask(_ folders: [String], then: @escaping (_ allowed: Bool) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let answers = folders.map { (try? FileManager.default.contentsOfDirectory(atPath: $0)) != nil }
            DispatchQueue.main.async { then(!answers.contains(false)) }
        }
    }
}

struct LuskoAddDownloadsButton: View {
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(DefaultsKey.commandBarFileScopes) private var scopesRaw = ""
    @State private var denied = false

    var body: some View {
        let text = LuskoBarFilesStrings.current(l10n.language)
        if !LuskoBarScreenshotFiles.coversDownloads(CommandBarFileSearchSupport.decodeList(scopesRaw), home: NSHomeDirectory()) {
            Button {
                LuskoScreenshotFolders.ask([NSHomeDirectory() + "/Downloads"]) { allowed in
                    denied = !allowed
                    guard allowed else { return }
                    scopesRaw = CommandBarFileSearchSupport.encodeList(
                        CommandBarFileSearchSupport.decodeList(scopesRaw) + ["~/Downloads"])
                    CommandBarService.shared.syncWithPreferences()
                }
            } label: {
                Label(text.addDownloads, systemImage: "arrow.down.circle")
            }
            if denied {
                Text(text.denied)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }
}

struct LuskoScreenshotFilesToggle: View {
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(DefaultsKey.commandBarScreenshotFileFolders) private var asked = ""
    @State private var folders: [String] = []
    @State private var denied = false

    var body: some View {
        let text = LuskoBarFilesStrings.current(l10n.language)
        VStack(alignment: .leading, spacing: 4) {
            Toggle(text.screenshotToggle, isOn: Binding(
                get: { LuskoBarScreenshotFiles.isOn(folders, asked: asked) },
                set: { turn($0) }))
                .disabled(folders.isEmpty)
            Text(([text.screenshotCaption] + folders.map {
                CommandBarFileSearchSupport.abbreviating($0, homeDirectory: NSHomeDirectory())
            }).joined(separator: " "))
                .font(.caption)
                .foregroundStyle(.secondary)
            if denied {
                Text(text.denied)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .onAppear { folders = LuskoScreenshotFolders.wanted() }
    }

    private func turn(_ on: Bool) {
        denied = false
        guard on else {
            asked = ""
            return
        }
        let wanted = LuskoScreenshotFolders.wanted()
        folders = wanted
        LuskoScreenshotFolders.ask(wanted) { allowed in
            denied = !allowed
            if allowed { asked = CommandBarFileSearchSupport.encodeList(wanted) }
        }
    }
}
