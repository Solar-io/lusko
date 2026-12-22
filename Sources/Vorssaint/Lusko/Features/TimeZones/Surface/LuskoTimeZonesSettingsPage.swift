// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Time Zones: its one settings page. APP-ONLY (Surface/). Cities first, because they are the reason to come here, then
// what the menu bar shows, the hours that count as work, and the shortcut. Cities can be changed in the panel too.

import SwiftUI

struct LuskoTimeZonesSettingsPage<Shortcut: View>: View {
    @ObservedObject var model: LuskoTimeZonesModel
    /// Opens the panel, where the converter and the meeting finder are.
    let openPanel: () -> Void
    /// The shortcut recorder needs the app's event taps, so the surface hands it in and the renderer leaves it out.
    @ViewBuilder let shortcut: Shortcut
    @State private var search = ""

    private let words = LuskoTimeZonesStrings.current

    var body: some View {
        Form {
            opener
            cities
            menuBar
            hours
            shortcut
        }
        .formStyle(.mixer)
    }

    // MARK: Opening it

    private var opener: some View {
        Section {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(words.openTitle).font(.system(size: 13, weight: .medium)).foregroundStyle(LuskoTheme.ink)
                    Text(words.openDetail).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button(words.openButton, action: openPanel).controlSize(.large)
            }
        }
    }

    // MARK: Cities

    private var cities: some View {
        Section {
            if model.settings.cities.isEmpty {
                Text(words.citiesEmpty).font(.system(size: 13)).foregroundStyle(LuskoTheme.muted)
            }
            ForEach(model.settings.cities) { city in cityRow(city) }
            if model.isFull {
                Text(words.full).font(.system(size: 12.5)).foregroundStyle(LuskoTheme.muted)
            } else {
                addRow
            }
        } header: {
            Text(words.citiesHeader)
        } footer: {
            Text(words.citiesFooter)
        }
    }

    private func cityRow(_ city: LuskoCity) -> some View {
        HStack(spacing: 2) {
            VStack(alignment: .leading, spacing: 2) {
                Text(city.name).font(.system(size: 13, weight: .medium)).foregroundStyle(LuskoTheme.ink)
                Text(LuskoClockTimes.offsetText(city.timeZone, at: model.now))
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(LuskoTheme.muted)
            }
            Spacer(minLength: 8)
            LuskoTimeZonesIconButton(symbol: "chevron.up", label: words.filled(words.moveUpFormat, city.name), size: 34) {
                model.move(city, by: -1)
            }
            .disabled(model.settings.cities.first == city)
            LuskoTimeZonesIconButton(symbol: "chevron.down", label: words.filled(words.moveDownFormat, city.name), size: 34) {
                model.move(city, by: 1)
            }
            .disabled(model.settings.cities.last == city)
            LuskoTimeZonesIconButton(symbol: "minus.circle", label: words.filled(words.removeFormat, city.name), size: 34,
                                     tint: LuskoTheme.bad) { model.remove(city) }
        }
        .frame(minHeight: 40)
    }

    private var found: [LuskoCity] { LuskoCityIndex.search(search) }

    private var addRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text(words.addCity).font(.system(size: 13)).foregroundStyle(LuskoTheme.ink)
                TextField(words.addCityPrompt, text: $search)
                    .labelsHidden()
                    .onSubmit { if let city = found.first(where: { !model.isPinned($0) }) { add(city) } }
            }
            if !typed.isEmpty {
                if found.isEmpty {
                    Text(words.filled(words.unknownPlaceFormat, typed))
                        .font(.system(size: 12.5))
                        .foregroundStyle(LuskoTheme.muted)
                } else {
                    VStack(spacing: 0) {
                        ForEach(found) { city in
                            LuskoCityMatchRow(city: city, time: model.format.time(model.now, in: city.timeZone),
                                              isPinned: model.isPinned(city), isFirst: city == found.first) { add(city) }
                                .disabled(model.isPinned(city))
                        }
                    }
                }
            }
        }
    }

    private var typed: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func add(_ city: LuskoCity) {
        if model.add(city) { search = "" }
    }

    // MARK: Menu bar

    private var menuBar: some View {
        Section {
            HStack(spacing: 12) {
                Text(words.menuBarShows).font(.system(size: 13)).foregroundStyle(LuskoTheme.ink)
                preview
                Spacer(minLength: 8)
                LuskoSegmented(options: LuskoTimeZonesMenuBarStyle.allCases, selection: setting(\.menuBar),
                               verticalPadding: 6) {
                    switch $0 {
                    case .icon: return words.menuBarIcon
                    case .one: return words.menuBarOne
                    case .two: return words.menuBarTwo
                    }
                }
            }
        } header: {
            Text(words.menuBarHeader)
        } footer: {
            Text(words.menuBarFooter)
        }
    }

    /// The very image the menu bar gets.
    @ViewBuilder private var preview: some View {
        if let text = LuskoTimeZonesMenuBarText.make(settings: model.settings, now: model.now, format: model.format) {
            Image(nsImage: LuskoTimeZonesMenuBarImage.image(for: text))
                .renderingMode(.template)
                .foregroundStyle(LuskoTheme.ink)
                .padding(.horizontal, 7)
                .padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(LuskoTheme.sunk))
                .accessibilityHidden(true)
        }
    }

    // MARK: Hours

    private var hours: some View {
        Section {
            hoursRow(words.workingHours, words.workingHoursDetail, start: \.hours.workStart, end: \.hours.workEnd)
            hoursRow(words.awakeHours, words.awakeHoursDetail, start: \.hours.awakeStart, end: \.hours.awakeEnd)
            HStack(spacing: 12) {
                Text(words.stepTitle).font(.system(size: 13)).foregroundStyle(LuskoTheme.ink)
                Spacer(minLength: 8)
                LuskoSegmented(options: LuskoTimeZonesSettings.steps, selection: setting(\.step), verticalPadding: 6) {
                    words.filled(words.minutesFormat, String($0))
                }
            }
        } header: {
            Text(words.hoursHeader)
        } footer: {
            if model.settings.hours != .standard {
                Button(words.filled(words.resetHoursFormat,
                                    words.hoursText(LuskoClockHours.standard.workStart, LuskoClockHours.standard.workEnd,
                                                    format: model.format))) {
                    model.change { $0.hours = .standard }
                }
                .buttonStyle(.link)
            }
        }
    }

    private func hoursRow(_ title: String, _ detail: String, start: WritableKeyPath<LuskoTimeZonesSettings, Int>,
                          end: WritableKeyPath<LuskoTimeZonesSettings, Int>) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13)).foregroundStyle(LuskoTheme.ink)
                Text(detail).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            // Each list offers only times that leave at least an hour between the two.
            hourPicker(title + ", " + words.from, setting(start), from: 0, to: model.settings[keyPath: end] - 60)
            Text("\u{2013}").foregroundStyle(LuskoTheme.muted).accessibilityHidden(true)
            hourPicker(title + ", " + words.until, setting(end), from: model.settings[keyPath: start] + 60, to: 24 * 60)
        }
    }

    private func hourPicker(_ label: String, _ value: Binding<Int>, from: Int, to: Int) -> some View {
        Picker(label, selection: value) {
            ForEach(Array(stride(from: from, through: to, by: 30)), id: \.self) { minute in
                Text(words.clock(minute, format: model.format)).tag(minute)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .fixedSize()
    }

    private func setting<Value>(_ path: WritableKeyPath<LuskoTimeZonesSettings, Value>) -> Binding<Value> {
        Binding(get: { model.settings[keyPath: path] }, set: { value in model.change { $0[keyPath: path] = value } })
    }
}
