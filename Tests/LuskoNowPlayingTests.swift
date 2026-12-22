// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Now Playing: what is sent to a player and what is not, how a reading becomes the state every style draws, which player
// is shown, covers, the menu bar item's parts, where the mini player sits, and the German words. Expected values are
// HARDCODED. The players are `FakePlayers`, at the script boundary: nothing here can reach a real one. What no test here
// can do: macOS's own permission question, and a real song in a real player (see the VM walkthrough in the report).

import Foundation

enum LuskoNowPlayingTests {
    @discardableResult
    static func run(_ suite: TestSuite) -> Int {
        let cases: [(String, (TestSuite) -> Void)] = [
            ("testNothingAppearsUntilItIsAdded", registration),
            ("testEveryChoiceSurvivesARestart", options),
            ("testAClosedPlayerIsSentNothing", closedPlayer),
            ("testAPlayerMacOSHasNotAllowedIsSentNothing", notAllowed),
            ("testAppleMusicIsRead", musicReading),
            ("testSpotifyIsRead", spotifyReading),
            ("testAMissingPropertyHidesItsControl", missingProperty),
            ("testAStreamedSongIsNamedByItsNotification", announcement),
            ("testAPlayerThatRefusesOrHangsIsNotAskedAgain", refusal),
            ("testEachButtonSendsItsCommand", commands),
            ("testTheEventsNameTheRightObjects", events),
            ("testWhichPlayerIsShown", chooser),
            ("testAnOrdinaryPollRedrawsNothing", polling),
            ("testTheClock", clock),
            ("testCoversComeOnlyFromSpotifysHosts", coverHosts),
            ("testAnOversizedCoverIsNotDecoded", coverSize),
            ("testACoverIsReadOncePerSong", coverGate),
            ("testACoverForTheSongBeforeIsDropped", lateCover),
            ("testEachStyleInTheMenuBar", bar),
            ("testLongWordsAreCutToTheChosenLength", truncation),
            ("testAClickLandsOnTheRightButton", hitTest),
            ("testTheMiniPlayerStaysOnAScreen", miniPlacement),
            ("testGermanHasItsOwnWords", german),
        ]
        for (name, body) in cases { suite.run("LuskoNowPlayingTests.\(name)") { body(suite) } }
        return cases.count
    }

    // MARK: Fixtures

    /// The parts of each installed dictionary this tool uses, with its real codes (Music 1.7.2, Spotify 1.3.9).
    private static let musicDictionary = """
        <dictionary><suite name="Music Suite" code="hook">
        <command name="next track" code="hookNext"/><command name="previous track" code="hookPrev"/>
        <command name="pause" code="hookPaus"/><command name="playpause" code="hookPlPs"/>
        <command name="play" code="hookPlay"><direct-parameter type="specifier" optional="yes"/></command>
        <class name="application" code="capp"><property name="player position" code="pPos" type="real"/>
        <property name="shuffle enabled" code="pShE" type="boolean"/></class></suite></dictionary>
        """
    private static let spotifyDictionary = """
        <dictionary><suite name="Spotify Suite" code="spfy">
        <command name="next track" code="spfyNext"/><command name="previous track" code="spfyPrev"/>
        <command name="pause" code="spfyPaus"/><command name="playpause" code="spfyPlPs"/>
        <command name="play" code="spfyPlay"/>
        <class name="application" code="capp"><property name="player position" code="pPos" type="real"/>
        <property name="shuffling" code="pShu" type="boolean"/></class></suite></dictionary>
        """

    private static func capabilities(_ app: LuskoNowPlayingApp) -> NotchMusicAutomationCapabilities {
        NotchMusicAutomationCapabilities.parse(Data((app == .music ? musicDictionary : spotifyDictionary).utf8))
            ?? NotchMusicAutomationCapabilities()
    }

    /// Two players that answer from a table and remember everything they were sent.
    private final class FakePlayers: LuskoNowPlayingPort, @unchecked Sendable {
        var installed: Set<LuskoNowPlayingApp> = [.music, .spotify]
        var running: Set<LuskoNowPlayingApp> = []
        var access: [LuskoNowPlayingApp: LuskoNowPlayingAccess] = [.music: .granted, .spotify: .granted]
        var dictionary: [LuskoNowPlayingApp: NotchMusicAutomationCapabilities] = [
            .music: LuskoNowPlayingTests.capabilities(.music), .spotify: LuskoNowPlayingTests.capabilities(.spotify),
        ]
        var answers: [UInt32: LuskoNowPlayingReply] = [:]
        private(set) var sent: [(app: LuskoNowPlayingApp, request: LuskoNowPlayingRequest)] = []
        var onSend: ((LuskoNowPlayingRequest) -> Void)?

        func isInstalled(_ app: LuskoNowPlayingApp) -> Bool { installed.contains(app) }
        func isRunning(_ app: LuskoNowPlayingApp) -> Bool { running.contains(app) }
        func access(to app: LuskoNowPlayingApp) -> LuskoNowPlayingAccess { access[app] ?? .unknown }
        func capabilities(of app: LuskoNowPlayingApp) -> NotchMusicAutomationCapabilities? { dictionary[app] }
        func send(_ request: LuskoNowPlayingRequest, to app: LuskoNowPlayingApp) -> LuskoNowPlayingReply {
            sent.append((app, request))
            onSend?(request)
            guard case .get(let property) = request else { return .answered(nil) }
            return answers[property.code] ?? .failed(-1728)
        }

        func answer(_ code: String, _ value: LuskoNowPlayingValue?) {
            answers[LuskoNowPlayingCode.make(code)] = .answered(value)
        }
    }

    private static let noon = Date(timeIntervalSince1970: 1_800_000_000)

    private static func music() -> FakePlayers {
        let players = FakePlayers()
        players.running = [.music]
        players.answer("pPlS", .code(LuskoNowPlayingCode.make("kPSP")))
        players.answer("pPos", .number(61.5))
        players.answer("pnam", .text("Harvest Moon"))
        players.answer("pArt", .text("Neil Young"))
        players.answer("pAlb", .text("Harvest Moon"))
        players.answer("pDur", .number(303.2))
        players.answer("pPIS", .text("9F1C"))
        players.answer("pShE", .flag(true))
        players.answer("pRpt", .code(LuskoNowPlayingCode.make("kRp1")))
        return players
    }

    private static func spotify() -> FakePlayers {
        let players = FakePlayers()
        players.running = [.spotify]
        players.answer("pPlS", .code(LuskoNowPlayingCode.make("kPSp")))
        players.answer("pPos", .number(12))
        players.answer("pnam", .text("Teardrop"))
        players.answer("pArt", .text("Massive Attack"))
        players.answer("pAlb", .text("Mezzanine"))
        players.answer("pDur", .number(330_773))
        players.answer("ID  ", .text("spotify:track:67Hna13dNDkZvBpTXRIaOJ"))
        players.answer("aUrl", .text("http://i.scdn.co/image/ab67616d0000b273"))
        players.answer("pShu", .flag(false))
        players.answer("pRep", .flag(true))
        return players
    }

    private static func reading(_ app: LuskoNowPlayingApp = .music, playing: Bool = true, title: String = "Harvest Moon",
                                artist: String? = "Neil Young", album: String? = "Harvest Moon", position: Double? = 60,
                                controls: Set<LuskoNowPlayingReading.Control> = [.playPause, .next, .previous, .seek])
        -> LuskoNowPlayingReading {
        LuskoNowPlayingReading(app: app, playback: playing ? .playing : .paused,
                               track: LuskoNowPlayingTrack(id: title, title: title, artist: artist, album: album,
                                                           duration: 300, coverAddress: nil),
                               position: position, sampledAt: noon, shuffle: nil, repeatMode: nil, controls: controls)
    }

    // MARK: Registration and settings

    private static func registration(_ suite: TestSuite) {
        let descriptor = LuskoNowPlayingFeature.descriptor
        suite.expect(descriptor.id == "nowPlaying" && AppFeature(rawValue: "nowPlaying") != nil, "it is a registered tool")
        suite.expect(!descriptor.availableByDefault, "it is not there until someone adds it")
        suite.expect(descriptor.permissions == [.automationPlayback], "it asks only to control the two players")
        suite.expect(LuskoNavCatalog.item(forID: "nowPlaying")?.supportedPlacements == [],
                     "its own page places it, so the sidebar's picker must not")
        func wantsItem(_ change: (inout LuskoNowPlayingOptions) -> Void) -> Bool {
            var options = LuskoNowPlayingOptions()
            change(&options)
            return LuskoNowPlayingFeature.instances(options: options).contains(where: \.wantsStatusItem)
        }
        suite.expect(wantsItem { _ in }, "once added, the menu bar item is there")
        suite.expect(!wantsItem { $0.enabled = false }, "switched off, it is not")
        suite.expect(!wantsItem { $0.showInMenuBar = false; $0.miniPlayer = true }, "the mini player can be used alone")
        suite.expect(!LuskoNowPlayingOptions().miniPlayer, "nothing floats over other windows until asked to")
        suite.expect(LuskoSearchTerms.featureSynonyms["nowPlaying"]?.contains("spotify") == true, "search finds it by player")
    }

    private static func options(_ suite: TestSuite) {
        let name = "com.vorssaint.tests.now-playing"
        guard let defaults = UserDefaults(suiteName: name) else { suite.expect(false, "no test defaults"); return }
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        suite.expect(LuskoNowPlayingDefaults.load(defaults) == LuskoNowPlayingOptions(), "an empty store is the defaults")
        let changed = LuskoNowPlayingOptions(enabled: false, showInMenuBar: false, style: .buttons, miniPlayer: true,
                                             miniSize: .large, textFields: .title, textLength: .long, buttonsTitle: true,
                                             music: false, spotify: false, preference: .spotify, covers: false)
        LuskoNowPlayingDefaults.save(changed, defaults)
        suite.expect(LuskoNowPlayingDefaults.load(defaults) == changed, "every choice reads back as it was made")
        suite.expect(Set(LuskoNowPlayingDefaults.registered.keys).count == 12, "twelve choices, all in the settings backup")
        suite.expect(LuskoNowPlayingDefaults.registered[LuskoNowPlayingDefaults.miniOriginKey] == nil,
                     "where the mini player sits is about this Mac's screens and stays out of the backup")
        defaults.set("sideways", forKey: LuskoNowPlayingDefaults.styleKey)
        suite.expect(LuskoNowPlayingDefaults.load(defaults).style == .card, "an unknown style falls back to the card")

        suite.expect(LuskoNowPlayingDefaults.miniOrigin(defaults) == nil, "no place is remembered at first")
        LuskoNowPlayingDefaults.setMiniOrigin(CGPoint(x: -1200.4, y: 88.6), defaults)
        suite.expect(LuskoNowPlayingDefaults.miniOrigin(defaults) == CGPoint(x: -1200, y: 89), "a place on a left-hand screen")
        defaults.set("nan,4", forKey: LuskoNowPlayingDefaults.miniOriginKey)
        suite.expect(LuskoNowPlayingDefaults.miniOrigin(defaults) == nil, "a damaged place is ignored")
    }

    // MARK: What is sent

    private static func closedPlayer(_ suite: TestSuite) {
        let players = music()
        players.running = []
        let engine = LuskoNowPlayingEngine(port: players)
        for app in LuskoNowPlayingApp.allCases {
            let status = engine.status(of: app)
            suite.expect(!status.running && status.installed && status.reading == nil, "\(app) is closed")
            for command in [LuskoNowPlayingCommand.playPause, .next, .previous, .seek(4), .shuffle(true), .repeats(.all)] {
                suite.expect(!engine.perform(command, on: app, isPlaying: false), "\(command) does nothing to a closed player")
            }
            suite.expect(engine.coverData(from: app, for: "x") == nil, "no cover from a closed player")
        }
        suite.expect(players.sent.isEmpty, "not one event: any event would open the player")
        suite.expect(LuskoNowPlayingChooser.choose([engine.status(of: .music), engine.status(of: .spotify)])
            == .closed([.music, .spotify]), "both can be opened from the card")
        players.installed = [.music]
        suite.expect(LuskoNowPlayingChooser.choose([engine.status(of: .music), engine.status(of: .spotify)])
            == .closed([.music]), "a player that is not installed is not offered")
    }

    private static func notAllowed(_ suite: TestSuite) {
        let expected: [(LuskoNowPlayingAccess, LuskoNowPlayingState)] = [
            (.ask, .ask(.music)), (.denied, .blocked(.music)), (.unknown, .idle(.music)),
        ]
        for (access, state) in expected {
            let players = music()
            players.access[.music] = access
            let engine = LuskoNowPlayingEngine(port: players)
            suite.expect(LuskoNowPlayingChooser.choose([engine.status(of: .music)]) == state, "\(access) shows \(state)")
            suite.expect(!engine.perform(.next, on: .music, isPlaying: true), "no command while \(access)")
            suite.expect(players.sent.isEmpty, "nothing is sent while \(access), so macOS's question never appears by itself")
        }
    }

    // MARK: Reading

    private static func musicReading(_ suite: TestSuite) {
        let players = music()
        let status = LuskoNowPlayingEngine(port: players).status(of: .music, now: { noon })
        guard let reading = status.reading, let track = reading.track else { suite.expect(false, "nothing was read"); return }
        suite.expect(track == LuskoNowPlayingTrack(id: "9F1C", title: "Harvest Moon", artist: "Neil Young",
                                                   album: "Harvest Moon", duration: 303.2, coverAddress: nil), "the song: \(track)")
        suite.expect(reading.playback == .playing && reading.position == 61.5 && reading.sampledAt == noon, "playing at 1:01")
        suite.expect(reading.shuffle == true && reading.repeatMode == .one, "shuffle on, repeating this song")
        suite.expect(reading.controls == [.playPause, .next, .previous, .seek, .shuffle, .repeats], "every control")
        suite.expect(!players.sent.contains { $0.request == .get(.coverAddress) }, "Apple Music has no cover address to ask for")
        suite.expect(players.sent.allSatisfy { if case .get = $0.request { return true } else { return false } },
                     "reading changes nothing in the player")
    }

    private static func spotifyReading(_ suite: TestSuite) {
        let engine = LuskoNowPlayingEngine(port: spotify())
        guard let reading = engine.status(of: .spotify, now: { noon }).reading, let track = reading.track else {
            suite.expect(false, "nothing was read"); return
        }
        suite.expect(track.title == "Teardrop" && track.artist == "Massive Attack" && track.album == "Mezzanine", "the song")
        suite.expect(track.id == "spotify:track:67Hna13dNDkZvBpTXRIaOJ", "Spotify's own id")
        suite.expect(track.coverAddress == "http://i.scdn.co/image/ab67616d0000b273", "where the cover is")
        suite.expect(reading.playback == .paused && reading.shuffle == false && reading.repeatMode == .all, "paused, repeating")
        suite.expectClose(track.duration ?? 0, 330.773, "thousandths become seconds")

        func seconds(_ length: Double, _ position: Double?) -> Double? {
            LuskoNowPlayingEngine.seconds(length, app: .spotify, position: position)
        }
        suite.expect(seconds(240, 12) == 240, "a length in seconds, as Spotify's dictionary says, stays")
        suite.expect(seconds(10_800, 5_000) == 10_800, "a three hour episode in seconds: its position is past 10.8 s")
        suite.expect(seconds(0, 0) == nil, "no length")
        suite.expect(LuskoNowPlayingEngine.seconds(10_800, app: .music, position: 1) == 10_800, "Apple Music always says seconds")
    }

    private static func missingProperty(_ suite: TestSuite) {
        let players = spotify()
        players.dictionary[.spotify]?.shuffle = nil
        players.dictionary[.spotify]?.commands["previous track"] = nil
        for code in ["pShu", "pRep", "pArt"] { players.answers[LuskoNowPlayingCode.make(code)] = nil }
        guard let reading = LuskoNowPlayingEngine(port: players).status(of: .spotify).reading else {
            suite.expect(false, "nothing was read"); return
        }
        suite.expect(reading.controls == [.playPause, .next, .seek], "the three controls it lacks are gone: \(reading.controls)")
        suite.expect(reading.track?.title == "Teardrop" && reading.track?.artist == nil, "a missing artist is left out")
        suite.expect(!players.sent.contains { $0.request == .get(LuskoNowPlayingProperty(.application, LuskoNowPlayingCode.make("pShu"))) },
                     "a property the dictionary does not declare is not asked for")

        let radio = music()
        radio.answers[LuskoNowPlayingCode.make("pDur")] = .answered(nil)
        let live = LuskoNowPlayingEngine(port: radio).status(of: .music).reading
        suite.expect(live?.track?.duration == nil && live?.controls.contains(.seek) == false, "no length, no position to drag")

        let stopped = music()
        stopped.answer("pPlS", .code(LuskoNowPlayingCode.make("kPSS")))
        let engine = LuskoNowPlayingEngine(port: stopped)
        suite.expect(LuskoNowPlayingChooser.choose([engine.status(of: .music)]) == .idle(.music), "stopped is nothing playing")
        suite.expect(stopped.sent.count == 1, "and costs one question")
    }

    private static func announcement(_ suite: TestSuite) {
        let info: [AnyHashable: Any] = ["Player State": "Playing", "Name": "Weird Fishes", "Artist": "Radiohead",
                                        "Album": "In Rainbows", "Total Time": 318_000]
        guard let announced = LuskoNowPlayingAnnouncement(app: .music, info: info) else {
            suite.expect(false, "the notification was not read"); return
        }
        suite.expect(announced.playback == .playing && announced.track?.duration == 318, "playing, 5:18 long")
        let players = music()
        for code in ["pnam", "pArt", "pAlb", "pDur", "pPIS"] { players.answers[LuskoNowPlayingCode.make(code)] = nil }
        let engine = LuskoNowPlayingEngine(port: players)
        suite.expect(engine.status(of: .music, announcement: announced).reading?.track?.title == "Weird Fishes",
                     "a streamed song Music's scripting cannot name is named by its notification")
        let paused = LuskoNowPlayingAnnouncement(app: .music, info: ["Player State": "Paused", "Name": "Old Song"])
        suite.expect(engine.status(of: .music, announcement: paused).reading?.track == nil, "an out of date notification is not used")
        suite.expect(LuskoNowPlayingAnnouncement(app: .spotify, info: ["Player State": "Playing", "Name": "A", "Duration": 1500])?
            .track?.duration == 1.5, "Spotify says it under its own key")
        suite.expect(LuskoNowPlayingAnnouncement(app: .music, info: ["Name": "A"]) == nil, "no state, no announcement")
    }

    private static func refusal(_ suite: TestSuite) {
        for code in [-1743, -1712, -600] {
            let players = music()
            players.answers[LuskoNowPlayingCode.make("pPos")] = .failed(code)
            let status = LuskoNowPlayingEngine(port: players).status(of: .music)
            suite.expect(status.reading == nil, "\(code): half a reading is no reading")
            suite.expect(players.sent.count == 2, "\(code): it stops at once instead of asking \(players.sent.count) times")
        }
    }

    private static func commands(_ suite: TestSuite) {
        func sent(_ command: LuskoNowPlayingCommand, _ app: LuskoNowPlayingApp) -> LuskoNowPlayingRequest? {
            let players = app == .music ? music() : spotify()
            suite.expect(LuskoNowPlayingEngine(port: players).perform(command, on: app, isPlaying: true), "\(app) takes \(command)")
            suite.expect(players.sent.count == 1, "one event per press")
            return players.sent.first?.request
        }
        func event(_ code: String) -> LuskoNowPlayingRequest {
            .command(.init(eventClass: LuskoNowPlayingCode.make(String(code.prefix(4))),
                           eventID: LuskoNowPlayingCode.make(String(code.suffix(4)))))
        }
        func property(_ code: String) -> LuskoNowPlayingProperty { .init(.application, LuskoNowPlayingCode.make(code)) }
        suite.expect(sent(.playPause, .music) == event("hookPlPs"), "Apple Music: play or pause")
        suite.expect(sent(.next, .music) == event("hookNext"), "Apple Music: next")
        suite.expect(sent(.previous, .music) == event("hookPrev"), "Apple Music: previous")
        suite.expect(sent(.playPause, .spotify) == event("spfyPlPs"), "Spotify: play or pause")
        suite.expect(sent(.next, .spotify) == event("spfyNext"), "Spotify: next")
        suite.expect(sent(.previous, .spotify) == event("spfyPrev"), "Spotify: previous")
        suite.expect(sent(.seek(42), .spotify) == .set(property("pPos"), .number(42)), "Spotify: 0:42")
        suite.expect(sent(.shuffle(true), .music) == .set(property("pShE"), .flag(true)), "Apple Music: shuffle")
        suite.expect(sent(.shuffle(true), .spotify) == .set(property("pShu"), .flag(true)), "Spotify: shuffle")
        suite.expect(sent(.repeats(.one), .music) == .set(property("pRpt"), .code(LuskoNowPlayingCode.make("kRp1"))), "repeat one")
        suite.expect(sent(.repeats(.all), .music) == .set(property("pRpt"), .code(LuskoNowPlayingCode.make("kAll"))), "repeat all")
        suite.expect(sent(.repeats(.off), .spotify) == .set(property("pRep"), .flag(false)), "Spotify: repeat off")

        let engine = LuskoNowPlayingEngine(port: music())
        suite.expect(!engine.perform(.seek(.nan), on: .music, isPlaying: true), "a position that is not a number is not sent")
        suite.expect(LuskoNowPlayingRepeat.off.next(for: .spotify) == .all && LuskoNowPlayingRepeat.all.next(for: .spotify) == .off,
                     "Spotify's repeat has two settings")
        suite.expect(LuskoNowPlayingRepeat.all.next(for: .music) == .one && LuskoNowPlayingRepeat.one.next(for: .music) == .off,
                     "Apple Music's has three")
    }

    private static func events(_ suite: TestSuite) {
        guard let event = LuskoNowPlayingRequest.get(.coverRaw).event(pid: 4242) else { suite.expect(false, "no event"); return }
        suite.expect(event.eventClass == LuskoNowPlayingCode.make("core") && event.eventID == LuskoNowPlayingCode.make("getd"), "a get")
        suite.expect(event.attributeDescriptor(forKeyword: AEKeyword(keyAddressAttr))?.descriptorType == LuskoNowPlayingCode.make("kpid"),
                     "addressed to a running process, which cannot open an app")
        func key(_ object: NSAppleEventDescriptor?, _ code: String) -> NSAppleEventDescriptor? {
            object?.forKeyword(LuskoNowPlayingCode.make(code))
        }
        // raw data of (artwork 1 of (current track))
        let raw = event.paramDescriptor(forKeyword: keyDirectObject)
        let artwork = key(raw, "from"), track = key(artwork, "from")
        suite.expect(key(raw, "seld")?.typeCodeValue == LuskoNowPlayingCode.make("pRaw"), "raw data")
        suite.expect(key(artwork, "want")?.typeCodeValue == LuskoNowPlayingCode.make("cArt") && key(artwork, "seld")?.int32Value == 1,
                     "of the first artwork")
        suite.expect(key(track, "seld")?.typeCodeValue == LuskoNowPlayingCode.make("pTrk"), "of the current track")

        let position = LuskoNowPlayingProperty(.application, LuskoNowPlayingCode.make("pPos"))
        let change = LuskoNowPlayingRequest.set(position, .number(12.5)).event(pid: 4242)
        suite.expect(change?.eventID == LuskoNowPlayingCode.make("setd")
            && change?.paramDescriptor(forKeyword: AEKeyword(keyAEData))?.doubleValue == 12.5, "set player position to 12.5")
        suite.expect(LuskoNowPlayingRequest.get(.title).event(pid: 0) == nil, "no process, no event")

        // How answers come back.
        suite.expect(LuskoNowPlayingValue(.init(string: "Née")) == .text("Née"), "words")
        suite.expect(LuskoNowPlayingValue(.init(boolean: true)) == .flag(true), "a switch")
        suite.expect(LuskoNowPlayingValue(.init(int32: 7)) == .number(7) && LuskoNowPlayingValue(.init(double: 7.5)) == .number(7.5), "numbers")
        suite.expect(LuskoNowPlayingValue(.init(enumCode: LuskoNowPlayingCode.playing)) == .code(LuskoNowPlayingCode.playing), "a state")
        suite.expect(LuskoNowPlayingValue(.init(typeCode: LuskoNowPlayingCode.make("msng"))) == nil, "a missing value is no value")
    }

    // MARK: Which player

    private static func chooser(_ suite: TestSuite) {
        func status(_ app: LuskoNowPlayingApp, playing: Bool? = nil, access: LuskoNowPlayingAccess = .granted,
                    announced: Bool = false, started: TimeInterval? = nil) -> LuskoNowPlayingStatus {
            LuskoNowPlayingStatus(app: app, installed: true, running: true, access: access,
                                  reading: playing.map { reading(app, playing: $0) }, announcedPlaying: announced,
                                  startedAt: started.map { noon.addingTimeInterval($0) })
        }
        func shown(_ statuses: [LuskoNowPlayingStatus], preferred: LuskoNowPlayingApp? = nil, pinned: LuskoNowPlayingApp? = nil,
                   last: LuskoNowPlayingApp? = nil) -> LuskoNowPlayingApp? {
            LuskoNowPlayingChooser.choose(statuses, preferred: preferred, pinned: pinned, last: last).app
        }
        suite.expect(LuskoNowPlayingChooser.choose([]) == .noPlayers, "both switched off")
        suite.expect(shown([status(.music, playing: false), status(.spotify, playing: true)], last: .music) == .spotify,
                     "the one that plays wins")
        let both = [status(.music, playing: true, started: 10), status(.spotify, playing: true, started: 5)]
        suite.expect(shown(both, last: .spotify) == .music, "both playing: the one that started last")
        suite.expect(shown(both, preferred: .spotify) == .spotify, "both playing: the fixed choice")
        suite.expect(shown(both, pinned: .spotify) == .spotify, "picked by hand in the card")
        suite.expect(shown([status(.music, playing: false), status(.spotify, playing: false)], last: .spotify) == .spotify,
                     "both paused: it does not jump")
        suite.expect(shown([status(.music, playing: false), status(.spotify, access: .ask, announced: true)]) == .spotify,
                     "Spotify plays and has not been allowed yet: asking beats a paused song")
        suite.expect(shown([status(.music, playing: true), status(.spotify, access: .denied, announced: true)]) == .music,
                     "a refused player does not cover one that works")
        suite.expect(shown([status(.music), status(.spotify, playing: false)], preferred: .music) == .spotify,
                     "a paused song says more than an empty player")
        var closed = status(.spotify)
        closed.running = false
        suite.expect(shown([status(.music, playing: true), closed], pinned: .spotify) == .music, "a closed player cannot stay picked")
    }

    private static func polling(_ suite: TestSuite) {
        let before = reading(position: 60)
        var after = before
        after.sampledAt = noon.addingTimeInterval(5)
        after.position = 65.2
        suite.expect(after.showsTheSame(as: before), "five seconds later, five seconds further: nothing to redraw")
        after.position = 120
        suite.expect(!after.showsTheSame(as: before), "a jump in the player's own window shows")
        after = before
        after.playback = .paused
        suite.expect(!after.showsTheSame(as: before), "a pause shows")
        suite.expect(before.position(at: noon.addingTimeInterval(10)) == 70, "the clock runs on between readings")
        suite.expect(before.position(at: noon.addingTimeInterval(9_000)) == 300, "and stops at the song's end")
        suite.expect(reading(playing: false).position(at: noon.addingTimeInterval(10)) == 60, "paused, it stands still")
        suite.expect(before.fraction(at: noon) == 0.2, "a fifth of the way")

        suite.expect(LuskoNowPlayingPace.interval(anyRunning: false, playing: false, watched: true) == nil, "no player, no timer")
        suite.expect(LuskoNowPlayingPace.interval(anyRunning: true, playing: true, watched: false) == 5, "playing")
        suite.expect(LuskoNowPlayingPace.interval(anyRunning: true, playing: false, watched: false) == 15, "paused")
        suite.expect(LuskoNowPlayingPace.interval(anyRunning: true, playing: false, watched: true) == 2, "the card is open")
    }

    private static func clock(_ suite: TestSuite) {
        for (seconds, text) in [(0.0, "0:00"), (7.9, "0:07"), (187, "3:07"), (3_723, "1:02:03"), (-4, "0:00"), (.infinity, "0:00")] {
            suite.expect(LuskoNowPlayingClock.text(seconds) == text, "\(seconds) is \(text)")
        }
    }

    // MARK: Covers

    private static func coverHosts(_ suite: TestSuite) {
        func address(_ raw: String?) -> String? { LuskoNowPlayingCovers.address(raw)?.absoluteString }
        suite.expect(address("https://i.scdn.co/image/ab67") == "https://i.scdn.co/image/ab67", "Spotify's image host")
        suite.expect(address("http://i.scdn.co/image/ab67") == "https://i.scdn.co/image/ab67", "an old http address is asked over https")
        suite.expect(address("https://image-cdn-ak.spotifycdn.com/image/ab67") != nil, "Spotify's other image host")
        for refused in ["https://scdn.co.example.com/a", "https://evilscdn.co/a", "https://example.com/a", "file:///etc/hosts",
                        "https://user@i.scdn.co/a", "https://i.scdn.co:8443/a", "https://127.0.0.1/a", "https://i.ytimg.com/a", ""] {
            suite.expect(address(refused) == nil, "\(refused) is refused")
        }
        suite.expect(address(nil) == nil, "a local file has no cover address")
        suite.expect(LuskoPlayerArtworkPolicy.safeURL("https://i.scdn.co/image/ab67") == nil,
                     "the Player's own list of hosts did not grow")
    }

    private static func coverSize(_ suite: TestSuite) {
        suite.expect(LuskoNowPlayingCovers.accepts(width: 3000, height: 3000), "a large cover someone added is shown")
        suite.expect(LuskoNowPlayingCovers.accepts(width: 4096, height: 4096), "4096 x 4096 is the largest")
        suite.expect(!LuskoNowPlayingCovers.accepts(width: 12_000, height: 12_000), "12000 x 12000 is refused")
        suite.expect(!LuskoNowPlayingCovers.accepts(width: 4097, height: 1), "one side over is refused")
        suite.expect(!LuskoNowPlayingCovers.accepts(width: 0, height: 640), "an empty side is refused")
    }

    private static func coverGate(_ suite: TestSuite) {
        var gate = LuskoNowPlayingCoverGate()
        suite.expect(gate.shouldLoad("a"), "a new song's cover is read")
        suite.expect(!gate.shouldLoad("a"), "not twice at once")
        suite.expect(gate.finished("a", found: true) && !gate.shouldLoad("a"), "and never again once it is here")
        suite.expect(gate.shouldLoad("b"), "the next song")
        suite.expect(!gate.finished("a", found: true), "a late cover is for a song that is over")
        suite.expect(gate.finished("b", found: false) && gate.shouldLoad("b"), "none yet: asked again")
        _ = gate.finished("b", found: false)
        suite.expect(gate.shouldLoad("b"), "a third time")
        _ = gate.finished("b", found: false)
        suite.expect(!gate.shouldLoad("b"), "and then it has none")
    }

    private static func lateCover(_ suite: TestSuite) {
        let picture = Data([0xFF, 0xD8, 0xFF, 0x01])
        let players = music()
        players.answer("pRaw", .data(picture))
        let engine = LuskoNowPlayingEngine(port: players)
        suite.expect(engine.coverData(from: .music, for: "9F1C") == picture, "this song's cover")
        suite.expect(engine.coverData(from: .music, for: "0000") == nil, "the song changed while its cover was on the way")
        players.answers[LuskoNowPlayingCode.make("pRaw")] = .failed(-1728)
        players.answer("pPCT", .data(picture))
        suite.expect(engine.coverData(from: .music, for: "9F1C") == picture, "a cover only offered as a picture")
        players.answer("pPCT", .data(Data(count: 12 * 1024 * 1024 + 1)))
        suite.expect(engine.coverData(from: .music, for: "9F1C") == nil, "over 12 MB is left out")
        suite.expect(engine.coverData(from: .spotify, for: "9F1C") == nil, "Spotify hands over no picture")
    }

    // MARK: The menu bar

    private static let words = LuskoNowPlayingStrings.english
    /// Ten points a character, so the expected widths can be read off.
    private static func measure(_ text: String) -> Double { Double(text.count) * 10 }

    private static func bar(_ state: LuskoNowPlayingState, _ style: LuskoNowPlayingStyle,
                            _ change: (inout LuskoNowPlayingOptions) -> Void = { _ in }) -> LuskoNowPlayingBar {
        var options = LuskoNowPlayingOptions()
        options.style = style
        change(&options)
        return LuskoNowPlayingBar.make(state, options: options, words: words, measure: measure)
    }

    private static func bar(_ suite: TestSuite) {
        let icon = [LuskoNowPlayingBar.Part.symbol("music.quarternote.3")]
        let playing = LuskoNowPlayingState.track(reading()), paused = LuskoNowPlayingState.track(reading(playing: false))
        func parts(_ state: LuskoNowPlayingState, _ style: LuskoNowPlayingStyle,
                   _ change: (inout LuskoNowPlayingOptions) -> Void = { _ in }) -> [LuskoNowPlayingBar.Part] {
            bar(state, style, change).segments.map(\.part)
        }
        suite.expect(parts(playing, .card) == icon, "card: the icon")
        suite.expect(parts(playing, .art) == [.cover(paused: false)] && parts(paused, .art) == [.cover(paused: true)], "album cover")
        suite.expect(parts(playing, .text) { $0.textLength = .long }
            == [.symbol("music.quarternote.3"), .text("Neil Young – Harvest Moon")], "text: artist and title")
        suite.expect(parts(paused, .text) { $0.textFields = .title } == [.symbol("pause.fill"), .text("Harvest Moon")], "text, paused")
        suite.expect(parts(.track(reading(artist: nil, album: nil)), .text) { $0.textFields = .artistTitleAlbum }.last
            == .text("Harvest Moon"), "no artist and no album leaves no stray dashes")
        suite.expect(parts(playing, .buttons)
            == [.symbol("backward.fill"), .symbol("pause.fill"), .symbol("forward.fill"), .symbol("chevron.down")], "buttons")
        suite.expect(parts(paused, .buttons)[1] == .symbol("play.fill"), "buttons, paused")
        suite.expect(parts(playing, .buttons) { $0.buttonsTitle = true }.contains(.text("Harvest Moon")), "buttons with the title")
        suite.expect(parts(.track(reading(controls: [.playPause, .next])), .buttons)
            == [.symbol("pause.fill"), .symbol("forward.fill"), .symbol("chevron.down")], "a control the player lacks is not drawn")

        for state in [LuskoNowPlayingState.noPlayers, .closed([.music]), .blocked(.spotify), .ask(.music)] {
            for style in LuskoNowPlayingStyle.allCases where !(style == .text && state == .ask(.music)) {
                suite.expect(parts(state, style) == icon, "\(state) is the icon alone in \(style)")
            }
        }
        suite.expect(parts(.ask(.music), .text) == [.symbol("music.quarternote.3"), .text("Allow access")], "text can say what it needs")
        for style in [LuskoNowPlayingStyle.card, .text, .art] {
            suite.expect(parts(.idle(.music), style) == icon, "nothing playing is the icon alone in \(style)")
        }
    }

    private static func truncation(_ suite: TestSuite) {
        let long = "Godspeed You! Black Emperor"
        suite.expect(LuskoNowPlayingBar.fit(long, into: 120, measure: measure) == "Godspeed Yo…", "twelve characters fit")
        suite.expect(LuskoNowPlayingBar.fit(long, into: 100, measure: measure) == "Godspeed…", "no space before the dots")
        suite.expect(LuskoNowPlayingBar.fit("Björk – Army of Me", into: 80, measure: measure) == "Björk…", "nor a dash with nothing after it")
        suite.expect(LuskoNowPlayingBar.fit("Short", into: 120, measure: measure) == "Short", "a short name is left alone")
        suite.expect(LuskoNowPlayingBar.fit("👩‍👩‍👧‍👦👩‍👩‍👧‍👦👩‍👩‍👧‍👦", into: 20, measure: measure) == "👩‍👩‍👧‍👦…", "a character is never cut in half")
        let playing = LuskoNowPlayingState.track(reading())
        suite.expect(bar(playing, .text) { $0.textLength = .short }.width == 147, "\"Neil Young…\" is 110, the sign 25 and the edges 12")
        suite.expect(LuskoNowPlayingTextLength.allCases.map(\.points) == [120, 210, 300], "the three lengths")
        var titled = LuskoNowPlayingOptions()
        titled.style = .buttons
        titled.buttonsTitle = true
        let preview = LuskoNowPlayingBar.make(playing, options: titled, words: words, room: 200, measure: measure)
        suite.expect(preview.segments.contains { $0.part == .text("Harve…") } && preview.width == 194,
                     "a preview of 200 keeps its three buttons and its arrow, and cuts the title to the 66 that are left")
        // Under an open card: the width of "Neil Young…" stays 147, whatever plays next.
        func next(_ state: LuskoNowPlayingState, _ held: Double) -> LuskoNowPlayingBar? {
            var options = LuskoNowPlayingOptions()
            options.style = .text
            return LuskoNowPlayingBar.make(state, options: options, words: words, room: held, measure: measure).held(to: held)
        }
        suite.expect(next(playing, 147)?.segments.last?.part == .text("Neil Young…") && next(playing, 147)?.width == 147, "a longer text is cut")
        suite.expect(next(.idle(.music), 147)?.segments.map(\.part) == [.symbol("music.quarternote.3")] && next(.idle(.music), 147)?.width == 147,
                     "and an icon leaves room")
        suite.expect(next(playing, 28) == nil, "an icon has no room for words, so it stays until the card closes")
    }

    private static func hitTest(_ suite: TestSuite) {
        let playing = LuskoNowPlayingState.track(reading())
        let buttons = bar(playing, .buttons)
        suite.expect(buttons.width == 132, "three buttons of 36 and the arrow")
        suite.expect([10, 40, 80, 120].map { buttons.target(atX: $0) } == [.previous, .playPause, .next, .card], "left to right")
        suite.expect(buttons.target(atX: 35.9) == .previous && buttons.target(atX: 36) == .playPause, "no gap between two buttons")
        let idle = bar(.idle(.spotify), .buttons)
        suite.expect(idle.target(atX: 10) == nil && idle.target(atX: 40) == .playPause && idle.target(atX: 80) == nil,
                     "nothing playing: only play answers, and a dead button does not open the card")
        for style in [LuskoNowPlayingStyle.card, .text, .art] {
            suite.expect(bar(playing, style).target(atX: 2) == .card, "anywhere on \(style) opens the card")
        }
    }

    // MARK: The mini player

    private static func miniPlacement(_ suite: TestSuite) {
        let main = CGRect(x: 0, y: 0, width: 1440, height: 875), left = CGRect(x: -1920, y: 0, width: 1920, height: 1055)
        let size = LuskoNowPlayingMiniSize.medium.size
        suite.expect(size == CGSize(width: 212, height: 312), "a square cover over its caption")
        func frame(_ saved: CGPoint?, _ screens: [CGRect]) -> CGRect {
            LuskoNowPlayingMiniPlacement.frame(size: size, saved: saved, screens: screens)
        }
        suite.expect(frame(nil, [main, left]).origin == CGPoint(x: 1208, y: 20), "first time: the main screen's bottom right")
        suite.expect(frame(CGPoint(x: -1500, y: 300), [main, left]).origin == CGPoint(x: -1500, y: 300), "kept on the left screen")
        suite.expect(frame(CGPoint(x: -1500, y: 300), [main]).origin == CGPoint(x: 0, y: 300), "that screen is gone: back on the main one")
        suite.expect(frame(CGPoint(x: 1400, y: 860), [main]).origin == CGPoint(x: 1228, y: 563), "never half off a screen")
        let corner = CGRect(x: 1208, y: 20, width: 212, height: 312)
        let larger = LuskoNowPlayingMiniPlacement.resized(corner, to: LuskoNowPlayingMiniSize.large.size, in: main)
        suite.expect(larger == CGRect(x: 1148, y: 20, width: 272, height: 372), "made larger, it stays in its corner")
    }

    // MARK: Words

    private static func german(_ suite: TestSuite) {
        let en = LuskoNowPlayingStrings.english, de = LuskoNowPlayingStrings(language: .de)
        suite.expect(en.title == "Now Playing" && de.title == "Jetzt läuft", "the name")
        suite.expect(LuskoGerman.itemTitles["nowPlaying"]?.de == de.title, "the sidebar uses the same German name")
        suite.expect(LuskoGerman.featureSummaries["nowPlaying"] == de.summary, "and the same German summary")
        func all(_ words: LuskoNowPlayingStrings) -> [String] {
            let playing = LuskoNowPlayingState.track(reading(playing: false))
            return [words.title, words.summary, words.miniPlayer, words.miniNote, words.miniSize, words.menuBarSection,
                    words.desktopSection, words.showInMenuBar, words.everyStyleOpensTheCard, words.nothingShown, words.textFields,
                    words.textLength, words.buttonsTitle, words.whenBothPlay, words.covers, words.coversNote, words.allow,
                    words.allowed, words.notOpen, words.notInstalled, words.needsYourOK, words.blocked, words.openSystemSettings,
                    words.barAllow, words.askTitle, words.askBody(.music), words.waiting, words.blockedTitle(.music), words.blockedBody(.music),
                    words.idleTitle, words.idleBody(.music), words.closedTitle([]), words.closedTitle([.music]),
                    words.closedTitle([.music, .spotify]), words.closedBody([]), words.closedBody([.music]), words.noPlayersTitle,
                    words.noPlayersBody, words.open(.music), words.show(.music), words.play, words.next, words.previous,
                    words.shuffle(true), words.shuffle(false), words.repeats(.off), words.repeats(.all), words.repeats(.one),
                    words.position, words.noCover, words.player, words.settings, words.settingsMenu, words.menuBarStyle,
                    words.openCard, words.showMini, words.hideMini, words.described(playing), words.described(.ask(.music))]
                + LuskoNowPlayingStyle.allCases.map { words.note($0) } + LuskoNowPlayingMiniSize.allCases.map { words.name($0) }
                + LuskoNowPlayingTextFields.allCases.map { words.name($0) } + LuskoNowPlayingTextLength.allCases.map { words.name($0) }
                + LuskoNowPlayingPreference.allCases.map { words.name($0) }
        }
        for (english, german) in zip(all(en), all(de)) {
            suite.expect(!english.isEmpty && !german.isEmpty && english != german, "not translated: \(english)")
        }
        suite.expect(en.described(.track(reading())) == "Now Playing: Harvest Moon, Neil Young", "what VoiceOver says")
        suite.expect(en.described(.track(reading(playing: false))) == "Now Playing: Harvest Moon, Neil Young (paused)", "and when paused")
        suite.expect(en.blockedBody(.music).contains("turn on Music under Lusko"), "the name System Settings shows")
    }
}
