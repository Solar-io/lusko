// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner's window, Schedule: when the safe part of Junk cleans itself, in one sentence that changes as you pick.

import SwiftUI

struct LuskoCleanerScheduleScreen: View {
    @EnvironmentObject private var settings: LuskoCleanerSettings
    @Environment(\.cleanerText) private var text

    var body: some View {
        let s = text.s
        let schedule = settings.schedule
        let on = schedule.frequency != .off
        LuskoCleanerPage {
            LuskoCleanerTitle(name: s.schedule, symbol: "clock")
        } top: {
            LuskoCleanerHeadline(s.scheduleTitle)
        } content: {
            LuskoCleanerScroll {
                when(schedule)
                if on {
                    HStack(alignment: .top, spacing: 16) {
                        LuskoCleanerFigure(name: s.nextCleanup, value: schedule.next.map { text.nearDay($0) } ?? s.notYet,
                                           detail: schedule.next.map { text.time($0) } ?? "")
                        LuskoCleanerFigure(name: s.lastAutomatic,
                                           value: schedule.lastRun == nil ? s.notYet : text.fill(s.freed, text.size(schedule.lastFreed)),
                                           detail: schedule.lastRun.map { text.nearDay($0) } ?? "",
                                           warning: schedule.lastFailed > 0 ? text.count(\.couldNotRemove, schedule.lastFailed) : nil)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    LuskoCleanerSetting(title: s.tellMe, detail: s.tellMeText) {
                        LuskoCleanerSwitch(on: schedule.notify, label: s.tellMe) { on in
                            settings.change(schedule: { $0.notify = on })
                        }
                    }
                    .cleanerCard()
                    if schedule.notify, !settings.access.notifications {
                        LuskoCleanerNote(symbol: "bell.slash", sentence: s.notificationsText, tone: .warn) {
                            LuskoCleanerButton(s.allowAccess, size: .small) { settings.ask(.notifications) }
                        }
                    }
                }
                LuskoCleanerNote(symbol: "checkmark.shield", sentence: s.scheduleNote)
            }
        }
    }

    private func when(_ schedule: LuskoCleanerSettings.Schedule) -> some View {
        let s = text.s
        let runs = text.runs(weekly: schedule.frequency == .weekly, weekday: schedule.weekday, hour: schedule.hour,
                             minute: schedule.minute)
        return VStack(alignment: .leading, spacing: 20) {
            // The full stop belongs to the Overview's sentence, not to a headline.
            LuskoCleanerSentence(schedule.frequency == .off ? s.autoOff.trimmingCharacters(in: CharacterSet(charactersIn: ".。"))
                : text.fill(s.cleans, runs))
                .font(.system(size: 30, weight: .light)).tracking(-0.6).foregroundStyle(LuskoTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
            control(s.howOften) {
                LuskoCleanerSegments(options: CleanerSchedule.Frequency.allCases, selection: schedule.frequency,
                                     label: s.howOften, tall: true) {
                    switch $0 {
                    case .off: return s.off
                    case .daily: return s.daily
                    case .weekly: return s.weekly
                    }
                } pick: { pick in settings.change(schedule: { $0.frequency = pick }) }
            }
            if schedule.frequency == .weekly { control(s.day) { days(schedule.weekday) } }
            if schedule.frequency != .off { control(s.time) { stepper(schedule) } }
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cleanerCard()
    }

    private func control(_ name: String, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 14) {
            Text(verbatim: name).font(.system(size: 14, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                .frame(minWidth: 92, alignment: .leading).accessibilityHidden(true)
            content()
        }
    }

    private func days(_ picked: Int) -> some View {
        // The week starts where the person's calendar starts it.
        let first = Calendar.current.firstWeekday
        return HStack(spacing: 6) {
            ForEach((0..<7).map { (first - 1 + $0) % 7 + 1 }, id: \.self) { day in
                let on = day == picked
                Button { settings.change(schedule: { $0.weekday = day }) } label: {
                    Text(verbatim: text.weekdayLetter(day)).font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(on ? LuskoTheme.onAccent : LuskoTheme.ink)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(on ? LuskoTheme.accent : LuskoTheme.surface))
                        .overlay(Circle().strokeBorder(on ? .clear : LuskoTheme.line, lineWidth: 1))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .cleanerFocusRing(Circle())
                .accessibilityLabel(text.weekday(day))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text.s.day)
    }

    private func stepper(_ schedule: LuskoCleanerSettings.Schedule) -> some View {
        let shown = text.time(hour: schedule.hour, minute: schedule.minute)
        return HStack(spacing: 0) {
            step("minus", text.s.earlier, -1)
            Text(verbatim: shown).font(.system(size: 15, weight: .semibold)).monospacedDigit().foregroundStyle(LuskoTheme.ink)
                .frame(minWidth: 84)
            step("plus", text.s.later, 1)
        }
        .background(Capsule(style: .circular).fill(LuskoTheme.surface))
        .overlay(Capsule(style: .circular).strokeBorder(LuskoTheme.line, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text.s.time)
    }

    private func step(_ symbol: String, _ label: String, _ hours: Int) -> some View {
        Button { settings.change(schedule: { $0.hour = ($0.hour + hours + 24) % 24 }) } label: {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                .frame(width: 44, height: 42).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .cleanerFocusRing(Capsule(style: .circular))
        .help(label)
        .accessibilityLabel(label)
    }
}

/// One fact with its name above it.
struct LuskoCleanerFigure: View {
    let name: String
    let value: String
    let detail: String
    var warning: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: name).font(.system(size: 13.5)).foregroundStyle(LuskoTheme.muted)
            Text(verbatim: value).font(.system(size: 20, weight: .semibold)).tracking(-0.2).foregroundStyle(LuskoTheme.ink)
            if !detail.isEmpty { Text(verbatim: detail).font(.system(size: 13.5)).foregroundStyle(LuskoTheme.ink2) }
            if let warning { Text(verbatim: warning).font(.system(size: 13.5)).foregroundStyle(LuskoTheme.warn) }
        }
        .monospacedDigit()
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 20).padding(.vertical, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cleanerCard()
        .accessibilityElement(children: .combine)
    }
}
