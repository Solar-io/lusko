// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// "Share this file?": what the Finder menu item asks before anything is uploaded. APP-ONLY (Surface/).

import SwiftUI

struct LuskoShareQuestionView: View {
    let question: LuskoShareQuestion
    /// False for a moment after it appears, so a click meant for something else cannot land on Share.
    var isArmed = true
    let answer: (Bool) -> Void
    @FocusState private var cancelHasFocus: Bool

    static let width: CGFloat = 380
    private static let rowHeight: CGFloat = 46
    /// Half a row stays cut off, which says there is more to scroll to.
    private static let visibleRows: CGFloat = 4.5

    private var words: LuskoShareStrings { .current }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: LuskoTheme.groupRadius, style: .continuous)
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(words.askTitle(count: question.items.count, isFolder: question.items.first?.isFolder == true))
                    .font(.system(size: 16, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(words.askDetail).font(.system(size: 13)).foregroundStyle(LuskoTheme.ink)
            }
            .fixedSize(horizontal: false, vertical: true)

            files

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(words.goesTo).foregroundStyle(LuskoTheme.ink2)
                Text(question.account.label == question.account.providerName
                     ? question.account.label : "\(question.account.label) (\(question.account.providerName))")
                    .fontWeight(.medium).foregroundStyle(LuskoTheme.ink).lineLimit(1).truncationMode(.middle)
                    .help(question.account.label)
            }
            .font(.system(size: 13))
            .accessibilityElement(children: .combine)

            VStack(alignment: .leading, spacing: 6) {
                Text(words.askNotYou)
                if question.turnedAnotherAway { Text(words.askTurnedAway).foregroundStyle(LuskoTheme.ink) }
            }
            .font(.system(size: 12)).foregroundStyle(LuskoTheme.ink2)
            .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Text(words.askCount(question.items.count))
                    .font(.system(size: 13, weight: .semibold).monospacedDigit()).foregroundStyle(LuskoTheme.ink)
                    .fixedSize()
                Spacer(minLength: 0)
                // The keyboard starts on Cancel, and Share has no key of its own: a Return or Space meant for another
                // window cannot share a file. It takes a click, or Tab to it on purpose.
                LuskoSharePill(title: words.askCancel, height: 36) { answer(false) }
                    .focused($cancelHasFocus)
                    .keyboardShortcut(.cancelAction)
                Button(words.chooseFilesPrompt) { answer(true) }
                    .buttonStyle(LuskoShareFilled(isWide: false))
                    .luskoFocusRing(Capsule(style: .continuous))
                    .opacity(isArmed ? 1 : 0.5)
                    .disabled(!isArmed)
            }
        }
        .onAppear { cancelHasFocus = true }
        .padding(18)
        .frame(width: Self.width, alignment: .leading)
        .background(shape.fill(LuskoTheme.surface))
        .overlay(shape.strokeBorder(LuskoTheme.line, lineWidth: 1))
        .fixedSize(horizontal: false, vertical: true)
        .luskoChrome()
    }

    /// Every item, with its folder. A long list scrolls; it is never shortened.
    private var files: some View {
        let listed = question.listed
        return Group {
            if CGFloat(listed.count) <= Self.visibleRows {
                VStack(alignment: .leading, spacing: 0) { rows(listed) }
            } else {
                ScrollView { LazyVStack(alignment: .leading, spacing: 0) { rows(listed) } }
                    .scrollIndicatorsFlash(onAppear: true)
                    .frame(height: Self.rowHeight * Self.visibleRows)
            }
        }
        .background(RoundedRectangle(cornerRadius: LuskoTheme.rowRadius, style: .continuous).fill(LuskoTheme.sunk))
        .clipShape(RoundedRectangle(cornerRadius: LuskoTheme.rowRadius, style: .continuous))
    }

    private func rows(_ items: [LuskoShareQuestion.Item]) -> some View {
        ForEach(Array(items.enumerated()), id: \.offset) { row($0.element) }
    }

    private func row(_ item: LuskoShareQuestion.Item) -> some View {
        HStack(spacing: 9) {
            Image(systemName: item.isFolder ? "folder" : "doc")
                .font(.system(size: 13, weight: .medium)).foregroundStyle(LuskoTheme.ink2)
                .frame(width: 18).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                // Cut in the middle, so the ending still says what kind of file it is.
                Text(item.name).font(.system(size: 13, weight: .medium)).foregroundStyle(LuskoTheme.ink)
                    .lineLimit(1).truncationMode(.middle)
                HStack(spacing: 0) {
                    Text(item.place).truncationMode(.middle)
                    if item.isFolder { Text(verbatim: " · " + words.askWholeFolder).fixedSize() }
                }
                .font(.system(size: 12)).foregroundStyle(LuskoTheme.ink2).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 11)
        .frame(height: Self.rowHeight)
        .contentShape(Rectangle())
        .help(LuskoShareQuestion.readable(item.url.path))
        .accessibilityElement(children: .combine)
    }
}
