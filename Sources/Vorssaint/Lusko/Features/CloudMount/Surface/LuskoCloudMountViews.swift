// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H5. The Cloud Mount Settings page and menu bar panel section, as
// PRESENTATIONAL views (docs/lusko/WPH-CLOUD-MOUNT.md §7.5, §18). APP-ONLY.
//
// These views take a `LuskoCloudPage` (decided by the pure `LuskoCloudSurface`) and
// a bag of closures. They read no singleton, start nothing and touch no file, so the
// fixture renderer (`Tools/lusko-wph-h5-render.sh`) compiles them on their own and
// draws every state without rclone or a mount. The live wiring is
// `LuskoCloudMountSurface.swift`.
//
// LOOK. Native grouped Form like the other Lusko pages, one card per account. The
// first thing read is the headline sentence; status is a short outline tag (the maintainer's
// guide §6); colour appears only where it means something; the single accent is the
// system accent. Tag and message colours are darkened in light mode and lightened in
// dark mode so the small text keeps 4.5:1 contrast on the card.

import SwiftUI

// MARK: - Colour

enum LuskoCloudPalette {
    /// Text and border colour for a tone: Lusko's status colours, legible for 9-12 pt text on the
    /// card in both appearances.
    static func color(_ tone: LuskoCloudTone) -> Color {
        switch tone {
        case .neutral:  return LuskoTheme.muted
        case .progress: return LuskoTheme.accentInk
        case .positive: return LuskoTheme.ok
        case .caution:  return LuskoTheme.warn
        case .critical: return LuskoTheme.bad
        }
    }
}

// MARK: - Small pieces

/// The outline status tag: short caps, thin border, colour on text and border only.
struct LuskoCloudTagView: View {
    let tag: LuskoCloudTag

    var body: some View {
        let color = LuskoCloudPalette.color(tag.tone)
        Text(tag.text.uppercased())
            .font(.system(size: 9.5, weight: .semibold))
            .tracking(0.5)
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(color.opacity(0.75), lineWidth: 1))
            .accessibilityLabel(tag.text)
    }
}

/// The provider glyph in a neutral tile. One tint for every provider: no brand colours.
struct LuskoCloudProviderTile: View {
    let symbolName: String
    var size: CGFloat = 32

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
            .fill(LuskoTheme.accentSoft)
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: symbolName)
                    .font(.system(size: size * 0.44, weight: .medium))
                    .foregroundStyle(LuskoTheme.accentInk))
            .accessibilityHidden(true)
    }
}

// MARK: - Actions

/// Everything a page or panel can ask for. The live wiring fills these in; a
/// fixture leaves them empty.
struct LuskoCloudPageActions {
    var setMounted: (String, Bool) -> Void = { _, _ in }
    /// A row action (`accountID` set) or the banner's (`nil`).
    var perform: (String?, LuskoCloudAction) -> Void = { _, _ in }
    var showInFinder: (String) -> Void = { _ in }
    var updateOptions: (String, LuskoCloudAccountOptions) -> Void = { _, _ in }
    var signInAgain: (String) -> Void = { _ in }
    var remove: (String) -> Void = { _ in }
    var addAccount: () -> Void = {}
    var openSettings: () -> Void = {}
}

// MARK: - Settings page

struct LuskoCloudMountPageView: View {
    let page: LuskoCloudPage
    var actions = LuskoCloudPageActions()
    @State private var expanded: Set<String>
    @State private var pendingRemoval: LuskoCloudAccountRow?

    init(page: LuskoCloudPage, actions: LuskoCloudPageActions = LuskoCloudPageActions(),
         initiallyExpanded: Set<String> = []) {
        self.page = page
        self.actions = actions
        _expanded = State(initialValue: initiallyExpanded)
    }

    var body: some View {
        LuskoUtilityColumn {
            if let banner = page.banner {
                LuskoColumnCard { bannerRow(banner) }
            }

            // With a banner and nothing to add, the summary card would only repeat it.
            if !page.headline.isEmpty || page.canAddAccount {
                LuskoColumnCard {
                    summary
                }
            }

            ForEach(page.rows) { row in
                LuskoColumnCard { accountCard(row) }
            }

            if page.showsFirstUseExplainer {
                LuskoColumnCard { firstUse }
            } else {
                Text(LuskoCloudMountStrings.networkNotice)
                    .font(.system(size: 11))
                    .foregroundStyle(LuskoTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
        .alert(LuskoCloudSurfaceStrings.removeConfirmTitle(pendingRemoval?.title ?? ""),
               isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
               presenting: pendingRemoval) { row in
            Button(LuskoCloudSurfaceStrings.removeConfirmButton, role: .destructive) { actions.remove(row.id) }
            Button(LuskoCloudSetupButton.cancel.title, role: .cancel) {}
        } message: { _ in
            Text(LuskoCloudSurfaceStrings.removeConfirmDetail)
        }
    }

    // MARK: Summary

    private var summary: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                if !page.headline.isEmpty {
                    Text(page.headline)
                        .font(.system(size: 15, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(LuskoCloudPageCopy.subline)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if page.canAddAccount {
                Button(LuskoCloudSurfaceStrings.addAccount, action: actions.addAccount)
                    .buttonStyle(.luskoProminent)
            }
        }
        .padding(.vertical, 2)
    }

    private func bannerRow(_ banner: LuskoCloudBanner) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: banner.tone == .critical ? "exclamationmark.octagon" : "info.circle")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(LuskoCloudPalette.color(banner.tone))
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                Text(banner.title).font(.system(size: 13, weight: .semibold))
                Text(banner.detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if let action = banner.action {
                Button(action.title) { actions.perform(nil, action) }
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: Account card

    @ViewBuilder
    private func accountCard(_ row: LuskoCloudAccountRow) -> some View {
        HStack(alignment: .center, spacing: 10) {
            LuskoCloudProviderTile(symbolName: row.symbolName)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(row.subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if row.isBusy { ProgressView().controlSize(.small) }
            LuskoCloudTagView(tag: row.tag)
            Toggle(isOn: Binding(get: { row.isOn }, set: { actions.setMounted(row.id, $0) })) {
                Text(row.isOn ? "Unmount \(row.title)" : "Mount \(row.title)")
            }
            .labelsHidden()
            .toggleStyle(.switch)
            .disabled(!row.switchEnabled)
        }

        if row.detail != nil || row.action != nil || row.canShowInFinder || row.usageText != nil {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    if let detail = row.detail {
                        Text(detail)
                            .font(.system(size: 12))
                            .foregroundStyle(row.detailTone == .neutral ? LuskoTheme.muted
                                                                         : LuskoCloudPalette.color(row.detailTone))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let usage = row.usageText {
                        HStack(spacing: 8) {
                            if let fraction = row.usageFraction {
                                ProgressView(value: fraction)
                                    .progressViewStyle(.linear)
                                    .tint(fraction >= 0.95 ? LuskoCloudPalette.color(.critical) : nil)
                                    .frame(width: 120)
                            }
                            Text(usage).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                }
                Spacer(minLength: 8)
                if row.canShowInFinder {
                    Button(LuskoCloudSurfaceStrings.showInFinder) { actions.showInFinder(row.id) }
                }
                if let action = row.action {
                    Button(action.title) { actions.perform(row.id, action) }
                }
            }
        }

        DisclosureGroup(LuskoCloudSurfaceStrings.options, isExpanded: Binding(
            get: { expanded.contains(row.id) },
            set: { open in if open { expanded.insert(row.id) } else { expanded.remove(row.id) } })) {
            LuskoCloudOptionsView(row: row, actions: actions, onRemove: { pendingRemoval = row })
        }
        .font(.system(size: 12))
    }

    // MARK: First use

    private var firstUse: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(LuskoCloudSurfaceStrings.firstUseTitle).font(.system(size: 13, weight: .semibold))
            ForEach(LuskoCloudSurfaceStrings.firstUseLines, id: \.self) { line in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle().fill(LuskoTheme.muted).frame(width: 4, height: 4)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }
                    Text(line)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

enum LuskoCloudPageCopy {
    static let subline = "Each account appears in Finder as a folder you can open, save to and share from any app."
}

/// The expanded options of one account. Changes save as they are made; the name is
/// saved when the field is submitted or loses focus.
struct LuskoCloudOptionsView: View {
    let row: LuskoCloudAccountRow
    let actions: LuskoCloudPageActions
    let onRemove: () -> Void
    @State private var nameDraft: String
    @FocusState private var nameFocused: Bool

    init(row: LuskoCloudAccountRow, actions: LuskoCloudPageActions, onRemove: @escaping () -> Void) {
        self.row = row
        self.actions = actions
        self.onRemove = onRemove
        _nameDraft = State(initialValue: row.options.mountName)
    }

    private func set(_ change: (inout LuskoCloudAccountOptions) -> Void) {
        var options = row.options
        change(&options)
        actions.updateOptions(row.id, options)
    }

    private func commitName() {
        let trimmed = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != row.options.mountName else {
            nameDraft = row.options.mountName
            return
        }
        set { $0.mountName = trimmed }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if row.isOn {
                Text(LuskoCloudSurfaceStrings.changesApplyNextMount)
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }

            Toggle(isOn: Binding(get: { row.options.readOnly }, set: { value in set { $0.readOnly = value } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(LuskoCloudSurfaceStrings.readOnly)
                    Text(LuskoCloudSurfaceStrings.readOnlyDetail).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Picker(LuskoCloudSurfaceStrings.cache, selection: Binding(
                    get: { row.options.cacheMode }, set: { value in set { $0.cacheMode = value } })) {
                    Text(LuskoCloudSurfaceStrings.cacheFiles).tag(LuskoCloudCacheMode.cacheFiles)
                    Text(LuskoCloudSurfaceStrings.streamOnly).tag(LuskoCloudCacheMode.stream)
                }
                Text(row.options.cacheMode == .cacheFiles ? LuskoCloudSurfaceStrings.cacheDetailFull
                                                          : LuskoCloudSurfaceStrings.cacheDetailStream)
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if row.options.cacheMode == .cacheFiles {
                Stepper(value: Binding(get: { row.options.cacheMaxGB },
                                       set: { value in set { $0.cacheMaxGB = value } }),
                        in: LuskoCloudAccount.cacheMaxGBRange) {
                    HStack {
                        Text(LuskoCloudSurfaceStrings.cacheLimit)
                        Spacer()
                        Text(LuskoCloudSurfaceStrings.cacheLimitValue(row.options.cacheMaxGB))
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }

            Toggle(LuskoCloudSurfaceStrings.mountAtLogin, isOn: Binding(
                get: { row.options.mountAtLaunch }, set: { value in set { $0.mountAtLaunch = value } }))

            VStack(alignment: .leading, spacing: 4) {
                TextField(LuskoCloudSurfaceStrings.nameInFinder, text: $nameDraft)
                    .focused($nameFocused)
                    .onSubmit(commitName)
                    .onChange(of: nameFocused) { _, focused in if !focused { commitName() } }
                    .disabled(!row.canRename)
                if !row.canRename {
                    Text(LuskoCloudSurfaceStrings.renameWhileMounted)
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }

            HStack {
                Button(LuskoCloudMountStrings.signInAgain) { actions.signInAgain(row.id) }
                Spacer()
                if let reason = row.removeBlockedReason {
                    Text(reason).font(.system(size: 11)).foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button(LuskoCloudSurfaceStrings.removeAccount, role: .destructive, action: onRemove)
                    .disabled(!row.canRemove)
            }
        }
        .font(.system(size: 13))
        .padding(.top, 6)
    }
}

// MARK: - Panel section

/// The menu bar panel body (no header: `LuskoRegistry.panelView` wraps it in
/// upstream's `PanelSection`). Compact rows, glanceable, no logs.
struct LuskoCloudMountPanelView: View {
    let page: LuskoCloudPage
    var actions = LuskoCloudPageActions()

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let banner = page.banner {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: banner.tone == .critical ? "exclamationmark.octagon" : "info.circle")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LuskoCloudPalette.color(banner.tone))
                        .frame(width: 18)
                    Text(banner.title)
                        .font(.system(size: 11.5, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if let action = banner.action, action == .restart {
                        Button(action.title) { actions.perform(nil, action) }
                            .controlSize(.small).font(.system(size: 11))
                    }
                }
            }

            if page.rows.isEmpty {
                HStack {
                    Text(LuskoCloudSurfaceStrings.panelNoAccounts)
                        .font(.system(size: 11.5)).foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Button(LuskoCloudSurfaceStrings.openSettings, action: actions.openSettings)
                        .controlSize(.small).font(.system(size: 11))
                }
            } else {
                if let note = page.panelNote {
                    HStack(spacing: 6) {
                        if let tag = page.panelTag { LuskoCloudTagView(tag: tag) }
                        Text(note)
                            .font(.system(size: 11, weight: page.panelTag == nil ? .medium : .regular))
                            .foregroundStyle(page.panelTag == nil ? LuskoCloudPalette.color(.critical) : LuskoTheme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                }
                ForEach(page.rows) { row in panelRow(row) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func panelRow(_ row: LuskoCloudAccountRow) -> some View {
        // Only a problem replaces the location line; progress is already in the tag.
        let showsIssue = row.detail != nil && (row.detailTone == .caution || row.detailTone == .critical)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 8) {
                LuskoCloudProviderTile(symbolName: row.symbolName, size: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    if showsIssue {
                        Text(row.detail ?? "")
                            .font(.system(size: 10.5))
                            .foregroundStyle(LuskoCloudPalette.color(row.detailTone))
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(row.location)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                Spacer(minLength: 4)
                if row.isBusy { ProgressView().controlSize(.mini) }
                LuskoCloudTagView(tag: row.tag)
                Button { actions.showInFinder(row.id) } label: {
                    Image(systemName: "folder").font(.system(size: 12))
                }
                .buttonStyle(.borderless)
                .disabled(!row.canShowInFinder)
                .opacity(row.canShowInFinder ? 1 : 0.35)
                .help(LuskoCloudSurfaceStrings.openInFinder)
                .accessibilityLabel(LuskoCloudSurfaceStrings.openInFinder + " " + row.title)
                Toggle(isOn: Binding(get: { row.isOn }, set: { actions.setMounted(row.id, $0) })) {
                    Text(row.title)
                }
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .disabled(!row.switchEnabled)
            }
            if let action = row.action, action != .showConfigInFinder {
                Button(action.title) { actions.perform(row.id, action) }
                    .controlSize(.small)
                    .font(.system(size: 11))
                    .padding(.leading, 30)
            }
        }
    }
}
