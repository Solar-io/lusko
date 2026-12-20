// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The pieces System Monitor's card wall is built from (docs/design/apps, option A): a card with a small title, a
// big light number, a history drawn as a row of coloured bars over empty columns, pills, a legend, an outline
// status tag and the "using the most" list. APP-ONLY. Every colour is a `LuskoTheme` token; the four chart colours
// are its series.

import AppKit
import SwiftUI

// MARK: - Card

/// One card of the wall: a small muted title with its glyph, an optional note on the right, then the content.
struct LuskoWallCard<Content: View, Trailing: View>: View {
    let title: String
    let symbol: String
    var minHeight: CGFloat = 0
    @ViewBuilder let trailing: () -> Trailing
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(.system(size: 11.5, weight: .medium))
                    .frame(width: 15)
                    .accessibilityHidden(true)
                Text(title)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                trailing()
            }
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(LuskoTheme.muted)
            content()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, minHeight: minHeight, maxHeight: .infinity, alignment: .topLeading)
        .luskoCardBackground()
        .accessibilityElement(children: .contain)
    }
}

extension LuskoWallCard where Trailing == EmptyView {
    init(title: String, symbol: String, minHeight: CGFloat = 0, @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, symbol: symbol, minHeight: minHeight, trailing: { EmptyView() }, content: content)
    }
}

/// The note on a card's right: "Peak 58%".
struct LuskoMonitorNote: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(LuskoTheme.muted)
            .monospacedDigit()
            .lineLimit(1)
    }
}

// MARK: - Numbers

/// The big number: large and light, the unit small beside it.
struct LuskoMonitorKPI: View {
    let value: String
    var unit: String = ""
    var size: CGFloat = 40

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(value)
                .font(.system(size: size, weight: .light))
                .tracking(-size * 0.02)
            if !unit.isEmpty {
                Text(unit)
                    .font(.system(size: size * 0.45, weight: .regular))
                    .foregroundStyle(LuskoTheme.ink2)
            }
        }
        .monospacedDigit()
        .foregroundStyle(LuskoTheme.ink)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .padding(.top, 6)
        .accessibilityElement(children: .combine)
    }
}

/// The line under a big number: "19.5 of 32 GB".
struct LuskoMonitorSub: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 12.5))
            .foregroundStyle(LuskoTheme.ink2)
            .monospacedDigit()
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 2)
    }
}

/// A small fact in a well: "Range Normal".
struct LuskoMonitorPill: View {
    var symbol: String? = nil
    let label: String
    let value: String
    var valueFirst = false

    var body: some View {
        HStack(spacing: 5) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 10.5, weight: .semibold)).accessibilityHidden(true)
            }
            if valueFirst {
                Text(value).foregroundStyle(LuskoTheme.ink).fontWeight(.semibold)
                Text(label)
            } else {
                Text(label)
                Text(value).foregroundStyle(LuskoTheme.ink).fontWeight(.semibold)
            }
        }
        .font(.system(size: 12))
        .monospacedDigit()
        .foregroundStyle(LuskoTheme.muted)
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(LuskoTheme.well))
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

/// A colour key: a small square and its words.
struct LuskoMonitorLegend: View {
    let items: [(color: Color, text: String)]

    var body: some View {
        HStack(spacing: 14) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(item.color)
                        .frame(width: 9, height: 9)
                        .accessibilityHidden(true)
                    Text(item.text)
                }
            }
        }
        .font(.system(size: 11.5))
        .foregroundStyle(LuskoTheme.ink2)
        .monospacedDigit()
        .lineLimit(1)
    }
}

/// the maintainer's status tag: short capitals in a thin coloured outline, the colour on the text and border only.
struct LuskoStatusTag: View {
    enum Tone { case ok, warn, bad, muted }
    let text: String
    let tone: Tone

    var body: some View {
        let color: Color = {
            switch tone {
            case .ok: return LuskoTheme.ok
            case .warn: return LuskoTheme.warn
            case .bad: return LuskoTheme.bad
            case .muted: return LuskoTheme.muted
            }
        }()
        Text(text.uppercased())
            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
            .tracking(0.6)
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .frame(height: 18)
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(color, lineWidth: 1))
            .fixedSize()
    }
}

// MARK: - Bar history

/// A history as a row of bars, each over its empty column, newest on the right. `slots` columns are always
/// drawn, so a young history fills from the right rather than stretching. `stacked` sits on top of `values`.
struct LuskoBarHistory: View {
    let values: [Double]
    var stacked: [Double]? = nil
    var slots: Int
    var maxValue: Double
    var color: Color = LuskoTheme.seriesAmber
    var stackColor: Color = LuskoTheme.seriesCoral
    var gap: CGFloat = 3
    var radius: CGFloat = 2
    var height: CGFloat = 46

    var body: some View {
        Canvas { context, size in
            let count = max(1, slots)
            let width = max(1, (size.width - gap * CGFloat(count - 1)) / CGFloat(count))
            let r = min(radius, width / 2)
            let scale = maxValue > 0 ? maxValue : 1
            let offset = count - min(values.count, count)
            let shown = Array(values.suffix(count))
            let stack = stacked.map { Array($0.suffix(shown.count)) }
            for slot in 0..<count {
                let x = CGFloat(slot) * (width + gap)
                context.fill(Path(roundedRect: CGRect(x: x, y: 0, width: width, height: size.height), cornerRadius: r),
                             with: .color(LuskoTheme.chartTrack))
                let index = slot - offset
                guard index >= 0, index < shown.count else { continue }
                let base = max(0, shown[index])
                var h = max(1.5, size.height * CGFloat(min(base, scale) / scale))
                var top = size.height - h
                context.fill(Path(roundedRect: CGRect(x: x, y: top, width: width, height: h), cornerRadius: r),
                             with: .color(color))
                if let stack, index < stack.count, stack[index] > 0 {
                    h = size.height * CGFloat(min(stack[index], scale) / scale)
                    guard h >= 1 else { continue }
                    top = max(0, top - 1 - h)
                    context.fill(Path(roundedRect: CGRect(x: x, y: top, width: width, height: h), cornerRadius: r),
                                 with: .color(stackColor))
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Two histories against one axis: the first above the line, the second below it (download and upload, read and
/// write).
struct LuskoMirrorHistory: View {
    let above: [Double]
    let below: [Double]
    var slots: Int
    var aboveMax: Double
    var belowMax: Double
    var aboveColor: Color = LuskoTheme.seriesTeal
    var belowColor: Color = LuskoTheme.seriesAmber
    var height: CGFloat = 150

    var body: some View {
        Canvas { context, size in
            let count = max(1, slots)
            let gap: CGFloat = 2.5
            let width = max(1, (size.width - gap * CGFloat(count - 1)) / CGFloat(count))
            let r = min(2, width / 2)
            let mid = size.height * 0.66
            let topSpace = mid - 2
            let bottomSpace = size.height - mid - 2
            func draw(_ values: [Double], _ maxValue: Double, _ color: Color, up: Bool) {
                let shown = Array(values.suffix(count))
                let offset = count - shown.count
                for (index, value) in shown.enumerated() {
                    let x = CGFloat(index + offset) * (width + gap)
                    let space = up ? topSpace : bottomSpace
                    let h = max(1.5, space * CGFloat(min(max(0, value), maxValue) / max(maxValue, 1)))
                    let rect = up ? CGRect(x: x, y: mid - 2 - h, width: width, height: h)
                        : CGRect(x: x, y: mid + 2, width: width, height: h)
                    context.fill(Path(roundedRect: rect, cornerRadius: r), with: .color(color))
                }
            }
            for slot in 0..<count {
                let x = CGFloat(slot) * (width + gap)
                context.fill(Path(roundedRect: CGRect(x: x, y: 0, width: width, height: topSpace), cornerRadius: r),
                             with: .color(LuskoTheme.chartTrack))
                context.fill(Path(roundedRect: CGRect(x: x, y: mid + 2, width: width, height: bottomSpace), cornerRadius: r),
                             with: .color(LuskoTheme.chartTrack))
            }
            draw(above, aboveMax, aboveColor, up: true)
            draw(below, belowMax, belowColor, up: false)
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// A horizontal meter: a coloured fill over a strong track.
struct LuskoMeter: View {
    let fraction: Double
    var color: Color = LuskoTheme.seriesAmber
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule(style: .continuous).fill(LuskoTheme.chartTrackStrong)
                Capsule(style: .continuous).fill(color)
                    .frame(width: max(fraction > 0 ? height : 0, proxy.size.width * CGFloat(min(1, max(0, fraction)))))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Several parts of one whole on one bar, each in its colour, the rest left as track.
struct LuskoSplitMeter: View {
    let parts: [(fraction: Double, color: Color)]
    var height: CGFloat = 12

    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: 2) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                    if part.fraction > 0.002 {
                        Rectangle().fill(part.color)
                            .frame(width: max(2, proxy.size.width * CGFloat(min(1, part.fraction))))
                    }
                }
                Spacer(minLength: 0)
            }
            .background(LuskoTheme.chartTrackStrong)
            .clipShape(RoundedRectangle(cornerRadius: height / 2.5, style: .continuous))
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// A ring: how much of a whole, with the track for the rest.
struct LuskoRing: View {
    let fraction: Double
    var color: Color = LuskoTheme.seriesBlue
    var size: CGFloat = 84
    var stroke: CGFloat = 12

    var body: some View {
        ZStack {
            Circle().stroke(LuskoTheme.chartTrackStrong, lineWidth: stroke)
            Circle()
                .trim(from: 0, to: CGFloat(min(1, max(0, fraction))))
                .stroke(color, style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(stroke / 2)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Apps using the most

/// One row per app: its icon, its name, a bar against the top row, the value.
struct LuskoTopUsageList: View {
    let rows: [ProcessUsage]
    let loading: Bool
    var limit = 4
    var color: Color = LuskoTheme.seriesAmber
    /// The bar's full width: the largest value, or a fixed scale (100 for percentages).
    var scale: Double? = nil
    let value: (ProcessUsage) -> String
    var empty = "Nothing is using much right now."

    var body: some View {
        let shown = Array(rows.prefix(limit))
        let top = scale ?? max(shown.map(\.value).max() ?? 1, 0.0001)
        VStack(alignment: .leading, spacing: 8) {
            if shown.isEmpty {
                Text(loading ? "Measuring." : empty)
                    .font(.system(size: 12.5))
                    .foregroundStyle(LuskoTheme.muted)
                    .padding(.top, 4)
            }
            ForEach(shown) { row in
                HStack(spacing: 10) {
                    LuskoProcessGlyph(pid: row.pid)
                    Text(row.name)
                        .font(.system(size: 12.5))
                        .foregroundStyle(LuskoTheme.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(width: 130, alignment: .leading)
                    LuskoMeter(fraction: row.value / top, color: color, height: 7)
                    Text(value(row))
                        .font(.system(size: 12.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(LuskoTheme.ink)
                        .lineLimit(1)
                        .frame(minWidth: 54, alignment: .trailing)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(row.name), \(value(row))")
            }
        }
        .padding(.top, 10)
    }
}

/// An app's own icon for a pid, or a plain glyph for a process with no app.
struct LuskoProcessGlyph: View {
    let pid: pid_t
    var size: CGFloat = 20

    var body: some View {
        Group {
            if let icon = LuskoMonitorLive.icon(for: pid) {
                Image(nsImage: icon).resizable().interpolation(.high)
            } else {
                Image(systemName: "gearshape")
                    .font(.system(size: size * 0.55, weight: .medium))
                    .foregroundStyle(LuskoTheme.muted)
                    .frame(width: size, height: size)
                    .background(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).fill(LuskoTheme.well))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Tabs in the title bar

/// The six tabs as one pill segment: a glyph and a word each, the selected tab raised on the track. Narrower windows
/// drop the glyphs, then the words (`LuskoMonitorTabStyle`).
struct LuskoMonitorTabBar: View {
    let tabs: [LuskoMonitorTab]
    let selection: LuskoMonitorTab
    var style: LuskoMonitorTabStyle = .full
    let select: (LuskoMonitorTab) -> Void
    @FocusState private var focused: LuskoMonitorTab?

    var body: some View {
        let glyphs = style != .words
        let words = style != .glyphs
        HStack(spacing: 2) {
            ForEach(tabs) { tab in
                let isOn = tab == selection
                Button { select(tab) } label: {
                    HStack(spacing: 6) {
                        if glyphs {
                            Image(systemName: tab.symbolName)
                                .font(.system(size: 11, weight: .medium))
                                .accessibilityHidden(true)
                        }
                        if words { Text(tab.title).lineLimit(1) }
                    }
                    .font(.system(size: 12.5, weight: isOn ? .semibold : .medium))
                    .foregroundStyle(isOn ? LuskoTheme.ink : LuskoTheme.ink2)
                    .padding(.horizontal, words ? 13 : 10)
                    .frame(height: 28)
                    .background {
                        if isOn {
                            Capsule(style: .continuous)
                                .fill(LuskoTheme.surface)
                                .shadow(color: LuskoTheme.cardShadow.opacity(0.18), radius: 1.5, y: 1)
                                .overlay(Capsule(style: .continuous)
                                    .strokeBorder(focused == tab ? LuskoTheme.line : LuskoTheme.hairline,
                                                  lineWidth: 1))
                        } else if focused == tab {
                            Capsule(style: .continuous).fill(LuskoTheme.surface.opacity(0.55))
                        }
                    }
                    .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                // Keyboard focus lifts the tab in the theme's own colours, not the system's blue ring.
                .focused($focused, equals: tab)
                .focusEffectDisabled()
                .fixedSize()
                // A word needs no tooltip; a glyph alone does.
                .help(words ? "" : tab.title)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(isOn ? [.isSelected, .isButton] : .isButton)
                .accessibilityIdentifier("monitor.tab.\(tab.rawValue)")
            }
        }
        .padding(3)
        .background(Capsule(style: .continuous).fill(LuskoTheme.well))
        .fixedSize()
    }
}
