// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The AppleScript `download url` command (Raycast "Downloader"). Local-only: it is reachable from
// a script, never from a URL, so a web page cannot trigger it. The link goes through the same
// LuskoDLInput validation as every other entry point. TEST-LINKED and PURE.

import Foundation

enum LuskoDLScriptRequest {
    enum Failure: Error, Equatable {
        case badURL(LuskoDLRejection)
        case unknownFormat(String)

        var message: String {
            switch self {
            case .badURL(let reason): return reason.message
            case .unknownFormat(let text): return "Unknown format \"\(text)\". Use mp3, m4a or opus, or leave it out for the Downloader's default."
            }
        }
    }

    /// The formats a script may ask for. Empty or "default" means the saved format (nil).
    static func format(_ text: String?) -> Result<LuskoDLFormatChoice?, Failure> {
        let key = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch key {
        case "", "default": return .success(nil)
        case "mp3":         return .success(.audioMP3)
        case "m4a":         return .success(.audioM4A)
        case "opus":        return .success(.audioOpus)
        default:            return .failure(.unknownFormat(key))
        }
    }

    /// The validated link and the format override, or why it was refused.
    static func resolve(url: String, format text: String?) -> Result<(url: URL, format: LuskoDLFormatChoice?), Failure> {
        switch LuskoDLInput.validate(url) {
        case .failure(let reason): return .failure(.badURL(reason))
        case .success(let link):
            switch format(text) {
            case .failure(let failure): return .failure(failure)
            case .success(let choice): return .success((link, choice))
            }
        }
    }
}

extension LuskoDLSettings {
    /// The saved settings with the format replaced for one download. nil keeps the saved format.
    func overriding(format choice: LuskoDLFormatChoice?) -> LuskoDLSettings {
        guard let choice else { return self }
        var copy = self
        copy.format = choice
        return copy
    }
}
