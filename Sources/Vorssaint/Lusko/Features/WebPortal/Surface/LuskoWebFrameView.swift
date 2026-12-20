// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The web app window's frame (Lusko app windows, docs/design/apps, "Web apps"). APP-ONLY: it needs Lusko's palette, which the test
// build does not link, so `LuskoWebWindowController.frameProvider` finds this conformance at run time and the tests get the plain panel.
//
// What you see first is the web app itself, in its own colours. Lusko's part is a thin frame in Lusko's: a title bar with back, forward
// and reload, the app's name, Work and Home when the app has more than one address, the address, open in a browser and show in the menu
// bar; and a rail of web app tiles with their unread counts, which takes the place of browser tabs. A tile shows its web app in this
// window, or brings forward the window that already shows it (`LuskoWebWindowSwitch`).

import AppKit
import SwiftUI

extension LuskoWebPortalFeature: LuskoWebFrameProviding {
    /// A 52 pt title bar (the empty unified toolbar is only there for its height; the traffic lights centre in it) on the window's ground.
    @MainActor
    static func applyFrameChrome(to window: NSWindow) {
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
        let toolbar = NSToolbar(identifier: "mixer.web.frame")
        toolbar.allowsUserCustomization = false
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        window.backgroundColor = LuskoTheme.windowNS
    }

    @MainActor
    static func frameView(for controller: LuskoWebWindowController) -> NSView {
        NSHostingView(rootView: LuskoWebFrameView(state: controller.state) { [weak controller] next in
            controller?.show(next)
        })
    }
}

enum LuskoWebFrameMetrics {
    static let barHeight: CGFloat = 52
    /// Room for the traffic lights.
    static let lightsInset: CGFloat = 84
    static let railWidth: CGFloat = 64
    static let tile: CGFloat = 40
    static let tileRadius: CGFloat = 12
    static let pageRadius: CGFloat = 12
}

struct LuskoWebFrameView: View {
    let state: LuskoWebWindowState
    let show: (LuskoWebSession) -> Void

    @State private var sessions = LuskoWebPortalService.shared.orderedSessions

    var body: some View {
        let session = state.session
        VStack(spacing: 0) {
            LuskoWebFrameBar(session: session)
                .frame(height: LuskoWebFrameMetrics.barHeight)
            HStack(spacing: 0) {
                LuskoWebFrameRail(sessions: sessions, showing: session.record.id, show: show)
                    .frame(width: LuskoWebFrameMetrics.railWidth)
                // The page keeps its own look; the frame only rounds and outlines it. `id` gives each web app its own content, so
                // switching tells the old one it went off screen and the new one it came on.
                LuskoWebPanelContent(session: session)
                    .id(session.record.id)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(LuskoTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: LuskoWebFrameMetrics.pageRadius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: LuskoWebFrameMetrics.pageRadius, style: .continuous)
                        .strokeBorder(LuskoTheme.line, lineWidth: 1))
                    .padding(.trailing, 10)
                    .padding(.bottom, 10)
            }
            // Clear of the title bar's safe area: a scroll view (the rail, a state page) that touches it runs up into the title bar and
            // takes the clicks meant for its buttons.
            .padding(.top, 1)
        }
        .background(LuskoWebShortcuts(session: session))
        .background(LuskoTheme.window)
        .ignoresSafeArea()
        .luskoChrome()
        .onReceive(NotificationCenter.default.publisher(for: LuskoWebPortalService.sessionsDidChange)) { _ in
            sessions = LuskoWebPortalService.shared.orderedSessions
        }
    }
}

// MARK: - Title bar

private struct LuskoWebFrameBar: View {
    let session: LuskoWebSession

    private var controller: LuskoWebViewController? { session.controller as? LuskoWebViewController }
    private var url: URL? { controller?.currentURL ?? session.environment?.url }

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 2) {
                LuskoWebFrameButton(symbol: "chevron.left", help: LuskoWebStrings.frameBack,
                                    enabled: controller?.canGoBack == true) { controller?.goBack() }
                LuskoWebFrameButton(symbol: "chevron.right", help: LuskoWebStrings.frameForward,
                                    enabled: controller?.canGoForward == true) { controller?.goForward() }
                LuskoWebFrameButton(symbol: "arrow.clockwise", help: LuskoWebStrings.frameReload,
                                    enabled: controller != nil) { controller?.reload() }
            }
            Text(session.record.displayName)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(LuskoTheme.ink)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.leading, 6)
                .layoutPriority(1)
                .allowsHitTesting(false)
                .accessibilityAddTraits(.isHeader)
            if session.record.environments.count > 1 {
                LuskoSegmented(options: session.record.environments.map(\.id),
                               selection: Binding(get: { session.selectedEnvironmentID },
                                                  set: { _ = session.selectEnvironment($0) }),
                               title: { id in session.record.environment(id: id)?.name ?? id })
                    .fixedSize()
                    .disabled(session.switchingTo != nil)
                    .help(LuskoWebStrings.frameEnvironmentHelp)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(LuskoWebStrings.menuEnvironment)
                    .accessibilityIdentifier("web.frame.environment")
            }
            Spacer(minLength: 12)
            address
            HStack(spacing: 2) {
                openInBrowser
                pin
                more
            }
        }
        .padding(.leading, LuskoWebFrameMetrics.lightsInset)
        .padding(.trailing, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LuskoWebFrameDragArea())
    }

    // MARK: address

    @ViewBuilder
    private var address: some View {
        if let text = LuskoWebAddress.short(url) {
            let unverified = controller?.isTLSVerificationDisabled == true
            let encrypted = url?.scheme?.lowercased() == "https"
            HStack(spacing: 5) {
                Image(systemName: unverified ? "lock.slash" : (encrypted ? "lock.fill" : "lock.open"))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(unverified || !encrypted ? LuskoTheme.warn : LuskoTheme.muted)
                Text(text)
                    .font(.system(size: 12))
                    .foregroundStyle(LuskoTheme.muted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(minWidth: 0)
            .layoutPriority(-1)
            .allowsHitTesting(false)
            .help(unverified ? LuskoWebStrings.frameNotVerified
                  : (encrypted ? LuskoWebStrings.frameEncrypted : LuskoWebStrings.frameNotEncrypted))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("web.frame.address")
        }
    }

    // MARK: actions

    private var openInBrowser: some View {
        Menu {
            Button(LuskoWebStrings.menuOpenInDefaultBrowser) {
                if let url { NSWorkspace.shared.open(url) }
            }
            .disabled(url == nil)
            let installed = LuskoBrowserChoice.allCases.filter(\.isInstalled)
            if !installed.isEmpty {
                Divider()
                Section(LuskoWebStrings.browserWindowSection) {
                    ForEach(installed) { browser in
                        Button(browser.applicationName) {
                            LuskoWebBrowserHandoff.open(session: session, in: browser)
                        }
                    }
                }
            }
        } label: {
            LuskoWebFrameGlyph(symbol: "arrow.up.right.square")
        }
        .menuStyle(.button)
        .buttonStyle(LuskoWebFrameButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .help(LuskoWebStrings.frameOpenIn)
        .accessibilityLabel(LuskoWebStrings.frameOpenIn)
        .accessibilityIdentifier("web.frame.open")
    }

    private var pin: some View {
        let pinned = session.record.showInMenuBar
        return Button {
            var record = session.record
            record.showInMenuBar.toggle()
            LuskoWebPortalService.shared.save(record)
        } label: {
            LuskoWebFrameGlyph(symbol: "menubar.rectangle", on: pinned)
        }
        .buttonStyle(LuskoWebFrameButtonStyle())
        .help(pinned ? LuskoWebStrings.frameUnpin : LuskoWebStrings.framePin)
        .accessibilityLabel(LuskoWebStrings.framePin)
        .accessibilityValue(pinned ? "on" : "off")
        .accessibilityIdentifier("web.frame.pin")
    }

    private var more: some View {
        Menu {
            Button("Zoom In") { controller?.setZoom(session.zoomIn()) }
            Button("Zoom Out") { controller?.setZoom(session.zoomOut()) }
            Button("Actual Size") { controller?.setZoom(1.0) }
            Divider()
            Button(LuskoWebStrings.reloadIgnoringCacheButton) { controller?.reload(fromOrigin: true) }
                .keyboardShortcut("r", modifiers: [.command, .option])
            Divider()
            if let url {
                Button(LuskoWebStrings.copyAddressButton) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                }
            }
        } label: {
            LuskoWebFrameGlyph(symbol: "ellipsis")
        }
        .menuStyle(.button)
        .buttonStyle(LuskoWebFrameButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .help(LuskoWebStrings.frameMore)
        .accessibilityLabel(LuskoWebStrings.frameMore)
        .accessibilityIdentifier("web.frame.more")
    }
}

private struct LuskoWebFrameGlyph: View {
    let symbol: String
    var on = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(on ? LuskoTheme.accentInk : LuskoTheme.ink2)
            .frame(width: 28, height: 26)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(on ? LuskoTheme.accentSoft : Color.clear))
            .contentShape(Rectangle())
    }
}

private struct LuskoWebFrameButton: View {
    let symbol: String
    let help: String
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) { LuskoWebFrameGlyph(symbol: symbol) }
            .buttonStyle(LuskoWebFrameButtonStyle())
            .disabled(!enabled)
            .help(help)
            .accessibilityLabel(help)
    }
}

/// No bezel at rest; a well on hover and press, as in the other app windows' title bars.
private struct LuskoWebFrameButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration)
    }

    private struct Styled: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(configuration.isPressed ? LuskoTheme.line : (hovering && isEnabled ? LuskoTheme.well : Color.clear)))
                .opacity(isEnabled ? 1 : 0.4)
                .onHover { hovering = $0 }
        }
    }
}

/// The empty parts of the title bar drag the window and double-click to zoom it, as a title bar does (`LuskoWebTitleBarView`).
private struct LuskoWebFrameDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> LuskoWebTitleBarView {
        let view = LuskoWebTitleBarView()
        view.fill = LuskoTheme.windowNS
        view.isWindowTitleBar = true
        return view
    }

    func updateNSView(_ view: LuskoWebTitleBarView, context: Context) {}
}

// MARK: - Rail

private struct LuskoWebFrameRail: View {
    let sessions: [LuskoWebSession]
    let showing: String
    let show: (LuskoWebSession) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 10) {
                    ForEach(sessions, id: \.record.id) { session in
                        LuskoWebFrameTile(session: session, selected: session.record.id == showing) { show(session) }
                    }
                    addTile
                }
                .padding(.top, 4)
                .padding(.bottom, 10)
                .frame(maxWidth: .infinity)
            }
            Button {
                LuskoNavRoute.openPage(forItemID: LuskoWebPortalFeature.descriptor.id)
            } label: {
                LuskoWebFrameGlyph(symbol: "gearshape")
            }
            .buttonStyle(LuskoWebFrameButtonStyle())
            .help(LuskoWebStrings.frameSettings)
            .accessibilityLabel(LuskoWebStrings.frameSettings)
            .accessibilityIdentifier("web.frame.settings")
            .padding(.bottom, 12)
        }
    }

    private var addTile: some View {
        Button {
            LuskoAppLaunch.open(LuskoWebPortalFeature.descriptor.id)
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(LuskoTheme.muted)
                .frame(width: LuskoWebFrameMetrics.tile, height: LuskoWebFrameMetrics.tile)
                .overlay(RoundedRectangle(cornerRadius: LuskoWebFrameMetrics.tileRadius, style: .continuous)
                    .strokeBorder(LuskoTheme.line, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                .contentShape(RoundedRectangle(cornerRadius: LuskoWebFrameMetrics.tileRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(LuskoWebStrings.frameAdd)
        .accessibilityLabel(LuskoWebStrings.frameAdd)
        .accessibilityIdentifier("web.frame.add")
    }
}

/// A web app: its own icon once its page has offered one, its initials until then, and the unread count its page puts in its title.
private struct LuskoWebFrameTile: View {
    let session: LuskoWebSession
    let selected: Bool
    let action: () -> Void

    @State private var hovering = false

    private var controller: LuskoWebViewController? { session.controller as? LuskoWebViewController }
    private var unread: Int? { LuskoWebUnread.count(fromTitle: controller?.pageTitle) }
    private var icon: NSImage? { (controller?.iconData ?? session.chromeCache.icon).flatMap(NSImage.init(data:)) }

    var body: some View {
        let label = LuskoWebStrings.frameTile(session.record.displayName, unread: unread)
        Button(action: action) {
            face
                .overlay(alignment: .topTrailing) { badge }
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .overlay(alignment: .leading) {
            if selected {
                UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 0, bottomTrailingRadius: 3, topTrailingRadius: 3,
                                       style: .continuous)
                    .fill(LuskoTheme.accent)
                    .frame(width: 4, height: 20)
                    .offset(x: -12)
                    .accessibilityHidden(true)
            }
        }
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("web.frame.tile.\(session.record.id)")
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: LuskoWebFrameMetrics.tileRadius, style: .continuous)
    }

    @ViewBuilder
    private var face: some View {
        if let icon {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 26, height: 26)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .frame(width: LuskoWebFrameMetrics.tile, height: LuskoWebFrameMetrics.tile)
                .background(shape.fill(hovering && !selected ? LuskoTheme.well : LuskoTheme.surface))
                .overlay(shape.strokeBorder(selected ? LuskoTheme.accent : LuskoTheme.hairline, lineWidth: selected ? 1.5 : 1))
        } else {
            Text(LuskoWebTileLetters.letters(session.record.displayName))
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(selected ? LuskoTheme.onAccent : LuskoTheme.accentInk)
                .frame(width: LuskoWebFrameMetrics.tile, height: LuskoWebFrameMetrics.tile)
                .background(shape.fill(selected ? LuskoTheme.accent : (hovering ? LuskoTheme.well : LuskoTheme.accentSoft)))
        }
    }

    @ViewBuilder
    private var badge: some View {
        if let unread {
            Text(LuskoWebUnread.badge(unread))
                .font(.system(size: 10, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(LuskoTheme.onAccent)
                .padding(.horizontal, 4)
                .frame(minWidth: 17, minHeight: 17)
                .background(Capsule(style: .continuous).fill(LuskoTheme.bad))
                .background(Capsule(style: .continuous).fill(LuskoTheme.window).padding(-2))
                .fixedSize()
                .offset(x: 5, y: -5)
                .accessibilityHidden(true)
        }
    }
}
