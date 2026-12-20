// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-P: the menu bar pill's decisions (what it shows, where the parts sit, what a click lands on, when
// it repaints). The pill was a stack of controls that re-laid-out and re-snapshotted every display's
// status item twice a second, even paused; it is now one drawn view that repaints only on a change.
// Part of `./build.sh --test-suite=lusko-player`.
//
// Every expectation is a hardcoded value.

import CoreGraphics
import Foundation

enum LuskoPlayerPillModelTests {
    static func run(_ suite: TestSuite) {
        suite.run("PlayerPillModelTests.testContentFollowsStateAndOptions") { testContent(suite) }
        suite.run("PlayerPillModelTests.testFullPillGeometry") { testFullGeometry(suite) }
        suite.run("PlayerPillModelTests.testIdleAndIconGeometry") { testIdleAndIcon(suite) }
        suite.run("PlayerPillModelTests.testArtistDropsWhenThereIsNoRoom") { testArtistDrops(suite) }
        suite.run("PlayerPillModelTests.testHitTargets") { testHitTargets(suite) }
        suite.run("PlayerPillModelTests.testProgressLineMovesInHalfPoints") { testProgressLine(suite) }
        suite.run("PlayerPillModelTests.testGateDrawsNothingWhilePaused") { testGatePaused(suite) }
        suite.run("PlayerPillModelTests.testGateRepaintsProgressAtMostOncePerSecond") { testGatePlaying(suite) }
        suite.run("PlayerPillModelTests.testGateFullRepaintOnlyOnAChange") { testGateChange(suite) }
        suite.run("PlayerPillModelTests.testSpinnerAndCounters") { testSpinnerAndCounters(suite) }
    }

    private static func content(_ state: LuskoPlayerPillState = .playing, style: LuskoPlayerPillStyle = .full,
                                artwork: Bool = true, title: String? = "Song", artist: String? = "Band",
                                duration: Double? = 200, playing: Bool = true, engine: Bool = true,
                                hasNext: Bool = true) -> LuskoPlayerPillContent {
        var options = LuskoPlayerLayoutOptions()
        options.pillStyle = style
        options.showPillArtwork = artwork
        return .make(options: options, state: state, entryTitle: title, entryArtist: artist,
                     thumbnailURL: "https://i.ytimg.com/vi/x/default.jpg", duration: duration, isPlaying: playing,
                     engineAvailable: engine, hasNext: hasNext)
    }

    private static let measure = LuskoPlayerPillMeasure(title: 40, artist: 30, live: 24)

    private static func testContent(_ suite: TestSuite) {
        let name = "PlayerPillModelTests.testContentFollowsStateAndOptions"
        let playing = content()
        suite.expect(playing.items == [.artwork, .title, .artist, .play, .next, .chevron], "\(name): playing shows all six parts")
        suite.expect(playing.showsProgress, "\(name): playing with a duration shows progress")
        suite.expect(playing.playSymbol == "pause.fill", "\(name): playing offers pause")
        suite.expect(playing.titleAlpha == 1, "\(name): playing title is full strength")
        suite.expect(content(artist: "").items == [.artwork, .title, .play, .next, .chevron], "\(name): no artist, no artist part")
        suite.expect(!content(duration: nil).showsProgress, "\(name): no duration, no progress line")
        suite.expect(!content(duration: 0).showsProgress, "\(name): a zero duration, no progress line")
        let paused = content(.paused, playing: false)
        suite.expect(paused.playSymbol == "play.fill" && paused.titleAlpha == 0.7 && paused.showsProgress,
                     "\(name): paused offers play, reads quieter, keeps the line")
        suite.expect(content(artwork: false).items == [.title, .artist, .play, .next, .chevron], "\(name): artwork option off")
        suite.expect(content(style: .compact).items == [.title, .play], "\(name): compact is title and play")
        suite.expect(content(style: .icon).items == [.icon] && !content(style: .icon).showsProgress, "\(name): icon is one glyph, no line")
        suite.expect(content(.engineMissing, title: nil, artist: nil, engine: false).tint == .red, "\(name): missing engine is red")
        suite.expect(content(.error).tint == .orange, "\(name): an error is orange")
        suite.expect(!content(engine: false).playEnabled && !content(engine: false).nextEnabled, "\(name): no engine disables both")
        suite.expect(!content(hasNext: false).nextEnabled && content(hasNext: false).playEnabled, "\(name): last track disables next")
        suite.expect(content(.loading).showsSpinner && !content().showsSpinner, "\(name): only loading spins")
        suite.expect(content(.playing).title == "Song" && content(.empty, title: nil, artist: nil).title == LuskoPlayerStrings.title,
                     "\(name): the title is the track, or the feature's name when idle")
    }

    private static func testFullGeometry(_ suite: TestSuite) {
        let name = "PlayerPillModelTests.testFullPillGeometry"
        let geometry = LuskoPlayerPillGeometry.make(content(), measure: measure)
        suite.expect(geometry.parts.map(\.item) == [.artwork, .title, .artist, .play, .next, .chevron], "\(name): parts in order")
        suite.expect(geometry.frame(of: .artwork) == CGRect(x: 5, y: 3, width: 16, height: 16), "\(name): artwork frame")
        suite.expect(geometry.frame(of: .title) == CGRect(x: 26, y: 0, width: 40, height: 22), "\(name): title frame")
        suite.expect(geometry.frame(of: .artist) == CGRect(x: 70, y: 0, width: 30, height: 22), "\(name): artist frame")
        suite.expect(geometry.frame(of: .play) == CGRect(x: 105, y: 0, width: 18, height: 22), "\(name): play frame")
        suite.expect(geometry.frame(of: .next) == CGRect(x: 125, y: 0, width: 18, height: 22), "\(name): next frame")
        suite.expect(geometry.frame(of: .chevron) == CGRect(x: 144, y: 0, width: 12, height: 22), "\(name): chevron frame")
        suite.expect(geometry.length == 159, "\(name): the item is 159 wide (156 plus the 3 point end inset)")
        let live = LuskoPlayerPillGeometry.make(content(.live, artist: nil), measure: measure)
        suite.expect(live.parts.map(\.item) == [.artwork, .title, .live, .play, .next, .chevron], "\(name): live shows the word")
        suite.expect(live.frame(of: .live)?.width == 24, "\(name): the word keeps its own width")
    }

    private static func testIdleAndIcon(_ suite: TestSuite) {
        let name = "PlayerPillModelTests.testIdleAndIconGeometry"
        let idle = LuskoPlayerPillGeometry.make(content(.empty, title: nil, artist: nil, playing: false),
                                                measure: LuskoPlayerPillMeasure(title: 50))
        suite.expect(idle.parts.map(\.item) == [.glyph, .title], "\(name): idle is a note and the name")
        suite.expect(idle.length == 78, "\(name): 5 + 12 + 5 + 50 + 6 end inset")
        let icon = LuskoPlayerPillGeometry.make(content(style: .icon), measure: measure)
        suite.expect(icon.length == 24, "\(name): the icon pill is 4 + 16 + 4")
        let tiny = LuskoPlayerPillGeometry.make(content(.empty, title: nil, artist: nil), measure: LuskoPlayerPillMeasure())
        suite.expect(tiny.length == 48, "\(name): a pill narrower than 48 is raised to 48")
    }

    private static func testArtistDrops(_ suite: TestSuite) {
        let name = "PlayerPillModelTests.testArtistDropsWhenThereIsNoRoom"
        let crowded = LuskoPlayerPillGeometry.make(content(), measure: LuskoPlayerPillMeasure(title: 400, artist: 80, live: 24))
        suite.expect(crowded.frame(of: .title)?.width == 120, "\(name): the title is held at 120")
        suite.expect(crowded.frame(of: .artist) == nil, "\(name): 11 points of room is not enough for the artist")
        suite.expect(crowded.parts.map(\.item) == [.artwork, .title, .play, .next, .chevron], "\(name): the part list follows")
        suite.expect(crowded.length <= 220, "\(name): never wider than the placeable cap")
    }

    private static func testHitTargets(_ suite: TestSuite) {
        let name = "PlayerPillModelTests.testHitTargets"
        let c = content()
        let g = LuskoPlayerPillGeometry.make(c, measure: measure)
        suite.expect(g.target(at: CGPoint(x: 110, y: 11), content: c) == .play, "\(name): play")
        suite.expect(g.target(at: CGPoint(x: 110, y: 1), content: c) == .play, "\(name): a button is its whole column")
        suite.expect(g.target(at: CGPoint(x: 130, y: 11), content: c) == .next, "\(name): next")
        suite.expect(g.target(at: CGPoint(x: 150, y: 5), content: c) == .chevron, "\(name): chevron")
        suite.expect(g.target(at: CGPoint(x: 30, y: 11), content: c) == .body, "\(name): the title is the body")
        suite.expect(g.target(at: CGPoint(x: 124, y: 11), content: c) == .body, "\(name): the gap between buttons is the body")
        suite.expect(g.target(at: CGPoint(x: 400, y: 11), content: c) == .body, "\(name): outside everything is the body")
        let noNext = content(hasNext: false)
        suite.expect(LuskoPlayerPillGeometry.make(noNext, measure: measure).target(at: CGPoint(x: 130, y: 11), content: noNext) == .disabled,
                     "\(name): a disabled next swallows the click")
        let compact = content(style: .compact)
        let cg = LuskoPlayerPillGeometry.make(compact, measure: measure)
        suite.expect(cg.target(at: CGPoint(x: 5, y: 5), content: compact) == .body && cg.frame(of: .next) == nil,
                     "\(name): a compact pill has no next to hit")
    }

    private static func testProgressLine(_ suite: TestSuite) {
        let name = "PlayerPillModelTests.testProgressLineMovesInHalfPoints"
        let g = LuskoPlayerPillGeometry.make(content(), measure: measure)
        suite.expect(g.progressLineWidth(fraction: 0) == 0, "\(name): empty")
        suite.expect(g.progressLineWidth(fraction: 0.5) == 74.5, "\(name): half of the 149 point track")
        suite.expect(g.progressLineWidth(fraction: 1) == 149, "\(name): full")
        suite.expect(g.progressLineWidth(fraction: 7) == 149 && g.progressLineWidth(fraction: -1) == 0, "\(name): clamped")
        suite.expect(g.progressLineWidth(fraction: 0.3333) == 49.5, "\(name): rounds down to a half point")
        suite.expect(g.progressLineWidth(fraction: 0.3333) == g.progressLineWidth(fraction: 0.3340), "\(name): a sub-step move is not a move")
    }

    private static func testGatePaused(_ suite: TestSuite) {
        let name = "PlayerPillModelTests.testGateDrawsNothingWhilePaused"
        var gate = LuskoPlayerPillRepaintGate()
        let paused = content(.paused, playing: false)
        suite.expect(gate.evaluate(content: paused, line: 40, now: 0) == .full, "\(name): the first look draws")
        var drawn = 0
        for i in 1...120 where gate.evaluate(content: paused, line: 40, now: Double(i) * 0.5) != .none { drawn += 1 }
        suite.expect(drawn == 0, "\(name): 120 publishes in 60 s paused draw 0 times")
        suite.expect(gate.evaluate(content: paused, line: 60, now: 100) == .progress, "\(name): a seek while paused repaints once")
        suite.expect(gate.evaluate(content: paused, line: 60, now: 101) == .none, "\(name): and then settles")
        var idle = LuskoPlayerPillRepaintGate()
        let empty = content(.empty, title: nil, artist: nil, playing: false)
        _ = idle.evaluate(content: empty, line: 0, now: 0)
        suite.expect(idle.evaluate(content: empty, line: 30, now: 50) == .none, "\(name): an idle pill has no line to repaint")
    }

    private static func testGatePlaying(_ suite: TestSuite) {
        let name = "PlayerPillModelTests.testGateRepaintsProgressAtMostOncePerSecond"
        var gate = LuskoPlayerPillRepaintGate()
        let playing = content()
        suite.expect(gate.evaluate(content: playing, line: 0.5, now: 0) == .full, "\(name): first look")
        suite.expect(gate.evaluate(content: playing, line: 1, now: 0.5) == .none, "\(name): half a second later waits")
        suite.expect(gate.evaluate(content: playing, line: 1.5, now: 1) == .progress, "\(name): a second later repaints")
        suite.expect(gate.evaluate(content: playing, line: 2, now: 1.5) == .none, "\(name): and waits again")
        suite.expect(gate.evaluate(content: playing, line: 2, now: 2) == .progress, "\(name): the refused move lands on the next publish")
        suite.expect(gate.evaluate(content: playing, line: 2, now: 3) == .none, "\(name): no move, no repaint")
        // Worst case: the line moves on every publish for a full minute.
        var worst = LuskoPlayerPillRepaintGate()
        _ = worst.evaluate(content: playing, line: 0, now: 0)
        var painted = 0
        for i in 1...120 where worst.evaluate(content: playing, line: CGFloat(i) * 0.5, now: Double(i) * 0.5) == .progress {
            painted += 1
        }
        suite.expect(painted == 60, "\(name): 60 s of a moving line repaints 60 times")
    }

    private static func testGateChange(_ suite: TestSuite) {
        let name = "PlayerPillModelTests.testGateFullRepaintOnlyOnAChange"
        var gate = LuskoPlayerPillRepaintGate()
        let first = content()
        _ = gate.evaluate(content: first, line: 10, now: 0)
        suite.expect(gate.evaluate(content: first, line: 10, now: 0.1) == .none, "\(name): an equal content is nothing")
        suite.expect(gate.evaluate(content: content(title: "Other"), line: 10, now: 0.2) == .full, "\(name): a new title")
        suite.expect(gate.evaluate(content: content(title: "Other", playing: false), line: 10, now: 0.3) == .full, "\(name): play to pause")
        suite.expect(gate.evaluate(content: content(title: "Other", playing: false, hasNext: false), line: 10, now: 0.4) == .full,
                     "\(name): next becoming disabled")
        suite.expect(gate.evaluate(content: content(style: .compact, title: "Other", playing: false, hasNext: false), line: 10, now: 0.5) == .full,
                     "\(name): a style change")
    }

    private static func testSpinnerAndCounters(_ suite: TestSuite) {
        let name = "PlayerPillModelTests.testSpinnerAndCounters"
        suite.expect(LuskoPlayerPillSpinner.next(7) == 0 && LuskoPlayerPillSpinner.next(2) == 3, "\(name): the frame wraps at 8")
        suite.expect(LuskoPlayerPillSpinner.alpha(spoke: 3, tick: 3) == 1, "\(name): the bright spoke is opaque")
        suite.expect(abs(LuskoPlayerPillSpinner.alpha(spoke: 7, tick: 0) - 0.88) < 1e-9, "\(name): the spoke behind it is a little dimmer")
        suite.expect(abs(LuskoPlayerPillSpinner.alpha(spoke: 4, tick: 3) - 0.16) < 1e-9, "\(name): the one ahead is the dimmest")
        suite.expect(LuskoPlayerPillSpinner.interval == 0.15, "\(name): about seven frames a second")
        var counters = LuskoPlayerPillCounters()
        counters.drawPasses = 3
        counters.refreshes = 120
        suite.expect(counters.json == "{\"drawPasses\":3,\"fullInvalidations\":0,\"progressInvalidations\":0,\"spinnerInvalidations\":0,"
                     + "\"artworkInvalidations\":0,\"refreshes\":120,\"lengthWrites\":0}", "\(name): the status JSON")
        suite.expect((counters + counters).drawPasses == 6, "\(name): counters add")
    }
}
