// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-P: playlist management and settings that last. The queue reducer's repeat, play next, multi-remove
// and seeded shuffle; snapshots written before repeat and source counts existed; the add field's
// preview; the queue summary, rename and refresh rules; and that the player's preferences travel in a
// Settings backup and are not touched by installing the feature again. Part of
// `./build.sh --test-suite=lusko-player`. Every expectation is a hardcoded value.

import Foundation

enum LuskoPlayerLibraryTests {
    static func run(_ suite: TestSuite) {
        suite.run("PlayerLibraryTests.testRepeatCyclesOffAllOne") { testRepeatCycle(suite) }
        suite.run("PlayerLibraryTests.testRepeatOneRestartsTheTrack") { testRepeatOne(suite) }
        suite.run("PlayerLibraryTests.testRepeatAllWrapsAtTheEnd") { testRepeatAll(suite) }
        suite.run("PlayerLibraryTests.testSkipAfterFailureNeverWraps") { testSkipNeverWraps(suite) }
        suite.run("PlayerLibraryTests.testPlayNextMovesAfterCurrent") { testPlayNext(suite) }
        suite.run("PlayerLibraryTests.testRemoveManyLoadsOnce") { testRemoveMany(suite) }
        suite.run("PlayerLibraryTests.testShuffleOnlyTouchesUpNext") { testShuffle(suite) }
        suite.run("PlayerLibraryTests.testClearKeepsRepeatAndUndoRestoresPaused") { testClearAndUndo(suite) }
        suite.run("PlayerLibraryTests.testOldSnapshotStillLoads") { testOldSnapshot(suite) }
        suite.run("PlayerLibraryTests.testAddPreviewPerLinkKind") { testAddPreview(suite) }
        suite.run("PlayerLibraryTests.testSummaryAndDurations") { testSummary(suite) }
        suite.run("PlayerLibraryTests.testRenameAndRefreshRules") { testRenameRefresh(suite) }
        suite.run("PlayerLibraryTests.testPlayerSettingsTravelInABackup") { testBackup(suite) }
        suite.run("PlayerLibraryTests.testReinstallKeepsPlayerSettings") { testReinstall(suite) }
        suite.run("PlayerLibraryTests.testPanelChromeIsTheMenuPanels") { testChrome(suite) }
        suite.run("PlayerLibraryTests.testPlayerIsAlwaysDark") { testAlwaysDark(suite) }
    }

    /// solar.io, 2026-10-28: the player is dark all of the time. Light or dark system, the panel resolves to
    /// dark through the darkAqua appearance; the pill alone follows the menu bar.
    private static func testAlwaysDark(_ suite: TestSuite) {
        let name = "PlayerLibraryTests.testPlayerIsAlwaysDark"
        suite.expect(LuskoPlayerAppearance.panelScheme(system: .light) == .dark,
                     "\(name): with a light system the player is dark")
        suite.expect(LuskoPlayerAppearance.panelScheme(system: .dark) == .dark,
                     "\(name): with a dark system the player is dark")
        suite.expect(LuskoPlayerAppearance.appearanceName == "NSAppearanceNameDarkAqua",
                     "\(name): the popover and hosted views use darkAqua")
        suite.expect(LuskoPlayerAppearance.pillAppearanceName == nil, "\(name): the pill inherits the menu bar's appearance")
    }

    /// The numbers are the main menu panel's (`MenuPanelView`: 332 wide, 12 padding and gaps; its section
    /// switch: 12 pt bar, 4 pt padding, 8 pt tabs, 30 pt tall; `panelCard`: 10 pt corners), and the
    /// surface is the menu panel's, never the plain frosted popover.
    private static func testChrome(_ suite: TestSuite) {
        let name = "PlayerLibraryTests.testPanelChromeIsTheMenuPanels"
        suite.expect(LuskoPlayerPanelChrome.surface == .menuPanel, "\(name): the panel paints the menu panel's surface, not the popover material")
        suite.expect(LuskoPlayerPanelChrome.width == 332 && LuskoPlayerPanelChrome.padding == 12 && LuskoPlayerPanelChrome.spacing == 12,
                     "\(name): 332 wide, 12 padding, 12 between sections")
        suite.expect(LuskoPlayerPanelChrome.cardRadius == 10 && LuskoPlayerPanelChrome.cardPadding == 10,
                     "\(name): cards are the panel's 10 pt cards")
        suite.expect(LuskoPlayerPanelChrome.tabBarRadius == 12 && LuskoPlayerPanelChrome.tabRadius == 8
                     && LuskoPlayerPanelChrome.tabHeight == 30 && LuskoPlayerPanelChrome.tabBarPadding == 4,
                     "\(name): the tab bar is the panel's section switch")
        let source = (try? String(contentsOfFile: "Sources/Vorssaint/Lusko/Bridge/Menu/LuskoMenuList.swift", encoding: .utf8)) ?? ""
        suite.expect(source.contains("static let width: CGFloat = 332") && source.contains("private let padding: CGFloat = 12"),
                     "\(name): the main panel still uses 332 and 12, so the player still matches it")
    }

    private static func entry(_ uid: String, duration: Double? = 200, origin: String? = nil,
                              url: String? = nil, kind: LuskoPlayerEntry.Kind = .video) -> LuskoPlayerEntry {
        LuskoPlayerEntry(uid: uid, kind: kind, sourceURL: url ?? "https://example.test/\(uid)", title: uid,
                         artist: nil, thumbnailURL: nil, duration: duration, originID: origin)
    }

    private static func uids(_ state: LuskoPlayerQueue.State) -> [String] { state.items.map(\.uid) }

    private static func lane(_ ids: [String], current: String?, playing: Bool = true,
                             repeatMode: LuskoPlayerRepeat = .off) -> LuskoPlayerQueue.State {
        LuskoPlayerQueue.State(items: ids.map { entry($0) }, currentUID: current, isPlaying: playing,
                               repeatMode: repeatMode)
    }

    // MARK: - Repeat

    private static func testRepeatCycle(_ suite: TestSuite) {
        let name = "PlayerLibraryTests.testRepeatCyclesOffAllOne"
        suite.expect(LuskoPlayerRepeat.off.next == .all && LuskoPlayerRepeat.all.next == .one
                     && LuskoPlayerRepeat.one.next == .off, "\(name): off, all, one, off")
        suite.expect(LuskoPlayerRepeat.one.symbol == "repeat.1" && LuskoPlayerRepeat.all.symbol == "repeat"
                     && LuskoPlayerRepeat.off.symbol == "repeat", "\(name): repeat one has its own glyph")
        let (set, effects) = LuskoPlayerQueue.reduce(lane(["a", "b"], current: "a"), .setRepeat(.one))
        suite.expect(set.repeatMode == .one && effects.isEmpty, "\(name): setting repeat changes nothing else")
    }

    private static func testRepeatOne(_ suite: TestSuite) {
        let name = "PlayerLibraryTests.testRepeatOneRestartsTheTrack"
        let (state, effects) = LuskoPlayerQueue.reduce(lane(["a", "b"], current: "a", repeatMode: .one), .ended(uid: "a"))
        suite.expect(state.currentUID == "a" && state.isPlaying && effects == [.restart],
                     "\(name): the end of the track starts it again: \(effects)")
        let (pressed, pressedEffects) = LuskoPlayerQueue.reduce(lane(["a", "b"], current: "a", repeatMode: .one), .next)
        suite.expect(pressed.currentUID == "b" && pressedEffects == [.load(entry("b"))],
                     "\(name): pressing next still moves on")
        let (lastPressed, lastEffects) = LuskoPlayerQueue.reduce(lane(["a", "b"], current: "b", repeatMode: .one), .next)
        suite.expect(lastPressed.currentUID == nil && lastEffects == [.stop],
                     "\(name): next on the last track with repeat one stops, it does not wrap")
    }

    private static func testRepeatAll(_ suite: TestSuite) {
        let name = "PlayerLibraryTests.testRepeatAllWrapsAtTheEnd"
        let (ended, endedEffects) = LuskoPlayerQueue.reduce(lane(["a", "b", "c"], current: "c", repeatMode: .all), .ended(uid: "c"))
        suite.expect(ended.currentUID == "a" && ended.isPlaying && endedEffects == [.load(entry("a"))],
                     "\(name): the last track ending goes back to the first")
        let (pressed, pressedEffects) = LuskoPlayerQueue.reduce(lane(["a", "b", "c"], current: "c", repeatMode: .all), .next)
        suite.expect(pressed.currentUID == "a" && pressedEffects == [.load(entry("a"))], "\(name): so does next")
        let (off, offEffects) = LuskoPlayerQueue.reduce(lane(["a", "b", "c"], current: "c"), .ended(uid: "c"))
        suite.expect(off.currentUID == nil && !off.isPlaying && offEffects == [.stop], "\(name): repeat off stops at the end")
        let (middle, middleEffects) = LuskoPlayerQueue.reduce(lane(["a", "b", "c"], current: "a", repeatMode: .all), .ended(uid: "a"))
        suite.expect(middle.currentUID == "b" && middleEffects == [.load(entry("b"))], "\(name): mid-queue it just advances")
    }

    /// A last track that keeps failing must not loop back to the first: with nothing playable that would
    /// retry forever.
    private static func testSkipNeverWraps(_ suite: TestSuite) {
        let name = "PlayerLibraryTests.testSkipAfterFailureNeverWraps"
        var state = lane(["a", "b"], current: "b", repeatMode: .all)
        var effects: [LuskoPlayerQueue.Effect] = []
        for _ in 0..<3 {
            (state, effects) = LuskoPlayerQueue.reduce(state, .failed(uid: "b"))
        }
        suite.expect(effects == [.skipped(uid: "b"), .stop] && state.currentUID == nil,
                     "\(name): the third failure skips and stops: \(effects)")
    }

    // MARK: - Play next, remove many, shuffle

    private static func testPlayNext(_ suite: TestSuite) {
        let name = "PlayerLibraryTests.testPlayNextMovesAfterCurrent"
        let (moved, effects) = LuskoPlayerQueue.reduce(lane(["a", "b", "c", "d"], current: "a"), .playNext(uid: "d"))
        suite.expect(uids(moved) == ["a", "d", "b", "c"] && effects.isEmpty && moved.currentUID == "a",
                     "\(name): d goes right after the current a: \(uids(moved))")
        let (middle, _) = LuskoPlayerQueue.reduce(lane(["a", "b", "c", "d"], current: "c"), .playNext(uid: "a"))
        suite.expect(uids(middle) == ["b", "c", "a", "d"], "\(name): an earlier entry moves down to after c: \(uids(middle))")
        let (idle, _) = LuskoPlayerQueue.reduce(lane(["a", "b", "c"], current: nil, playing: false), .playNext(uid: "c"))
        suite.expect(uids(idle) == ["c", "a", "b"], "\(name): with nothing current it goes to the top")
        let (same, _) = LuskoPlayerQueue.reduce(lane(["a", "b"], current: "a"), .playNext(uid: "a"))
        suite.expect(uids(same) == ["a", "b"], "\(name): the current entry stays where it is")
    }

    private static func testRemoveMany(_ suite: TestSuite) {
        let name = "PlayerLibraryTests.testRemoveManyLoadsOnce"
        let (state, effects) = LuskoPlayerQueue.reduce(lane(["a", "b", "c", "d"], current: "a"), .removeMany(["a", "b"]))
        suite.expect(uids(state) == ["c", "d"] && state.currentUID == "c",
                     "\(name): removing the current entry and the next leaves c current: \(uids(state))")
        suite.expect(effects == [.load(entry("c"))], "\(name): only c is loaded, b never is: \(effects)")
        let (quiet, quietEffects) = LuskoPlayerQueue.reduce(lane(["a", "b", "c"], current: "a"), .removeMany(["b", "c"]))
        suite.expect(uids(quiet) == ["a"] && quietEffects.isEmpty, "\(name): removing others does not touch playback")
        let (all, allEffects) = LuskoPlayerQueue.reduce(lane(["a", "b"], current: "b"), .removeMany(["a", "b"]))
        suite.expect(all.items.isEmpty && all.currentUID == nil && allEffects == [.stop], "\(name): removing all stops")
    }

    private static func testShuffle(_ suite: TestSuite) {
        let name = "PlayerLibraryTests.testShuffleOnlyTouchesUpNext"
        let start = lane(["a", "b", "c", "d", "e", "f", "g"], current: "b")
        let (once, effects) = LuskoPlayerQueue.reduce(start, .shuffleUpcoming(seed: 42))
        let (again, _) = LuskoPlayerQueue.reduce(start, .shuffleUpcoming(seed: 42))
        let (other, _) = LuskoPlayerQueue.reduce(start, .shuffleUpcoming(seed: 7))
        suite.expect(Array(uids(once).prefix(2)) == ["a", "b"] && once.currentUID == "b" && effects.isEmpty,
                     "\(name): the current entry and those before it stay put: \(uids(once))")
        suite.expect(Set(uids(once).dropFirst(2)) == ["c", "d", "e", "f", "g"], "\(name): nothing is lost or added")
        suite.expect(uids(once) != ["a", "b", "c", "d", "e", "f", "g"], "\(name): seed 42 changes the order")
        suite.expect(uids(once) == uids(again) && uids(once) != uids(other), "\(name): a seed gives one order")
        suite.expect(uids(once) == ["a", "b", "f", "d", "e", "c", "g"], "\(name): seed 42's order is pinned: \(uids(once))")
        let (single, _) = LuskoPlayerQueue.reduce(lane(["a", "b"], current: "a"), .shuffleUpcoming(seed: 42))
        suite.expect(uids(single) == ["a", "b"], "\(name): one entry up next has nothing to shuffle")
    }

    private static func testClearAndUndo(_ suite: TestSuite) {
        let name = "PlayerLibraryTests.testClearKeepsRepeatAndUndoRestoresPaused"
        var before = lane(["a", "b", "c"], current: "b", repeatMode: .all)
        before.retried = ["b"]
        let (cleared, effects) = LuskoPlayerQueue.reduce(before, .clear)
        suite.expect(cleared.items.isEmpty && cleared.repeatMode == .all && effects == [.stop],
                     "\(name): clear empties the lane, keeps repeat all, stops")
        let restored = LuskoPlayerLibrary.restoredAfterClear(before)
        suite.expect(uids(restored) == ["a", "b", "c"] && restored.currentUID == "b" && !restored.isPlaying
                     && restored.retried.isEmpty && restored.repeatMode == .all,
                     "\(name): undo puts back the entries, the place and repeat, paused, with no retry state")
    }

    // MARK: - Persistence

    /// A state.json written by the first player release: no `repeatMode`, sources without a count or date.
    private static func testOldSnapshot(_ suite: TestSuite) {
        let name = "PlayerLibraryTests.testOldSnapshotStillLoads"
        let old = """
        {
          "lane" : "queue",
          "live" : { "isPlaying" : false, "items" : [ ], "retried" : [ ] },
          "queue" : {
            "currentUID" : "u1",
            "isPlaying" : true,
            "items" : [ { "kind" : "video", "sourceURL" : "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
                          "title" : "Never Gonna Give You Up", "uid" : "u1", "duration" : 213 } ],
            "retried" : [ "u1" ]
          },
          "sources" : [ { "id" : "s1", "kind" : "playlist",
                          "sourceURL" : "https://www.youtube.com/playlist?list=PLx", "title" : "Mix" } ],
          "taste" : [ ],
          "version" : 1
        }
        """
        let directory = NSTemporaryDirectory() + "lusko-player-old-" + UUID().uuidString
        defer { try? FileManager.default.removeItem(atPath: directory) }
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let path = directory + "/state.json"
        FileManager.default.createFile(atPath: path, contents: Data(old.utf8))
        let loaded = LuskoPlayerStore(path: path).load()
        suite.expect(loaded.queue.items.first?.title == "Never Gonna Give You Up" && loaded.queue.currentUID == "u1",
                     "\(name): the queue comes back")
        suite.expect(loaded.queue.repeatMode == .off && !loaded.queue.isPlaying, "\(name): repeat reads as off, paused")
        suite.expect(loaded.sources.first?.title == "Mix" && loaded.sources.first?.entryCount == nil
                     && loaded.sources.first?.addedAt == nil, "\(name): the saved playlist comes back, count unknown")
        suite.expect(FileManager.default.fileExists(atPath: path), "\(name): the file was read, not moved aside")

        var next = loaded
        next.queue.repeatMode = .one
        next.sources[0].entryCount = 182
        LuskoPlayerStore(path: path).save(next)
        let again = LuskoPlayerStore(path: path).load()
        suite.expect(again.queue.repeatMode == .one && again.sources.first?.entryCount == 182,
                     "\(name): repeat and the count survive a save and a load")
        let odd = old.replacingOccurrences(of: "\"retried\" : [ \"u1\" ]", with: "\"retried\" : [ ], \"repeatMode\" : \"sideways\"")
        FileManager.default.createFile(atPath: path, contents: Data(odd.utf8))
        suite.expect(LuskoPlayerStore(path: path).load().queue.repeatMode == .off, "\(name): an unknown repeat reads as off")
    }

    // MARK: - Add field, summary, rename, refresh

    private static func testAddPreview(_ suite: TestSuite) {
        let name = "PlayerLibraryTests.testAddPreviewPerLinkKind"
        let cases: [(String, LuskoPlayerAddPreview, String?)] = [
            ("", .empty, nil),
            ("   ", .empty, nil),
            ("https://www.youtube.com/watch?v=dQw4w9WgXcQ", .video, "Video"),
            ("https://youtu.be/dQw4w9WgXcQ?t=42", .video, "Video"),
            ("https://www.youtube.com/playlist?list=PLFgquLnL59alCl_2TQvOiD5Vgm1hCaGSI", .playlist, "Playlist"),
            ("https://radio.example.org/live.mp3", .stream, "Stream"),
            ("not a link", .invalid, "Not a link"),
        ]
        for (text, expected, chip) in cases {
            let preview = LuskoPlayerAddPreview.of(text)
            suite.expect(preview == expected && preview.chip == chip, "\(name): \(text.debugDescription) is \(expected): \(preview)")
        }
        suite.expect(LuskoPlayerAddPreview.playlist.sentence == "Adds every video to the queue and keeps the playlist under Saved.",
                     "\(name): the playlist sentence says it is saved too")
        suite.expect(LuskoPlayerAddPreview.video.canAdd && !LuskoPlayerAddPreview.invalid.canAdd && !LuskoPlayerAddPreview.empty.canAdd,
                     "\(name): Add is only on for a usable link")
    }

    private static func testSummary(_ suite: TestSuite) {
        let name = "PlayerLibraryTests.testSummaryAndDurations"
        suite.expect(LuskoPlayerLibrary.summary([]) == "Empty", "\(name): empty")
        suite.expect(LuskoPlayerLibrary.summary([entry("a", duration: 213)]) == "1 track · 3 min", "\(name): one track")
        let long = [entry("a", duration: 12_813), entry("b", duration: 30_600), entry("c", duration: 213)]
        suite.expect(LuskoPlayerLibrary.summary(long) == "3 tracks · 12 h 7 min", "\(name): hours and minutes: \(LuskoPlayerLibrary.summary(long))")
        let streams = [entry("x", duration: nil, kind: .stream), entry("y", duration: nil, kind: .stream)]
        suite.expect(LuskoPlayerLibrary.summary(streams) == "2 streams", "\(name): streams have no length")
        suite.expect(LuskoPlayerLibrary.summary([entry("a", duration: 30)]) == "1 track", "\(name): under a minute shows no time")
    }

    private static func testRenameRefresh(_ suite: TestSuite) {
        let name = "PlayerLibraryTests.testRenameAndRefreshRules"
        suite.expect(LuskoPlayerLibrary.renamed("  Focus  ", keeping: "Mix") == "Focus", "\(name): a rename is trimmed")
        suite.expect(LuskoPlayerLibrary.renamed("   ", keeping: "Mix") == "Mix", "\(name): a blank rename keeps the name")
        suite.expect(LuskoPlayerLibrary.renamed(String(repeating: "x", count: 120), keeping: "Mix").count == 80,
                     "\(name): a name is at most 80 characters")
        let lane = [entry("q1", origin: "s1", url: "https://v/1"), entry("q2", origin: "s1", url: "https://v/2"),
                    entry("q3", origin: "other", url: "https://v/3")]
        let fetched = [entry("f1", origin: "s1", url: "https://v/1"), entry("f3", origin: "s1", url: "https://v/3"),
                       entry("f4", origin: "s1", url: "https://v/4"), entry("f4b", origin: "s1", url: "https://v/4")]
        let fresh = LuskoPlayerLibrary.newEntries(fetched: fetched, lane: lane, originID: "s1")
        suite.expect(fresh.map(\.uid) == ["f3", "f4"],
                     "\(name): a refresh adds what this source has not queued, once each: \(fresh.map(\.uid))")
        let playlist = LuskoPlayerSavedSource(id: "s", kind: .playlist, sourceURL: "https://www.youtube.com/playlist?list=PL",
                                              title: "Mix", entryCount: 182)
        let stream = LuskoPlayerSavedSource(id: "t", kind: .stream, sourceURL: "https://radio.example.org/live", title: "Radio")
        let bare = entry("v", url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
        suite.expect(LuskoPlayerLibrary.artworkURL(for: bare) == "https://i.ytimg.com/vi/dQw4w9WgXcQ/mqdefault.jpg",
                     "\(name): a video with no thumbnail gets YouTube's still for its id")
        var own = bare
        own.thumbnailURL = "https://i.ytimg.com/vi/x/hq.jpg"
        suite.expect(LuskoPlayerLibrary.artworkURL(for: own) == "https://i.ytimg.com/vi/x/hq.jpg", "\(name): its own wins")
        suite.expect(LuskoPlayerLibrary.artworkURL(for: entry("s", duration: nil, url: "https://radio.example.org/a", kind: .stream)) == nil,
                     "\(name): a stream has no picture")
        suite.expect(LuskoPlayerArtworkPolicy.safeThumbnail("https://i.ytimg.com/vi/dQw4w9WgXcQ/mqdefault.jpg") != nil,
                     "\(name): the fallback passes the artwork allowlist")
        suite.expect(LuskoPlayerLibrary.sourceDetail(playlist) == "Playlist · 182 videos"
                     && LuskoPlayerLibrary.sourceDetail(stream) == "Stream · radio.example.org",
                     "\(name): each saved card says what it is")
    }

    // MARK: - Settings that last

    private static let playerKeys: [String] = [
        "mixerPlayerPillEnabled", "mixerPlayerPillStyle", "mixerPlayerPillArtwork", "mixerPlayerPanelArtwork",
        "mixerPlayerShowPlaylist", "mixerPlayerPanelLayout", "mixerPlayerPanelTab", "mixerPlayerFeedURL",
    ]

    /// Registered keys are what a Settings backup carries, so every player preference must be registered,
    /// with its first-run value, and survive an export and import.
    private static func testBackup(_ suite: TestSuite) {
        let name = "PlayerLibraryTests.testPlayerSettingsTravelInABackup"
        let registered = LuskoPlayerDefaults.registered
        suite.expect(Set(registered.keys) == Set(playerKeys), "\(name): exactly the eight player keys are registered: \(registered.keys.sorted())")
        suite.expect(registered["mixerPlayerPillEnabled"] as? Bool == true
                     && registered["mixerPlayerPillStyle"] as? String == "full"
                     && registered["mixerPlayerPanelLayout"] as? String == "separate"
                     && registered["mixerPlayerPanelTab"] as? String == "nowPlaying"
                     && registered["mixerPlayerShowPlaylist"] as? Bool == true,
                     "\(name): the registered values are the first-run choices")
        let exported = SettingsBackupSupport.exportKeys()
        let missing = playerKeys.filter { !exported.contains($0) }
        suite.expect(missing.isEmpty, "\(name): a Settings backup carries every player key; missing \(missing)")
        let chosen: [String: Any] = [
            "mixerPlayerPillEnabled": false, "mixerPlayerPillStyle": "icon", "mixerPlayerPillArtwork": false,
            "mixerPlayerPanelArtwork": false, "mixerPlayerShowPlaylist": false,
            "mixerPlayerPanelLayout": "combined", "mixerPlayerPanelTab": "playlist",
        ]
        let backup = SettingsBackupSupport.payload(appVersion: "test") { chosen[$0] }
        let restored = SettingsBackupSupport.sanitizedSettings(from: backup) ?? [:]
        suite.expect(restored["mixerPlayerPillStyle"] as? String == "icon"
                     && restored["mixerPlayerPillEnabled"] as? Bool == false
                     && restored["mixerPlayerPanelLayout"] as? String == "combined"
                     && restored["mixerPlayerShowPlaylist"] as? Bool == false,
                     "\(name): the owner's choices come back from a backup")
    }

    /// Installing the Player again runs `enableOnFirstInstall` and writes its availability key. Neither may
    /// touch a player preference, so a turned-off pill stays off and a chosen style stays chosen; a
    /// first-ever install (no saved choice) still shows the pill.
    private static func testReinstall(_ suite: TestSuite) {
        let name = "PlayerLibraryTests.testReinstallKeepsPlayerSettings"
        let suiteName = "vorss.tests.player-reinstall-" + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suiteName) else { suite.expect(false, "\(name): suite"); return }
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.register(defaults: LuskoPlayerDefaults.registered)
        suite.expect(LuskoPlayerDefaults.pillEnabled(defaults), "\(name): a first-ever install shows the pill")
        suite.expect(LuskoPlayerLayoutDefaults.load(defaults) == LuskoPlayerLayoutOptions(), "\(name): and the first-run layout")

        defaults.set(false, forKey: "mixerPlayerPillEnabled")
        var chosen = LuskoPlayerLayoutOptions()
        chosen.pillStyle = .compact
        chosen.panelLayout = .combined
        LuskoPlayerLayoutDefaults.save(chosen, defaults)
        // Uninstall, then install again, the way the feature hub does it.
        defaults.set(false, forKey: AppFeature.player.availabilityKey)
        let saved = defaults.persistentDomain(forName: suiteName) ?? [:]
        AppFeature.player.enableOnFirstInstall(in: defaults, savedValues: saved)
        defaults.set(true, forKey: AppFeature.player.availabilityKey)
        suite.expect(!LuskoPlayerDefaults.pillEnabled(defaults), "\(name): the pill the owner turned off stays off")
        suite.expect(LuskoPlayerLayoutDefaults.load(defaults) == chosen, "\(name): the chosen style and layout stay")
        suite.expect(!LuskoPlayerDefaults.ownedKeys.contains(AppFeature.player.availabilityKey)
                     && AppFeature.player.enabledKeys.allSatisfy { !LuskoPlayerDefaults.ownedKeys.contains($0) },
                     "\(name): installing writes no key the player owns")
    }
}
