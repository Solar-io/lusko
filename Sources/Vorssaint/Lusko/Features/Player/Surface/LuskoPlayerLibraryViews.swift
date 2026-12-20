// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-P. Playlist management: the add card, the Queue | Saved | Live switch, the queue and Live lists
// (select, play, play next, reorder, remove, clear with undo, shuffle, repeat) and the saved
// playlists and streams. APP-ONLY, like every `Surface/` directory; the rules these views follow are in
// `LuskoPlayerLibrary.swift` and `LuskoPlayerQueue.swift`, which are tested
// (docs/lusko/WPP-PLAYER-DESIGN.md, "Playlist management").

import AppKit
import SwiftUI

/// The three things the Playlist view can show. Queue and Live are the two lanes; Saved is the
/// playlists and streams added once and kept.
enum LuskoPlayerLibrarySection: String, CaseIterable, Hashable {
    case queue
    case saved
    case live

    var title: String {
        switch self {
        case .queue: return LuskoPlayerStrings.queueSection
        case .saved: return LuskoPlayerStrings.savedSection
        case .live: return LuskoPlayerStrings.liveSection
        }
    }

    static func showing(_ lane: LuskoPlayerLane) -> LuskoPlayerLibrarySection { lane == .queue ? .queue : .live }
}

enum LuskoPlayerLibraryMetrics {
    static let rowHeight: CGFloat = 46
    static let thumbWidth: CGFloat = 48
    static let thumbHeight: CGFloat = 27
    static let fieldHeight: CGFloat = 30
    static let cardRadius: CGFloat = 10
}

/// The menu bar panel's compact rows, or the Player window's larger ones (docs/design/apps, Player):
/// 64 x 36 thumbnails, Lusko's palette, the current track on the amber wash, a grip always shown.
enum LuskoPlayerRowStyle {
    case panel
    case window

    var rowHeight: CGFloat { self == .window ? 52 : LuskoPlayerLibraryMetrics.rowHeight }
    var thumbWidth: CGFloat { self == .window ? 64 : LuskoPlayerLibraryMetrics.thumbWidth }
    var thumbHeight: CGFloat { self == .window ? 36 : LuskoPlayerLibraryMetrics.thumbHeight }
    var titleSize: CGFloat { self == .window ? 13 : 12 }
    var detailSize: CGFloat { self == .window ? 11.5 : 11 }
    var radius: CGFloat { self == .window ? 10 : 7 }
}

// MARK: - Add card

/// One field for every kind of link, a Paste button, and Add. Under it, one line: what the link is and
/// what Add will do, or the progress and outcome of the last add. Nothing is ever an alert.
struct LuskoPlayerAddCard: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var service = LuskoPlayerService.shared
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        let preview = LuskoPlayerAddPreview.of(draft)
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                field(preview)
                Button(LuskoPlayerStrings.addAction, action: submit)
                    .controlSize(.large)
                    .buttonStyle(.luskoProminent)
                    .disabled(!preview.canAdd || !service.engineAvailable || isWorking)
                    .keyboardShortcut(.defaultAction)
            }
            statusLine(preview)
                .frame(minHeight: 16, alignment: .leading)
        }
        .disabled(!service.engineAvailable)
    }

    private var isWorking: Bool {
        if case .working = service.addStatus { return true }
        return false
    }

    private func field(_ preview: LuskoPlayerAddPreview) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "link")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            TextField(LuskoPlayerStrings.addPlaceholder, text: $draft,
                      prompt: Text(LuskoPlayerStrings.addPlaceholder))
                .textFieldStyle(.plain)
                .labelsHidden()
                .font(.system(size: 12))
                .focused($focused)
                .onSubmit(submit)
                .accessibilityLabel(LuskoPlayerStrings.addPlaceholder)
            if draft.isEmpty {
                // Paste lives in the field, where the link goes, and only while there is nothing to clear.
                Button {
                    if let text = NSPasteboard.general.string(forType: .string) {
                        draft = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        focused = true
                    }
                } label: {
                    Label(LuskoPlayerStrings.pasteAction, systemImage: "doc.on.clipboard")
                        .labelStyle(.titleAndIcon)
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(PanelSurface.controlFill(for: colorScheme)))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(LuskoPlayerStrings.pasteHelp)
                .accessibilityLabel(LuskoPlayerStrings.pasteAction)
            } else {
                Button { draft = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear the field")
            }
        }
        .padding(.horizontal, 9)
        .frame(height: LuskoPlayerLibraryMetrics.fieldHeight)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(PanelSurface.raisedFill(for: colorScheme)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(focused ? Color.accentColor.opacity(0.8) : PanelSurface.border(for: colorScheme),
                          lineWidth: focused ? 1.5 : 0.7))
    }

    /// The add's own progress and outcome win; otherwise, with text in the field, the type chip and what
    /// Add will do.
    @ViewBuilder
    private func statusLine(_ preview: LuskoPlayerAddPreview) -> some View {
        switch service.addStatus {
        case .working(let text):
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text(text).foregroundStyle(.secondary)
            }
            .font(.system(size: 11))
        case .done(let text):
            Label {
                Text(text).foregroundStyle(.secondary)
            } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(LuskoCloudPalette.color(.positive))
            }
            .font(.system(size: 11))
            .lineLimit(2)
        case .failed(let text):
            Label {
                Text(text).foregroundStyle(LuskoCloudPalette.color(.critical))
            } icon: {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(LuskoCloudPalette.color(.critical))
            }
            .font(.system(size: 11))
            .fixedSize(horizontal: false, vertical: true)
        case .idle:
            if let chip = preview.chip {
                HStack(spacing: 7) {
                    LuskoPlayerTypeChip(text: chip, symbol: preview.symbol,
                                        color: preview == .invalid ? LuskoCloudPalette.color(.critical) : .secondary)
                    Text(preview.sentence)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func submit() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard LuskoPlayerAddPreview.of(text).canAdd else { return }
        service.add(text: text)
        draft = ""
    }
}

/// The small "Playlist" / "Video" / "Stream" chip: an outline, like Lusko's status tags, in sentence case.
struct LuskoPlayerTypeChip: View {
    let text: String
    let symbol: String
    let color: Color

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 9, weight: .semibold))
            Text(text).font(.system(size: 10, weight: .semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .overlay(Capsule().strokeBorder(color.opacity(0.6), lineWidth: 1))
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Section switch

/// The main panel's section switch, with words instead of icons: a card-filled bar, 8 pt tabs, the
/// active one accent-tinted. Used for Now Playing | Playlist and for Queue | Saved | Live, so the
/// player switches views exactly the way the rest of Lusko's menu panel does.
struct LuskoPlayerTabBar<Tab: Hashable>: View {
    let tabs: [Tab]
    @Binding var selection: Tab
    let title: (Tab) -> String
    var detail: (Tab) -> String? = { _ in nil }
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 2) {
            ForEach(tabs, id: \.self) { tab in
                let isActive = tab == selection
                Button { selection = tab } label: {
                    HStack(spacing: 4) {
                        Text(title(tab)).font(.system(size: 12, weight: .semibold))
                        if let detail = detail(tab) {
                            Text(detail)
                                .font(.system(size: 11, weight: .medium).monospacedDigit())
                                .foregroundStyle(isActive ? Color.accentColor.opacity(0.8) : Color.secondary.opacity(0.7))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: LuskoPlayerPanelChrome.tabHeight)
                    .contentShape(RoundedRectangle(cornerRadius: LuskoPlayerPanelChrome.tabRadius, style: .continuous))
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .foregroundStyle(isActive ? Color.accentColor : Color.secondary.opacity(0.86))
                .background(RoundedRectangle(cornerRadius: LuskoPlayerPanelChrome.tabRadius, style: .continuous)
                    .fill(isActive ? activeFill : Color.clear))
                .accessibilityLabel(title(tab))
                .accessibilityAddTraits(isActive ? .isSelected : [])
            }
        }
        .padding(LuskoPlayerPanelChrome.tabBarPadding)
        .background(RoundedRectangle(cornerRadius: LuskoPlayerPanelChrome.tabBarRadius, style: .continuous)
            .fill(PanelSurface.cardFill(for: colorScheme)))
        .overlay(RoundedRectangle(cornerRadius: LuskoPlayerPanelChrome.tabBarRadius, style: .continuous)
            .strokeBorder(PanelSurface.border(for: colorScheme), lineWidth: 0.7))
    }

    /// The main panel's `navigationActiveFill`.
    private var activeFill: Color {
        // The main panel's dark active fill; the player is always dark.
        Color.accentColor.opacity(0.20)
    }
}

struct LuskoPlayerSectionPicker: View {
    @Binding var section: LuskoPlayerLibrarySection
    @ObservedObject private var service = LuskoPlayerService.shared
    @ObservedObject private var layout = LuskoPlayerLayoutStore.shared

    var body: some View {
        LuskoPlayerTabBar(tabs: LuskoPlayerLibrarySection.allCases, selection: $section,
                          title: { $0.title }, detail: { count($0) > 0 ? "\(count($0))" : nil })
    }

    private func count(_ section: LuskoPlayerLibrarySection) -> Int {
        switch section {
        case .queue: return service.snapshot.queue.items.count
        case .saved:
            return service.snapshot.sources.count
                + LuskoPlayerFeedSection.cards(feed: service.feed, enabled: service.feedEnabled).count
        case .live: return service.snapshot.live.items.count
        }
    }

}

// MARK: - Lists

/// Whichever of Queue, Saved or Live is picked.
struct LuskoPlayerLibraryContent: View {
    let section: LuskoPlayerLibrarySection
    var maxListHeight: CGFloat = 300

    var body: some View {
        switch section {
        case .queue: LuskoPlayerLaneList(lane: .queue, maxHeight: maxListHeight)
        case .live: LuskoPlayerLaneList(lane: .live, maxHeight: maxListHeight)
        case .saved: LuskoPlayerSavedList()
        }
    }
}

/// One lane as a real macOS list: click to select, Shift and Command to select more, double-click or
/// Return to play, Delete to remove, Space to play or pause, drag to reorder, right-click for the rest.
struct LuskoPlayerLaneList: View {
    let lane: LuskoPlayerLane
    var maxHeight: CGFloat = 300
    var style: LuskoPlayerRowStyle = .panel
    @ObservedObject private var service = LuskoPlayerService.shared
    @State private var selection = Set<String>()

    private var state: LuskoPlayerQueue.State { lane == .queue ? service.snapshot.queue : service.snapshot.live }
    private var isActiveLane: Bool { service.lane == lane }

    var body: some View {
        let items = state.items
        VStack(alignment: .leading, spacing: 8) {
            // The window shows the summary, shuffle, repeat and Clear in its own foot and transport.
            if !items.isEmpty, style == .panel { header(items) }
            if lane == .queue, service.clearedQueue != nil {
                undoBanner
            }
            if items.isEmpty {
                Text(lane == .queue ? LuskoPlayerStrings.queueEmpty : LuskoPlayerStrings.liveEmpty)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 6)
            } else {
                list(items)
                if selection.count > 1 {
                    selectionBar
                }
            }
        }
        .onChange(of: items.map(\.uid)) { _, uids in
            selection.formIntersection(uids)
        }
    }

    private func header(_ items: [LuskoPlayerEntry]) -> some View {
        HStack(spacing: 4) {
            Text(LuskoPlayerLibrary.summary(items))
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)
            Spacer()
            if lane == .queue {
                Button(action: service.shuffleUpNext) {
                    Image(systemName: "shuffle")
                }
                .buttonStyle(LuskoPlayerIconButtonStyle(size: 12))
                .disabled(state.upcomingCount < 2)
                .help(LuskoPlayerStrings.shuffleAction)
                .accessibilityLabel(LuskoPlayerStrings.shuffleAction)
                let mode = state.repeatMode
                Button(action: service.cycleRepeat) {
                    Image(systemName: mode.symbol)
                        .foregroundStyle(mode == .off ? Color.primary.opacity(0.8) : Color.accentColor)
                }
                .buttonStyle(LuskoPlayerIconButtonStyle(size: 12))
                .background(Circle().fill(mode == .off ? Color.clear : Color.accentColor.opacity(0.14)))
                .help(mode.label)
                .accessibilityLabel(mode.label)
                Menu {
                    Button(LuskoPlayerStrings.clearQueueAction, role: .destructive, action: service.clearQueue)
                        .disabled(items.isEmpty)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(LuskoPlayerStrings.moreActions)
                .accessibilityLabel(LuskoPlayerStrings.moreActions)
            }
        }
    }

    private var undoBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "trash").foregroundStyle(.secondary)
            Text(LuskoPlayerStrings.queueCleared).font(.system(size: 12))
            Spacer()
            Button(LuskoPlayerStrings.undoAction, action: service.undoClear)
                .controlSize(.small)
            Button(action: service.dismissUndo) { Image(systemName: "xmark") }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .panelCard(padded: false)
        .transition(.opacity)
    }

    private func list(_ items: [LuskoPlayerEntry]) -> some View {
        List(selection: $selection) {
            ForEach(items) { entry in
                LuskoPlayerLibraryRow(entry: entry,
                                      style: style,
                                      isCurrent: entry.uid == state.currentUID,
                                      isSelected: selection.contains(entry.uid),
                                      isPlaying: isActiveLane && service.isPlaying,
                                      canPlayNext: lane == .queue && entry.uid != state.currentUID,
                                      onPlay: { service.play(uid: entry.uid, in: lane) },
                                      onPlayNext: { service.playNext(uid: entry.uid, in: lane) },
                                      onRemove: { service.remove(uids: [entry.uid], in: lane) })
                    .tag(entry.uid)
                    .listRowInsets(EdgeInsets(top: 1, leading: 2, bottom: 1, trailing: 2))
                    .listRowSeparator(.hidden)
            }
            .onMove { from, to in
                if let index = from.first { service.move(from: index, to: to, in: lane) }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, style.rowHeight)
        .frame(height: maxHeight.isFinite ? min(CGFloat(items.count) * (style.rowHeight + 2) + 6, maxHeight) : nil)
        .frame(maxHeight: maxHeight.isFinite ? nil : .infinity)
        .padding(.horizontal, -6)
        .contextMenu(forSelectionType: String.self) { uids in
            contextMenu(Array(uids), items: items)
        } primaryAction: { uids in
            if let first = ordered(uids, in: items).first { service.play(uid: first, in: lane) }
        }
        .onDeleteCommand { removeSelection(items) }
        .onKeyPress(.space) {
            service.togglePlay()
            return .handled
        }
        .onKeyPress(.return) {
            guard let first = ordered(selection, in: items).first else { return .ignored }
            service.play(uid: first, in: lane)
            return .handled
        }
        .accessibilityLabel(lane == .queue ? LuskoPlayerStrings.queueSection : LuskoPlayerStrings.liveSection)
    }

    @ViewBuilder
    private func contextMenu(_ uids: [String], items: [LuskoPlayerEntry]) -> some View {
        let ordered = ordered(Set(uids), in: items)
        if ordered.count == 1, let uid = ordered.first {
            Button(LuskoPlayerStrings.playAction) { service.play(uid: uid, in: lane) }
            if lane == .queue, uid != state.currentUID {
                Button(LuskoPlayerStrings.playNextAction) { service.playNext(uid: uid, in: lane) }
            }
            Divider()
        } else if lane == .queue, ordered.count > 1 {
            Button(LuskoPlayerStrings.playNextAction) {
                for uid in ordered.reversed() { service.playNext(uid: uid, in: lane) }
            }
            Divider()
        }
        if !ordered.isEmpty {
            Button(ordered.count > 1 ? "\(LuskoPlayerStrings.removeSelected) \(ordered.count)" : LuskoPlayerStrings.removeAction,
                   role: .destructive) {
                service.remove(uids: ordered, in: lane)
            }
        }
    }

    private var selectionBar: some View {
        let items = state.items
        return HStack(spacing: 8) {
            Text(LuskoPlayerStrings.selectedCount(selection.count))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer()
            if lane == .queue {
                Button(LuskoPlayerStrings.playNextAction) {
                    for uid in ordered(selection, in: items).reversed() { service.playNext(uid: uid, in: lane) }
                }
                .controlSize(.small)
            }
            Button(LuskoPlayerStrings.removeSelected, role: .destructive) { removeSelection(items) }
                .controlSize(.small)
        }
    }

    private func removeSelection(_ items: [LuskoPlayerEntry]) {
        let uids = ordered(selection, in: items)
        selection = []
        service.remove(uids: uids, in: lane)
    }

    /// The selection in list order, so "play" takes the top one and "play next" keeps their order.
    private func ordered(_ uids: Set<String>, in items: [LuskoPlayerEntry]) -> [String] {
        items.map(\.uid).filter(uids.contains)
    }
}

/// One track or stream: thumbnail (a play button on hover), title and artist, and on the right either
/// the length or LIVE, or, on hover, Play next and Remove. The current one carries a speaker on its
/// thumbnail and a semibold title.
struct LuskoPlayerLibraryRow: View {
    let entry: LuskoPlayerEntry
    var style: LuskoPlayerRowStyle = .panel
    let isCurrent: Bool
    var isSelected = false
    let isPlaying: Bool
    let canPlayNext: Bool
    let onPlay: () -> Void
    let onPlayNext: () -> Void
    let onRemove: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            thumbnail
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title)
                    .font(.system(size: style.titleSize, weight: isCurrent || style == .window ? .semibold : .regular))
                    .foregroundStyle(style == .window ? AnyShapeStyle(isCurrent ? LuskoTheme.accentInk : LuskoTheme.ink)
                                                      : AnyShapeStyle(.primary))
                    .lineLimit(1)
                if let artist = entry.artist, !artist.isEmpty {
                    Text(artist)
                        .font(.system(size: style.detailSize))
                        .foregroundStyle(style == .window ? AnyShapeStyle(LuskoTheme.muted) : AnyShapeStyle(.secondary))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            trailing
        }
        .padding(.horizontal, style == .window ? 8 : 6)
        .frame(height: style.rowHeight)
        .background(RoundedRectangle(cornerRadius: style.radius, style: .continuous)
            .fill(isSelected ? .clear : rowFill))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(isCurrent ? [.isSelected] : [])
        .accessibilityAction(named: LuskoPlayerStrings.playAction, onPlay)
        .accessibilityAction(named: LuskoPlayerStrings.removeAction, onRemove)
    }

    private var rowFill: Color {
        if style == .window {
            return isCurrent ? LuskoTheme.accentSoft : (hovering ? LuskoTheme.well : .clear)
        }
        return isCurrent ? Color.accentColor.opacity(0.12) : (hovering ? LuskoTheme.well : .clear)
    }

    private var accessibilityText: String {
        var parts = [entry.title]
        if let artist = entry.artist, !artist.isEmpty { parts.append(artist) }
        if entry.isLive { parts.append("live") } else if let duration = entry.duration {
            parts.append(LuskoPlayerPanelView.clock(duration))
        }
        if isCurrent { parts.append(LuskoPlayerStrings.nowPlayingRow) }
        return parts.joined(separator: ", ")
    }

    private var thumbnail: some View {
        ZStack {
            LuskoPlayerArtworkView(urlString: LuskoPlayerLibrary.artworkURL(for: entry),
                                   placeholderSymbol: entry.isLive ? "dot.radiowaves.left.and.right" : "music.note",
                                   placeholderSize: 11)
                .frame(width: style.thumbWidth, height: style.thumbHeight)
            if hovering || isCurrent {
                Color.black.opacity(0.42)
                Button(action: onPlay) {
                    Image(systemName: isCurrent ? (isPlaying ? "speaker.wave.2.fill" : "pause.fill") : "play.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: style.thumbWidth, height: style.thumbHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(LuskoPlayerStrings.playAction)
            }
        }
        .frame(width: style.thumbWidth, height: style.thumbHeight)
        .clipShape(RoundedRectangle(cornerRadius: style == .window ? 6 : 4, style: .continuous))
    }

    @ViewBuilder
    private var trailing: some View {
        if hovering {
            HStack(spacing: 2) {
                if canPlayNext {
                    Button(action: onPlayNext) { Image(systemName: "text.line.first.and.arrowtriangle.forward") }
                        .buttonStyle(LuskoPlayerIconButtonStyle(size: 11))
                        .help(LuskoPlayerStrings.playNextAction)
                        .accessibilityLabel(LuskoPlayerStrings.playNextAction)
                }
                Button(action: onRemove) { Image(systemName: "minus.circle") }
                    .buttonStyle(LuskoPlayerIconButtonStyle(size: 11))
                    .help(LuskoPlayerStrings.removeAction)
                    .accessibilityLabel(LuskoPlayerStrings.removeAction)
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .frame(width: 14)
                    .help("Drag to reorder")
                    .accessibilityHidden(true)
            }
        } else if style == .window {
            HStack(spacing: 12) {
                if entry.isLive {
                    LuskoPlayerOutlineTag(text: LuskoPlayerStrings.liveLabel, color: LuskoTheme.accentInk)
                } else if let duration = entry.duration {
                    Text(LuskoPlayerPanelView.clock(duration))
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(LuskoTheme.muted)
                }
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(LuskoTheme.muted)
                    .frame(width: 14)
                    .accessibilityHidden(true)
            }
        } else if entry.isLive {
            LuskoPlayerOutlineTag(text: LuskoPlayerStrings.liveLabel, color: LuskoCloudPalette.color(.critical))
        } else if let duration = entry.duration {
            Text(LuskoPlayerPanelView.clock(duration))
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Saved

/// The playlists and streams added once and kept, as cards: a kind tile, the name and what it is, Play,
/// and a menu with Add all to queue, Refresh, Rename and Remove. Rename happens in place.
struct LuskoPlayerSavedList: View {
    /// The panel caps the list at 300 pt; the Player window lets it fill the column.
    var maxHeight: CGFloat = 300
    @ObservedObject private var service = LuskoPlayerService.shared
    @ObservedObject private var layout = LuskoPlayerLayoutStore.shared
    @State private var renaming: String?
    @State private var proposed = ""
    @FocusState private var renameFocused: Bool

    var body: some View {
        let sources = service.snapshot.sources
        let showFeed = service.feedEnabled
        VStack(alignment: .leading, spacing: 8) {
            if sources.isEmpty && !showFeed {
                Text(LuskoPlayerStrings.savedEmpty)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 6)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(sources) { source in card(source) }
                        if showFeed { feedSection(userSourcesEmpty: sources.isEmpty) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: maxHeight)
                .fixedSize(horizontal: false, vertical: maxHeight.isFinite && sources.count + service.feed.count <= 4)
            }
        }
    }

    // MARK: From the feed

    @ViewBuilder
    private func feedSection(userSourcesEmpty: Bool) -> some View {
        let cards = LuskoPlayerFeedSection.cards(feed: service.feed, enabled: true)
        let message = LuskoPlayerFeedSection.message(hasCards: !cards.isEmpty, hasLoaded: service.feedHasLoaded,
                                                     lastFailed: service.feedLastFailed, isRefreshing: service.feedRefreshing)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(LuskoPlayerFeedSection.title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                if let caption = LuskoPlayerFeedSection.updatedCaption(service.feedUpdatedAt, now: Date()) {
                    Text(caption)
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                Button {
                    service.refreshFeed()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .disabled(service.feedRefreshing)
                .help(LuskoPlayerFeedSection.refreshAction)
                .accessibilityLabel("\(LuskoPlayerFeedSection.refreshAction) \(LuskoPlayerFeedSection.title)")
            }
            .padding(.top, userSourcesEmpty ? 0 : 6)
            if let message {
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(cards) { playlist in feedCard(playlist) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func feedCard(_ playlist: LuskoPlayerFeedPlaylist) -> some View {
        let summary = LuskoPlayerFeedSection.summary(playlist)
        return HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.accentColor.opacity(0.13))
                .frame(width: 32, height: 32)
                .overlay(Image(systemName: "music.note.list")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.accentColor))
                .accessibilityHidden(true)
            // The text column takes every point the trailing controls leave, and the title wraps rather
            // than truncating. The length line is never cut: when the feed label does not fit beside it,
            // the label drops below.
            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(LuskoPlayerFeedCardLayout.titleLines)
                    .fixedSize(horizontal: false, vertical: true)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        Text(summary).lineLimit(LuskoPlayerFeedCardLayout.metadataLines).fixedSize()
                        feedLabel
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(summary).lineLimit(LuskoPlayerFeedCardLayout.metadataLines).fixedSize()
                        feedLabel
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                if !playlist.description.isEmpty {
                    Text(playlist.description)
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .lineLimit(LuskoPlayerFeedCardLayout.descriptionLines)
                        .truncationMode(.tail)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .layoutPriority(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                service.playFeedPlaylist(id: playlist.id)
            } label: {
                if LuskoPlayerFeedCardLayout.playShowsLabel {
                    Label(LuskoPlayerStrings.sourcePlay, systemImage: "play.fill")
                } else {
                    Image(systemName: "play.fill")
                }
            }
            .controlSize(.small)
            .fixedSize()
            .disabled(!service.engineAvailable || playlist.tracks.isEmpty)
            .help(LuskoPlayerStrings.sourcePlay)
            .accessibilityLabel("\(LuskoPlayerStrings.sourcePlay) \(playlist.title)")
            Menu {
                Button(LuskoPlayerStrings.sourceAddAll) { service.addFeedPlaylist(id: playlist.id) }
                    .disabled(!service.engineAvailable || playlist.tracks.isEmpty)
                Button(LuskoPlayerFeedSection.refreshAction) { service.refreshFeed() }
                    .disabled(service.feedRefreshing)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("\(LuskoPlayerStrings.moreActions), \(playlist.title)")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .panelCard(padded: false)
        .contextMenu {
            Button(LuskoPlayerStrings.sourcePlay) { service.playFeedPlaylist(id: playlist.id) }
            Button(LuskoPlayerStrings.sourceAddAll) { service.addFeedPlaylist(id: playlist.id) }
        }
    }

    private var feedLabel: some View {
        Text(LuskoPlayerFeedSection.sourceLabel)
            .lineLimit(1)
            .padding(.horizontal, 5)
            .background(Capsule().fill(LuskoWash(0.08)))
    }

    private func card(_ source: LuskoPlayerSavedSource) -> some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.accentColor.opacity(0.13))
                .frame(width: 32, height: 32)
                .overlay(Image(systemName: source.kind == .playlist ? "music.note.list" : "dot.radiowaves.left.and.right")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.accentColor))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                if renaming == source.id {
                    TextField(LuskoPlayerStrings.sourceRename, text: $proposed)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                        .focused($renameFocused)
                        .onSubmit { commitRename(source.id) }
                        .onExitCommand { renaming = nil }
                        .onAppear { DispatchQueue.main.async { renameFocused = true } }
                } else {
                    Text(source.title)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                }
                Text(LuskoPlayerLibrary.sourceDetail(source))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            if renaming == source.id {
                Button(LuskoPlayerStrings.renameDone) { commitRename(source.id) }
                    .controlSize(.small)
            } else {
                Button {
                    service.useSource(id: source.id, play: true)
                } label: {
                    Label(LuskoPlayerStrings.sourcePlay, systemImage: "play.fill")
                }
                .controlSize(.small)
                .disabled(!service.engineAvailable)
                .accessibilityLabel("\(LuskoPlayerStrings.sourcePlay) \(source.title)")
                Menu {
                    if source.kind == .playlist {
                        Button(LuskoPlayerStrings.sourceAddAll) { service.useSource(id: source.id, play: false) }
                        Button(LuskoPlayerStrings.sourceRefresh) { service.refreshSource(id: source.id) }
                    } else {
                        Button(LuskoPlayerStrings.sourceAddToLive) { service.useSource(id: source.id, play: false) }
                    }
                    Button(LuskoPlayerStrings.sourceRename) {
                        proposed = source.title
                        renaming = source.id
                    }
                    Divider()
                    Button(LuskoPlayerStrings.sourceRemove, role: .destructive) { service.removeSource(id: source.id) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("\(LuskoPlayerStrings.moreActions), \(source.title)")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .panelCard(padded: false)
        .contextMenu {
            Button(LuskoPlayerStrings.sourcePlay) { service.useSource(id: source.id, play: true) }
            Button(LuskoPlayerStrings.sourceRename) { proposed = source.title; renaming = source.id }
            Button(LuskoPlayerStrings.sourceRemove, role: .destructive) { service.removeSource(id: source.id) }
        }
    }

    private func commitRename(_ id: String) {
        service.renameSource(id: id, to: proposed)
        renaming = nil
    }
}
