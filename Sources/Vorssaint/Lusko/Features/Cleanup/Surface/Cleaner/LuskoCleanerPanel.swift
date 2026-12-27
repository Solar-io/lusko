// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner in the menu bar: the one number that matters, the one button, and the way to four screens of the window. It draws
// no ground of its own, so it fits the dropdown and a popover alike.

import SwiftUI

struct LuskoCleanerPanel: View {
    enum Act: Equatable { case open(LuskoCleanerRoute), reviewSafe, scan }

    /// What the app calls Cleaner in this language.
    var name = "Cleaner"
    /// Each one brings the window up; nothing is cleaned from here.
    let act: (Act) -> Void
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var settings: LuskoCleanerSettings
    @EnvironmentObject private var whatsApp: LuskoCleanerWhatsApp
    @Environment(\.cleanerText) private var text
    @Environment(\.cleanerGuests) private var guests

    var body: some View {
        let s = text.s
        let files: [LuskoCleanerJob] = [.large, .duplicates, .photos, .screenshots, .backups]
        let ready = LuskoCleanerFacts.isReady(.junk, store.jobs)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                LuskoCleanerIcon(name: LuskoCleanerIcon.broom, size: 18)
                Text(verbatim: name).font(.system(size: 14, weight: .semibold)).cleanerHeading()
            }
            .foregroundStyle(LuskoTheme.ink)
            top.padding(.bottom, 16)
            row("externaldrive", s.yourFiles, ready ? text.size(files.reduce(0) { $0 + LuskoCleanerFacts.bytes($1, store.jobs) }) : "",
                .overview)
            if guests.uninstall != nil { row("xmark.square", s.uninstallApp, "", .uninstall(nil)) }
            row("clock", s.schedule, text.schedule(settings.schedule), .schedule)
            row("message", s.whatsApp, whatsApp.rules.on ? s.on : s.off, .whatsApp)
        }
    }

    @ViewBuilder
    private var top: some View {
        let s = text.s
        let safe = LuskoCleanerFacts.sum(LuskoCleanerFacts.safeJunk(store.jobs))
        let look = LuskoCleanerFacts.lookTotal(store.jobs, jobs: settings.listed(guests.shown(text)))
        if !LuskoCleanerFacts.scanning(store.jobs, jobs: [.junk]).isEmpty {
            HStack(spacing: 10) { LuskoCleanerSpinner(); lead(s.looking) }.padding(.top, 12).padding(.bottom, 14)
            LuskoCleanerButton(text.old.openCleaner, fills: true) { act(.open(.overview)) }
        } else if !LuskoCleanerFacts.isReady(.junk, store.jobs) {
            lead(store.disk.map { text.fill(s.freeAmount, text.size($0.free)) } ?? s.notScanned).padding(.top, 12).padding(.bottom, 14)
            LuskoCleanerButton(s.scanMac, kind: .primary, fills: true) { act(.scan) }
        } else if safe > 0 {
            LuskoCleanerBigSize(bytes: safe, size: 48).padding(.top, 10)
            Text(verbatim: look > 0 ? text.fill(s.panelText, text.size(look)) : s.safeNow).font(.system(size: 14))
                .foregroundStyle(LuskoTheme.ink2).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2).padding(.bottom, 14)
            LuskoCleanerButton(s.reviewAndClean, kind: .primary, fills: true) { act(.reviewSafe) }
        } else {
            let other = LuskoCleanerFacts.junkLeft(store.jobs)
            lead(other > 0 ? text.fill(s.headlineOther, text.size(other)) : s.panelClean).padding(.top, 12).padding(.bottom, 14)
            LuskoCleanerButton(text.old.openCleaner, fills: true) { act(.open(.overview)) }
        }
    }

    private func lead(_ line: String) -> some View {
        Text(verbatim: line).font(.system(size: 17)).foregroundStyle(LuskoTheme.ink).monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ symbol: String, _ name: String, _ value: String, _ route: LuskoCleanerRoute) -> some View {
        Button { act(.open(route)) } label: {
            HStack(spacing: 11) {
                LuskoCleanerIcon(name: symbol, size: 18).foregroundStyle(LuskoTheme.muted)
                Text(verbatim: name).font(.system(size: 14, weight: .medium)).foregroundStyle(LuskoTheme.ink)
                Spacer(minLength: 8)
                Text(verbatim: value).font(.system(size: 14)).foregroundStyle(LuskoTheme.muted).monospacedDigit()
            }
            .lineLimit(1)
            .padding(.horizontal, 2)
            .frame(minHeight: 48)
            .overlay(alignment: .top) { LuskoCleanerRule() }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cleanerFocusRing(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .accessibilityLabel(value.isEmpty ? name : "\(name), \(value)")
    }
}

extension LuskoCleanerText {
    /// "Sunday, 9:00", or "Off".
    func schedule(_ schedule: LuskoCleanerSettings.Schedule) -> String {
        let time = time(hour: schedule.hour, minute: schedule.minute)
        switch schedule.frequency {
        case .off: return s.off
        case .daily: return pair(s.daily, time)
        case .weekly: return pair(sentenceCased(weekday(schedule.weekday)), time)
        }
    }
}
