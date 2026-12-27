// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Settings > Advanced: the app log (view, copy, save) and the reset to a clean start. The rules are in
// Lusko/Features/SelfSupport/, which is unit-tested; this is the SwiftUI and AppKit half.

import AppKit
import OSLog
import SwiftUI

enum LuskoSelfSupport {
    /// The launch half of a reset; called from main.swift before anything reads preferences or files.
    static func performPendingReset() {
        guard !LuskoMigration.isShellRun(CommandLine.arguments),
              let bundleID = Bundle.main.bundleIdentifier,
              let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
        else { return }
        LuskoReset.performIfPending(
            bundleID: bundleID, library: library, defaults: UserDefaults.standard,
            mouseJournal: MouseAccelerationRecovery.journalName,
            trash: { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) },
            log: { LuskoAppLog.shared.add("reset", $0) })
    }

    /// Records the request and restarts. On success the app quits; otherwise returns why nothing was reset.
    static func resetAndRelaunch() -> String? {
        guard let bundleID = Bundle.main.bundleIdentifier else { return LuskoStrings.adviceOther }
        guard !LuskoReset.hasMountedDrives(support: LuskoConfigPaths.containerURL,
                                           mountTable: LuskoProcessInspector.mountTable())
        else { return LuskoStrings.resetDrivesMounted }
        LuskoAppLog.shared.add("reset", "Reset requested.")
        LuskoReset.request(bundleID: bundleID, defaults: UserDefaults.standard) { FeatureRuntime.shared.relaunchApp() }
        LuskoAppLog.shared.add("reset", "Lusko did not restart, so nothing was reset.")
        return LuskoStrings.resetNotRestarted
    }

    /// The saved log file, then this run's entries from the system log. Reading the latter can take a
    /// moment, so call this off the main thread.
    static func logText() -> String {
        let header = "\(AppInfo.name) \(AppInfo.version), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)"
        let saved = LuskoAppLog.shared.text
        var session: [String] = []
        if let store = try? OSLogStore(scope: .currentProcessIdentifier), let entries = try? store.getEntries() {
            let own = Set([Bundle.main.bundleIdentifier, LuskoConfigPaths.logSubsystem].compactMap { $0 })
            let process = ProcessInfo.processInfo.processName
            for case let entry as OSLogEntryLog in entries
            where own.contains(entry.subsystem) || (entry.subsystem.isEmpty && entry.sender == process) {
                let time = ISO8601DateFormatter().string(from: entry.date)
                session.append("\(time) [\(entry.category)] \(ReportDiagnostics.scrub(entry.composedMessage))")
            }
        }
        let others = [("Cloud Mount (rcd.log)", LuskoConfigPaths.containerURL.appendingPathComponent("cloud/logs/rcd.log")),
                      ("Flash (Flash.log)", LuskoAppLog.shared.url.deletingLastPathComponent().appendingPathComponent("Flash.log"))]
            .flatMap { name, url in LuskoAppLog.tail(of: url).map { ["", name, $0] } ?? [] }
        return ([header, "", LuskoStrings.logSavedHeading, saved.isEmpty ? LuskoStrings.logEmpty : saved,
                 "", LuskoStrings.logSessionHeading,
                 session.isEmpty ? LuskoStrings.logEmpty : session.suffix(2_000).joined(separator: "\n")] + others)
            .joined(separator: "\n")
    }
}

private struct LuskoAppLogView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var saveFailure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(LuskoStrings.logTitle).font(.headline)
            // Opens at the newest lines; a short log still starts at the top.
            ScrollViewReader { proxy in
                ScrollView {
                    Text(text)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .id(0)
                }
                .onChange(of: text) { proxy.scrollTo(0, anchor: .bottom) }
            }
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
            if let saveFailure {
                Text(saveFailure).font(.caption).foregroundStyle(.orange)
            }
            HStack {
                Button(LuskoStrings.logRefresh) { load() }
                Button(LuskoStrings.logCopy) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
                Button(LuskoStrings.logSave) { save() }
                Spacer()
                Button(LuskoStrings.logClose) { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .frame(width: 620, height: 420)
        .onAppear { load() }
    }

    private func load() {
        Task {
            text = await Task.detached { LuskoSelfSupport.logText() }.value
        }
    }

    private func save() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(AppInfo.name) Log.txt"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Data(text.utf8).write(to: url, options: .atomic)
            saveFailure = nil
        } catch {
            saveFailure = LuskoFailureReason.describe(error)
        }
    }
}

/// The Advanced page sections for the log and the reset.
struct LuskoSelfSupportSections: View {
    @State private var showLog = false
    @State private var showReset = false
    @State private var failure = UserDefaults.standard.string(forKey: LuskoReset.failureKey)

    var body: some View {
        Section(LuskoStrings.logTitle) {
            Text(LuskoStrings.logDescription)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button { showLog = true } label: { Label(LuskoStrings.logView, systemImage: "doc.text.magnifyingglass") }
                .sheet(isPresented: $showLog) { LuskoAppLogView() }
        }
        Section(LuskoStrings.resetTitle) {
            Text(LuskoStrings.resetDescription)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(role: .destructive) { showReset = true } label: {
                Label(LuskoStrings.resetButton, systemImage: "arrow.counterclockwise")
            }
            if let failure {
                Text(failure).font(.caption).foregroundStyle(.orange).textSelection(.enabled)
            }
        }
        .alert(LuskoStrings.resetConfirmTitle, isPresented: $showReset) {
            Button(LuskoStrings.resetBackUpFirst) { backUpThenReset() }
            Button(LuskoStrings.resetWithoutBackup, role: .destructive) { reset() }
            Button(L10n.shared.s.uninstallerCancel, role: .cancel) {}
        } message: {
            Text(LuskoStrings.resetConfirmBody)
        }
    }

    /// A cancelled or failed backup stops here: nothing is reset.
    private func backUpThenReset() {
        switch SettingsBackup.runExportPanel() {
        case .saved: reset()
        case .failed(let reason): failure = LuskoStrings.resetNotDoneNoBackup(reason)
        case nil: break
        }
    }

    private func reset() {
        failure = LuskoSelfSupport.resetAndRelaunch()
    }
}
