// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One share and one upload, as the popover and the settings page list them. APP-ONLY (Surface/).

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct LuskoShareUploadRow: View {
    let upload: LuskoShareUpload
    let words: LuskoShareStrings
    let cancel: () -> Void
    var retry: () -> Void = {}
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 10) {
            LuskoShareFileIcon(name: upload.name, isFolder: false)
            VStack(alignment: .leading, spacing: 5) {
                Text(upload.name).font(.system(size: 13, weight: .medium)).foregroundStyle(LuskoTheme.ink)
                    .lineLimit(1).truncationMode(.middle).help(upload.name)
                if upload.problem == nil { bar }
                Text(line).font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(upload.problem == nil ? LuskoTheme.muted : LuskoTheme.bad)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if upload.problem != nil {
                Spacer(minLength: 0)
                LuskoSharePill(title: words.retry, height: 28, action: retry)
            }
            LuskoShareIconButton(symbol: "xmark", label: upload.problem == nil ? words.cancelUpload : words.dismiss,
                                 action: cancel)
        }
        .accessibilityElement(children: .contain)
    }

    private var fraction: Double {
        switch upload.stage {
        case .preparing, .failed: return 0
        case .sending(let done): return done
        case .linking: return 1
        }
    }

    private var bar: some View {
        Capsule().fill(LuskoTheme.well).frame(height: 5)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule().fill(LuskoTheme.accent(for: scheme)).frame(width: max(fraction > 0 ? 5 : 0, proxy.size.width * fraction))
                }
            }
            .animation(.easeOut(duration: 0.2), value: fraction)
            .accessibilityElement()
            .accessibilityLabel(words.uploading(upload.name))
            .accessibilityValue("\(Int(fraction * 100))%")
    }

    private var line: String {
        switch upload.stage {
        case .preparing: return words.preparing
        case .linking: return words.linking
        case .failed(let why): return words.uploadFailed(why)
        case .sending: return words.sent(LuskoShareBytes.text(upload.sent), of: LuskoShareBytes.text(upload.total))
        }
    }
}

struct LuskoShareRow: View {
    let share: LuskoShareItem
    let isCopied: Bool
    let showsAccount: Bool
    let now: Date
    let words: LuskoShareStrings
    let actions: LuskoShareActions
    @State var isConfirming = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(share: LuskoShareItem, isCopied: Bool, showsAccount: Bool, now: Date, words: LuskoShareStrings,
         actions: LuskoShareActions, isConfirming: Bool = false) {
        self.share = share
        self.isCopied = isCopied
        self.showsAccount = showsAccount
        self.now = now
        self.words = words
        self.actions = actions
        _isConfirming = State(initialValue: isConfirming)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                LuskoShareFileIcon(name: share.name, isFolder: share.isFolder)
                VStack(alignment: .leading, spacing: 1) {
                    Text(share.name).font(.system(size: 13, weight: .medium)).foregroundStyle(LuskoTheme.ink)
                        .lineLimit(1).truncationMode(.middle).help(share.name)
                        .zIndex(1)  // The end menu's hover well reaches up under the name.
                    detail
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if share.link != nil, share.problem == nil {
                    LuskoShareCopyButton(isCopied: isCopied, words: words) { actions.copy(share.id) }
                    LuskoShareIconButton(symbol: "xmark", label: words.stopSharing,
                                             tint: isConfirming ? LuskoTheme.bad : LuskoTheme.ink2) { toggleConfirm() }
                        .padding(.leading, -4).padding(.trailing, -4)
                } else if share.isStopping, share.problem == nil {
                    ProgressView().controlSize(.small)
                }
            }
            if let problem = share.problem {
                HStack(alignment: .bottom, spacing: 10) {
                    Text(problem).font(.system(size: 12)).foregroundStyle(LuskoTheme.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    LuskoSharePill(title: words.removeFromList, height: 30) { actions.forget(share.id) }
                }
                .padding(.leading, 42)
            }
            if isConfirming, share.link != nil { confirm }
        }
        .accessibilityElement(children: .contain)
    }

    private func toggleConfirm() {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { isConfirming.toggle() }
    }

    // MARK: The line under the name

    @ViewBuilder
    private var detail: some View {
        if share.problem != nil {
            Label(words.iconProblemShort, systemImage: "exclamationmark.triangle.fill")
                .labelStyle(LuskoShareTightLabel())
                .font(.system(size: 11.5, weight: .medium)).foregroundStyle(LuskoTheme.warn)
                .padding(.top, 1)
        } else if share.isStopping {
            Text(words.stopping).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 1)
        } else {
            HStack(spacing: 0) {
                LuskoShareMenu(title: words.timeLeft(share.expires, now: now), label: words.changeEnd, color: LuskoTheme.ink2) {
                    Section(words.endMenuHeader) {
                        ForEach(LuskoShareExpiry.choices(for: share.provider), id: \.self) { choice in
                            Button(words.expiry(choice)) { actions.setExpiry(share.id, choice) }
                        }
                    }
                    if share.laterEndCanChangeLink {
                        Section { Text(words.laterEndNote) }
                    }
                }
                .help(words.changeEnd)
                .fixedSize()
                .padding(.leading, -6).padding(.trailing, -4)
                ViewThatFits(in: .horizontal) {
                    if showsAccount { Text(" · " + size + " · " + share.accountLabel) }
                    Text(" · " + size)
                    Text("")
                }
                .foregroundStyle(LuskoTheme.muted).lineLimit(1)
                .help(share.accountLabel)
                Spacer(minLength: 0)
            }
            .font(.system(size: 11.5))
            .frame(height: 22)
            if share.canGetShortLink {
                Button { actions.shorten(share.id) } label: {
                    Label(words.getShortLink, systemImage: "link").labelStyle(LuskoShareTightLabel())
                        .font(.system(size: 11.5, weight: .medium)).foregroundStyle(LuskoTheme.accentInk)
                        .frame(height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var size: String { LuskoShareBytes.text(share.bytes) }

    // MARK: Asking before the copy is deleted

    private var confirm: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(words.stopDetail(share.provider)).font(.system(size: 12)).foregroundStyle(LuskoTheme.ink2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                LuskoSharePill(title: words.keepSharing, height: 32) { toggleConfirm() }
                Button(words.stopSharing) {
                    toggleConfirm()
                    actions.stop(share.id)
                }
                .buttonStyle(LuskoShareFilled(fill: LuskoTheme.bad, height: 32, isWide: false))
            }
        }
        .padding(.leading, 42)
        .transition(.opacity)
    }
}

/// "Copy Link", which says "Copied" in place without changing size.
private struct LuskoShareCopyButton: View {
    let isCopied: Bool
    let words: LuskoShareStrings
    let copy: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = Capsule(style: .continuous)
        Button(action: copy) {
            ZStack {
                Text(words.copyLink).opacity(isCopied ? 0 : 1)
                Label(words.copied, systemImage: "checkmark").labelStyle(LuskoShareTightLabel())
                    .foregroundStyle(LuskoTheme.ok).opacity(isCopied ? 1 : 0)
            }
            .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
            .lineLimit(1)
            .padding(.horizontal, 13).frame(height: 32)
            .background(shape.fill(hovering ? LuskoTheme.well : LuskoTheme.surface))
            .overlay(shape.strokeBorder(isCopied ? LuskoTheme.ok : LuskoTheme.line, lineWidth: 1))
            .contentShape(shape)
            .fixedSize()
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .luskoFocusRing(shape)
        .accessibilityLabel(isCopied ? words.copied : words.copyLink)
    }
}

/// The system's icon for that kind of file. The file itself may be long gone.
struct LuskoShareFileIcon: View {
    let name: String
    let isFolder: Bool

    var body: some View {
        let type = isFolder ? UTType.folder : UTType(filenameExtension: (name as NSString).pathExtension) ?? .data
        Image(nsImage: NSWorkspace.shared.icon(for: type)).resizable().interpolation(.high)
            .frame(width: 32, height: 32)
            .accessibilityHidden(true)
    }
}

enum LuskoShareBytes {
    private static let formatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false  // "0 KB of 3 GB", not "Zero KB of 3 GB".
        return formatter
    }()

    static func text(_ count: Int64) -> String { formatter.string(fromByteCount: count) }
}

/// The note under the icon while the popover is closed (`LuskoShareNotePanel`).
struct LuskoShareNoteView: View {
    let content: LuskoShareNoteContent

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 2) {
                Text(content.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                    .lineLimit(content.tone == .uploading ? 1 : nil).truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail = content.detail {
                    Text(detail).font(.system(size: 12)).foregroundStyle(LuskoTheme.ink2)
                        .lineLimit(content.tone == .uploading ? 3 : 1).truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 13).padding(.vertical, 11)
        .frame(width: 300, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: LuskoTheme.groupRadius, style: .continuous).fill(LuskoTheme.surface))
        .overlay(RoundedRectangle(cornerRadius: LuskoTheme.groupRadius, style: .continuous).strokeBorder(LuskoTheme.line, lineWidth: 1))
        .fixedSize(horizontal: false, vertical: true)
        .luskoChrome()
    }

    private var symbol: String {
        switch content.tone {
        case .uploading: return "arrow.up.circle"
        case .copied, .done: return "checkmark.circle.fill"
        case .problem: return "exclamationmark.triangle.fill"
        }
    }

    private var color: Color {
        switch content.tone {
        case .uploading: return LuskoTheme.accentInk
        case .copied, .done: return LuskoTheme.ok
        case .problem: return LuskoTheme.bad
        }
    }
}
