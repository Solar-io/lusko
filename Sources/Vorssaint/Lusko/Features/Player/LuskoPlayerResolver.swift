// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-P. Turns a queue entry into a playable URL by running the bundled yt-dlp, and caches the
// answers: stream URLs until their `expire=` time, metadata for the life of the session.
//
// The process call goes through `LuskoDLProcessRunner`, the same runner the Downloader uses, so
// cancellation and timeouts behave identically. Tests point `LuskoPlayerYTDLPClient` at a stub
// shell script (Tests/LuskoPlayerTests.swift), so the resolver is exercised against real process
// execution without touching the network.
//
// TEST-LINKED (build.sh's `Features/*/*.swift` glob).

import Foundation

enum LuskoPlayerFailure: Error, Equatable, Sendable {
    /// The bundled yt-dlp is missing or cannot be launched. The UI shows a clear state for this.
    case engineMissing
    /// yt-dlp ran and refused the URL. `detail` is its sanitized last words.
    case unavailable(detail: String)
    case timedOut
    case cancelled
    /// yt-dlp exited cleanly but printed something we cannot read.
    case unreadable
    /// The item never reached readyToPlay within the load watchdog's window.
    case stalled
}

/// Which audio format a stream URL is asked for. HLS is the first choice: YouTube's HLS audio (format
/// 234/233) loads and seeks for long videos, where the progressive m4a of a three-hour video stayed
/// at "waiting" forever. Progressive is the fallback after an HLS attempt fails.
enum LuskoPlayerStreamFormat: String, Equatable, Sendable {
    case hls
    case progressive
}

/// The three questions the resolver asks yt-dlp. A protocol so the resolver can be tested with a
/// fake; the real answer comes from `LuskoPlayerYTDLPClient`.
protocol LuskoPlayerExtracting: Sendable {
    func metadata(sourceURL: String) async throws -> LuskoPlayerMetadata
    func playlist(sourceURL: String) async throws -> LuskoPlayerPlaylist
    func streamURL(sourceURL: String, format: LuskoPlayerStreamFormat) async throws -> URL
}

/// The real yt-dlp, run through the Downloader's process runner.
struct LuskoPlayerYTDLPClient: LuskoPlayerExtracting {
    let executable: String
    var bundlePath: String = Bundle.main.bundlePath
    var environment: [String: String] = LuskoDLProcessRunner.minimalEnvironment()
    var metadataTimeout: TimeInterval = 60
    var playlistTimeout: TimeInterval = 120
    var streamTimeout: TimeInterval = 60

    /// The preferred audio: YouTube's HLS audio (234, then 233), then m4a, then anything audio. The HLS
    /// manifest is the one that plays and seeks for a three-hour video. Audio only, so no video format
    /// is ever requested.
    static let audioFormat = "234/233/bestaudio[ext=m4a]/bestaudio"
    /// The progressive fallback, forced after an HLS attempt fails: a plain m4a file, then anything audio.
    static let progressiveAudioFormat = "bestaudio[ext=m4a]/bestaudio"

    static func selector(for format: LuskoPlayerStreamFormat) -> String {
        format == .hls ? audioFormat : progressiveAudioFormat
    }

    static func metadataArguments(sourceURL: String) -> [String] {
        ["--ignore-config", "--no-colors", "--no-warnings", "--no-playlist", "--skip-download", "-J", "--", sourceURL]
    }

    static func playlistArguments(sourceURL: String) -> [String] {
        ["--ignore-config", "--no-colors", "--no-warnings", "--flat-playlist", "-J", "--", sourceURL]
    }

    static func streamArguments(sourceURL: String, format: LuskoPlayerStreamFormat = .hls) -> [String] {
        ["--ignore-config", "--no-colors", "--no-warnings", "--no-playlist", "-f", selector(for: format), "-g", "--", sourceURL]
    }

    func metadata(sourceURL: String) async throws -> LuskoPlayerMetadata {
        let stdout = try await run(Self.metadataArguments(sourceURL: sourceURL), timeout: metadataTimeout)
        do { return try LuskoPlayerMetadata.parse(stdout) } catch { throw LuskoPlayerFailure.unreadable }
    }

    func playlist(sourceURL: String) async throws -> LuskoPlayerPlaylist {
        let stdout = try await run(Self.playlistArguments(sourceURL: sourceURL), timeout: playlistTimeout)
        do { return try LuskoPlayerPlaylist.parse(stdout) } catch { throw LuskoPlayerFailure.unreadable }
    }

    func streamURL(sourceURL: String, format: LuskoPlayerStreamFormat) async throws -> URL {
        let stdout = try await run(Self.streamArguments(sourceURL: sourceURL, format: format), timeout: streamTimeout)
        do {
            return try LuskoPlayerStreamURL.parse(stdout: String(decoding: stdout, as: UTF8.self))
        } catch {
            throw LuskoPlayerFailure.unreadable
        }
    }

    private func run(_ arguments: [String], timeout: TimeInterval) async throws -> Data {
        guard FileManager.default.isExecutableFile(atPath: executable) else { throw LuskoPlayerFailure.engineMissing }
        let result = await LuskoDLProcessRunner.run(executable: executable,
                                                    arguments: LuskoDLHelpers.jsRuntimeArguments(bundlePath: bundlePath)
                                                        + arguments,
                                                    environment: environment, captureStdout: true, timeout: timeout)
        if result.cancelled { throw LuskoPlayerFailure.cancelled }
        if result.timedOut { throw LuskoPlayerFailure.timedOut }
        if case .launchFailed = result.termination { throw LuskoPlayerFailure.engineMissing }
        guard result.succeeded else {
            let detail = LuskoDLDiagnostics.summary(stderr: result.stderrTail, termination: result.termination)
            throw LuskoPlayerFailure.unavailable(detail: detail.isEmpty ? "yt-dlp failed." : detail)
        }
        return result.stdout
    }
}

/// A resolved entry: the URL to play, and what yt-dlp knows about it when that was asked for.
struct LuskoPlayerResolved: Equatable, Sendable {
    let url: URL
    let metadata: LuskoPlayerMetadata?
}

actor LuskoPlayerResolver {
    private struct CachedStream {
        let url: URL
        let expires: Date
    }

    private let client: any LuskoPlayerExtracting
    private let now: @Sendable () -> Date
    /// Used when a URL does not say when it expires.
    private let fallbackLifetime: TimeInterval
    /// A URL is refetched this long before it expires, so a track never starts on a dying URL.
    private let refreshMargin: TimeInterval
    private let metadataLimit: Int

    private var streams: [String: CachedStream] = [:]
    private var metadataByKey: [String: LuskoPlayerMetadata] = [:]
    private var metadataOrder: [String] = []

    init(client: any LuskoPlayerExtracting,
         now: @escaping @Sendable () -> Date = { Date() },
         fallbackLifetime: TimeInterval = 300,
         refreshMargin: TimeInterval = 60,
         metadataLimit: Int = 500) {
        self.client = client
        self.now = now
        self.fallbackLifetime = fallbackLifetime
        self.refreshMargin = refreshMargin
        self.metadataLimit = metadataLimit
    }

    /// The playable URL for an entry. `forceRefresh` ignores the cache: that is the one retry a
    /// stale URL gets. `format` picks the audio asked for; each format has its own cache entry.
    func resolve(sourceURL: String, withMetadata: Bool, forceRefresh: Bool = false,
                 format: LuskoPlayerStreamFormat = .hls) async throws -> LuskoPlayerResolved {
        let url = try await streamURL(sourceURL: sourceURL, format: format, forceRefresh: forceRefresh)
        var metadata: LuskoPlayerMetadata?
        if withMetadata {
            metadata = try? await cachedMetadata(sourceURL: sourceURL)
        }
        return LuskoPlayerResolved(url: url, metadata: metadata)
    }

    /// The metadata for one video, cached for the session. Used to decide a pasted video's lane.
    func metadata(sourceURL: String) async throws -> LuskoPlayerMetadata {
        try await cachedMetadata(sourceURL: sourceURL)
    }

    func playlist(sourceURL: String) async throws -> LuskoPlayerPlaylist {
        try await client.playlist(sourceURL: sourceURL)
    }

    /// Drops the cached URLs (every format) for one entry, so the next `resolve` asks yt-dlp again.
    func invalidate(sourceURL: String) {
        for format in [LuskoPlayerStreamFormat.hls, .progressive] {
            streams[Self.cacheKey(sourceURL, format)] = nil
        }
    }

    /// Cached URLs, for tests and diagnostics.
    var cachedStreamCount: Int { streams.count }

    // MARK: - Internals

    private static func cacheKey(_ sourceURL: String, _ format: LuskoPlayerStreamFormat) -> String {
        "\(format.rawValue)\u{0}\(sourceURL)"
    }

    private func streamURL(sourceURL: String, format: LuskoPlayerStreamFormat, forceRefresh: Bool) async throws -> URL {
        let current = now()
        let key = Self.cacheKey(sourceURL, format)
        if !forceRefresh, let cached = streams[key], cached.expires.timeIntervalSince(current) > refreshMargin {
            return cached.url
        }
        let url = try await client.streamURL(sourceURL: sourceURL, format: format)
        let expires = LuskoPlayerStreamURL.expiry(of: url) ?? current.addingTimeInterval(fallbackLifetime)
        streams[key] = CachedStream(url: url, expires: expires)
        return url
    }

    private func cachedMetadata(sourceURL: String) async throws -> LuskoPlayerMetadata {
        if let known = metadataByKey[sourceURL] { return known }
        let fetched = try await client.metadata(sourceURL: sourceURL)
        metadataByKey[sourceURL] = fetched
        metadataOrder.append(sourceURL)
        if metadataOrder.count > metadataLimit {
            let oldest = metadataOrder.removeFirst()
            metadataByKey[oldest] = nil
        }
        return fetched
    }
}
