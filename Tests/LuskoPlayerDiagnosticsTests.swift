// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-P: the "Audio status" readout (exact wording, stream-URL redaction, devices without a volume
// control) and the add-a-link-then-play trace through the queue reducer. Part of
// `./build.sh --test-suite=lusko-player`. Every expectation is a hardcoded string or value.

import Foundation

enum LuskoPlayerDiagnosticsTests {
    static func run(_ suite: TestSuite) {
        suite.run("PlayerDiagnosticsTests.testReadoutWording") { testWording(suite) }
        suite.run("PlayerDiagnosticsTests.testDeviceWithoutVolumeControl") { testNoControl(suite) }
        suite.run("PlayerDiagnosticsTests.testFailureAndMissingDevice") { testFailure(suite) }
        suite.run("PlayerDiagnosticsTests.testStreamSummaryKeepsOnlyHostAndItag") { testStream(suite) }
        suite.run("PlayerDiagnosticsTests.testFirstAddedLinkPlaysAndStaysPlaying") { testFirstAdd(suite) }
    }

    private static let player = LuskoPlayerAudioPlayerState(
        timeControl: "playing", rate: 1, volume: 0.8, isMuted: false, itemStatus: "readyToPlay",
        itemError: nil, waitingReason: nil)

    private static let device = LuskoPlayerAudioDeviceState(
        name: "MacBook Pro Speakers", uid: "BuiltInSpeakerDevice", volume: .scalar(0.65), mute: .unmuted,
        isAlive: true, isRunning: true)

    private static let streamURL =
        "https://rr3---sn-abc.googlevideo.com/videoplayback?expire=1&itag=251&sig=SECRETTOKEN&mime=audio%2Fwebm"

    private static func testWording(_ suite: TestSuite) {
        let name = "PlayerDiagnosticsTests.testReadoutWording"
        let lines = LuskoPlayerAudioDiagnostics.lines(
            LuskoPlayerAudioSnapshot(player: player, device: device, streamURL: streamURL))
        suite.expect(lines.count == 8, "\(name): eight lines (got \(lines.count))")
        let expected = [
            "Player: playing, rate 1.00, volume 0.80, not muted",
            "Item: readyToPlay",
            "Waiting: no",
            "Output: MacBook Pro Speakers, UID BuiltInSpeakerDevice",
            "Output volume: 65%",
            "Output mute: not muted",
            "Output state: alive, running",
            "Stream: rr3---sn-abc.googlevideo.com, itag 251",
        ]
        suite.expect(lines == expected, "\(name): readout (got \(lines))")
    }

    private static func testNoControl(_ suite: TestSuite) {
        let name = "PlayerDiagnosticsTests.testDeviceWithoutVolumeControl"
        var tv = device
        tv.name = "LG TV"
        tv.uid = "AppleHDMIAudioEngine:1"
        tv.volume = .noControl
        tv.mute = .noControl
        tv.isRunning = false
        let lines = LuskoPlayerAudioDiagnostics.lines(
            LuskoPlayerAudioSnapshot(player: player, device: tv, streamURL: nil))
        suite.expect(lines.contains("Output volume: no volume control"), "\(name): says no volume control")
        suite.expect(lines.contains("Output mute: no mute control"), "\(name): says no mute control")
        suite.expect(lines.contains("Output state: alive, not running"), "\(name): reports a stopped device")
        suite.expect(lines.contains("Stream: none"), "\(name): no stream yet")
        tv.volume = .scalar(0)
        tv.mute = .muted
        let silent = LuskoPlayerAudioDiagnostics.lines(
            LuskoPlayerAudioSnapshot(player: player, device: tv, streamURL: nil))
        suite.expect(silent.contains("Output volume: 0%") && silent.contains("Output mute: muted"),
                     "\(name): a zero or muted device reads as such")
    }

    private static func testFailure(_ suite: TestSuite) {
        let name = "PlayerDiagnosticsTests.testFailureAndMissingDevice"
        let failing = LuskoPlayerAudioPlayerState(
            timeControl: "waiting", rate: 0, volume: 0, isMuted: true, itemStatus: "failed",
            itemError: "The operation could not be completed", waitingReason: "AVPlayerWaitingWithNoItemToPlayReason")
        let line = LuskoPlayerAudioDiagnostics.logLine(
            LuskoPlayerAudioSnapshot(player: failing, device: nil, streamURL: nil))
        let expected = "Player: waiting, rate 0.00, volume 0.00, muted"
            + " | Item: failed, error: The operation could not be completed"
            + " | Waiting: AVPlayerWaitingWithNoItemToPlayReason"
            + " | Output: no default output device"
            + " | Stream: none"
        suite.expect(line == expected, "\(name): log line (got \(line))")
    }

    private static func testStream(_ suite: TestSuite) {
        let name = "PlayerDiagnosticsTests.testStreamSummaryKeepsOnlyHostAndItag"
        let summary = LuskoPlayerAudioDiagnostics.streamSummary(streamURL)
        suite.expect(summary == "rr3---sn-abc.googlevideo.com, itag 251", "\(name): query item itag (got \(summary))")
        suite.expect(!summary.contains("SECRETTOKEN") && !summary.contains("expire"),
                     "\(name): no signed query reaches the readout")
        let manifest = LuskoPlayerAudioDiagnostics.streamSummary(
            "https://manifest.googlevideo.com/api/manifest/hls_playlist/itag/234/expire/9/index.m3u8")
        suite.expect(manifest == "manifest.googlevideo.com, itag 234", "\(name): path itag (got \(manifest))")
        let unknown = LuskoPlayerAudioDiagnostics.streamSummary("https://example.org/live.m3u8")
        suite.expect(unknown == "example.org, itag unknown", "\(name): no itag (got \(unknown))")
        suite.expect(LuskoPlayerAudioDiagnostics.streamSummary(nil) == "none", "\(name): nil is none")
        suite.expect(LuskoPlayerAudioDiagnostics.streamSummary("not a url") == "none", "\(name): junk is none")
    }

    /// add link -> reducer sets isPlaying and asks for a load; the controller's `begin` then plays when
    /// the lane that holds the entry is playing. A ready event must not clear that.
    private static func testFirstAdd(_ suite: TestSuite) {
        let name = "PlayerDiagnosticsTests.testFirstAddedLinkPlaysAndStaysPlaying"
        let entry = LuskoPlayerEntry(uid: "a", kind: .video, sourceURL: "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
                                     title: "Song", artist: nil, thumbnailURL: nil, duration: 200, originID: nil)
        let (added, effects) = LuskoPlayerQueue.reduce(LuskoPlayerQueue.State(), .append([entry]))
        suite.expect(added.isPlaying && added.currentUID == "a", "\(name): the first add makes the lane playing")
        suite.expect(effects == [.load(entry)], "\(name): and asks for exactly one load")
        let (ready, readyEffects) = LuskoPlayerQueue.reduce(added, .ready(uid: "a"))
        suite.expect(ready.isPlaying && readyEffects.isEmpty, "\(name): ready keeps it playing and has no effect")
        let (meta, _) = LuskoPlayerQueue.reduce(ready, .updateMetadata(uid: "a", title: "Real", artist: nil,
                                                                        duration: 201, thumbnailURL: nil))
        suite.expect(meta.isPlaying, "\(name): the metadata update that begin() sends keeps it playing")
        // A second add must not interrupt or reload what is playing.
        let second = LuskoPlayerEntry(uid: "b", kind: .video, sourceURL: entry.sourceURL, title: "B", artist: nil,
                                      thumbnailURL: nil, duration: 10, originID: nil)
        let (queued, queuedEffects) = LuskoPlayerQueue.reduce(meta, .append([second]))
        suite.expect(queued.currentUID == "a" && queuedEffects.isEmpty, "\(name): a second add only queues")
        // Pressing pause then play on a loaded track resumes the loaded item.
        let (paused, pauseEffects) = LuskoPlayerQueue.reduce(queued, .setPlaying(false))
        let (resumed, resumeEffects) = LuskoPlayerQueue.reduce(paused, .setPlaying(true))
        suite.expect(pauseEffects == [.pause] && resumeEffects == [.play] && resumed.isPlaying,
                     "\(name): pause then play is .pause then .play")
    }
}
