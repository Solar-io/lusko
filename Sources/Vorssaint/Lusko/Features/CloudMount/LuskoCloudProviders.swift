// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H1, extended by H7. The provider table (docs/lusko/WPH-CLOUD-MOUNT.md §3,
// port of Stash `app/browser/cloud/providers.ts`). v1 carries Google Drive, OneDrive,
// Dropbox (OAuth) and S3-compatible, WebDAV, SFTP (forms). H7 adds Box and pCloud
// (OAuth) and Backblaze B2 and FTP (forms). Every `rcloneType` must be in the helper's
// pinned `BACKENDS` (Vendor/rclone/PIN); a shell test checks it.
//
// TEST-LINKED and PURE. It names field KEYS and whether a field is secret. It
// never holds a value. The OAuth host allow-list is Stash's `PROVIDER_HOSTS`
// (`app/browser/cloud/setup.ts:104`), so a sign-in page on any other host is refused.
//
// The rclone backend names are rclone's own (`drive`, `onedrive`, `dropbox`,
// `s3`, `webdav`, `sftp`); a mismatch here fails at `config/create`, loudly.

import Foundation

/// The v1 provider kinds. The raw value is what `config.json` stores as `type`.
enum LuskoCloudProviderKind: String, CaseIterable, Equatable, Sendable {
    case drive
    case onedrive
    case dropbox
    case s3
    case webdav
    case sftp
    case box
    case pcloud
    case b2
    case ftp
    /// WP-H/MEGA M3. The account is the MEGA SDK session Lusko already holds; the mount goes
    /// through the SDK's own WebDAV server (docs/lusko/WPH-MEGA-MOUNT.md).
    case mega
}

/// One input a form-based provider asks for. Only the KEY and the secret flag
/// are here. A secret value is passed once to rc `config/create` and never stored.
struct LuskoCloudFormField: Equatable, Sendable {
    let key: String
    let isSecret: Bool
    let isRequired: Bool
}

enum LuskoCloudAuth: Equatable, Sendable {
    /// Sign in through the browser. `hosts` is the allow-list for the provider's
    /// sign-in page. The check is exact host match, never suffix match.
    case oauth(hosts: [String])
    /// Typed into the add-account sheet.
    case form([LuskoCloudFormField])
    /// MEGA SDK sign-in (email, password, 2FA code) through `LuskoMegaLoginFlow`. Nothing is
    /// ever handed to rclone: the mount reaches the account over the SDK's local WebDAV server.
    case megaSDK
}

struct LuskoCloudProvider: Equatable, Sendable {
    let kind: LuskoCloudProviderKind
    /// rclone's backend name, used as the `type` in `config/create`.
    let rcloneType: String
    /// Shown in the provider grid and the account card.
    let title: String
    let auth: LuskoCloudAuth
}

enum LuskoCloudProviders {
    static let all: [LuskoCloudProvider] = [
        LuskoCloudProvider(
            kind: .drive, rcloneType: "drive", title: "Google Drive",
            auth: .oauth(hosts: ["accounts.google.com"])),
        LuskoCloudProvider(
            kind: .onedrive, rcloneType: "onedrive", title: "OneDrive",
            auth: .oauth(hosts: ["login.microsoftonline.com", "login.live.com"])),
        LuskoCloudProvider(
            kind: .dropbox, rcloneType: "dropbox", title: "Dropbox",
            auth: .oauth(hosts: ["www.dropbox.com"])),
        LuskoCloudProvider(
            kind: .s3, rcloneType: "s3", title: "S3-compatible",
            auth: .form([
                LuskoCloudFormField(key: "provider", isSecret: false, isRequired: true),
                LuskoCloudFormField(key: "access_key_id", isSecret: false, isRequired: true),
                LuskoCloudFormField(key: "secret_access_key", isSecret: true, isRequired: true),
                LuskoCloudFormField(key: "region", isSecret: false, isRequired: false),
                LuskoCloudFormField(key: "endpoint", isSecret: false, isRequired: false),
            ])),
        LuskoCloudProvider(
            kind: .webdav, rcloneType: "webdav", title: "WebDAV",
            auth: .form([
                LuskoCloudFormField(key: "url", isSecret: false, isRequired: true),
                LuskoCloudFormField(key: "vendor", isSecret: false, isRequired: false),
                LuskoCloudFormField(key: "user", isSecret: false, isRequired: false),
                LuskoCloudFormField(key: "pass", isSecret: true, isRequired: false),
            ])),
        LuskoCloudProvider(
            kind: .sftp, rcloneType: "sftp", title: "SFTP",
            auth: .form([
                LuskoCloudFormField(key: "host", isSecret: false, isRequired: true),
                LuskoCloudFormField(key: "port", isSecret: false, isRequired: false),
                LuskoCloudFormField(key: "user", isSecret: false, isRequired: true),
                LuskoCloudFormField(key: "key_file", isSecret: false, isRequired: false),
                LuskoCloudFormField(key: "pass", isSecret: true, isRequired: false),
            ])),
        // H7. Box's authorize page: rclone 1.75.1 backend/box/box.go:71 (AuthURL
        // https://app.box.com/api/oauth2/authorize, redirect at :75). The JWT
        // `box_config_file` path is never offered: it is not an OAuth sign-in.
        LuskoCloudProvider(
            kind: .box, rcloneType: "box", title: "Box",
            auth: .oauth(hosts: ["app.box.com"])),
        // H7. pCloud's authorize page: backend/pcloud/pcloud.go:53 (AuthURL
        // https://my.pcloud.com/oauth2/authorize). Its redirect is localhost (:57); the
        // loopback server on 127.0.0.1:53682 is the same for every provider.
        LuskoCloudProvider(
            kind: .pcloud, rcloneType: "pcloud", title: "pCloud",
            auth: .oauth(hosts: ["my.pcloud.com"])),
        // H7. backend/b2/b2.go:87 (`account`, Sensitive) and :92 (`key`, Sensitive).
        // Both are marked secret: they are passed once and never kept in config.json.
        LuskoCloudProvider(
            kind: .b2, rcloneType: "b2", title: "Backblaze B2",
            auth: .form([
                LuskoCloudFormField(key: "account", isSecret: true, isRequired: true),
                LuskoCloudFormField(key: "key", isSecret: true, isRequired: true),
            ])),
        // H7. backend/ftp/ftp.go: host (:53, required), user (:58), port (:63, default 21),
        // pass (:67, IsPassword), and the TLS mode as two booleans, `tls` (implicit, :71)
        // and `explicit_tls` (:80). The form's single `tls` choice maps to those two.
        LuskoCloudProvider(
            kind: .ftp, rcloneType: "ftp", title: "FTP",
            auth: .form([
                LuskoCloudFormField(key: "host", isSecret: false, isRequired: true),
                LuskoCloudFormField(key: "port", isSecret: false, isRequired: false),
                LuskoCloudFormField(key: "user", isSecret: false, isRequired: false),
                LuskoCloudFormField(key: "pass", isSecret: true, isRequired: false),
                LuskoCloudFormField(key: "tls", isSecret: false, isRequired: false),
            ])),
        // WP-H/MEGA M3. The rclone remote is a `webdav` remote that points at the SDK's local WebDAV
        // server (a backend already in the helper's BACKENDS). The sign-in fields are the sheet's own
        // and are never sent to rclone.
        LuskoCloudProvider(kind: .mega, rcloneType: "webdav", title: "MEGA", auth: .megaSDK),
    ]

    /// The MEGA sheet's fields. `password` is optional because a Capture+ sign-in that is already in
    /// the Keychain makes adding the mount one click; `code` is asked for only when MEGA wants it.
    static let megaFields: [LuskoCloudFormField] = [
        LuskoCloudFormField(key: "email", isSecret: false, isRequired: true),
        LuskoCloudFormField(key: "password", isSecret: true, isRequired: false),
        LuskoCloudFormField(key: "code", isSecret: true, isRequired: false),
    ]

    static func provider(for kind: LuskoCloudProviderKind) -> LuskoCloudProvider {
        // The table is exhaustive over `LuskoCloudProviderKind` by construction.
        all.first { $0.kind == kind } ?? all[0]
    }

    /// Whether a sign-in page URL may be opened. HTTPS only, no user info, and the
    /// host must equal an allow-listed host exactly. `accounts.google.com.evil.example`
    /// is refused because it only ends with the allowed name.
    static func isAllowedOAuthURL(_ url: URL, for kind: LuskoCloudProviderKind) -> Bool {
        guard case .oauth(let hosts) = provider(for: kind).auth else { return false }
        guard url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil,
              let host = url.host?.lowercased() else { return false }
        return hosts.contains(host)
    }
}
