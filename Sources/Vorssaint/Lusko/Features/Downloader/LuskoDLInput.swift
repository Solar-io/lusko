// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, D1. Input validation (docs/lusko/WPI-DOWNLOADER.md §4.5). Any web page can trigger a
// `mixer://` link and the clipboard holds whatever it holds, so every URL is checked here BEFORE
// it reaches a queue or an argv. Only absolute http(s) URLs with a host get through.
//
// TEST-LINKED and PURE.

import Foundation

enum LuskoDLRejection: Error, Equatable, Sendable {
    case empty
    case notHTTP
    case malformed

    var message: String {
        switch self {
        case .empty, .malformed: return LuskoDLStrings.badURL
        case .notHTTP:           return LuskoDLStrings.notHTTP
        }
    }
}

enum LuskoDLInput {
    static let maxLength = 4096

    /// The URL to download, or the reason it is refused. The scheme is compared case-insensitively
    /// (`HTTPS://` is fine) and the returned URL is the normalised absolute form.
    static func validate(_ text: String) -> Result<URL, LuskoDLRejection> {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.empty) }
        guard trimmed.utf8.count <= maxLength else { return .failure(.malformed) }
        // Whitespace or control characters inside the string: not one link. NUL is a control character.
        let forbidden = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        if trimmed.unicodeScalars.contains(where: { forbidden.contains($0) }) {
            return .failure(.malformed)
        }
        guard let components = URLComponents(string: trimmed), let scheme = components.scheme?.lowercased() else {
            return .failure(.notHTTP)
        }
        guard scheme == "http" || scheme == "https" else { return .failure(.notHTTP) }
        guard let host = components.host, !host.isEmpty else { return .failure(.malformed) }
        // Credentials in a link would end up in the process list and in the queue file.
        guard components.user == nil, components.password == nil else { return .failure(.malformed) }
        guard let url = components.url else { return .failure(.malformed) }
        return .success(url)
    }

    /// A destination folder must be an absolute path with no NUL. Relative paths would resolve
    /// against the child's working directory, which is not a place the user chose.
    static func validateDestination(_ path: String) -> Bool {
        path.hasPrefix("/") && !path.contains("\0") && path.utf8.count < 1024
    }
}
