// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-3 (docs/lusko/WPW-WRITER.md §8). The `LuskoSettingsSurface` conformance: the claim in the descriptor made good. The test glob
// does not descend into `Surface/` and this needs `Lusko/Bridge`, which the test binary does not link, so the claim is checked where it can
// be: `--config-validate` in the real app (the "page shipped dead" guard, docs/lusko/WPA-ADAPTER.md M8).
//
// Strike's page in Lusko's window holds ALL of its settings, one click from the sidebar: the master switch, then the eight sections in a
// strip (Overview, then Writing, then System). They used to sit behind "Open Strike..." and then the gear inside the Strike window, two
// levels down. The Strike window is now only the app itself, Today's record of fixes, opened with the header's Open; its gear and its
// links come back here, at the section they name (`LuskoWriterNavigation`). The panel section is `LuskoWriterPanelSection`.

import AppKit
import SwiftUI

extension LuskoWriterFeature: LuskoSettingsSurface {
    @MainActor
    static func settingsView(instanceID: String) -> AnyView {
        AnyView(LuskoWriterSettingsPage())
    }
}

extension LuskoWriterFeature {
    /// Brings up Strike's page in Lusko's window, at `page` when one is named. The target of every "Strike settings" in the window and
    /// the dropdown.
    @MainActor
    static func openSettings(page: LuskoWriterPage? = nil) {
        if let page { LuskoWriterNavigation.shared.page = page }
        if !LuskoNavRoute.openPage(forItemID: LuskoWriterFeature.descriptor.id) {
            (NSApp.delegate as? AppDelegate)?.openSettingsWindow()
        }
    }
}

/// The master switch, then the section strip, then the section. Lines up with the page header's column above it.
struct LuskoWriterSettingsPage: View {
    @ObservedObject private var service = LuskoWriterService.shared
    @AppStorage(LuskoWriterDefaults.enabledKey) private var enabled = true
    @State private var page: LuskoWriterPage = .overview

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Once a second, as in the dropdown: a grant of Accessibility or the end of a pause changes nothing else this page watches.
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                LuskoWriterSwitchBar(model: service.panelModel(),
                                     enabled: Binding(get: { enabled }, set: { enabled = $0; service.sync() }),
                                     togglePause: togglePause)
            }
            .padding(.horizontal, 24)
            LuskoWriterSectionStrip(selection: $page)
                .padding(.horizontal, 24)
            LuskoWriterPageContent(page: page)
                .modifier(LuskoWriterSectionFrame(docked: page.hasDockedBar))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(.top, 2)
        .frame(maxWidth: LuskoTheme.utilityColumnWidth + 48)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onReceive(LuskoWriterNavigation.shared.requests) { page = $0 }
        .onAppear { service.sync() }
    }

    private func togglePause() {
        if service.paused { service.resume() } else { service.pause(minutes: 60) }
    }
}

/// "Turn Strike on", where it stands in an outlined tag, and what to do about it: Pause or Resume, or the way to Accessibility.
/// On Lusko's narrowest page the tag gives way first, so the words and the button are never cut short; the button says the same.
private struct LuskoWriterSwitchBar: View {
    let model: LuskoWriterPanelModel
    @Binding var enabled: Bool
    let togglePause: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(showsTag: true)
            row(showsTag: false)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 46)
        .luskoCardBackground()
        .accessibilityElement(children: .contain)
    }

    private func row(showsTag: Bool) -> some View {
        HStack(spacing: 10) {
            Text(LuskoWriterStrings.masterToggle)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(LuskoTheme.ink)
                .lineLimit(1)
                .fixedSize()
            if showsTag { LuskoWriterStatusTag(model: model).fixedSize() }
            Spacer(minLength: 8)
            if model.tone == .needsAccess {
                Button(LuskoWriterStrings.openSystemSettings) { Permissions.shared.openAccessibilitySettings() }
                    .buttonStyle(LuskoPillButtonStyle(prominent: true, small: true))
                    .fixedSize()
                    .accessibilityIdentifier("strike.page.access")
            } else if model.showsPause {
                Button(model.pauseTitle, action: togglePause)
                    .buttonStyle(LuskoPillButtonStyle(small: true))
                    .fixedSize()
                    .accessibilityIdentifier("strike.page.pause")
            }
            // LuskoSwitchStyle draws its label beside the switch, so the words stay in the Text above and the switch takes none.
            Toggle(isOn: $enabled) { EmptyView() }
                .toggleStyle(LuskoSwitchStyle())
                .fixedSize()
                .help(LuskoWriterStrings.masterDetail)
                .accessibilityLabel(LuskoWriterStrings.masterToggle)
                .accessibilityIdentifier("strike.page.switch")
        }
    }
}

/// The eight sections as one strip: a symbol over a short word each, equal widths so all eight fit Lusko's narrowest page, a rule
/// between the groups, and the open one on the amber wash (System Monitor's tab strip, in the same colours).
struct LuskoWriterSectionStrip: View {
    @Binding var selection: LuskoWriterPage

    var body: some View {
        HStack(spacing: 2) {
            ForEach(LuskoWriterPage.Group.allCases, id: \.self) { group in
                if group != LuskoWriterPage.Group.allCases.first {
                    Rectangle()
                        .fill(LuskoTheme.line)
                        .frame(width: 1, height: 24)
                        .padding(.horizontal, 2)
                        .accessibilityHidden(true)
                }
                ForEach(group.pages) { item in
                    LuskoWriterSectionTab(page: item, selected: item == selection) { selection = item }
                }
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(LuskoTheme.sunk))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(LuskoTheme.hairline, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(LuskoWriterStrings.todaySettings)
        .accessibilityIdentifier("strike.page.sections")
    }
}

private struct LuskoWriterSectionTab: View {
    let page: LuskoWriterPage
    let selected: Bool
    let select: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: select) {
            VStack(spacing: 3) {
                Image(systemName: page.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .frame(height: 16)
                    .accessibilityHidden(true)
                Text(page.stripTitle)
                    .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(selected ? LuskoTheme.accentInk : LuskoTheme.ink2)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? LuskoTheme.accentSoft : (hovering ? LuskoTheme.well : Color.clear)))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .luskoFocusRing(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .help(page.title)
        .accessibilityLabel(page.title)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("strike.page.tab.\(page.rawValue)")
    }
}

private extension LuskoWriterPage {
    /// Apps and Prompt and Rules were drawn edge to edge in the window, a list or a column over a bar docked at the bottom
    /// (Search and Restore defaults; Try a sentence). On the page they sit in a card in the column instead of running past it.
    var hasDockedBar: Bool { self == .apps || self == .rules }
}

/// Where a section sits on the page. A plain section pads its own column by 20, and four more lines its groups up with the switch
/// and the strip above; a docked one is a card on the same 24-point column, clipped so its bars keep the card's corners.
private struct LuskoWriterSectionFrame: ViewModifier {
    let docked: Bool

    func body(content: Content) -> some View {
        if docked {
            content
                .background(LuskoTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: LuskoTheme.groupRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: LuskoTheme.groupRadius, style: .continuous)
                    .strokeBorder(LuskoTheme.hairline, lineWidth: 1))
                .padding(.horizontal, 24)
                .padding(.top, 4)
                .padding(.bottom, 16)
        } else {
            content.padding(.horizontal, 4)
        }
    }
}

/// The open section. One that follows the master switch goes quiet while Strike is off.
struct LuskoWriterPageContent: View {
    let page: LuskoWriterPage
    @AppStorage(LuskoWriterDefaults.enabledKey) private var enabled = true

    var body: some View {
        let quiet = page.followsMasterSwitch && !enabled
        content
            .id(page)
            .disabled(quiet)
            .opacity(quiet ? 0.45 : 1)
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .overview: LuskoWriterOverviewPage()
        case .behavior: LuskoWriterBehaviorPage()
        case .apps: LuskoWriterAppsPage()
        case .dictionary: LuskoWriterDictionaryPage()
        case .rewriting: LuskoWriterRewritingPage()
        case .appearance: LuskoWriterAppearancePage()
        case .model: LuskoWriterModelPage()
        case .rules: LuskoWriterRulesPage()
        }
    }
}
