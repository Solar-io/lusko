// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The pieces the Strike window's pages are made of (docs/lusko/WPW-WRITER.md §8), and the few the dropdown shares with them, so the two
// surfaces show a fix or a warning the same way. System controls on Lusko's warm palette (`LuskoTheme`); the only colour of its own is
// Strike's red, which belongs to the line. APP-ONLY.

import AppKit
import SwiftUI

enum LuskoWriterInk {
    private static func color(light: String, dark: String) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? nsColor(dark) : nsColor(light)
        })
    }

    private static func nsColor(_ hex: String) -> NSColor {
        let value = UInt32(hex.dropFirst(), radix: 16) ?? 0
        return NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                       blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    /// Lusko's one warm palette (`LuskoTheme`): readable at 11 pt on the window and on a group, light and dark.
    static let warning = LuskoTheme.warn
    static let positive = LuskoTheme.ok
    /// Strike's own red, which belongs to the line it draws in other apps.
    static let strike = color(light: LuskoWriterStrikeLine.redLight, dark: LuskoWriterStrikeLine.redDark)
    static let group = LuskoTheme.surface
    static let separator = LuskoTheme.line
    static let fill = LuskoTheme.well
}

extension Font {
    /// The window's small text, a size above `.caption`, which is 10 pt on the Mac.
    static let strikeCaption = Font.system(size: 11)
}

/// A page's scrolling column.
struct LuskoWriterPageColumn<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) { content() }
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A heading and what it heads.
struct LuskoWriterSection<Content: View, Accessory: View>: View {
    let title: String
    @ViewBuilder var accessory: () -> Accessory
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(title).fontWeight(.semibold)
                accessory()
            }
            .frame(minHeight: 22)
            .padding(.horizontal, 2)
            content()
        }
    }
}

extension LuskoWriterSection where Accessory == EmptyView {
    init(title: String, @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, accessory: { EmptyView() }, content: content)
    }
}

/// A rounded group of rows.
struct LuskoWriterGroup<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LuskoWriterInk.group, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(LuskoWriterInk.separator, lineWidth: 0.5))
    }
}

/// The hairline between two rows of a group.
struct LuskoWriterRowDivider: View {
    var body: some View { Divider().padding(.horizontal, 12) }
}

/// A title, an optional line under it, and the control at the end.
struct LuskoWriterRow<Trailing: View>: View {
    let title: String
    var detail: String? = nil
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fixedSize(horizontal: false, vertical: true)
                if let detail { LuskoWriterCaption(detail) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(minHeight: 38)
    }
}

struct LuskoWriterCaption: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.strikeCaption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

struct LuskoWriterWarningText: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.strikeCaption).foregroundStyle(LuskoWriterInk.warning).fixedSize(horizontal: false, vertical: true)
    }
}

struct LuskoWriterSwitch: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View { Toggle(title, isOn: $isOn).toggleStyle(.switch).labelsHidden() }
}

/// A label, a slider and its value, in the same three columns on every row.
struct LuskoWriterSliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let text: (Double) -> String

    var body: some View {
        HStack(spacing: 10) {
            Text(title).frame(width: 128, alignment: .leading)
            // No `step:` on the Slider, which would draw a tick for every step: 240 of them on Sweep. The value is rounded here instead.
            Slider(value: Binding(get: { value }, set: { value = (($0 - range.lowerBound) / step).rounded() * step + range.lowerBound }), in: range)
                .labelsHidden()
                .accessibilityLabel(title)
            Text(text(value)).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary).frame(width: 62, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(minHeight: 34)
    }
}

/// A small outlined word: the toolbar's status, the Access badge, Default.
struct LuskoWriterTag: View {
    let title: String
    var color: Color = .secondary

    var body: some View {
        Text(title)
            .font(.system(size: 10.5, weight: .semibold))
            .textCase(.uppercase)
            .kerning(0.4)
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6)
            .frame(height: 18)
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(color, lineWidth: 1))
    }
}

struct LuskoWriterStatusTag: View {
    let model: LuskoWriterPanelModel

    var body: some View {
        LuskoWriterTag(title: model.statusTitle, color: color).accessibilityLabel(model.headline)
    }

    private var color: Color {
        switch model.tone {
        case .on: return LuskoWriterInk.positive
        case .needsAccess: return LuskoWriterInk.warning
        case .paused, .off: return .secondary
        }
    }
}

extension LuskoWriterPanelModel.Tone {
    /// The state's symbol, the same in the dropdown and on the Overview.
    var symbol: String {
        switch self {
        case .on: return "text.badge.checkmark"
        case .paused: return "pause.circle"
        case .off: return "text.badge.xmark"
        case .needsAccess: return "exclamationmark.triangle"
        }
    }

    var tint: Color {
        switch self {
        case .on: return .accentColor
        case .paused, .off: return .secondary
        case .needsAccess: return LuskoWriterInk.warning
        }
    }
}

/// An app's real icon. A prefix rule stands for many apps, so it gets a dashed square instead.
struct LuskoWriterAppIcon: View {
    let pattern: String
    var size: CGFloat = 20

    var body: some View {
        if pattern.hasSuffix("*") {
            Image(systemName: "app.dashed").resizable().scaledToFit().foregroundStyle(.secondary).frame(width: size, height: size)
        } else {
            Image(nsImage: InstalledApps.icon(for: pattern)).resizable().frame(width: size, height: size)
        }
    }
}

/// The last fix, before and after: the changed word struck in the line as typed, bold in the line as fixed. Both in memory only.
struct LuskoWriterFixLines: View {
    let parts: LuskoWriterFixParts
    var labelWidth: CGFloat
    var labelFont: Font
    var textFont: Font

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            line(LuskoWriterStrings.panelBefore, before.foregroundColor(.secondary))
            line(LuskoWriterStrings.panelAfter, after)
        }
    }

    private func line(_ label: String, _ text: Text) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(label).font(labelFont).fontWeight(.semibold).foregroundStyle(.secondary).frame(width: labelWidth, alignment: .leading)
            text.font(textFont).lineLimit(2)
        }
    }

    private var before: Text {
        parts.before.reduce(Text("")) { line, run in
            line + (run.changed ? Text(run.text).strikethrough(true, color: LuskoWriterInk.strike.opacity(0.75)) : Text(run.text))
        }
    }

    private var after: Text {
        parts.after.reduce(Text("")) { line, run in
            line + (run.changed ? Text(run.text).fontWeight(.semibold) : Text(run.text))
        }
    }
}

/// The chip beside "Last fix".
struct LuskoWriterFixKindChip: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 10.5, weight: .semibold))
            .padding(.horizontal, 5)
            .frame(height: 16)
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(LuskoWriterInk.strike.opacity(0.48), lineWidth: 1))
    }
}

/// "Add to dictionary" for the words of the last fix: a button for one word, a menu for several, nothing when every word is stored.
struct LuskoWriterAddWordButton: View {
    @ObservedObject private var service = LuskoWriterService.shared
    let words: [String]

    var body: some View {
        if words.count == 1, let word = words.first {
            Button(LuskoWriterStrings.panelAddWord(word)) { service.addToDictionary(word) }.controlSize(.small)
        } else if words.count > 1 {
            Menu(LuskoWriterStrings.panelAddToDictionary) {
                ForEach(words, id: \.self) { word in
                    Button(LuskoWriterStrings.panelAddWord(word)) { service.addToDictionary(word) }
                }
            }
            .controlSize(.small)
            .fixedSize()
        }
    }
}

/// macOS's own autocorrect is on: what that means, with the way to turn it off.
struct LuskoWriterHostTypingCard: View {
    @ObservedObject private var service = LuskoWriterService.shared
    let card: LuskoWriterHostTyping.Card

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(LuskoWriterInk.warning)
                Text(card.headline).fontWeight(.semibold)
            }
            .font(.system(size: 12))
            LuskoWriterCaption(card.detail)
            LuskoWriterCaption(card.rows.joined(separator: " \u{00B7} "))
            HStack(spacing: 8) {
                Button(LuskoWriterStrings.hostKeyboardSettings) { service.openKeyboardSettings() }.controlSize(.small)
                Button(LuskoWriterStrings.appsDismiss) { service.dismissHostAutocorrectNotice() }.controlSize(.small)
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LuskoWriterInk.warning.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(LuskoWriterInk.warning.opacity(0.28), lineWidth: 0.5))
    }
}

/// Lays its children in lines, wrapping at the width it is given: the dictionary's word chips.
struct LuskoWriterFlowLayout: Layout {
    var spacing: CGFloat = 6

    private func lines(_ subviews: Subviews, width: CGFloat) -> [(indices: [Int], height: CGFloat)] {
        var lines: [(indices: [Int], height: CGFloat)] = []
        var used: CGFloat = 0
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if lines.isEmpty || used + size.width > width {
                lines.append((indices: [index], height: size.height))
                used = size.width + spacing
            } else {
                lines[lines.count - 1].indices.append(index)
                lines[lines.count - 1].height = max(lines[lines.count - 1].height, size.height)
                used += size.width + spacing
            }
        }
        return lines
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let all = lines(subviews, width: width)
        let height = all.reduce(0) { $0 + $1.height } + CGFloat(max(all.count - 1, 0)) * spacing
        return CGSize(width: proposal.width ?? all.map { line in
            line.indices.reduce(CGFloat(0)) { $0 + subviews[$1].sizeThatFits(.unspecified).width + spacing }
        }.max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in lines(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in line.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (line.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += line.height + spacing
        }
    }
}
