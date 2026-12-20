// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-P. The play queue as a reducer: state in, event in, new state and effects out. It owns no
// player, no timer and no network. The controller performs the effects, so "what plays next",
// "retry once, then skip" and "a removed current track" are decided here and tested without audio
// (docs/lusko/WPP-PLAYER.md, "Pieces" 2 and acceptance A2 and A4).
//
// Two lanes use the same reducer: the Queue lane (videos and playlist entries) and the Live lane
// (streams). The service keeps one `State` per lane.
//
// TEST-LINKED (build.sh's `Features/*/*.swift` glob).

import Foundation

/// One thing that can play. `uid` is per occurrence, so a video queued twice is two rows.
struct LuskoPlayerEntry: Codable, Equatable, Sendable, Identifiable {
    enum Kind: String, Codable, Sendable {
        case video
        case stream
    }

    let uid: String
    let kind: Kind
    /// What yt-dlp is given. Also the resolver's cache key, so one video is one cache entry.
    let sourceURL: String
    var title: String
    var artist: String?
    var thumbnailURL: String?
    /// Seconds. Nil while unknown, and for a live stream, which is how live is recognised.
    var duration: Double?
    /// The saved source (`LuskoPlayerSavedSource.id`) this entry came from, if any.
    var originID: String?
    /// Seconds into the video to start at, from a `t=` or `start=` in the pasted link. Applied once
    /// per load, after the item is ready. Nil for everything that did not name a start.
    var startOffset: Double?

    var id: String { uid }
    var isLive: Bool { kind == .stream && duration == nil }
}

enum LuskoPlayerQueue {
    struct State: Codable, Equatable, Sendable {
        var items: [LuskoPlayerEntry] = []
        var currentUID: String?
        var isPlaying = false
        /// Entries whose current URL already failed once and were re-resolved. Cleared when the
        /// entry becomes ready, so the one retry is per playback attempt, not per entry forever.
        var retried: Set<String> = []
        /// The current entry, when its HLS attempt failed, so its attempts now use the progressive format.
        /// Only the current entry can be here: every change of current clears it. Cleared on `ready`
        /// with `retried`. Not persisted: a relaunch starts every entry on HLS again.
        var fellBack: Set<String> = []
        /// Off, the whole lane, or the current track. Persisted; a file written before repeat existed
        /// reads as off.
        var repeatMode: LuskoPlayerRepeat = .off

        var current: LuskoPlayerEntry? { items.first { $0.uid == currentUID } }
        var currentIndex: Int? { items.firstIndex { $0.uid == currentUID } }
        /// How many entries come after the current one (all of them when nothing is current).
        var upcomingCount: Int { currentIndex.map { items.count - $0 - 1 } ?? items.count }

        init(items: [LuskoPlayerEntry] = [], currentUID: String? = nil, isPlaying: Bool = false,
             retried: Set<String> = [], fellBack: Set<String> = [], repeatMode: LuskoPlayerRepeat = .off) {
            self.items = items
            self.currentUID = currentUID
            self.isPlaying = isPlaying
            self.retried = retried
            self.fellBack = fellBack
            self.repeatMode = repeatMode
        }

        enum CodingKeys: String, CodingKey {
            case items, currentUID, isPlaying, retried, repeatMode
        }

        /// Every key but `items` is optional on read, so older snapshots (no `repeatMode`) and hand-edited
        /// ones still load. An unknown repeat value reads as off.
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            items = try container.decodeIfPresent([LuskoPlayerEntry].self, forKey: .items) ?? []
            currentUID = try container.decodeIfPresent(String.self, forKey: .currentUID)
            isPlaying = try container.decodeIfPresent(Bool.self, forKey: .isPlaying) ?? false
            retried = try container.decodeIfPresent(Set<String>.self, forKey: .retried) ?? []
            fellBack = []
            let rawRepeat = try? container.decodeIfPresent(String.self, forKey: .repeatMode)
            repeatMode = rawRepeat.flatMap { $0 }.flatMap(LuskoPlayerRepeat.init(rawValue:)) ?? .off
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(items, forKey: .items)
            try container.encodeIfPresent(currentUID, forKey: .currentUID)
            try container.encode(isPlaying, forKey: .isPlaying)
            try container.encode(retried, forKey: .retried)
            try container.encode(repeatMode, forKey: .repeatMode)
        }
    }

    enum Event: Equatable, Sendable {
        case append([LuskoPlayerEntry])
        case remove(uid: String)
        case move(uid: String, toIndex: Int)
        case jump(uid: String)
        case next
        case previous
        /// The current item reached its end.
        case ended(uid: String)
        /// The current item could not be played with the URL it had.
        case failed(uid: String)
        /// The current item started playing.
        case ready(uid: String)
        case setPlaying(Bool)
        /// Drop everything that came from one saved source.
        case removeOrigin(String)
        case updateMetadata(uid: String, title: String?, artist: String?, duration: Double?, thumbnailURL: String?)
        case clear
        /// Several entries at once (a multi-selection). Same rules as `remove`, one entry at a time.
        case removeMany([String])
        /// Moves an entry to right after the current one. With nothing current it goes to the top.
        case playNext(uid: String)
        case setRepeat(LuskoPlayerRepeat)
        /// Shuffles the entries after the current one, once. The seed makes the order reproducible.
        case shuffleUpcoming(seed: UInt64)
    }

    enum Effect: Equatable, Sendable {
        case load(LuskoPlayerEntry)
        /// Same entry, fresh URL in the given format: the resolver must drop what it cached for this entry.
        case reresolve(LuskoPlayerEntry, LuskoPlayerStreamFormat)
        case play
        case pause
        case restart
        case stop
        /// An entry was skipped after its retry also failed.
        case skipped(uid: String)
    }

    static func reduce(_ state: State, _ event: Event) -> (State, [Effect]) {
        var next = state
        var effects: [Effect] = []

        switch event {
        case .append(let entries):
            let fresh = entries.filter { entry in !next.items.contains { $0.uid == entry.uid } }
            next.items += fresh
            // Pasting into an idle lane starts playback, so a pasted link plays at once.
            if next.currentUID == nil, let first = fresh.first {
                next.currentUID = first.uid
                next.isPlaying = true
                effects.append(.load(first))
            }

        case .remove(let uid):
            guard let index = next.items.firstIndex(where: { $0.uid == uid }) else { break }
            let wasCurrent = next.currentUID == uid
            next.items.remove(at: index)
            next.retried.remove(uid)
            next.fellBack.remove(uid)
            if wasCurrent {
                // The track after the removed one takes over, at the same index.
                if index < next.items.count {
                    next.currentUID = next.items[index].uid
                    next.fellBack = []
                    if next.isPlaying { effects.append(.load(next.items[index])) }
                } else {
                    next.currentUID = nil
                    next.isPlaying = false
                    effects.append(.stop)
                }
            }

        case .move(let uid, let toIndex):
            guard let from = next.items.firstIndex(where: { $0.uid == uid }) else { break }
            let entry = next.items.remove(at: from)
            next.items.insert(entry, at: min(max(toIndex, 0), next.items.count))

        case .jump(let uid):
            guard let entry = next.items.first(where: { $0.uid == uid }) else { break }
            next.currentUID = uid
            next.isPlaying = true
            next.retried.remove(uid)
            next.fellBack = []
            effects.append(.load(entry))

        case .next:
            // A press of next always moves on; with repeat all it wraps to the top.
            (next, effects) = advance(from: next, wrap: next.repeatMode == .all)

        case .previous:
            guard let index = next.currentIndex else { break }
            if index > 0 {
                let entry = next.items[index - 1]
                next.currentUID = entry.uid
                next.isPlaying = true
                next.fellBack = []
                effects.append(.load(entry))
            } else {
                effects.append(.restart)
            }

        case .ended(let uid):
            guard uid == next.currentUID else { break }
            switch next.repeatMode {
            case .one:
                effects.append(.restart)
            case .all:
                (next, effects) = advance(from: next, wrap: true)
            case .off:
                (next, effects) = advance(from: next, wrap: false)
            }

        case .failed(let uid):
            guard uid == next.currentUID, let entry = next.current else { break }
            // The attempt ladder for one playback: HLS, then progressive (forced, fresh URL), then one
            // more progressive retry, then skip. `ready` resets the ladder.
            if !next.fellBack.contains(uid) {
                next.fellBack.insert(uid)
                effects.append(.reresolve(entry, .progressive))
            } else if !next.retried.contains(uid) {
                next.retried.insert(uid)
                effects.append(.reresolve(entry, .progressive))
            } else {
                // The fallback and its retry both failed: skip it. The entry itself is unplayable
                // right now.
                effects.append(.skipped(uid: uid))
                next.retried.remove(uid)
                next.fellBack.remove(uid)
                // Never wraps: with repeat all and nothing playable, wrapping would retry forever.
                let (advanced, advanceEffects) = advance(from: next, wrap: false)
                next = advanced
                effects += advanceEffects
            }

        case .ready(let uid):
            next.retried.remove(uid)
            next.fellBack.remove(uid)

        case .setPlaying(let playing):
            if next.currentUID == nil {
                guard playing, let first = next.items.first else { break }
                next.currentUID = first.uid
                next.isPlaying = true
                next.fellBack = []
                effects.append(.load(first))
            } else if playing != next.isPlaying {
                next.isPlaying = playing
                effects.append(playing ? .play : .pause)
            }

        case .removeOrigin(let origin):
            let doomed = next.items.filter { $0.originID == origin }.map(\.uid)
            for uid in doomed {
                let (afterRemoval, removalEffects) = reduce(next, .remove(uid: uid))
                next = afterRemoval
                effects += removalEffects
            }

        case .updateMetadata(let uid, let title, let artist, let duration, let thumbnailURL):
            guard let index = next.items.firstIndex(where: { $0.uid == uid }) else { break }
            if let title, !title.isEmpty { next.items[index].title = title }
            if let artist { next.items[index].artist = artist }
            if let duration { next.items[index].duration = duration }
            if let thumbnailURL { next.items[index].thumbnailURL = thumbnailURL }

        case .clear:
            // The repeat choice is a setting of the lane, not of its contents, so it survives a clear.
            next = State(repeatMode: state.repeatMode)
            effects.append(.stop)

        case .removeMany(let uids):
            for uid in uids {
                let (afterRemoval, removalEffects) = reduce(next, .remove(uid: uid))
                next = afterRemoval
                effects += removalEffects
            }
            // Removing the current entry then its successor would load twice; only the last load counts.
            if let lastLoad = effects.lastIndex(where: { if case .load = $0 { return true } else { return false } }) {
                effects = effects.enumerated().filter { index, effect in
                    if case .load = effect { return index == lastLoad }
                    return true
                }.map(\.element)
            }

        case .playNext(let uid):
            guard uid != next.currentUID, let from = next.items.firstIndex(where: { $0.uid == uid }) else { break }
            let entry = next.items.remove(at: from)
            let target = next.currentIndex.map { $0 + 1 } ?? 0
            next.items.insert(entry, at: target)

        case .setRepeat(let mode):
            next.repeatMode = mode

        case .shuffleUpcoming(let seed):
            let start = next.currentIndex.map { $0 + 1 } ?? 0
            guard next.items.count - start > 1 else { break }
            var generator = LuskoPlayerSeededGenerator(seed: seed)
            next.items.replaceSubrange(start..., with: next.items[start...].shuffled(using: &generator))
        }

        return (next, effects)
    }

    // MARK: - Internals

    /// Shared by `.next`, `.ended` and the skip after a second failure. `wrap` goes back to the first
    /// entry at the end (repeat all) instead of stopping.
    private static func advance(from state: State, wrap: Bool) -> (State, [Effect]) {
        var next = state
        guard let index = next.currentIndex, index + 1 < next.items.count else {
            if wrap, next.currentIndex != nil, let first = next.items.first {
                next.currentUID = first.uid
                next.isPlaying = true
                next.fellBack = []
                return (next, [.load(first)])
            }
            next.currentUID = nil
            next.isPlaying = false
            return (next, [.stop])
        }
        let entry = next.items[index + 1]
        next.currentUID = entry.uid
        next.isPlaying = true
        next.fellBack = []
        return (next, [.load(entry)])
    }
}
