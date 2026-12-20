// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-P. The pure half of the "Audio status" readout: a snapshot of everything that decides whether
// the player is audible (the AVPlayer's own state, the system output device, the stream it was
// handed) and the exact text the panel and the log show for it. No AVFoundation and no CoreAudio
// here, so the wording and the stream-URL redaction are pinned by tests; Live/ fills the snapshot.
//
// TEST-LINKED (build.sh's `Features/*/*.swift` glob).

import Foundation

/// What the AVPlayer says about itself. Strings, not AVFoundation enums, so this stays testable.
struct LuskoPlayerAudioPlayerState: Equatable, Sendable {
    /// "playing", "paused" or "waiting".
    var timeControl: String
    var rate: Float
    var volume: Float
    var isMuted: Bool
    /// "none", "unknown", "readyToPlay" or "failed".
    var itemStatus: String
    var itemError: String?
    var waitingReason: String?
}

/// What CoreAudio says about the default output device.
struct LuskoPlayerAudioDeviceState: Equatable, Sendable {
    enum Volume: Equatable, Sendable {
        /// 0...1.
        case scalar(Float)
        /// The device has no settable volume (typically HDMI or a TV).
        case noControl
        case unreadable
    }

    enum Mute: Equatable, Sendable {
        case muted
        case unmuted
        case noControl
    }

    var name: String?
    var uid: String?
    var volume: Volume
    var mute: Mute
    var isAlive: Bool?
    var isRunning: Bool?
}

/// Which audio format the loaded item was asked for, and the start a pasted link named, if any.
struct LuskoPlayerLoadState: Equatable, Sendable {
    var format: LuskoPlayerStreamFormat
    /// Seconds the load seeks to once ready. Nil when the link named no start.
    var startOffset: Double?
}

struct LuskoPlayerAudioSnapshot: Equatable, Sendable {
    var player: LuskoPlayerAudioPlayerState
    /// Nil when there is no default output device at all.
    var device: LuskoPlayerAudioDeviceState?
    /// The resolved stream URL. Only its host and itag are ever shown.
    var streamURL: String?
    /// Nil when nothing is loaded. Shown as the "Load" line when present.
    var load: LuskoPlayerLoadState? = nil
}

enum LuskoPlayerAudioDiagnostics {
    static let heading = "Audio status"

    /// The host and the itag of a resolved stream URL, and nothing else: the query string carries
    /// signed tokens that must not reach the panel or the log. The itag comes from the `itag` query
    /// item, or from an `/itag/<n>/` path segment (manifest URLs).
    static func streamSummary(_ urlString: String?) -> String {
        guard let urlString, let components = URLComponents(string: urlString),
              let host = components.host, !host.isEmpty else {
            return "none"
        }
        var itag = components.queryItems?.first { $0.name == "itag" }?.value
        if itag == nil {
            let parts = components.path.split(separator: "/").map(String.init)
            if let index = parts.firstIndex(of: "itag"), index + 1 < parts.count { itag = parts[index + 1] }
        }
        if let itag, !itag.isEmpty, itag.allSatisfy(\.isNumber) { return "\(host), itag \(itag)" }
        return "\(host), itag unknown"
    }

    /// One labelled line per fact, in the order the panel shows them.
    static func lines(_ snapshot: LuskoPlayerAudioSnapshot) -> [String] {
        let player = snapshot.player
        var result: [String] = []
        result.append("Player: \(player.timeControl), rate \(decimal(player.rate)), "
                      + "volume \(decimal(player.volume)), \(player.isMuted ? "muted" : "not muted")")
        if let error = player.itemError, !error.isEmpty {
            result.append("Item: \(player.itemStatus), error: \(error)")
        } else {
            result.append("Item: \(player.itemStatus)")
        }
        result.append("Waiting: \(player.waitingReason ?? "no")")
        if let load = snapshot.load {
            result.append("Load: \(loadText(load))")
        }
        if let device = snapshot.device {
            result.append("Output: \(device.name ?? "unnamed"), UID \(device.uid ?? "unknown")")
            result.append("Output volume: \(volumeText(device.volume))")
            result.append("Output mute: \(muteText(device.mute))")
            result.append("Output state: \(flag(device.isAlive, yes: "alive", no: "not alive")), "
                          + "\(flag(device.isRunning, yes: "running", no: "not running"))")
        } else {
            result.append("Output: no default output device")
        }
        result.append("Stream: \(streamSummary(snapshot.streamURL))")
        return result
    }

    /// The same facts on one line, for the unified log.
    static func logLine(_ snapshot: LuskoPlayerAudioSnapshot) -> String {
        lines(snapshot).joined(separator: " | ")
    }

    // MARK: - Pieces

    /// Two decimals, locale-independent, so a log line reads the same on every Mac.
    private static func decimal(_ value: Float) -> String {
        String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), Double(value))
    }

    /// "HLS audio" for the first attempt, "progressive audio (after HLS failed)" for the fallback, and the
    /// requested start when a link named one. Seconds, never a URL.
    static func loadText(_ load: LuskoPlayerLoadState) -> String {
        var text = load.format == .hls ? "HLS audio" : "progressive audio (after HLS failed)"
        if let offset = load.startOffset {
            text += ", starts at \(LuskoPlayerSeek.wholeSeconds(offset)) s"
        }
        return text
    }

    private static func volumeText(_ volume: LuskoPlayerAudioDeviceState.Volume) -> String {
        switch volume {
        case .scalar(let value): return "\(Int((Double(value) * 100).rounded()))%"
        case .noControl: return "no volume control"
        case .unreadable: return "unreadable"
        }
    }

    private static func muteText(_ mute: LuskoPlayerAudioDeviceState.Mute) -> String {
        switch mute {
        case .muted: return "muted"
        case .unmuted: return "not muted"
        case .noControl: return "no mute control"
        }
    }

    private static func flag(_ value: Bool?, yes: String, no: String) -> String {
        guard let value else { return "unknown" }
        return value ? yes : no
    }
}
