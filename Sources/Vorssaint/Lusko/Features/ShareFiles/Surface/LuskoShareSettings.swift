// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Share Files' one settings page: where copies go, how long links last, how several files travel, and everything
// shared right now. APP-ONLY (Surface/). It draws plain values; `LuskoShareSettingsPage` feeds it.

import SwiftUI

enum LuskoShareBuckets: Equatable {
    case idle, loading, loaded([String]), failed(String)
}

struct LuskoShareSettings: View {
    let state: LuskoSharePanelState
    let words: LuskoShareStrings
    let actions: LuskoShareActions
    var buckets = LuskoShareBuckets.idle
    /// nil while no service makes short links: then nothing about them is shown.
    var shortLinkHost: String?
    var showsIcon = true
    var showsShelf = true
    @Binding var zip: Bool
    @Binding var shortLinks: Bool
    var loadBuckets: () -> Void = {}
    var chooseBucket: (String) -> Void = { _ in }

    private var isS3: Bool { state.chosen?.provider == .s3 }

    var body: some View {
        Form {
            if state.chosen == nil {
                Section { LuskoShareSetupCardRow(setup: state.setup, words: words, fix: actions.fix) }
            } else {
                destination
                newLinks
            }
            if let notice = state.notice, notice.tone != .copied {
                Section { LuskoShareNoticeRow(notice: notice, words: words, dismiss: actions.dismissNotice) }
            }
            shared
            if state.chosen != nil { ways }
        }
        .formStyle(.mixer)
    }

    // MARK: Where copies go

    private var destination: some View {
        Section {
            if state.accounts.count > 1 {
                Picker(words.account, selection: .init(get: { state.chosen?.id ?? "" }, set: actions.chooseAccount)) {
                    ForEach(state.accounts) { Text(name($0)).tag($0.id) }
                }
            } else if let chosen = state.chosen {
                LabeledContent(words.account) { Text(name(chosen)).foregroundStyle(LuskoTheme.ink2) }
            }
            if isS3 { bucketRow }
        } header: {
            Text(words.whereHeader)
        } footer: {
            Text(words.whereFooter)
        }
    }

    private func name(_ account: LuskoShareAccount) -> String {
        account.label.localizedCaseInsensitiveContains(account.providerName) ? account.label
            : "\(account.label) (\(account.providerName))"
    }

    @ViewBuilder
    private var bucketRow: some View {
        let current = state.chosen?.bucket
        switch buckets {
        case .idle, .loading:
            LabeledContent(words.bucket) {
                HStack(spacing: 8) {
                    Text(current ?? words.loadingBuckets).foregroundStyle(LuskoTheme.ink2)
                    ProgressView().controlSize(.small)
                }
            }
        case .failed(let problem):
            VStack(alignment: .leading, spacing: 4) {
                LabeledContent(words.bucket) {
                    HStack(spacing: 10) {
                        if let current { Text(current).foregroundStyle(LuskoTheme.ink2) }
                        Button(words.tryAgain, action: loadBuckets)
                    }
                }
                Text(problem).font(.caption).foregroundStyle(LuskoTheme.bad).fixedSize(horizontal: false, vertical: true)
            }
        case .loaded(let names):
            // A bucket chosen before that the list no longer has stays visible instead of silently changing.
            let all = names + (current.map { names.contains($0) ? [] : [$0] } ?? [])
            if all.isEmpty {
                LabeledContent(words.bucket) { Text(words.noBuckets).foregroundStyle(LuskoTheme.warn) }
            } else {
                Picker(words.bucket, selection: .init(get: { current ?? "" }, set: { if !$0.isEmpty { chooseBucket($0) } })) {
                    if current == nil { Text(words.pickBucket).tag("") }
                    ForEach(all, id: \.self) { Text($0).tag($0) }
                }
            }
        }
    }

    // MARK: New links

    private var newLinks: some View {
        Section {
            row(words.linksEnd, note: isS3 ? words.s3Limit : nil) {
                LuskoSegmented(options: LuskoShareExpiry.choices(for: state.chosen?.provider ?? .drive),
                               selection: .init(get: { state.expiry }, set: actions.chooseExpiry), verticalPadding: 6,
                               title: words.expiry)
            }
            row(words.several, note: isS3 ? words.s3Zip : nil) {
                if !isS3 {
                    LuskoSegmented(options: [false, true], selection: $zip, verticalPadding: 6) { $0 ? words.asZip : words.asFolder }
                }
            }
            if let shortLinkHost {
                Toggle(isOn: $shortLinks) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(words.shortLinks)
                        Text(words.shortLinksDetail(shortLinkHost)).font(.caption).foregroundStyle(LuskoTheme.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        } header: {
            Text(words.newHeader)
        } footer: {
            Text(words.newFooter)
        }
    }

    private func row(_ title: String, note: String?, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let note {
                    Text(note).font(.caption).foregroundStyle(LuskoTheme.ink2).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            control().fixedSize()
        }
    }

    // MARK: Shared now

    private var shared: some View {
        Section {
            ForEach(state.uploads) { upload in
                LuskoShareUploadRow(upload: upload, words: words, cancel: { actions.cancel(upload.id) },
                                                    retry: { actions.retry(upload.id) })
            }
            ForEach(state.shares) { share in
                LuskoShareRow(share: share, isCopied: state.notice.map { $0.shareID == share.id && $0.tone != .problem } ?? false,
                              showsAccount: state.accounts.count > 1, now: state.now, words: words, actions: actions)
            }
            if state.uploads.isEmpty, state.shares.isEmpty {
                Text(words.nothingShared).foregroundStyle(LuskoTheme.muted)
            }
        } header: {
            Text(words.nowHeader)
        } footer: {
            Text(words.nowFooter)
        }
    }

    // MARK: Ways to share

    private var ways: some View {
        Section(words.waysHeader) {
            if showsIcon { way("menubar.arrow.up.rectangle", words.wayIcon) }
            if showsShelf { way("tray", words.wayShelf) }
            way("cursorarrow.click.2", words.wayFinder)
        }
    }

    private func way(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 14)).foregroundStyle(LuskoTheme.muted).frame(width: 22)
                .accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The popover's card, flat, for a form's own card.
private struct LuskoShareSetupCardRow: View {
    let setup: LuskoShareSetup
    let words: LuskoShareStrings
    let fix: (LuskoShareSetup) -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(words.setupTitle(setup)).font(.system(size: 13, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                Text(words.setupDetail(setup)).font(.system(size: 12)).foregroundStyle(LuskoTheme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if let button = words.setupButton(setup) {
                Button(button) { fix(setup) }.buttonStyle(LuskoShareFilled(height: 32, isWide: false)).fixedSize()
            }
        }
        .padding(.vertical, 4)
    }
}

private struct LuskoShareNoticeRow: View {
    let notice: LuskoShareNotice
    let words: LuskoShareStrings
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: notice.tone == .problem ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(notice.tone == .problem ? LuskoTheme.bad : LuskoTheme.ok).accessibilityHidden(true)
            Text(notice.text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if notice.tone == .problem {
                LuskoShareIconButton(symbol: "xmark", label: words.dismiss, size: 28, action: dismiss)
            }
        }
    }
}
