// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-P. The running side of the player: one AVPlayer, the two lanes, the resolver, the media keys
// and Now Playing. APP-ONLY (Live/ is not in the test build). Every decision it makes (what plays
// next, the one retry, what a link becomes) is in `LuskoPlayerQueue`, `LuskoPlayerSources` and
// `LuskoPlayerURL`, which are tested; this file performs the effects they return.
//
// `sync()` follows upstream's contract (idempotent, lazy, main thread). Installed, it locates the
// bundled yt-dlp and restores the saved state paused; uninstalled, it stops playback and gives up
// the media keys. Nothing is fetched until the owner pastes a link or presses play.
//
// A missing yt-dlp is a state, not a crash: playback is detached, the saved queue is kept, and the
// panel says what is missing (acceptance A6).

import AppKit
import AVFoundation
import Foundation
import MediaPlayer
import os

extension LuskoPlayerFeature {
    static func sync() {
        MainActor.assumeIsolated { LuskoPlayerService.shared.sync() }
    }
}

@MainActor
final class LuskoPlayerService: ObservableObject {
    static let shared = LuskoPlayerService()

    private static let volumeKey = "mixerPlayerVolume"

    @Published private(set) var snapshot = LuskoPlayerSnapshot()
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var notice: String?
    @Published private(set) var engineAvailable = false
    @Published private(set) var isRunning = false
    /// True from the moment a track is asked for until its item is ready, fails, or is stopped. The pill
    /// and the panel show "Loading" from this; nothing else reads it.
    @Published private(set) var isLoading = false
    /// True when the last track was skipped because it would not play and nothing has loaded since. The
    /// pill shows its warning state from this. Any new load clears it.
    @Published private(set) var loadFailed = false
    @Published var volume: Float {
        didSet {
            player.volume = volume
            UserDefaults.standard.set(volume, forKey: Self.volumeKey)
        }
    }

    private let player = AVPlayer()
    private var resolver: LuskoPlayerResolver?
    private var store: LuskoPlayerStore?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var itemStatus: NSKeyValueObservation?
    private var timeControlObserver: NSKeyValueObservation?
    /// The URL of the item now loaded, kept for the "Audio status" readout (host and itag only are shown).
    private var loadedStreamURL: URL?
    /// Which format and start the loaded item was asked for, for the readout's "Load" line.
    private var loadState: LuskoPlayerLoadState?
    /// The load watchdog: fires when the loaded item is still not ready after `LuskoPlayerLoadPolicy.stallTimeout`.
    private var stallTimer: Task<Void, Never>?
    /// A link's start point, waiting for its item to become ready. Cleared once applied, so it seeks once per load.
    private var pendingStart: (item: AVPlayerItem, seconds: Double)?
    private static let log = Logger(subsystem: "cloud.noet.lusko", category: "player")
    /// Bumped on every load and every detach, so a late resolver answer for an old load is ignored.
    private var loadGeneration = 0
    private var commandTokens: [(MPRemoteCommand, Any)] = []
    private var noticeTask: Task<Void, Never>?

    // The playlist feed (docs/lusko/WPP-PLAYER-DESIGN.md, "The feed"). Only read from the address set in the Player's settings.
    @Published private(set) var feed: [LuskoPlayerFeedPlaylist] = []
    @Published private(set) var feedUpdatedAt: Date?
    /// True when the last refresh could not read the whole feed. Cleared by the next complete refresh.
    @Published private(set) var feedLastFailed = false
    /// True once a cache was read or a refresh finished, so the section can tell "loading" from "empty".
    @Published private(set) var feedHasLoaded = false
    @Published private(set) var feedRefreshing = false
    private var feedStore: LuskoPlayerFeedStore?
    private var feedTask: Task<Void, Never>?

    private init() {
        let saved = UserDefaults.standard.object(forKey: Self.volumeKey) as? Float
        volume = saved ?? 0.8
    }

    // MARK: - Derived state

    var lane: LuskoPlayerLane { snapshot.lane }

    /// The active lane's reducer state.
    var active: LuskoPlayerQueue.State {
        snapshot.lane == .queue ? snapshot.queue : snapshot.live
    }

    var currentEntry: LuskoPlayerEntry? { active.current }
    var isPlaying: Bool { active.isPlaying }
    /// Known from the resolver's metadata. Nil while unknown or live, and that disables seek.
    var duration: Double? { currentEntry?.duration }
    var isLiveNow: Bool { currentEntry?.isLive == true }
    /// What the pill and the panel's header say is happening. The precedence is `LuskoPlayerPillState`'s.
    var pillState: LuskoPlayerPillState {
        LuskoPlayerPillState.resolve(engineAvailable: engineAvailable, hasEntry: currentEntry != nil,
                                     isPlaying: isPlaying, isLoading: isLoading, isLive: isLiveNow,
                                     failed: loadFailed)
    }

    // MARK: - Lifecycle

    func sync() {
        if AppFeature.player.isAvailable { start() } else { stop() }
        LuskoPlayerMenuBar.shared.reconcile()
    }

    private func start() {
        guard !isRunning else { return }
        let location = LuskoDLHelperLocation.locate(bundlePath: Bundle.main.bundlePath)
        if case .available(let helpers) = location {
            resolver = LuskoPlayerResolver(client: LuskoPlayerYTDLPClient(executable: helpers.ytdlp))
            engineAvailable = true
        } else {
            resolver = nil
            engineAvailable = false
        }
        store = LuskoPlayerStore(path: LuskoPlayerStore.defaultPath(
            variant: LuskoCloudVariant.forBundleIdentifier(Bundle.main.bundleIdentifier),
            home: NSHomeDirectory()))
        snapshot = store?.load() ?? LuskoPlayerSnapshot()
        feedStore = LuskoPlayerFeedStore(path: LuskoPlayerFeedStore.defaultPath(
            variant: LuskoCloudVariant.forBundleIdentifier(Bundle.main.bundleIdentifier),
            home: NSHomeDirectory()))
        isRunning = true
        startFeed()
        if !engineAvailable { detach() }
        installPlayerObservers()
        installRemoteCommands()
        publishNowPlaying()
    }

    private func stop() {
        guard isRunning else { return }
        detach()
        removeRemoteCommands()
        removePlayerObservers()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        resolver = nil
        store = nil
        feedTask?.cancel()
        feedTask = nil
        feedStore = nil
        feedRefreshing = false
        isRunning = false
    }

    /// Called by the Settings toggle. The pill reconciles; playback is untouched.
    func pillPreferenceChanged() {
        LuskoPlayerMenuBar.shared.reconcile()
    }

    // MARK: - Commands (the panel, the pill and the media keys all call these)

    func togglePlay() {
        send(.setPlaying(!isPlaying))
    }

    func next() { send(.next) }
    func previous() { send(.previous) }
    func jump(to uid: String) { send(.jump(uid: uid)) }
    func remove(uid: String) { send(.remove(uid: uid)) }

    /// SwiftUI's `onMove` gives an insertion index; the reducer wants the final index.
    func moveItem(from index: Int, to insertion: Int) {
        let items = active.items
        guard items.indices.contains(index) else { return }
        let target = insertion > index ? insertion - 1 : insertion
        send(.move(uid: items[index].uid, toIndex: target))
    }

    func love() { taste(.love) }
    func notForMe() { taste(.notForMe) }

    func seek(to seconds: Double) {
        guard !isLiveNow, LuskoPlayerSeek.isKnown(duration) else { return }
        let clamped = LuskoPlayerSeek.clamped(seconds, duration: duration)
        player.seek(to: CMTime(seconds: clamped, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = clamped
        publishNowPlaying()
    }

    /// Switching lanes stops what is playing and keeps each lane's place.
    func selectLane(_ lane: LuskoPlayerLane) {
        guard lane != snapshot.lane else { return }
        detach()
        snapshot.lane = lane
        persist()
        publishNowPlaying()
    }

    /// Removes a saved source and everything it put into either lane.
    func removeSource(id: String) {
        snapshot.sources.removeAll { $0.id == id }
        for lane in LuskoPlayerLane.allCases {
            let state = lane == .queue ? snapshot.queue : snapshot.live
            let (next, effects) = LuskoPlayerQueue.reduce(state, .removeOrigin(id))
            if lane == .queue { snapshot.queue = next } else { snapshot.live = next }
            if lane == snapshot.lane { perform(effects) }
        }
        persist()
    }

    /// Everything the add field accepts. Playlists are read now; their entries resolve on play. Progress
    /// and the outcome are reported in `addStatus`, which the Playlist view shows under the field.
    func add(text: String) {
        guard engineAvailable else { report(.failed(LuskoPlayerStrings.engineMissingDetail)); return }
        guard let source = LuskoPlayerURL.classify(text) else { report(.failed(LuskoPlayerStrings.addRejected)); return }
        switch source {
        case .video(let id):
            addVideo(id: id, startOffset: LuskoPlayerURL.startOffset(in: text))
        case .stream(let url):
            selectLane(.live)
            let host = url.host ?? url.absoluteString
            let sourceID = saveSource(source, title: host, entryCount: nil)
            if !snapshot.live.items.contains(where: { $0.sourceURL == url.absoluteString }) {
                send(.append([LuskoPlayerSources.streamEntry(url: url, uid: UUID().uuidString, originID: sourceID)]))
            }
            report(.done(LuskoPlayerStrings.addedStream(host)))
        case .playlist(let id):
            selectLane(.queue)
            addPlaylist(playlistID: id)
        }
    }

    // MARK: - Adding

    /// Records a playlist or stream as a saved source, once per URL. Returns its id. A second add of the
    /// same playlist updates its count and keeps the name the owner gave it.
    private func saveSource(_ source: LuskoPlayerSource, title: String, entryCount: Int?) -> String? {
        guard var saved = LuskoPlayerSources.savedSource(for: source, id: UUID().uuidString, title: title) else {
            return nil
        }
        if let index = snapshot.sources.firstIndex(where: { $0.sourceURL == saved.sourceURL }) {
            if let entryCount { snapshot.sources[index].entryCount = entryCount }
            return snapshot.sources[index].id
        }
        saved.entryCount = entryCount
        saved.addedAt = Date()
        snapshot.sources.append(saved)
        return saved.id
    }

    /// A pasted watch URL cannot say whether it is live, so the lane waits for yt-dlp's metadata. The
    /// entry then lands in the lane that metadata names, whichever tab is open. Without metadata (a
    /// refused or slow answer) it falls back to the Queue, as a plain video.
    private func addVideo(id: String, startOffset: Double?) {
        guard let resolver else { return }
        let sourceURL = LuskoPlayerURL.watchURL(videoID: id)
        report(.working(LuskoPlayerStrings.addReading))
        Task { [weak self] in
            let metadata = try? await resolver.metadata(sourceURL: sourceURL)
            guard let self else { return }
            let lane = LuskoPlayerRouting.lane(for: metadata)
            var entry = metadata.map { LuskoPlayerRouting.entry(for: $0, sourceURL: sourceURL, uid: UUID().uuidString) }
                ?? LuskoPlayerSources.videoEntry(videoID: id, uid: UUID().uuidString)
            entry.startOffset = startOffset
            self.selectLane(lane)
            self.send(.append([entry]), lane: lane)
            self.report(.done(lane == .live ? LuskoPlayerStrings.addedLiveVideo(entry.title)
                                            : LuskoPlayerStrings.addedVideo(entry.title)))
        }
    }

    private func addPlaylist(playlistID: String) {
        report(.working(LuskoPlayerStrings.addExpanding))
        fetchPlaylist(playlistID: playlistID) { [weak self] playlist, _, entries in
            guard let self else { return }
            self.send(.append(entries), lane: .queue)
            self.report(.done(LuskoPlayerStrings.addedPlaylist(count: entries.count, title: playlist.title ?? "the playlist")))
        }
    }

    /// Reads a playlist, saves it as a source and hands back fresh entries. Reports a failure itself.
    private func fetchPlaylist(playlistID: String,
                               then: @escaping (LuskoPlayerPlaylist, String, [LuskoPlayerEntry]) -> Void) {
        guard let resolver else { return }
        let url = LuskoPlayerURL.playlistURL(playlistID: playlistID)
        Task { [weak self] in
            let playlist = try? await resolver.playlist(sourceURL: url)
            guard let self else { return }
            guard let playlist, !playlist.entries.isEmpty else {
                self.report(.failed(LuskoPlayerStrings.addPlaylistEmpty))
                return
            }
            let sourceID = self.saveSource(.playlist(id: playlistID), title: playlist.title ?? "Playlist",
                                           entryCount: playlist.entries.count) ?? playlistID
            let entries = LuskoPlayerSources.playlistEntries(playlist, originID: sourceID) { UUID().uuidString }
            self.persist()
            then(playlist, sourceID, entries)
        }
    }

    // MARK: - Managing the queue

    /// Plays one entry of a lane, switching to that lane first if it is not the one playing.
    func play(uid: String, in lane: LuskoPlayerLane) {
        selectLane(lane)
        send(.jump(uid: uid), lane: lane)
    }

    func playNext(uid: String, in lane: LuskoPlayerLane) { send(.playNext(uid: uid), lane: lane) }

    func remove(uids: [String], in lane: LuskoPlayerLane) {
        guard !uids.isEmpty else { return }
        send(.removeMany(uids), lane: lane)
    }

    /// Moves within a lane. SwiftUI's `onMove` gives an insertion index; the reducer wants the final one.
    func move(from index: Int, to insertion: Int, in lane: LuskoPlayerLane) {
        let items = lane == .queue ? snapshot.queue.items : snapshot.live.items
        guard items.indices.contains(index) else { return }
        let target = insertion > index ? insertion - 1 : insertion
        send(.move(uid: items[index].uid, toIndex: target), lane: lane)
    }

    func cycleRepeat() { send(.setRepeat(snapshot.queue.repeatMode.next), lane: .queue) }

    func shuffleUpNext() {
        send(.shuffleUpcoming(seed: UInt64.random(in: 1...UInt64.max)), lane: .queue)
        report(.done(LuskoPlayerStrings.shuffled))
    }

    /// The queue's contents before the last clear, for Undo.
    @Published private(set) var clearedQueue: LuskoPlayerQueue.State?

    /// Empties the queue at once and offers Undo, rather than asking first.
    func clearQueue() {
        guard !snapshot.queue.items.isEmpty else { return }
        clearedQueue = snapshot.queue
        send(.clear, lane: .queue)
    }

    /// Puts the cleared queue back, paused, in its place.
    func undoClear() {
        guard let cleared = clearedQueue else { return }
        snapshot.queue = LuskoPlayerLibrary.restoredAfterClear(cleared)
        clearedQueue = nil
        persist()
        publishNowPlaying()
    }

    func dismissUndo() { clearedQueue = nil }

    // MARK: - Saved sources

    func renameSource(id: String, to title: String) {
        guard let index = snapshot.sources.firstIndex(where: { $0.id == id }) else { return }
        snapshot.sources[index].title = LuskoPlayerLibrary.renamed(title, keeping: snapshot.sources[index].title)
        persist()
    }

    /// Reads a saved playlist again and adds only the videos the queue does not already hold from it.
    func refreshSource(id: String) {
        guard let source = snapshot.sources.first(where: { $0.id == id }) else { return }
        guard source.kind == .playlist, let playlistID = Self.playlistID(of: source) else { return }
        report(.working(LuskoPlayerStrings.refreshing(source.title)))
        fetchPlaylist(playlistID: playlistID) { [weak self] _, sourceID, entries in
            guard let self else { return }
            let fresh = LuskoPlayerLibrary.newEntries(fetched: entries, lane: self.snapshot.queue.items, originID: sourceID)
            if !fresh.isEmpty { self.send(.append(fresh), lane: .queue) }
            self.report(.done(LuskoPlayerStrings.refreshed(count: fresh.count, title: source.title)))
        }
    }

    /// Adds a saved playlist's videos to the queue (skipping ones already there from it), or puts a saved
    /// stream back under Live. With `play`, it also starts the first of them.
    func useSource(id: String, play: Bool) {
        guard let source = snapshot.sources.first(where: { $0.id == id }) else { return }
        switch source.kind {
        case .stream:
            guard let url = URL(string: source.sourceURL) else { return }
            let uid: String
            if let existing = snapshot.live.items.first(where: { $0.sourceURL == source.sourceURL }) {
                uid = existing.uid
            } else {
                let entry = LuskoPlayerSources.streamEntry(url: url, uid: UUID().uuidString, originID: source.id)
                send(.append([entry]), lane: .live)
                uid = entry.uid
            }
            if play { self.play(uid: uid, in: .live) }
            report(.done(LuskoPlayerStrings.addedStream(source.title)))
        case .playlist:
            guard let playlistID = Self.playlistID(of: source) else { return }
            if play, let first = snapshot.queue.items.first(where: { $0.originID == source.id }) {
                self.play(uid: first.uid, in: .queue)
                return
            }
            report(.working(LuskoPlayerStrings.addExpanding))
            fetchPlaylist(playlistID: playlistID) { [weak self] _, sourceID, entries in
                guard let self else { return }
                let fresh = LuskoPlayerLibrary.newEntries(fetched: entries, lane: self.snapshot.queue.items, originID: sourceID)
                if !fresh.isEmpty { self.send(.append(fresh), lane: .queue) }
                if play, let first = self.snapshot.queue.items.first(where: { $0.originID == sourceID }) {
                    self.play(uid: first.uid, in: .queue)
                }
                self.report(.done(LuskoPlayerStrings.addedPlaylist(count: fresh.count, title: source.title)))
            }
        }
    }

    private static func playlistID(of source: LuskoPlayerSavedSource) -> String? {
        guard case .playlist(let id)? = LuskoPlayerURL.classify(source.sourceURL) else { return nil }
        return id
    }

    // MARK: - The playlist feed

    /// The configured feed, or nil when none is set (the default) or the address is unusable.
    var feedScope: LuskoPlayerFeedScope? { LuskoPlayerFeedScope(LuskoPlayerLayoutStore.shared.options.feedURL) }
    /// True when a feed address is set. Without one the section is hidden and nothing is fetched.
    var feedEnabled: Bool { feedScope != nil }

    /// Reads the cached feed off the main thread, then refreshes it when the setting is on.
    private func startFeed() {
        guard let feedStore else { return }
        feedTask?.cancel()
        feedTask = Task { [weak self] in
            let cache = await Task.detached { feedStore.load() }.value
            guard let self, !Task.isCancelled, self.isRunning else { return }
            // A copy from another address, or from before the address was a setting, is not this feed's.
            let mine = self.feedScope.map { cache.feedAddress == $0.indexURL.absoluteString } ?? false
            self.feed = mine ? cache.playlists : []
            self.feedUpdatedAt = mine ? cache.updatedAt : nil
            self.feedHasLoaded = mine && (cache.updatedAt != nil || !cache.playlists.isEmpty)
            if self.feedEnabled { await self.runFeedRefresh() }
        }
    }

    /// The refresh button, and the Settings toggle turning the section on. Never blocks the UI.
    func refreshFeed() {
        guard isRunning, !feedRefreshing else { return }
        feedTask = Task { [weak self] in await self?.runFeedRefresh() }
    }

    /// Called when the feed address changes: what was loaded from the old address goes, and a new address is read.
    func feedAddressChanged() {
        feedTask?.cancel()
        feedRefreshing = false
        feed = []
        feedUpdatedAt = nil
        feedHasLoaded = false
        feedLastFailed = false
        if feedEnabled { refreshFeed() }
    }

    private func runFeedRefresh() async {
        guard isRunning, !feedRefreshing, let feedStore, let scope = feedScope else { return }
        feedRefreshing = true
        let outcome = await LuskoPlayerFeedLoader(fetcher: LuskoPlayerFeedFetcher(scope: scope), scope: scope).refresh(cache: feed)
        guard isRunning, !Task.isCancelled, scope == feedScope else { feedRefreshing = false; return }
        feedLastFailed = !outcome.complete
        if outcome.complete { feedUpdatedAt = Date() }
        feedHasLoaded = true
        let changed = outcome.playlists != feed
        feed = outcome.playlists
        feedRefreshing = false
        if outcome.complete || changed {
            let cache = LuskoPlayerFeedCache(feedAddress: scope.indexURL.absoluteString, updatedAt: feedUpdatedAt, playlists: outcome.playlists)
            Task.detached { feedStore.save(cache) }
        }
    }

    private func feedEntries(id: String) -> [LuskoPlayerEntry] {
        guard let playlist = feed.first(where: { $0.id == id }) else { return [] }
        return LuskoPlayerFeedMapping.entries(for: playlist) { UUID().uuidString }
    }

    /// Replaces the queue with the playlist, in the feed's order, and starts the first track.
    func playFeedPlaylist(id: String) {
        let entries = feedEntries(id: id)
        guard !entries.isEmpty else { return }
        selectLane(.queue)
        send(.clear, lane: .queue)
        send(.append(entries), lane: .queue)
    }

    /// Adds the playlist's tracks the queue does not already hold from it, after what is there.
    func addFeedPlaylist(id: String) {
        guard let playlist = feed.first(where: { $0.id == id }) else { return }
        let fresh = LuskoPlayerLibrary.newEntries(fetched: feedEntries(id: id), lane: snapshot.queue.items,
                                                  originID: LuskoPlayerFeedMapping.originID(for: playlist))
        if !fresh.isEmpty { send(.append(fresh), lane: .queue) }
        report(.done(LuskoPlayerStrings.addedPlaylist(count: fresh.count, title: playlist.title)))
    }

    // MARK: - Add status

    @Published private(set) var addStatus: LuskoPlayerAddStatus = .idle
    private var statusTask: Task<Void, Never>?

    /// Shows a progress or result line under the add field. Results clear themselves after a while;
    /// progress stays until the work ends.
    private func report(_ status: LuskoPlayerAddStatus) {
        addStatus = status
        statusTask?.cancel()
        if case .working = status { return }
        statusTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            self?.addStatus = .idle
        }
    }

    // MARK: - Reducer plumbing

    /// Runs one event on a lane and performs what the reducer asks for.
    private func send(_ event: LuskoPlayerQueue.Event, lane: LuskoPlayerLane? = nil) {
        let target = lane ?? snapshot.lane
        let state = target == .queue ? snapshot.queue : snapshot.live
        var (next, effects) = LuskoPlayerQueue.reduce(state, event)
        // A lane that is not the one playing only has its contents edited: its effects (a load when an
        // idle lane gets its first entry, a stop when its current entry is removed) would act on the
        // other lane's audio, so they are dropped and the lane stays paused.
        if target != snapshot.lane {
            next.isPlaying = false
            effects = []
        }
        // Any other change to the queue makes an earlier clear final.
        if target == .queue, event != .clear { clearedQueue = nil }
        if target == .queue { snapshot.queue = next } else { snapshot.live = next }
        perform(effects)
        persist()
        publishNowPlaying()
    }

    private func perform(_ effects: [LuskoPlayerQueue.Effect]) {
        for effect in effects {
            switch effect {
            case .load(let entry):
                load(entry, forceRefresh: false, format: .hls)
            case .reresolve(let entry, let format):
                load(entry, forceRefresh: true, format: format)
            case .play:
                // Resuming after a relaunch or a lane switch has no item loaded yet: load the current one.
                if player.currentItem == nil, let entry = currentEntry {
                    load(entry, forceRefresh: false, format: .hls)
                } else {
                    player.play()
                }
            case .pause:
                player.pause()
            case .restart:
                player.seek(to: .zero)
                player.play()
            case .stop:
                loadGeneration += 1
                cancelLoadWork()
                isLoading = false
                player.pause()
                player.replaceCurrentItem(with: nil)
            case .skipped:
                loadFailed = true
                flash(LuskoPlayerStrings.skipped)
            }
        }
    }

    /// Stops the player and clears the playing flag in BOTH lanes, keeping each lane's place.
    private func detach() {
        loadGeneration += 1
        cancelLoadWork()
        player.pause()
        player.replaceCurrentItem(with: nil)
        itemStatus = nil
        loadState = nil
        isLoading = false
        currentTime = 0
        snapshot.queue.isPlaying = false
        snapshot.live.isPlaying = false
        persist()
    }

    // MARK: - Loading

    /// `format` is the audio asked for: HLS first, progressive after an HLS attempt failed.
    private func load(_ entry: LuskoPlayerEntry, forceRefresh: Bool, format: LuskoPlayerStreamFormat) {
        guard let resolver else {
            failCurrent(entry, reason: .engineMissing)
            return
        }
        loadGeneration += 1
        let generation = loadGeneration
        isLoading = true
        loadFailed = false
        Task { [weak self] in
            do {
                // `forceRefresh` bypasses the cache inside the resolver: that is the one retry.
                let resolved = try await resolver.resolve(sourceURL: entry.sourceURL, withMetadata: true,
                                                          forceRefresh: forceRefresh, format: format)
                guard let self, generation == self.loadGeneration else { return }
                self.begin(resolved, entry: entry, format: format)
            } catch {
                guard let self, generation == self.loadGeneration else { return }
                self.failCurrent(entry, reason: error as? LuskoPlayerFailure ?? .unreadable)
            }
        }
    }

    private func begin(_ resolved: LuskoPlayerResolved, entry: LuskoPlayerEntry, format: LuskoPlayerStreamFormat) {
        let holder = laneHolding(entry.uid)
        if let metadata = resolved.metadata {
            send(.updateMetadata(uid: entry.uid, title: metadata.title, artist: metadata.artist,
                                 duration: metadata.duration, thumbnailURL: metadata.thumbnailURL), lane: holder)
        }
        cancelLoadWork()
        let item = AVPlayerItem(url: resolved.url)
        let attempt = loadGeneration
        itemStatus = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, item === self.player.currentItem else { return }
                switch item.status {
                case .readyToPlay:
                    self.stallTimer?.cancel()
                    self.isLoading = false
                    self.send(.ready(uid: entry.uid), lane: holder)
                    self.applyPendingStart(for: item)
                case .failed:
                    self.stallTimer?.cancel()
                    self.failCurrent(entry, reason: .unavailable(detail: item.error?.localizedDescription ?? ""))
                default:
                    break
                }
            }
        }
        // The watchdog: an item still loading after the window is a failed attempt, and the reducer's
        // ladder (progressive, then retry, then skip) decides what runs next.
        stallTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(LuskoPlayerLoadPolicy.stallTimeout * 1_000_000_000))
            guard !Task.isCancelled, let self, attempt == self.loadGeneration, item === self.player.currentItem else { return }
            let status = item.status
            guard LuskoPlayerLoadPolicy.isStalled(readyToPlay: status == .readyToPlay, failed: status == .failed) else { return }
            self.failCurrent(entry, reason: .stalled)
        }
        if let start = LuskoPlayerSeek.startPoint(offset: entry.startOffset, duration: resolved.metadata?.duration ?? entry.duration),
           !entry.isLive {
            pendingStart = (item, start)
        }
        loadState = LuskoPlayerLoadState(format: format, startOffset: pendingStart == nil ? nil : entry.startOffset)
        loadedStreamURL = resolved.url
        player.replaceCurrentItem(with: item)
        // Nothing in the app mutes this player, but audibility is the one thing the owner cannot see
        // from the panel: state it on every load rather than inherit it.
        player.isMuted = false
        player.volume = volume
        currentTime = 0
        // The lane that holds the entry decides, not whichever lane is on screen.
        let holderPlaying = (holder == .queue ? snapshot.queue : snapshot.live).isPlaying
        if holderPlaying { player.play() }
        publishNowPlaying()
        logAudio("load")
    }

    // MARK: - Audio status

    /// A fresh reading of the player and the default output device, for the panel's "Audio status" row.
    func audioSnapshot() -> LuskoPlayerAudioSnapshot {
        var snapshot = LuskoPlayerAudioProbe.snapshot(of: player, streamURL: loadedStreamURL)
        snapshot.load = loadState
        return snapshot
    }

    private func logAudio(_ event: String) {
        let line = LuskoPlayerAudioDiagnostics.logLine(audioSnapshot())
        Self.log.info("\(event, privacy: .public): \(line, privacy: .public)")
    }

    /// Drops the watchdog and any start point still waiting for an item. Called before every load and on
    /// every stop, so a late watchdog or a late ready cannot act on an item that is no longer current.
    private func cancelLoadWork() {
        stallTimer?.cancel()
        stallTimer = nil
        pendingStart = nil
    }

    /// Seeks to the link's start once, when its item first reports ready. Later readies of the same
    /// item (there are none today) do nothing, because the pending start was cleared here.
    private func applyPendingStart(for item: AVPlayerItem) {
        guard let pending = pendingStart, pending.item === item else { return }
        pendingStart = nil
        player.seek(to: CMTime(seconds: pending.seconds, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = pending.seconds
        publishNowPlaying()
    }

    /// A failed load is a failed attempt of the current entry: the reducer decides retry or skip.
    private func failCurrent(_ entry: LuskoPlayerEntry, reason: LuskoPlayerFailure) {
        logAudio("failure (\(String(describing: reason)))")
        // The reducer's answer (retry or the next track) starts a new load and sets this again.
        isLoading = false
        if case .engineMissing = reason {
            engineAvailable = false
            detach()
            flash(LuskoPlayerStrings.engineMissingDetail)
            return
        }
        send(.failed(uid: entry.uid), lane: laneHolding(entry.uid))
    }

    /// Which lane holds an entry. An entry that has left both lanes is in neither, and the Live lane
    /// is the harmless default: its reducer ignores an unknown uid.
    private func laneHolding(_ uid: String) -> LuskoPlayerLane {
        snapshot.queue.items.contains(where: { $0.uid == uid }) ? .queue : .live
    }

    // MARK: - Player observers

    private func installPlayerObservers() {
        guard timeObserver == nil else { return }
        // Every change of the player's own verdict is logged: "playing" is the real play start.
        timeControlObserver = player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.logAudio("timeControlStatus") }
        }
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] time in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.currentTime = LuskoPlayerSeek.clamped(time.seconds, duration: self.duration)
                    self.publishNowPlaying()
                }
            }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    guard let self, let item = note.object as? AVPlayerItem, item === self.player.currentItem,
                          let uid = self.currentEntry?.uid else { return }
                    self.send(.ended(uid: uid))
                }
            }
    }

    private func removePlayerObservers() {
        timeControlObserver = nil
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
    }

    // MARK: - Media keys and Now Playing

    /// Handlers arrive on a background thread, so each one hops to the main actor before it touches state.
    private func installRemoteCommands() {
        guard commandTokens.isEmpty else { return }
        let center = MPRemoteCommandCenter.shared()
        commandTokens = [
            (center.playCommand, center.playCommand.addTarget { [weak self] _ in
                Task { @MainActor in self?.send(.setPlaying(true)) }
                return .success
            }),
            (center.pauseCommand, center.pauseCommand.addTarget { [weak self] _ in
                Task { @MainActor in self?.send(.setPlaying(false)) }
                return .success
            }),
            (center.togglePlayPauseCommand, center.togglePlayPauseCommand.addTarget { [weak self] _ in
                Task { @MainActor in self?.togglePlay() }
                return .success
            }),
            (center.nextTrackCommand, center.nextTrackCommand.addTarget { [weak self] _ in
                Task { @MainActor in self?.next() }
                return .success
            }),
            (center.previousTrackCommand, center.previousTrackCommand.addTarget { [weak self] _ in
                Task { @MainActor in self?.previous() }
                return .success
            }),
            (center.changePlaybackPositionCommand, center.changePlaybackPositionCommand.addTarget { [weak self] event in
                guard let position = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else {
                    return .commandFailed
                }
                Task { @MainActor in self?.seek(to: position) }
                return .success
            }),
        ]
    }

    private func removeRemoteCommands() {
        for (command, token) in commandTokens {
            command.removeTarget(token)
        }
        commandTokens = []
    }

    private func publishNowPlaying() {
        guard isRunning else { return }
        guard let entry = currentEntry else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: entry.title,
            MPMediaItemPropertyArtist: entry.artist ?? LuskoPlayerStrings.nowPlayingFallbackArtist,
            MPNowPlayingInfoPropertyIsLiveStream: entry.isLive,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        if let duration, !entry.isLive {
            info[MPMediaItemPropertyPlaybackDuration] = duration
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPRemoteCommandCenter.shared().changePlaybackPositionCommand.isEnabled = !entry.isLive && duration != nil
    }

    // MARK: - Taste log

    private func taste(_ verdict: LuskoPlayerTasteRecord.Verdict) {
        guard let entry = currentEntry else { return }
        snapshot.record(verdict, sourceURL: entry.sourceURL, title: entry.title, at: Date())
        flash(verdict == .love ? LuskoPlayerStrings.lovedNotice : LuskoPlayerStrings.notForMeNotice)
        persist()
    }

    // MARK: - Persistence and notices

    private func persist() {
        guard isRunning, let store else { return }
        store.save(snapshot)
    }

    /// A one-line message under the add field. It clears itself, so a stale warning does not stay.
    private func flash(_ text: String, keep: Bool = false) {
        notice = text
        noticeTask?.cancel()
        guard !keep else { return }
        noticeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            self?.notice = nil
        }
    }
}
