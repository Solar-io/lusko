// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, D2. The download queue (docs/lusko/WPI-DOWNLOADER.md §3.1, F6): an actor that owns the job
// list, runs at most `maxConcurrent` jobs, and writes every state change to disk so that a
// `kill -9` mid-download loses nothing.
//
// States: queued -> probing -> downloading -> processing -> done, with failed / paused / cancelled
// as the other ends. Pause and cancel stop the child process TREE; pause keeps the `.part` file, and
// a resumed (or relaunched) job runs yt-dlp with `--continue`, which the planner always passes.
//
// RESTART SAFETY. Each job records the pid of its running child. On `restore()`, a job that was
// mid-flight when Lusko died goes back to `queued`, and a child that outlived the dead Lusko is
// killed first (only if that pid is still our yt-dlp), so two processes never write one `.part`.
//
// QUIT. `shutdown()` stops the children but leaves the states as they were, so the next launch
// sees them in flight and resumes them. It is the same path a crash takes.
//
// TEST-LINKED. Tested with a fake engine (state machine) and a real child script (process tree).

import Foundation

// MARK: - Job

struct LuskoDLJob: Codable, Equatable, Identifiable, Sendable {
    enum State: String, Codable, Sendable, CaseIterable {
        case queued, probing, downloading, processing, done, failed, paused, cancelled

        /// A child process is (or should be) running for this job.
        var isActive: Bool { self == .probing || self == .downloading || self == .processing }
        var isFinal: Bool { self == .done || self == .failed || self == .cancelled }
    }

    let id: UUID
    var url: String
    var options: LuskoDLOptions
    var state: State
    var title: String?
    var thumbnail: String?
    var duration: Double?
    var progress: LuskoDLProgress?
    var failure: LuskoDLFailure?
    var outputPath: String?
    var addedAt: Date
    /// Pid (= process group id) of the running download child, so a crash can be cleaned up.
    var childPID: Int32?
    /// D4: what ffprobe found in the finished file (codecs, size) and what, if anything, the
    /// chosen profile did not get. Absent in queue files written before D4, which still load.
    var verified: LuskoDLVerifiedResult?
    /// Sanitized last lines of the failed run (no URLs' queries, no cookie or token values), shown
    /// under the reason. Absent in queue files written before it existed, which still load.
    var failureDetail: String?
}

// MARK: - Store

protocol LuskoDLStore: Sendable {
    func load() -> [LuskoDLJob]
    func save(_ jobs: [LuskoDLJob])
}

/// JSON in Application Support, written atomically (temp file + rename), so a crash mid-write
/// leaves the previous complete file. A file that cannot be decoded is moved aside, never
/// overwritten, so a bad write can be inspected.
struct LuskoDLFileStore: LuskoDLStore {
    struct Envelope: Codable { var version: Int; var jobs: [LuskoDLJob] }
    static let currentVersion = 1

    let path: String
    /// Tells the person when the file could not be read; the app shows and logs the sentence.
    var notice: @Sendable (String) -> Void = { _ in }

    func load() -> [LuskoDLJob] {
        guard let data = FileManager.default.contents(atPath: path) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        if let envelope = try? decoder.decode(Envelope.self, from: data), envelope.version == Self.currentVersion {
            return envelope.jobs
        }
        let aside = path + ".corrupt-\(Int(Date().timeIntervalSince1970))"
        let kept = (try? FileManager.default.moveItem(atPath: path, toPath: aside)) != nil
        notice(kept ? "The download list could not be read. It was set aside as \((aside as NSString).lastPathComponent)."
                    : "The download list could not be read.")
        return []
    }

    func save(_ jobs: [LuskoDLJob]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(Envelope(version: Self.currentVersion, jobs: jobs)) else { return }
        let url = URL(fileURLWithPath: path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

/// `~/Library/Application Support/<bundle id>/downloader/queue.json`. The release and developer
/// builds share nothing, like Cloud Mount.
enum LuskoDLPaths {
    static func supportDirectory(variant: LuskoCloudVariant, home: String) -> String {
        home + "/Library/Application Support/" + variant.bundleID + "/downloader"
    }

    static func queueFile(variant: LuskoCloudVariant, home: String) -> String {
        supportDirectory(variant: variant, home: home) + "/queue.json"
    }
}

// MARK: - Quit gate

enum LuskoDLQuitDecision: Equatable, Sendable {
    case quitNow
    case confirm(running: Int)
}

enum LuskoDLQuitGate {
    /// Jobs with a child process running. Queued and paused jobs lose nothing on quit.
    static func running(in jobs: [LuskoDLJob]) -> Int { jobs.filter { $0.state.isActive }.count }

    static func decide(running: Int) -> LuskoDLQuitDecision {
        running > 0 ? .confirm(running: running) : .quitNow
    }

    static func message(running: Int) -> String { LuskoDLStrings.quitMessage(running: running) }
}

/// The one question the app asks at quit. Foundation only; the app installs the real prompt.
enum LuskoDLQuitHook {
    nonisolated(unsafe) static var ask: () -> Bool = { false }

    /// True when the owner chose to keep Lusko running so downloads can finish.
    static func shouldCancelQuit() -> Bool { ask() }
}

// MARK: - Queue

actor LuskoDLQueue {
    private let engine: any LuskoDLDownloading
    private let store: any LuskoDLStore
    private let reapOrphan: @Sendable (Int32) -> Void
    /// Page resolver: loads an opted-in host's page and names the real media. nil = never resolve.
    private let pageSniffer: (any LuskoDLPageSniffing)?
    private let pageOutcome: @Sendable (URL, LuskoDLResolution) -> Void
    private var maxConcurrent: Int
    private var jobs: [LuskoDLJob] = []
    /// Jobs whose run task has not returned yet. A job in here is never started a second time, so a
    /// pause immediately followed by a resume cannot put two yt-dlp on one `.part` file.
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var observer: (@Sendable ([LuskoDLJob]) -> Void)?

    init(engine: any LuskoDLDownloading, store: any LuskoDLStore, maxConcurrent: Int = 2,
         reapOrphan: @escaping @Sendable (Int32) -> Void = { _ in },
         pageSniffer: (any LuskoDLPageSniffing)? = nil,
         pageOutcome: @escaping @Sendable (URL, LuskoDLResolution) -> Void = { _, _ in }) {
        self.pageSniffer = pageSniffer
        self.pageOutcome = pageOutcome
        self.engine = engine
        self.store = store
        self.maxConcurrent = max(1, maxConcurrent)
        self.reapOrphan = reapOrphan
    }

    // MARK: Reading

    func snapshot() -> [LuskoDLJob] { jobs }
    func job(_ id: UUID) -> LuskoDLJob? { jobs.first { $0.id == id } }
    var runningCount: Int { LuskoDLQuitGate.running(in: jobs) }

    func observe(_ callback: @escaping @Sendable ([LuskoDLJob]) -> Void) {
        observer = callback
        callback(jobs)
    }

    func setMaxConcurrent(_ value: Int) {
        maxConcurrent = max(1, value)
        pump()
    }

    // MARK: Lifecycle

    /// Load the saved queue and carry on. Call once at launch. Idempotent when nothing changed.
    func restore() {
        guard jobs.isEmpty else { pump(); return }
        jobs = store.load()
        for index in jobs.indices {
            if let pid = jobs[index].childPID { reapOrphan(pid); jobs[index].childPID = nil }
            if jobs[index].state.isActive {
                // It was in flight when Lusko stopped. Go again; --continue keeps the bytes already on disk.
                jobs[index].state = .queued
                jobs[index].progress = nil
            }
        }
        persist()
        pump()
    }

    /// Stop every child but leave job states untouched, so the next launch resumes them.
    func shutdown() {
        for task in tasks.values { task.cancel() }
    }

    // MARK: Commands

    @discardableResult
    func add(urlText: String, options: LuskoDLOptions) -> Result<UUID, LuskoDLRejection> {
        switch LuskoDLInput.validate(urlText) {
        case .failure(let reason):
            return .failure(reason)
        case .success(let url):
            let job = LuskoDLJob(id: UUID(), url: url.absoluteString, options: options, state: .queued,
                                 title: nil, thumbnail: nil, duration: nil, progress: nil, failure: nil,
                                 outputPath: nil, addedAt: Date(), childPID: nil)
            jobs.append(job)
            persist()
            pump()
            return .success(job.id)
        }
    }

    func pause(_ id: UUID) {
        guard let index = indexOf(id) else { return }
        switch jobs[index].state {
        case .queued, .probing, .downloading, .processing:
            jobs[index].state = .paused
            tasks[id]?.cancel()
            persist()
            pump()
        default: break
        }
    }

    func resume(_ id: UUID) {
        guard let index = indexOf(id), jobs[index].state == .paused else { return }
        jobs[index].state = .queued
        persist()
        pump()
    }

    func cancel(_ id: UUID) {
        guard let index = indexOf(id) else { return }
        switch jobs[index].state {
        case .queued, .probing, .downloading, .processing, .paused:
            jobs[index].state = .cancelled
            tasks[id]?.cancel()
            persist()
            pump()
        default: break
        }
    }

    /// Put a failed or cancelled job back in line.
    /// `loginBrowser`: when the job failed for want of a login (or unreadable cookies), the retry
    /// uses the browser chosen in Settings NOW, which is the whole point of retrying after choosing
    /// one. `.some(nil)` means "no browser"; the default `nil` leaves the job's options alone.
    func retry(_ id: UUID, loginBrowser: LuskoDLBrowser?? = nil) {
        guard let index = indexOf(id), jobs[index].state == .failed || jobs[index].state == .cancelled else { return }
        if let choice = loginBrowser, jobs[index].failure == .loginRequired || jobs[index].failure == .cookiesUnreadable {
            jobs[index].options.browser = choice
        }
        jobs[index].state = .queued
        jobs[index].failure = nil
        jobs[index].failureDetail = nil
        jobs[index].progress = nil
        persist()
        pump()
    }

    /// Drop a finished entry from the list. Active jobs must be cancelled first.
    func remove(_ id: UUID) {
        guard let index = indexOf(id), !jobs[index].state.isActive else { return }
        jobs.remove(at: index)
        persist()
        notify()  // without this the panel kept showing the removed row until the next unrelated change
    }

    /// Drop every done, failed and cancelled entry. Queued, running and paused jobs stay. Only the
    /// list changes: downloaded files are never touched. Returns how many entries were removed.
    @discardableResult
    func clearFinished() -> Int {
        let before = jobs.count
        jobs.removeAll { $0.state.isFinal }
        let removed = before - jobs.count
        if removed > 0 { persist(); notify() }
        return removed
    }

    // MARK: Scheduling

    private func indexOf(_ id: UUID) -> Int? { jobs.firstIndex { $0.id == id } }

    private func pump() {
        while tasks.count < maxConcurrent,
              let next = jobs.first(where: { $0.state == .queued && tasks[$0.id] == nil }) {
            start(next.id)
        }
        notify()
    }

    private func start(_ id: UUID) {
        guard let index = indexOf(id) else { return }
        jobs[index].state = .probing
        jobs[index].failure = nil
        jobs[index].failureDetail = nil
        jobs[index].verified = nil
        persist()
        tasks[id] = Task { [weak self] in
            guard let self else { return }
            await self.run(id)
            await self.finished(id)
        }
    }

    private func finished(_ id: UUID) {
        tasks[id] = nil
        pump()
    }

    private enum Event: Sendable {
        case spawned(Int32)
        case line(LuskoDLLine)
    }

    private func run(_ id: UUID) async {
        guard let pageURL = job(id).flatMap({ URL(string: $0.url) }), var options = job(id)?.options else {
            return fail(id, .other)
        }
        var url = pageURL
        var pageTitle: String?
        // A page of an opted-in host is loaded first and the media it really shows is fetched
        // instead. Any failure to resolve leaves the pasted url exactly as it was.
        if let resolved = await resolvePage(pageURL, browser: options.browser) {
            url = resolved.mediaURL
            options.referer = resolved.referer.absoluteString
            options.filenameTitle = resolved.title
            pageTitle = resolved.title
        } else if pageSniffer != nil, LuskoDLRenderedHosts.matches(pageURL) {
            // An opted-in page that did not reveal its video (signed out, only the teaser or the
            // decoy, or it would not load) is NEVER downloaded as pasted: the generic extractor
            // would return the decoy. Fail with a retryable "sign in" instead. A pause or cancel
            // that interrupted the load keeps the state the person gave the job.
            if Task.isCancelled { return }
            return fail(id, .signInRequired)
        }
        guard let live = indexOf(id), jobs[live].state == .probing else { return }
        // Cookie fallback: a failure that is not about a login, on a run that used browser cookies,
        // is tried once more without them (LuskoDLCookieFallback). `firstAttempt` remembers what the
        // cookie run said, so the final detail can name both attempts.
        var firstAttempt: (browser: LuskoDLBrowser, detail: String?)?
        var probed = await engine.probe(url: url, browser: options.browser, referer: options.referer)
        if let failure = probed.failure, let browser = options.browser,
           LuskoDLCookieFallback.shouldRetryWithoutCookies(failure: failure, browser: browser),
           let still = indexOf(id), jobs[still].state == .probing, !Task.isCancelled {
            firstAttempt = (browser, probed.failureDetail)
            options.browser = nil
            probed = await engine.probe(url: url, browser: nil, referer: options.referer)
        }
        switch probed {
        case .cancelled:
            return
        case .failed(let failure), .failedWithDetail(let failure, _):
            return fail(id, failure, detail: LuskoDLCookieFallback.detail(firstAttempt: firstAttempt,
                                                                          final: probed.failureDetail))
        case .media(let media):
            guard let index = indexOf(id), jobs[index].state == .probing else { return }
            jobs[index].title = pageTitle ?? media.title
            jobs[index].thumbnail = media.thumbnail
            jobs[index].duration = media.duration
            jobs[index].state = .downloading
            persist()
            notify()
        }

        var outcome = await runDownload(id, url: url, options: options)
        if let failure = outcome.failure, let browser = options.browser,
           LuskoDLCookieFallback.shouldRetryWithoutCookies(failure: failure, browser: browser),
           let still = indexOf(id), jobs[still].state.isActive, !Task.isCancelled {
            firstAttempt = (browser, outcome.failureDetail)
            options.browser = nil
            outcome = await runDownload(id, url: url, options: options)
        }

        guard let index = indexOf(id) else { return }
        // A job the user paused or cancelled meanwhile keeps the state they gave it.
        guard jobs[index].state.isActive else {
            jobs[index].childPID = nil
            persist()
            return
        }
        jobs[index].childPID = nil
        switch outcome {
        case .unmet(let path, let result):
            jobs[index].outputPath = path
            jobs[index].verified = result
            return fail(id, .profileUnmet)
        case .finished(let path, let result):
            jobs[index].state = .done
            jobs[index].outputPath = path
            jobs[index].verified = result
            if var progress = jobs[index].progress { progress.finished = true; jobs[index].progress = progress }
            persist()
        case .failed(let failure), .failedWithDetail(let failure, _):
            return fail(id, failure, detail: LuskoDLCookieFallback.detail(firstAttempt: firstAttempt,
                                                                          final: outcome.failureDetail))
        case .cancelled:
            // Cancelled with no pause/cancel from the user: shutdown. Leave the state for restore().
            persist()
        }
        notify()
    }

    /// One engine download. Events cross from the engine's background thread through an ordered
    /// stream, so progress and the pid are applied in the order they happened.
    private func runDownload(_ id: UUID, url: URL, options: LuskoDLOptions) async -> LuskoDLDownloadOutcome {
        let (stream, continuation) = AsyncStream<Event>.makeStream()
        let consumer = Task { [weak self] in
            for await event in stream { await self?.apply(event, to: id) }
        }
        let outcome = await engine.download(url: url, options: options,
                                            onSpawn: { continuation.yield(.spawned($0)) },
                                            onEvent: { continuation.yield(.line($0)) })
        continuation.finish()
        await consumer.value
        return outcome
    }

    private func resolvePage(_ pageURL: URL, browser: LuskoDLBrowser?) async -> LuskoDLResolvedPage? {
        guard let sniffer = pageSniffer, LuskoDLRenderedHosts.matches(pageURL) else { return nil }
        let engine = self.engine
        let outcome = pageOutcome
        return await LuskoDLPageResolution.resolve(
            pageURL: pageURL, sniffer: sniffer,
            probeDuration: { media in
                if case .media(let found) = await engine.probe(url: media, browser: browser,
                                                               referer: pageURL.absoluteString) { return found.duration }
                return nil
            },
            onOutcome: { outcome(pageURL, $0) })
    }

    private func apply(_ event: Event, to id: UUID) {
        guard let index = indexOf(id), jobs[index].state.isActive else { return }
        switch event {
        case .spawned(let pid):
            jobs[index].childPID = pid
            persist()
        case .line(.progress(let progress)):
            jobs[index].progress = progress
            if jobs[index].state == .processing { jobs[index].state = .downloading }
            notify()
        case .line(.postprocess(_, let finished, _)):
            if !finished, jobs[index].state != .processing {
                jobs[index].state = .processing
                persist()
            }
            notify()
        case .line(.ignored):
            break
        }
    }

    private func fail(_ id: UUID, _ failure: LuskoDLFailure, detail: String? = nil) {
        guard let index = indexOf(id), jobs[index].state.isActive else { return }
        jobs[index].state = .failed
        jobs[index].failure = failure
        jobs[index].failureDetail = detail
        jobs[index].childPID = nil
        persist()
        notify()
    }

    private func persist() { store.save(jobs) }
    private func notify() { observer?(jobs) }
}
