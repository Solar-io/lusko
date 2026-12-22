// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Now Playing's running half. APP-ONLY. One reader for every style: it looks when a player says something changed (their
// own notifications, which need no permission), and now and then in between, and publishes one state that the menu bar,
// the card, the mini player and the settings page all draw.
//
// It runs only while the tool is installed, switched on, and something shows it. With no player open there is no timer.

import AppKit
import Combine

extension LuskoNowPlayingFeature {
    static func sync() {
        MainActor.assumeIsolated { LuskoNowPlayingService.shared.sync() }
    }
}

@MainActor
final class LuskoNowPlayingService: ObservableObject {
    static let shared = LuskoNowPlayingService()

    @Published private(set) var options = LuskoNowPlayingDefaults.load()
    @Published private(set) var state = LuskoNowPlayingState.closed([])
    @Published private(set) var statuses: [LuskoNowPlayingStatus] = []
    @Published private(set) var cover: LuskoNowPlayingCover?
    /// macOS is showing its question about this player.
    @Published private(set) var asking: LuskoNowPlayingApp?
    private(set) var isRunning = false

    private let engine: LuskoNowPlayingEngine
    private let queue = DispatchQueue(label: "cloud.noet.lusko.now-playing", qos: .userInitiated)
    private lazy var watcher = LuskoNowPlayingWatcher(
        changed: { [weak self] app, info in self?.playerChanged(app, info: info) },
        opened: { [weak self] app in self?.playerOpened(app) },
        closed: { [weak self] app in self?.playerClosed(app) })
    private var defaultsObserver: NSObjectProtocol?
    private var syncBooked = false

    private var announcements: [LuskoNowPlayingApp: LuskoNowPlayingAnnouncement] = [:]
    private var pinned: LuskoNowPlayingApp?
    /// The card, the mini player and the settings page, while they are on screen.
    private var watchers = 0
    private var pageWatchers = 0

    private var timer: Timer?
    private var isReading = false
    private var readAgain = false
    /// Waits for the first look at a player after macOS's question, so the card comes back with the song in it.
    private var afterReading: (() -> Void)?
    /// Moves on with every command: a reading that began before it is out of date and is dropped.
    private var generation = 0
    /// Right after a command a player may still report the old state.
    private var quietUntil = Date.distantPast
    private var misses: [LuskoNowPlayingApp: Int] = [:]

    private var coverGate = LuskoNowPlayingCoverGate()
    private var coverAddress: URL?

    init(port: any LuskoNowPlayingPort = LuskoNowPlayingLivePort()) {
        engine = LuskoNowPlayingEngine(port: port)
    }

    // MARK: On and off

    /// Idempotent. Also called on every preference change, so a switch flipped anywhere takes effect at once.
    func sync() {
        if defaultsObserver == nil {
            defaultsObserver = NotificationCenter.default.addObserver(
                forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.syncSoon() }
            }
        }
        let now = LuskoNowPlayingDefaults.load()
        let before = options
        if now != before { options = now }
        let isOn = AppFeature.nowPlaying.isAvailable && now.enabled
        isOn && (now.showInMenuBar || now.miniPlayer || pageWatchers > 0) ? start() : stop()
        if isRunning, now.apps != before.apps || now.preference != before.preference { refresh() }
        if now.covers != before.covers {
            cover = nil
            coverAddress = nil
            coverGate.reset()
            loadCover()
        }
        LuskoNowPlayingMenuBar.shared.reconcile()
        LuskoNowPlayingMiniPlayer.shared.reconcile()
    }

    /// Never inside the write that announced itself. AppKit registers defaults of its own the first time a text wraps,
    /// so an answer on the spot would build the mini player again in the middle of its own layout, and crash.
    private func syncSoon() {
        guard !syncBooked else { return }
        syncBooked = true
        DispatchQueue.main.async { [weak self] in
            self?.syncBooked = false
            self?.sync()
        }
    }

    func update(_ change: (inout LuskoNowPlayingOptions) -> Void) {
        var next = options
        change(&next)
        guard next != options else { return }
        LuskoNowPlayingDefaults.save(next)
        sync()
    }

    private func start() {
        guard !isRunning else { return }
        isRunning = true
        watcher.start()
        refresh()
    }

    private func stop() {
        guard isRunning else { return }
        isRunning = false
        generation += 1
        watcher.stop()
        timer?.invalidate()
        timer = nil
        announcements = [:]
        misses = [:]
        pinned = nil
        afterReading = nil
        statuses = []
        state = .closed([])
        cover = nil
        coverAddress = nil
        coverGate.reset()
    }

    /// Balanced by `endWatching`. While something that shows the time is open, the player is looked at more often.
    func beginWatching(page: Bool = false) {
        watchers += 1
        if page { pageWatchers += 1; sync() }
        refresh()
    }

    func endWatching(page: Bool = false) {
        watchers = max(0, watchers - 1)
        if page { pageWatchers = max(0, pageWatchers - 1); sync() }
        schedule()
    }

    // MARK: Reading

    private func playerChanged(_ app: LuskoNowPlayingApp, info: [AnyHashable: Any]) {
        announcements[app] = LuskoNowPlayingAnnouncement(app: app, info: info)
        refresh()
        // Its scripting can be a moment behind its notification.
        refresh(after: 0.7)
    }

    private func playerOpened(_ app: LuskoNowPlayingApp) {
        refresh(after: 1)
        refresh(after: 3)
    }

    private func playerClosed(_ app: LuskoNowPlayingApp) {
        announcements[app] = nil
        if pinned == app { pinned = nil }
        refresh()
    }

    private func refresh(after seconds: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func refresh() {
        guard isRunning else { return }
        guard !isReading else { readAgain = true; return }
        let quiet = quietUntil.timeIntervalSinceNow
        guard quiet <= 0 else { refresh(after: quiet + 0.01); return }
        isReading = true
        let apps = options.apps, said = announcements, engine = engine, begun = generation
        queue.async { [weak self] in
            let statuses = apps.map { engine.status(of: $0, announcement: said[$0]) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.finish(statuses, begun: begun) }
            }
        }
    }

    private func finish(_ read: [LuskoNowPlayingStatus], begun: Int) {
        isReading = false
        guard isRunning else { return }
        let again = readAgain
        readAgain = false
        guard begun == generation else { refresh(); return }

        let now = Date()
        let next = read.map { status -> LuskoNowPlayingStatus in
            var status = status
            let before = statuses.first { $0.app == status.app }
            // One answer that did not come is a busy player, not an empty one.
            if status.running, status.access == .granted, status.reading == nil, let kept = before?.reading, misses[status.app, default: 0] < 2 {
                misses[status.app, default: 0] += 1
                status.reading = kept
            } else {
                misses[status.app] = 0
            }
            let playing = Self.isPlaying(status), played = before.map(Self.isPlaying) ?? false
            status.startedAt = playing && !played ? now : before?.startedAt
            if playing, !played, before != nil, pinned == status.app.other { pinned = nil }
            if let reading = status.reading, let old = before?.reading, reading.showsTheSame(as: old) { status.reading = old }
            return status
        }
        if next != statuses { statuses = next }
        choose()
        loadCover()
        schedule()
        if again {
            refresh()
        } else if let done = afterReading {
            afterReading = nil
            done()
        }
    }

    private static func isPlaying(_ status: LuskoNowPlayingStatus) -> Bool {
        status.access == .granted ? status.reading?.isPlaying == true : status.running && status.announcedPlaying
    }

    private func choose() {
        let next = LuskoNowPlayingChooser.choose(statuses, preferred: options.preference.app, pinned: pinned, last: state.app)
        if next != state { state = next }
    }

    private func schedule() {
        timer?.invalidate()
        timer = nil
        guard isRunning, let interval = LuskoNowPlayingPace.interval(
            anyRunning: statuses.contains(where: \.running), playing: state.isPlaying, watched: watchers > 0) else { return }
        let next = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        next.tolerance = interval * 0.2
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }

    /// The players that are open, for the card's switch.
    var openApps: [LuskoNowPlayingApp] { statuses.filter(\.running).map(\.app) }

    /// Shows this player until it closes or the other one starts to play.
    func pin(_ app: LuskoNowPlayingApp) {
        pinned = app
        choose()
        loadCover()
    }

    // MARK: Commands

    func send(_ command: LuskoNowPlayingCommand) {
        guard isRunning, let app = state.app, let index = statuses.firstIndex(where: { $0.app == app }),
              statuses[index].access == .granted else { return }
        // The next press belongs to the same player: pausing one while the other plays must not hand play to the other.
        pinned = app
        let isPlaying = state.isPlaying, engine = engine
        // Shown at once; the readings that follow correct it if the player did something else.
        if let expected = statuses[index].reading.flatMap({ Self.expected($0, after: command, at: Date()) }) {
            statuses[index].reading = expected
            choose()
        }
        generation += 1
        quietUntil = Date().addingTimeInterval(0.3)
        queue.async { [weak self] in
            engine.perform(command, on: app, isPlaying: isPlaying)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.quietUntil = Date().addingTimeInterval(0.25)
                    self.refresh()
                    self.refresh(after: 1)
                }
            }
        }
    }

    private static func expected(_ reading: LuskoNowPlayingReading, after command: LuskoNowPlayingCommand,
                                 at now: Date) -> LuskoNowPlayingReading? {
        var next = reading
        switch command {
        case .playPause:
            guard reading.track != nil else { return nil }
            next.position = reading.position(at: now)
            next.sampledAt = now
            next.playback = reading.isPlaying ? .paused : .playing
        case .seek(let seconds):
            next.position = seconds
            next.sampledAt = now
        case .shuffle(let on): next.shuffle = on
        case .repeats(let mode): next.repeatMode = mode
        case .next, .previous: return nil
        }
        return next
    }

    /// Only ever from a button that says so.
    func open(_ app: LuskoNowPlayingApp) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleIdentifier) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }

    /// macOS's own question. It waits for the answer, so it has a thread of its own.
    func askForAccess(to app: LuskoNowPlayingApp, then done: (() -> Void)? = nil) {
        guard asking == nil else { return }
        asking = app
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            AppleScriptRunner.consentToAutomate(bundleID: app.bundleIdentifier)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.asking = nil
                    self?.afterReading = done
                    self?.refresh()
                }
            }
        }
    }

    // MARK: Covers

    /// Names one song of one player, for its cover.
    static func coverID(_ reading: LuskoNowPlayingReading) -> String? {
        reading.track.map { "\(reading.app.rawValue)|\($0.id)" }
    }

    private func loadCover() {
        guard options.covers, isRunning else { return }
        guard let reading = state.reading, let track = reading.track, let id = Self.coverID(reading) else {
            if cover != nil { cover = nil }
            return
        }
        guard cover?.id != id, coverGate.shouldLoad(id) else { return }
        // The song before keeps its cover for a moment, so the card does not blink between two songs of one album.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let shown = self.cover, shown.id != self.state.reading.flatMap(Self.coverID) else { return }
                self.cover = nil
            }
        }
        switch reading.app {
        case .music:
            let engine = engine
            queue.async { [weak self] in
                let cover = engine.coverData(from: .music, for: track.id).flatMap { LuskoNowPlayingCover(id: id, data: $0) }
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.finishCover(cover, id: id, address: nil) } }
            }
        case .spotify:
            guard let address = LuskoNowPlayingCovers.address(track.coverAddress) else {
                finishCover(nil, id: id, address: nil)
                return
            }
            if let cover, address == coverAddress {
                finishCover(cover.reused(for: id), id: id, address: address)
                return
            }
            Task.detached(priority: .userInitiated) { [weak self] in
                let cover = await LuskoNowPlayingCoverDownload.data(from: address).flatMap { LuskoNowPlayingCover(id: id, data: $0) }
                await self?.finishCover(cover, id: id, address: address)
            }
        }
    }

    private func finishCover(_ found: LuskoNowPlayingCover?, id: String, address: URL?) {
        guard coverGate.finished(id, found: found != nil), options.covers, isRunning else { return }
        coverAddress = found == nil ? nil : address
        cover = found
    }
}

/// The notifications that say "look again". An object of its own because only the target and selector form can ask for
/// delivery while Lusko is in the background, which is where it always is.
@MainActor
private final class LuskoNowPlayingWatcher: NSObject {
    private let changed: (LuskoNowPlayingApp, [AnyHashable: Any]) -> Void
    private let opened: (LuskoNowPlayingApp) -> Void
    private let closed: (LuskoNowPlayingApp) -> Void

    init(changed: @escaping (LuskoNowPlayingApp, [AnyHashable: Any]) -> Void,
         opened: @escaping (LuskoNowPlayingApp) -> Void, closed: @escaping (LuskoNowPlayingApp) -> Void) {
        self.changed = changed
        self.opened = opened
        self.closed = closed
    }

    func start() {
        for app in LuskoNowPlayingApp.allCases {
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(playerChanged(_:)), name: Notification.Name(app.changeNotification), object: nil,
                suspensionBehavior: .deliverImmediately)
        }
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(appOpened(_:)), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        workspace.addObserver(self, selector: #selector(appClosed(_:)), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
    }

    func stop() {
        DistributedNotificationCenter.default().removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @objc private func playerChanged(_ note: Notification) {
        guard let app = LuskoNowPlayingApp.allCases.first(where: { $0.changeNotification == note.name.rawValue }) else { return }
        changed(app, note.userInfo ?? [:])
    }

    private func app(_ note: Notification) -> LuskoNowPlayingApp? {
        let running = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        return LuskoNowPlayingApp.allCases.first { $0.bundleIdentifier == running?.bundleIdentifier }
    }

    @objc private func appOpened(_ note: Notification) { app(note).map(opened) }
    @objc private func appClosed(_ note: Notification) { app(note).map(closed) }
}
