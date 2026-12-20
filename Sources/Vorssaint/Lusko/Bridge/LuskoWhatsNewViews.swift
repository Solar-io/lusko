// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Part of the same combined work as the rest of this tree, and therefore under
// the same licence. See LICENSE.
//
// Lusko's What's New: the views. Plain SwiftUI over `LuskoRelease` and
// nothing of upstream's, so `Tools/lusko-whats-new-render.sh` can draw them to
// PNG without an application. The window and the Settings wiring that feed
// them live in LuskoWhatsNewWindow.swift. docs/lusko/WHATS-NEW.md.

import SwiftUI

/// The two kinds of change a release lists, always shown apart.
enum LuskoReleaseKind {
    case features
    case fixes

    var title: String {
        switch self {
        case .features: return LuskoWhatsNewStrings.newFeatures
        case .fixes: return LuskoWhatsNewStrings.bugFixes
        }
    }

    /// The same symbols upstream's own release notes use for Added and Fixed.
    var symbol: String {
        switch self {
        case .features: return "plus.circle.fill"
        case .fixes: return "checkmark.circle.fill"
        }
    }

    /// One accent, for what is new. Fixes stay neutral.
    var tint: Color {
        switch self {
        case .features: return .accentColor
        case .fixes: return .secondary
        }
    }
}

/// "New features" or "Bug fixes" with its items, hanging under one column.
struct LuskoReleaseGroupRow: View {
    let kind: LuskoReleaseKind
    let items: [String]

    private let column: CGFloat = 16

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: kind.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(kind.tint)
                    .frame(width: column)
                    .accessibilityHidden(true)
                Text(kind.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(.isHeader)
            }
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("•")
                        .foregroundStyle(.tertiary)
                        .frame(width: column)
                        .accessibilityHidden(true)
                    Text(item)
                        .font(.system(size: 13))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
            }
        }
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Short uppercase text in a thin border, the colour on text and border only.
struct LuskoOutlineTag: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .overlay(
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .stroke(Color.accentColor, lineWidth: 1)
            )
            .fixedSize()
    }
}

/// "Build 3740  2 Nov 2026            INSTALLED"
struct LuskoReleaseHeader: View {
    let release: LuskoRelease
    let isRunning: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(LuskoWhatsNewSupport.title(of: release))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
            if let day = release.date.flatMap({ LuskoWhatsNewSupport.displayDate($0) }) {
                Text(day)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if isRunning {
                LuskoOutlineTag(text: LuskoWhatsNewStrings.installedTag)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Settings > What's New

/// Every release, newest first, one grouped section each.
struct LuskoWhatsNewPage: View {
    let releases: [LuskoRelease]
    let runningBuild: Int?
    /// "Lusko 3.4.1, build 3745".
    let runningLine: String
    @Binding var showAfterUpdate: Bool
    /// Upstream's marketing version and a way to its own notes; nil hides the row.
    var upstreamVersion: String?
    var onShowUpstream: (() -> Void)?

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 3) {
                    Text(LuskoWhatsNewStrings.pageTitle)
                        .font(.title2.bold())
                    Text(LuskoWhatsNewStrings.runningSentence(runningLine))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                VStack(alignment: .leading, spacing: 3) {
                    Toggle(LuskoWhatsNewStrings.showAfterUpdate, isOn: $showAfterUpdate)
                    Text(LuskoWhatsNewStrings.showAfterUpdateCaption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if releases.isEmpty {
                Section {
                    Text(LuskoWhatsNewStrings.empty)
                        .foregroundStyle(.secondary)
                }
            }

            ForEach(releases) { release in
                Section {
                    if !release.features.isEmpty {
                        LuskoReleaseGroupRow(kind: .features, items: release.features)
                    }
                    if !release.fixes.isEmpty {
                        LuskoReleaseGroupRow(kind: .fixes, items: release.fixes)
                    }
                } header: {
                    LuskoReleaseHeader(release: release,
                                       isRunning: release.build != nil && release.build == runningBuild)
                }
            }

            if let upstreamVersion, let onShowUpstream {
                Section {
                    HStack(alignment: .center, spacing: 12) {
                        Text(LuskoWhatsNewStrings.upstreamLine(version: upstreamVersion))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button(LuskoWhatsNewStrings.upstreamButton, action: onShowUpstream)
                    }
                }
            }
        }
        .formStyle(.mixer)
    }
}

// MARK: - The popup

/// Shown once, on the first launch of a build with notes the Mac has not seen.
struct LuskoWhatsNewPopup: View {
    /// Newest first, never empty.
    let releases: [LuskoRelease]
    let runningBuild: Int?
    let icon: Image
    /// Usually the screen's visible height; the list scrolls past it.
    var maxHeight: CGFloat = 640
    let onSeeAll: () -> Void
    let onDone: () -> Void

    static let width: CGFloat = 520
    @State private var listHeight: CGFloat = 0

    private var listLimit: CGFloat { max(160, maxHeight - 230) }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.top, 30)
                .padding(.horizontal, 28)
                .padding(.bottom, 18)

            ScrollView {
                list
                    .padding(.horizontal, 20)
                    .padding(.bottom, 20)
                    .background(GeometryReader { proxy in
                        Color.clear.preference(key: LuskoWhatsNewListHeight.self, value: proxy.size.height)
                    })
            }
            .frame(height: listHeight > 0 ? min(listHeight, listLimit) : nil)
            .onPreferenceChange(LuskoWhatsNewListHeight.self) { listHeight = $0 }

            footer
        }
        .frame(width: Self.width)
        .background(LuskoTheme.window)
        .onExitCommand(perform: onDone)
    }

    private var header: some View {
        VStack(spacing: 10) {
            icon
                .resizable()
                .interpolation(.high)
                .frame(width: 56, height: 56)
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                Text(LuskoWhatsNewStrings.popupTitle)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(LuskoWhatsNewSupport.coverage(of: releases))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }
        .frame(maxWidth: .infinity)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(releases) { release in
                VStack(alignment: .leading, spacing: 7) {
                    // One release is named in the header already.
                    if releases.count > 1 {
                        LuskoReleaseHeader(release: release,
                                           isRunning: release.build != nil && release.build == runningBuild)
                            .padding(.horizontal, 4)
                    }
                    LuskoReleaseCard(release: release)
                }
            }
        }
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 10) {
                Button(LuskoWhatsNewStrings.seeAll, action: onSeeAll)
                Spacer()
                Button(LuskoWhatsNewStrings.done, action: onDone)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.luskoProminent)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
    }
}

/// The popup's version of a grouped Form section: fill, hairline, and a rule
/// between the features and the fixes.
struct LuskoReleaseCard: View {
    let release: LuskoRelease

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !release.features.isEmpty {
                LuskoReleaseGroupRow(kind: .features, items: release.features)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
            }
            if !release.features.isEmpty && !release.fixes.isEmpty {
                Divider().padding(.leading, 14)
            }
            if !release.fixes.isEmpty {
                LuskoReleaseGroupRow(kind: .fixes, items: release.fixes)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(LuskoTheme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(LuskoTheme.hairline, lineWidth: 1)
        )
    }
}

private struct LuskoWhatsNewListHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
