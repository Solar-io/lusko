// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner's window: the sidebar, with what every screen holds, and the screen that is open. A sidebar item without a
// screen behind it is not shown.

import SwiftUI

struct LuskoCleanerShell: View {
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var nav: LuskoCleanerNav
    @Environment(\.cleanerText) private var text
    @Environment(\.accessibilityReduceMotion) private var still
    /// With the keyboard the window starts at the open place in the sidebar, not at whatever stands highest.
    @FocusState private var place: LuskoCleanerRoute?

    static let defaultSize = CGSize(width: 1100, height: 780)
    static let minimumSize = CGSize(width: 900, height: 600)
    /// At or under this width the columns get narrower.
    static let narrowWidth: CGFloat = 980

    var body: some View {
        GeometryReader { space in
            let narrow = space.size.width <= Self.narrowWidth
            HStack(spacing: 0) {
                LuskoCleanerSidebar(focused: $place)
                    .frame(width: narrow ? 232 : 236)
                    // Close to the window's edge, so its own buttons stand well inside the panel.
                    .padding(.leading, 6).padding(.vertical, 6)
                    // Tab goes through the sidebar and then through the screen, not across both row by row.
                    .focusSection()
                LuskoCleanerPane()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .topTrailing) {
                        LuskoCleanerRound(symbol: "slider.horizontal.3", label: text.s.options, selected: nav.route == .options) {
                            nav.go(.options, store: store)
                        }
                        .padding(.top, 12).padding(.trailing, narrow ? 12 : 20)
                    }
                    .overlay(alignment: .bottom) { toast }
                    .focusSection()
            }
            .environment(\.cleanerNarrow, narrow)
        }
        .background(LuskoTheme.window)
        .foregroundStyle(LuskoTheme.ink)
        .ignoresSafeArea(.container, edges: .top)
        .task { if place == nil { place = nav.route } }
        .onChange(of: nav.route) { _, route in
            guard place != nil else { return }
            // Swapping the screen sends the focus back to the top of the window, so it is put on the new place after that.
            DispatchQueue.main.async { place = route }
        }
        .onChange(of: nav.toast) { _, line in
            if let line { AccessibilityNotification.Announcement(line).post() }
        }
    }

    private var toast: some View {
        Text(verbatim: nav.toast ?? "").font(.system(size: 14, weight: .medium)).foregroundStyle(LuskoTheme.window)
            .padding(.horizontal, 18).padding(.vertical, 10)
            .background(Capsule(style: .circular).fill(LuskoTheme.ink))
            .padding(.bottom, 84)
            .opacity(nav.toast == nil ? 0 : 1)
            .animation(still ? nil : .easeOut(duration: 0.18), value: nav.toast == nil)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The open screen.
private struct LuskoCleanerPane: View {
    @EnvironmentObject private var nav: LuskoCleanerNav
    @Environment(\.cleanerGuests) private var guests

    var body: some View {
        switch nav.route {
        case .overview: LuskoCleanerOverview()
        case let .job(job): LuskoCleanerJobScreen(job: job).id(job)
        case let .uninstall(app): guest(guests.uninstall?(app))
        case .startup: guest(guests.startup?())
        case .diskUsage: guest(guests.diskUsage?())
        case .schedule: LuskoCleanerScheduleScreen()
        case .whatsApp: LuskoCleanerWhatsAppScreen()
        case .options: LuskoCleanerOptionsScreen()
        case .undo: LuskoCleanerUndo()
        }
    }

    /// The Overview stands in for a screen that is not there.
    @ViewBuilder
    private func guest(_ view: AnyView?) -> some View {
        if let view { view } else { LuskoCleanerOverview() }
    }
}

// MARK: - Sidebar

private struct LuskoCleanerSidebar: View {
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var nav: LuskoCleanerNav
    @EnvironmentObject private var settings: LuskoCleanerSettings
    @EnvironmentObject private var whatsApp: LuskoCleanerWhatsApp
    @Environment(\.cleanerText) private var text
    @Environment(\.cleanerGuests) private var guests
    let focused: FocusState<LuskoCleanerRoute?>.Binding

    private struct Place: Identifiable {
        let id: String
        let route: LuskoCleanerRoute
        let name: String
        let symbol: String
        var value = Value.none
    }

    private enum Value { case none, words(String), done, busy }

    var body: some View {
        VStack(spacing: 0) {
            // The window's own buttons sit here.
            Color.clear.frame(height: 27)
            ScrollViewReader { reader in
                list.onChange(of: nav.route, initial: true) { _, route in
                    if case .uninstall = route { reader.scrollTo(LuskoCleanerRoute.uninstall(nil)) } else { reader.scrollTo(route) }
                }
            }
            foot
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(LuskoTheme.sunk))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LuskoTheme.hairline, lineWidth: 1))
    }

    private var list: some View {
        let s = text.s
        return LuskoCleanerScrolling(indicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                row(.init(id: "overview", route: .overview, name: s.overview, symbol: "square.grid.2x2"))
                section(s.cleanUp, places([.junk, .trash, .installers, .browsers]))
                section(s.yourFiles, places([.large, .duplicates, .photos, .screenshots, .backups])
                    + (guests.diskUsage == nil ? [] : [.init(id: "diskUsage", route: .diskUsage, name: s.diskUsage, symbol: "chart.pie")]))
                section(s.developer, places([.projects, .docker]))
                section(s.apps, (guests.uninstall == nil ? [] : [.init(id: "uninstall", route: .uninstall(nil), name: s.uninstall,
                                                                      symbol: "xmark.square")])
                    + places([.leftovers])
                    + (guests.startup == nil ? [] : [.init(id: "startup", route: .startup, name: s.startup, symbol: "power")]))
                section(s.automatic, [
                    .init(id: "schedule", route: .schedule, name: s.schedule, symbol: "clock", value: .words(frequency)),
                    .init(id: "whatsApp", route: .whatsApp, name: s.whatsApp, symbol: "message",
                          value: .words(whatsApp.rules.on ? s.on : s.off))
                ])
            }
            // Room for the focus ring, which stands outside the row.
            .padding(.horizontal, Self.ring).padding(.top, Self.ring)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: Self.fade) }
        // A short window hides the last places, so the list fades where it goes on.
        .mask {
            VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: Self.fade)
            }
        }
        .padding(.horizontal, -Self.ring)
    }

    private static let fade: CGFloat = 22
    private static let ring: CGFloat = 5

    private var frequency: String {
        switch settings.schedule.frequency {
        case .off: return text.s.off
        case .daily: return text.s.daily
        case .weekly: return text.s.weekly
        }
    }

    // MARK: Places

    private func places(_ jobs: [LuskoCleanerJob]) -> [Place] {
        let shown = guests.shown(text)
        let first = LuskoCleanerFacts.scanning(store.jobs, jobs: shown).first
        return jobs.filter(shown.contains).compactMap { job in
            guard let words = guests.words(job, text, screenshotDays: settings.options.screenshotDays) else { return nil }
            return Place(id: job.rawValue, route: .job(job), name: words.nav, symbol: words.symbol, value: value(job, first: first))
        }
    }

    private func value(_ job: LuskoCleanerJob, first: LuskoCleanerJob?) -> Value {
        if job == .screenshots, settings.options.screenshotDays == 0 { return .words(text.s.off) }
        switch store.jobs[job]?.phase ?? .notScanned {
        case .notScanned, .unavailable: return .none
        case .scanning: return job == first ? .busy : .none
        case .needsAccess: return .words(text.s.locked)
        case .ready, .cleaning:
            var bytes = LuskoCleanerFacts.bytes(job, store.jobs)
            // Junk counts what is safe, the same number as on the Overview.
            if job == .junk {
                let safe = LuskoCleanerFacts.sum(LuskoCleanerFacts.safeJunk(store.jobs))
                if safe > 0 { bytes = safe }
            }
            // What has no size is counted: a browser's cookies.
            let count = store.jobs[job]?.items.count ?? 0
            return bytes > 0 ? .words(text.size(bytes)) : count > 0 ? .words(text.number(count)) : .done
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ places: [Place]) -> some View {
        if !places.isEmpty {
            Text(verbatim: title).font(.system(size: 12, weight: .semibold)).foregroundStyle(LuskoTheme.muted).cleanerHeading()
                .padding(.horizontal, 10).padding(.top, 13).padding(.bottom, 4)
            ForEach(places) { row($0) }
        }
    }

    private func row(_ place: Place) -> some View {
        LuskoCleanerPlaceRow(name: place.name, symbol: place.symbol, selected: selected(place.route), spoken: spoken(place)) {
            nav.go(place.route, store: store)
        } value: {
            switch place.value {
            case .none: EmptyView()
            case let .words(words): Text(verbatim: words).font(.system(size: 13, weight: .medium)).monospacedDigit().lineLimit(1).fixedSize()
            case .done: Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(LuskoTheme.ok)
            case .busy: LuskoCleanerSpinner(side: 14)
            }
        }
        .focused(focused, equals: place.route)
        .id(place.route)
    }

    private func selected(_ route: LuskoCleanerRoute) -> Bool {
        if case .uninstall = route, case .uninstall = nav.route { return true }
        return route == nav.route
    }

    private func spoken(_ place: Place) -> String {
        switch place.value {
        case .none: return place.name
        case let .words(words): return "\(place.name), \(words)"
        case .done: return "\(place.name), \(text.s.nothingLeft)"
        case .busy: return "\(place.name), \(text.s.lookingNow)"
        }
    }

    // MARK: The last cleanup

    @ViewBuilder
    private var foot: some View {
        if let pass = store.passes.first {
            // Beside each other when the language is short enough, else the button goes under the words.
            ViewThatFits(in: .horizontal) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 0) {
                        summary(pass)
                        Spacer(minLength: 8)
                        undoButton(pass)
                    }
                    earlier
                }
                VStack(alignment: .leading, spacing: 8) {
                    summary(pass)
                    undoButton(pass)
                    earlier
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, 12).padding(.trailing, 10).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(LuskoTheme.surface))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LuskoTheme.hairline, lineWidth: 1))
            .shadow(color: LuskoTheme.cardShadow.opacity(0.08), radius: 2, y: 1)
            .padding(.top, 8)
        }
    }

    private func summary(_ pass: LuskoCleanerPass) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: text.s.lastCleanup).font(.system(size: 13, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
            Text(verbatim: text.pair(text.count(\.nItems, pass.count), text.size(pass.bytes)))
                .font(.system(size: 12)).foregroundStyle(LuskoTheme.muted).monospacedDigit()
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    private func undoButton(_ pass: LuskoCleanerPass) -> some View {
        LuskoCleanerButton(text.s.undo, size: .small) {
            store.undo(pass.id)
            nav.go(.undo, store: store)
        }
        .accessibilityLabel("\(text.s.undo), \(text.s.lastCleanup)")
    }

    @ViewBuilder
    private var earlier: some View {
        if store.passes.count > 1 {
            LuskoCleanerLink(text.s.earlierCleanups, size: 12) { nav.go(.undo, store: store) }
        }
    }
}

private struct LuskoCleanerPlaceRow<Value: View>: View {
    let name: String
    let symbol: String
    let selected: Bool
    let spoken: String
    let action: () -> Void
    @ViewBuilder let value: () -> Value
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                LuskoCleanerIcon(name: symbol, size: 18).foregroundStyle(selected ? LuskoTheme.accentInk : LuskoTheme.muted)
                Text(verbatim: name).font(.system(size: 14, weight: selected ? .semibold : .medium)).foregroundStyle(LuskoTheme.ink)
                    .lineLimit(1).truncationMode(.tail).padding(.leading, 10)
                Spacer(minLength: 8)
                value().foregroundStyle(selected ? LuskoTheme.accentInk : LuskoTheme.muted)
            }
            .padding(.horizontal, 9)
            .frame(minHeight: 36)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(selected ? LuskoTheme.accentSoft : hovered ? LuskoTheme.well : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cleanerFocusRing(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .onHover { hovered = $0 }
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
