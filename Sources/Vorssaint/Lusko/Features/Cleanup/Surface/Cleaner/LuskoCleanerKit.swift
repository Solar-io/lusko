// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner's window, the parts every screen is built from: buttons, ticks, switches, choices, notes, tags, cards, bars.
// Each control is a real button with the theme's focus ring and a spoken label, so the keyboard and VoiceOver reach it.

import AppKit
import SwiftUI

// MARK: - Colours and words

enum LuskoCleanerInk {
    private static func shade(_ pick: @escaping @Sendable (LuskoCleanerShades) -> UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let rgb = pick(.of(LuskoThemeSelection.palette(dark: dark)))
            return NSColor(srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
                           blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
        })
    }

    static let used = shade(\.used)
    static let okFill = shade(\.okFill)
    static let okSoft = shade(\.okSoft)
    static let warnSoft = shade(\.warnSoft)
    static let badSoft = shade(\.badSoft)
    static let badFill = shade(\.badFill)
    static let ages = (0...3).map { step in shade { $0.ages[step] } }
    static let ageTexts = (0...3).map { step in shade { $0.ageTexts[step] } }
}

private struct LuskoCleanerTextKey: EnvironmentKey {
    static let defaultValue = LuskoCleanerText(.enUS)
}

private struct LuskoCleanerNarrowKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// The words, in the language the app speaks.
    var cleanerText: LuskoCleanerText {
        get { self[LuskoCleanerTextKey.self] }
        set { self[LuskoCleanerTextKey.self] = newValue }
    }

    /// The window is close to its smallest size, so columns get narrower and side notes move below.
    var cleanerNarrow: Bool {
        get { self[LuskoCleanerNarrowKey.self] }
        set { self[LuskoCleanerNarrowKey.self] = newValue }
    }
}

/// A sentence whose `**` parts are bold.
struct LuskoCleanerSentence: View {
    let sentence: String
    var weight = Font.Weight.semibold
    var boldInk = LuskoTheme.ink

    init(_ sentence: String, weight: Font.Weight = .semibold, boldInk: Color = LuskoTheme.ink) {
        self.sentence = sentence
        self.weight = weight
        self.boldInk = boldInk
    }

    var body: some View {
        LuskoCleanerText.bolded(sentence).reduce(Text(verbatim: "")) { text, run in
            text + (run.bold ? Text(verbatim: run.text).fontWeight(weight).foregroundColor(boldInk) : Text(verbatim: run.text))
        }
    }
}

/// A size as a headline: a light number with its unit beside it.
struct LuskoCleanerBigSize: View {
    let bytes: Int64
    var size: CGFloat = 54
    @Environment(\.cleanerText) private var text

    var body: some View {
        let parts = text.sizeParts(bytes)
        (Text(verbatim: parts.number).font(.system(size: size, weight: .light)).tracking(-size * 0.035)
            + Text(verbatim: "\u{a0}").font(.system(size: size * 0.3))
            + Text(verbatim: parts.unit).font(.system(size: size * 0.5, weight: .regular)).foregroundColor(LuskoTheme.ink2))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .foregroundStyle(LuskoTheme.ink)
            .accessibilityLabel(text.size(bytes))
    }
}

// MARK: - Icons

/// A symbol in the window's line weight. `broom` is drawn, because macOS has none.
struct LuskoCleanerIcon: View {
    let name: String
    var size: CGFloat = 18

    static let broom = "broom"

    var body: some View {
        Group {
            if name == Self.broom {
                LuskoCleanerBroom().stroke(style: StrokeStyle(lineWidth: size * 0.075, lineCap: .round, lineJoin: .round))
                    .frame(width: size, height: size)
            } else {
                Image(systemName: name).symbolRenderingMode(.monochrome).font(.system(size: size * 0.82, weight: .regular))
                    .frame(width: size * 1.1, height: size)
            }
        }
        .frame(width: size * 1.1)
        .accessibilityHidden(true)
    }
}

private struct LuskoCleanerBroom: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 24
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * scale, y: rect.minY + y * scale) }
        var path = Path()
        path.move(to: at(20.5, 3.5))
        path.addLine(to: at(13, 11))
        path.move(to: at(10, 9.2))
        path.addLine(to: at(14.8, 14))
        path.addLine(to: at(12.9, 18.9))
        path.addQuadCurve(to: at(10.9, 19.8), control: at(12.3, 20.3))
        path.addCurve(to: at(4.2, 13.1), control1: at(7.6, 18.3), control2: at(5.7, 16.4))
        path.addQuadCurve(to: at(5.1, 11.1), control: at(3.7, 11.7))
        path.closeSubpath()
        path.move(to: at(7.6, 13.9))
        path.addLine(to: at(5.7, 16))
        path.move(to: at(10.1, 16.4))
        path.addLine(to: at(8.4, 18.4))
        return path
    }
}

// MARK: - Buttons

struct LuskoCleanerButton: View {
    enum Kind { case plain, primary, danger }
    enum Size { case small, regular, large }

    let title: String
    var symbol: String?
    var kind = Kind.plain
    var size = Size.regular
    /// Takes the width it is given.
    var fills = false
    let action: () -> Void

    init(_ title: String, symbol: String? = nil, kind: Kind = .plain, size: Size = .regular, fills: Bool = false,
         action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.kind = kind
        self.size = size
        self.fills = fills
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let symbol { LuskoCleanerIcon(name: symbol, size: 17) }
                Text(verbatim: title).lineLimit(1).fixedSize()
            }
            .frame(maxWidth: fills ? .infinity : nil)
        }
        .buttonStyle(LuskoCleanerButtonStyle(kind: kind, size: size))
        .cleanerFocusRing(Capsule(style: .circular))
        .accessibilityLabel(title)
    }
}

private struct LuskoCleanerButtonStyle: ButtonStyle {
    let kind: LuskoCleanerButton.Kind
    let size: LuskoCleanerButton.Size
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovered = false

    private var metrics: (font: CGFloat, side: CGFloat, height: CGFloat) {
        switch size {
        case .small: return (13, 14, 34)
        case .regular: return (15, 22, 44)
        case .large: return (17, 34, 52)
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: metrics.font, weight: .semibold))
            .foregroundStyle(ink)
            .padding(.horizontal, metrics.side)
            .frame(minHeight: metrics.height)
            .background(Capsule(style: .circular).fill(ground))
            .overlay(Capsule(style: .circular).strokeBorder(kind == .plain ? LuskoTheme.line : .clear, lineWidth: 1))
            .brightness(kind != .plain && hovered && isEnabled ? 0.04 : 0)
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
            .contentShape(Capsule(style: .circular))
            .onHover { hovered = $0 }
            .animation(.easeOut(duration: 0.12), value: hovered)
    }

    private var ink: Color {
        switch kind {
        case .plain: return LuskoTheme.ink
        case .primary: return LuskoTheme.onAccent
        case .danger: return .white
        }
    }

    private var ground: Color {
        switch kind {
        case .plain: return hovered && isEnabled ? LuskoTheme.well : LuskoTheme.surface
        case .primary: return LuskoTheme.accent
        case .danger: return LuskoCleanerInk.badFill
        }
    }
}

/// A round button with only a symbol. `label` is spoken and shown on hover.
struct LuskoCleanerRound: View {
    let symbol: String
    let label: String
    var selected = false
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            LuskoCleanerIcon(name: symbol, size: 18)
                .foregroundStyle(selected ? LuskoTheme.accentInk : hovered ? LuskoTheme.ink : LuskoTheme.muted)
                .frame(width: 34, height: 34)
                .background(Circle().fill(selected ? LuskoTheme.accentSoft : hovered ? LuskoTheme.well : .clear))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .cleanerFocusRing(Circle())
        .onHover { hovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Text that acts: "See every file".
struct LuskoCleanerLink: View {
    let title: String
    var size: CGFloat = 14
    let action: () -> Void
    @State private var hovered = false

    init(_ title: String, size: CGFloat = 14, action: @escaping () -> Void) {
        self.title = title
        self.size = size
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(verbatim: title).font(.system(size: size, weight: .semibold)).underline(hovered)
                .foregroundStyle(LuskoTheme.accentInk).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cleanerFocusRing(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .onHover { hovered = $0 }
    }
}

// MARK: - Ticks and switches

/// The picture of a tick box, for rows and tiles that are themselves the button.
struct LuskoCleanerTick: View {
    let on: Bool
    /// Some of what it stands for is ticked.
    var mixed = false
    var side: CGFloat = 22
    var radius: CGFloat = 7
    var ground = LuskoTheme.surface
    var edge = LuskoTheme.line

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(on || mixed ? LuskoTheme.accent : ground)
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(on || mixed ? .clear : edge, lineWidth: 1.5))
            .overlay {
                Image(systemName: mixed ? "minus" : "checkmark").font(.system(size: side * 0.52, weight: .bold))
                    .foregroundStyle(LuskoTheme.onAccent).opacity(on || mixed ? 1 : 0)
            }
            .frame(width: side, height: side)
            .accessibilityHidden(true)
    }
}

struct LuskoCleanerCheckbox: View {
    let on: Bool
    var mixed = false
    let label: String
    let toggle: (Bool) -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button { toggle(!on) } label: {
            LuskoCleanerTick(on: on, mixed: mixed).opacity(isEnabled ? 1 : 0.4).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cleanerFocusRing(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .cleanerTickable(on, label: label, toggle: toggle)
    }
}

// MARK: - The keyboard

/// Scrolls to whatever has the keyboard's focus. A list draws only the rows on the screen, and Tab knows only what is
/// drawn, so without this Tab would leave a long list at its last visible row.
struct LuskoCleanerScrolling<Content: View>: View {
    var indicators = true
    @ViewBuilder let content: () -> Content
    @State private var reveal = LuskoCleanerReveal()

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: indicators) { content() }
                .environment(\.cleanerReveal, reveal)
                .onAppear { reveal.proxy = proxy }
        }
    }
}

final class LuskoCleanerReveal {
    fileprivate var proxy: ScrollViewProxy?
}

private struct LuskoCleanerRevealKey: EnvironmentKey {
    static let defaultValue: LuskoCleanerReveal? = nil
}

extension EnvironmentValues {
    fileprivate var cleanerReveal: LuskoCleanerReveal? {
        get { self[LuskoCleanerRevealKey.self] }
        set { self[LuskoCleanerRevealKey.self] = newValue }
    }
}

private struct LuskoCleanerRevealed: ViewModifier {
    @Environment(\.cleanerReveal) private var reveal
    @FocusState private var focused: Bool
    @Namespace private var place

    func body(content: Content) -> some View {
        content.focused($focused).id(place).onChange(of: focused) { _, now in
            // In the middle, so the rows on both sides are drawn.
            if now { reveal?.proxy?.scrollTo(place, anchor: UnitPoint(x: 0.5, y: 0.9)) }
        }
    }
}

extension View {
    /// The theme's focus ring, on something that scrolls into view when the keyboard gets to it.
    func cleanerFocusRing<S: InsettableShape>(_ shape: S) -> some View {
        luskoFocusRing(shape).modifier(LuskoCleanerRevealed())
    }
}

extension View {
    /// Read as a tick box: what it is, whether it is ticked, and a way to change it.
    func cleanerTickable(_ on: Bool, label: String, toggle: @escaping (Bool) -> Void) -> some View {
        accessibilityRepresentation { Toggle(label, isOn: Binding(get: { on }, set: toggle)) }
    }

    /// The accent outline of a card that is picked.
    func cleanerSelected(_ on: Bool, radius: CGFloat = LuskoTheme.cardRadius) -> some View {
        overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(LuskoTheme.accent, lineWidth: 2).opacity(on ? 1 : 0).allowsHitTesting(false))
    }

    func cleanerCard(fill: Color = LuskoTheme.surface) -> some View {
        luskoCardBackground(radius: LuskoTheme.cardRadius, fill: fill)
    }

    /// A heading VoiceOver can jump to.
    func cleanerHeading() -> some View { accessibilityAddTraits(.isHeader) }
}

struct LuskoCleanerSwitch: View {
    let on: Bool
    let label: String
    let toggle: (Bool) -> Void

    var body: some View {
        Button { toggle(!on) } label: {
            Capsule(style: .circular).fill(on ? LuskoTheme.accent : LuskoTheme.line)
                .frame(width: 46, height: 28)
                .overlay(alignment: on ? .trailing : .leading) {
                    Circle().fill(.white).shadow(color: .black.opacity(0.25), radius: 1, y: 1).frame(width: 22).padding(3)
                }
                .animation(.easeOut(duration: 0.15), value: on)
                .contentShape(Capsule(style: .circular))
        }
        .buttonStyle(.plain)
        .cleanerFocusRing(Capsule(style: .circular))
        .cleanerTickable(on, label: label, toggle: toggle)
    }
}

// MARK: - Choices

/// Two or three views of the same thing. The picked one is a raised pill, so it never competes with the main button.
struct LuskoCleanerSegments<Value: Hashable>: View {
    let options: [Value]
    let selection: Value
    let label: String
    var tall = false
    let title: (Value) -> String
    let pick: (Value) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { option in
                let on = option == selection
                Button { pick(option) } label: {
                    Text(verbatim: title(option))
                        .font(.system(size: 13.5, weight: on ? .semibold : .medium))
                        .foregroundStyle(on ? LuskoTheme.ink : LuskoTheme.ink2)
                        .lineLimit(1).fixedSize()
                        .padding(.horizontal, tall ? 20 : 14)
                        .frame(minHeight: tall ? 38 : 32)
                        .background(Capsule(style: .circular)
                            .fill(on ? (scheme == .dark ? LuskoTheme.line : LuskoTheme.surface) : .clear)
                            .shadow(color: LuskoTheme.cardShadow.opacity(on ? 0.16 : 0), radius: 1, y: 1))
                        .contentShape(Capsule(style: .circular))
                }
                .buttonStyle(.plain)
                .cleanerFocusRing(Capsule(style: .circular))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Capsule(style: .circular).fill(LuskoTheme.well))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// One of a short list, opened as a menu.
struct LuskoCleanerPick<Value: Hashable>: View {
    let options: [Value]
    let selection: Value
    let label: String
    let title: (Value) -> String
    let pick: (Value) -> Void

    var body: some View {
        Menu {
            ForEach(options, id: \.self) { option in
                Toggle(title(option), isOn: Binding(get: { option == selection }, set: { _ in pick(option) }))
            }
        } label: {
            HStack(spacing: 9) {
                Text(verbatim: title(selection)).font(.system(size: 14, weight: .semibold)).lineLimit(1).fixedSize()
                    .foregroundStyle(LuskoTheme.ink)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(LuskoTheme.muted)
            }
            .padding(.leading, 15).padding(.trailing, 12)
            .frame(minHeight: 40)
            .background(Capsule(style: .circular).fill(LuskoTheme.surface))
            .overlay(Capsule(style: .circular).strokeBorder(LuskoTheme.line, lineWidth: 1))
            .contentShape(Capsule(style: .circular))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .cleanerFocusRing(Capsule(style: .circular))
        .accessibilityLabel(label)
        .accessibilityValue(title(selection))
    }
}

/// Round-ended ticks for a handful of kinds.
struct LuskoCleanerChips<Value: Hashable>: View {
    let options: [Value]
    let selection: Set<Value>
    let title: (Value) -> String
    let change: (Set<Value>) -> Void

    var body: some View {
        LuskoCleanerFlow(spacing: 8) {
            ForEach(options, id: \.self) { option in
                let on = selection.contains(option)
                Button { change(on ? selection.subtracting([option]) : selection.union([option])) } label: {
                    HStack(spacing: 8) {
                        LuskoCleanerTick(on: on, side: 20, radius: 10)
                        Text(verbatim: title(option)).font(.system(size: 13.5, weight: .medium)).lineLimit(1).fixedSize()
                            .foregroundStyle(LuskoTheme.ink)
                    }
                    .padding(.leading, 9).padding(.trailing, 14)
                    .frame(minHeight: 38)
                    .background(Capsule(style: .circular).fill(on ? LuskoTheme.accentSoft : LuskoTheme.surface))
                    .overlay(Capsule(style: .circular).strokeBorder(on ? LuskoTheme.accent : LuskoTheme.line, lineWidth: 1))
                    .contentShape(Capsule(style: .circular))
                }
                .buttonStyle(.plain)
                .cleanerFocusRing(Capsule(style: .circular))
                .cleanerTickable(on, label: title(option)) { change($0 ? selection.union([option]) : selection.subtracting([option])) }
            }
        }
    }
}

/// Left to right, onto the next line when the width runs out.
struct LuskoCleanerFlow: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    private func rows(_ width: CGFloat, _ subviews: Subviews) -> [(frames: [CGRect], height: CGFloat)] {
        var rows: [(frames: [CGRect], height: CGFloat)] = [([], 0)]
        var x: CGFloat = 0
        for view in subviews {
            var size = view.sizeThatFits(.unspecified)
            if size.width > width { size = view.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if x > 0, x + size.width > width { rows.append(([], 0)); x = 0 }
            rows[rows.count - 1].frames.append(CGRect(origin: CGPoint(x: x, y: 0), size: size))
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
            x += size.width + spacing
        }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(proposal.width ?? .infinity, subviews)
        return CGSize(width: rows.compactMap { $0.frames.last?.maxX }.max() ?? 0,
                      height: rows.reduce(0) { $0 + $1.height } + lineSpacing * CGFloat(rows.count - 1))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        var index = 0
        for row in rows(bounds.width, subviews) {
            for frame in row.frames {
                subviews[index].place(at: CGPoint(x: bounds.minX + frame.minX, y: y + (row.height - frame.height) / 2),
                                      proposal: ProposedViewSize(frame.size))
                index += 1
            }
            y += row.height + lineSpacing
        }
    }
}

// MARK: - Words on the page

enum LuskoCleanerTone {
    case ok, warn, bad, muted

    var ink: Color {
        switch self {
        case .ok: return LuskoTheme.ok
        case .warn: return LuskoTheme.warn
        case .bad: return LuskoTheme.bad
        case .muted: return LuskoTheme.muted
        }
    }

    var soft: Color {
        switch self {
        case .ok: return LuskoCleanerInk.okSoft
        case .warn: return LuskoCleanerInk.warnSoft
        case .bad: return LuskoCleanerInk.badSoft
        case .muted: return LuskoTheme.sunk
        }
    }
}

/// A status in an outline: "SAFE".
struct LuskoCleanerTag: View {
    let title: String
    let tone: LuskoCleanerTone
    var help: String?

    var body: some View {
        Text(verbatim: title.uppercased()).font(.system(size: 11, weight: .semibold, design: .monospaced)).tracking(0.4)
            .foregroundStyle(tone.ink).lineLimit(1).fixedSize()
            .padding(.horizontal, 7).frame(height: 20)
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(tone.ink, lineWidth: 1))
            .help(help ?? "")
            .accessibilityLabel(title)
    }
}

/// Something to know before acting, with at most one button.
struct LuskoCleanerNote<Extra: View>: View {
    let symbol: String
    let sentence: String
    var tone = LuskoCleanerTone.muted
    @ViewBuilder let extra: () -> Extra

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 11) {
            LuskoCleanerIcon(name: symbol, size: 18).foregroundStyle(tone.ink).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
            LuskoCleanerSentence(sentence).font(.system(size: 14)).lineSpacing(2)
                .foregroundStyle(tone == .muted ? LuskoTheme.ink2 : LuskoTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            extra()
        }
        .padding(.horizontal, 15).padding(.vertical, 13)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tone.soft))
    }
}

extension LuskoCleanerNote where Extra == EmptyView {
    init(symbol: String, sentence: String, tone: LuskoCleanerTone = .muted) {
        self.init(symbol: symbol, sentence: sentence, tone: tone) { EmptyView() }
    }
}

/// The name of a group of rows, with its count beside it.
struct LuskoCleanerSection<Extra: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder let extra: () -> Extra

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: title).font(.system(size: 14, weight: .semibold)).foregroundStyle(LuskoTheme.ink).cleanerHeading()
            if let detail { Text(verbatim: detail).font(.system(size: 13)).foregroundStyle(LuskoTheme.muted).monospacedDigit() }
            Spacer(minLength: 8)
            extra()
        }
        .padding(.horizontal, 2)
    }
}

extension LuskoCleanerSection where Extra == EmptyView {
    init(title: String, detail: String? = nil) { self.init(title: title, detail: detail) { EmptyView() } }
}

struct LuskoCleanerFine: View {
    let line: String
    init(_ line: String) { self.line = line }

    var body: some View {
        Text(verbatim: line).font(.system(size: 13)).foregroundStyle(LuskoTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A file's kind, where there is no picture of it.
struct LuskoCleanerExtension: View {
    let name: String

    var body: some View {
        Text(verbatim: String((name as NSString).pathExtension.uppercased().prefix(4)))
            .font(.system(size: 10.5, weight: .bold)).foregroundStyle(LuskoTheme.ink2)
            .frame(width: 38, height: 38)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(LuskoTheme.sunk))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(LuskoTheme.hairline, lineWidth: 1))
            .accessibilityHidden(true)
    }
}

/// The round mark at the top of a result.
struct LuskoCleanerSeal: View {
    let symbol: String
    var tone = LuskoCleanerTone.ok
    var ground: Color?

    var body: some View {
        Image(systemName: symbol).font(.system(size: 28, weight: .medium)).foregroundStyle(tone.ink)
            .frame(width: 76, height: 76)
            .background(Circle().fill(ground ?? tone.soft))
            .accessibilityHidden(true)
    }
}

// MARK: - Bars

struct LuskoCleanerProgress: View {
    /// 0 to 1.
    let part: Double
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        GeometryReader { space in
            Capsule(style: .circular).fill(LuskoTheme.accent)
                .frame(width: max(12, space.size.width * min(1, max(0, part))))
                .animation(still ? nil : .easeOut(duration: 0.4), value: part)
        }
        .frame(height: 12)
        .background(Capsule(style: .circular).fill(LuskoTheme.well))
        .clipShape(Capsule(style: .circular))
        .accessibilityElement()
        .accessibilityValue(Text(min(1, max(0, part)), format: .percent.precision(.fractionLength(0))))
        .accessibilityAddTraits(.updatesFrequently)
    }
}

struct LuskoCleanerSpinner: View {
    var side: CGFloat = 18
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var turned = false

    var body: some View {
        Circle().stroke(LuskoTheme.hairline, lineWidth: 2.5)
            .overlay(Circle().trim(from: 0, to: 0.25).stroke(LuskoTheme.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(turned ? 360 : 0)))
            .frame(width: side, height: side)
            .onAppear {
                withAnimation(.linear(duration: still ? 2.4 : 0.8).repeatForever(autoreverses: false)) { turned = true }
            }
            .accessibilityHidden(true)
    }
}

/// A bar split into parts, each at least wide enough to see, with its key underneath.
struct LuskoCleanerMeter: View {
    struct Part: Identifiable {
        let id: String
        let bytes: Int64
        let fill: Color
        /// Free space is hatched, so it reads as empty.
        var hatched = false
        var key: String?
    }

    let parts: [Part]
    var height: CGFloat = 26
    let label: String
    @Environment(\.cleanerText) private var text

    var body: some View {
        let shown = parts.filter { $0.bytes > 0 }
        VStack(alignment: .leading, spacing: 12) {
            GeometryReader { space in
                let widths = Self.widths(shown.map(\.bytes), in: space.size.width - 2 * CGFloat(max(0, shown.count - 1)))
                HStack(spacing: 2) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, part in
                        Rectangle().fill(part.fill).overlay { if part.hatched { LuskoCleanerHatch() } }
                            .frame(width: widths[index])
                    }
                }
            }
            .frame(height: height)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityElement()
            .accessibilityLabel(label)
            LuskoCleanerFlow(spacing: 20, lineSpacing: 6) {
                ForEach(shown) { part in
                    HStack(spacing: 7) {
                        RoundedRectangle(cornerRadius: 3, style: .continuous).fill(part.fill)
                            .overlay { if part.hatched { LuskoCleanerHatch().clipShape(RoundedRectangle(cornerRadius: 3)) } }
                            .frame(width: 11, height: 11)
                        Text(verbatim: part.key ?? text.pair(part.id, text.size(part.bytes)))
                            .font(.system(size: 13)).foregroundStyle(LuskoTheme.ink2).monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    /// In proportion, but never thinner than 3 points; the biggest gives up what that takes.
    static func widths(_ bytes: [Int64], in width: CGFloat) -> [CGFloat] {
        let total = bytes.reduce(0, +)
        guard total > 0, width > 0 else { return bytes.map { _ in 0 } }
        var widths = bytes.map { max(3, width * CGFloat(Double($0) / Double(total))) }
        if let biggest = widths.indices.max(by: { widths[$0] < widths[$1] }) {
            widths[biggest] = max(3, widths[biggest] - (widths.reduce(0, +) - width))
        }
        return widths
    }
}

private struct LuskoCleanerHatch: View {
    var body: some View {
        Canvas { context, size in
            var lines = Path()
            for x in stride(from: -size.height, through: size.width, by: 9.9) {
                lines.move(to: CGPoint(x: x, y: size.height))
                lines.addLine(to: CGPoint(x: x + size.height, y: 0))
            }
            context.stroke(lines, with: .color(LuskoTheme.well), lineWidth: 2)
        }
    }
}

// MARK: - Pictures

/// A small picture of a photo or a screenshot, read off the main thread by a thread that may not download it.
struct LuskoCleanerPicture: View {
    let path: String?
    /// In pixels, on the longer side.
    var side = 640
    @State private var image: CGImage?

    private static let kept: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.countLimit = 400
        return cache
    }()

    var body: some View {
        Rectangle().fill(LuskoTheme.sunk)
            .overlay {
                if let image {
                    Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFill()
                } else {
                    Image(systemName: "photo").font(.system(size: 18)).foregroundStyle(LuskoTheme.muted)
                }
            }
            .clipped()
            .task(id: path) { image = await Self.load(path, side) }
            .accessibilityHidden(true)
    }

    private static func load(_ path: String?, _ side: Int) async -> CGImage? {
        guard let path else { return nil }
        let key = "\(side):\(path)" as NSString
        if let kept = kept.object(forKey: key) { return kept }
        let made: CGImage? = await withCheckedContinuation { done in
            Thread.detachNewThread {
                LuskoCleanupThreads.forbidDownloads()
                done.resume(returning: LuskoSimilarPhotos.thumbnail(path, side: side))
            }
        }
        if let made { Self.kept.setObject(made, forKey: key) }
        return made
    }
}
