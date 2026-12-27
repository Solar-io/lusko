// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import UniformTypeIdentifiers

/// Settings backup: writes the exportable preferences to a plist and brings
/// one back in. Importing replaces the current preferences and relaunches, so
/// every service, panel and status item comes back from a clean state instead
/// of chasing 25 live re-syncs. The file itself is built and applied by
/// `SettingsBackupSupport`, which the unit tests compile.
enum SettingsBackup {
    /// LUSKO: what an export came to; a failure says why and what to do.
    enum ExportOutcome: Equatable {
        case saved
        case failed(String)
    }

    /// Shows the save panel and writes the file. nil = user cancelled.
    @discardableResult
    static func runExportPanel() -> ExportOutcome? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(AppInfo.name) Settings.plist" // LUSKO: rename, docs/lusko/BRANDING.md
        panel.allowedContentTypes = [.propertyList]
        panel.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        ScratchpadService.shared.prepareForSettingsBackup()
        guard let data = SettingsBackupSupport.exportData() else {
            LuskoAppLog.shared.add("backup", "Export failed: \(LuskoStrings.nightlyCouldNotBuild)")
            return .failed(LuskoStrings.nightlyCouldNotBuild)
        }
        do {
            try data.write(to: url, options: .atomic)
            LuskoAppLog.shared.add("backup", "Settings exported.")
            return .saved
        } catch {
            LuskoAppLog.shared.add("backup", "Export to \(url.path) failed: \(error.localizedDescription)")
            return .failed(LuskoFailureReason.describe(error))
        }
    }

    /// Shows the open panel; nil = user cancelled.
    static func runImportPanel() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.propertyList, .xml]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    /// Reads and validates a backup, or says why it cannot be imported.
    /// LUSKO: with the Lusko half of the backup (empty for a file without one).
    static func readBackup(at url: URL)
        -> Result<(settings: [String: Any], mixer: LuskoSettingsBundle.Extras), LuskoBackupFileFailure> {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                url.stopAccessingSecurityScopedResource()
            }
        }
        var coordinatedData: Data?
        let coordinator = NSFileCoordinator()
        var error: NSError?
        coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &error) { readURL in
            coordinatedData = try? Data(contentsOf: readURL)
        }
        let result: Result<[String: Any], LuskoBackupFileFailure>
        do {
            result = LuskoBackupFileFailure.payload(from: try coordinatedData ?? Data(contentsOf: url))
        } catch {
            result = .failure(.unreadable(LuskoFailureReason.describe(error)))
        }
        if case .failure(let failure) = result {
            LuskoAppLog.shared.add("restore", "Could not import \(url.path): \(failure.message)")
        }
        return result.map {
            (SettingsBackupSupport.sanitizedSettings(from: $0) ?? [:], LuskoSettingsBundle.extras(from: $0))
        }
    }

    /// Replaces the preferences and files with the backup's, then relaunches.
    /// Nothing this session still holds may be written over the restored files on
    /// the way out, so the clipboard history stops persisting before anything is
    /// written, and the scratchpad drops its in-memory document after the write.
    /// LUSKO: returns why the restore failed; on success the app relaunches.
    static func applyAndRelaunch(settings: [String: Any],
                                 mixer: LuskoSettingsBundle.Extras = LuskoSettingsBundle.Extras()) -> String? {
        let clipboard = AppFeature.clipboardHistory.isAvailable ? ClipboardHistoryService.shared : nil
        clipboard?.suspendPersistence()
        if let error = SettingsBackupSupport.restoreError(settings: settings, mixer: mixer, into: .standard,
                                                          domainName: Bundle.main.bundleIdentifier,
                                                          container: LuskoConfigPaths.containerURL) {
            clipboard?.resumePersistence()
            LuskoAppLog.shared.add("restore", "Restore failed: \(error.localizedDescription)")
            return LuskoStrings.restoreFailed(LuskoFailureReason.describe(error))
        }
        LuskoAppLog.shared.add("restore", "Settings restored from a backup.")
        ScratchpadService.shared.prepareForSettingsRestore()
        FeatureRuntime.shared.relaunchApp()
        return nil
    }
}
