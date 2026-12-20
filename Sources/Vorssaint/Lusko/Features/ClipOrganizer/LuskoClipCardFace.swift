// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R5 and R6 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.5, gaps file §4.4). What a card of the panel shows, worked out from its row: the leading tile, the
// words, and which caption goes above them. Pure and TEST-LINKED, so `Surface/LuskoClipCards.swift` only draws this. English only, like `LuskoClipStrings`.
//
//   * ONE CAPTION SLOT. A pin label, then a snippet's name, then a waiting proposal (gaps file §3.2). `caption(of:proposal:)` decides, and the card height asks the
//     same function, so a card cannot be drawn taller or shorter than `LuskoClipCardMetrics` said.
//   * THE TEXT CARD SHOWS HOW A TEXT ENDS. Its words come from the excerpt, which holds the tail, so the two-line middle cut has something to cut to.
//   * A LINK SHOWS WHAT PASTE SENDS. `address` is `LuskoClipLinkPaste.shown`, never the stored text. A list of links shows the first and how many follow.
//   * NOTHING IS FETCHED. A link's tile is a monogram of its host (S16).

import Foundation
import UniformTypeIdentifiers

/// What a file is, for its tile: a video gets a play badge, and audio a music glyph when QuickLook has no artwork.
enum LuskoClipFileKind: Equatable, Sendable {
    case file, video, audio

    static func of(path: String) -> LuskoClipFileKind {
        let name = (path as NSString).pathExtension
        guard !name.isEmpty, let type = UTType(filenameExtension: name) else { return .file }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
        if type.conforms(to: .audio) { return .audio }
        return .file
    }
}

struct LuskoClipCardFace: Equatable, Sendable {
    enum Leading: Equatable, Sendable {
        /// The 32 point tile with a lines glyph: plain text.
        case lines
        /// An SF Symbol on the same tile.
        case glyph(String)
        /// A link's tile: the host's first letter on a hue that comes from the host.
        case monogram(String, hue: Double)
        /// A colour, as the text it was copied as.
        case swatch(String)
        /// A stored image, by its file name in the store.
        case image(String)
        /// The first file of a file row.
        case file(String, LuskoClipFileKind)
        /// Several files in one row: the system's own Finder icon.
        case finder
    }

    enum Content: Equatable, Sendable {
        /// Up to two lines, the second cut in the middle.
        case text(String)
        /// A title and a line in the link colour, each cut at the end. `detail` is empty for a bare host, and `more` counts the links after the first.
        case link(title: String, detail: String, more: Int)
        /// One line, cut in the middle so a file keeps its extension.
        case name(String)
        /// Lines as they are, in a dashed box.
        case code([String])
    }

    var leading: Leading
    var content: Content
    var caption: String?
    /// The caption is a waiting proposal, which reads in the link colour.
    var captionIsProposal = false
    var pinned = false
    var formatted = false
    var missing = false
    /// A code card's syntax runs, one array per line of `.code`, empty when the row carries none (R11).
    var codeTokens: [[LuskoClipCodeToken]] = []

    /// What goes in the caption slot, and whether it is a proposal.
    static func caption(of entry: LuskoClipBrowserEntry, proposal: String?) -> (text: String, isProposal: Bool)? {
        if let label = entry.row.pinLabel, !label.isEmpty { return (label.uppercased(), false) }
        if let title = entry.title, !title.isEmpty { return (title.uppercased(), false) }
        if let proposal, !proposal.isEmpty { return (LuskoClipStrings.proposalTag(proposal.uppercased()), true) }
        return nil
    }

    static func make(_ entry: LuskoClipBrowserEntry, firstPath: String?, isMissing: Bool, proposal: String?, address: String?) -> LuskoClipCardFace {
        let row = entry.row
        let slot = caption(of: entry, proposal: proposal)
        var face: LuskoClipCardFace
        switch row.kind {
        case .image:
            face = LuskoClipCardFace(leading: row.imageName.map(Leading.image) ?? .glyph("photo"), content: .name(LuskoClipRowFormat.dimensions(row) ?? LuskoClipStrings.imageLabel))
        case .files:
            let count = LuskoClipRowFormat.fileCount(row)
            if count > 1 {
                face = LuskoClipCardFace(leading: .finder, content: .name(LuskoClipStrings.itemsCount(count)))
            } else {
                face = LuskoClipCardFace(leading: firstPath.map { .file($0, LuskoClipFileKind.of(path: $0)) } ?? .glyph("doc"), content: .name(row.preview))
            }
        case .text:
            face = textFace(row, address: address)
        }
        face.caption = slot?.text
        face.captionIsProposal = slot?.isProposal ?? false
        face.pinned = row.pinnedAt != nil
        face.formatted = row.hasRich
        face.missing = isMissing
        return face
    }

    private static func textFace(_ row: LuskoClipRow, address: String?) -> LuskoClipCardFace {
        switch row.column {
        case LuskoClipColumn.code.rawValue:
            let lines = (row.excerpt ?? row.preview).split(separator: "\n", omittingEmptySubsequences: false).map { $0 == LuskoClipExcerpt.gapMarker ? "..." : String($0) }
            var face = LuskoClipCardFace(leading: .lines, content: .code(Array(lines.prefix(LuskoClipCardMetrics.codeMaxLines))))
            face.codeTokens = Array((row.codeTokens ?? []).prefix(LuskoClipCardMetrics.codeMaxLines))
            return face
        case LuskoClipColumn.link.rawValue:
            let link = LuskoClipRowFormat.link(row, address: address)
            return LuskoClipCardFace(leading: .monogram(monogram(link.host), hue: hue(link.host)), content: .link(title: link.host, detail: trimmedPath(link.path), more: moreLinks(row)))
        case LuskoClipColumn.color.rawValue:
            return LuskoClipCardFace(leading: .swatch(row.preview), content: .text(row.preview))
        default:
            return LuskoClipCardFace(leading: .lines, content: .text(flattened(row.excerpt ?? row.preview)))
        }
    }

    /// The links after the first, as far as the excerpt can tell: it holds five lines at most, so a longer list reads as four more.
    static func moreLinks(_ row: LuskoClipRow) -> Int {
        let lines = (row.excerpt ?? "").split(whereSeparator: \.isNewline).filter { $0 != LuskoClipExcerpt.gapMarker }
        return max(lines.count - 1, 0)
    }

    /// The excerpt holds line breaks a text card does not show.
    static func flattened(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func trimmedPath(_ path: String) -> String { path.hasPrefix("/") ? String(path.dropFirst()) : path }

    static func monogram(_ host: String) -> String {
        host.first(where: \.isLetter).map { String($0).uppercased() } ?? "#"
    }

    /// The same host always gets the same colour. 0 to 1.
    static func hue(_ host: String) -> Double {
        var total = 0
        for scalar in host.unicodeScalars { total = (total &* 31 &+ Int(scalar.value)) & 0xFFFF }
        return Double(total % 360) / 360
    }
}
