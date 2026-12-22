// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Time Zones: finding a time to meet. APP-ONLY (Surface/). A day, then one timeline per city with its working hours
// shaded, all on this Mac's day so a vertical line is one moment everywhere. Where everyone is at work the shade turns
// solid. The marker starts on the suggested time; drag it, use the arrow keys, or pick a start below.

import SwiftUI

struct LuskoMeetingView: View {
    @ObservedObject var model: LuskoTimeZonesModel
    @State private var isFocused = false

    private let words = LuskoTimeZonesStrings.current

    var body: some View {
        let plan = model.meeting
        VStack(alignment: .leading, spacing: 12) {
            days
            if model.people.count < 2 {
                LuskoTimeZonesNotice(symbol: "person.2", text: words.tooFew)
            } else {
                lanes(plan)
                answer(plan)
            }
        }
    }

    // MARK: The day

    private var days: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Text(model.format.monthAndYear(model.meetingDay, in: model.home))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(LuskoTheme.ink)
                Spacer(minLength: 8)
                // For a day further off than a few clicks: type it.
                DatePicker(words.date, selection: Binding(get: { model.meetingDay }, set: { model.chooseMeetingDay($0) }),
                           displayedComponents: .date)
                    .datePickerStyle(.field)
                    .labelsHidden()
                    .fixedSize()
                    .environment(\.timeZone, model.home)
            }
            .padding(.horizontal, 2)
            HStack(spacing: 2) {
                LuskoTimeZonesIconButton(symbol: "chevron.left", label: words.previousWeek, size: 28) {
                    model.moveMeetingDay(byDays: -7)
                }
                .disabled(isFirstWeek)
                ForEach(model.meetingDays, id: \.self) { day in dayButton(day) }
                LuskoTimeZonesIconButton(symbol: "chevron.right", label: words.nextWeek, size: 28) {
                    model.moveMeetingDay(byDays: 7)
                }
            }
        }
    }

    private var isFirstWeek: Bool {
        model.meetingDays.first.map { LuskoClockTimes.calendar(model.home).isDate($0, inSameDayAs: model.now) } ?? true
    }

    private func dayButton(_ day: Date) -> some View {
        let isChosen = model.isMeetingDay(day)
        let isToday = LuskoClockTimes.calendar(model.home).isDate(day, inSameDayAs: model.now)
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button { model.chooseMeetingDay(day) } label: {
            VStack(spacing: 1) {
                Text(model.format.weekday(day, in: model.home))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(isChosen ? LuskoTheme.onAccent : LuskoTheme.muted)
                Text(model.format.dayNumber(day, in: model.home))
                    .font(.system(size: 15, weight: isChosen || isToday ? .semibold : .regular).monospacedDigit())
                    .foregroundStyle(isChosen ? LuskoTheme.onAccent : (isToday ? LuskoTheme.accentInk : LuskoTheme.ink))
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(shape.fill(isChosen ? LuskoTheme.accent : .clear))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .luskoFocusRing(shape)
        .accessibilityLabel(model.format.day(day, in: model.home) + (isToday ? ", " + words.today : ""))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    // MARK: Timelines

    /// Room for the tick box, so every track starts at the same place.
    private let trackLeading: CGFloat = 42
    private let trackTrailing: CGFloat = 14

    private func lanes(_ plan: LuskoMeetingPlan) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(model.people) { city in
                laneRow(city, plan: plan)
            }
            hourLabels(plan)
        }
        .padding(.top, 6)
        .padding(.bottom, 8)
        // One slider over all the tracks. It leaves the tick boxes clear, and sits under nothing else that is clicked.
        .overlay(LuskoStepInput(
            label: words.startTime,
            value: model.format.time(model.meetingStart, in: model.home),
            onDrag: { model.pickMeetingStart(plan.date(atStep: min(Int($0 * CGFloat(plan.starts.count)), plan.starts.count - 1))) },
            onStep: { model.moveMeetingStart(bySteps: $0) },
            onFocus: { focused in DispatchQueue.main.async { isFocused = focused } })
            .padding(.leading, trackLeading)
            .padding(.trailing, trackTrailing))
        .luskoCardBackground(radius: LuskoTheme.cardRadius)
    }

    private func laneRow(_ city: LuskoCity, plan: LuskoMeetingPlan) -> some View {
        let lane = plan.lanes.first { $0.city == city }
        let isIn = !model.leftOut.contains(city.id)
        let phase = model.phase(of: city, at: model.meetingStart)
        let offset = LuskoClockTimes.dayOffset(of: model.meetingStart, in: city.timeZone, from: model.meetingStart, home: model.home)
        return HStack(alignment: .center, spacing: 0) {
            Button { model.toggle(city) } label: {
                Image(systemName: isIn ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17))
                    .foregroundStyle(isIn ? LuskoTheme.accent : LuskoTheme.muted)
                    .frame(width: trackLeading, height: 50)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .luskoFocusRing(RoundedRectangle(cornerRadius: LuskoTheme.rowRadius, style: .continuous).inset(by: 4))
            .help(words.filled(words.includeFormat, city.name))
            .accessibilityLabel(words.filled(words.includeFormat, city.name))
            .accessibilityAddTraits(isIn ? .isSelected : [])

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Text(city.name)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(isIn ? LuskoTheme.ink : LuskoTheme.muted)
                    Spacer(minLength: 6)
                    if isIn {
                        if phase != .working {
                            Image(systemName: phase == .night ? "moon.zzz" : "sun.horizon")
                                .font(.system(size: 11))
                                .foregroundStyle(phase == .night ? LuskoTheme.warn : LuskoTheme.muted)
                                .help(words.phase(phase))
                        }
                        if offset != 0 {
                            Text(model.format.weekday(model.meetingStart, in: city.timeZone))
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(LuskoTheme.accentInk)
                        }
                        Text(model.format.time(model.meetingStart, in: city.timeZone))
                            .font(.system(size: 12.5, weight: phase == .working ? .semibold : .regular).monospacedDigit())
                            .foregroundStyle(phase == .working ? LuskoTheme.ink : LuskoTheme.muted)
                    }
                }
                .lineLimit(1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(city.name), \(model.format.time(model.meetingStart, in: city.timeZone)), "
                                    + model.format.day(model.meetingStart, in: city.timeZone) + ", " + words.phase(phase))
                track(isIn ? lane : nil, plan: plan)
            }
            .padding(.trailing, trackTrailing)
        }
        .frame(minHeight: 52)
    }

    private func track(_ lane: LuskoMeetingPlan.Lane?, plan: LuskoMeetingPlan) -> some View {
        Canvas { context, size in
            let step = size.width / CGFloat(plan.starts.count)
            func block(_ range: Range<Int>) -> Path {
                Path(CGRect(x: CGFloat(range.lowerBound) * step, y: 0, width: CGFloat(range.count) * step, height: size.height))
            }
            context.clip(to: Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 5, style: .continuous))
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(LuskoTheme.well))
            guard let lane else { return }
            for run in lane.runs where run.phase == .working {
                context.fill(block(run.range), with: .color(LuskoTheme.accentSoft))
            }
            for range in plan.shared { context.fill(block(range), with: .color(LuskoTheme.accent)) }
            // Thin edges, so the working day reads without its colour.
            for run in lane.runs where run.phase == .working {
                for edge in [run.range.lowerBound, run.range.upperBound] where edge != 0 && edge != plan.starts.count {
                    context.fill(Path(CGRect(x: CGFloat(edge) * step - 0.5, y: 0, width: 1, height: size.height)),
                                 with: .color(LuskoTheme.accentInk.opacity(0.55)))
                }
            }
        }
        .frame(height: 16)
        .overlay(alignment: .leading) {
            if lane != nil { marker(plan) }
        }
        .accessibilityHidden(true)
    }

    /// One piece of the line through every track, at the start that is chosen.
    private func marker(_ plan: LuskoMeetingPlan) -> some View {
        GeometryReader { geometry in
            let x = geometry.size.width * CGFloat(plan.step(at: model.meetingStart)) / CGFloat(plan.starts.count)
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(LuskoTheme.ink)
                .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .stroke(isFocused ? LuskoTheme.accentInk : LuskoTheme.surface, lineWidth: 1.5).padding(-0.75))
                .frame(width: 4, height: 24)
                .position(x: x, y: geometry.size.height / 2)
        }
        .allowsHitTesting(false)
    }

    /// The hours here, under the tracks.
    private func hourLabels(_ plan: LuskoMeetingPlan) -> some View {
        GeometryReader { geometry in
            ForEach([0, 6, 12, 18, 24], id: \.self) { hour in
                let moment = hour == 24 ? plan.dayEnd : LuskoClockTimes.calendar(model.home)
                    .date(bySettingHour: hour, minute: 0, second: 0, of: plan.starts[0]) ?? plan.starts[0]
                let share = moment.timeIntervalSince(plan.starts[0]) / plan.dayEnd.timeIntervalSince(plan.starts[0])
                LuskoTrackLabel(text: model.format.hour(moment, in: model.home), share: CGFloat(share), width: geometry.size.width)
            }
        }
        .frame(height: 16)
        .padding(.leading, trackLeading)
        .padding(.trailing, trackTrailing)
        .accessibilityHidden(true)
    }

    // MARK: The answer

    @ViewBuilder private func answer(_ plan: LuskoMeetingPlan) -> some View {
        switch plan.answer {
        case .tooFew:
            LuskoTimeZonesNotice(symbol: "person.2", text: words.tooFewTicked)
        case .shared(let starts, _):
            VStack(alignment: .leading, spacing: 8) {
                Text(words.everyone(plan.sharedSpans, in: model.home, format: model.format))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(LuskoTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
                startTimes(starts)
            }
        case .compromise(let compromise):
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(words.noShared)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(LuskoTheme.ink)
                    LuskoTimeZonesTag(text: words.compromise, color: LuskoTheme.warn)
                }
                Text(words.compromise(compromise, hours: model.settings.hours, in: model.home, format: model.format))
                    .font(.system(size: 12.5))
                    .foregroundStyle(LuskoTheme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 2)
        case .passed:
            HStack(spacing: 10) {
                LuskoTimeZonesNotice(symbol: "clock.badge.checkmark", text: words.passed)
                Spacer(minLength: 0)
                LuskoTimeZonesPill(title: words.tryTomorrow) { model.moveMeetingDay(byDays: 1) }
            }
        }
    }

    private func startTimes(_ starts: [Date]) -> some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(starts, id: \.self) { start in
                        LuskoTimeZonesPill(title: model.format.time(start, in: model.home), isSelected: start == model.meetingStart) {
                            model.pickMeetingStart(start)
                        }
                        .id(start)
                    }
                }
                .padding(.vertical, 3)
            }
            // Out to the panel's edges, so a start that is half out of view reads as more to come.
            .contentMargins(.horizontal, LuskoTimeZonesPanel.margin, for: .scrollContent)
            .padding(.horizontal, -LuskoTimeZonesPanel.margin)
            .onAppear { reader.scrollTo(model.meetingStart, anchor: .center) }
            .onChange(of: model.meetingStart) { _, start in
                withAnimation(.easeOut(duration: 0.18)) { reader.scrollTo(start, anchor: .center) }
            }
        }
    }
}
