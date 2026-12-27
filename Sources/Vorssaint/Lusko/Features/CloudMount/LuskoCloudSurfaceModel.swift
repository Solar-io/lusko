// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H5. What the Settings page and the menu bar panel SHOW, decided
// without drawing anything (docs/lusko/WPH-CLOUD-MOUNT.md §7.5, §18).
//
// TEST-LINKED and PURE (Foundation only). The SwiftUI in `Surface/` reads these
// values and never decides a label, a colour, an enabled flag or an action itself.
// That is what lets every status render from a fixture (`LuskoCloudMountFixtures`)
// with no rcd, no mount and no window server, and what lets the unit suite pin the
// wording.
//
// THE ONE RULE THAT IS EASY TO GET WRONG. H3's engine leaves a snapshot at
// `.failed(.busy)` (and `.unmountFailed`, `.unmountTimedOut`) when an UNMOUNT was
// refused, and in each of those cases the volume is STILL MOUNTED. A row must keep
// its switch on, keep "Show in Finder", and offer "Unmount anyway". The H1 reducer
// is therefore fed `isMounted` from `LuskoCloudSurface.isMounted`, not from
// `LuskoMountSnapshot.chip`, which reads every `.failed` as unmounted.

import Foundation

// MARK: - Small values

/// How a status tag is coloured. One accent (`progress`) plus status colours that
/// only appear where they mean something (the guide §3).
enum LuskoCloudTone: String, Equatable, Sendable {
    case neutral
    case positive
    case progress
    case caution
    case critical
}

/// The short outline tag: uppercase text in a thin border of its tone.
struct LuskoCloudTag: Equatable, Sendable {
    let text: String
    let tone: LuskoCloudTone
}

/// The one action a row or banner offers next to its message (the Capture+
/// "one line plus one action" pattern, §7.5).
enum LuskoCloudAction: Equatable, Sendable {
    case signInAgain
    case unmountAnyway
    case retryUpload
    case restart
    /// Opens the provider's own website (quota). Only for providers that have one.
    case openProvider(URL)
    /// Reveals the encrypted-config folder that Lusko refused to overwrite.
    case showConfigInFinder

    var title: String {
        switch self {
        case .signInAgain:        return LuskoCloudMountStrings.signInAgain
        case .unmountAnyway:      return LuskoCloudMountStrings.unmountAnyway
        case .retryUpload:        return LuskoCloudSurfaceStrings.retry
        case .restart:            return LuskoCloudMountStrings.restart
        case .openProvider:       return LuskoCloudSurfaceStrings.openWebsite
        case .showConfigInFinder: return LuskoCloudSurfaceStrings.showInFinder
        }
    }
}

/// Whether Cloud Mount can run at all, page-wide.
enum LuskoCloudAvailability: Equatable, Sendable {
    case ready
    /// The build carries no `lusko-rclone` (WP-H H0). Nothing can be mounted.
    case helperMissing
    /// Five crashes in five minutes (H2). Nothing restarts until the owner asks.
    case parked
    /// An rclone config without the encryption header exists. Lusko refuses to touch it.
    case unencryptedConfig
}

/// Storage use, when the provider reports it. Hidden when absent.
struct LuskoCloudUsage: Equatable, Sendable {
    var usedBytes: Int64
    var totalBytes: Int64?
}

/// The per-account options exactly as `config.json` holds them.
struct LuskoCloudAccountOptions: Equatable, Sendable {
    var readOnly: Bool
    var cacheMode: LuskoCloudCacheMode
    var cacheMaxGB: Int
    var mountAtLaunch: Bool
    var mountName: String

    init(_ account: LuskoCloudAccount) {
        readOnly = account.readOnly
        cacheMode = account.cacheMode
        cacheMaxGB = account.cacheMaxGB
        mountAtLaunch = account.mountAtLaunch
        mountName = account.mountName
    }
}

// MARK: - Inputs

/// Every fact the surfaces read. Plain values, so a fixture is just one of these.
struct LuskoCloudSurfaceFacts: Equatable, Sendable {
    var accounts: [LuskoCloudAccount] = []
    var snapshots: [String: LuskoMountSnapshot] = [:]
    var availability: LuskoCloudAvailability = .ready
    var networkOffline = false
    var usage: [String: LuskoCloudUsage] = [:]
    /// The mount root as the owner should read it: `~/Cloud`, never the expanded path.
    var mountRootDisplay = LuskoCloudVariant.release.defaultMountRoot
}

// MARK: - Outputs

struct LuskoCloudAccountRow: Equatable, Sendable, Identifiable {
    let id: String
    let title: String
    let providerTitle: String
    let symbolName: String
    /// `~/Cloud/Dropbox`.
    let location: String
    /// The grey line under the title: the provider and the location, or just the
    /// location when the account is named after its provider ("Dropbox").
    let subtitle: String
    let tag: LuskoCloudTag
    /// One sentence under the title, or nil when the tag says it all.
    let detail: String?
    let detailTone: LuskoCloudTone
    let action: LuskoCloudAction?
    /// The mount switch.
    let isOn: Bool
    let switchEnabled: Bool
    /// A mount or unmount is in flight.
    let isBusy: Bool
    let canShowInFinder: Bool
    /// "41.2 GB of 2 TB used", nil when the provider did not say.
    let usageText: String?
    /// 0...1 when a total is known.
    let usageFraction: Double?
    /// Whether this row needs the owner (counts toward the headline).
    let needsAttention: Bool
    /// Name in Finder cannot change while the volume is up: it IS the mount point.
    let canRename: Bool
    /// Remove is refused while mounted or while files still upload (§6.5).
    let canRemove: Bool
    let removeBlockedReason: String?
    let isOAuth: Bool
    let options: LuskoCloudAccountOptions
    let pendingUploads: Int
}

struct LuskoCloudBanner: Equatable, Sendable {
    let title: String
    let detail: String
    let tone: LuskoCloudTone
    let action: LuskoCloudAction?
}

struct LuskoCloudPage: Equatable, Sendable {
    /// Page-wide problem, shown above everything. Nil when Cloud Mount can run.
    let banner: LuskoCloudBanner?
    /// The sentence that answers "is everything fine?" in two seconds. Empty when a
    /// banner already says what is wrong.
    let headline: String
    /// The panel's one line above the rows: who needs the owner, or why to keep
    /// Lusko running. Nil when there is nothing to say.
    let panelNote: String?
    let rows: [LuskoCloudAccountRow]
    /// Total files waiting to upload, across accounts.
    let pendingUploads: Int
    /// The panel header tag ("UPLOADING 3"), nil when nothing is uploading.
    let panelTag: LuskoCloudTag?
    /// The full network explanation (§6.2) is shown on first use, before any account exists.
    let showsFirstUseExplainer: Bool
    let canAddAccount: Bool
}

// MARK: - Copy

enum LuskoCloudSurfaceStrings {
    static let showInFinder = "Show in Finder"
    static let openInFinder = "Open in Finder"
    static let openWebsite = "Open website"
    static let options = "Options"
    static let readOnly = "Read-only"
    static let readOnlyDetail = "Finder and other apps can open files but not change them."
    static let cache = "Cache"
    static let cacheFiles = "Cache files on this Mac"
    static let streamOnly = "Stream only"
    static let cacheDetailFull = "Files you open stay on this Mac, so they open fast and work offline."
    static let cacheDetailStream = "Files are read from the provider each time. Changes are still saved here first."
    static let cacheLimit = "Cache limit"
    static let mountAtLogin = "Mount when Lusko starts"
    static let nameInFinder = "Name in Finder"
    static let renameWhileMounted = "Unmount the account to change its name."
    static let changesApplyNextMount = "Changes apply the next time this account is mounted."
    static let removeAccount = "Remove Account…"
    static let removeWhileMounted = "Unmount the account before removing it."
    static let addAccount = LuskoCloudMountStrings.addAccount
    static let noAccounts = "No cloud accounts yet."
    static let panelNoAccounts = "No cloud accounts. Add one in Settings."
    static let openSettings = "Settings…"
    static let reconnecting = "Reconnecting to the provider. Cached files still open."

    static let firstUseTitle = "What Cloud Mount does on the network"
    /// The §6.2 exception, in full, before the first account exists.
    static let firstUseLines = [
        "While an account is mounted, Lusko talks to that provider: it lists folders, reads files you open, uploads what you save, and renews the sign-in about once an hour.",
        "Google Drive, OneDrive, Dropbox, Box and pCloud sign in in your browser, and Lusko only receives the provider's answer on this Mac. MEGA, S3, WebDAV, SFTP, Backblaze B2 and FTP ask for an email and password, access keys or a server password in Lusko instead.",
        "Those credentials stay on this Mac. Lusko keeps provider secrets only in an encrypted cloud config whose key is in your login Keychain, and keeps a MEGA sign-in as a session in the Keychain, never the password.",
        "Accounts that are not mounted make no network traffic. Nothing else is sent: no analytics and no update checks.",
        "A mounted account can be reached by other apps on this Mac, the same way they can open any folder you own.",
    ]

    static let helperMissingTitle = "Cloud Mount is not available in this build"
    static let helperMissingDetail = "This copy of Lusko was built without its cloud helper, so accounts cannot be mounted. Your saved accounts are kept."
    static let parkedTitle = "Cloud Mount stopped after repeated crashes"
    static let parkedDetail = "It will not start again by itself. Restart it to try again."
    static let unencryptedTitle = "Cloud Mount found a cloud config it will not change"
    static let unencryptedDetail = "The file is not encrypted, so Lusko will not overwrite it. Move it aside to let Cloud Mount create its own."

    static let tagMounted = "Mounted"
    static let tagNotMounted = "Not mounted"
    static let tagMounting = "Mounting"
    static let tagUnmounting = "Unmounting"
    static let tagOffline = "Offline"
    static let tagSignedOut = "Signed out"
    static let tagUploadFailing = "Upload failing"
    static let retry = "Retry"
    static func uploadFailing(_ count: Int, _ reason: LuskoUploadFailureReason) -> String {
        (count == 1 ? "1 file is not uploading. " : "\(count) files are not uploading. ")
            + reason.sentence + " The changes are still saved on this Mac."
    }
    static let tagStorageFull = "Storage full"
    static let tagSlowed = "Slowed down"
    static let tagQuota = "Quota reached"
    static let tagFolderTooLarge = "Folder too large"
    static let tagStopped = "Stopped"
    static let tagInUse = "In use"
    static let tagUnavailable = "Unavailable"
    static let tagFailed = "Not mounted"

    static func tagUploading(_ count: Int) -> String { "Uploading \(count)" }
    static func tagFinishing(_ count: Int) -> String { "Finishing \(count)" }

    static func signedOut(_ provider: String) -> String { "Signed out of \(provider)." }
    static func storageFull(_ provider: String) -> String { "\(provider) storage is full. Uploads are paused." }
    static func quotaReached(_ provider: String) -> String { "\(provider) transfer quota reached. Try again later." }
    static func slowed(_ provider: String) -> String { "\(provider) is slowing requests. Lusko will keep trying." }
    static let offline = "Offline: cached files only."
    static let inUse = "Files on this account are in use, so it was not unmounted."

    static func uploading(_ count: Int) -> String {
        count == 1 ? "1 file is uploading." : "\(count) files are uploading."
    }
    static func finishing(_ count: Int) -> String {
        count == 1 ? "Finishing 1 upload from last time." : "Finishing \(count) uploads from last time."
    }
    static func removeBlockedUploads(_ count: Int) -> String {
        count == 1 ? "1 file is still uploading. Remove the account after it finishes."
                   : "\(count) files are still uploading. Remove the account after they finish."
    }
    static func removeConfirmTitle(_ label: String) -> String { "Remove \(label)?" }
    static let removeConfirmDetail = "Lusko forgets this account and its sign-in. Nothing is deleted from the provider."
    static let removeConfirmButton = "Remove"

    static func usage(used: String, total: String?) -> String {
        total.map { "\(used) of \($0) used" } ?? "\(used) used"
    }

    static func cacheLimitValue(_ gigabytes: Int) -> String { "\(gigabytes) GB" }

    // Headlines: plain sentences, the first thing read.
    static let keepRunning = "Keep Lusko running until uploads finish."
    static func headlineAttention(_ names: [String]) -> String {
        if names.count == 1 { return "\(names[0]) needs you." }
        return "\(names.count) accounts need you."
    }
    static func headlineMounted(_ mounted: Int, of total: Int) -> String {
        if mounted == 0 { return total == 1 ? "Your account is not mounted." : "No accounts are mounted." }
        if mounted == total { return total == 1 ? "Your account is mounted." : "All \(total) accounts are mounted." }
        return "\(mounted) of \(total) accounts are mounted."
    }
}

// MARK: - Quit

/// The one call `AppDelegate.applicationShouldTerminate` makes (marker U3). Foundation
/// only, because upstream's own termination contract test copies that method's body
/// into the test binary, so whatever it names must link there. The app installs the
/// real question (`LuskoCloudQuitPrompt`, an NSAlert) at its first `sync()`; until
/// then, and in the test binary, nothing is asked and quitting proceeds as before.
enum LuskoCloudQuitHook {
    nonisolated(unsafe) static var ask: () -> Bool = { false }

    /// WP-I: other features' quit questions ride the same one AppDelegate line (a second marked
    /// line in upstream's termination path is what this avoids). Asked first, in order; the first
    /// to say "keep running" wins. Flash registers here, so a drive being written is asked about
    /// before an upload.
    nonisolated(unsafe) static var others: [() -> Bool] = []

    /// True when the owner chose to keep Lusko running so uploads can finish.
    static func shouldCancelQuit() -> Bool {
        for other in others where other() { return true }
        return ask() || LuskoDLQuitHook.shouldCancelQuit()  // WP-I: running downloads share the one AppDelegate call
    }
}

extension LuskoCloudQuitGate {
    /// Files not yet at their provider, across every account the engine knows about:
    /// mounted accounts' queues and the drains of unmounted ones (§6.5). The number
    /// `applicationShouldTerminate` asks about.
    static func pending(in snapshots: [LuskoMountSnapshot]) -> Int {
        snapshots.reduce(0) { total, snapshot in
            var count = snapshot.pendingUploads
            if case .finishingUploads(let n) = snapshot.status { count = max(count, n) }
            // WP-H/MEGA M4: a MEGA PUT the SDK is still uploading is a file that has not reached MEGA.
            // It is the same file rclone counts as in progress while it waits for the PUT's answer, so
            // the larger of the two is the count, never the sum.
            count = max(count, snapshot.sdkPuts)
            return total + max(0, count)
        }
    }
}

// MARK: - The decisions

enum LuskoCloudSurface {
    /// The provider's website, for the quota action. Form providers have none.
    static func website(for kind: LuskoCloudProviderKind) -> URL? {
        switch kind {
        case .dropbox:  return URL(string: "https://www.dropbox.com/")
        case .drive:    return URL(string: "https://drive.google.com/")
        case .onedrive: return URL(string: "https://onedrive.live.com/")
        case .box:      return URL(string: "https://app.box.com/")
        case .pcloud:   return URL(string: "https://www.pcloud.com/")
        case .mega:     return URL(string: "https://mega.nz/")
        case .s3, .webdav, .sftp, .b2, .ftp: return nil
        }
    }

    /// An SF Symbol per provider. One neutral tile for all of them: no brand colours.
    static func symbol(for kind: LuskoCloudProviderKind) -> String {
        switch kind {
        case .dropbox:  return "shippingbox"
        case .drive:    return "triangle"
        case .onedrive: return "cloud"
        case .s3:       return "cylinder.split.1x2"
        case .webdav:   return "globe"
        case .sftp:     return "server.rack"
        case .box:      return "tray.full"
        case .pcloud:   return "icloud"
        case .b2:       return "externaldrive"
        case .ftp:      return "network"
        case .mega:     return "m.circle"
        }
    }

    /// Whether the volume is in the mount table as far as the engine knows.
    /// A refused UNMOUNT leaves it mounted (see the header).
    static func isMounted(_ status: LuskoMountStatus) -> Bool {
        switch status {
        case .mounted, .unmounting, .reconnecting:
            return true
        case .failed(.busy), .failed(.unmountFailed), .failed(.unmountTimedOut):
            return true
        case .unmounted, .mounting, .finishingUploads, .failed:
            return false
        }
    }

    static func tag(for chip: LuskoCloudChip) -> LuskoCloudTag {
        switch chip {
        case .mounted:                  return LuskoCloudTag(text: LuskoCloudSurfaceStrings.tagMounted, tone: .positive)
        case .notMounted:               return LuskoCloudTag(text: LuskoCloudSurfaceStrings.tagNotMounted, tone: .neutral)
        case .uploading(let n):         return LuskoCloudTag(text: LuskoCloudSurfaceStrings.tagUploading(n), tone: .progress)
        case .uploadFailing:            return LuskoCloudTag(text: LuskoCloudSurfaceStrings.tagUploadFailing, tone: .critical)
        case .finishingUploads(let n):  return LuskoCloudTag(text: LuskoCloudSurfaceStrings.tagFinishing(n), tone: .progress)
        case .offline:                  return LuskoCloudTag(text: LuskoCloudSurfaceStrings.tagOffline, tone: .caution)
        case .signedOut:                return LuskoCloudTag(text: LuskoCloudSurfaceStrings.tagSignedOut, tone: .critical)
        case .storageFull:              return LuskoCloudTag(text: LuskoCloudSurfaceStrings.tagStorageFull, tone: .critical)
        case .rateLimited:              return LuskoCloudTag(text: LuskoCloudSurfaceStrings.tagSlowed, tone: .caution)
        case .quotaReached:             return LuskoCloudTag(text: LuskoCloudSurfaceStrings.tagQuota, tone: .caution)
        case .folderTooLarge:           return LuskoCloudTag(text: LuskoCloudSurfaceStrings.tagFolderTooLarge, tone: .caution)
        case .stopped:                  return LuskoCloudTag(text: LuskoCloudSurfaceStrings.tagStopped, tone: .critical)
        }
    }

    static func row(for account: LuskoCloudAccount, facts: LuskoCloudSurfaceFacts) -> LuskoCloudAccountRow {
        let snapshot = facts.snapshots[account.id] ?? LuskoMountSnapshot(accountID: account.id)
        let provider = LuskoCloudProviders.provider(for: account.type)
        let isOAuth: Bool
        if case .oauth = provider.auth { isOAuth = true } else { isOAuth = false }
        let mounted = isMounted(snapshot.status)
        let ready = facts.availability == .ready

        var input = LuskoCloudStatusInput()
        input.mounted = mounted
        input.offline = facts.networkOffline || snapshot.status == .reconnecting
        input.pendingUploads = snapshot.pendingUploads
        if case .finishingUploads(let n) = snapshot.status { input.pendingUploads = max(n, snapshot.pendingUploads) }
        input.failingUploads = snapshot.uploadFailure?.files ?? 0
        input.loginReason = snapshot.loginReason
        input.storageFull = snapshot.outOfSpace
        input.transferQuota = snapshot.transferQuota
        input.listingTooLarge = snapshot.listingTooLarge
        input.helperParked = facts.availability == .parked
        let chip = LuskoCloudStatus.chip(for: input)

        var tag = self.tag(for: chip)
        var detail: String?
        var tone: LuskoCloudTone = .neutral
        var action: LuskoCloudAction?
        var attention = false
        var busy = false

        switch chip {
        case .signedOut:
            detail = LuskoCloudSurfaceStrings.signedOut(provider.title)
            tone = .critical; action = .signInAgain; attention = true
        case .storageFull:
            detail = LuskoCloudSurfaceStrings.storageFull(provider.title)
            tone = .critical; action = website(for: account.type).map(LuskoCloudAction.openProvider); attention = true
        case .rateLimited:
            detail = LuskoCloudSurfaceStrings.slowed(provider.title); tone = .caution
        case .quotaReached:
            detail = LuskoCloudSurfaceStrings.quotaReached(provider.title); tone = .caution
        case .folderTooLarge:
            detail = LuskoCloudMountStrings.megaFolderTooLarge; tone = .caution
        case .offline:
            detail = snapshot.status == .reconnecting ? LuskoCloudSurfaceStrings.reconnecting
                                                      : LuskoCloudSurfaceStrings.offline
            tone = .caution
        case .uploadFailing(let n):
            detail = LuskoCloudSurfaceStrings.uploadFailing(n, snapshot.uploadFailure?.reason ?? .rejected)
            tone = .critical; action = .retryUpload; attention = true
        case .uploading:
            // The tag says it, and the headline counts every file; no third copy.
            break
        case .finishingUploads(let n):
            detail = LuskoCloudSurfaceStrings.finishing(n); tone = .progress
        case .stopped, .mounted, .notMounted:
            // A stopped helper is explained once, by the page banner.
            break
        }

        // Transient and failure states the chip reducer has no case for.
        switch snapshot.status {
        case .mounting:
            // The tag and the spinner say it; no sentence repeats them.
            tag = LuskoCloudTag(text: LuskoCloudSurfaceStrings.tagMounting, tone: .progress)
            busy = true
        case .unmounting:
            tag = LuskoCloudTag(text: LuskoCloudSurfaceStrings.tagUnmounting, tone: .progress)
            busy = true
        case .failed(let failure) where (!attention || action == .retryUpload) && chip != .stopped:
            // A sign-in, quota or crash problem outranks the last operation's failure.
            if failure == .busy {
                tag = LuskoCloudTag(text: LuskoCloudSurfaceStrings.tagInUse, tone: .caution)
                detail = LuskoCloudSurfaceStrings.inUse; tone = .caution
            } else {
                detail = failure.message; tone = .critical
            }
            attention = true
            action = mounted ? .unmountAnyway : nil
        default:
            break
        }

        if !ready, facts.availability != .parked {
            tag = LuskoCloudTag(text: LuskoCloudSurfaceStrings.tagUnavailable, tone: .neutral)
            if !mounted { detail = nil; action = nil; attention = false }
        }

        let signedOutNow = chip == .signedOut
        let isOn = mounted || snapshot.status == .mounting
        let switchEnabled = ready && !busy && (mounted || !signedOutNow)
        let pending = input.pendingUploads

        var usageText: String?
        var usageFraction: Double?
        if let usage = facts.usage[account.id] {
            usageText = LuskoCloudSurfaceStrings.usage(
                used: byteText(usage.usedBytes), total: usage.totalBytes.map(byteText))
            if let total = usage.totalBytes, total > 0 {
                usageFraction = min(1, max(0, Double(usage.usedBytes) / Double(total)))
            }
        }

        let location = facts.mountRootDisplay + "/" + account.mountName
        let removeReason: String?
        if mounted || busy { removeReason = LuskoCloudSurfaceStrings.removeWhileMounted }
        else if pending > 0 { removeReason = LuskoCloudSurfaceStrings.removeBlockedUploads(pending) }
        else { removeReason = nil }

        return LuskoCloudAccountRow(
            id: account.id,
            title: account.label,
            providerTitle: provider.title,
            symbolName: symbol(for: account.type),
            location: location,
            subtitle: account.label == provider.title ? location : provider.title + "  ·  " + location,
            tag: tag,
            detail: detail,
            detailTone: tone,
            action: action,
            isOn: isOn,
            switchEnabled: switchEnabled,
            isBusy: busy,
            canShowInFinder: mounted && snapshot.status != .unmounting && snapshot.status != .reconnecting,
            usageText: usageText,
            usageFraction: usageFraction,
            needsAttention: attention,
            canRename: !mounted && !busy,
            canRemove: removeReason == nil,
            removeBlockedReason: removeReason,
            isOAuth: isOAuth,
            options: LuskoCloudAccountOptions(account),
            pendingUploads: pending)
    }

    static func page(_ facts: LuskoCloudSurfaceFacts) -> LuskoCloudPage {
        let rows = facts.accounts.map { row(for: $0, facts: facts) }

        let banner: LuskoCloudBanner?
        switch facts.availability {
        case .ready:
            banner = nil
        case .helperMissing:
            banner = LuskoCloudBanner(title: LuskoCloudSurfaceStrings.helperMissingTitle,
                                      detail: LuskoCloudSurfaceStrings.helperMissingDetail,
                                      tone: .neutral, action: nil)
        case .parked:
            banner = LuskoCloudBanner(title: LuskoCloudSurfaceStrings.parkedTitle,
                                      detail: LuskoCloudSurfaceStrings.parkedDetail,
                                      tone: .critical, action: .restart)
        case .unencryptedConfig:
            banner = LuskoCloudBanner(title: LuskoCloudSurfaceStrings.unencryptedTitle,
                                      detail: LuskoCloudSurfaceStrings.unencryptedDetail,
                                      tone: .critical, action: .showConfigInFinder)
        }

        let pending = rows.reduce(0) { $0 + $1.pendingUploads }
        let headline: String
        let attention = rows.filter(\.needsAttention).map(\.title)
        if facts.availability != .ready {
            headline = ""
        } else if rows.isEmpty {
            headline = LuskoCloudSurfaceStrings.noAccounts
        } else if !attention.isEmpty {
            headline = LuskoCloudSurfaceStrings.headlineAttention(attention)
        } else {
            // Settled mounts only: a row that is mounting or unmounting is not counted yet.
            let mounted = rows.filter { $0.isOn && !$0.isBusy }.count
            var sentence = LuskoCloudSurfaceStrings.headlineMounted(mounted, of: rows.count)
            if pending > 0 { sentence += " " + LuskoCloudSurfaceStrings.uploading(pending) }
            headline = sentence
        }

        return LuskoCloudPage(
            banner: banner,
            headline: headline,
            panelNote: !attention.isEmpty && facts.availability == .ready ? headline
                : (pending > 0 ? LuskoCloudSurfaceStrings.keepRunning : nil),
            rows: rows,
            pendingUploads: pending,
            panelTag: rows.contains { $0.action == .retryUpload }
                ? LuskoCloudTag(text: LuskoCloudSurfaceStrings.tagUploadFailing, tone: .critical)
                : (pending > 0 ? LuskoCloudTag(text: LuskoCloudSurfaceStrings.tagUploading(pending), tone: .progress) : nil),
            showsFirstUseExplainer: rows.isEmpty && facts.availability != .helperMissing,
            canAddAccount: facts.availability == .ready
                && facts.accounts.count < LuskoCloudMountConfig.maxAccounts)
    }

    /// Decimal units, one decimal under 100, as Finder shows sizes. Deterministic:
    /// no locale, so the suite can pin it.
    static func byteText(_ bytes: Int64) -> String {
        let units = ["bytes", "KB", "MB", "GB", "TB", "PB"]
        var value = Double(max(0, bytes))
        var index = 0
        while value >= 1000, index < units.count - 1 {
            value /= 1000
            index += 1
        }
        if index == 0 { return "\(Int(value)) bytes" }
        let rounded = (value * 10).rounded() / 10
        if rounded >= 100 || rounded == rounded.rounded() { return "\(Int(rounded.rounded())) \(units[index])" }
        // The copy around it is English, so the decimal point is too.
        return String(format: "%.1f %@", locale: Locale(identifier: "en_US_POSIX"), rounded, units[index])
    }
}
