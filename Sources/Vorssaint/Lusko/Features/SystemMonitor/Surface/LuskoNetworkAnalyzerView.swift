// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Network Analyzer, as System Monitor's Network tab: a count line, the Network Processes list, a world map with a
// marker per destination country, the connection table, and an Overview (tiles, Top Talkers, Recent Destinations,
// Recent DNS Lookups). Selecting, filtering and zooming only: there is no kill or block action. APP-ONLY.
//
// THE POLL. One snapshot a second, and ONLY while the window is open, the Network tab is showing and Connections is
// the page: a hidden view runs no `netstat`, no reverse lookup and no `nettop` (docs/PRIVACY.md). A snapshot never
// overlaps the previous one. Top Talkers refresh every fifth second.
//
// Ported from Nolvi's Network Analyzer view (Apache-2.0); see Resources/NetworkAnalyzer/NOTICES.txt.

import AppKit
import CoreLocation
import SwiftUI

// MARK: - The Network tab: Activity | Connections

enum LuskoNetworkPage: String, CaseIterable, Identifiable {
    case activity, connections
    var id: String { rawValue }
    var title: String { self == .activity ? LuskoNetStrings.activity : LuskoNetStrings.connections }
}

/// The window's Network tab: the throughput wall, or the analyzer under it.
struct LuskoMonitorNetworkTab: View {
    @State private var page: LuskoNetworkPage = .activity

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $page) {
                ForEach(LuskoNetworkPage.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 240)
            .padding(.top, 10)
            .padding(.bottom, 6)
            .accessibilityLabel("Network view")
            .accessibilityIdentifier("monitor.network.page")
            switch page {
            case .activity: LuskoMonitorNetworkWall()
            case .connections: LuskoNetworkAnalyzerView()
            }
        }
    }
}

// MARK: - Model

final class LuskoNetworkAnalyzerModel: ObservableObject {
    static let shared = LuskoNetworkAnalyzerModel()
    static let maxRows = 600

    /// The sockets open now.
    @Published private(set) var rows: [LuskoNetRow] = []
    /// The live rows plus the destinations of closed sockets still inside the window.
    @Published private(set) var displayRows: [LuskoNetRow] = []
    @Published private(set) var traffic: [LuskoNetTraffic] = []
    @Published private(set) var lookups: [LuskoNetLookup] = []
    @Published private(set) var failed = false
    @Published private(set) var loaded = false

    @Published var filterText = ""
    @Published var scope: LuskoNetScope = .all
    @Published var unmappedOnly = false
    @Published var processPid: Int?
    @Published var sortColumn: LuskoNetColumn = .process
    @Published var sortDescending = false
    @Published var selected: String?
    @Published var mapView = LuskoNetViewRect.reset
    @Published var window: LuskoNetWindow = .hour {
        didSet {
            history.prune(at: Date().timeIntervalSince1970, window: window.rawValue)
            refreshDisplay()
        }
    }

    // MARK: Your Mac (memory only; never written to disk)

    @Published private(set) var locState: LuskoNetLocState = .unknown
    @Published private(set) var home: LuskoNetHome?
    @Published private(set) var place: String?
    private var location: LuskoNetLocator?
    /// "yes" once the user pressed Continue, "no" after Not Now. Only that choice is stored, never a position.
    private static let showMacKey = "mixer.net.showMac"

    /// Called when the Connections page is shown. Asks nothing of macOS unless the user already said yes.
    func beginLocation() {
        guard locState == .unknown else { return }
        switch UserDefaults.standard.string(forKey: Self.showMacKey) {
        // A stored "yes" only skips the explanation when macOS has already decided; an undecided permission
        // (never asked, or reset) shows the explanation again before the system prompt.
        case "yes": if Self.locationUndecided() { locState = .asking } else { locate() }
        case "no": locState = .declined
        default: locState = .asking
        }
    }

    /// The in-app explanation's two buttons.
    func answerExplanation(continue go: Bool) {
        guard locState == .asking else { return }
        UserDefaults.standard.set(go ? "yes" : "no", forKey: Self.showMacKey)
        if go { locate() } else { locState = .declined }
    }

    /// "Show Your Mac…" after a Not Now: back to the explanation.
    func reopenExplanation() {
        UserDefaults.standard.removeObject(forKey: Self.showMacKey)
        guard locState == .declined else { return }
        locState = .asking
    }

    /// Back from System Settings: try again rather than keep an old failure.
    func retryLocationIfBlocked() {
        guard locState == .denied || locState == .off || locState == .unavailable,
              UserDefaults.standard.string(forKey: Self.showMacKey) == "yes" else { return }
        if Self.locationUndecided() { locState = .asking } else { locate() }
    }

    /// True when macOS has not been asked yet. Reading the status never prompts.
    private static func locationUndecided() -> Bool {
        CLLocationManager().authorizationStatus == .notDetermined
    }

    func openLocationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") {
            NSWorkspace.shared.open(url)
        }
    }

    private func locate() {
        location?.cancel()
        locState = .locating
        let l = LuskoNetLocator(
            onState: { [weak self] s in self?.locState = s },
            onFix: { [weak self] h, name in
                guard let self else { return }
                self.home = h
                if let name { self.place = name }
                self.locState = .ok
            })
        location = l
        l.start()
    }

    private let history = LuskoNetHistory()

    let destinations = LuskoNetDestinations()
    @Published private(set) var destinationList: [LuskoNetDestination] = []

    private var active = false
    private lazy var poller = LuskoNetPoller<LuskoNetSnapshot, [LuskoNetTraffic]>(hooks: .init(
        visible: { [weak self] in self?.active ?? false },
        snapshot: { done in
            DispatchQueue.global(qos: .utility).async {
                let s = LuskoNetSource.shared.snapshot()
                DispatchQueue.main.async { done(s) }
            }
        },
        traffic: { done in
            DispatchQueue.global(qos: .utility).async {
                let t = LuskoNetSource.shared.traffic()
                DispatchQueue.main.async { done(t) }
            }
        },
        onData: { [weak self] snap, _ in self?.receive(snap) },
        onTraffic: { [weak self] t in self?.traffic = t },
        onError: { [weak self] in self?.failed = true },
        schedule: { delay, fn in
            let item = DispatchWorkItem(block: fn)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
            return { item.cancel() }
        }))

    private func receive(_ snap: LuskoNetSnapshot) {
        let now = Date().timeIntervalSince1970
        rows = snap.rows
        lookups = snap.lookups
        failed = false
        loaded = true
        history.observe(snap.rows, at: now, window: window.rawValue)
        refreshDisplay()
        destinations.seen(snap.rows, at: now)
        destinationList = destinations.list(8)
    }

    private func refreshDisplay() {
        displayRows = history.display(live: rows, at: Date().timeIntervalSince1970, window: window.rawValue)
    }

    /// Show or hide the poll. Hidden means stopped, not slowed.
    func setActive(_ on: Bool) {
        guard on != active else { return }
        active = on
        if on { poller.start() } else { poller.stop() }
    }

    // MARK: What the table shows

    var filter: LuskoNetFilter {
        LuskoNetFilter(text: filterText, unmappedOnly: unmappedOnly, process: processPid, scope: scope)
    }

    var shown: [LuskoNetRow] {
        LuskoNetLogic.sortRows(LuskoNetLogic.filterRows(displayRows, filter), by: sortColumn, descending: sortDescending)
    }

    func sort(by column: LuskoNetColumn) {
        if sortColumn == column { sortDescending.toggle() } else { sortColumn = column; sortDescending = false }
    }

    func toggleProcess(_ pid: Int) { processPid = processPid == pid ? nil : pid }
}

// MARK: - View

struct LuskoNetworkAnalyzerView: View {
    @ObservedObject private var model = LuskoNetworkAnalyzerModel.shared
    @ObservedObject private var window = LuskoSystemMonitorWindowModel.shared

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            VStack(spacing: 0) {
                LuskoNetBar(model: model)
                Divider().overlay(LuskoTheme.hairline)
                if width < 700 { LuskoNetProcessPills(model: model) }
                HStack(spacing: 0) {
                    if width >= 700 {
                        LuskoNetProcessList(model: model).frame(width: 190)
                        Divider().overlay(LuskoTheme.hairline)
                    }
                    VStack(spacing: 0) {
                        LuskoNetMap(model: model)
                            .frame(height: max(140, min(proxy.size.height * 0.38, 300)))
                        Divider().overlay(LuskoTheme.hairline)
                        LuskoNetTable(model: model)
                    }
                    if width >= 900 {
                        Divider().overlay(LuskoTheme.hairline)
                        LuskoNetOverview(model: model).frame(width: 250)
                    }
                }
            }
        }
        .onAppear {
            model.setActive(window.isOpen)
            model.beginLocation()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.retryLocationIfBlocked()
        }
        .onDisappear { model.setActive(false) }
        .onChange(of: window.isOpen) { _, open in model.setActive(open) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(LuskoNetStrings.title)
        .accessibilityIdentifier("monitor.network.analyzer")
    }
}

// MARK: - Count line and filters

private struct LuskoNetBar: View {
    @ObservedObject var model: LuskoNetworkAnalyzerModel

    var body: some View {
        let s = LuskoNetLogic.summarize(model.rows)
        HStack(spacing: 14) {
            ViewThatFits(in: .horizontal) {
                counts(s)
                    .fixedSize()
                counts(s).lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 8)
            Picker("", selection: $model.scope) {
                ForEach(LuskoNetScope.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 180)
            .accessibilityLabel("Show connections")
            Picker("", selection: $model.window) {
                ForEach(LuskoNetWindow.allCases) { Text($0.label).tag($0) }
            }
            .labelsHidden()
            .frame(width: 140)
            .help(LuskoNetStrings.historyNote)
            .accessibilityLabel(LuskoNetStrings.windowLabel)
            TextField(LuskoNetStrings.filterPrompt, text: $model.filterText)
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 150, maxWidth: 220)
                .accessibilityLabel("Filter by process name or PID")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .font(.system(size: 12.5))
    }

    private func counts(_ s: LuskoNetSummary) -> some View {
        HStack(spacing: 0) {
            part(s.connections, "connection", "connections", "connections")
            sep
            part(s.outbound, "outbound", "outbound", "outbound")
            sep
            part(s.listening, "listening", "listening", "listening")
            sep
            part(s.hubs, "hub", "hubs", "hubs")
            sep
            part(s.countries, "country", "countries", "countries")
            sep
            if model.locState == .ok, let h = model.home {
                (Text(LuskoNetStrings.origin + " ").foregroundStyle(LuskoTheme.muted)
                    + Text(LuskoNetHomeLogic.originLabel(place: model.place, home: h)).fontWeight(.semibold).foregroundStyle(LuskoTheme.ink))
                    .help(LuskoNetStrings.originHelp)
                    .accessibilityIdentifier("monitor.network.origin")
                sep
            }
            Button {
                model.unmappedOnly.toggle()
            } label: {
                (Text("\(s.unmapped)").fontWeight(.semibold).foregroundStyle(LuskoTheme.ink) + Text(" unmapped").foregroundStyle(LuskoTheme.muted))
                    .padding(.horizontal, 4)
                    .background(RoundedRectangle(cornerRadius: 5).fill(model.unmappedOnly ? LuskoTheme.accentSoft : Color.clear))
            }
            .buttonStyle(.plain)
            .help(LuskoNetStrings.unmappedHelp)
            .accessibilityValue(model.unmappedOnly ? "On" : "Off")
        }
        .monospacedDigit()
    }

    private var sep: some View { Text(" · ").foregroundStyle(LuskoTheme.muted).accessibilityHidden(true) }

    private func part(_ n: Int, _ one: String, _ many: String, _ id: String) -> some View {
        (Text("\(n)").fontWeight(.semibold).foregroundStyle(LuskoTheme.ink) + Text(" \(n == 1 ? one : many)").foregroundStyle(LuskoTheme.muted))
            .help(LuskoNetStrings.countTitle(id))
    }
}

// MARK: - Network Processes

private struct LuskoNetProcessList: View {
    @ObservedObject var model: LuskoNetworkAnalyzerModel

    var body: some View {
        let list = LuskoNetLogic.processList(model.rows)
        VStack(alignment: .leading, spacing: 0) {
            Text(LuskoNetStrings.processesHeader.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(LuskoTheme.muted)
                .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
            ScrollView {
                LazyVStack(spacing: 0) {
                    if list.isEmpty {
                        Text(LuskoNetStrings.noProcesses).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted)
                            .padding(.horizontal, 12)
                    }
                    ForEach(list, id: \.pid) { p in
                        Button { model.toggleProcess(p.pid) } label: {
                            HStack(spacing: 8) {
                                Text(p.process).lineLimit(1).truncationMode(.tail)
                                Text("\(p.pid)").font(.system(size: 11, design: .monospaced)).foregroundStyle(LuskoTheme.muted)
                                Spacer(minLength: 4)
                                Text("\(p.connections)").foregroundStyle(LuskoTheme.muted).monospacedDigit()
                            }
                            .font(.system(size: 12.5))
                            .padding(.horizontal, 12).padding(.vertical, 3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(model.processPid == p.pid ? LuskoTheme.accentSoft : Color.clear)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(LuskoNetStrings.processHelp(p.process, pid: p.pid, connections: p.connections, listening: p.listening))
                        .accessibilityAddTraits(model.processPid == p.pid ? .isSelected : [])
                    }
                }
            }
        }
        .background(LuskoTheme.sunk)
    }
}

/// The narrow layout: the same list as one row of pills.
private struct LuskoNetProcessPills: View {
    @ObservedObject var model: LuskoNetworkAnalyzerModel

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(LuskoNetLogic.processList(model.rows), id: \.pid) { p in
                    Button { model.toggleProcess(p.pid) } label: {
                        HStack(spacing: 6) {
                            Text(p.process).lineLimit(1)
                            Text("\(p.connections)").foregroundStyle(LuskoTheme.muted).monospacedDigit()
                        }
                        .font(.system(size: 12))
                        .padding(.horizontal, 11).padding(.vertical, 4)
                        .background(Capsule().fill(model.processPid == p.pid ? LuskoTheme.accentSoft : LuskoTheme.surface))
                        .overlay(Capsule().strokeBorder(LuskoTheme.line, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(model.processPid == p.pid ? .isSelected : [])
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
        }
        .background(LuskoTheme.sunk)
    }
}

// MARK: - Map

private struct LuskoNetMap: View {
    @ObservedObject var model: LuskoNetworkAnalyzerModel
    @State private var lastDrag: CGSize = .zero
    @State private var lastMagnification: CGFloat = 1

    var body: some View {
        let shown = model.shown
        let markers = LuskoNetLogic.mapMarkers(shown)
        let arcs = model.locState == .ok ? (model.home.map { LuskoNetHomeLogic.arcs(from: $0, to: markers) } ?? []) : []
        let anycast = shown.filter { $0.dir != .listening && !$0.anycast.isEmpty }.count
        GeometryReader { proxy in
            let size = proxy.size
            let t = Transform(view: model.mapView, size: size)
            ZStack {
                Canvas { ctx, _ in
                    for ring in LuskoNetWorld.shared.polygons {
                        var path = Path()
                        for (i, p) in ring.enumerated() {
                            let pt = t.point(p.x, p.y)
                            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                        }
                        path.closeSubpath()
                        ctx.fill(path, with: .color(LuskoTheme.chartTrackStrong))
                        ctx.stroke(path, with: .color(LuskoTheme.sunk), lineWidth: 0.5)
                    }
                    for item in arcs {
                        let a = item.arc
                        var path = Path()
                        path.move(to: t.point(a.x0, a.y0))
                        path.addQuadCurve(to: t.point(a.x1, a.y1), control: t.point(a.cx, a.cy))
                        ctx.stroke(path, with: .color(LuskoNetMap.pinColor.opacity(item.marker.live ? 0.7 : 0.22)), lineWidth: 1)
                    }
                }
                ForEach(markers, id: \.place) { m in
                    let pt = t.point(m.x, m.y)
                    let radius = (1.6 + min(3, log2(Double(m.count) + 1) * 0.6)) * max(1, t.scale / 4)
                    Circle()
                        .fill(LuskoTheme.accent.opacity(m.live ? 1 : 0.4))
                        .overlay(Circle().strokeBorder(m.live ? LuskoTheme.window : LuskoTheme.accent.opacity(0.6), lineWidth: 1))
                        .frame(width: radius * 2, height: radius * 2)
                        .position(pt)
                        .help(markerHelp(m))
                }
            }
            .overlay {
                if model.locState == .ok, let h = model.home {
                    let p = LuskoNetHomeLogic.pin(h)
                    let pt = t.point(p.x, p.y)
                    let r = 3.2 * max(1, t.scale / 4)
                    Circle()
                        .fill(LuskoNetMap.pinColor)
                        .overlay(Circle().strokeBorder(LuskoTheme.window, lineWidth: 1.5))
                        .frame(width: r * 2, height: r * 2)
                        .position(pt)
                        .help(LuskoNetStrings.yourMac)
                        .accessibilityLabel(LuskoNetStrings.yourMac)
                        .accessibilityIdentifier("monitor.network.pin")
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { drag in
                    let dx = drag.translation.width - lastDrag.width, dy = drag.translation.height - lastDrag.height
                    lastDrag = drag.translation
                    guard size.width > 0, size.height > 0 else { return }
                    model.mapView = model.mapView.panned(dx: -dx / size.width, dy: -dy / size.height)
                }
                .onEnded { _ in lastDrag = .zero })
            .simultaneousGesture(MagnifyGesture()
                .onChanged { value in
                    let step = value.magnification / lastMagnification
                    lastMagnification = value.magnification
                    model.mapView = model.mapView.zoomed(by: Double(step))
                }
                .onEnded { _ in lastMagnification = 1 })
            .onTapGesture(count: 2) { model.mapView = .reset }
            .overlay(alignment: .topLeading) {
                Text(LuskoNetStrings.mapCredit)
                    .font(.system(size: 11))
                    .foregroundStyle(LuskoTheme.muted)
                    .lineLimit(1)
                    .padding(.horizontal, 4).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 5).fill(LuskoTheme.sunk.opacity(0.85)))
                    .padding(.leading, 6).padding(.top, 5)
                    .padding(.trailing, 44)
                    .help("IP Geolocation by DB-IP (https://db-ip.com), CC BY 4.0. Map: Natural Earth, public domain.")
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 4) {
                    if model.locState == .locating {
                        mapNote(Text(LuskoNetStrings.homeLocating))
                    }
                    let note = LuskoNetHomeLogic.note(model.locState)
                    if !note.isEmpty {
                        HStack(spacing: 8) {
                            Text(note)
                            if model.locState == .declined {
                                Button(LuskoNetStrings.homeShow) { model.reopenExplanation() }
                                    .buttonStyle(.link)
                            } else if LuskoNetHomeLogic.offersSettings(model.locState) {
                                Button(LuskoNetStrings.homeOpenSettings) { model.openLocationSettings() }
                                    .buttonStyle(.link)
                            }
                        }
                        .font(.system(size: 11.5))
                        .foregroundStyle(LuskoTheme.muted)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 6).fill(LuskoTheme.surface))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(LuskoTheme.hairline, lineWidth: 1))
                        .accessibilityIdentifier("monitor.network.locNote")
                    }
                    if anycast > 0 {
                        mapNote(Text(LuskoNetStrings.anycastNote(anycast)))
                    }
                }
                .padding(8)
            }
            .overlay {
                if model.locState == .asking { explanation }
            }
            .overlay(alignment: .topTrailing) {
                VStack(spacing: 4) {
                    zoomButton("plus", LuskoNetStrings.zoomIn) { model.mapView = model.mapView.zoomed(by: 1.6) }
                    zoomButton("minus", LuskoNetStrings.zoomOut) { model.mapView = model.mapView.zoomed(by: 1 / 1.6) }
                }
                .padding(8)
            }
        }
        .background(LuskoTheme.sunk)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(LuskoNetStrings.mapLabel): \(markers.count) places")
    }

    static let pinColor = Color(nsColor: .systemBlue)

    private func markerHelp(_ m: LuskoNetMarker) -> String {
        let country = LuskoNetLogic.countryName(m.country)
        return m.live ? "\(country): \(m.count)" : "\(country): \(m.count) (closed)"
    }

    private func mapNote(_ text: Text) -> some View {
        text
            .font(.system(size: 11.5))
            .foregroundStyle(LuskoTheme.muted)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 6).fill(LuskoTheme.surface))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(LuskoTheme.hairline, lineWidth: 1))
    }

    /// Shown before macOS is asked anything. Not Now keeps the analyzer working without the pin.
    private var explanation: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(LuskoNetStrings.homeTitle).font(.system(size: 13, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
            Text(LuskoNetStrings.homeExplain)
                .font(.system(size: 12))
                .foregroundStyle(LuskoTheme.ink2)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(LuskoNetStrings.homeNotNow) { model.answerExplanation(continue: false) }
                    .accessibilityIdentifier("monitor.network.home.notNow")
                Button(LuskoNetStrings.homeContinue) { model.answerExplanation(continue: true) }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("monitor.network.home.continue")
            }
        }
        .padding(12)
        .frame(maxWidth: 380)
        .background(RoundedRectangle(cornerRadius: LuskoTheme.rowRadius).fill(LuskoTheme.surface))
        .overlay(RoundedRectangle(cornerRadius: LuskoTheme.rowRadius).strokeBorder(LuskoTheme.line, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("monitor.network.home.explain")
    }

    private func zoomButton(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: 7).fill(LuskoTheme.surface))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(LuskoTheme.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    /// The plane's 360 x 180 units onto the box, "slice" fitted (it fills the box, centred on the view).
    private struct Transform {
        let scale: Double
        let ox: Double
        let oy: Double

        init(view: LuskoNetViewRect, size: CGSize) {
            let k = max(size.width / view.w, size.height / view.h)
            scale = k.isFinite && k > 0 ? k : 1
            ox = size.width / 2 - (view.x + view.w / 2) * scale
            oy = size.height / 2 - (view.y + view.h / 2) * scale
        }

        func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * scale + ox, y: y * scale + oy) }
    }
}

// MARK: - Table

private struct LuskoNetTable: View {
    @ObservedObject var model: LuskoNetworkAnalyzerModel

    var body: some View {
        let all = model.shown
        let list = Array(all.prefix(LuskoNetworkAnalyzerModel.maxRows))
        GeometryReader { proxy in
            let w = proxy.size.width
            VStack(spacing: 0) {
                header(width: w)
                Divider().overlay(LuskoTheme.hairline)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        // Row keys are not unique (a process can hold several wildcard sockets on one port: IPv4 and
                        // IPv6, or several UDP sockets), and duplicate ids make LazyVStack leave blank gaps.
                        ForEach(Array(list.enumerated()), id: \.offset) { _, r in
                            LuskoNetRowView(row: r, width: w, selected: model.selected == r.key)
                                .onTapGesture { model.selected = r.key }
                        }
                        if let note = footnote(total: all.count) {
                            Text(note).font(.system(size: 12.5)).foregroundStyle(LuskoTheme.muted)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Connections")
    }

    private func footnote(total: Int) -> String? {
        if model.failed { return LuskoNetStrings.unavailable }
        if total == 0 { return model.loaded ? LuskoNetStrings.noMatch : LuskoNetStrings.reading }
        if total > LuskoNetworkAnalyzerModel.maxRows { return LuskoNetStrings.showingFirst(LuskoNetworkAnalyzerModel.maxRows, of: total) }
        return nil
    }

    private func header(width: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(LuskoNetColumns.visible(width), id: \.rawValue) { c in
                Button { model.sort(by: c) } label: {
                    HStack(spacing: 3) {
                        Text(LuskoNetColumns.title(c))
                        if model.sortColumn == c {
                            Image(systemName: model.sortDescending ? "chevron.down" : "chevron.up").font(.system(size: 8, weight: .bold))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 8)
                .frame(width: LuskoNetColumns.width(c), alignment: .leading)
                .frame(maxWidth: c == .remote ? .infinity : LuskoNetColumns.width(c), alignment: .leading)
                .accessibilityAddTraits(model.sortColumn == c ? .isSelected : [])
            }
        }
        .font(.system(size: 11.5, weight: .semibold))
        .foregroundStyle(LuskoTheme.muted)
        .padding(.vertical, 5)
        .background(LuskoTheme.sunk)
    }
}

/// Which columns fit: Process, Remote address and State always stay; Proto goes first, then Dir, Port and Country.
private enum LuskoNetColumns {
    static func visible(_ width: CGFloat) -> [LuskoNetColumn] {
        var cols = LuskoNetColumn.allCases
        if width < 860 { cols.removeAll { $0 == .network } }
        if width < 720 { cols.removeAll { $0 == .proto } }
        if width < 640 { cols.removeAll { $0 == .dir } }
        if width < 540 { cols.removeAll { $0 == .port } }
        if width < 460 { cols.removeAll { $0 == .country } }
        return cols
    }

    static func title(_ c: LuskoNetColumn) -> String {
        switch c {
        case .process: return LuskoNetStrings.columnProcess
        case .remote: return LuskoNetStrings.columnRemote
        case .country: return LuskoNetStrings.columnCountry
        case .network: return LuskoNetStrings.columnNetwork
        case .port: return LuskoNetStrings.columnPort
        case .proto: return LuskoNetStrings.columnProto
        case .dir: return LuskoNetStrings.columnDir
        case .state: return LuskoNetStrings.columnState
        }
    }

    /// The remote address takes the spare width, so a long host name never pushes State off the edge.
    static func width(_ c: LuskoNetColumn) -> CGFloat {
        switch c {
        case .process: return 170
        case .remote: return 120
        case .country: return 150
        case .network: return 150
        case .port: return 56
        case .proto: return 52
        case .dir: return 78
        case .state: return 104
        }
    }
}

private struct LuskoNetRowView: View {
    let row: LuskoNetRow
    let width: CGFloat
    let selected: Bool

    var body: some View {
        let listening = row.dir == .listening
        let remote = listening ? "" : (row.name.isEmpty ? LuskoNetLogic.hostPort(row.remote, 0) : row.name)
        let title = listening ? "\(row.local):\(row.lport)"
            : "\(LuskoNetLogic.hostPort(row.remote, row.rport))\(row.name.isEmpty ? "" : " (\(row.remote))")"
        let country = listening ? "" : LuskoNetLogic.countryLabel(row)
        let port = listening ? row.lport : row.rport
        HStack(spacing: 0) {
            ForEach(LuskoNetColumns.visible(width), id: \.rawValue) { c in
                cell(c, remote: remote, title: title, country: country, port: port)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 8)
                    .frame(width: c == .remote ? nil : LuskoNetColumns.width(c), alignment: .leading)
                    .frame(maxWidth: c == .remote ? .infinity : LuskoNetColumns.width(c), alignment: .leading)
            }
        }
        .font(.system(size: 12.5))
        .lineLimit(1)
        // Every row is the same height, whatever its cells hold.
        .frame(height: 26)
        .background(selected ? LuskoTheme.accentSoft : Color.clear)
        .opacity(row.live ? 1 : 0.6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private func cell(_ c: LuskoNetColumn, remote: String, title: String, country: String, port: UInt16) -> some View {
        switch c {
        case .process:
            (Text(row.process) + Text(" \(row.pid)").foregroundStyle(LuskoTheme.muted)).help("PID \(row.pid)")
        case .remote:
            dim(remote, font: .system(size: 12, design: .monospaced)).help(title)
        case .country:
            dim(country, muted: row.isLocalRow)
        case .network:
            dim(row.org, muted: row.org.isEmpty).help(row.asn == 0 ? "" : "AS\(row.asn) \(row.org)")
        case .port:
            Text(port == 0 ? "" : "\(port)").font(.system(size: 12, design: .monospaced))
        case .proto:
            Text(row.proto.uppercased())
        case .dir:
            Text(row.dir.label)
        case .state:
            dim(row.state, muted: row.state.isEmpty)
        }
    }

    private func dim(_ s: String, font: Font? = nil, muted: Bool = false) -> some View {
        Text(s.isEmpty ? "—" : s)
            .font(font)
            .lineLimit(1)
            .foregroundStyle(s.isEmpty || muted ? LuskoTheme.muted : LuskoTheme.ink)
            .truncationMode(.tail)
    }
}

// MARK: - Overview

private struct LuskoNetOverview: View {
    @ObservedObject var model: LuskoNetworkAnalyzerModel

    var body: some View {
        let s = LuskoNetLogic.summarize(model.rows)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                heading(LuskoNetStrings.overview)
                Text("\(LuskoNetLogic.countLabel(s.processes, "process", "processes")) · \(LuskoNetLogic.countLabel(s.connections, "connection", "connections"))")
                    .font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted).monospacedDigit()
                    .padding(.horizontal, 12).padding(.bottom, 8)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    ForEach(LuskoNetLogic.overviewTiles(s), id: \.id) { tile in
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(tile.n)").font(.system(size: 22, weight: .light)).monospacedDigit().foregroundStyle(LuskoTheme.ink)
                            Text(tile.label).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 8).fill(LuskoTheme.surface))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(LuskoTheme.hairline, lineWidth: 1))
                        .help(LuskoNetStrings.countTitle(tile.id))
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 12)

                heading(LuskoNetStrings.topTalkers)
                list(LuskoNetLogic.topTalkers(model.traffic).map { ($0.process, LuskoNetLogic.formatBytes($0.total), "\($0.process) (PID \($0.pid))") },
                     empty: LuskoNetStrings.counting)
                heading(LuskoNetStrings.recentDestinations)
                list(model.destinationList.map {
                    ($0.name.isEmpty ? $0.remote : $0.name, $0.country.isEmpty || $0.country == "ZZ" ? "" : $0.country,
                     "\($0.remote):\($0.rport) (\($0.process))")
                }, empty: LuskoNetStrings.noDestinations)
                heading(LuskoNetStrings.recentDNS)
                Text(LuskoNetStrings.dnsNote).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted)
                    .padding(.horizontal, 12).padding(.bottom, 4)
                list(model.lookups.prefix(8).map { ($0.name, $0.ip, "\($0.name) = \($0.ip)") }, empty: LuskoNetStrings.noLookups)
            }
            .padding(.bottom, 12)
        }
        .background(LuskoTheme.sunk)
    }

    private func heading(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold)).foregroundStyle(LuskoTheme.muted)
            .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func list(_ items: [(String, String, String)], empty: String) -> some View {
        if items.isEmpty {
            Text(empty).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted).padding(.horizontal, 12).padding(.bottom, 8)
        } else {
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(spacing: 8) {
                        Text(item.0).lineLimit(1).truncationMode(.middle).help(item.2)
                        Spacer(minLength: 4)
                        Text(item.1).foregroundStyle(LuskoTheme.muted).monospacedDigit().lineLimit(1)
                    }
                    .font(.system(size: 12.5))
                    .padding(.horizontal, 12).padding(.vertical, 2)
                }
            }
            .padding(.bottom, 8)
        }
    }
}
