// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-P audio behaviour: which audio the island may tap, how the seek bar maps to time, and which
// lane a pasted video lands in. Part of `./build.sh --test-suite=lusko-player`.
//
// Every expectation is a hardcoded value, never derived from the constant it pins.

import Foundation

enum LuskoPlayerAudioTests {
    static func run(_ suite: TestSuite) {
        suite.run("PlayerAudioTests.testIslandNeverTapsLuskosOwnPlayback") { testOwnPlaybackIsNotTapped(suite) }
        suite.run("PlayerAudioTests.testElapsedClampsToTheKnownDuration") { testSeekClamp(suite) }
        suite.run("PlayerAudioTests.testSeekBarMapsProportionally") { testSeekMapping(suite) }
        suite.run("PlayerAudioTests.testPastedVideoRoutesByItsMetadata") { testRouting(suite) }
    }

    /// A watch URL cannot say it is live. Its lane is what yt-dlp's metadata says; with no metadata it
    /// stays a plain queued video.
    private static func testRouting(_ suite: TestSuite) {
        let name = "PlayerAudioTests.testPastedVideoRoutesByItsMetadata"
        let url = "https://www.youtube.com/watch?v=jfKfPfyJRdk"
        let live = LuskoPlayerMetadata(title: "Lofi Stream", artist: "Radio", duration: nil,
                                       thumbnailURL: nil, isLive: true)
        let vod = LuskoPlayerMetadata(title: "Song", artist: nil, duration: 213, thumbnailURL: nil, isLive: false)
        suite.expect(LuskoPlayerRouting.lane(for: live) == .live, "\(name): live metadata goes to the Live lane")
        suite.expect(LuskoPlayerRouting.lane(for: vod) == .queue, "\(name): finished metadata stays in the Queue")
        suite.expect(LuskoPlayerRouting.lane(for: nil) == .queue, "\(name): no metadata falls back to the Queue")

        let liveEntry = LuskoPlayerRouting.entry(for: live, sourceURL: url, uid: "u1")
        suite.expect(liveEntry.kind == .stream && liveEntry.duration == nil && liveEntry.isLive,
                     "\(name): a live entry has no duration, so the panel shows LIVE and no seek")
        suite.expect(liveEntry.sourceURL == url && liveEntry.title == "Lofi Stream" && liveEntry.artist == "Radio",
                     "\(name): the entry keeps the watch URL for yt-dlp and takes yt-dlp's title")
        let vodEntry = LuskoPlayerRouting.entry(for: vod, sourceURL: url, uid: "u2")
        suite.expect(vodEntry.kind == .video && vodEntry.duration == 213 && !vodEntry.isLive,
                     "\(name): a finished entry is a video with its duration")
    }

    /// Regression: the player reported 10:52 on a 10:50 track. Elapsed time is clamped to the known
    /// duration, and an unknown duration only clamps the lower bound.
    private static func testSeekClamp(_ suite: TestSuite) {
        let name = "PlayerAudioTests.testElapsedClampsToTheKnownDuration"
        suite.expect(LuskoPlayerSeek.clamped(652, duration: 650) == 650, "\(name): 10:52 on a 10:50 track shows 10:50")
        suite.expect(LuskoPlayerSeek.clamped(120, duration: 650) == 120, "\(name): an in-range time is unchanged")
        suite.expect(LuskoPlayerSeek.clamped(-3, duration: 650) == 0, "\(name): a negative time is 0")
        suite.expect(LuskoPlayerSeek.clamped(.nan, duration: 650) == 0, "\(name): a NaN time is 0")
        suite.expect(LuskoPlayerSeek.clamped(652, duration: nil) == 652, "\(name): with no duration only the floor applies")
        suite.expect(LuskoPlayerSeek.clamped(652, duration: .infinity) == 652, "\(name): an infinite duration is unknown")
        suite.expect(LuskoPlayerSeek.clamped(652, duration: 0) == 652, "\(name): a zero duration is unknown")
    }

    /// The seek bar: fraction of the way along maps to the same fraction of the duration, and a click
    /// past either edge pins to that edge.
    private static func testSeekMapping(_ suite: TestSuite) {
        let name = "PlayerAudioTests.testSeekBarMapsProportionally"
        suite.expect(LuskoPlayerSeek.seconds(forFraction: 0.5, duration: 650) == 325,
                     "\(name): the middle of the bar is the middle of the track")
        suite.expect(LuskoPlayerSeek.seconds(forFraction: 0.25, duration: 200) == 50,
                     "\(name): a quarter of the bar is a quarter of the track")
        suite.expect(LuskoPlayerSeek.seconds(forFraction: 1.0, duration: 650) == 650,
                     "\(name): the right edge seeks to the end, not past it")
        suite.expect(LuskoPlayerSeek.seconds(forFraction: 1.4, duration: 650) == 650,
                     "\(name): a click past the right edge pins to the end")
        suite.expect(LuskoPlayerSeek.seconds(forFraction: -0.2, duration: 650) == 0,
                     "\(name): a click past the left edge pins to the start")
        suite.expect(LuskoPlayerSeek.seconds(forFraction: .nan, duration: 650) == 0,
                     "\(name): a NaN fraction is the start")
        suite.expect(LuskoPlayerSeek.seconds(forFraction: 0.5, duration: nil) == 0,
                     "\(name): an unknown duration has no position to map to")
        suite.expect(LuskoPlayerSeek.fraction(of: 325, duration: 650) == 0.5, "\(name): fraction of the middle is 0.5")
        suite.expect(LuskoPlayerSeek.fraction(of: 652, duration: 650) == 1, "\(name): elapsed past the end is a full bar")
        suite.expect(LuskoPlayerSeek.fraction(of: 60, duration: nil) == 0, "\(name): no duration is an empty bar")
        for seconds in [0.0, 73.5, 650.0] {
            let fraction = LuskoPlayerSeek.fraction(of: seconds, duration: 650)
            suite.expect(LuskoPlayerSeek.seconds(forFraction: fraction, duration: 650) == seconds,
                         "\(name): \(seconds)s survives a round trip through the bar")
        }
    }

    /// Regression: the Player's own audio made the island open a process tap on Lusko itself, which
    /// is what asked macOS for microphone access. Other apps are still tapped, and a missing PID is not.
    private static func testOwnPlaybackIsNotTapped(_ suite: TestSuite) {
        let name = "PlayerAudioTests.testIslandNeverTapsLuskosOwnPlayback"
        suite.expect(!NotchOwnAudioPolicy.mayTap(playerPID: 4242, ownPID: 4242),
                     "\(name): the playing app is Lusko itself, so no tap")
        suite.expect(NotchOwnAudioPolicy.mayTap(playerPID: 4243, ownPID: 4242),
                     "\(name): another app's playback is still tapped for the bars")
        suite.expect(!NotchOwnAudioPolicy.mayTap(playerPID: 0, ownPID: 4242),
                     "\(name): no PID means no tap")
        suite.expect(!NotchOwnAudioPolicy.mayTap(playerPID: -1, ownPID: 4242),
                     "\(name): a negative PID means no tap")
    }
}
