// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-C. The portal itself: title bar, the four named states, and the web view.
//
// Ported from `Sources/LuskoModules/WebPortal/WebModulePanel.swift`
// (ARCH §7.4, §7.7). The view knows nothing about its container, which is what
// makes it usable unchanged in a detached window today and in WP-D's menu panel
// section later — that discipline is the whole reason the panel section can be
// deferred without rewriting anything.
//
// **No state renders blank.** Each of the five things the portal can be showing
// is a named view with a title, a sentence and an action.

import SwiftUI
import AppKit
import WebKit

struct LuskoWebPanelView: View {
    let session: LuskoWebSession
    /// True in a detached window. Only the transient container drives the
    /// grace timer: a window closing must not tear down a panel, and vice
    /// versa.
    let isDetached: Bool

    /// The SYSTEM appearance, read before the title bar overrides it for its
    /// own contents. It picks which cached theme colour (light or dark) to use.
    @Environment(\.colorScheme) private var colorScheme

    private var controller: LuskoWebViewController? {
        session.controller as? LuskoWebViewController
    }

    private var pageIsShowing: Bool { controller?.state == .ready }

    private var style: LuskoWebChromeStyle {
        LuskoWebChromeStyle.resolve(
            themeColor: controller?.themeColor,
            cachedThemeColor: session.chromeCache.themeColor(dark: colorScheme == .dark),
            pageIsShowing: pageIsShowing)
    }

    private var icon: NSImage? {
        (controller?.iconData ?? session.chromeCache.icon).flatMap(NSImage.init(data:))
    }

    var body: some View {
        GeometryReader { geometry in
            // In a window the bar sits IN the title bar (the window is
            // full-size-content with a transparent title bar), so its height
            // is the title bar's own, read from the safe area rather than
            // hardcoded: the traffic lights are centred in that height.
            let titleBarHeight = geometry.safeAreaInsets.top
            let inTitleBar = isDetached && titleBarHeight > 0
            VStack(spacing: 0) {
                LuskoWebTitleBar(session: session,
                                 style: style,
                                 icon: icon,
                                 leadingInset: inTitleBar ? 78 : 12,
                                 isWindowTitleBar: inTitleBar)
                    .frame(height: inTitleBar ? titleBarHeight : 38)
                if style.showsSeparator { Divider() }

                LuskoWebPanelContent(session: session)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .ignoresSafeArea(.container, edges: .top)
        }
    }
}

/// Everything under the bar: the TLS warning when there is one, then the page or the state standing in for it, in the site's menu bar
/// panel (the only place a site opens). It tells the session when it is on screen and remembers the page's theme colour and icon for
/// the next cold start.
struct LuskoWebPanelContent: View {
    let session: LuskoWebSession

    /// The system appearance: it picks which cached theme colour (light or dark) to remember.
    @Environment(\.colorScheme) private var colorScheme

    private var controller: LuskoWebViewController? {
        session.controller as? LuskoWebViewController
    }

    private var pageIsShowing: Bool { controller?.state == .ready }

    var body: some View {
        VStack(spacing: 0) {
            if let controller, controller.isTLSVerificationDisabled {
                LuskoWebTLSStrip(host: session.environment?.url.host() ?? LuskoToolWords.text("this site"))
                Divider()
            }

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { session.windowDidAppear() }
        .onDisappear { session.windowDidDisappear() }
        .onChange(of: controller?.themeColor) { _, _ in rememberThemeColor() }
        .onChange(of: pageIsShowing) { _, _ in rememberThemeColor() }
        .onChange(of: controller?.iconData) { _, data in
            if let data { session.chromeCache.storeIcon(data) }
        }
    }

    /// Only once the page is showing: before that the theme colour is the
    /// web view's initial nil, which would wipe a good cached value.
    private func rememberThemeColor() {
        guard pageIsShowing, let controller else { return }
        session.chromeCache.storeThemeColor(controller.themeColor, dark: colorScheme == .dark)
    }

    @ViewBuilder
    private var content: some View {
        if session.record.environments.isEmpty {
            LuskoWebStateView(symbol: "questionmark.folder",
                              title: LuskoWebStrings.noEnvironmentsTitle,
                              detail: LuskoWebStrings.noEnvironmentsDetail) { EmptyView() }
        } else if let switching = session.switchingTo {
            // ARCH §9.3 — the swap is a REBUILD, and it says so rather than
            // flashing an empty view.
            LuskoWebStateView(symbol: "arrow.triangle.2.circlepath",
                              title: LuskoWebStrings.switchingTitle(switching),
                              detail: LuskoWebStrings.switchingDetail) {
                ProgressView().controlSize(.small)
            }
        } else if let controller {
            ZStack {
                // The web view stays mounted underneath every state, so a
                // transient failure does not throw away a loaded page.
                LuskoWebViewRepresentable(controller: controller)
                    .opacity(controller.state == .ready ? 1 : 0)

                switch controller.state {
                case .ready:
                    EmptyView()
                case .idle, .loading:
                    LuskoWebLoadingView(session: session)
                case .failed(let failure):
                    LuskoWebFailureView(failure: failure, controller: controller)
                case .blocked(let url):
                    LuskoWebBlockedView(url: url, session: session, controller: controller)
                }
            }
        } else {
            LuskoWebLoadingView(session: session)
        }
    }
}

// MARK: - Title bar

/// The installed-app title bar: the app's icon and name on the left, a small
/// quiet cluster of controls on the right, all on the site's own colour.
///
/// Back and forward appear only when there is somewhere to go, and the cluster
/// sits at reduced opacity until the pointer is over the bar, so a page at rest
/// shows only its name. Every shortcut works whether or not its button is
/// showing (`LuskoWebShortcuts`).
private struct LuskoWebTitleBar: View {
    let session: LuskoWebSession
    let style: LuskoWebChromeStyle
    let icon: NSImage?
    let leadingInset: CGFloat
    /// True when the bar is a window's title bar: it drags the window, double
    /// clicks zoom it, and the window's own background follows the bar.
    let isWindowTitleBar: Bool

    @State private var isHovering = false

    private var controller: LuskoWebViewController? {
        session.controller as? LuskoWebViewController
    }

    private var foreground: Color {
        switch style.wantsDarkForeground {
        case .some(true):  return Color.black.opacity(0.86)
        case .some(false): return Color.white.opacity(0.94)
        case .none:        return Color.primary
        }
    }

    /// The bar's contents take the scheme that reads on the bar (menus and
    /// pressed states included), whatever the system appearance is.
    private var scheme: ColorScheme? {
        style.wantsDarkForeground.map { $0 ? .light : .dark }
    }

    private var background: NSColor {
        style.background?.nsColor ?? .windowBackgroundColor
    }

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                LuskoWebAppIcon(icon: icon, symbolName: session.record.symbolName, tint: foreground)
                Text(session.record.displayName)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            // Clicks on the name fall through to the drag area underneath.
            .allowsHitTesting(false)
            .accessibilityElement(children: .combine)

            if session.record.environments.count > 1 {
                LuskoWebEnvironmentMenu(session: session)
            }

            Spacer(minLength: 12)

            controls
                .animation(.easeOut(duration: 0.15), value: isHovering)
        }
        .padding(.leading, leadingInset)
        .padding(.trailing, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(foreground)
        .tint(foreground)
        .background {
            LuskoWebTitleBarBacking(color: background, isWindowTitleBar: isWindowTitleBar,
                                    dragsPanel: isPinned && !isWindowTitleBar)
        }
        .background(LuskoWebShortcuts(session: session))
        // nil scheme (system colours): leave the system's appearance alone.
        .environment(\.colorScheme, scheme ?? systemScheme)
        .onHover { isHovering = $0 }
    }

    /// Read from the parent, so it is the system's scheme, not the override.
    @Environment(\.colorScheme) private var systemScheme

    /// The cluster rests at reduced opacity until the pointer is over the bar.
    private var restingOpacity: Double { isHovering ? 1 : 0.62 }

    private var isPinned: Bool { session.record.keepOnTop }

    private var controls: some View {
        HStack(spacing: 2) {
            HStack(spacing: 2) {
                if controller?.canGoBack == true {
                    LuskoWebBarButton(symbol: "chevron.left", help: LuskoToolWords.text("Back")) { controller?.goBack() }
                }
                if controller?.canGoForward == true {
                    LuskoWebBarButton(symbol: "chevron.right", help: LuskoToolWords.text("Forward")) { controller?.goForward() }
                }
                LuskoWebBarButton(symbol: "arrow.clockwise", help: LuskoToolWords.text("Reload")) { controller?.reload() }
            }
            .opacity(restingOpacity)
            // Pinned, the pin stays fully visible at rest: it is why the panel didn't close when you clicked away.
            pinButton
                .opacity(isPinned ? 1 : restingOpacity)
            moreMenu
                .opacity(restingOpacity)
        }
    }

    /// Keep on top, for this site (solar.io, 2026-12-21). Saved to the site's record, so it is the same switch as the one on
    /// the site's row in Settings and it lasts.
    private var pinButton: some View {
        Button {
            var next = session.record
            next.keepOnTop.toggle()
            LuskoWebPortalService.shared.save(next)
        } label: {
            LuskoWebBarGlyph(symbol: isPinned ? "pin.fill" : "pin")
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(.foreground.opacity(isPinned ? 0.14 : 0)))
        }
        .buttonStyle(LuskoWebBarButtonStyle())
        .help(isPinned ? LuskoWebStrings.stopKeepingOnTop : LuskoWebStrings.keepOnTop)
        .accessibilityLabel(LuskoWebStrings.keepOnTop)
        .accessibilityValue(isPinned ? LuskoToolWords.text("on") : LuskoToolWords.text("off"))
        .accessibilityAddTraits(.isToggle)
        .accessibilityIdentifier("web.panel.pin")
    }

    private var sizeSelection: Binding<LuskoWebPanelSize> {
        Binding(get: { session.record.panelSize },
                set: { size in
                    var next = session.record
                    next.panelSize = size
                    LuskoWebPortalService.shared.save(next)
                })
    }

    private var moreMenu: some View {
        Menu {
            // The panel's size, for this site: the same choice as Size on its row in Settings.
            Section(LuskoWebStrings.sizeLabel) {
                Picker(LuskoWebStrings.sizeLabel, selection: sizeSelection) {
                    ForEach(LuskoWebPanelSize.allCases, id: \.self) { size in
                        Text(LuskoWebStrings.sizeMenuItem(size)).tag(size)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }

            Divider()
            Button(LuskoToolWords.text("Zoom In")) { controller?.setZoom(session.zoomIn()) }
            Button(LuskoToolWords.text("Zoom Out")) { controller?.setZoom(session.zoomOut()) }
            Button(LuskoToolWords.text("Actual Size")) { controller?.setZoom(1.0) }

            Divider()
            Button(LuskoWebStrings.reloadIgnoringCacheButton) {
                controller?.reload(fromOrigin: true)
            }
            .keyboardShortcut("r", modifiers: [.command, .option])

            Divider()
            Section(LuskoWebStrings.browserWindowSection) {
                ForEach(LuskoBrowserChoice.allCases.filter(\.isInstalled)) { browser in
                    Button(browser.applicationName) {
                        LuskoWebBrowserHandoff.open(session: session, in: browser)
                    }
                }
            }

            Divider()
            if let url = controller?.currentURL ?? session.environment?.url {
                Button(LuskoWebStrings.copyAddressButton) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                }
            }

            Divider()
            // The way back to the one settings page, with this site's row open. Settings taking key closes the panel.
            Button(LuskoWebStrings.editInSettings(session.record.displayName)) {
                LuskoWebPortalService.shared.requestEdit(session.record.id)
            }
        } label: {
            LuskoWebBarGlyph(symbol: "ellipsis")
        }
        .menuStyle(.button)
        .buttonStyle(LuskoWebBarButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .help(LuskoToolWords.text("More"))
    }
}

/// The environment, shown after the name only when there is a choice to make
/// (each environment has its own separate login).
private struct LuskoWebEnvironmentMenu: View {
    let session: LuskoWebSession

    var body: some View {
        Menu {
            Picker(LuskoToolWords.text("Environment"), selection: Binding(get: { session.selectedEnvironmentID },
                                                     set: { session.selectEnvironment($0) })) {
                ForEach(session.record.environments) { environment in
                    Text(LuskoToolWords.shownName(environment.name)).tag(environment.id)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 3) {
                Text(LuskoToolWords.shownName(session.environment?.name ?? ""))
                    .font(.system(size: 12))
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
            }
            .opacity(0.72)
            .padding(.horizontal, 6)
            .frame(height: 22)
        }
        .menuStyle(.button)
        .buttonStyle(LuskoWebBarButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .help(LuskoToolWords.text("Environment — each has its own separate login"))
    }
}

/// The page's own icon, or the record's symbol in a soft tile when the page
/// has not offered one yet.
private struct LuskoWebAppIcon: View {
    let icon: NSImage?
    let symbolName: String
    let tint: Color

    var body: some View {
        if let icon {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 16, height: 16)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        } else {
            Image(systemName: symbolName)
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 18, height: 18)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(tint.opacity(0.14)))
        }
    }
}

private struct LuskoWebBarGlyph: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .medium))
            .frame(width: 28, height: 24)
            .contentShape(Rectangle())
    }
}

private struct LuskoWebBarButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { LuskoWebBarGlyph(symbol: symbol) }
            .buttonStyle(LuskoWebBarButtonStyle())
            .help(help)
            .accessibilityLabel(help)
    }
}

/// No bezel at rest; a soft fill in the bar's own foreground colour on hover
/// and press, so it reads on any theme colour.
private struct LuskoWebBarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        StyledBody(configuration: configuration)
    }

    private struct StyledBody: View {
        let configuration: ButtonStyleConfiguration
        @State private var isHovering = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(.foreground.opacity(configuration.isPressed ? 0.18 : (isHovering ? 0.10 : 0))))
                .opacity(isEnabled ? 1 : 0.4)
                .onHover { isHovering = $0 }
        }
    }
}

/// Every portal shortcut, independent of which buttons are on screen: back and
/// forward are hidden when there is nowhere to go and zoom lives in the More
/// menu, but ⌘[ ⌘] ⌘R ⌘+ ⌘- ⌘0 always work.
struct LuskoWebShortcuts: View {
    let session: LuskoWebSession

    private var controller: LuskoWebViewController? {
        session.controller as? LuskoWebViewController
    }

    var body: some View {
        ZStack {
            Button(LuskoToolWords.text("Back")) { controller?.goBack() }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(controller?.canGoBack != true)
            Button(LuskoToolWords.text("Forward")) { controller?.goForward() }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(controller?.canGoForward != true)
            Button(LuskoToolWords.text("Reload")) { controller?.reload() }
                .keyboardShortcut("r", modifiers: .command)
            Button(LuskoToolWords.text("Zoom Out")) { controller?.setZoom(session.zoomOut()) }
                .keyboardShortcut("-", modifiers: .command)
            Button(LuskoToolWords.text("Actual Size")) { controller?.setZoom(1.0) }
                .keyboardShortcut("0", modifiers: .command)
            Button(LuskoToolWords.text("Zoom In")) { controller?.setZoom(session.zoomIn()) }
                .keyboardShortcut("+", modifiers: .command)
            Button(LuskoToolWords.text("Zoom In")) { controller?.setZoom(session.zoomIn()) }
                .keyboardShortcut("=", modifiers: .command)
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }
}

/// The bar's paint, and in a window its title bar behaviour: drag to move,
/// double-click to zoom or minimise per the user's Dock setting. It also keeps
/// the window's own background in the bar's colour, so a live resize never
/// flashes a different colour at the edges.
private struct LuskoWebTitleBarBacking: NSViewRepresentable {
    let color: NSColor
    let isWindowTitleBar: Bool
    /// A pinned panel is dragged by its bar.
    let dragsPanel: Bool

    func makeNSView(context: Context) -> LuskoWebTitleBarView {
        let view = LuskoWebTitleBarView()
        update(view)
        return view
    }

    func updateNSView(_ view: LuskoWebTitleBarView, context: Context) { update(view) }

    private func update(_ view: LuskoWebTitleBarView) {
        view.fill = color
        view.isWindowTitleBar = isWindowTitleBar
        view.dragsPanel = dragsPanel
    }
}

final class LuskoWebTitleBarView: NSView {
    var fill: NSColor = .windowBackgroundColor {
        didSet { needsDisplay = true; tintWindow() }
    }
    var isWindowTitleBar = false {
        didSet { tintWindow() }
    }

    /// A pinned site panel: dragging the bar moves it. An unpinned one stays under its icon.
    var dragsPanel = false

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { isWindowTitleBar }

    override func draw(_ dirtyRect: NSRect) {
        fill.setFill()
        dirtyRect.fill()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        tintWindow()
    }

    private func tintWindow() {
        guard isWindowTitleBar, let window else { return }
        if window.backgroundColor != fill { window.backgroundColor = fill }
    }

    override func mouseDown(with event: NSEvent) {
        if dragsPanel, let window {
            window.performDrag(with: event)
            return
        }
        guard isWindowTitleBar, let window else { return super.mouseDown(with: event) }
        if event.clickCount == 2 {
            switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
            case "Minimize": window.performMiniaturize(nil)
            case "None": break
            default: window.performZoom(nil)
            }
            return
        }
        window.performDrag(with: event)
    }
}

// MARK: - The five states. None of them is blank.

struct LuskoWebStateView<Accessory: View>: View {
    let symbol: String
    let title: String
    let detail: String
    @ViewBuilder var accessory: Accessory

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 34))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.headline)
                .multilineTextAlignment(.center)
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            accessory
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
    }
}

private struct LuskoWebLoadingView: View {
    let session: LuskoWebSession

    var body: some View {
        LuskoWebStateView(
            symbol: session.record.symbolName,
            title: session.record.displayName,
            detail: session.environment.map { "\($0.name) — \($0.url.absoluteString)" } ?? ""
        ) {
            ProgressView().controlSize(.small)
        }
    }
}

private struct LuskoWebFailureView: View {
    let failure: LuskoWebFailure
    let controller: LuskoWebViewController
    @State private var tailscaleState: String?

    var body: some View {
        LuskoWebStateView(symbol: failure.symbolName,
                          title: failure.title,
                          detail: failure.detail(tailscaleState: tailscaleState)) {
            HStack(spacing: 10) {
                Button(LuskoWebStrings.retryButton) { controller.reload(fromOrigin: true) }
                    .buttonStyle(.borderedProminent)
                if let copyable = failure.copyableDetail {
                    Button(LuskoWebStrings.copyDetailsButton) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(copyable, forType: .string)
                    }
                }
            }
        }
        .task {
            // ARCH §9.4 — only for the tailnet case, and only if the CLI is
            // there. If it is absent the message says only what it knows.
            guard case .tailnetUnreachable = failure else { return }
            tailscaleState = await Task.detached { LuskoTailscaleProbe.backendState() }.value
        }
    }
}

private struct LuskoWebBlockedView: View {
    let url: URL
    let session: LuskoWebSession
    let controller: LuskoWebViewController

    var body: some View {
        LuskoWebStateView(symbol: "arrow.up.forward.app",
                          title: LuskoWebStrings.blockedTitle(session.record.displayName),
                          detail: url.absoluteString) {
            HStack(spacing: 10) {
                Button(LuskoWebStrings.openInBrowserButton) {
                    controller.openExternally(url)
                }
                .buttonStyle(.borderedProminent)
                Button(LuskoWebStrings.stayHereButton) { controller.resume() }
            }
        }
    }
}

/// ARCH §7.6 — a security downgrade the user cannot see is a bug. This strip
/// has NO dismiss control, by design.
private struct LuskoWebTLSStrip: View {
    let host: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "lock.open.trianglebadge.exclamationmark")
            Text(LuskoWebStrings.tlsStripText(host))
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity)
        .background(Color.orange.opacity(0.25))
    }
}

// MARK: - The web view itself

struct LuskoWebViewRepresentable: NSViewRepresentable {
    let controller: LuskoWebViewController

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        attach(to: container)
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {
        attach(to: container)
    }

    private func attach(to container: NSView) {
        let webView = controller.ensureWebViewReturningView(restoringURL: nil)
        guard webView.superview !== container else { return }
        webView.removeFromSuperview()
        webView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            webView.topAnchor.constraint(equalTo: container.topAnchor),
            webView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
    }
}

// MARK: - The browser escape hatch (ARCH §8.2)

/// Offered, never default: it LEAVES Lusko's isolation model and runs a second
/// browser with its own profile directory. The menu says so in those words.
///
/// The pre-fork code used `open -na … --args`, which ARCH §8.2 itself records
/// as measured-broken while the browser is already running (it produces no page
/// at all). This runs the browser binary directly, which is what that note says
/// the design actually wants.
enum LuskoWebBrowserHandoff {
    static func profileDirectory(record: LuskoWebAppRecord,
                                 environment: LuskoWebEnvironment,
                                 container: URL = LuskoConfigPaths.containerURL) -> URL {
        container
            .appendingPathComponent("browser-profiles", isDirectory: true)
            .appendingPathComponent("\(record.id)-\(environment.id)", isDirectory: true)
    }

    static func arguments(record: LuskoWebAppRecord,
                          environment: LuskoWebEnvironment,
                          profile: URL) -> [String] {
        ["--app=\(environment.url.absoluteString)",
         "--user-data-dir=\(profile.path)"]
    }

    @MainActor
    static func open(session: LuskoWebSession, in browser: LuskoBrowserChoice) {
        guard let environment = session.environment else { return }
        let profile = profileDirectory(record: session.record, environment: environment)
        try? FileManager.default.createDirectory(at: profile,
                                                 withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])

        let binary = URL(fileURLWithPath: "/Applications/\(browser.applicationName).app")
            .appendingPathComponent("Contents/MacOS/\(browser.applicationName)")
        let process = Process()
        process.executableURL = binary
        process.arguments = arguments(record: session.record,
                                      environment: environment,
                                      profile: profile)
        try? process.run()
    }
}
