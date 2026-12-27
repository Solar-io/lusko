// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// Advanced page: a clean way to reset every permission the app holds, and a
/// full self-uninstall. Both actions are confirmation-gated and scoped entirely
/// to this app (see `SelfUninstall`).
struct AdvancedSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @State private var showClearConfirm = false
    @State private var showUninstallConfirm = false
    @State private var uninstallFailed = false
    @State private var uninstallFailedBody = ""
    @State private var working = false
    @State private var cleared: Bool?
    @State private var exported: SettingsBackup.ExportOutcome?  // LUSKO: with the reason for a failure
    @State private var importFailure: String?  // LUSKO: why the chosen file cannot be imported
    @State private var restoreFailure: String?  // LUSKO: why applying it failed
    @State private var pendingImport: [String: Any]?
    @State private var pendingLusko = LuskoSettingsBundle.Extras()  // LUSKO: Lusko's own preferences and files from the chosen file
    @State private var showImportConfirm = false

    private var backup: BackupFeatureStrings {
        FeatureStrings.backup(l10n.language)
    }

    var body: some View {
        Form {
            Section(backup.title) {
                Text(backup.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(LuskoStrings.backupLuskoNote)  // LUSKO: what the file adds, and what it never holds
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button {
                        importFailure = nil
                        exported = SettingsBackup.runExportPanel()
                    } label: {
                        Label(backup.exportButton, systemImage: "square.and.arrow.up")
                    }
                    Button {
                        exported = nil
                        importFailure = nil
                        restoreFailure = nil
                        guard let url = SettingsBackup.runImportPanel() else { return }
                        switch SettingsBackup.readBackup(at: url) {
                        case .success(let file):
                            pendingImport = file.settings
                            pendingLusko = file.mixer
                            showImportConfirm = true
                        case .failure(let failure):
                            importFailure = failure == .notABackup
                                ? "\(backup.invalidFile)\n\(failure.message)" : failure.message
                        }
                    } label: {
                        Label(backup.importButton, systemImage: "square.and.arrow.down")
                    }
                }
                if exported == .saved {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        Text(backup.exported).font(.caption).foregroundStyle(.green)
                    }
                } else if case .failed(let reason) = exported {
                    Text("\(backup.exportFailed)\n\(reason)")  // LUSKO: say why
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .textSelection(.enabled)
                }
                if let message = importFailure ?? restoreFailure {  // LUSKO: say why
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .textSelection(.enabled)
                }
                Text(LuskoStrings.goBackWhere)  // LUSKO: where Go back is
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            LuskoNightlyBackupSection()  // LUSKO: nightly local backup (folder, retention, last run, Back up now)

            Section(l10n.s.advancedResetSection) {
                Text(l10n.s.advancedResetDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(role: .destructive) {
                    showClearConfirm = true
                } label: {
                    Label(l10n.s.advancedClearButton, systemImage: "lock.slash")
                }
                .disabled(working)
                if cleared == true {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        Text(l10n.s.advancedCleared).font(.caption).foregroundStyle(.green)
                    }
                } else if cleared == false {
                    Text(l10n.s.advancedClearFailed)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            LuskoSelfSupportSections()  // LUSKO: the app log, and a reset to a clean start

            Section(l10n.s.advancedUninstallSection) {
                Text(l10n.s.advancedUninstallDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(role: .destructive) {
                    let secrets = LuskoSecretsUninstall.present(  // LUSKO
                        in: SelfUninstall.secretServices, developerBuild: AppInfo.isDeveloperBuild)
                    if !secrets.isEmpty {
                        askToUninstall(naming: secrets)
                    } else {
                        showUninstallConfirm = true
                    }
                } label: {
                    Label(l10n.s.advancedUninstallButton, systemImage: "trash")
                }
                .disabled(working)
            }
        }
        .formStyle(.mixer)  // LUSKO: sections on Lusko cards, not the system grey box (Lusko/Bridge/LuskoTheme.swift)
        .alert(l10n.s.advancedClearConfirmTitle, isPresented: $showClearConfirm) {
            Button(l10n.s.uninstallerCancel, role: .cancel) {}
            Button(l10n.s.advancedClearButton, role: .destructive) {
                working = true
                cleared = nil
                SelfUninstall.clearPermissions { succeeded in
                    working = false
                    cleared = succeeded
                }
            }
        } message: {
            Text(l10n.s.advancedClearConfirmBody)
        }
        .alert(l10n.s.advancedUninstallConfirmTitle, isPresented: $showUninstallConfirm) {
            Button(l10n.s.uninstallerCancel, role: .cancel) {}
            Button(LuskoStrings.uninstallExportFirst) { exported = SettingsBackup.runExportPanel() }  // LUSKO
            Button(l10n.s.advancedUninstallButton, role: .destructive) { uninstall(deletingSecrets: false) }
        } message: {
            Text(LuskoStrings.uninstallConfirmBody)  // LUSKO: names what goes
        }
        .alert(l10n.s.advancedUninstallFailedTitle, isPresented: $uninstallFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(uninstallFailedBody)
        }
        .alert(backup.importConfirmTitle, isPresented: $showImportConfirm) {
            Button(l10n.s.uninstallerCancel, role: .cancel) { pendingImport = nil }
            Button(backup.importAction) {
                if let pendingImport {
                    restoreFailure = SettingsBackup.applyAndRelaunch(settings: pendingImport, mixer: pendingLusko)
                }
            }
        } message: {
            Text((SettingsBackupSupport.omitsDynamicIslandSettings(pendingImport ?? [:])
                 ? backup.importMissingIslandBody : backup.importConfirmBody)
                 + (pendingLusko.isEmpty ? "" : "\n\n" + LuskoStrings.backupLuskoImportNote))
        }
    }

    /// LUSKO: the same question when there are secrets in the Keychain. Its own alert because a SwiftUI one
    /// shows three buttons at most and has no box to tick; unticked, the secrets are kept.
    private func askToUninstall(naming secrets: [LuskoSecretsUninstall.Kind]) {
        let alert = NSAlert()
        alert.messageText = l10n.s.advancedUninstallConfirmTitle
        alert.informativeText = LuskoStrings.uninstallConfirmBody + LuskoStrings.uninstallSecretsBody(secrets)
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = LuskoStrings.uninstallDeleteSecrets
        alert.addButton(withTitle: l10n.s.advancedUninstallButton)
        alert.addButton(withTitle: LuskoStrings.uninstallExportFirst)
        alert.addButton(withTitle: l10n.s.uninstallerCancel).keyEquivalent = "\u{1b}"
        switch alert.runModal() {
        case .alertFirstButtonReturn: uninstall(deletingSecrets: alert.suppressionButton?.state == .on)
        case .alertSecondButtonReturn: exported = SettingsBackup.runExportPanel()
        default: break
        }
    }

    private func uninstall(deletingSecrets: Bool) {
        working = true
        SelfUninstall.uninstallCompletely(deletingSecrets: deletingSecrets) { body in
            working = false
            uninstallFailedBody = body
            // Stopping leaves the Mac exactly as it was, so the only
            // thing left to do is say so: the button going quiet on
            // its own reads as the app ignoring the request.
            uninstallFailed = true
        }
    }
}
