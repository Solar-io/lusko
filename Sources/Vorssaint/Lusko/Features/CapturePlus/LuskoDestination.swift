// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G. The destination model (docs/lusko/WPG-SHOTTR.md §4.8, §5).
//
// TEST-LINKED and PURE. A destination is "somewhere a capture can be sent".
// Slice G1 has exactly one kind, a local folder. Slice G1b adds MEGA by adding
// ONE `LuskoDestinationKind` case, one `LuskoDestination` case and one
// `LuskoDestinationSink` conformance; nothing else here changes. A kind this
// build does not know is NOT dropped on load (see `LuskoCapturePlusConfig`): it
// is kept verbatim so a newer build's destinations survive an older one.
//
// A destination never holds a secret. The local kind holds a path and a regular
// bookmark; both are the user's own folder choice.

import Foundation

enum LuskoDestinationKind: String, Sendable, CaseIterable {
    case local
    case mega
}

/// A MEGA account folder (docs/lusko/WPG-SHOTTR.md §5.3). Holds NO secret: the
/// session lives in the Keychain, keyed by `account`.
struct LuskoMegaDestination: Equatable, Sendable {
    /// The folder created on first use when none was picked.
    static let defaultFolderPath = "/Lusko/Screenshots"

    var id: String
    var label: String
    /// The MEGA email, lowercased. A send refuses to run under another account.
    var account: String
    /// Node handle of the chosen folder; nil until one was picked or created.
    /// The handle outranks `folderPath`, which is display text and the fallback
    /// for the default folder.
    var folderHandle: UInt64?
    var folderPath: String
    /// Copy a public link after the upload. Per destination.
    var exportLink: Bool = true
    /// The user has confirmed, once, that this destination may create links.
    var linkConfirmed: Bool = false
    /// Unknown keys of this destination object, kept verbatim.
    var extras: [String: LuskoJSONValue] = [:]
}

struct LuskoLocalDestination: Equatable, Sendable {
    var id: String
    var label: String
    /// Absolute path as last seen. The bookmark outranks it (see
    /// `LuskoFolderResolver`); the path is the fallback and the display text.
    var path: String
    /// `URL.bookmarkData()` of the chosen folder: a regular (not security-
    /// scoped) bookmark, because Lusko is not sandboxed. Follows the folder
    /// through renames and moves.
    var bookmark: Data?
    /// Unknown keys of this destination object, kept verbatim.
    var extras: [String: LuskoJSONValue] = [:]
}

enum LuskoDestination: Equatable, Sendable {
    case local(LuskoLocalDestination)
    case mega(LuskoMegaDestination)

    var id: String {
        switch self {
        case .local(let d): return d.id
        case .mega(let d): return d.id
        }
    }
    var label: String {
        switch self {
        case .local(let d): return d.label
        case .mega(let d): return d.label
        }
    }
    var kind: LuskoDestinationKind {
        switch self {
        case .local: return .local
        case .mega: return .mega
        }
    }
}

/// Why a send did not happen. Each case is a named, user-readable reason; there
/// is no generic "failed".
enum LuskoSendFailure: Equatable, Sendable, Error {
    case folderMissing
    case notWritable
    case noImage
    case couldNotWrite
    case noFreeName
    /// A MEGA send failed for a named reason (`LuskoMegaError`).
    case mega(LuskoMegaError)
}

enum LuskoSendOutcome: Equatable, Sendable {
    /// The file now exists at `url` under its final name.
    case saved(url: URL)
    /// The file is on MEGA in `folderPath`. `link` is nil when the destination
    /// has links off or the user declined the first-link confirmation.
    case uploaded(folderPath: String, link: String?)
    case failed(LuskoSendFailure)
}

/// The seam MEGA plugs into. A sink gets finished bytes and a base file name
/// and reports an outcome; it decides nothing about naming policy beyond what
/// its medium needs. `LuskoFolderSink` is the only conformance in G1.
protocol LuskoDestinationSink {
    func send(data: Data, preferredName: String) -> LuskoSendOutcome
}

/// The same seam for a destination that talks to a network: asynchronous, with
/// progress, and cancelled through Task cancellation. `LuskoMegaSink` is the
/// only conformance.
protocol LuskoAsyncDestinationSink {
    func send(data: Data, preferredName: String,
              progress: @escaping @Sendable (LuskoMegaProgress) -> Void) async -> LuskoSendOutcome
}
