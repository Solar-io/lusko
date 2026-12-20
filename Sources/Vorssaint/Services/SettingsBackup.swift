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
    /// Shows the save panel and writes the file. nil = user cancelled.
    @discardableResult
    static func runExportPanel() -> Bool? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(AppInfo.name) Settings.plist" // LUSKO: rename, docs/lusko/BRANDING.md
        panel.allowedContentTypes = [.propertyList]
        panel.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        ScratchpadService.shared.prepareForSettingsBackup()
        guard let data = SettingsBackupSupport.exportData() else { return false }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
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

    /// Reads and validates a backup; nil when the file is not one of ours.
    static func readSettings(at url: URL) -> [String: Any]? {
        guard let payload = readPayload(at: url) else { return nil }
        return SettingsBackupSupport.sanitizedSettings(from: payload)
    }

    /// LUSKO: the Lusko half of a backup (empty for a file without one).
    static func readLuskoExtras(at url: URL) -> LuskoSettingsBundle.Extras {
        readPayload(at: url).map(LuskoSettingsBundle.extras(from:)) ?? LuskoSettingsBundle.Extras()
    }

    private static func readPayload(at url: URL) -> [String: Any]? {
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
        guard let data = coordinatedData ?? (try? Data(contentsOf: url)),
              let payload = try? PropertyListSerialization.propertyList(from: data,
                                                                        options: [],
                                                                        format: nil) as? [String: Any]
        else { return nil }
        return payload
    }

    /// Replaces the preferences and files with the backup's, then relaunches.
    /// Nothing this session still holds may be written over the restored files on
    /// the way out, so the clipboard history stops persisting before anything is
    /// written, and the scratchpad drops its in-memory document after the write.
    static func applyAndRelaunch(settings: [String: Any], mixer: LuskoSettingsBundle.Extras = LuskoSettingsBundle.Extras()) {
        let clipboard = AppFeature.clipboardHistory.isAvailable ? ClipboardHistoryService.shared : nil
        clipboard?.suspendPersistence()
        guard SettingsBackupSupport.restore(settings: settings, mixer: mixer, into: .standard,
                                            domainName: Bundle.main.bundleIdentifier,
                                            container: LuskoConfigPaths.containerURL)
        else {
            clipboard?.resumePersistence()
            return
        }
        ScratchpadService.shared.prepareForSettingsRestore()
        FeatureRuntime.shared.relaunchApp()
    }
}
