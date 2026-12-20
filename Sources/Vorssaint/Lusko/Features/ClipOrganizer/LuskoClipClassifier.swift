// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-Q, slice Q3. Which column an item belongs in (docs/lusko/WPQ-CLIPBOARD.md §7.1). Pure: no network, no
// file reads, no store, safe on any queue. It reads at most the first 16 KB of text and takes the FIRST
// step that matches, in the order below. The order is the contract, because several kinds of text satisfy
// more than one step (`rgb(1, 2, 3)` is a color and also looks like a call; `["a", "b"]` is JSON and also
// scores as plain words), and Q42 pins it.
//
//   image -> media files -> other files -> color -> web link(s) -> valid JSON -> code score -> text
//
// The input is this file's own small value type, so the classifier does not depend on the store (Q1) or on
// the capture service. Q2 builds one from an upstream entry. TEST-LINKED (build.sh's `Features/*/*.swift` glob).

import Foundation
import UniformTypeIdentifiers

/// The fixed columns of the Clipboard Organizer. The raw values are what the database stores in
/// `column` and `column_user`, so they never change meaning.
enum LuskoClipColumn: String, CaseIterable, Codable, Sendable {
    case text, code, link, file, media, color
}

/// What the classifier looks at. `filePaths` is only read for `.files`; `text` only for `.text`.
struct LuskoClipClassifyInput: Equatable, Sendable {
    let kind: ClipboardHistoryEntryKind
    let text: String
    let filePaths: [String]

    init(kind: ClipboardHistoryEntryKind, text: String = "", filePaths: [String] = []) {
        self.kind = kind
        self.text = text
        self.filePaths = filePaths
    }
}

/// The answer. `cleanURL` is set only for the Link column and is what the row shows.
struct LuskoClipClassification: Equatable, Sendable {
    let column: LuskoClipColumn
    let cleanURL: String?
}

enum LuskoClipClassifier {
    /// Bump when a rule or the scorer changes. Rows classified under an older number and not moved by the
    /// person are relabelled in the background (§7.1), by `LuskoClipRelabel`.
    /// 2: the colour step reads the 24 families of `LuskoClipColorParser`, not only hex, rgb(), hsl() and SwiftUI's Color(red:...) (R10).
    static let version = 2

    /// Bytes of text any step may read.
    static let readLimit = 16 * 1_024

    static func needsRelabel(storedVersion: Int) -> Bool { storedVersion < version }

    /// `rules` are the URL Cleaner's own, so the stored `clean_url` is what paste sends when it cleans (R1). `.none` still strips the built-in trackers.
    static func classify(_ input: LuskoClipClassifyInput, rules: URLCleaning.Rules = .none) -> LuskoClipClassification {
        let text = input.kind == .text ? clipped(input.text) : ""
        for step in steps {
            if let found = step(input, text, rules) { return found }
        }
        return LuskoClipClassification(column: .text, cleanURL: nil)
    }

    /// The column to store after a (re)classification. A column the person chose sticks: it is returned as is,
    /// whatever the rules now say.
    static func column(for input: LuskoClipClassifyInput, userColumn: LuskoClipColumn?) -> LuskoClipColumn {
        if let userColumn { return userColumn }
        return classify(input).column
    }

    // MARK: Steps, in §7.1 order. Each returns nil to pass the item on.

    private typealias Step = (LuskoClipClassifyInput, String, URLCleaning.Rules) -> LuskoClipClassification?

    private static let steps: [Step] = [
        imageStep,
        mediaFilesStep,
        filesStep,
        colorStep,
        linkStep,
        jsonStep,
        scoreStep,
    ]

    private static func imageStep(_ input: LuskoClipClassifyInput, _ text: String, _ rules: URLCleaning.Rules) -> LuskoClipClassification? {
        input.kind == .image ? LuskoClipClassification(column: .media, cleanURL: nil) : nil
    }

    private static func mediaFilesStep(_ input: LuskoClipClassifyInput, _ text: String, _ rules: URLCleaning.Rules) -> LuskoClipClassification? {
        guard input.kind == .files, !input.filePaths.isEmpty, input.filePaths.allSatisfy(isMediaPath) else { return nil }
        return LuskoClipClassification(column: .media, cleanURL: nil)
    }

    /// A multi-file copy is one item, as upstream keeps it.
    private static func filesStep(_ input: LuskoClipClassifyInput, _ text: String, _ rules: URLCleaning.Rules) -> LuskoClipClassification? {
        input.kind == .files ? LuskoClipClassification(column: .file, cleanURL: nil) : nil
    }

    private static func colorStep(_ input: LuskoClipClassifyInput, _ text: String, _ rules: URLCleaning.Rules) -> LuskoClipClassification? {
        guard input.kind == .text, LuskoClipColorParser.parse(text) != nil else { return nil }
        return LuskoClipClassification(column: .color, cleanURL: nil)
    }

    /// One web URL, or every non-blank line one. The first link is the one shown.
    private static func linkStep(_ input: LuskoClipClassifyInput, _ text: String, _ rules: URLCleaning.Rules) -> LuskoClipClassification? {
        guard input.kind == .text else { return nil }
        var first: String?
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            guard let cleaned = URLCleaning.clean(trimmed, rules: rules) else { return nil }
            if first == nil { first = cleaned.url }
        }
        return first.map { LuskoClipClassification(column: .link, cleanURL: $0) }
    }

    private static func jsonStep(_ input: LuskoClipClassifyInput, _ text: String, _ rules: URLCleaning.Rules) -> LuskoClipClassification? {
        guard input.kind == .text, ClipboardJSONFormat.pretty(text) != nil else { return nil }
        return LuskoClipClassification(column: .code, cleanURL: nil)
    }

    /// The last step always answers.
    private static func scoreStep(_ input: LuskoClipClassifyInput, _ text: String, _ rules: URLCleaning.Rules) -> LuskoClipClassification? {
        LuskoClipClassification(column: LuskoClipCodeScore.isCode(text) ? .code : .text, cleanURL: nil)
    }

    // MARK: Helpers

    /// The first 16 KB of UTF-8. A scalar cut in half at the end decodes to a replacement character, which
    /// no step treats as meaningful.
    private static func clipped(_ text: String) -> String {
        let utf8 = text.utf8
        guard utf8.count > readLimit else { return text }
        return String(decoding: utf8.prefix(readLimit), as: UTF8.self)
    }

    /// Image, video or audio by file name alone: the classifier never opens a file.
    private static func isMediaPath(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        if ClipboardHistoryImageSupport.isImageFileName(name) { return true }
        let ext = (name as NSString).pathExtension.lowercased()
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else { return false }
        return type.conforms(to: .movie) || type.conforms(to: .video) || type.conforms(to: .audio)
    }
}
