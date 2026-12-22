// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The small controls the Inbox and Rules boards share (docs/lusko/filer-design/Main.dc.html, Rules.dc.html: `.seg`, `.chip`, `.tag`, `.lnk`, `.sw`, the
// checkbox, the certainty rail, the file tile). APP-ONLY. Sizes and tokens are the boards'. A row is drawn thousands of times, so everything a row
// uses here is a plain shape: no AppKit control, no state it does not need.

import AppKit
import SwiftUI

// MARK: - type

extension View {
    /// CSS's `line-height` for system text: `height` a line, however many lines, with the extra split above and below as a browser splits it. Everything
    /// on the boards is set this way, so a screen built on SwiftUI's natural line drifts a point a block.
    func filerLines(_ height: CGFloat, size: CGFloat) -> some View {
        let extra = max(0, height - (FilerType.natural[size] ?? FilerType.line(size)))
        return lineSpacing(extra).padding(.vertical, extra / 2)
    }
}

/// The system font's own line height at the sizes the boards use. Asked once: a list asks for it on every row it draws.
private enum FilerType {
    static func line(_ size: CGFloat) -> CGFloat { NSLayoutManager().defaultLineHeight(for: .systemFont(ofSize: size)) }
    static let natural: [CGFloat: CGFloat] = Dictionary(uniqueKeysWithValues: [11, 12, 12.5, 13].map { ($0, line($0)) })
}

// MARK: - segmented control

/// The board's `.seg`: a capsule of choices, the chosen one on a card.
struct FilerSegmented<Value: Equatable>: View {
    struct Item {
        var value: Value
        var label: String
        var enabled = true
        /// Trash's red, with its bin.
        var isDanger = false
        var identifier: String
        var help: String?
    }

    let items: [Item]
    let selected: Value?
    let label: String
    var pad: CGFloat = 11
    let pick: (Value) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                Segment(item: item, chosen: item.value == selected, pad: pad) { pick(item.value) }
            }
        }
        .padding(2)
        .background(Capsule().fill(FilerTheme.ctl))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    private struct Segment: View {
        let item: Item
        let chosen: Bool
        let pad: CGFloat
        let action: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                HStack(spacing: 4) {
                    if item.isDanger { Image(systemName: "trash").font(.system(size: 10)) }
                    Text(item.label).font(.system(size: 12, weight: .medium)).lineLimit(1)
                }
                .foregroundStyle(item.isDanger ? FilerTheme.dngt : (chosen ? FilerTheme.t1 : FilerTheme.t2))
                .padding(.horizontal, pad)
                .frame(height: 24)
                .background {
                    if chosen {
                        Capsule().fill(FilerTheme.card)
                            .overlay(Capsule().strokeBorder(FilerTheme.line, lineWidth: 0.5))
                            .shadow(color: .black.opacity(0.1), radius: 1, y: 1)
                    } else if hovering {
                        Capsule().fill(FilerTheme.hov)
                    }
                }
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!item.enabled)
            .opacity(item.enabled ? 1 : 0.45)
            .onHover { hovering = $0 && item.enabled }
            .help(item.help ?? "")
            .accessibilityAddTraits(chosen ? .isSelected : [])
            .accessibilityIdentifier(item.identifier)
        }
    }
}

// MARK: - checkbox and switch

struct FilerCheckbox: View {
    let on: Bool
    let label: String
    var identifier: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(on ? FilerTheme.acc : FilerTheme.card)
                RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(on ? FilerTheme.acc : FilerTheme.t3.opacity(0.75), lineWidth: 1)
                if on { FilerTick().stroke(FilerTheme.onAcc, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)).frame(width: 9, height: 8) }
            }
            .frame(width: 14, height: 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(on ? LuskoToolWords.text("On") : LuskoToolWords.text("Off"))
        .accessibilityAddTraits(.isToggle)
        .accessibilityIdentifier(identifier ?? "")
    }
}

private struct FilerTick: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY + 0.3))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        return path
    }
}

/// The board's `.sw`: 28 by 16.
struct FilerSwitch: View {
    let on: Bool
    let label: String
    var identifier: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Capsule()
                .fill(on ? FilerTheme.acc : FilerTheme.off)
                .frame(width: 28, height: 16)
                .overlay(alignment: on ? .trailing : .leading) {
                    Circle().fill(.white).frame(width: 12, height: 12).shadow(color: .black.opacity(0.45), radius: 0.5).padding(2)
                }
                .animation(.easeOut(duration: 0.14), value: on)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(on ? LuskoToolWords.text("On") : LuskoToolWords.text("Off"))
        .accessibilityAddTraits(.isToggle)
        .accessibilityIdentifier(identifier ?? "")
    }
}

// MARK: - words in a shape

/// The board's `.lnk`.
struct FilerLinkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Link(configuration: configuration) }

    private struct Link: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var enabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(enabled ? FilerTheme.acct : FilerTheme.t3)
                .underline(hovering && enabled)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

/// The board's `.chip`: a folder, on its background or, for an example name, in an outline.
struct FilerChip: View {
    var symbol: String?
    let text: String
    var outlined = false
    var dimmed = false
    var hovering = false
    /// Takes the width it is given, for a chip that stands alone in a pane.
    var wide = false

    var body: some View {
        HStack(spacing: 5) {
            if let symbol { Image(systemName: symbol).font(.system(size: 11)).frame(width: 13) }
            // The end of a path is the part that says where; the start of an example name is the part that shows its style.
            Text(text).font(.system(size: 12)).lineLimit(1).truncationMode(outlined ? .tail : .head)
            if wide { Spacer(minLength: 0) }
        }
        .foregroundStyle(dimmed || outlined ? FilerTheme.t2 : FilerTheme.t1)
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background {
            if outlined {
                RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(FilerTheme.line, lineWidth: 1)
            } else {
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(hovering ? FilerTheme.ctl2 : FilerTheme.ctl)
            }
        }
    }
}

/// The board's `.tag` ("New folder").
struct FilerTag: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(FilerTheme.t2)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 5)
            .frame(height: 15)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(FilerTheme.ctl))
    }
}

/// A refused edit or a problem, said where it happened. The sign is there so the color is not the only thing saying it.
struct FilerInlineNotice: View {
    let text: String
    var identifier: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10))
            Text(text).font(.system(size: 12)).filerLines(16, size: 12).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(FilerTheme.warn)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier ?? "")
    }
}

// MARK: - certainty and the file tile

/// The rail: 10 by 16 (the board's inline svg). A word always stands beside it.
struct FilerCertaintyMark: View {
    let certainty: FilerCertainty

    var body: some View {
        let color = certainty.warns ? FilerTheme.warn : FilerTheme.t2
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 0.75).fill(color.opacity(0.32)).frame(width: 1.5, height: 14).offset(y: 1)
            switch certainty.cap {
            case .top: cap(color, y: 1, hollow: false)
            case .middle: cap(color, y: 6, hollow: false)
            case .bottomHollow: cap(color, y: 11, hollow: true)
            case .none: EmptyView()
            }
        }
        .frame(width: 10, height: 16, alignment: .top)
        .accessibilityHidden(true)
    }

    private func cap(_ color: Color, y: CGFloat, hollow: Bool) -> some View {
        RoundedRectangle(cornerRadius: 1.3)
            .fill(hollow ? FilerTheme.win : color)
            .overlay(RoundedRectangle(cornerRadius: 1.3).stroke(color, lineWidth: 1))
            .frame(width: 8, height: 4)
            .offset(y: y)
    }
}

/// A status as an outline tag: short uppercase words in a thin border, the colour on the text and the border only (solar.io's style guide, §6).
struct FilerOutlineTag: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
            .tracking(0.5)
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .frame(height: 18)
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(color, lineWidth: 1))
            .accessibilityLabel(text)
    }
}

extension FilerCertainty {
    /// The colour of this certainty's tag: Sure is good, Fairly sure is a guess to check, and the rest need a look.
    var tagColor: Color {
        switch self {
        case .sure: return FilerTheme.ok
        case .fair: return FilerTheme.warn
        case .unsure, .unread, .none: return FilerTheme.bad
        case .proposed: return FilerTheme.t3
        }
    }
}

/// The mark and the word (the board's `.cert`).
struct FilerCertaintyLabel: View {
    let certainty: FilerCertainty

    var body: some View {
        HStack(spacing: 6) {
            FilerCertaintyMark(certainty: certainty)
            Text(certainty.word)
                .font(.system(size: 12, weight: certainty.warns ? .semibold : .regular))
                .foregroundStyle(certainty.warns ? FilerTheme.warn : FilerTheme.t2)
                .lineLimit(1)
                .fixedSize()
        }
        .frame(height: 17)
    }
}

/// The board's `.thumb`: paper with ruled lines and the type at the foot, or a picture for a picture. Drawn, not rendered: a row must not touch the file.
struct FilerFileTile: View {
    let ext: String

    private var label: String { ext.isEmpty ? LuskoToolWords.text("FILE") : ext == "NOTE" ? LuskoToolWords.text("NOTE") : String(ext.prefix(4)) }

    var body: some View {
        let picture = FilerInboxLook.isPicture(ext: ext)
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(picture ? FilerTheme.ctl2 : FilerTheme.card)
            if picture {
                RoundedRectangle(cornerRadius: 1.5).fill(FilerTheme.card).frame(width: 20, height: 16).frame(maxHeight: .infinity, alignment: .top).padding(.top, 5)
            } else {
                FilerRuledLines().fill(FilerTheme.line).frame(width: 16, height: 10).frame(maxHeight: .infinity, alignment: .top).padding(.top, 6)
            }
            Text(label)
                .font(.system(size: 8, weight: .bold))
                .tracking(0.16)
                .foregroundStyle(FilerTheme.t2)
                .padding(.bottom, 3)
        }
        .frame(width: 28, height: 34)
        .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).stroke(FilerTheme.line, lineWidth: 1))
        .accessibilityHidden(true)
    }
}

private struct FilerRuledLines: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        var y = rect.minY
        while y < rect.maxY {
            path.addRect(CGRect(x: rect.minX, y: y, width: rect.width, height: 1))
            y += 3
        }
        return path
    }
}

// MARK: - scrollers

/// With a mouse attached macOS can show a scroller that takes width from the list. A row loses that width and the heads above it do not, so the heads are
/// told how much to give up too. With overlay scrollers, the usual case on a Mac laptop, it is zero.
@MainActor
final class FilerScrollerWidth: ObservableObject {
    @Published private(set) var width: CGFloat = FilerScrollerWidth.current
    private var watch: NSObjectProtocol?

    init() {
        watch = NotificationCenter.default.addObserver(forName: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.width = FilerScrollerWidth.current }
        }
    }

    deinit { if let watch { NotificationCenter.default.removeObserver(watch) } }

    private static var current: CGFloat {
        NSScroller.preferredScrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
    }
}

// MARK: - choosing a folder

/// A folder from the open panel, as a sheet on the Filer window, never `runModal`. A developer build's handed-over folders come first (a modal panel hangs
/// the accessibility bridge), and the answer is the same `~/…` a person's choice gives.
@MainActor
enum FilerFolderPanel {
    static func choose(message: String, service: FilerService, then: @escaping @MainActor (String) -> Void) {
        if let handed = service.takeDevFolder() { then((handed as NSString).abbreviatingWithTildeInPath); return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = LuskoToolWords.text("Choose")
        panel.message = message
        let handle: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in then((url.path as NSString).abbreviatingWithTildeInPath) }
        }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: handle) } else { panel.begin(completionHandler: handle) }
    }
}
