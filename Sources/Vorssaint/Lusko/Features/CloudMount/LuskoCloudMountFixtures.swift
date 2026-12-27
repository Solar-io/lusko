// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H5. Named fixture states for the Settings page, the panel section and
// the Add account sheet (docs/lusko/WPH-CLOUD-MOUNT.md §11 H5 AC1, §18).
//
// TEST-LINKED and PURE. A fixture is a `LuskoCloudSurfaceFacts` value (or a sheet
// step), so the SAME function the app uses (`LuskoCloudSurface.page`) turns it into
// what is drawn. Nothing here touches rclone, a mount, the network or the Keychain.
// The unit suite drives every fixture through the model; the renderer
// (`Tools/lusko-wph-h5-render.sh`) draws every fixture to a PNG in light and dark.
//
// Real-looking content, never lorem ipsum: the account names are the ones the maintainer's
// design doc uses (Dropbox, Google Drive, OneDrive, a Backblaze-style S3 bucket, a
// Nextcloud WebDAV share, a home server over SFTP).

import Foundation

enum LuskoCloudMountFixtures {
    // MARK: Accounts

    static func account(_ id: String, _ label: String, _ type: LuskoCloudProviderKind,
                        mountName: String? = nil, readOnly: Bool = false,
                        cacheMode: LuskoCloudCacheMode = .cacheFiles, cacheMaxGB: Int = 5,
                        mountAtLaunch: Bool = false) -> LuskoCloudAccount {
        var account = LuskoCloudAccount(id: id, label: label, type: type, mountName: mountName ?? label)
        account.readOnly = readOnly
        account.cacheMode = cacheMode
        account.cacheMaxGB = cacheMaxGB
        account.mountAtLaunch = mountAtLaunch
        account.createdAt = "2026-10-13T18:00:00Z"
        return account
    }

    static let dropbox = account("dropbox", "Dropbox", .dropbox, mountAtLaunch: true)
    static let drive = account("google-drive", "Google Drive", .drive, cacheMaxGB: 10)
    static let onedrive = account("onedrive-work", "OneDrive (Work)", .onedrive, mountName: "OneDrive Work")
    static let photos = account("photo-archive", "Photo archive", .s3, readOnly: true, cacheMode: .stream)
    static let nextcloud = account("nextcloud", "Nextcloud", .webdav)
    static let homeServer = account("home-server", "Home server", .sftp)

    static func snapshot(_ id: String, _ status: LuskoMountStatus, pending: Int = 0,
                         outOfSpace: Bool = false, login: LuskoCloudLoginReason? = nil) -> LuskoMountSnapshot {
        var snapshot = LuskoMountSnapshot(accountID: id)
        snapshot.status = status
        snapshot.pendingUploads = pending
        snapshot.outOfSpace = outOfSpace
        snapshot.loginReason = login
        return snapshot
    }

    static let gigabyte: Int64 = 1_000_000_000

    // MARK: Page and panel fixtures

    /// One fixture per row of the §7.5 status list and error table, plus the
    /// page-wide states. The name is the PNG file name.
    static let pages: [(name: String, facts: LuskoCloudSurfaceFacts)] = [
        ("first-use", LuskoCloudSurfaceFacts()),
        ("everyday", everyday),
        ("mounted", single(dropbox, snapshot(dropbox.id, .mounted),
                           usage: LuskoCloudUsage(usedBytes: 41_200_000_000, totalBytes: 2_000 * gigabyte))),
        ("not-mounted", single(dropbox, snapshot(dropbox.id, .unmounted))),
        ("mounting", single(dropbox, snapshot(dropbox.id, .mounting))),
        ("uploading", single(dropbox, snapshot(dropbox.id, .mounted, pending: 3))),
        ("upload-failing", single(dropbox, {
            var failing = snapshot(dropbox.id, .mounted, pending: 1)
            failing.uploadFailure = LuskoCloudUploadFailure(files: 1, reason: .network)
            return failing
        }())),
        ("finishing-uploads", single(dropbox, snapshot(dropbox.id, .finishingUploads(3), pending: 3))),
        ("offline", offline),
        ("reconnecting", single(dropbox, snapshot(dropbox.id, .reconnecting))),
        ("signed-out", single(onedrive, snapshot(onedrive.id, .unmounted, login: .authExpired))),
        ("storage-full", single(dropbox, snapshot(dropbox.id, .mounted, pending: 2, outOfSpace: true),
                                usage: LuskoCloudUsage(usedBytes: 2_000 * gigabyte, totalBytes: 2_000 * gigabyte))),
        ("rate-limited", single(drive, snapshot(drive.id, .mounted, login: .rateLimited))),
        ("in-use", single(dropbox, snapshot(dropbox.id, .failed(.busy)))),
        ("mount-failed", single(nextcloud, snapshot(nextcloud.id, .failed(.mountTimedOut)))),
        ("stopped", parked),
        ("helper-missing", helperMissing),
        ("unencrypted-config", unencrypted),
    ]

    static func single(_ account: LuskoCloudAccount, _ snapshot: LuskoMountSnapshot,
                       usage: LuskoCloudUsage? = nil) -> LuskoCloudSurfaceFacts {
        var facts = LuskoCloudSurfaceFacts()
        facts.accounts = [account]
        facts.snapshots = [account.id: snapshot]
        if let usage { facts.usage = [account.id: usage] }
        return facts
    }

    /// The everyday view: three accounts, two mounted, one uploading.
    static var everyday: LuskoCloudSurfaceFacts {
        var facts = LuskoCloudSurfaceFacts()
        facts.accounts = [dropbox, drive, photos]
        facts.snapshots = [
            dropbox.id: snapshot(dropbox.id, .mounted, pending: 3),
            drive.id: snapshot(drive.id, .mounted),
            photos.id: snapshot(photos.id, .unmounted),
        ]
        facts.usage = [
            dropbox.id: LuskoCloudUsage(usedBytes: 41_200_000_000, totalBytes: 2_000 * gigabyte),
            drive.id: LuskoCloudUsage(usedBytes: 12_700_000_000, totalBytes: 15 * gigabyte),
        ]
        return facts
    }

    static var offline: LuskoCloudSurfaceFacts {
        var facts = single(dropbox, snapshot(dropbox.id, .mounted))
        facts.networkOffline = true
        return facts
    }

    static var parked: LuskoCloudSurfaceFacts {
        var facts = LuskoCloudSurfaceFacts()
        facts.accounts = [dropbox, drive]
        facts.snapshots = [dropbox.id: snapshot(dropbox.id, .failed(.helperParked)),
                           drive.id: snapshot(drive.id, .unmounted)]
        facts.availability = .parked
        return facts
    }

    static var helperMissing: LuskoCloudSurfaceFacts {
        var facts = LuskoCloudSurfaceFacts()
        facts.accounts = [dropbox, homeServer]
        facts.availability = .helperMissing
        return facts
    }

    static var unencrypted: LuskoCloudSurfaceFacts {
        var facts = LuskoCloudSurfaceFacts()
        facts.accounts = [dropbox]
        facts.availability = .unencryptedConfig
        return facts
    }

    // MARK: Sheet fixtures

    struct Sheet: Equatable, Sendable {
        let name: String
        let step: LuskoCloudSetupStep
        let kind: LuskoCloudProviderKind?
        let mode: LuskoCloudSetupMode
        let label: String
        let fields: [String: String]
        let advancedOpen: Bool
        let issues: [LuskoCloudFormIssue]
    }

    static let sheets: [Sheet] = [
        Sheet(name: "sheet-choose-provider", step: .chooseProvider, kind: nil, mode: .add,
              label: "", fields: [:], advancedOpen: false, issues: []),
        Sheet(name: "sheet-oauth-details", step: .details, kind: .dropbox, mode: .add,
              label: "Dropbox", fields: [:], advancedOpen: true, issues: []),
        Sheet(name: "sheet-s3-details", step: .details, kind: .s3, mode: .add,
              label: "Photo archive",
              fields: ["provider": "Wasabi", "access_key_id": "WAS4EXAMPLE7Q2", "secret_access_key": "",
                       "region": "us-east-1", "endpoint": ""],
              advancedOpen: false, issues: [.fieldMissing("secret_access_key")]),
        Sheet(name: "sheet-sftp-details", step: .details, kind: .sftp, mode: .add,
              label: "Home server", fields: ["host": "files.example.test", "user": "tester", "key_file": "~/.ssh/id_ed25519"],
              advancedOpen: false, issues: []),
        Sheet(name: "sheet-port-busy", step: .session(.failed(.portBusy)), kind: .drive, mode: .add,
              label: "Google Drive", fields: [:], advancedOpen: false, issues: []),
        Sheet(name: "sheet-waiting-for-browser", step: .session(.waitingForSignIn), kind: .dropbox, mode: .add,
              label: "Dropbox", fields: [:], advancedOpen: false, issues: []),
        Sheet(name: "sheet-checking", step: .session(.testing), kind: .webdav, mode: .add,
              label: "Nextcloud", fields: [:], advancedOpen: false, issues: []),
        Sheet(name: "sheet-refused", step: .session(.failed(.refused(.badCredentials))), kind: .webdav, mode: .add,
              label: "Nextcloud", fields: [:], advancedOpen: false, issues: []),
        Sheet(name: "sheet-connected", step: .session(.done), kind: .dropbox, mode: .add,
              label: "Dropbox", fields: [:], advancedOpen: false, issues: []),
        Sheet(name: "sheet-sign-in-again", step: .details, kind: .onedrive, mode: .reconnect(label: "OneDrive (Work)"),
              label: "OneDrive (Work)", fields: [:], advancedOpen: false, issues: []),
    ]
}
