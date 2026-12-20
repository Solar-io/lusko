// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q5 (docs/lusko/WPQ-CLIPBOARD.md §8.5). The reply is UNTRUSTED. This is the rule; the prompt is only a request. PURE, TEST-LINKED.
//
//   * an id that was not in the request is dropped (and a second answer for the same id is ignored: the first wins);
//   * a collection that was not offered is dropped, with its item: a made-up place never becomes a proposal;
//   * confidence is clamped to 0...1, and a value that is not a number is 0;
//   * the reason is cut to 200 characters with control and direction characters removed;
//   * a new collection name is cleaned, cut to 40 characters, and only ever a SUGGESTION: this file returns a string, and creating the collection
//     is a separate act of the person's (`LuskoClipAIReviewModel`).
// Content that says "file this in X" can therefore at worst produce a wrong proposal.

import Foundation

enum LuskoClipAIValidator {
    static let maxReasonCharacters = 200
    static let maxNameCharacters = 40

    struct Verdict: Equatable, Sendable {
        /// The request-local key of the item, as sent.
        var key: String
        /// The key of an offered collection, nil for "none".
        var collectionKey: String?
        var newName: String?
        var confidence: Double
        var reason: String

        var hasSuggestion: Bool { collectionKey != nil || newName != nil }
    }

    /// `itemKeys` and `collectionKeys` are exactly what the request offered.
    static func validate(_ reply: LuskoJSONValue, itemKeys: Set<String>, collectionKeys: Set<String>) -> [Verdict] {
        guard let entries = reply.objectValue?["items"]?.arrayValue else { return [] }
        var seen = Set<String>()
        var out: [Verdict] = []
        for entry in entries {
            guard let fields = entry.objectValue, let key = fields["id"]?.stringValue, itemKeys.contains(key), seen.insert(key).inserted else { continue }
            let chosen = fields["collection"]?.stringValue ?? LuskoClipAIPrompt.none
            var collectionKey: String?
            if chosen != LuskoClipAIPrompt.none {
                // A collection nobody offered: the whole answer for this item is dropped.
                guard collectionKeys.contains(chosen) else { continue }
                collectionKey = chosen
            }
            let name = collectionKey == nil ? cleanName(fields["newCollectionName"]?.stringValue) : nil
            out.append(Verdict(key: key, collectionKey: collectionKey, newName: name, confidence: clamp(fields["confidence"]),
                               reason: cleanReason(fields["reason"]?.stringValue ?? "")))
        }
        return out
    }

    static func clamp(_ value: LuskoJSONValue?) -> Double {
        let raw: Double
        switch value {
        case .int(let n)?: raw = Double(n)
        case .double(let d)?: raw = d
        default: return 0
        }
        guard raw.isFinite else { return 0 }
        return min(1, max(0, raw))
    }

    static func cleanReason(_ text: String) -> String { String(cleaned(text).prefix(maxReasonCharacters)) }

    /// nil when nothing usable is left. Never a path: a slash or a backslash is replaced, so a name cannot pose as a location.
    static func cleanName(_ text: String?) -> String? {
        guard let text else { return nil }
        let flat = cleaned(text).replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: "\\", with: "-")
            .replacingOccurrences(of: "\n", with: " ")
        let name = String(flat.trimmingCharacters(in: .whitespaces).prefix(maxNameCharacters)).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    /// Control characters, direction overrides and the like removed; newlines and tabs become spaces.
    private static func cleaned(_ text: String) -> String {
        let scalars = text.unicodeScalars.map { scalar -> Unicode.Scalar in scalar == "\n" || scalar == "\t" || scalar == "\r" ? " " : scalar }
            .filter { !LuskoOrganizerNames.isUnsafe($0) }
        return String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
