// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What Share Files shows: its rows, the state of its menu bar icon, and what is missing before it can share.
// PURE and TEST-LINKED. The words are in `LuskoShareStrings`.

import Foundation

/// An account a share can go to.
struct LuskoShareAccount: Identifiable, Equatable {
    let id: String
    let label: String
    let provider: LuskoCloudProviderKind
    let providerName: String
    /// S3 only: the bucket to use, or nil until one is chosen (`loadBuckets`, `setBucket`).
    let bucket: String?

    var needsBucket: Bool { provider == .s3 && bucket == nil }
}

struct LuskoShareItem: Identifiable, Equatable {
    let id: String
    let name: String
    let isFolder: Bool
    let provider: LuskoCloudProviderKind
    let accountLabel: String
    let created: Date
    let expires: Date?
    let bytes: Int64
    /// nil once sharing is stopping or has stopped.
    let link: String?
    let isShortLink: Bool
    let canGetShortLink: Bool
    /// Stop sharing has not finished; it is retried.
    let isStopping: Bool
    /// What was left in the cloud, in plain words. `forget` drops the row.
    let problem: String?

    /// A later end can need a new link: a short link and a signed one each carry their own.
    var laterEndCanChangeLink: Bool { isShortLink || provider == .s3 }
}

struct LuskoShareUpload: Identifiable, Equatable {
    enum Stage: Equatable { case preparing, sending(Double), linking, failed(String) }

    let id: String
    let name: String
    let accountLabel: String
    var sent: Int64 = 0
    /// 0 while the files are being read or zipped.
    var total: Int64 = 0
    /// Why it failed, in the person's words. The row stays, with Retry, until it is dismissed.
    var problem: String?

    var stage: Stage {
        if let problem { return .failed(problem) }
        guard total > 0 else { return .preparing }
        return sent >= total ? .linking : .sending(Double(max(0, sent)) / Double(total))
    }
}

/// The last thing to tell the person.
struct LuskoShareNotice: Equatable, Identifiable {
    enum Tone { case copied, done, problem }

    let id: Int
    let tone: Tone
    let text: String
    /// The share it is about, while there is one.
    var shareID: String?
}

/// What is missing before anything can be shared.
enum LuskoShareSetup: Equatable {
    case ready
    /// This copy of Lusko has no cloud helper in it.
    case cannotRun
    case cloudMountOff
    case noAccount
    /// There are accounts, but none that can make a link.
    case noneCanShare
    case chooseBucket

    static func make(canRun: Bool, cloudMountIsOn: Bool, configured: Int, chosen: LuskoShareAccount?) -> LuskoShareSetup {
        guard canRun else { return .cannotRun }
        guard cloudMountIsOn else { return .cloudMountOff }
        guard let chosen else { return configured == 0 ? .noAccount : .noneCanShare }
        return chosen.needsBucket ? .chooseBucket : .ready
    }
}

/// What the menu bar icon says. It is redrawn only when this changes, so progress goes in steps.
enum LuskoShareIcon: Equatable {
    static let steps = 24

    case idle
    /// Files are held over it.
    case dropping
    /// nil while the files are being read.
    case uploading(step: Int?)
    case copied
    case problem

    static func make(uploads: [LuskoShareUpload], notice: LuskoShareNotice.Tone?, isDropping: Bool) -> LuskoShareIcon {
        if isDropping { return .dropping }
        let failed = uploads.contains { $0.problem != nil }
        let uploads = uploads.filter { $0.problem == nil }
        if !uploads.isEmpty {
            let total = uploads.reduce(0) { $0 + $1.total }
            guard total > 0 else { return .uploading(step: nil) }
            let sent = uploads.reduce(0) { $0 + min(max(0, $1.sent), $1.total) }
            return .uploading(step: Int(Double(sent) / Double(total) * Double(steps)))
        }
        switch notice {
        case .copied: return .copied
        case .problem: return .problem
        case .done, nil: return failed ? .problem : .idle
        }
    }
}

/// How long is left, in the one unit that says it best.
enum LuskoShareTimeLeft: Equatable {
    case minutes(Int), hours(Int), days(Int)

    /// nil when the time is up.
    static func make(until end: Date, now: Date) -> LuskoShareTimeLeft? {
        let seconds = end.timeIntervalSince(now)
        guard seconds > 0 else { return nil }
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return .minutes(max(1, minutes)) }
        let hours = Int((seconds / 3600).rounded())
        return hours < 24 ? .hours(hours) : .days(Int((seconds / 86_400).rounded()))
    }
}

/// The note under the icon while the popover is closed.
struct LuskoShareNoteContent: Equatable {
    enum Tone { case uploading, copied, done, problem }

    let tone: Tone
    let title: String
    let detail: String?
}
