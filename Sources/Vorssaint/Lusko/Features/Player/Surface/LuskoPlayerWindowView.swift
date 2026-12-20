// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Player window (docs/design/apps, Player): the artwork and the play button first. The left half
// is Now Playing on a panel tinted from the artwork (`LuskoPlayerTint`); the right half is the queue
// with Up next, Saved and Live as its only navigation and the add field in the title bar. Narrower
// than `LuskoPlayerWindowLayout.miniBelow` the window is the mini player: Now Playing alone, with a
// button that grows it back. Every action here is one the menu bar panel already has; this is the
// window's design, not new behaviour. APP-ONLY, like every `Surface/` directory.

import AppKit
import SwiftUI

struct LuskoPlayerWindowView: View {
    @ObservedObject private var service = LuskoPlayerService.shared
    @Environment(\.colorScheme) private var scheme
    @State private var section: LuskoPlayerLibrarySection = .showing(LuskoPlayerService.shared.lane)
    @State private var artwork: NSImage?
    @State private var average: LuskoPlayerTint.RGB?

    private var artworkURL: String? { service.currentEntry.flatMap { LuskoPlayerLibrary.artworkURL(for: $0) } }

    var body: some View {
        let tint = LuskoPlayerTint.derive(from: average, dark: scheme == .dark)
        GeometryReader { proxy in
            let width = Double(proxy.size.width)
            if LuskoPlayerWindowLayout.isMini(width: width) {
                LuskoPlayerNowPlayingColumn(tint: tint, artwork: artwork, mini: true, height: proxy.size.height)
                    .overlay(alignment: .topTrailing) { growButton(tint) }
            } else {
                let column = CGFloat(LuskoPlayerWindowLayout.nowPlayingWidth(windowWidth: width))
                HStack(spacing: 0) {
                    LuskoPlayerNowPlayingColumn(tint: tint, artwork: artwork, mini: false, height: proxy.size.height)
                        .frame(width: column)
                    LuskoPlayerQueueColumn(section: $section)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(LuskoTheme.window)
                }
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .background(LuskoTallTitleBar())
        .animation(.easeOut(duration: 0.35), value: average)
        .task(id: artworkURL) {
            guard let artworkURL else {
                artwork = nil
                average = nil
                return
            }
            let image = await LuskoPlayerArtwork.image(for: artworkURL)
            artwork = image
            average = image.flatMap(LuskoPlayerArtworkColour.average(of:))
        }
        .onChange(of: service.lane) { _, lane in section = .showing(lane) }
        .accessibilityIdentifier("player.window.content")
    }

    /// The mini player's queue button: the window grows back to the full layout, keeping its top-left corner.
    private func growButton(_ tint: LuskoPlayerTint) -> some View {
        Button {
            guard let window = NSApp.windows.first(where: { $0.accessibilityIdentifier() == "app.player.window" })
            else { return }
            var frame = window.frame
            let size = LuskoPlayerWindowLayout.fullSize
            frame.origin.y += frame.height - CGFloat(size.height)
            frame.size = CGSize(width: size.width, height: size.height)
            if let visible = window.screen?.visibleFrame { frame = LuskoAppWindowFit.fitted(frame, into: visible) }
            window.setFrame(frame, display: true, animate: true)
        } label: {
            Image(systemName: "list.bullet")
                .font(.system(size: 14, weight: .medium))
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color(tint.ink))
        .help("Show the queue")
        .accessibilityLabel("Show the queue")
        .padding(.top, 11)
        .padding(.trailing, 44)
    }
}

// MARK: - Now Playing

/// The artwork, the title, the scrubber, the transport and the volume, on the artwork's tint.
struct LuskoPlayerNowPlayingColumn: View {
    let tint: LuskoPlayerTint
    let artwork: NSImage?
    let mini: Bool
    let height: CGFloat
    @ObservedObject private var service = LuskoPlayerService.shared

    var body: some View {
        GeometryReader { proxy in
            let side = CGFloat(LuskoPlayerWindowLayout.artworkSide(columnWidth: Double(proxy.size.width),
                                                                    height: Double(height), mini: mini))
            VStack(spacing: 0) {
                Spacer(minLength: CGFloat(LuskoPlayerWindowLayout.barHeight) + (mini ? 2 : 8))
                artworkView(side: side)
                VStack(spacing: 0) {
                    titleBlock.padding(.top, 18)
                    stateLine
                    scrubber.padding(.top, 16)
                    transport.padding(.top, mini ? 12 : 14)
                    if !mini { volume.padding(.top, 16) }
                    if let notice = service.notice {
                        Text(notice)
                            .font(.system(size: 11))
                            .foregroundStyle(Color(tint.secondaryInk))
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 10)
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: mini ? .infinity : side + 48)
                Spacer(minLength: 18)
            }
            .padding(.horizontal, mini ? 20 : 36)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .background(Color(tint.background))
        .foregroundStyle(Color(tint.ink))
        .environment(\.colorScheme, tint.background.luminance < 0.2 ? .dark : .light)
    }

    // MARK: Artwork

    private func artworkView(side: CGFloat) -> some View {
        ZStack {
            Color(tint.ink).opacity(0.08)
            if let artwork {
                let zoom = CGFloat(LuskoPlayerWindowLayout.letterboxZoom(width: Double(artwork.size.width),
                                                                         height: Double(artwork.size.height)))
                Image(nsImage: artwork)
                    .resizable()
                    .scaledToFill()
                    .frame(width: side, height: side)
                    .scaleEffect(zoom)
                    .transition(.opacity)
            } else {
                Image(systemName: service.isLiveNow ? "dot.radiowaves.left.and.right" : "music.note")
                    .font(.system(size: side * 0.26, weight: .light))
                    .foregroundStyle(Color(tint.ink).opacity(0.45))
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(Color(tint.ink).opacity(0.08), lineWidth: 1))
        .shadow(color: LuskoTheme.cardShadow.opacity(0.45), radius: 22, y: 16)
        .animation(.easeOut(duration: 0.2), value: artwork != nil)
        .accessibilityHidden(true)
    }

    // MARK: Title

    private var titleBlock: some View {
        let entry = service.currentEntry
        let artist = entry?.artist.flatMap { $0.isEmpty ? nil : $0 }
        let subtitle: String = {
            guard entry != nil else {
                return service.active.items.isEmpty ? LuskoPlayerStrings.emptyDetail : LuskoPlayerStrings.emptyDetailWithItems
            }
            return [artist, entry?.isLive == true ? "Live stream" : LuskoPlayerStrings.nowPlayingFallbackArtist]
                .compactMap { $0 }.joined(separator: " · ")
        }()
        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(entry?.title ?? LuskoPlayerStrings.emptyTitle)
                    .font(.system(size: mini ? 17 : 19, weight: .semibold))
                    .tracking(-0.2)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(Color(tint.secondaryInk))
                    .lineLimit(entry == nil ? 3 : 1)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if !mini, entry != nil {
                HStack(spacing: 0) {
                    tasteButton("hand.thumbsup", LuskoPlayerStrings.loveLabel, action: service.love)
                    tasteButton("hand.thumbsdown", LuskoPlayerStrings.notForMeLabel, action: service.notForMe)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func tasteButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
        }
        .buttonStyle(LuskoPlayerTintedIconStyle(ink: tint.ink, size: 13))
        .help(label)
        .accessibilityLabel(label)
    }

    /// One quiet line for loading and failure; nothing while playing normally.
    @ViewBuilder
    private var stateLine: some View {
        switch service.pillState {
        case .loading:
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text(LuskoPlayerStrings.loadingLabel)
            }
            .font(.system(size: 11))
            .foregroundStyle(Color(tint.secondaryInk))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
        case .error:
            HStack(spacing: 6) {
                Text(LuskoPlayerStrings.failedLabel)
                Button(LuskoPlayerStrings.tryAgainAction) { service.togglePlay() }
                    .buttonStyle(.plain)
                    .underline()
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Color(tint.ink))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
        default:
            EmptyView()
        }
    }

    // MARK: Scrubber

    @ViewBuilder
    private var scrubber: some View {
        if service.isLiveNow {
            HStack(spacing: 8) {
                LuskoPlayerOutlineTag(text: LuskoPlayerStrings.liveLabel, color: Color(tint.ink))
                Text(LuskoPlayerStrings.liveCaption)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color(tint.secondaryInk))
                Spacer(minLength: 0)
            }
        } else {
            let duration = service.duration
            VStack(spacing: 7) {
                LuskoPlayerTintedTrack(
                    fraction: LuskoPlayerSeek.fraction(of: service.currentTime, duration: duration),
                    ink: tint.ink, height: 5, knob: true, enabled: duration != nil,
                    label: LuskoPlayerStrings.seekLabel,
                    value: LuskoPlayerPanelView.clock(service.currentTime)) { fraction in
                        service.seek(to: LuskoPlayerSeek.seconds(forFraction: fraction, duration: duration))
                    }
                HStack {
                    Text(LuskoPlayerPanelView.clock(service.currentTime))
                    Spacer()
                    Text(remaining(duration))
                }
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundStyle(Color(tint.secondaryInk))
            }
        }
    }

    private func remaining(_ duration: Double?) -> String {
        guard let duration, duration > 0 else { return "--:--" }
        return "−" + LuskoPlayerPanelView.clock(max(0, duration - service.currentTime))
    }

    // MARK: Transport

    private var transport: some View {
        let queue = service.snapshot.queue
        let inQueue = service.lane == .queue
        return HStack(spacing: mini ? 26 : 22) {
            if !mini {
                Button(action: service.shuffleUpNext) { Image(systemName: "shuffle") }
                    .buttonStyle(LuskoPlayerTintedIconStyle(ink: tint.ink, size: 15, dim: true))
                    .disabled(!inQueue || queue.upcomingCount < 2)
                    .help(LuskoPlayerStrings.shuffleAction)
                    .accessibilityLabel(LuskoPlayerStrings.shuffleAction)
            }
            Button(action: service.previous) { Image(systemName: "backward.end.fill") }
                .buttonStyle(LuskoPlayerTintedIconStyle(ink: tint.ink, size: 19))
                .disabled(!service.engineAvailable || service.currentEntry == nil)
                .help("Previous track")
                .accessibilityLabel("Previous track")
            Button(action: service.togglePlay) {
                Image(systemName: service.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .offset(x: service.isPlaying ? 0 : 2)
                    .foregroundStyle(LuskoTheme.onAccent)
                    .frame(width: 62, height: 62)
                    .background(Circle().fill(LuskoTheme.accent))
                    .shadow(color: LuskoTheme.cardShadow.opacity(0.35), radius: 10, y: 6)
            }
            .buttonStyle(LuskoPlayerPressStyle())
            .disabled(!service.engineAvailable)
            .help(service.isPlaying ? LuskoPlayerStrings.pauseAction : LuskoPlayerStrings.playAction)
            .accessibilityLabel(service.isPlaying ? LuskoPlayerStrings.pauseAction : LuskoPlayerStrings.playAction)
            Button(action: service.next) { Image(systemName: "forward.end.fill") }
                .buttonStyle(LuskoPlayerTintedIconStyle(ink: tint.ink, size: 19))
                .disabled(!service.engineAvailable || !hasNext)
                .help(LuskoPlayerStrings.nextAction)
                .accessibilityLabel(LuskoPlayerStrings.nextAction)
            if !mini {
                let mode = queue.repeatMode
                Button(action: service.cycleRepeat) { Image(systemName: mode.symbol) }
                    .buttonStyle(LuskoPlayerTintedIconStyle(ink: tint.ink, size: 15, dim: mode == .off,
                                                            lit: mode != .off))
                    .help(mode.label)
                    .accessibilityLabel(mode.label)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var hasNext: Bool {
        (service.active.currentIndex ?? -1) + 1 < service.active.items.count
    }

    // MARK: Volume

    private var volume: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.fill").font(.system(size: 11))
                .accessibilityHidden(true)
            LuskoPlayerTintedTrack(fraction: Double(service.volume), ink: tint.ink, height: 4, knob: false,
                                   enabled: true, label: LuskoPlayerStrings.volumeLabel,
                                   value: "\(Int((service.volume * 100).rounded()))%") { fraction in
                service.volume = Float(fraction)
            }
            Image(systemName: "speaker.wave.3.fill").font(.system(size: 11))
                .accessibilityHidden(true)
        }
        .foregroundStyle(Color(tint.secondaryInk))
    }
}

/// A track drawn in the panel's ink: the played part solid, the rest a faint wash, an optional knob.
/// Click or drag anywhere on it; VoiceOver adjusts it in tenths.
struct LuskoPlayerTintedTrack: View {
    let fraction: Double
    let ink: LuskoPlayerTint.RGB
    let height: CGFloat
    let knob: Bool
    let enabled: Bool
    let label: String
    let value: String
    let set: (Double) -> Void
    @State private var dragging: Double?
    @State private var hovering = false

    var body: some View {
        GeometryReader { proxy in
            let shown = min(max(dragging ?? fraction, 0), 1)
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color(ink).opacity(0.2)).frame(height: height)
                Capsule().fill(Color(ink)).frame(width: max(height, width * shown), height: height)
                if knob {
                    Circle().fill(Color(ink))
                        .frame(width: 13, height: 13)
                        .shadow(color: LuskoTheme.cardShadow.opacity(0.3), radius: 2, y: 1)
                        .offset(x: width * shown - 6.5)
                        .opacity(enabled ? 1 : 0)
                } else if hovering || dragging != nil {
                    Circle().fill(Color(ink)).frame(width: 11, height: 11).offset(x: width * shown - 5.5)
                }
            }
            .frame(height: proxy.size.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    guard enabled, width > 0 else { return }
                    dragging = min(max(Double(drag.location.x / width), 0), 1)
                }
                .onEnded { drag in
                    guard enabled, width > 0 else { return }
                    set(min(max(Double(drag.location.x / width), 0), 1))
                    dragging = nil
                })
            .onHover { hovering = $0 }
        }
        .frame(height: 14)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(value)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: set(min(1, fraction + 0.1))
            case .decrement: set(max(0, fraction - 0.1))
            @unknown default: break
            }
        }
    }
}

/// A borderless glyph in the panel's ink with a soft round hover.
struct LuskoPlayerTintedIconStyle: ButtonStyle {
    let ink: LuskoPlayerTint.RGB
    var size: CGFloat = 15
    var dim = false
    var lit = false

    func makeBody(configuration: Configuration) -> some View {
        TintedIcon(configuration: configuration, style: self)
    }

    private struct TintedIcon: View {
        let configuration: ButtonStyleConfiguration
        let style: LuskoPlayerTintedIconStyle
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            let ink = Color(style.ink)
            configuration.label
                .font(.system(size: style.size, weight: .medium))
                .foregroundStyle(style.lit ? LuskoTheme.accent : ink)
                .opacity(!isEnabled ? 0.3 : (style.dim && !hovering ? 0.72 : 1))
                .frame(width: style.size + 18, height: style.size + 18)
                .background(Circle().fill(ink.opacity(!isEnabled ? 0 : configuration.isPressed ? 0.16 : (hovering ? 0.08 : 0))))
                .contentShape(Circle())
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }
}

// MARK: - Queue

/// The right half: the add field in the title bar, Up next | Saved | Live, the list and a one-line foot.
struct LuskoPlayerQueueColumn: View {
    @Binding var section: LuskoPlayerLibrarySection
    @ObservedObject private var service = LuskoPlayerService.shared
    @ObservedObject private var layout = LuskoPlayerLayoutStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                LuskoPlayerWindowAddField()
                    .frame(maxWidth: 400)
            }
            .padding(.trailing, 44)
            .frame(height: CGFloat(LuskoPlayerWindowLayout.barHeight))

            VStack(alignment: .leading, spacing: 10) {
                if !service.engineAvailable {
                    LuskoPlayerEngineNotice(detail: LuskoPlayerStrings.engineMissingDetail)
                }
                LuskoPlayerAddStatusLine()
                HStack(spacing: 10) {
                    LuskoPlayerWindowTabs(section: $section)
                    Spacer(minLength: 0)
                    if section != .saved, laneItems.count > 1 {
                        Text("Drag to reorder")
                            .font(.system(size: 11.5))
                            .foregroundStyle(LuskoTheme.muted)
                    }
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 10)

            Group {
                switch section {
                case .queue: LuskoPlayerLaneList(lane: .queue, maxHeight: .infinity, style: .window)
                case .live: LuskoPlayerLaneList(lane: .live, maxHeight: .infinity, style: .window)
                case .saved: LuskoPlayerSavedList(maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            footer
        }
        .padding(.horizontal, 22)
    }

    private var laneItems: [LuskoPlayerEntry] {
        section == .live ? service.snapshot.live.items : service.snapshot.queue.items
    }

    private var footer: some View {
        let queue = service.snapshot.queue
        let summary: String = {
            switch section {
            case .queue: return queue.items.isEmpty ? "Nothing in the queue" : "\(LuskoPlayerLibrary.summary(queue.items)) in the queue"
            case .live: return service.snapshot.live.items.isEmpty ? "No live streams" : LuskoPlayerLibrary.summary(service.snapshot.live.items)
            case .saved: return service.snapshot.sources.isEmpty ? "Nothing saved yet" : "\(service.snapshot.sources.count) saved"
            }
        }()
        return HStack(spacing: 12) {
            Text(summary)
            Spacer(minLength: 8)
            if section == .queue {
                Text(queue.repeatMode.label)
                Menu {
                    Button(LuskoPlayerStrings.shuffleAction, action: service.shuffleUpNext)
                        .disabled(queue.upcomingCount < 2)
                    Button(queue.repeatMode.next.label, action: service.cycleRepeat)
                    Divider()
                    Button(LuskoPlayerStrings.clearQueueAction, role: .destructive, action: service.clearQueue)
                        .disabled(queue.items.isEmpty)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 22, height: 18)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(LuskoPlayerStrings.moreActions)
                .accessibilityLabel(LuskoPlayerStrings.moreActions)
            }
        }
        .font(.system(size: 12).monospacedDigit())
        .foregroundStyle(LuskoTheme.muted)
        .padding(.horizontal, 6)
        .padding(.top, 10)
        .padding(.bottom, 14)
        .overlay(alignment: .top) { Rectangle().fill(LuskoTheme.hairline).frame(height: 1) }
    }
}

/// Up next | Saved | Live as a pill: a well track, the chosen one raised on the card colour.
struct LuskoPlayerWindowTabs: View {
    @Binding var section: LuskoPlayerLibrarySection
    @ObservedObject private var service = LuskoPlayerService.shared
    @ObservedObject private var layout = LuskoPlayerLayoutStore.shared
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 2) {
            ForEach(LuskoPlayerLibrarySection.allCases, id: \.self) { tab in
                let selected = tab == section
                Button { section = tab } label: {
                    HStack(spacing: 6) {
                        Text(title(tab))
                            .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? LuskoTheme.ink : LuskoTheme.ink2)
                        if count(tab) > 0 {
                            Text("\(count(tab))")
                                .font(.system(size: 12, weight: .medium).monospacedDigit())
                                .foregroundStyle(LuskoTheme.muted)
                        }
                    }
                    .padding(.horizontal, 13)
                    .frame(height: 26)
                    .background(Capsule(style: .continuous)
                        .fill(selected ? LuskoTheme.surface : Color.clear)
                        .shadow(color: LuskoTheme.cardShadow.opacity(selected ? (scheme == .dark ? 0.4 : 0.12) : 0),
                                radius: 1.5, y: 1))
                    .overlay(Capsule(style: .continuous)
                        .strokeBorder(selected ? LuskoTheme.hairline : Color.clear, lineWidth: 1))
                    .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title(tab))
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(3)
        .background(Capsule(style: .continuous).fill(LuskoTheme.well))
        .fixedSize()
    }

    private func title(_ tab: LuskoPlayerLibrarySection) -> String {
        tab == .queue ? LuskoPlayerStrings.upNext : tab.title
    }

    private func count(_ tab: LuskoPlayerLibrarySection) -> Int {
        switch tab {
        case .queue: return 0
        case .saved:
            return service.snapshot.sources.count
                + LuskoPlayerFeedSection.cards(feed: service.feed, enabled: service.feedEnabled).count
        case .live: return service.snapshot.live.items.count
        }
    }
}

/// The title bar's one field for every kind of link. Return or Add adds it; Paste fills it from the
/// clipboard while it is empty. What the link is and how the add went show under the tabs.
struct LuskoPlayerWindowAddField: View {
    @ObservedObject private var service = LuskoPlayerService.shared
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        let preview = LuskoPlayerAddPreview.of(draft)
        HStack(spacing: 8) {
            Image(systemName: "link")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(LuskoTheme.muted)
                .accessibilityHidden(true)
            TextField("Paste a YouTube video, playlist or stream", text: $draft,
                      prompt: Text("Paste a YouTube video, playlist or stream").foregroundColor(LuskoTheme.muted))
                .textFieldStyle(.plain)
                .labelsHidden()
                .font(.system(size: 12.5))
                .foregroundStyle(LuskoTheme.ink)
                .focused($focused)
                .onSubmit(submit)
                .accessibilityLabel(LuskoPlayerStrings.addPlaceholder)
            if draft.isEmpty {
                Button {
                    if let text = NSPasteboard.general.string(forType: .string) {
                        draft = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        focused = true
                    }
                } label: {
                    Text(LuskoPlayerStrings.pasteAction)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(LuskoTheme.ink2)
                        .padding(.horizontal, 8)
                        .frame(height: 20)
                        .background(Capsule(style: .continuous).fill(LuskoTheme.well))
                }
                .buttonStyle(.plain)
                .help(LuskoPlayerStrings.pasteHelp)
            } else {
                if preview.canAdd {
                    Button(action: submit) {
                        Text(LuskoPlayerStrings.addAction)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(LuskoTheme.onAccent)
                            .padding(.horizontal, 9)
                            .frame(height: 20)
                            .background(Capsule(style: .continuous).fill(LuskoTheme.accent))
                    }
                    .buttonStyle(.plain)
                    .disabled(!service.engineAvailable)
                }
                Button { draft = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(LuskoTheme.muted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear the field")
            }
        }
        .padding(.horizontal, 11)
        .frame(height: 32)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(LuskoTheme.sunk))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(focused ? LuskoTheme.accent.opacity(0.75) : LuskoTheme.line, lineWidth: 1))
        .disabled(!service.engineAvailable)
        .onChange(of: draft) { _, text in LuskoPlayerWindowDraft.shared.preview = LuskoPlayerAddPreview.of(text) }
    }

    private func submit() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard LuskoPlayerAddPreview.of(text).canAdd, service.engineAvailable else { return }
        service.add(text: text)
        draft = ""
    }
}

/// What the title bar field holds, for the status line under the tabs.
@MainActor
final class LuskoPlayerWindowDraft: ObservableObject {
    static let shared = LuskoPlayerWindowDraft()
    @Published var preview: LuskoPlayerAddPreview = .empty
}

/// The add's progress and outcome, or while typing what the link is. Nothing at all when idle and empty.
struct LuskoPlayerAddStatusLine: View {
    @ObservedObject private var service = LuskoPlayerService.shared
    @ObservedObject private var draft = LuskoPlayerWindowDraft.shared

    var body: some View {
        switch service.addStatus {
        case .working(let text):
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text(text).foregroundStyle(LuskoTheme.muted)
            }
            .font(.system(size: 11.5))
        case .done(let text):
            Label {
                Text(text).foregroundStyle(LuskoTheme.ink2)
            } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(LuskoTheme.ok)
            }
            .font(.system(size: 11.5))
            .lineLimit(2)
        case .failed(let text):
            Label {
                Text(text).foregroundStyle(LuskoTheme.bad)
            } icon: {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(LuskoTheme.bad)
            }
            .font(.system(size: 11.5))
            .fixedSize(horizontal: false, vertical: true)
        case .idle:
            if let chip = draft.preview.chip {
                HStack(spacing: 7) {
                    LuskoPlayerTypeChip(text: chip, symbol: draft.preview.symbol,
                                        color: draft.preview == .invalid ? LuskoTheme.bad : LuskoTheme.muted)
                    Text(draft.preview.sentence)
                        .font(.system(size: 11.5))
                        .foregroundStyle(LuskoTheme.muted)
                        .lineLimit(2)
                }
            }
        }
    }
}

// MARK: - Window chrome

/// Makes the hosting window's title bar the design's 52 pt bar: an empty unified toolbar centres the
/// traffic lights in it. The content already runs under the title bar (`fullSizeContentView`).
struct LuskoTallTitleBar: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, window.toolbar == nil else { return }
            let toolbar = NSToolbar(identifier: "MixerTallTitleBar")
            toolbar.showsBaselineSeparator = false
            toolbar.allowsUserCustomization = false
            window.toolbar = toolbar
            window.toolbarStyle = .unified
            window.titlebarSeparatorStyle = .none
        }
    }
}

// MARK: - Artwork colour

enum LuskoPlayerArtworkColour {
    /// The picture's average colour, weighted toward its saturated pixels so a small vivid area beats a
    /// large dull one. A letterboxed 4:3 still is read from its 16:9 middle, without the black bars.
    static func average(of image: NSImage) -> LuskoPlayerTint.RGB? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let side = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let context = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        var source = CGRect(x: 0, y: 0, width: cg.width, height: cg.height)
        if LuskoPlayerWindowLayout.letterboxZoom(width: Double(cg.width), height: Double(cg.height)) > 1 {
            source = source.insetBy(dx: 0, dy: CGFloat(cg.height) * 0.125)
        }
        guard let cropped = cg.cropping(to: source) else { return nil }
        context.interpolationQuality = .medium
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: side, height: side))
        var r = 0.0, g = 0.0, b = 0.0, total = 0.0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let pr = Double(pixels[index]) / 255, pg = Double(pixels[index + 1]) / 255, pb = Double(pixels[index + 2]) / 255
            let hsb = LuskoPlayerTint.RGB(pr, pg, pb).hsb
            let weight = 0.15 + hsb.s * hsb.v
            r += pr * weight; g += pg * weight; b += pb * weight; total += weight
        }
        guard total > 0 else { return nil }
        return LuskoPlayerTint.RGB(r / total, g / total, b / total)
    }
}

extension Color {
    init(_ rgb: LuskoPlayerTint.RGB) {
        self.init(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b, opacity: 1)
    }
}
