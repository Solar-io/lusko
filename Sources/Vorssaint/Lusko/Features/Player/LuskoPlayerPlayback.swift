// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-P. The pure rules behind playback position and routing: how a seek-bar fraction maps to a
// time and back, and which lane a single video belongs in once yt-dlp has said whether it is live.
// No AVFoundation here, so both are pinned by tests (docs/lusko/WPP-PLAYER.md).
//
// TEST-LINKED (build.sh's `Features/*/*.swift` glob).

import Foundation

enum LuskoPlayerSeek {
    /// A usable duration is finite and positive. Anything else means "unknown", which disables seek.
    static func isKnown(_ duration: Double?) -> Bool {
        guard let duration else { return false }
        return duration.isFinite && duration > 0
    }

    /// A time clamped to [0, duration]. With no known duration only the lower bound applies, and a
    /// non-finite time reads as the start. The player can report a position past the metadata
    /// duration (the stream is a few seconds longer than yt-dlp said), so display goes through here.
    static func clamped(_ seconds: Double, duration: Double?) -> Double {
        guard seconds.isFinite else { return 0 }
        let floored = max(seconds, 0)
        guard isKnown(duration), let duration else { return floored }
        return min(floored, duration)
    }

    /// The seek-bar position (0...1) for a time. Unknown duration gives 0.
    static func fraction(of seconds: Double, duration: Double?) -> Double {
        guard isKnown(duration), let duration else { return 0 }
        return clamped(seconds, duration: duration) / duration
    }

    /// The time a seek-bar position (0...1) points at. Positions outside the bar are clamped to its
    /// ends, so a click past the right edge seeks to the very end and never beyond it.
    static func seconds(forFraction fraction: Double, duration: Double?) -> Double {
        guard isKnown(duration), let duration, fraction.isFinite else { return 0 }
        return min(max(fraction, 0), 1) * duration
    }

    /// Whole seconds for display, without trapping: non-finite reads as 0, and the value is held to a
    /// range `Int` always holds, so no time can crash a conversion.
    static func wholeSeconds(_ seconds: Double) -> Int {
        guard seconds.isFinite else { return 0 }
        return Int(min(max(seconds, 0), 1e12).rounded(.down))
    }

    /// The point a load should start at for a link's start offset, or nil when there is nothing to
    /// seek to: no offset, a non-positive one, or one at or past a known duration (a start past the end
    /// plays from the beginning rather than seeking to a dead end).
    static func startPoint(offset: Double?, duration: Double?) -> Double? {
        guard let offset, offset.isFinite, offset > 0 else { return nil }
        if isKnown(duration), let duration, offset >= duration { return nil }
        return offset
    }
}

/// The load watchdog's rule. A long YouTube video loaded as progressive audio stayed in "waiting" with
/// no duration, and nothing reported it as failed. A load that has not reached readyToPlay within the
/// window is treated as a failed attempt, and the queue's attempt ladder decides what runs next.
enum LuskoPlayerLoadPolicy {
    /// Seconds from the item being handed to AVPlayer until it must be ready.
    static let stallTimeout: TimeInterval = 12

    /// Whether the window ended with the item still loading. An item that FAILED is already reported
    /// by its own status observer, so it is not counted as stalled a second time.
    static func isStalled(readyToPlay: Bool, failed: Bool) -> Bool {
        !readyToPlay && !failed
    }
}

enum LuskoPlayerRouting {
    /// Where a single pasted video goes. A watch URL cannot say it is live; yt-dlp's metadata can, so
    /// the lane is decided only once it is known. Without metadata the video stays in the Queue.
    static func lane(for metadata: LuskoPlayerMetadata?) -> LuskoPlayerLane {
        metadata?.isLive == true ? .live : .queue
    }

    /// The entry for a single video. A live video is a `.stream` entry with no duration, so it has no
    /// seek and shows LIVE, exactly like a pasted stream. Its URL stays the watch URL for yt-dlp.
    static func entry(for metadata: LuskoPlayerMetadata, sourceURL: String, uid: String) -> LuskoPlayerEntry {
        let live = metadata.isLive
        return LuskoPlayerEntry(uid: uid, kind: live ? .stream : .video, sourceURL: sourceURL,
                                title: metadata.title, artist: metadata.artist,
                                thumbnailURL: metadata.thumbnailURL,
                                duration: live ? nil : metadata.duration, originID: nil)
    }
}
