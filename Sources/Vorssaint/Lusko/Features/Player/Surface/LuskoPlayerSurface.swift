// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-P. The `LuskoSettingsSurface` conformance that makes the descriptor's `settingsPageID` claim
// good, and the SwiftUI views: the full player panel and the Settings page that hosts it. APP-ONLY,
// like every `Surface/` directory. The design is docs/lusko/WPP-PLAYER-DESIGN.md: what is playing is
// the first thing you see; adding and the playlist are one tab away by default; one accent (the
// system's), status colour only where it means something, one 10 pt corner radius for cards and art.

import AppKit
import SwiftUI

extension LuskoPlayerFeature: LuskoSettingsSurface {
    @MainActor
    static func settingsView(instanceID: String) -> AnyView {
        AnyView(LuskoPlayerSettingsPage(part: .settings))
    }
}

/// IA track B: the live player and the saved sources go to the Player window.
extension LuskoPlayerFeature: LuskoAppSurface {
    @MainActor
    static func appView() -> AnyView {
        // Apps window design (docs/design/apps): Now Playing on the artwork's tint beside the queue.
        AnyView(LuskoPlayerWindowView())
    }
}

/// The panel's measurements, in one place so the panel and the Settings page agree.
enum LuskoPlayerPanelMetrics {
    static let width: CGFloat = LuskoPlayerPanelChrome.width
    static let padding: CGFloat = LuskoPlayerPanelChrome.padding
    static let spacing: CGFloat = LuskoPlayerPanelChrome.spacing
    static let radius: CGFloat = LuskoPlayerPanelChrome.cardRadius
    static let playDiameter: CGFloat = 40
    static let sideGroupWidth: CGFloat = 96
    static let rowHeight: CGFloat = 40
    static let listMaxHeight: CGFloat = 248
    /// Three rows: the combined column already holds the artwork and controls, and must fit a 768 pt screen.
    static let combinedListMaxHeight: CGFloat = 130
    static let listInset: CGFloat = 8
}

// MARK: - Settings page

/// The Settings page, top to bottom: the on/off switch, the menu bar options with a live preview of the
/// real pill, the panel options, the live player itself (so every option shows its effect right there),
/// the saved sources, and the audio readout for troubleshooting.
struct LuskoPlayerSettingsPage: View {
    /// `.app` is the Player window (the live player and the saved sources), `.settings` the Settings page
    /// (the switch, menu bar, panel options and troubleshooting), `.whole` both.
    var part: LuskoAppPart = .whole
    @AppStorage(LuskoPlayerDefaults.pillEnabledKey) private var pillEnabled = true
    @ObservedObject private var service = LuskoPlayerService.shared
    @ObservedObject private var layout = LuskoPlayerLayoutStore.shared
    @State private var feedURLDraft = LuskoPlayerLayoutStore.shared.options.feedURL

    private var feedURLInvalid: Bool {
        let text = feedURLDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        return !text.isEmpty && LuskoPlayerFeedScope(text) == nil
    }

    private func commitFeedURL() {
        let text = feedURLDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.isEmpty || LuskoPlayerFeedScope(text) != nil else { return }
        feedURLDraft = text
        layout.update { $0.feedURL = text }
        service.feedAddressChanged()
    }

    var body: some View {
        Form {
            if part.showsSettings {
            Section {
                Toggle(isOn: $pillEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(LuskoPlayerStrings.settingsPillToggle)
                        Text(LuskoPlayerStrings.settingsPillNote)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .onChange(of: pillEnabled) { _, _ in service.pillPreferenceChanged() }
                if !service.engineAvailable {
                    LuskoPlayerEngineNotice(detail: LuskoPlayerStrings.settingsEngineMissing)
                }
            }

            Section {
                HStack {
                    Text(LuskoPlayerStrings.settingsPreviewLabel)
                    Spacer()
                    LuskoPlayerMenuBarPreview(options: layout.options)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Picker(LuskoPlayerStrings.settingsPillStyle, selection: option(\.pillStyle)) {
                        Text(LuskoPlayerStrings.pillStyleFull).tag(LuskoPlayerPillStyle.full)
                        Text(LuskoPlayerStrings.pillStyleCompact).tag(LuskoPlayerPillStyle.compact)
                        Text(LuskoPlayerStrings.pillStyleIcon).tag(LuskoPlayerPillStyle.icon)
                    }
                    .pickerStyle(.segmented)
                    Text(styleNote)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                Toggle(isOn: option(\.showPillArtwork)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(LuskoPlayerStrings.settingsPillArtwork)
                        Text(LuskoPlayerStrings.settingsPillArtworkNote)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(layout.options.pillStyle != .full)
            } header: {
                Text(LuskoPlayerStrings.settingsAppearanceSection)
            }
            .disabled(!pillEnabled)

            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Picker(LuskoPlayerStrings.settingsPanelLayout, selection: option(\.panelLayout)) {
                        Text(LuskoPlayerStrings.panelLayoutSeparate).tag(LuskoPlayerPanelLayout.separate)
                        Text(LuskoPlayerStrings.panelLayoutCombined).tag(LuskoPlayerPanelLayout.combined)
                    }
                    .pickerStyle(.segmented)
                    Text(layout.options.panelLayout == .separate ? LuskoPlayerStrings.panelLayoutSeparateNote
                                                                 : LuskoPlayerStrings.panelLayoutCombinedNote)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                Toggle(LuskoPlayerStrings.settingsPanelArtwork, isOn: option(\.showPanelArtwork))
                VStack(alignment: .leading, spacing: 2) {
                    Text(LuskoPlayerStrings.settingsFeedURL)
                    TextField(LuskoPlayerStrings.settingsFeedURLPlaceholder, text: $feedURLDraft)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { commitFeedURL() }
                    Text(feedURLInvalid ? LuskoPlayerStrings.settingsFeedURLInvalid : LuskoPlayerStrings.settingsFeedURLNote)
                        .font(.system(size: 11))
                        .foregroundStyle(feedURLInvalid ? Color.red : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Toggle(isOn: option(\.showPlaylist)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(LuskoPlayerStrings.settingsShowPlaylist)
                        Text(LuskoPlayerStrings.settingsShowPlaylistNote)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text(LuskoPlayerStrings.settingsPanelSection)
            }

            }

            if part.showsApp {
            Section {
                LuskoPlayerPanelView()
                    .background(RoundedRectangle(cornerRadius: LuskoPlayerPanelChrome.tabBarRadius, style: .continuous)
                        .fill(LuskoPlayerDarkSurface.card))
                    .overlay(RoundedRectangle(cornerRadius: LuskoPlayerPanelChrome.tabBarRadius, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.11), lineWidth: 0.7))
                    .playerDark()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            } header: {
                Text(LuskoPlayerStrings.settingsPlayerSection)
            } footer: {
                Text(LuskoPlayerStrings.settingsPlayerNote)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section {
                LuskoPlayerSavedList()
                    .padding(.vertical, 4)
            } header: {
                Text(LuskoPlayerStrings.settingsSourcesSection)
            } footer: {
                if !service.snapshot.sources.isEmpty {
                    Text(LuskoPlayerStrings.settingsSourcesNote)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            }

            if part.showsSettings {
            Section {
                LuskoPlayerAudioStatusRow()
            } header: {
                Text(LuskoPlayerStrings.settingsTroubleshootingSection)
            } footer: {
                Text(LuskoPlayerStrings.settingsTroubleshootingNote)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            }
        }
        .formStyle(.mixer)
    }

    private var styleNote: String {
        switch layout.options.pillStyle {
        case .full: return LuskoPlayerStrings.pillStyleFullNote
        case .compact: return LuskoPlayerStrings.pillStyleCompactNote
        case .icon: return LuskoPlayerStrings.pillStyleIconNote
        }
    }

    private func option<Value>(_ keyPath: WritableKeyPath<LuskoPlayerLayoutOptions, Value>) -> Binding<Value> {
        Binding(get: { layout.options[keyPath: keyPath] },
                set: { value in layout.update { $0[keyPath: keyPath] = value } })
    }
}

/// The real pill view on a strip the height of the menu bar, so the preview is the pill itself, not a
/// drawing of it. It follows playback and the options exactly as the menu bar item does.
struct LuskoPlayerMenuBarPreview: View {
    let options: LuskoPlayerLayoutOptions
    @ObservedObject private var service = LuskoPlayerService.shared

    var body: some View {
        LuskoPlayerPillRepresentable(options: options, revision: service.currentTime)
            .padding(.horizontal, 6)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(LuskoPlayerPillLayout.accessibilityLabel(
                state: service.pillState, title: service.currentEntry?.title, artist: service.currentEntry?.artist))
    }
}

struct LuskoPlayerPillRepresentable: NSViewRepresentable {
    let options: LuskoPlayerLayoutOptions
    /// Changes whenever the service publishes, so SwiftUI calls `updateNSView`.
    let revision: Double

    func makeNSView(context: Context) -> LuskoPlayerPillView {
        let view = LuskoPlayerPillView()
        view.update(LuskoPlayerService.shared, options: options)
        return view
    }

    func updateNSView(_ view: LuskoPlayerPillView, context: Context) {
        view.update(LuskoPlayerService.shared, options: options)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: LuskoPlayerPillView, context: Context) -> CGSize? {
        nsView.layoutSubtreeIfNeeded()
        let width = LuskoPlayerPillLayout.itemLength(fitting: nsView.fittingSize.width, style: options.pillStyle)
        return CGSize(width: width, height: LuskoPlayerPillLayout.height)
    }
}

// MARK: - Panel

/// The full player. Which blocks show, and in what order, is `LuskoPlayerLayout.panelBlocks`.
struct LuskoPlayerPanelView: View {
    /// True in the menu bar popover, where the panel paints Lusko's menu panel surface. The Settings
    /// page hosts it on its own card instead.
    var inMenuBar = false
    @ObservedObject private var service = LuskoPlayerService.shared
    @ObservedObject private var layout = LuskoPlayerLayoutStore.shared
    @State private var section: LuskoPlayerLibrarySection = .showing(LuskoPlayerService.shared.lane)

    var body: some View {
        let context = LuskoPlayerPanelContext(engineAvailable: service.engineAvailable,
                                              hasEntry: service.currentEntry != nil,
                                              hasItems: !service.active.items.isEmpty)
        let blocks = LuskoPlayerLayout.panelBlocks(layout.options, context)
        VStack(alignment: .leading, spacing: LuskoPlayerPanelMetrics.spacing) {
            ForEach(blocks, id: \.self) { block in
                if block == .upNext, layout.options.panelLayout == .combined {
                    Divider()
                }
                blockView(block, blocks: blocks)
            }
            if let notice = service.notice {
                noticeLine(notice)
            }
        }
        .padding(LuskoPlayerPanelMetrics.padding)
        .frame(width: LuskoPlayerPanelMetrics.width)
        .modifier(LuskoPlayerPanelSurface(inMenuBar: inMenuBar))
        .playerDark()
        .animation(.easeOut(duration: 0.15), value: blocks)
        // An add that lands in the other lane (a live video, a stream) shows that lane.
        .onChange(of: service.lane) { _, lane in section = .showing(lane) }
    }

    @ViewBuilder
    private func blockView(_ block: LuskoPlayerPanelBlock, blocks: [LuskoPlayerPanelBlock]) -> some View {
        switch block {
        case .tabs: tabPicker
        case .engineNotice: LuskoPlayerEngineNotice(detail: LuskoPlayerStrings.engineMissingDetail)
        case .addField: LuskoPlayerAddCard()
        case .emptyState: emptyState
        case .artwork: artwork
        case .title: titleBlock
        case .seek: seekBar
        case .transport: transport
        case .upNext:
            LuskoPlayerLibraryContent(section: section,
                                      maxListHeight: layout.options.panelLayout == .combined
                                          ? LuskoPlayerPanelMetrics.combinedListMaxHeight : LuskoPlayerPanelMetrics.listMaxHeight)
        case .laneSwitch: LuskoPlayerSectionPicker(section: $section)
        }
    }

    // MARK: Blocks

    /// Now Playing | Playlist. Only shown in the separate layout; the choice is remembered.
    private var tabPicker: some View {
        LuskoPlayerTabBar(tabs: LuskoPlayerPanelTab.allCases,
                          selection: Binding(get: { layout.options.panelTab },
                                             set: { tab in layout.update { $0.panelTab = tab } }),
                          title: { $0 == .nowPlaying ? LuskoPlayerStrings.nowPlayingTab : LuskoPlayerStrings.playlistTab })
    }

    private var emptyState: some View {
        let failed = service.pillState == .error
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                if failed {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(LuskoCloudPalette.color(.caution))
                        .accessibilityHidden(true)
                }
                Text(failed ? LuskoPlayerStrings.failedTitle : LuskoPlayerStrings.emptyTitle)
            }
            .font(.system(size: 15, weight: .semibold))
            Text(failed ? LuskoPlayerStrings.failedDetail
                        : (service.active.items.isEmpty ? LuskoPlayerStrings.emptyDetail : LuskoPlayerStrings.emptyDetailWithItems))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 2)
    }

    private var artwork: some View {
        LuskoPlayerArtworkView(urlString: service.currentEntry?.thumbnailURL,
                               placeholderSymbol: service.isLiveNow ? "dot.radiowaves.left.and.right" : "music.note")
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: LuskoPlayerPanelMetrics.radius, style: .continuous))
            .accessibilityHidden(true)
    }

    private var titleBlock: some View {
        let entry = service.currentEntry
        return VStack(alignment: .leading, spacing: 3) {
            Text(entry?.title ?? LuskoPlayerStrings.emptyTitle)
                .font(.system(size: 15, weight: .semibold))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            HStack(spacing: 8) {
                if let artist = entry?.artist, !artist.isEmpty {
                    Text(artist)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if service.isLiveNow {
                    LuskoPlayerOutlineTag(text: LuskoPlayerStrings.liveLabel, color: LuskoCloudPalette.color(.critical))
                }
            }
            stateLine
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// One quiet line under the title for loading and failure; nothing at all when playing normally.
    @ViewBuilder
    private var stateLine: some View {
        switch service.pillState {
        case .loading:
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text(LuskoPlayerStrings.loadingLabel)
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.top, 2)
        case .error:
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(LuskoCloudPalette.color(.caution))
                Text(LuskoPlayerStrings.failedLabel)
                    .foregroundStyle(.secondary)
                Button(LuskoPlayerStrings.tryAgainAction) { service.togglePlay() }
                    .buttonStyle(.link)
            }
            .font(.system(size: 11))
            .padding(.top, 2)
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var seekBar: some View {
        if service.isLiveNow {
            Label(LuskoPlayerStrings.liveCaption, systemImage: "dot.radiowaves.left.and.right")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        } else {
            HStack(spacing: 10) {
                Text(Self.clock(service.currentTime))
                    .frame(minWidth: 34, alignment: .leading)
                // The bar works in fractions so the mapping is LuskoPlayerSeek's, not the slider's.
                Slider(value: Binding(
                    get: { LuskoPlayerSeek.fraction(of: service.currentTime, duration: service.duration) },
                    set: { service.seek(to: LuskoPlayerSeek.seconds(forFraction: $0, duration: service.duration)) }),
                       in: 0...1)
                    .controlSize(.small)
                    .labelsHidden()
                    .disabled(service.duration == nil)
                    .accessibilityLabel(LuskoPlayerStrings.seekLabel)
                    .accessibilityValue(Self.clock(service.currentTime))
                Text(service.duration.map(Self.clock) ?? "--:--")
                    .frame(minWidth: 34, alignment: .trailing)
            }
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    /// Taste on the left, play and next in the middle, volume on the right. The two side groups are the
    /// same width, so the play button sits on the panel's centre line.
    private var transport: some View {
        HStack(spacing: 0) {
            HStack(spacing: 4) {
                Button(action: service.love) {
                    Image(systemName: "hand.thumbsup")
                }
                .buttonStyle(LuskoPlayerIconButtonStyle())
                .help(LuskoPlayerStrings.loveLabel)
                .accessibilityLabel(LuskoPlayerStrings.loveLabel)
                Button(action: service.notForMe) {
                    Image(systemName: "hand.thumbsdown")
                }
                .buttonStyle(LuskoPlayerIconButtonStyle())
                .help(LuskoPlayerStrings.notForMeLabel)
                .accessibilityLabel(LuskoPlayerStrings.notForMeLabel)
            }
            .frame(width: LuskoPlayerPanelMetrics.sideGroupWidth, alignment: .leading)
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                Button(action: service.togglePlay) {
                    Image(systemName: service.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .offset(x: service.isPlaying ? 0 : 1.5)
                        .frame(width: LuskoPlayerPanelMetrics.playDiameter, height: LuskoPlayerPanelMetrics.playDiameter)
                        .foregroundStyle(Color(nsColor: .windowBackgroundColor))
                        .background(Circle().fill(Color.primary))
                }
                .buttonStyle(LuskoPlayerPressStyle())
                .disabled(!service.engineAvailable)
                .help(service.isPlaying ? LuskoPlayerStrings.pauseAction : LuskoPlayerStrings.playAction)
                .accessibilityLabel(service.isPlaying ? LuskoPlayerStrings.pauseAction : LuskoPlayerStrings.playAction)
                Button(action: service.next) {
                    Image(systemName: "forward.end.fill")
                }
                .buttonStyle(LuskoPlayerIconButtonStyle(size: 15))
                .disabled(!service.engineAvailable || !hasNext)
                .help(LuskoPlayerStrings.nextAction)
                .accessibilityLabel(LuskoPlayerStrings.nextAction)
            }
            // The next button hangs off the right of the play button; this keeps play itself centred.
            .padding(.leading, 40)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Image(systemName: volumeSymbol)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                    .accessibilityHidden(true)
                Slider(value: $service.volume, in: 0...1)
                    .controlSize(.mini)
                    .labelsHidden()
                    .accessibilityLabel(LuskoPlayerStrings.volumeLabel)
            }
            .frame(width: LuskoPlayerPanelMetrics.sideGroupWidth)
        }
    }

    private var hasNext: Bool {
        (service.active.currentIndex ?? -1) + 1 < service.active.items.count
    }

    private var volumeSymbol: String {
        switch service.volume {
        case ..<0.01: return "speaker.slash.fill"
        case ..<0.34: return "speaker.wave.1.fill"
        case ..<0.67: return "speaker.wave.2.fill"
        default: return "speaker.wave.3.fill"
        }
    }

    private func noticeLine(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .transition(.opacity)
    }

    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = LuskoPlayerSeek.wholeSeconds(seconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%d:%02d", minutes, secs)
    }
}

/// The missing-yt-dlp card: a tinted fill and a plain sentence. Shown first, wherever it appears.
struct LuskoPlayerEngineNotice: View {
    let detail: String

    var body: some View {
        let color = LuskoCloudPalette.color(.critical)
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(LuskoPlayerStrings.engineMissingTitle)
                    .font(.system(size: 13, weight: .semibold))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: LuskoPlayerPanelMetrics.radius, style: .continuous)
            .fill(color.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: LuskoPlayerPanelMetrics.radius, style: .continuous)
            .strokeBorder(color.opacity(0.3), lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

/// The outline status tag (Lusko's house style): short caps, thin border, colour on text and border only.
struct LuskoPlayerOutlineTag: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 9.5, weight: .semibold))
            .tracking(0.5)
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(color.opacity(0.75), lineWidth: 1))
            .accessibilityLabel(text)
    }
}

/// A borderless glyph button with a soft round hover and a firmer pressed fill.
struct LuskoPlayerIconButtonStyle: ButtonStyle {
    var size: CGFloat = 14

    func makeBody(configuration: Configuration) -> some View {
        LuskoPlayerIconButton(configuration: configuration, size: size)
    }

    private struct LuskoPlayerIconButton: View {
        let configuration: ButtonStyleConfiguration
        let size: CGFloat
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(isEnabled ? Color.primary.opacity(0.8) : Color.secondary.opacity(0.5))
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color.primary.opacity(
                    !isEnabled ? 0 : configuration.isPressed ? 0.14 : (hovering ? 0.07 : 0))))
                .contentShape(Circle())
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }
}

/// The play button's press: a slight shrink and dim, nothing springy.
struct LuskoPlayerPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

/// A collapsed "Audio status" disclosure: what the player and the default output device report, for
/// working out why nothing is audible. Closed by default; it reads CoreAudio only while open.
struct LuskoPlayerAudioStatusRow: View {
    @ObservedObject private var service = LuskoPlayerService.shared
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(LuskoPlayerAudioDiagnostics.heading, isExpanded: $expanded) {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(LuskoPlayerAudioDiagnostics.lines(service.audioSnapshot()), id: \.self) { line in
                        Text(line)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.top, 4)
        }
    }
}


/// Lusko's menu panel surface (`panelGlassSurface()`), exactly as the main panel uses it, in the menu
/// bar; nothing in Settings, whose own card is the background there.
struct LuskoPlayerPanelSurface: ViewModifier {
    let inMenuBar: Bool

    func body(content: Content) -> some View {
        if inMenuBar, LuskoPlayerPanelChrome.surface == .menuPanel {
            content.panelGlassSurface()
        } else {
            content
        }
    }
}


extension View {
    /// The player's scheme, whatever the system's: `LuskoPlayerAppearance.panelScheme`, which is dark.
    /// SwiftUI hands the scheme to the AppKit controls it hosts (lists, sliders, menus), so they draw dark too.
    func playerDark() -> some View {
        let scheme: ColorScheme = LuskoPlayerAppearance.panelScheme(system: .light) == .dark ? .dark : .light
        return environment(\.colorScheme, scheme)
    }
}

/// The dark card colour for the player in Settings: Lusko's dark menu panel base on a dark window, so the
/// card reads as the same panel the menu bar opens.
enum LuskoPlayerDarkSurface {
    static let card: Color = {
        var resolved = NSColor.windowBackgroundColor
        NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance {
            resolved = NSColor.windowBackgroundColor.usingColorSpace(.sRGB) ?? NSColor(white: 0.16, alpha: 1)
        }
        return Color(nsColor: resolved)
    }()
}
