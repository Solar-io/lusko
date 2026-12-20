// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H1. Where an OAuth client id comes from. Portable by rule (the maintainer,
// 2026-10-13): Lusko must run on an ordinary user's Mac with no secret store, no
// build host and no dev paths, at build time or at run time. The design doc's
// secret-store source is SUPERSEDED by this model (§6.1, as-built note).
//
// Resolution order, first hit wins:
//   1. user-supplied: a client id (and optional secret) entered per account in the
//      add-account sheet, under "Advanced";
//   2. build-time file: `Resources/oauth-clients.json` in the app bundle, if present.
//      A developer or a fork may ship its own Google Desktop client this way. An
//      absent file is valid and means "not configured", not an error;
//   3. rclone's built-in client ids, passed as no id at all, so rclone uses its own.
//
// TEST-LINKED and PURE. The file is parsed from `Data` the caller already read.
// The read itself is in Live/, where a missing file is simply `nil`.
//
// SECRETS: a client secret is passed once to rc `config/create` and lives only in
// the encrypted rclone config (§6.1). It is never written to `config.json`. The
// account record stores at most the non-secret client id and the source label.

import Foundation

/// Which of the three sources a provider's client came from. Stored in `config.json`
/// so the UI can say what is in use. Never the id or the secret itself.
enum LuskoCloudClientSource: String, Equatable, Sendable {
    case userSupplied = "user"
    case buildFile = "build"
    case rcloneBuiltIn = "rclone"
}

/// A client id and secret, as supplied by one source.
struct LuskoCloudClientCredentials: Equatable, Sendable {
    let clientID: String
    /// Nil for a desktop client with no secret (PKCE-only). Never persisted in config.json.
    let clientSecret: String?
}

/// The client the sign-in flow will use for one provider.
struct LuskoCloudClient: Equatable, Sendable {
    let source: LuskoCloudClientSource
    /// Nil only for `.rcloneBuiltIn`, where rclone supplies its own.
    let clientID: String?
    let clientSecret: String?
}

/// Contents of `Resources/oauth-clients.json`, keyed by provider raw value:
/// `{ "drive": { "clientID": "...", "clientSecret": "..." } }`.
struct LuskoCloudBuildClients: Equatable, Sendable {
    let entries: [String: LuskoCloudClientCredentials]

    enum ParseError: Error, Equatable {
        case notAnObject
        case malformedEntry(String)
    }

    /// Parses the bundle file. Unknown provider keys are ignored, so a newer file
    /// does not break an older build. A malformed entry refuses the whole file,
    /// because a half-read credential set would silently mix sources.
    static func parse(_ data: Data) throws -> LuskoCloudBuildClients {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ParseError.notAnObject
        }
        var entries: [String: LuskoCloudClientCredentials] = [:]
        let known = Set(LuskoCloudProviderKind.allCases.map(\.rawValue))
        for (key, value) in root where known.contains(key) {
            guard let object = value as? [String: Any],
                  let id = object["clientID"] as? String,
                  isPlausibleClientID(id) else {
                throw ParseError.malformedEntry(key)
            }
            let secret = object["clientSecret"] as? String
            entries[key] = LuskoCloudClientCredentials(
                clientID: id,
                clientSecret: (secret?.isEmpty == false) ? secret : nil)
        }
        return LuskoCloudBuildClients(entries: entries)
    }

    /// A client id is printable, non-empty and has no whitespace or quotes.
    static func isPlausibleClientID(_ id: String) -> Bool {
        guard !id.isEmpty, id.count <= 256 else { return false }
        return id.allSatisfy { !$0.isWhitespace && $0 != "\"" && $0 != "'" && !$0.isNewline }
    }
}

enum LuskoCloudClientResolver {
    /// The client for one provider. `userSupplied` is the add-account sheet's
    /// Advanced entry for this account, and `build` is the parsed bundle file, or
    /// nil when the file is absent.
    static func resolve(kind: LuskoCloudProviderKind,
                        userSupplied: LuskoCloudClientCredentials?,
                        build: LuskoCloudBuildClients?) -> LuskoCloudClient {
        if let userSupplied {
            return LuskoCloudClient(source: .userSupplied,
                                    clientID: userSupplied.clientID,
                                    clientSecret: userSupplied.clientSecret)
        }
        if let built = build?.entries[kind.rawValue] {
            return LuskoCloudClient(source: .buildFile,
                                    clientID: built.clientID,
                                    clientSecret: built.clientSecret)
        }
        return LuskoCloudClient(source: .rcloneBuiltIn, clientID: nil, clientSecret: nil)
    }
}
