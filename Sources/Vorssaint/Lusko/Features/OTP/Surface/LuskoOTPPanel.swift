// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One-time codes: the menu bar panel (WPO-OTP §7.1). APP-ONLY (Surface/). Every state comes from
// `LuskoOTPPanelModel`; this file only draws it.
//
// What the eye needs in the first second is the code, so the code is the biggest thing on the row (light weight,
// tabular figures, grouped 3+3) and the time it has left sits in the header as one ring when every account shares
// a period. The rest is quiet: a warm tile with the issuer's initial, the issuer in ink, the account in muted text.
// Locked, the panel shows the lock and one sentence, and nothing that would tell an onlooker what is behind it.

import SwiftUI

enum LuskoOTPPanelMetrics {
    /// The Own icon's panel is 380x520 and pads its section by 14 (`LuskoMenuBarAppItem.toggleTool`). Filling that
    /// exactly keeps the host's scroll view still and lets the list scroll under a fixed header and footer.
    static let width: CGFloat = 380 - 28
    static let height: CGFloat = 520 - 28
}

struct LuskoOTPPanel: View {
    @StateObject private var model: LuskoOTPPanelModel
    private let navigation: LuskoOTPNavigation
    /// False in the renderer, which sets the model's state itself.
    private let drivesLifecycle: Bool
    @FocusState private var focus: Focus?

    private enum Focus: Hashable { case list, filter }

    init(model: @autoclosure @escaping () -> LuskoOTPPanelModel, navigation: LuskoOTPNavigation,
         drivesLifecycle: Bool = true) {
        _model = StateObject(wrappedValue: model())
        self.navigation = navigation
        self.drivesLifecycle = drivesLifecycle
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            if showsFooter { footer }
        }
        .frame(width: LuskoOTPPanelMetrics.width, height: LuskoOTPPanelMetrics.height, alignment: .top)
        .luskoChrome()
        .onAppear {
            guard drivesLifecycle else { return }
            model.appear()
            focusList()
        }
        .onDisappear { if drivesLifecycle { model.disappear() } }
        .onChange(of: model.phase) { _, _ in focusList() }
    }

    private func focusList() {
        guard model.phase == .ready else { return }
        focus = model.showsFilter ? .filter : .list
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 7) {
            Image(systemName: LuskoOTPFeature.descriptor.symbolName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(LuskoTheme.muted)
                .accessibilityHidden(true)
            Text(LuskoOTPStrings.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(LuskoTheme.ink)
            Spacer(minLength: 8)
            if model.phase == .ready, let shared = model.sharedCountdown {
                LuskoOTPCountdown(secondsLeft: shared.secondsLeft, period: shared.period, size: 15, showsLabel: true)
            }
        }
        .frame(height: 22)
        .padding(.horizontal, 4)
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .locked(let reason):
            LuskoOTPLockedView(reason: reason, unlock: model.unlock)
        case .unavailable(let reason):
            LuskoOTPUnavailableView(reason: reason, openSettings: navigation.openSettings)
        case .keychainError(let status):
            VStack {
                LuskoOTPKeychainBanner(status: status, retry: model.retry)
                Spacer(minLength: 0)
            }
        case .ready:
            if model.accounts.isEmpty {
                LuskoOTPEmptyView(add: navigation.openSettingsToAdd)
            } else {
                list
            }
        }
    }

    private var list: some View {
        VStack(spacing: 8) {
            if model.showsFilter { filterField }
            let rows = model.visibleAccounts
            if rows.isEmpty {
                Text(LuskoOTPStrings.noMatch(model.filter.trimmingCharacters(in: .whitespaces)))
                    .font(.system(size: 12.5))
                    .foregroundStyle(LuskoTheme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6)
                    .padding(.top, 6)
                Spacer(minLength: 0)
            } else {
                ViewThatFits(in: .vertical) {
                    rowsStack(rows)
                    ScrollViewReader { proxy in
                        ScrollView { rowsStack(rows) }
                            .onChange(of: model.selection) { _, id in
                                guard let id else { return }
                                // Not animated: macOS 27 can drop an animated scrollTo (the switcher fix, 8f7351ba).
                                proxy.scrollTo(id)
                            }
                    }
                }
                .luskoCardBackground()
            }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($focus, equals: .list)
        .onKeyPress(.downArrow) { model.moveSelection(1); return .handled }
        .onKeyPress(.upArrow) { model.moveSelection(-1); return .handled }
        .onKeyPress(.return) { model.copySelection(); return .handled }
    }

    private func rowsStack(_ rows: [LuskoOTPAccount]) -> some View {
        let shared = model.sharedCountdown != nil
        return VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, account in
                if index > 0 {
                    Rectangle().fill(LuskoTheme.hairline).frame(height: 1).padding(.leading, 50).padding(.trailing, 10)
                }
                LuskoOTPCodeRow(account: account, state: model.state(for: account),
                            copied: model.copiedID == account.id, selected: model.selection == account.id,
                            showsOwnCountdown: !shared) { model.copy(account.id) }
                    .id(account.id)
            }
        }
        .padding(4)
    }

    private var filterField: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(LuskoTheme.muted)
                .accessibilityHidden(true)
            TextField(LuskoOTPStrings.filterPlaceholder, text: $model.filter)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(LuskoTheme.ink)
                .focused($focus, equals: .filter)
                .onSubmit { model.copySelection() }
                .onKeyPress(.downArrow) { model.moveSelection(1); return .handled }
                .onKeyPress(.upArrow) { model.moveSelection(-1); return .handled }
            if !model.filter.isEmpty {
                Button { model.filter = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(LuskoTheme.muted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(LuskoOTPStrings.clearFilter)
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 28)
        .background(shape.fill(LuskoTheme.well))
        .overlay(shape.strokeBorder(focus == .filter ? LuskoTheme.accent : LuskoTheme.hairline,
                                    lineWidth: focus == .filter ? 1.5 : 1))
    }

    // MARK: Footer

    private var showsFooter: Bool {
        model.phase == .ready && !model.accounts.isEmpty
    }

    private var footer: some View {
        HStack(spacing: 4) {
            Group {
                if model.copiedID != nil {
                    Text(LuskoOTPStrings.copiedFooter).foregroundStyle(LuskoTheme.ink2)
                } else {
                    Text(LuskoOTPStrings.clickToCopy).foregroundStyle(LuskoTheme.muted)
                }
            }
            .font(.system(size: 11.5))
            .lineLimit(1)
            .animation(.easeOut(duration: 0.15), value: model.copiedID)
            Spacer(minLength: 6)
            LuskoOTPIconButton(symbol: "plus", label: LuskoOTPStrings.addHelp, action: navigation.openSettingsToAdd)
            LuskoOTPIconButton(symbol: "gearshape", label: LuskoOTPStrings.settingsHelp, action: navigation.openSettings)
        }
        .padding(.leading, 6)
        .frame(height: 26)
    }
}

// MARK: - Row

/// One account. The whole row is the copy button; a row without a key is shown, explained and not clickable.
struct LuskoOTPCodeRow: View {
    let account: LuskoOTPAccount
    let state: LuskoOTPCodeState
    let copied: Bool
    let selected: Bool
    let showsOwnCountdown: Bool
    let copy: () -> Void
    @State private var hovering = false

    private var code: LuskoOTPCurrentCode? {
        if case .code(let code) = state { return code }
        return nil
    }

    var body: some View {
        if code != nil {
            Button(action: copy) { content }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilityLabel)
                .accessibilityHint(LuskoOTPStrings.copyHint)
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        } else {
            // Not a button and not dimmed: the row has nothing to copy, and its explanation has to stay readable.
            content
                .help(LuskoOTPStrings.keyMissingHelp)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilityLabel)
                .accessibilityHint(LuskoOTPStrings.keyMissingHelp)
        }
    }

    private var content: some View {
        HStack(spacing: 10) {
            LuskoOTPMonogram(account: account)
            VStack(alignment: .leading, spacing: 1) {
                Text(account.displayTitle)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(account.isUnnamed || code == nil ? LuskoTheme.ink2 : LuskoTheme.ink)
                    .lineLimit(1)
                if account.isUnnamed {
                    Text(LuskoOTPStrings.unnamedDetail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(LuskoTheme.warn)
                        .lineLimit(1)
                } else if let subtitle = account.displaySubtitle {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(LuskoTheme.muted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            trailing
        }
        .padding(.leading, 8)
        .padding(.trailing, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: LuskoTheme.rowRadius, style: .continuous).fill(fill))
        .contentShape(Rectangle())
    }

    private var fill: Color {
        if selected { return LuskoTheme.accentSoft }
        if hovering, code != nil { return LuskoTheme.well }
        return .clear
    }

    @ViewBuilder
    private var trailing: some View {
        if copied {
            HStack(spacing: 5) {
                Image(systemName: "checkmark.circle.fill")
                Text(LuskoOTPStrings.copied)
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(LuskoTheme.ok)
            .fixedSize()
            .frame(height: 30)
            .transition(.opacity)
        } else if let code {
            HStack(spacing: 8) {
                if showsOwnCountdown {
                    LuskoOTPCountdown(secondsLeft: code.secondsLeft, period: code.period, size: 13)
                }
                Text(code.display)
                    .font(.system(size: 22, weight: .light).monospacedDigit())
                    .tracking(0.4)
                    .foregroundStyle(hovering || selected ? LuskoTheme.accentInk : LuskoTheme.ink)
                    .lineLimit(1)
                    .fixedSize()
            }
            .transition(.opacity)
        } else {
            // A fixed width: the name column has layout priority and would otherwise squeeze this to nothing.
            Label(LuskoOTPStrings.keyMissing, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(LuskoTheme.warn)
                .labelStyle(.titleAndIcon)
                .lineLimit(2)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 128, alignment: .trailing)
        }
    }

    private var accessibilityLabel: String {
        var parts = [account.displayTitle]
        if let subtitle = account.displaySubtitle { parts.append(subtitle) }
        if copied {
            parts.append(LuskoOTPStrings.copied)
        } else if let code {
            // Spaced digits so VoiceOver reads "4 8 2" rather than "four hundred eighty-two".
            parts.append("code " + code.digits.map(String.init).joined(separator: " "))
            parts.append(LuskoOTPStrings.secondsLeftSpoken(code.secondsLeft))
        } else {
            parts.append(LuskoOTPStrings.keyMissing)
        }
        return parts.joined(separator: ", ")
    }
}

// MARK: - States

/// Locked: the lock, one sentence, and the Unlock button once the automatic prompt is over. Never a name or a count.
struct LuskoOTPLockedView: View {
    let reason: LuskoOTPPanelModel.LockedReason
    let unlock: () -> Void

    private var line: String {
        switch reason {
        case .prompting: return LuskoOTPStrings.unlockPrompting
        case .cancelled: return LuskoOTPStrings.unlockCancelled
        case .failed: return LuskoOTPStrings.cannotAuthenticate
        case .relocked: return LuskoOTPStrings.unlockRelocked
        }
    }

    var body: some View {
        LuskoOTPCentered {
            LuskoOTPLockGlyph(symbol: "lock.fill")
            Text(LuskoOTPStrings.unlockTitle)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(LuskoTheme.ink)
                .multilineTextAlignment(.center)
            Text(line)
                .font(.system(size: 12.5))
                .foregroundStyle(reason == .failed ? LuskoTheme.warn : LuskoTheme.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if reason != .prompting {
                Button(LuskoOTPStrings.unlockButton, action: unlock)
                    .buttonStyle(.luskoProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                    .padding(.top, 4)
                    .accessibilityIdentifier("otp.panel.unlock")
            }
        }
    }
}

/// This Mac cannot authenticate: the reason, and the way to Settings, where the lock can then be turned off.
struct LuskoOTPUnavailableView: View {
    let reason: String
    let openSettings: () -> Void

    var body: some View {
        LuskoOTPCentered {
            LuskoOTPLockGlyph(symbol: "lock.slash")
            Text(LuskoOTPStrings.unavailableTitle)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(LuskoTheme.ink)
                .multilineTextAlignment(.center)
            Text(reason + " " + LuskoOTPStrings.unavailableSettingsHint)
                .font(.system(size: 12.5))
                .foregroundStyle(LuskoTheme.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button(LuskoOTPStrings.openSettings, action: openSettings)
                .controlSize(.large)
                .padding(.top, 4)
        }
    }
}

/// No accounts: one plain line and the way to add one.
struct LuskoOTPEmptyView: View {
    let add: () -> Void

    var body: some View {
        LuskoOTPCentered {
            Text(LuskoOTPStrings.emptyLine)
                .font(.system(size: 13))
                .foregroundStyle(LuskoTheme.ink2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button(LuskoOTPStrings.addAccount, action: add)
                .buttonStyle(.luskoProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .padding(.top, 2)
                .accessibilityIdentifier("otp.panel.add")
        }
    }
}

/// The Keychain refused or failed. Nothing is deleted; the banner says so and offers another try.
struct LuskoOTPKeychainBanner: View {
    let status: Int32?
    let retry: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14))
                .foregroundStyle(LuskoTheme.warn)
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(LuskoOTPStrings.keychainDeniedTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(LuskoTheme.ink)
                Text(status.map(LuskoOTPStrings.keychainErrorBody) ?? LuskoOTPStrings.keychainDeniedBody)
                    .font(.system(size: 12))
                    .foregroundStyle(LuskoTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Button(LuskoOTPStrings.retry, action: retry)
                    .controlSize(.small)
                    .padding(.top, 5)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .luskoCardBackground()
    }
}

/// The lock in a soft amber circle.
struct LuskoOTPLockGlyph: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 22, weight: .medium))
            .foregroundStyle(LuskoTheme.accentInk)
            .frame(width: 56, height: 56)
            .background(Circle().fill(LuskoTheme.accentSoft))
            .padding(.bottom, 4)
            .accessibilityHidden(true)
    }
}

/// A column centred a little above the middle of the panel.
struct LuskoOTPCentered<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 8) {
            Spacer(minLength: 0)
            VStack(spacing: 8) { content }
                .frame(maxWidth: 280)
            Spacer(minLength: 0)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
    }
}
