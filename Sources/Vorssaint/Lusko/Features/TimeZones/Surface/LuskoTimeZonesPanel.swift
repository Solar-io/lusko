// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Time Zones: the panel under the menu bar clock. APP-ONLY (Surface/). Every decision is `LuskoTimeZonesModel`'s; this
// file only draws it.
//
// What is read first is the column of big times. The field above them does two jobs without a mode: a time ("3pm
// berlin") moves every row to that moment, a name offers cities to add. The slider below moves the same rows. The second
// tab finds a time to meet; it is a view in this panel, not a window.

import SwiftUI

struct LuskoTimeZonesPanel: View {
    static let width: CGFloat = 400
    static let margin: CGFloat = 14

    @ObservedObject var model: LuskoTimeZonesModel
    /// The most the panel may take from the screen; longer lists scroll.
    var maxHeight: CGFloat = 720
    /// The least the panel is ever tall.
    var minHeight: CGFloat = 0
    /// Copies the times and calls back when they are on the clipboard.
    let copy: (@escaping @MainActor () -> Void) -> Void
    let openSettings: () -> Void
    var heightChanged: (CGFloat) -> Void = { _ in }

    @State private var contentHeight: CGFloat = 0
    @State private var copied = false
    @FocusState private var fieldFocused: Bool

    private let words = LuskoTimeZonesStrings.current

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                tabs
                if model.page == .clocks { field }
            }
            .padding(.horizontal, Self.margin)
            .padding(.top, 12)
            .padding(.bottom, 2)
            .background(heightReader { top = $0 })

            ScrollView {
                Group {
                    switch model.page {
                    case .clocks: clocks
                    case .meeting: LuskoMeetingView(model: model)
                    }
                }
                .padding(.horizontal, Self.margin)
                // The gap under the field is inside the scrolling part, so the first card's shadow is not cut off.
                .padding(.top, 10)
                .padding(.bottom, 14)
                .background(heightReader { contentHeight = $0; report() })
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: bodyHeight)

            dock
                .padding(.horizontal, Self.margin)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background(LuskoTheme.sunk)
                .overlay(alignment: .top) { Rectangle().fill(LuskoTheme.hairline).frame(height: 1) }
                .background(heightReader { bottom = $0 })
        }
        .frame(width: Self.width)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(LuskoTheme.window)
        // The panel gives the keyboard to its first button when it opens; it belongs in the field.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            if note.object is NSPanel { focusField() }
        }
        .luskoChrome()
    }

    // MARK: Height

    @State private var top: CGFloat = 0
    @State private var bottom: CGFloat = 0

    private var bodyHeight: CGFloat {
        // Never shorter than the panel itself goes, which would leave an empty strip under the slider.
        max(min(contentHeight, max(160, maxHeight - top - bottom)), minHeight - top - bottom)
    }

    private func report() {
        guard top > 0, bottom > 0, contentHeight > 0 else { return }
        heightChanged(top + bodyHeight + bottom)
    }

    private func heightReader(_ changed: @escaping (CGFloat) -> Void) -> some View {
        GeometryReader { geometry in
            Color.clear
                .onAppear { changed(geometry.size.height); report() }
                .onChange(of: geometry.size.height) { _, height in changed(height); report() }
        }
    }

    // MARK: The top

    private var tabs: some View {
        HStack(spacing: 2) {
            LuskoSegmented(options: LuskoTimeZonesModel.Page.allCases, selection: $model.page, verticalPadding: 6) {
                $0 == .clocks ? words.clocks : words.findTime
            }
            .accessibilityLabel(words.viewLabel)
            Spacer(minLength: 8)
            if model.page == .clocks {
                if !model.settings.cities.isEmpty {
                    LuskoTimeZonesIconButton(symbol: model.isEditing ? "checkmark" : "pencil",
                                             label: model.isEditing ? words.done : words.edit,
                                             tint: model.isEditing ? LuskoTheme.accentInk : LuskoTheme.ink2) {
                        model.isEditing.toggle()
                    }
                }
                LuskoTimeZonesIconButton(symbol: copied ? "checkmark" : "doc.on.doc",
                                         label: copied ? words.copied : words.copyTimes,
                                         tint: copied ? LuskoTheme.ok : LuskoTheme.ink2, action: copyTimes)
            }
            LuskoTimeZonesIconButton(symbol: "gearshape", label: words.settings, action: openSettings)
        }
    }

    private func copyTimes() {
        copy {
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { copied = false }
        }
    }

    private var field: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(LuskoTheme.muted)
                .accessibilityHidden(true)
            TextField(words.fieldPrompt, text: $model.text)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .foregroundStyle(LuskoTheme.ink)
                .focused($fieldFocused)
                .onAppear(perform: focusField)
                .onSubmit(addFirstMatch)
                .accessibilityLabel(words.fieldLabel)
            if !model.text.isEmpty {
                LuskoTimeZonesIconButton(symbol: "xmark.circle.fill", label: words.clearField, size: 28,
                                         tint: LuskoTheme.muted) { model.text = "" }
            }
        }
        .padding(.leading, 11)
        .padding(.trailing, 5)
        .frame(height: 38)
        .background(shape.fill(LuskoTheme.well))
        .overlay(shape.strokeBorder(fieldFocused ? LuskoTheme.accent : LuskoTheme.hairline,
                                    lineWidth: fieldFocused ? 1.5 : 1))
    }

    /// One turn later: the field cannot take the keyboard in the pass that puts it in the window.
    private func focusField() {
        guard model.page == .clocks else { return }
        DispatchQueue.main.async { fieldFocused = true }
    }

    /// Return adds the first city offered, or the one a time was asked for.
    private func addFirstMatch() {
        if let city = model.matches.first(where: { !model.isPinned($0) }) { add(city) }
    }

    private func add(_ city: LuskoCity) {
        guard model.add(city) else { return }
        // A name was typed to add it, so the field is done; a time is still being read.
        if model.query == nil { model.text = "" }
        fieldFocused = true
    }

    // MARK: Clocks

    @ViewBuilder private var clocks: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.query != nil {
                LuskoTimeAskedView(model: model)
                rows
            } else if !model.matches.isEmpty {
                if model.isFull { LuskoTimeZonesNotice(symbol: "exclamationmark.circle", text: words.full) }
                matches
            } else if !model.text.trimmingCharacters(in: .whitespaces).isEmpty {
                LuskoTimeZonesNotice(symbol: "questionmark.circle", text: words.filled(words.nothingFoundFormat, model.text))
                rows
            } else {
                rows
                if model.settings.cities.isEmpty { emptyState }
            }
        }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(Array(model.rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 { Rectangle().fill(LuskoTheme.hairline).frame(height: 1).padding(.leading, 55) }
                LuskoClockRowView(model: model, row: row, add: add)
            }
        }
        .luskoCardBackground(radius: LuskoTheme.cardRadius)
    }

    private var matches: some View {
        VStack(spacing: 0) {
            ForEach(Array(model.matches.enumerated()), id: \.element.id) { index, city in
                if index > 0 { Rectangle().fill(LuskoTheme.hairline).frame(height: 1).padding(.leading, 12) }
                LuskoCityMatchRow(city: city, time: model.format.time(model.now, in: city.timeZone),
                                  isPinned: model.isPinned(city), isFirst: index == 0) { add(city) }
                    .disabled(model.isFull || model.isPinned(city))
            }
        }
        .luskoCardBackground(radius: LuskoTheme.cardRadius)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(words.empty)
                .font(.system(size: 12.5))
                .foregroundStyle(LuskoTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            LuskoPillFlow(spacing: 8) {
                ForEach(model.suggestions) { city in
                    LuskoTimeZonesPill(title: city.name, symbol: "plus") { add(city) }
                        .accessibilityLabel(words.filled(words.addFormat, city.name))
                }
            }
        }
        .padding(.top, 4)
        .padding(.horizontal, 2)
    }

    // MARK: The bottom

    @ViewBuilder private var dock: some View {
        switch model.page {
        case .clocks:
            LuskoScrubDock(model: model)
        case .meeting:
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    LuskoBigTime(parts: model.format.timeParts(model.meetingStart, in: model.home))
                    Text(model.format.day(model.meetingStart, in: model.home) + " \u{00B7} " + model.here.name)
                        .font(.system(size: 11.5))
                        .foregroundStyle(LuskoTheme.muted)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 8)
                Button(action: copyTimes) {
                    Label(copied ? words.copied : words.copyTimes, systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 6)
                        .frame(height: 26)
                }
                .buttonStyle(.luskoProminent)
                .controlSize(.large)
                .disabled(model.participants.isEmpty)
            }
        }
    }
}

// MARK: - Rows

/// The time as the panel's loudest thing: light, wide figures that do not jiggle, AM or PM small beside them.
struct LuskoBigTime: View {
    let parts: (figures: String, suffix: String)
    var size: CGFloat = 23

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(parts.figures)
                .font(.system(size: size, weight: .light).monospacedDigit())
                .foregroundStyle(LuskoTheme.ink)
            if !parts.suffix.isEmpty {
                Text(parts.suffix)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(LuskoTheme.muted)
                    // The same width for AM and PM, so the figures line up down the column.
                    .frame(minWidth: 20, alignment: .leading)
            }
        }
        .lineLimit(1)
        .fixedSize()
    }
}

struct LuskoClockRowView: View {
    @ObservedObject var model: LuskoTimeZonesModel
    let row: LuskoClockRow
    let add: (LuskoCity) -> Void

    private let words = LuskoTimeZonesStrings.current

    private var isPinned: Bool { model.isPinned(row.city) }
    /// Asked about in the field, not pinned: its row offers to stay.
    private var isAsked: Bool { !isPinned && !row.isHere }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            time
            if let change = row.change {
                // Its own line, under the time as well, so the date is never broken in two.
                Text(words.change(change, in: row.city.timeZone, format: model.format))
                    .font(.system(size: 11.5))
                    .foregroundStyle(LuskoTheme.warn)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 43)
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, model.isEditing && isPinned ? 6 : 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .contentShape(Rectangle())
        .contextMenu { if isPinned { menu } }
        .accessibilityElement(children: model.isEditing || isAsked ? .contain : .ignore)
        .accessibilityLabel(words.spoken(row))
        .accessibilityHint(row.change.map { words.change($0, in: row.city.timeZone, format: model.format) } ?? "")
    }

    private var time: some View {
        HStack(spacing: 11) {
            if isAsked {
                LuskoTimeZonesIconButton(symbol: "plus", label: words.filled(words.addFormat, row.city.name),
                                         tint: LuskoTheme.accentInk) { add(row.city) }
                    .background(RoundedRectangle(cornerRadius: LuskoTheme.rowRadius, style: .continuous)
                        .fill(LuskoTheme.accentSoft))
                    .disabled(model.isFull)
            } else {
                LuskoPhaseTile(phase: row.phase)
            }
            text
            Spacer(minLength: 6)
            if model.isEditing, isPinned { editButtons } else { LuskoBigTime(parts: (row.figures, row.suffix)) }
        }
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(row.city.name)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(LuskoTheme.ink)
                    .lineLimit(1)
                if row.isHere { LuskoTimeZonesTag(text: words.here) }
            }
            HStack(spacing: 4) {
                // Another day is the thing people get wrong, so it is the one part of this line that stands out.
                Text(words.day(row.day))
                    .fontWeight(row.day == .today ? .regular : .semibold)
                    .foregroundStyle(row.day == .today ? LuskoTheme.muted : LuskoTheme.accentInk)
                Text("\u{00B7} " + row.offset)
                    .foregroundStyle(LuskoTheme.muted)
            }
            .font(.system(size: 11.5).monospacedDigit())
            .lineLimit(1)
        }
    }

    private var editButtons: some View {
        HStack(spacing: 0) {
            LuskoTimeZonesIconButton(symbol: "chevron.up", label: words.filled(words.moveUpFormat, row.city.name),
                                     size: 36) { model.move(row.city, by: -1) }
                .disabled(model.settings.cities.first == row.city)
            LuskoTimeZonesIconButton(symbol: "chevron.down", label: words.filled(words.moveDownFormat, row.city.name),
                                     size: 36) { model.move(row.city, by: 1) }
                .disabled(model.settings.cities.last == row.city)
            LuskoTimeZonesIconButton(symbol: "minus.circle", label: words.filled(words.removeFormat, row.city.name),
                                     size: 36, tint: LuskoTheme.bad) { remove() }
        }
    }

    @ViewBuilder private var menu: some View {
        Button(words.filled(words.moveUpFormat, row.city.name)) { model.move(row.city, by: -1) }
            .disabled(model.settings.cities.first == row.city)
        Button(words.filled(words.moveDownFormat, row.city.name)) { model.move(row.city, by: 1) }
            .disabled(model.settings.cities.last == row.city)
        Divider()
        Button(words.filled(words.removeFormat, row.city.name), role: .destructive) { remove() }
    }

    private func remove() {
        model.remove(row.city)
        // Nothing left to edit.
        if model.settings.cities.isEmpty { model.isEditing = false }
    }
}

/// A city that can be added: its name, its country and the time there now. The whole row is the button.
struct LuskoCityMatchRow: View {
    let city: LuskoCity
    let time: String
    let isPinned: Bool
    /// The one Return adds.
    var isFirst = false
    let add: () -> Void
    @State private var hovering = false

    private let words = LuskoTimeZonesStrings.current

    var body: some View {
        Button(action: add) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(city.name)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(isPinned ? LuskoTheme.muted : LuskoTheme.ink)
                    if let country = LuskoCityIndex.country(of: city, locale: Locale(identifier: LuskoLocale.language.rawValue)) {
                        Text(country).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 8)
                Text(time)
                    .font(.system(size: 12.5).monospacedDigit())
                    .foregroundStyle(LuskoTheme.muted)
                if isPinned {
                    LuskoTimeZonesTag(text: words.added)
                } else {
                    if isFirst {
                        Image(systemName: "return").font(.system(size: 11)).foregroundStyle(LuskoTheme.muted)
                    }
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LuskoTheme.accentInk)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(LuskoTheme.accentSoft))
                }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(RoundedRectangle(cornerRadius: LuskoTheme.cardRadius, style: .continuous)
                .fill(hovering && !isPinned ? LuskoTheme.well : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .luskoFocusRing(RoundedRectangle(cornerRadius: LuskoTheme.cardRadius, style: .continuous).inset(by: 3))
        .accessibilityLabel(isPinned ? "\(city.name), \(words.added)" : words.filled(words.addFormat, city.name))
        .accessibilityValue(time)
    }
}

// MARK: - Notes

/// One plain line with a symbol.
struct LuskoTimeZonesNotice: View {
    let symbol: String
    let text: String
    var color: Color = LuskoTheme.muted

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(color)
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 12.5))
                .foregroundStyle(LuskoTheme.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 2)
        .accessibilityElement(children: .combine)
    }
}

/// What the typed time was read as, and what is odd about it when a clock change makes it impossible or double.
struct LuskoTimeAskedView: View {
    @ObservedObject var model: LuskoTimeZonesModel

    private let words = LuskoTimeZonesStrings.current

    var body: some View {
        if let query = model.query {
            if let place = query.unknownPlace {
                LuskoTimeZonesNotice(symbol: "questionmark.circle", text: words.filled(words.unknownPlaceFormat, place))
            } else {
                content(query)
            }
        }
    }

    @ViewBuilder private func content(_ query: LuskoTimeQuery) -> some View {
        let city = query.city ?? model.here
        let zone = city.timeZone
        let format = model.format
        switch query.local {
        case .once(let date):
            Text(query.city == nil
                 ? String(format: words.askedHereFormat, format.time(date, in: zone), format.day(date, in: zone))
                 : String(format: words.askedFormat, format.time(date, in: zone), city.name, format.day(date, in: zone)))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(LuskoTheme.ink)
                .padding(.horizontal, 2)
        case .skipped(let next):
            let asked = words.clock(query.hour * 60 + query.minute, format: format)
            LuskoTimeZonesNotice(
                symbol: "exclamationmark.triangle",
                text: String(format: words.skippedFormat, asked, city.name, format.day(next, in: zone), format.time(next, in: zone)),
                color: LuskoTheme.warn)
        case .twice(let first, let second):
            VStack(alignment: .leading, spacing: 8) {
                LuskoTimeZonesNotice(
                    symbol: "exclamationmark.triangle",
                    text: String(format: words.twiceFormat, format.time(first, in: zone), city.name, format.day(first, in: zone)),
                    color: LuskoTheme.warn)
                HStack(spacing: 8) {
                    LuskoTimeZonesPill(title: words.filled(words.firstTimeFormat, LuskoClockTimes.offsetText(zone, at: first)),
                                       isSelected: !model.showsSecond) { model.showsSecond = false }
                    LuskoTimeZonesPill(title: words.filled(words.secondTimeFormat, LuskoClockTimes.offsetText(zone, at: second)),
                                       isSelected: model.showsSecond) { model.showsSecond = true }
                }
            }
        }
    }
}
