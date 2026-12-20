// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-P: the player's appearance options. The defaults, their persistence (read back through the
// preference keys as literal strings), the panel's blocks for every option combination, the pill's items
// and length for each style, and the pill sizes. Part of `./build.sh --test-suite=lusko-player`. Every
// expectation is a hardcoded value, never derived from the constant it pins.

import Foundation

enum LuskoPlayerLayoutTests {
    static func run(_ suite: TestSuite) {
        suite.run("PlayerLayoutTests.testDefaultsAreTheFirstRunPlayer") { testDefaults(suite) }
        suite.run("PlayerLayoutTests.testOptionsPersistAndReadBack") { testPersistence(suite) }
        suite.run("PlayerLayoutTests.testUnreadableValuesFallBackToDefaults") { testFallbacks(suite) }
        suite.run("PlayerLayoutTests.testCombinedBlocksFollowTheOptions") { testCombined(suite) }
        suite.run("PlayerLayoutTests.testSeparateViewsSplitNowPlayingFromThePlaylist") { testSeparate(suite) }
        suite.run("PlayerLayoutTests.testNowPlayingNeverSharesAViewWithThePlaylist") { testInvariant(suite) }
        suite.run("PlayerLayoutTests.testPillItemsPerStyle") { testPillItems(suite) }
        suite.run("PlayerLayoutTests.testPillLengthPerStyle") { testPillLength(suite) }
        suite.run("PlayerLayoutTests.testPillSizesAndGlyphs") { testPillSizes(suite) }
        suite.run("PlayerLayoutTests.testEmptyPanelOffersTheAddField") { testEmptyPanel(suite) }
        suite.run("PlayerLayoutTests.testPillStatePrecedence") { testPillState(suite) }
        suite.run("PlayerLayoutTests.testPillItemsPerState") { testPillItemsPerState(suite) }
        suite.run("PlayerLayoutTests.testPillGlyphsAndWordsPerState") { testPillGlyphsPerState(suite) }
        suite.run("PlayerLayoutTests.testPillLabelsShareTheBudgetTitleFirst") { testPillLabelBudget(suite) }
    }

    /// The full pill's labels share 220 pt minus 89 pt of fixed parts (131 pt) with artwork, or minus
    /// 68 pt (152 pt) without. The title is served first; the artist is shown only at 36 pt or more.
    private static func testPillLabelBudget(_ suite: TestSuite) {
        let name = "PlayerLayoutTests.testPillLabelsShareTheBudgetTitleFirst"
        suite.expect(LuskoPlayerPillLayout.fullFixedWidth(artwork: true) == 89
                     && LuskoPlayerPillLayout.fullFixedWidth(artwork: false) == 68,
                     "\(name): the fixed parts are 89pt with artwork and 68pt without")
        let short = LuskoPlayerPillLayout.labelWidths(titleNatural: 90, artistNatural: 80, artwork: true)
        suite.expect(short.title == 90 && short.artist == 41,
                     "\(name): a 90pt title keeps its width and the artist gets the 41pt left: \(short)")
        let long = LuskoPlayerPillLayout.labelWidths(titleNatural: 300, artistNatural: 60, artwork: true)
        suite.expect(long.title == 120 && long.artist == nil,
                     "\(name): a long title takes its 120pt cap and the 11pt left is too little for the artist: \(long)")
        let noArt = LuskoPlayerPillLayout.labelWidths(titleNatural: 300, artistNatural: 60, artwork: false)
        suite.expect(noArt.title == 120 && noArt.artist == nil,
                     "\(name): without artwork 32pt is left, still under the 36pt minimum: \(noArt)")
        let tiny = LuskoPlayerPillLayout.labelWidths(titleNatural: 100, artistNatural: 25, artwork: true)
        suite.expect(tiny.title == 100 && tiny.artist == 25,
                     "\(name): a short artist that fits whole is shown even under the minimum: \(tiny)")
        let none = LuskoPlayerPillLayout.labelWidths(titleNatural: 50, artistNatural: 0, artwork: true)
        suite.expect(none.title == 50 && none.artist == nil, "\(name): no artist text, no artist")
        let live = LuskoPlayerPillLayout.labelWidths(titleNatural: 300, artistNatural: 0, artwork: true, reserved: 30)
        suite.expect(live.title == 101 && live.artist == nil,
                     "\(name): 30pt kept for the word Live leaves the title 101pt, not its 120pt cap: \(live)")
    }

    private static let engineOn = true
    private static let engineOff = false

    // MARK: - Defaults and persistence

    private static func testDefaults(_ suite: TestSuite) {
        let name = "PlayerLayoutTests.testDefaultsAreTheFirstRunPlayer"
        let options = LuskoPlayerLayoutOptions()
        suite.expect(options.pillStyle == .full && options.showPillArtwork && options.showPanelArtwork && options.showPlaylist,
                     "\(name): full pill, artwork in both places, playlist shown")
        suite.expect(options.panelLayout == .separate && options.panelTab == .nowPlaying,
                     "\(name): separate views, opening on Now Playing")
    }

    /// Keys are written as literal strings here, so renaming a key in code fails this test.
    private static func testPersistence(_ suite: TestSuite) {
        let name = "PlayerLayoutTests.testOptionsPersistAndReadBack"
        let suiteName = "vorss.tests.player-layout-" + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suiteName) else { suite.expect(false, "\(name): suite"); return }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        suite.expect(LuskoPlayerLayoutDefaults.load(defaults) == LuskoPlayerLayoutOptions(),
                     "\(name): an empty store loads the defaults")
        let chosen = LuskoPlayerLayoutOptions(pillStyle: .icon, showPillArtwork: false, showPanelArtwork: false,
                                              showPlaylist: false, panelLayout: .combined, panelTab: .playlist)
        LuskoPlayerLayoutDefaults.save(chosen, defaults)
        suite.expect(LuskoPlayerLayoutDefaults.load(defaults) == chosen, "\(name): every option survives a save and a load")
        suite.expect(defaults.string(forKey: "mixerPlayerPillStyle") == "icon"
                     && defaults.bool(forKey: "mixerPlayerPillArtwork") == false
                     && defaults.bool(forKey: "mixerPlayerPanelArtwork") == false
                     && defaults.bool(forKey: "mixerPlayerShowPlaylist") == false
                     && defaults.string(forKey: "mixerPlayerPanelLayout") == "combined"
                     && defaults.string(forKey: "mixerPlayerPanelTab") == "playlist",
                     "\(name): the stored keys and values are the documented ones")
    }

    private static func testFallbacks(_ suite: TestSuite) {
        let name = "PlayerLayoutTests.testUnreadableValuesFallBackToDefaults"
        let suiteName = "vorss.tests.player-layout-fallback-" + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suiteName) else { suite.expect(false, "\(name): suite"); return }
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("bogus", forKey: "mixerPlayerPillStyle")
        defaults.set("sideways", forKey: "mixerPlayerPanelLayout")
        defaults.set("elsewhere", forKey: "mixerPlayerPanelTab")
        defaults.set("yes please", forKey: "mixerPlayerPillArtwork")
        let loaded = LuskoPlayerLayoutDefaults.load(defaults)
        suite.expect(loaded == LuskoPlayerLayoutOptions(), "\(name): unknown strings and a non-bool read as the defaults: \(loaded)")
    }

    // MARK: - Panel blocks

    private static func combined() -> LuskoPlayerLayoutOptions {
        var options = LuskoPlayerLayoutOptions()
        options.panelLayout = .combined
        return options
    }

    private static func testCombined(_ suite: TestSuite) {
        let name = "PlayerLayoutTests.testCombinedBlocksFollowTheOptions"
        suite.expect(LuskoPlayerLayout.panelBlocks(combined(), engineAvailable: engineOn)
                     == [.addField, .artwork, .title, .seek, .transport, .upNext, .laneSwitch],
                     "\(name): one column with everything on")
        var noArt = combined()
        noArt.showPanelArtwork = false
        suite.expect(LuskoPlayerLayout.panelBlocks(noArt, engineAvailable: engineOn)
                     == [.addField, .title, .seek, .transport, .upNext, .laneSwitch],
                     "\(name): no artwork removes its block and nothing else")
        var noList = combined()
        noList.showPlaylist = false
        suite.expect(LuskoPlayerLayout.panelBlocks(noList, engineAvailable: engineOn)
                     == [.addField, .artwork, .title, .seek, .transport, .laneSwitch],
                     "\(name): no playlist removes Up next, the lane switch stays")
        suite.expect(LuskoPlayerLayout.panelBlocks(combined(), engineAvailable: engineOff).first == .engineNotice,
                     "\(name): a missing engine is the first thing shown")
    }

    private static func testSeparate(_ suite: TestSuite) {
        let name = "PlayerLayoutTests.testSeparateViewsSplitNowPlayingFromThePlaylist"
        var separate = LuskoPlayerLayoutOptions()
        separate.panelLayout = .separate
        suite.expect(LuskoPlayerLayout.panelBlocks(separate, engineAvailable: engineOn)
                     == [.tabs, .artwork, .title, .seek, .transport],
                     "\(name): Now Playing has the switch, artwork, title, seek and transport")
        separate.panelTab = .playlist
        suite.expect(LuskoPlayerLayout.panelBlocks(separate, engineAvailable: engineOn)
                     == [.tabs, .addField, .laneSwitch, .upNext],
                     "\(name): Playlist has the switch, add field, lane switch and Up next")
        separate.showPlaylist = false
        suite.expect(LuskoPlayerLayout.panelBlocks(separate, engineAvailable: engineOn) == [.tabs, .addField, .laneSwitch],
                     "\(name): with the playlist hidden the Playlist view keeps the add field and lanes")
        suite.expect(LuskoPlayerLayout.panelBlocks(separate, engineAvailable: engineOff) == [.tabs, .engineNotice, .addField, .laneSwitch],
                     "\(name): the engine notice sits under the switch")
    }

    /// Nothing loaded: the now-playing blocks give way to one empty line, and Now Playing offers the add
    /// field so a first open has somewhere to paste. Up next in the combined column needs items to show.
    private static func testEmptyPanel(_ suite: TestSuite) {
        let name = "PlayerLayoutTests.testEmptyPanelOffersTheAddField"
        let firstRun = LuskoPlayerPanelContext(engineAvailable: true, hasEntry: false, hasItems: false)
        suite.expect(LuskoPlayerLayout.panelBlocks(LuskoPlayerLayoutOptions(), firstRun) == [.tabs, .emptyState, .addField],
                     "\(name): a first open on Now Playing is the switch, the empty line and the add field")
        var playlistTab = LuskoPlayerLayoutOptions()
        playlistTab.panelTab = .playlist
        suite.expect(LuskoPlayerLayout.panelBlocks(playlistTab, firstRun) == [.tabs, .addField, .laneSwitch, .upNext],
                     "\(name): the Playlist view is the same with or without a track")
        suite.expect(LuskoPlayerLayout.panelBlocks(combined(), firstRun) == [.addField, .emptyState, .laneSwitch],
                     "\(name): the combined column drops an empty Up next")
        let itemsNoCurrent = LuskoPlayerPanelContext(engineAvailable: true, hasEntry: false, hasItems: true)
        suite.expect(LuskoPlayerLayout.panelBlocks(combined(), itemsNoCurrent) == [.addField, .emptyState, .upNext, .laneSwitch],
                     "\(name): a lane with items but nothing current still lists them")
        let missing = LuskoPlayerPanelContext(engineAvailable: false, hasEntry: false, hasItems: false)
        suite.expect(LuskoPlayerLayout.panelBlocks(LuskoPlayerLayoutOptions(), missing) == [.tabs, .engineNotice],
                     "\(name): a missing engine is the whole Now Playing view: no empty line, no add field that cannot work")
        let loaded = LuskoPlayerPanelContext(engineAvailable: true, hasEntry: true, hasItems: true)
        suite.expect(LuskoPlayerLayout.panelBlocks(LuskoPlayerLayoutOptions(), loaded) == [.tabs, .artwork, .title, .seek, .transport],
                     "\(name): with a track loaded Now Playing has no add field")
    }

    /// Exhaustive over every option, both engine states and whether a track is loaded: in the separate
    /// layout, Now Playing blocks never share a view with the playlist blocks, the add field joins Now
    /// Playing only while nothing is loaded, the switch is there exactly in that layout, the empty line
    /// shows exactly when nothing is loaded and Now Playing is visible, and artwork follows its option.
    private static func testInvariant(_ suite: TestSuite) {
        let name = "PlayerLayoutTests.testNowPlayingNeverSharesAViewWithThePlaylist"
        let nowPlaying: Set<LuskoPlayerPanelBlock> = [.title, .seek, .transport]
        let playlist: Set<LuskoPlayerPanelBlock> = [.addField, .laneSwitch, .upNext]
        var checked = 0
        var violations: [String] = []
        for layout in LuskoPlayerPanelLayout.allCases {
            for tab in LuskoPlayerPanelTab.allCases {
                for playlistOn in [true, false] {
                    for artworkOn in [true, false] {
                        for engine in [true, false] {
                            for hasEntry in [true, false] {
                                var options = LuskoPlayerLayoutOptions()
                                options.panelLayout = layout
                                options.panelTab = tab
                                options.showPlaylist = playlistOn
                                options.showPanelArtwork = artworkOn
                                let context = LuskoPlayerPanelContext(engineAvailable: engine, hasEntry: hasEntry,
                                                                      hasItems: hasEntry)
                                let blocks = Set(LuskoPlayerLayout.panelBlocks(options, context))
                                let where_ = "\(layout) \(tab) playlist=\(playlistOn) art=\(artworkOn) entry=\(hasEntry)"
                                checked += 1
                                let nowVisible = layout == .combined || tab == .nowPlaying
                                if layout == .separate {
                                    let hasNow = !blocks.isDisjoint(with: nowPlaying)
                                    let hasList = !blocks.isDisjoint(with: playlist)
                                    if hasNow && hasList { violations.append("shared view: \(where_)") }
                                    if !blocks.contains(.tabs) { violations.append("no switch in separate: \(where_)") }
                                    if hasNow != (tab == .nowPlaying && hasEntry) { violations.append("wrong view content: \(where_)") }
                                    if tab == .nowPlaying && blocks.contains(.addField) != (!hasEntry && engine) {
                                        violations.append("add field on Now Playing: \(where_)")
                                    }
                                } else if blocks.contains(.tabs) {
                                    violations.append("switch shown in combined")
                                }
                                if blocks.contains(.emptyState) != (!hasEntry && nowVisible && engine) {
                                    violations.append("empty line mismatch: \(where_)")
                                }
                                if blocks.contains(.artwork) != (artworkOn && hasEntry && nowVisible) {
                                    violations.append("artwork mismatch: \(where_)")
                                }
                                if blocks.contains(.engineNotice) != !engine { violations.append("engine notice mismatch") }
                            }
                        }
                    }
                }
            }
        }
        suite.expect(checked == 64, "\(name): every combination is checked (\(checked))")
        suite.expect(violations.isEmpty, "\(name): no combination breaks the rules: \(violations.prefix(3))")
    }

    // MARK: - Pill

    private static func testPillItems(_ suite: TestSuite) {
        let name = "PlayerLayoutTests.testPillItemsPerStyle"
        var full = LuskoPlayerLayoutOptions()
        suite.expect(LuskoPlayerLayout.pillItems(full) == [.artwork, .title, .artist, .play, .next, .chevron],
                     "\(name): full with artwork is artwork, title, artist, play, next, chevron")
        full.showPillArtwork = false
        suite.expect(LuskoPlayerLayout.pillItems(full) == [.title, .artist, .play, .next, .chevron],
                     "\(name): full without artwork has no placeholder either")
        var compact = LuskoPlayerLayoutOptions()
        compact.pillStyle = .compact
        suite.expect(LuskoPlayerLayout.pillItems(compact) == [.title, .play], "\(name): compact is title and play")
        compact.showPillArtwork = true
        suite.expect(LuskoPlayerLayout.pillItems(compact) == [.title, .play], "\(name): compact ignores the artwork option")
        var icon = LuskoPlayerLayoutOptions()
        icon.pillStyle = .icon
        suite.expect(LuskoPlayerLayout.pillItems(icon) == [.icon], "\(name): icon only is one glyph")
        suite.expect(LuskoPlayerPillLayout.iconSymbol(hasEntry: false, isPlaying: false) == "music.note"
                     && LuskoPlayerPillLayout.iconSymbol(hasEntry: true, isPlaying: true) == "waveform"
                     && LuskoPlayerPillLayout.iconSymbol(hasEntry: true, isPlaying: false) == "pause.fill",
                     "\(name): the icon shows a note with nothing loaded, a waveform playing, pause bars paused")
    }

    private static func testPillLength(_ suite: TestSuite) {
        let name = "PlayerLayoutTests.testPillLengthPerStyle"
        suite.expect(LuskoPlayerPillLayout.itemLength(fitting: 21, style: .icon) == 21, "\(name): an icon takes its natural width")
        suite.expect(LuskoPlayerPillLayout.itemLength(fitting: 10, style: .icon) == 18, "\(name): an icon is held at its minimum")
        suite.expect(LuskoPlayerPillLayout.itemLength(fitting: 400, style: .icon) == 220, "\(name): an icon is still capped at 220")
        suite.expect(LuskoPlayerPillLayout.itemLength(fitting: 30, style: .full) == 48, "\(name): a full pill keeps the 48pt floor")
        suite.expect(LuskoPlayerPillLayout.itemLength(fitting: 100, style: .compact) == 100, "\(name): a compact pill is its content width")
        suite.expect(LuskoPlayerPillLayout.itemLength(fitting: 900, style: .full) == 220, "\(name): a full pill is capped at 220")
    }

    private static func testPillSizes(_ suite: TestSuite) {
        let name = "PlayerLayoutTests.testPillSizesAndGlyphs"
        suite.expect(LuskoPlayerPillLayout.artworkSide == 16 && LuskoPlayerPillLayout.artworkRadius == 4,
                     "\(name): artwork is a 16pt square with 4pt corners")
        suite.expect(LuskoPlayerPillLayout.glyphPoints == 10, "\(name): the transport glyphs are 10pt")
        suite.expect(LuskoPlayerPillLayout.stateGlyphPoints == 9, "\(name): the note beside the title is 9pt")
        suite.expect(LuskoPlayerPillLayout.chevronPoints == 8, "\(name): the chevron is 8pt")
        suite.expect(LuskoPlayerPillLayout.iconGlyphPoints == 13, "\(name): the icon-only glyph is 13pt")
        suite.expect(LuskoPlayerPillLayout.height == 22, "\(name): the pill is 22pt high")
        suite.expect(LuskoPlayerPillLayout.maximumLength == 220, "\(name): the 220pt cap is unchanged")
        suite.expect(LuskoPlayerPillLayout.buttonWidth == 18 && LuskoPlayerPillLayout.spacing == 5
                     && LuskoPlayerPillLayout.progressHeight == 2,
                     "\(name): 18pt buttons, 5pt gaps, a 2pt progress line")
    }

    /// The precedence is: missing yt-dlp, nothing loaded, a failed track, loading, then paused, live or
    /// playing. Each case flips exactly the input that should win.
    private static func testPillState(_ suite: TestSuite) {
        let name = "PlayerLayoutTests.testPillStatePrecedence"
        func state(engine: Bool = true, entry: Bool = true, playing: Bool = true, loading: Bool = false,
                   live: Bool = false, failed: Bool = false) -> LuskoPlayerPillState {
            LuskoPlayerPillState.resolve(engineAvailable: engine, hasEntry: entry, isPlaying: playing,
                                         isLoading: loading, isLive: live, failed: failed)
        }
        suite.expect(state() == .playing, "\(name): a loaded, ready, playing track is playing")
        suite.expect(state(playing: false) == .paused, "\(name): not playing is paused")
        suite.expect(state(live: true) == .live, "\(name): a playing live stream is live")
        suite.expect(state(playing: false, live: true) == .paused, "\(name): a paused live stream is paused")
        suite.expect(state(loading: true) == .loading, "\(name): playing but not ready is loading")
        suite.expect(state(playing: false, loading: true) == .paused, "\(name): loading while paused shows paused")
        suite.expect(state(loading: true, failed: true) == .error, "\(name): a failure beats loading")
        suite.expect(state(entry: false, failed: true) == .error, "\(name): a failure still shows after its track left the lane")
        suite.expect(state(entry: false) == .empty, "\(name): with nothing loaded and no failure, the pill is empty")
        suite.expect(state(engine: false, entry: false) == .engineMissing, "\(name): a missing engine beats everything")
        suite.expect(state(engine: false, failed: true) == .engineMissing, "\(name): a missing engine beats a failure")
    }

    private static func testPillItemsPerState(_ suite: TestSuite) {
        let name = "PlayerLayoutTests.testPillItemsPerState"
        let full = LuskoPlayerLayoutOptions()
        var compact = LuskoPlayerLayoutOptions()
        compact.pillStyle = .compact
        var icon = LuskoPlayerLayoutOptions()
        icon.pillStyle = .icon
        suite.expect(LuskoPlayerLayout.pillItems(full, state: .empty) == [.glyph, .title],
                     "\(name): empty full is a small note and the word Player, no buttons")
        suite.expect(LuskoPlayerLayout.pillItems(full, state: .engineMissing) == [.glyph, .title],
                     "\(name): a missing engine is a warning and its words, no buttons")
        suite.expect(LuskoPlayerLayout.pillItems(full, state: .loading) == [.spinner, .title, .play, .next, .chevron],
                     "\(name): loading swaps the artwork for a spinner")
        suite.expect(LuskoPlayerLayout.pillItems(full, state: .paused) == [.artwork, .title, .artist, .play, .next, .chevron],
                     "\(name): paused is laid out like playing")
        suite.expect(LuskoPlayerLayout.pillItems(full, state: .live) == [.artwork, .title, .live, .play, .next, .chevron],
                     "\(name): live shows the word Live where the artist was")
        suite.expect(LuskoPlayerLayout.pillItems(full, state: .error) == [.glyph, .title, .play, .chevron],
                     "\(name): a failed track is a warning, its title, play to retry and the chevron")
        suite.expect(LuskoPlayerLayout.pillItems(compact, state: .empty) == [.glyph, .title],
                     "\(name): empty compact is the note and the word")
        suite.expect(LuskoPlayerLayout.pillItems(compact, state: .loading) == [.spinner, .title, .play],
                     "\(name): loading compact adds the spinner")
        suite.expect(LuskoPlayerLayout.pillItems(compact, state: .live) == [.title, .play],
                     "\(name): live compact is title and play")
        for state in [LuskoPlayerPillState.empty, .loading, .playing, .paused, .live, .error, .engineMissing] {
            suite.expect(LuskoPlayerLayout.pillItems(icon, state: state) == [.icon], "\(name): icon only is one glyph when \(state)")
        }
    }

    private static func testPillGlyphsPerState(_ suite: TestSuite) {
        let name = "PlayerLayoutTests.testPillGlyphsAndWordsPerState"
        let icons: [(LuskoPlayerPillState, String)] = [
            (.empty, "music.note"), (.loading, "ellipsis"), (.playing, "waveform"), (.paused, "pause.fill"),
            (.live, "dot.radiowaves.left.and.right"), (.error, "exclamationmark.triangle"),
            (.engineMissing, "exclamationmark.triangle"),
        ]
        for (state, symbol) in icons {
            suite.expect(LuskoPlayerPillLayout.iconSymbol(state) == symbol, "\(name): icon for \(state) is \(symbol)")
        }
        suite.expect(LuskoPlayerPillLayout.stateSymbol(.empty) == "music.note"
                     && LuskoPlayerPillLayout.stateSymbol(.error) == "exclamationmark.triangle.fill"
                     && LuskoPlayerPillLayout.stateSymbol(.engineMissing) == "exclamationmark.triangle.fill",
                     "\(name): the glyph beside the title is a note, or a filled warning on failure")
        suite.expect(LuskoPlayerPillLayout.idleTitle(.empty) == "Player"
                     && LuskoPlayerPillLayout.idleTitle(.engineMissing) == "yt-dlp missing"
                     && LuskoPlayerPillLayout.idleTitle(.playing) == nil
                     && LuskoPlayerPillLayout.idleTitle(.error) == nil,
                     "\(name): the pill says Player when empty and yt-dlp missing when it is; otherwise the track title")
        suite.expect(LuskoPlayerPillLayout.pillTitle(.error, entryTitle: nil) == "Could not play"
                     && LuskoPlayerPillLayout.pillTitle(.error, entryTitle: "Safe From Harm") == "Safe From Harm"
                     && LuskoPlayerPillLayout.pillTitle(.playing, entryTitle: "Safe From Harm") == "Safe From Harm"
                     && LuskoPlayerPillLayout.pillTitle(.empty, entryTitle: "stale") == "Player",
                     "\(name): a failure with no track left says Could not play; otherwise the title or Player")
        suite.expect(LuskoPlayerPillLayout.showsProgress(.playing, style: .full)
                     && LuskoPlayerPillLayout.showsProgress(.paused, style: .compact)
                     && !LuskoPlayerPillLayout.showsProgress(.live, style: .full)
                     && !LuskoPlayerPillLayout.showsProgress(.loading, style: .full)
                     && !LuskoPlayerPillLayout.showsProgress(.playing, style: .icon),
                     "\(name): the progress line shows for a playing or paused track, never live, loading or icon only")
        suite.expect(LuskoPlayerPillLayout.accessibilityLabel(state: .playing, title: "Safe From Harm", artist: "Massive Attack")
                     == "Player, playing Safe From Harm, Massive Attack",
                     "\(name): VoiceOver hears the state, the title and the artist")
        suite.expect(LuskoPlayerPillLayout.accessibilityLabel(state: .paused, title: "Safe From Harm", artist: "")
                     == "Player, paused, Safe From Harm",
                     "\(name): an empty artist is left out, not read as a trailing comma")
        suite.expect(LuskoPlayerPillLayout.accessibilityLabel(state: .empty, title: nil, artist: nil)
                     == "Player, nothing playing",
                     "\(name): empty says nothing is playing")
    }
}
