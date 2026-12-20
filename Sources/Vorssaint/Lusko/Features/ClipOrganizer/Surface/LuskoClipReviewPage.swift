// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q6 (docs/lusko/WPQ-CLIPBOARD.md §8.5, §10.5 item 6). "Ready to review": what the AI left, read at a glance. A plain sentence says how much is
// waiting, the proposals are piled by where they would go, biggest pile first, so one Accept can answer for a whole pile, and each row says why. Automatic filings
// sit in their own section under the sentence that they expire until kept. Nothing here moves without a click or a key. APP-ONLY.

import SwiftUI

struct LuskoClipReviewPage: View {
    @ObservedObject var queue: LuskoClipReviewQueue
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if queue.total == 0 {
            LuskoClipEmptyLine(text: LuskoClipStrings.reviewEmpty)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        headline
                        ForEach(queue.groups) { group in
                            pile(group)
                        }
                        if !queue.filed.isEmpty { filedSection }
                    }
                    .padding(16)
                    .frame(maxWidth: 720, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: queue.highlight) { _, id in if let id { proxy.scrollTo(id) } }
            }
        }
    }

    private var headline: some View {
        HStack(spacing: 8) {
            Text(queue.readyCount > 0 ? LuskoClipStrings.reviewHeadline(queue.readyCount) : LuskoClipStrings.reviewOnlyFiledHeadline)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(LuskoClipTheme.ink)
            Spacer(minLength: 8)
            if queue.readyCount > 1 {
                Button(LuskoClipStrings.dismissAll) { queue.dismissAll() }
                Button(LuskoClipStrings.acceptAll) { queue.acceptAll() }.buttonStyle(.borderedProminent)
            }
        }
        .controlSize(.small)
    }

    private func pile(_ group: LuskoClipReviewGroup) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "folder").font(.system(size: 12)).foregroundStyle(LuskoClipTheme.secondary)
                Text(group.name).font(.system(size: 13, weight: .medium)).foregroundStyle(LuskoClipTheme.ink).lineLimit(1)
                if group.isNew { LuskoClipTag(text: LuskoClipStrings.newTag, tone: .accent) }
                Spacer(minLength: 8)
                if group.entries.count > 1 {
                    Button(LuskoClipStrings.acceptGroup(group.entries.count)) { queue.acceptAll(group.entries.map(\.proposalID)) }.controlSize(.small)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            LuskoClipRule()
            ForEach(Array(group.entries.enumerated()), id: \.element.proposalID) { index, entry in
                if index > 0 { LuskoClipRule().padding(.leading, 12) }
                LuskoClipReviewRow(entry: entry, highlighted: queue.highlight == entry.proposalID) {
                    HStack(spacing: 0) {
                        LuskoClipIconButton(symbol: "checkmark", label: LuskoClipStrings.accept, tint: Color.accentColor) { queue.accept(entry.proposalID) }
                        LuskoClipIconButton(symbol: "xmark", label: LuskoClipStrings.dismiss) { queue.dismiss(entry.proposalID) }
                    }
                }
                .id(entry.proposalID)
            }
        }
        .background(LuskoClipTheme.raised)
        .clipShape(RoundedRectangle(cornerRadius: LuskoClipTheme.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: LuskoClipTheme.radius, style: .continuous).strokeBorder(LuskoClipTheme.rule(scheme), lineWidth: 1))
    }

    private var filedSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(LuskoClipStrings.filedHeading).font(.system(size: 13, weight: .medium)).foregroundStyle(LuskoClipTheme.ink)
                    Text(LuskoClipStrings.filedNote).font(.system(size: 12)).foregroundStyle(LuskoClipTheme.secondary)
                }
                Spacer(minLength: 8)
                if queue.filed.count > 1 {
                    Button(LuskoClipStrings.undoAll) { queue.undoAll() }
                    Button(LuskoClipStrings.keepAll) { queue.keepAll() }
                }
            }
            .controlSize(.small)
            VStack(spacing: 0) {
                ForEach(Array(queue.filed.enumerated()), id: \.element.proposalID) { index, entry in
                    if index > 0 { LuskoClipRule().padding(.leading, 12) }
                    LuskoClipReviewRow(entry: entry, showsPlace: true, highlighted: false) {
                        HStack(spacing: 4) {
                            Button(LuskoClipStrings.undo) { queue.undo(entry.proposalID) }
                            Button(LuskoClipStrings.keep) { queue.keep(entry.proposalID) }
                        }
                        .controlSize(.small)
                    }
                }
            }
            .background(LuskoClipTheme.raised, in: RoundedRectangle(cornerRadius: LuskoClipTheme.radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: LuskoClipTheme.radius, style: .continuous).strokeBorder(LuskoClipTheme.rule(scheme), lineWidth: 1))
        }
    }
}

private struct LuskoClipReviewRow<Buttons: View>: View {
    let entry: LuskoClipAIReviewModel.Entry
    var showsPlace = false
    let highlighted: Bool
    @ViewBuilder let buttons: () -> Buttons
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.preview).font(.system(size: 13)).foregroundStyle(LuskoClipTheme.ink).lineLimit(1)
                if let reason = line, !reason.isEmpty {
                    Text(reason).font(.system(size: 12)).foregroundStyle(LuskoClipTheme.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(entry.confidence, format: .percent.precision(.fractionLength(0)))
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundStyle(LuskoClipTheme.tertiary)
                .help(LuskoClipStrings.aiConfidence)
            buttons()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(highlighted ? LuskoClipTheme.panelSelection : .clear)
    }

    private var line: String? {
        guard showsPlace, let place = entry.collectionName else { return entry.reason }
        return entry.reason.isEmpty ? place : LuskoClipStrings.placeAndReason(place, entry.reason)
    }
}
