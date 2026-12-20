// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q6 and R5 (docs/lusko/WPQ-CLIPBOARD.md §10.5; docs/lusko/WPR-CLIPBOARD-PANEL.md §4). The look of the panel in one place: the colours (`LuskoClipPalette`, where a
// test holds them to 4.5:1), the sizes every view shares, the window state views read, and the small parts that repeat. APP-ONLY.
//
// The panel is a work tool: the system accent as the one accent, SF Symbols, sans with tabular figures, monospace for code and for status tags only, and status as outline tags. Amber
// and red appear only when something needs the person.

import SwiftUI

enum LuskoClipTheme {
    static let raised = Color(nsColor: LuskoClipPalette.dynamic { $0.raised })
    static let ink = Color(nsColor: LuskoClipPalette.dynamic { $0.ink })
    static let secondary = Color(nsColor: LuskoClipPalette.dynamic { $0.secondary })
    static let tertiary = Color(nsColor: LuskoClipPalette.dynamic { $0.tertiary })
    static let amber = Color(nsColor: LuskoClipPalette.dynamic { $0.amber })
    static let red = Color(nsColor: LuskoClipPalette.dynamic { $0.red })
    static let dangerFill = Color(nsColor: LuskoClipPalette.dangerFill.color)
    /// The accent as small text. The system blue is 3.9:1 on paper, so words in it are taken far enough toward the ink to clear 4.5:1; whatever accent the
    /// person chose keeps its hue. Shapes (the tab underline, a selected icon) use the accent itself.
    static let accentText = Color(nsColor: NSColor(name: nil) { appearance in
        let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .systemBlue
        return accent.blended(withFraction: dark ? 0.25 : 0.3, of: dark ? .white : .black) ?? accent
    })

    /// The radius of a form, a question and what sits inside the preview card.
    static let radius: CGFloat = 10

    // The panel (R5, gaps file §4.2 and §4.4). It is dark in both system appearances, so these do not change with the system.

    static let link = Color(nsColor: LuskoClipPalette.dynamic { $0.link })
    /// Rows, cards, tiles, code boxes and bands in the panel: one radius, as the page folds its 10 and 8 into 12 (§4.5).
    static let panelRadius: CGFloat = 12
    static let bandHeight: CGFloat = 60
    static let compactBandHeight: CGFloat = 36
    static let columnHeaderHeight: CGFloat = 44
    static let columnSide: CGFloat = 8
    /// How far above the panel's bottom a list starts to fade out (G19). A little over the list's 24 pt bottom inset, so a last row scrolled home is whole.
    static let listFade: CGFloat = 28
    /// The panel's rules: on frost a hairline is a light that lets the desktop through, never a colour of its own.
    static let panelRule = Color.white.opacity(0.12)
    static let panelHover = Color.white.opacity(0.05)
    static let panelWell = Color.white.opacity(0.08)
    /// History's column is one step darker than the rest. Darker only: over a bright desktop a lighter step would cost contrast.
    static let historyTint = Color.black.opacity(0.14)
    static let panelSelection = Color.accentColor.opacity(0.26)
    /// What floats above the lists (the hint, the batch bar, the drop line): it crosses moving rows, so it has to be solid to be read.
    static let panelSolid = Color(nsColor: LuskoClipPalette.panelSolidFill.color)

    static func well(_ scheme: ColorScheme) -> Color { Color.primary.opacity(scheme == .dark ? 0.08 : 0.05) }
    static func rule(_ scheme: ColorScheme) -> Color { PanelSurface.border(for: scheme) }
}

/// A status tag: short capitals in a thin coloured border, the colour on the text and the border only.
struct LuskoClipTag: View {
    enum Tone { case accent, amber, red, neutral }

    let text: String
    var tone: Tone = .neutral

    private var colour: Color {
        switch tone {
        case .accent: return LuskoClipTheme.accentText
        case .amber: return LuskoClipTheme.amber
        case .red: return LuskoClipTheme.red
        case .neutral: return LuskoClipTheme.secondary
        }
    }

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
            .lineLimit(1)
            .foregroundStyle(colour)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(colour.opacity(0.7), lineWidth: 0.8))
            .fixedSize()
    }
}

/// A square icon button with a label for VoiceOver and a tooltip: the toolbar's, the hover actions', the preview's.
struct LuskoClipIconButton: View {
    let symbol: String
    let label: String
    var isOn = false
    var tint: Color?
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(tint ?? (isOn ? Color.accentColor : LuskoClipTheme.secondary))
                .frame(width: 28, height: 28)
                .background(hovered ? LuskoClipTheme.well(scheme) : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .onHover { hovered = $0 }
    }
}

/// What the window shows that does not come from the browser model: conditions of the app around it, set by the panel controller (and by a render harness).
@MainActor
final class LuskoClipWindowState: ObservableObject {
    @Published var importing = false
    /// §12.2: one line per missing condition.
    @Published var missing: [LuskoClipDependency.Missing] = []
    /// Store writes that failed (§4.2): the banner.
    @Published var writeFailures = 0
    /// What the last failed store write was, when it was a stored Clear or the import at start (§6.3, §5): the banner says which and why.
    @Published var problem: LuskoClipProblem?
    /// The database could not be read at start and was set aside (§4.2).
    @Published var storeWasRebuilt = false
    /// AI is switched on, so its actions are offered.
    @Published var aiOffered = false
    /// The background run is paused: why, for the banner.
    @Published var aiPaused: String?
    @Published var aiRunning = false
    /// ⌘ is down: the first nine rows show their numbers.
    @Published var commandHeld = false
    /// Goes up each time the window opens: the search takes the cursor, wherever it was left.
    @Published var openings = 0
    /// How many tiles a row of the grid holds right now; the keys read it.
    var gridColumns = 0
    /// How many short pins a strip row of the focused grid holds, for the same keys.
    var gridStrip = 0
    /// Per column, what is under the pointer on the pins of its list (R7): asked when a row of this window is dropped on it.
    var pinProbes: [Int: () -> LuskoClipPinSpot] = [:]
    /// Something is being dragged over the window.
    @Published var dropTargeted = false
    /// A row of this window is being dragged: the window itself is no target for it, but the collections are.
    @Published var draggingInside = false
    /// The collection a drag is over.
    @Published var collectionTarget: String?
    /// Per column, the list on screen (R8): where a row is, for the preview card, and its menu, for ⌘K.
    var rowLinks: [Int: LuskoClipRowLink] = [:]
}

/// How the controller reaches a row of a list without knowing how a list is drawn. Each list adds its own and takes it away, and only its own.
@MainActor
final class LuskoClipRowLink {
    let frame: (String) -> NSRect?
    let openMenu: (String) -> Bool
    /// Reads the row under the pointer from the window now. A pointer that rests while the panel opens sends no event.
    let readPointer: () -> Void

    init(frame: @escaping (String) -> NSRect?, openMenu: @escaping (String) -> Bool, readPointer: @escaping () -> Void = {}) {
        self.frame = frame
        self.openMenu = openMenu
        self.readPointer = readPointer
    }
}

/// What a drop of rows landed on, in one list: a pin (the rows go before it), the PINS band, a row of an open collection (the dragged row goes before it), or nothing that places a row.
enum LuskoClipPinSpot: Equatable {
    case none, band
    case pin(String)
    case member(String)
}

/// What the window asks the app around it to do. `LuskoClipPanelController` is the real one; the views do not name it, so they can be drawn without it.
@MainActor
protocol LuskoClipWindowActions: AnyObject {
    func dropOnWindow(_ providers: [NSItemProvider]) -> Bool
    func dropOnCollection(_ id: String, providers: [NSItemProvider]) -> Bool
    /// Rows of this window were dropped on a column's pins (R7) or on a row of an open collection; false when they are not this column's or the drop places nothing.
    func dropOnPins(column: LuskoClipBrowserColumn, spot: LuskoClipPinSpot) -> Bool
    /// A row (or the batch it is in) is being dragged out: everything that travels, or nil when there is nothing to drag. The session calls `end` once.
    func beginDrag(forRow id: String) -> LuskoClipDragStart?
    func beginDragging(collection id: String)
    func thumbnailURL(forImage name: String) -> URL?
    func closeWindow()
    func turnOnCapture()
    func openClipboardSettings()
    func openOrganizerSettings()
    /// nil is "Organize recent".
    func suggest(rows ids: [String]?)
    /// The review page needs more room than Compact has.
    func widenPanel(to width: CGFloat)
    /// A row's menu answered a waiting proposal (R8).
    func answerProposal(_ id: String, accept: Bool)
}

/// A hairline, in either direction.
struct LuskoClipRule: View {
    enum Axis { case horizontal, vertical }
    var axis: Axis = .horizontal
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Rectangle()
            .fill(LuskoClipTheme.rule(scheme))
            .frame(width: axis == .vertical ? 1 : nil, height: axis == .horizontal ? 1 : nil)
    }
}

/// The one-line state of an empty place.
struct LuskoClipEmptyLine: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(LuskoClipTheme.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A source app's name and icon, looked up once per app. An app removed since the copy has nothing to show.
@MainActor
enum LuskoClipSourceApps {
    private static var known: [String: (name: String, icon: NSImage)] = [:]

    static func lookup(_ bundleID: String?) -> (name: String, icon: NSImage)? {
        guard let bundleID else { return nil }
        if let cached = known[bundleID] { return cached }
        guard let url = InstalledApps.url(for: bundleID) else { return nil }
        let app = (name: InstalledApps.name(for: bundleID), icon: NSWorkspace.shared.icon(forFile: url.path))
        known[bundleID] = app
        return app
    }
}
