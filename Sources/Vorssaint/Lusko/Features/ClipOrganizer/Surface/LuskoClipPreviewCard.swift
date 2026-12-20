// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R8 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.8, §5, G44, gaps file §4.4). The preview card: a floating card beside the panel with the whole of one item, and its
// name below it, on the same frost as the panel (`cover-mention-item-preview`). APP-ONLY. `Live/LuskoClipPreviewPanel.swift` hands it a value, so it observes nothing and a change in
// the lists never redraws it.
//
//   * THE CONTENT COMES FIRST AND THE NAME FOLLOWS, as on the page. The details are what left the row (G23): from, copied, how often, how big, where it is filed. They sit below a rule
//     at a lower contrast, and a field with nothing to say is left out.
//   * A TEXT, IMAGE, COLOUR, LINK OR FILE IS DRAWN BY `LuskoClipPreviewContent`. A single file with a QuickLook picture is drawn here.
//   * IT OFFERS A CONTROL ONLY WHEN IT CAN TAKE A CLICK. A card held open by ⌥ lets the mouse through, so it states Never Send to AI. One opened with Space offers the checkbox.

import AppKit
import SwiftUI

struct LuskoClipPreviewCard: View {
    let item: LuskoClipItem
    let rich: LuskoClipRichPreview?
    /// A file's QuickLook picture, when it has one.
    let picture: NSImage?
    let imageURL: URL?
    /// A pin's label or a snippet's name.
    let title: String?
    let gone: Bool
    let collections: [String]
    let proposal: String?
    let tokens: [String]
    let aiOffered: Bool
    /// Space opened it, so it takes the mouse.
    let interactive: Bool
    let width: CGFloat
    let contentHeight: CGFloat
    let setNever: (Bool) -> Void

    private typealias Metrics = LuskoClipPreviewMetrics

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content
            nameLine
            if !details.isEmpty || offersNever { detailBlock }
        }
        .padding(.vertical, Metrics.inset)
        .frame(width: width, alignment: .leading)
        .environment(\.colorScheme, .dark)
    }

    // MARK: Content

    /// Only a text's scroller reaches the card's edge. Everything else keeps the inset.
    private var runsToTheEdge: Bool { item.row.kind == .text && item.row.column != "color" && item.row.column != "link" }

    @ViewBuilder
    private var content: some View {
        if let picture {
            LuskoClipCardPicture(image: picture, video: item.filePaths.first.map { LuskoClipFileKind.of(path: $0) == .video } ?? false)
                .frame(maxWidth: .infinity)
                .frame(height: contentHeight)
                .padding(.horizontal, Metrics.inset)
        } else {
            LuskoClipPreviewContent(item: item, rich: rich, gone: gone, tokens: tokens, imageURL: imageURL)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .frame(height: contentHeight, alignment: .top)
                .padding(.horizontal, runsToTheEdge ? 0 : Metrics.inset)
        }
    }

    /// What the page writes under a picture. A text is its own name, so it needs one only when a person gave it one.
    private var name: String? {
        if let title, !title.isEmpty { return title }
        switch item.row.kind {
        case .image: return LuskoClipRowFormat.dimensions(item.row) ?? LuskoClipStrings.imageLabel
        // A file with no picture shows as a line of the list, which already has its name.
        case .files: return item.filePaths.count != 1 ? LuskoClipStrings.itemsCount(item.filePaths.count) : picture.map { _ in (item.filePaths[0] as NSString).lastPathComponent }
        case .text: return nil
        }
    }

    @ViewBuilder
    private var nameLine: some View {
        if name != nil || item.row.hasRich || gone {
            HStack(spacing: 8) {
                if let name {
                    Text(name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(LuskoClipTheme.ink)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
                if item.row.hasRich { LuskoClipTag(text: LuskoClipStrings.formattedTag).help(LuskoClipStrings.formattedHelp) }
                if gone { LuskoClipTag(text: LuskoClipStrings.missingTag, tone: .amber) }
            }
            .padding(.horizontal, Metrics.inset)
            .padding(.top, 10)
        }
    }

    // MARK: Details

    private struct Detail: Identifiable {
        let label: String
        var icon: NSImage?
        let value: String
        var accent = false
        var id: String { label }
    }

    /// Only what this item has.
    @MainActor
    private var details: [Detail] {
        var out: [Detail] = []
        if let app = LuskoClipSourceApps.lookup(item.row.sourceBundleID) { out.append(Detail(label: LuskoClipStrings.detailFrom, icon: app.icon, value: app.name)) }
        out.append(Detail(label: LuskoClipStrings.detailCopied, value: LuskoClipStrings.dateDetail(item.row.lastCopiedAt)))
        if item.row.copyCount > 1 { out.append(Detail(label: LuskoClipStrings.detailTimes, value: item.row.copyCount.formatted())) }
        if let body = item.body, item.row.column != "color", item.row.column != "link" {
            out.append(Detail(label: LuskoClipStrings.detailSize, value: LuskoClipRowFormat.size(of: body)))
        }
        if picture != nil, let path = item.filePaths.first {
            out.append(Detail(label: LuskoClipStrings.detailFolder, value: ((path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath))
        }
        if !collections.isEmpty { out.append(Detail(label: LuskoClipStrings.detailIn, value: collections.joined(separator: ", "))) }
        // One caption slot can hide a proposal on the row (S9). It never hides here.
        if let proposal { out.append(Detail(label: LuskoClipStrings.detailProposed, value: proposal, accent: true)) }
        if aiOffered, item.aiNever, !offersNever { out.append(Detail(label: LuskoClipStrings.detailAI, value: LuskoClipStrings.detailAINever)) }
        return out
    }

    private var offersNever: Bool { aiOffered && interactive && item.row.kind == .text }

    private var detailBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(details) { line in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(line.label).foregroundStyle(LuskoClipTheme.tertiary).frame(width: 84, alignment: .leading)
                    HStack(spacing: 5) {
                        if let icon = line.icon { Image(nsImage: icon).resizable().frame(width: 14, height: 14) }
                        Text(line.value).foregroundStyle(line.accent ? LuskoClipTheme.link : LuskoClipTheme.secondary).lineLimit(2)
                    }
                }
                .font(.system(size: 12).monospacedDigit())
            }
            if offersNever {
                Toggle(LuskoClipStrings.neverSendToAI, isOn: Binding(get: { item.aiNever }, set: setNever))
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))
                    .foregroundStyle(LuskoClipTheme.secondary)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Metrics.inset)
        .padding(.top, 10)
        .overlay(alignment: .top) {
            Rectangle().fill(LuskoClipTheme.panelRule).frame(height: 1).padding(.horizontal, Metrics.inset)
        }
        .padding(.top, 10)
    }
}

/// A file's picture, in the card's corners, with the row's play badge at the card's scale.
private struct LuskoClipCardPicture: View {
    let image: NSImage
    let video: Bool

    var body: some View {
        Image(nsImage: image)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: LuskoClipTheme.radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: LuskoClipTheme.radius, style: .continuous).strokeBorder(LuskoClipTheme.panelRule, lineWidth: 1))
            .overlay {
                if video {
                    Image(systemName: "play.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(Color.black.opacity(0.6), in: Circle())
                }
            }
    }
}

/// What the card's panel hosts. Nothing while it is closed, so a hidden panel keeps no text storage.
struct LuskoClipPreviewRoot: View {
    var card: LuskoClipPreviewCard?

    var body: some View {
        if let card { card }
    }
}
