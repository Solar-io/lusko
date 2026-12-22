// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Time Zones: the pieces its panel and settings page are built from. APP-ONLY (Surface/), drawn from LuskoTheme only,
// so Tools/lusko-time-zones-render.sh compiles them as they ship.
//
// Everything that can be clicked is at least 32 points square, and rows are 44 or more. Colour never carries meaning
// alone: the working day has a sun, the night a moon, and both have words for VoiceOver and the tooltip.

import AppKit
import SwiftUI

// MARK: - Buttons

/// A bare symbol with a soft well under the pointer. 32 points square.
struct LuskoTimeZonesIconButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 32
    var tint: Color = LuskoTheme.ink2
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: LuskoTheme.rowRadius, style: .continuous)
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(shape.fill(hovering && isEnabled ? LuskoTheme.well : .clear))
                .contentShape(shape)
                .opacity(isEnabled ? 1 : 0.3)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .luskoFocusRing(shape)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// A rounded button with words: the suggestions, the start times, Now.
struct LuskoTimeZonesPill: View {
    let title: String
    var symbol: String?
    var isSelected = false
    var height: CGFloat = 34
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = Capsule(style: .continuous)
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).font(.system(size: 11, weight: .semibold)) }
                Text(title).font(.system(size: 12.5, weight: isSelected ? .semibold : .medium).monospacedDigit())
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? LuskoTheme.onAccent : LuskoTheme.ink)
            .padding(.horizontal, 13)
            .frame(height: height)
            .background(shape.fill(isSelected ? LuskoTheme.accent : (hovering ? LuskoTheme.well : LuskoTheme.surface)))
            .overlay(shape.strokeBorder(isSelected ? .clear : LuskoTheme.line, lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .luskoFocusRing(shape)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A short status in an outline: text and border in one colour, no fill.
struct LuskoTimeZonesTag: View {
    let text: String
    var color: Color = LuskoTheme.muted

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(color.opacity(0.6), lineWidth: 1))
            .fixedSize()
    }
}

/// Rounded buttons side by side, onto a new line where the next one does not fit.
struct LuskoPillFlow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let places = places(in: proposal.width ?? .infinity, subviews)
        return CGSize(width: places.map(\.maxX).max() ?? 0, height: places.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, place) in zip(subviews, places(in: bounds.width, subviews)) {
            subview.place(at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY), proposal: .unspecified)
        }
    }

    private func places(in width: CGFloat, _ subviews: Subviews) -> [CGRect] {
        var places: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { (x, y, rowHeight) = (0, y + rowHeight + spacing, 0) }
            places.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return places
    }
}

/// Words under a track: centred on their point, except the two ends, which stay inside it.
struct LuskoTrackLabel: View {
    let text: String
    /// Where along the track, 0 to 1.
    let share: CGFloat
    let width: CGFloat
    /// Where 0 and 1 are, inside `width`.
    var inset: CGFloat = 0

    var body: some View {
        let half: CGFloat = 40
        let isFirst = share <= 0.001, isLast = share >= 0.999
        Text(text)
            .font(.system(size: 10.5).monospacedDigit())
            .foregroundStyle(LuskoTheme.muted)
            .fixedSize()
            .frame(width: half * 2, alignment: isFirst ? .leading : (isLast ? .trailing : .center))
            .position(x: isFirst ? half : (isLast ? width - half : inset + (width - inset * 2) * share), y: 7)
    }
}

// MARK: - Day and night

/// Is it a good moment to call? A sun on amber in working hours, a plain sun outside them, a moon at night.
struct LuskoPhaseTile: View {
    let phase: LuskoClockHours.Phase

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(phase == .working ? LuskoTheme.accentInk : LuskoTheme.muted)
            .frame(width: 32, height: 32)
            .background(RoundedRectangle(cornerRadius: LuskoTheme.largeTileRadius, style: .continuous)
                .fill(phase == .working ? LuskoTheme.accentSoft : LuskoTheme.sunk))
            .help(LuskoTimeZonesStrings.current.phase(phase))
            .accessibilityHidden(true)
    }

    private var symbol: String {
        switch phase {
        case .working: return "sun.max.fill"
        case .awake: return "sun.horizon"
        case .night: return "moon.zzz"
        }
    }
}

// MARK: - The slider's hands

/// The part of a slider that listens: drag, scroll wheel, arrow keys and VoiceOver. It draws nothing; the view under it
/// does. An AppKit view because SwiftUI has no scroll wheel, and one place then answers for every way of moving it.
struct LuskoStepInput: NSViewRepresentable {
    let label: String
    let value: String
    /// Space at either end that belongs to the first and last position.
    var inset: CGFloat = 0
    var takesScroll = false
    /// Where along the track the pointer is, 0 to 1.
    let onDrag: (CGFloat) -> Void
    let onStep: (Int) -> Void
    var onFocus: (Bool) -> Void = { _ in }

    func makeNSView(context: Context) -> LuskoStepInputView { LuskoStepInputView() }

    func updateNSView(_ view: LuskoStepInputView, context: Context) {
        view.input = self
    }
}

final class LuskoStepInputView: NSView {
    var input: LuskoStepInput?
    private var scrolled: CGFloat = 0

    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func becomeFirstResponder() -> Bool {
        input?.onFocus(true)
        return true
    }

    override func resignFirstResponder() -> Bool {
        input?.onFocus(false)
        return true
    }

    override func mouseDown(with event: NSEvent) { drag(event) }
    override func mouseDragged(with event: NSEvent) { drag(event) }

    private func drag(_ event: NSEvent) {
        guard let input else { return }
        let width = bounds.width - input.inset * 2
        guard width > 0 else { return }
        let x = convert(event.locationInWindow, from: nil).x - input.inset
        input.onDrag(min(max(x / width, 0), 1))
    }

    override func scrollWheel(with event: NSEvent) {
        guard let input, input.takesScroll else { return super.scrollWheel(with: event) }
        let sideways = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
        let moved = sideways ? event.scrollingDeltaX : event.scrollingDeltaY
        guard event.hasPreciseScrollingDeltas else {
            // A wheel: one notch, one step, however fast it was turned.
            if moved != 0 { input.onStep(moved > 0 ? 1 : -1) }
            return
        }
        if event.phase == .began { scrolled = 0 }
        scrolled += moved
        let pointsPerStep: CGFloat = 6
        let steps = Int(scrolled / pointsPerStep)
        if steps != 0 {
            scrolled -= CGFloat(steps) * pointsPerStep
            input.onStep(steps)
        }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123, 125: input?.onStep(-1)
        case 124, 126: input?.onStep(1)
        default: super.keyDown(with: event)
        }
    }

    // MARK: VoiceOver

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .slider }
    override func accessibilityLabel() -> String? { input?.label }
    override func accessibilityValue() -> Any? { input?.value }

    override func accessibilityPerformIncrement() -> Bool {
        input?.onStep(1)
        return true
    }

    override func accessibilityPerformDecrement() -> Bool {
        input?.onStep(-1)
        return true
    }
}

// MARK: - The slider under the clocks

/// A day back to a day ahead, in quarter hours, with now in the middle. The fill runs from now to the knob, so how far
/// and which way is plain at a glance.
struct LuskoScrubDock: View {
    @ObservedObject var model: LuskoTimeZonesModel
    @State private var isFocused = false

    private let words = LuskoTimeZonesStrings.current
    private let inset: CGFloat = 11

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(position)
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(LuskoTheme.ink)
                Spacer(minLength: 8)
                LuskoTimeZonesPill(title: words.now, symbol: "arrow.uturn.backward", height: 30) { model.backToNow() }
                    .help(words.backToNow)
                    .accessibilityLabel(words.backToNow)
                    // Kept in place while hidden, so the slider does not jump under the pointer.
                    .opacity(model.isNow ? 0 : 1)
                    .disabled(model.isNow)
                    .accessibilityHidden(model.isNow)
            }
            track
            GeometryReader { geometry in
                ForEach([-24, -12, 0, 12, 24], id: \.self) { hours in
                    LuskoTrackLabel(text: hours == 0 ? middle : (hours > 0 ? "+" : "\u{2212}") + "\(abs(hours)) h",
                                    share: CGFloat(hours) / 48 + 0.5, width: geometry.size.width, inset: inset)
                }
            }
            .frame(height: 14)
            .accessibilityHidden(true)
        }
    }

    /// "Now", "5 h later", or that the clocks are on a time from the field, which the slider then counts from.
    private var position: String {
        model.askedMoment != nil && model.scrubMinutes == 0 ? words.typedTime : words.scrub(minutes: model.scrubMinutes)
    }

    /// The middle of the slider: now, or the typed time in its own city.
    private var middle: String {
        model.askedMoment.map { model.format.time($0, in: model.query?.city?.timeZone ?? model.home) } ?? words.now
    }

    private var fraction: CGFloat {
        CGFloat(model.scrubMinutes) / CGFloat(LuskoTimeZonesModel.scrubLimit * 2) + 0.5
    }

    private var track: some View {
        GeometryReader { geometry in
            let width = geometry.size.width - inset * 2
            let middle = inset + width / 2
            let knob = inset + width * fraction
            let y = geometry.size.height / 2
            ZStack(alignment: .topLeading) {
                Capsule().fill(LuskoTheme.well)
                    .overlay(Capsule().strokeBorder(LuskoTheme.line, lineWidth: 1))
                    .frame(width: geometry.size.width, height: 8)
                    .position(x: geometry.size.width / 2, y: y)
                Capsule().fill(LuskoTheme.accent)
                    .frame(width: abs(knob - middle), height: 8)
                    .position(x: (knob + middle) / 2, y: y)
                ForEach(1..<8, id: \.self) { index in
                    Capsule().fill(LuskoTheme.line)
                        .frame(width: index == 4 ? 2 : 1, height: index == 4 ? 18 : 12)
                        .position(x: inset + width * CGFloat(index) / 8, y: y)
                }
                Circle().fill(LuskoTheme.accent)
                    .overlay(Circle().strokeBorder(LuskoTheme.surface, lineWidth: 2.5))
                    .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                    .frame(width: 22, height: 22)
                    .overlay(Circle().stroke(LuskoTheme.accent, lineWidth: 2).padding(-3).opacity(isFocused ? 1 : 0))
                    .position(x: knob, y: y)
            }
        }
        .frame(height: 36)
        .overlay(LuskoStepInput(
            label: words.slider,
            value: position,
            inset: inset,
            takesScroll: true,
            onDrag: { model.scrub(to: Int((($0 * 2 - 1) * CGFloat(LuskoTimeZonesModel.scrubLimit)).rounded())) },
            onStep: { model.scrub(bySteps: $0) },
            onFocus: { focused in DispatchQueue.main.async { isFocused = focused } }))
    }
}
