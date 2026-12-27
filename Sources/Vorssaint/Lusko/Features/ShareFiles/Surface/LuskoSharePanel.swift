// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The popover: a place to drop files, what is going up, and what is shared. APP-ONLY (Surface/). It draws a plain
// value and answers through closures, so Tools/lusko-share-files-render.sh can draw every state without a cloud.

import SwiftUI
import UniformTypeIdentifiers

struct LuskoSharePanelState: Equatable {
    var setup = LuskoShareSetup.ready
    var accounts: [LuskoShareAccount] = []
    var chosen: LuskoShareAccount?
    var expiry = LuskoShareExpiry.never
    var uploads: [LuskoShareUpload] = []
    var shares: [LuskoShareItem] = []
    var notice: LuskoShareNotice?
    var now = Date()
}

struct LuskoShareActions {
    var drop: ([URL]) -> Void = { _ in }
    var chooseFiles: () -> Void = {}
    var fix: (LuskoShareSetup) -> Void = { _ in }
    var chooseAccount: (String) -> Void = { _ in }
    var chooseExpiry: (LuskoShareExpiry) -> Void = { _ in }
    var openSettings: () -> Void = {}
    var dismissNotice: () -> Void = {}
    var cancel: (String) -> Void = { _ in }
    var retry: (String) -> Void = { _ in }
    var copy: (String) -> Void = { _ in }
    var shorten: (String) -> Void = { _ in }
    var setExpiry: (String, LuskoShareExpiry) -> Void = { _, _ in }
    var stop: (String) -> Void = { _ in }
    var forget: (String) -> Void = { _ in }
}

struct LuskoSharePanel: View {
    let state: LuskoSharePanelState
    let words: LuskoShareStrings
    let actions: LuskoShareActions
    /// For the render tool; the app starts with none.
    var confirming: String?
    var isTargetedForRender = false

    static let width: CGFloat = 400
    private static let margin: CGFloat = 14
    @State private var isTargeted = false
    @State private var listHeight: CGFloat = 0

    private var isReady: Bool { state.setup == .ready }
    private var isQuiet: Bool { state.uploads.isEmpty && state.shares.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if isReady {
                dropArea
                destination
            } else {
                LuskoShareSetupCard(setup: state.setup, words: words, fix: actions.fix)
            }
            if let notice = state.notice, notice.tone != .copied {
                LuskoShareNoticeBar(notice: notice, words: words, dismiss: actions.dismissNotice)
            }
            if !isQuiet { list }
        }
        .padding(Self.margin)
        .frame(width: Self.width)
        .background(LuskoTheme.window)
        // The whole popover takes files, not only the dashed box.
        .onDrop(of: isReady ? [.fileURL] : [], isTargeted: $isTargeted) { providers in
            LuskoShareDrop.read(providers, then: actions.drop)
            return true
        }
        .luskoChrome()
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(words.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            LuskoShareIconButton(symbol: "gearshape", label: words.settings, action: actions.openSettings)
        }
        .padding(.leading, 2)
        .padding(.vertical, -4)
    }

    // MARK: Dropping

    private var dropArea: some View {
        LuskoShareDropArea(isTargeted: isTargeted || isTargetedForRender, isTall: isQuiet, words: words,
                           chooseFiles: actions.chooseFiles)
    }

    /// Where the next drop goes and how long its link lasts, both changed right here.
    private var destination: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 16) {
                if let chosen = state.chosen {
                    HStack(spacing: state.accounts.count > 1 ? 0 : 5) {
                        Text(words.goesTo).foregroundStyle(LuskoTheme.muted)
                        if state.accounts.count > 1 {
                            LuskoShareMenu(title: chosen.label, label: "\(words.account): \(chosen.label)") {
                                ForEach(state.accounts) { account in
                                    Toggle(isOn: .init(get: { account.id == chosen.id }, set: { _ in actions.chooseAccount(account.id) })) {
                                        Text(account.label)
                                    }
                                }
                            }
                        } else {
                            Text(chosen.label).fontWeight(.medium).foregroundStyle(LuskoTheme.ink).lineLimit(1)
                        }
                    }
                }
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    Text(words.ends).foregroundStyle(LuskoTheme.muted)
                    LuskoShareMenu(title: words.newExpiry(state.expiry), label: "\(words.linksEnd): \(words.expiry(state.expiry))") {
                        ForEach(LuskoShareExpiry.choices(for: state.chosen?.provider ?? .drive), id: \.self) { choice in
                            Toggle(isOn: .init(get: { choice == state.expiry }, set: { _ in actions.chooseExpiry(choice) })) {
                                Text(words.expiry(choice))
                            }
                        }
                    }
                }
                .layoutPriority(1)
            }
            .font(.system(size: 12.5))
            Text(words.whatHappens).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 4)
    }

    // MARK: What is shared

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if !state.uploads.isEmpty {
                    section(words.uploadingHeader) {
                        ForEach(state.uploads) { upload in
                            divided(upload.id != state.uploads.first?.id) {
                                LuskoShareUploadRow(upload: upload, words: words, cancel: { actions.cancel(upload.id) },
                                                    retry: { actions.retry(upload.id) })
                            }
                        }
                    }
                }
                if !state.shares.isEmpty {
                    section(words.sharedHeader) {
                        ForEach(state.shares) { share in
                            divided(share.id != state.shares.first?.id) {
                                LuskoShareRow(share: share, isCopied: state.notice.map { $0.shareID == share.id && $0.tone != .problem } ?? false,
                                              showsAccount: state.accounts.count > 1, now: state.now, words: words, actions: actions,
                                              isConfirming: confirming == share.id)
                            }
                        }
                    }
                }
            }
            // Room for the cards' own shadow and focus rings, which the scroll view would cut.
            .padding(.horizontal, 4).padding(.bottom, 8)
            .background(GeometryReader { proxy in
                Color.clear.preference(key: LuskoShareListHeight.self, value: proxy.size.height)
            })
        }
        .scrollBounceBehavior(.basedOnSize)
        .padding(.horizontal, -4).padding(.bottom, -8)
        .frame(height: min(max(listHeight, 40), 348))
        .onPreferenceChange(LuskoShareListHeight.self) { listHeight = $0 }
    }

    private func section(_ title: String, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(LuskoTheme.ink2)
                .padding(.leading, 4)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { rows() }
                .luskoCardBackground()
        }
    }

    @ViewBuilder
    private func divided(_ hasLine: Bool, @ViewBuilder row: () -> some View) -> some View {
        if hasLine { Rectangle().fill(LuskoTheme.hairline).frame(height: 1).padding(.horizontal, 10) }
        row().padding(.horizontal, 10).padding(.vertical, 9)
    }
}

private struct LuskoShareListHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Dropped files, from SwiftUI's providers.
enum LuskoShareDrop {
    static func read(_ providers: [NSItemProvider], then done: @escaping ([URL]) -> Void) {
        var found: [(Int, URL)] = []
        let lock = NSLock(), group = DispatchGroup()
        for (index, provider) in providers.enumerated() where provider.canLoadObject(ofClass: URL.self) {
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url, url.isFileURL { lock.withLock { found.append((index, url)) } }
                group.leave()
            }
        }
        group.notify(queue: .main) { done(found.sorted { $0.0 < $1.0 }.map(\.1)) }
    }
}

// MARK: - The pieces above the list

/// The dashed box. With nothing shared yet it is the whole point of the popover; later it steps back to one line.
struct LuskoShareDropArea: View {
    let isTargeted: Bool
    let isTall: Bool
    let words: LuskoShareStrings
    let chooseFiles: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: LuskoTheme.groupRadius, style: .continuous)
        Button(action: chooseFiles) {
            Group {
                if isTall { tall } else { short }
            }
            .frame(maxWidth: .infinity)
            .background(shape.fill(isTargeted ? LuskoTheme.accentSoft : hovering ? LuskoTheme.well : LuskoTheme.surface))
            .overlay(shape.strokeBorder(isTargeted ? LuskoTheme.accent : LuskoTheme.line,
                                        style: StrokeStyle(lineWidth: isTargeted ? 2 : 1.5, dash: isTargeted ? [] : [5, 4])))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .luskoFocusRing(shape)
        .animation(.easeOut(duration: 0.12), value: isTargeted)
        .accessibilityLabel(words.chooseFiles)
        .accessibilityHint(words.whatHappens)
    }

    private var title: String { isTargeted ? words.dropNow : words.dropTitle }

    private func glyph(_ size: CGFloat) -> some View {
        Image(systemName: isTargeted ? "arrow.up.doc.fill" : "arrow.up.doc")
            .font(.system(size: size, weight: .regular)).foregroundStyle(LuskoTheme.accentInk)
    }

    private var tall: some View {
        VStack(spacing: 0) {
            glyph(30)
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(LuskoTheme.ink).padding(.top, 10)
            chooseLabel.padding(.top, 12)
        }
        .padding(.vertical, 22)
    }

    private var short: some View {
        HStack(spacing: 10) {
            glyph(18)
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
            Spacer(minLength: 8)
            chooseLabel
        }
        .padding(.leading, 14).padding(.trailing, 9)
        .frame(height: 50)
    }

    /// Looks like the button it is; the box around it does the same.
    private var chooseLabel: some View {
        Text(words.chooseFiles).font(.system(size: 12.5, weight: .medium)).foregroundStyle(LuskoTheme.ink)
            .lineLimit(1)
            .padding(.horizontal, 13).frame(height: 32)
            .background(Capsule(style: .continuous).fill(LuskoTheme.surface))
            .overlay(Capsule(style: .continuous).strokeBorder(LuskoTheme.line, lineWidth: 1))
            .fixedSize()
    }
}

/// What is missing before anything can be shared, and the one thing to press.
struct LuskoShareSetupCard: View {
    let setup: LuskoShareSetup
    let words: LuskoShareStrings
    let fix: (LuskoShareSetup) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Image(systemName: setup == .cannotRun ? "exclamationmark.icloud" : setup == .chooseBucket ? "externaldrive.badge.icloud" : "icloud")
                    .font(.system(size: 17, weight: .medium)).foregroundStyle(LuskoTheme.accentInk)
                    .accessibilityHidden(true)
                Text(words.setupTitle(setup)).font(.system(size: 15, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
            }
            Text(words.setupDetail(setup)).font(.system(size: 12.5)).foregroundStyle(LuskoTheme.ink2)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
            if let button = words.setupButton(setup) {
                Button(button) { fix(setup) }
                    .buttonStyle(LuskoShareFilled())
                    .padding(.top, 14)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .luskoCardBackground()
    }
}

struct LuskoShareNoticeBar: View {
    let notice: LuskoShareNotice
    let words: LuskoShareStrings
    let dismiss: () -> Void

    var body: some View {
        let isProblem = notice.tone == .problem
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: isProblem ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isProblem ? LuskoTheme.bad : LuskoTheme.ok)
                .accessibilityHidden(true)
            Text(notice.text).font(.system(size: 12.5)).foregroundStyle(LuskoTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if isProblem {
                LuskoShareIconButton(symbol: "xmark", label: words.dismiss, size: 28, action: dismiss)
                    .padding(.vertical, -8).padding(.trailing, -4)
            }
        }
        .padding(.horizontal, 11).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: LuskoTheme.rowRadius, style: .continuous).fill(LuskoTheme.sunk))
        .overlay(RoundedRectangle(cornerRadius: LuskoTheme.rowRadius, style: .continuous).strokeBorder(LuskoTheme.hairline, lineWidth: 1))
    }
}
