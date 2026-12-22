// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, D1. The engine: where the bundled yt-dlp and ffmpeg live, and the two things we ask of
// them, probe and download (docs/lusko/WPI-DOWNLOADER.md §3.1, LuskoDLEngine + LuskoDLProbe).
//
// Layout produced by Tools/lusko-downloader-helper.sh inside the app bundle:
//   Contents/Resources/Downloader/yt-dlp/yt-dlp_macos   (onedir release; its `_internal/` sits beside it)
//   Contents/Helpers/ffmpeg, ffprobe       (`--ffmpeg-location` points at Contents/Helpers)
//   Contents/Helpers/lusko-js, qjs         (`--js-runtimes quickjs:…/lusko-js`, which sandboxes qjs)
// A build without them reports the feature unavailable (the absence IS the signal, as for rclone).
//
// The queue talks to the `LuskoDLDownloading` protocol, so its state machine is tested with a
// fake and the real engine is tested against a fake child script and, in Tests/LuskoDownloaderLiveTests.sh,
// against the real binaries.
//
// TEST-LINKED.

import Foundation

// MARK: - Helper location

struct LuskoDLHelpers: Equatable, Sendable {
    /// `…/Contents/Resources/Downloader/yt-dlp/yt-dlp_macos`
    let ytdlp: String
    /// `…/Contents/Helpers`, the directory holding `ffmpeg` and `ffprobe`.
    let ffmpegDirectory: String

    static let pluginsRelative = "Contents/Resources/Downloader/plugins"

    /// Lusko's own yt-dlp plugins, always from the APP BUNDLE: the engine in use is usually the auto-updated one in
    /// Application Support (LuskoDLUpdater), so the folder is not found by walking up from `ytdlp`.
    /// Today: Brightcove manifests over https (9now through a VPN). Nothing is added when the folder is missing.
    static func pluginArguments(bundlePath: String = Bundle.main.bundlePath,
                                exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> [String] {
        let dir = bundlePath + "/" + pluginsRelative
        return exists(dir) ? ["--plugin-dirs", dir] : []
    }

    static let jsRuntimeRelative = "Contents/Helpers/lusko-js"
    static let qjsRelative = "Contents/Helpers/qjs"

    /// The JavaScript runtime yt-dlp solves YouTube's challenge with: the bundled quickjs-ng, only ever through the
    /// `lusko-js` sandbox (Tools/lusko-js). Without a runtime the media URL answers HTTP 403 part way through. Always
    /// from the APP BUNDLE, so an auto-updated engine uses it too. `--no-js-runtimes` comes first because a deno found
    /// on the machine would otherwise take priority, and stays alone when the sandbox or qjs is missing: nothing
    /// unsandboxed runs instead.
    static func jsRuntimeArguments(bundlePath: String = Bundle.main.bundlePath,
                                   isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) -> [String] {
        let wrapper = bundlePath + "/" + jsRuntimeRelative
        guard isExecutable(wrapper), isExecutable(bundlePath + "/" + qjsRelative) else { return ["--no-js-runtimes"] }
        return ["--no-js-runtimes", "--js-runtimes", "quickjs:" + wrapper]
    }

    /// What every probe and download gets from the app bundle, ahead of the job's own arguments.
    static func bundleArguments(bundlePath: String) -> [String] {
        jsRuntimeArguments(bundlePath: bundlePath) + pluginArguments(bundlePath: bundlePath)
    }
}

enum LuskoDLHelperLocation: Equatable, Sendable {
    case available(LuskoDLHelpers)
    case missing(expected: String)

    static let ytdlpRelative = "Contents/Resources/Downloader/yt-dlp/yt-dlp_macos"
    static let helpersRelative = "Contents/Helpers"

    /// `isExecutable` is injected so tests do not need a real bundle.
    static func locate(bundlePath: String, isExecutable: (String) -> Bool) -> LuskoDLHelperLocation {
        let ytdlp = bundlePath + "/" + ytdlpRelative
        let dir = bundlePath + "/" + helpersRelative
        guard isExecutable(ytdlp) else { return .missing(expected: ytdlp) }
        for tool in ["ffmpeg", "ffprobe"] where !isExecutable(dir + "/" + tool) {
            return .missing(expected: dir + "/" + tool)
        }
        return .available(LuskoDLHelpers(ytdlp: ytdlp, ffmpegDirectory: dir))
    }

    static func locate(bundlePath: String) -> LuskoDLHelperLocation {
        locate(bundlePath: bundlePath, isExecutable: { FileManager.default.isExecutableFile(atPath: $0) })
    }
}

// MARK: - Engine contract

enum LuskoDLDownloadOutcome: Equatable, Sendable {
    /// `result` is what the bundled ffprobe found (D4); nil when there was no file path or no
    /// ffprobe to ask. A `.finished` outcome always means the profile was met.
    case finished(path: String?, result: LuskoDLVerifiedResult? = nil)
    /// D4: yt-dlp succeeded but the file does not meet the profile, even after a re-encode.
    case unmet(path: String?, result: LuskoDLVerifiedResult)
    case failed(LuskoDLFailure)
    /// Same as `.failed`, with the sanitized last lines of the run (LuskoDLDiagnostics).
    case failedWithDetail(LuskoDLFailure, String)
    case cancelled
}

enum LuskoDLProbeOutcome: Equatable, Sendable {
    case media(LuskoDLMedia)
    case failed(LuskoDLFailure)
    case failedWithDetail(LuskoDLFailure, String)
    case cancelled
}

protocol LuskoDLDownloading: Sendable {
    func probe(url: URL) async -> LuskoDLProbeOutcome
    /// F14: the probe with the job's login browser. Engines that ignore logins need not implement it.
    func probe(url: URL, browser: LuskoDLBrowser?) async -> LuskoDLProbeOutcome
    /// Page resolver: the probe with the page the media came from as `--referer`.
    func probe(url: URL, browser: LuskoDLBrowser?, referer: String?) async -> LuskoDLProbeOutcome
    /// Events arrive on a background thread, in order. Task cancellation stops the child tree.
    /// `onSpawn` receives the child's pid (also its process group id) so the queue can record it.
    func download(url: URL, options: LuskoDLOptions,
                  onSpawn: @escaping @Sendable (Int32) -> Void,
                  onEvent: @escaping @Sendable (LuskoDLLine) -> Void) async -> LuskoDLDownloadOutcome
}

extension LuskoDLDownloading {
    func probe(url: URL, browser: LuskoDLBrowser?) async -> LuskoDLProbeOutcome { await probe(url: url) }
    func probe(url: URL, browser: LuskoDLBrowser?, referer: String?) async -> LuskoDLProbeOutcome {
        await probe(url: url, browser: browser)
    }
}

/// The engine of a build with no bundled helper: every job fails with a clear reason.
struct LuskoDLUnavailableEngine: LuskoDLDownloading {
    func probe(url: URL) async -> LuskoDLProbeOutcome { .failed(.engineMissing) }
    func download(url: URL, options: LuskoDLOptions,
                  onSpawn: @escaping @Sendable (Int32) -> Void,
                  onEvent: @escaping @Sendable (LuskoDLLine) -> Void) async -> LuskoDLDownloadOutcome { .failed(.engineMissing) }
}

// MARK: - The real engine

struct LuskoDLEngine: LuskoDLDownloading {
    let helpers: LuskoDLHelpers
    var bundlePath: String = Bundle.main.bundlePath
    var environment: [String: String] = LuskoDLProcessRunner.minimalEnvironment()
    var probeTimeout: TimeInterval = 90
    /// How long the child gets between SIGTERM and SIGKILL.
    var killGrace: TimeInterval = 2
    /// A re-encode of a long video is slow; this only stops a hung ffmpeg.
    var reencodeTimeout: TimeInterval = 6 * 3600

    func probe(url: URL) async -> LuskoDLProbeOutcome { await probe(url: url, browser: nil) }

    func probe(url: URL, browser: LuskoDLBrowser?) async -> LuskoDLProbeOutcome {
        await probe(url: url, browser: browser, referer: nil)
    }

    func probe(url: URL, browser: LuskoDLBrowser?, referer: String?) async -> LuskoDLProbeOutcome {
        let arguments: [String]
        do { arguments = try LuskoDLPostProcess.probeArguments(url: url, ffmpegDirectory: helpers.ffmpegDirectory,
                                                               browser: browser, referer: referer) }
        catch { return .failed(.other) }
        let handle = LuskoDLProcessHandle(grace: killGrace)
        let result = await LuskoDLProcessRunner.run(executable: helpers.ytdlp,
                                                    arguments: LuskoDLHelpers.bundleArguments(bundlePath: bundlePath) + arguments,
                                                    environment: environment, handle: handle,
                                                    captureStdout: true, timeout: probeTimeout)
        if result.cancelled { return .cancelled }
        if result.timedOut {
            return .make(failure: .network, detail: "yt-dlp did not answer within \(Int(probeTimeout)) seconds.")
        }
        guard result.succeeded else { return probeFailure(for: result) }
        do { return .media(try LuskoDLProbeParser.parse(result.stdout)) }
        catch {
            // Exit 0 but nothing we can read: say so, with what yt-dlp did print.
            let note = LuskoDLDiagnostics.summary(stderr: result.stderrTail, termination: nil)
            let head = "yt-dlp answered but the answer could not be read (\(error), \(result.stdout.count) bytes)."
            return .make(failure: .other, detail: LuskoDLDiagnostics.sanitize(note.isEmpty ? head : head + " " + note))
        }
    }

    func download(url: URL, options: LuskoDLOptions,
                  onSpawn: @escaping @Sendable (Int32) -> Void,
                  onEvent: @escaping @Sendable (LuskoDLLine) -> Void) async -> LuskoDLDownloadOutcome {
        let arguments: [String]
        do { arguments = try LuskoDLPostProcess.downloadArguments(url: url, options: options,
                                                                  ffmpegDirectory: helpers.ffmpegDirectory) }
        catch { return .failed(.other) }
        try? FileManager.default.createDirectory(atPath: options.destination, withIntermediateDirectories: true)
        let tracker = FinalPathTracker()
        let handle = LuskoDLProcessHandle(grace: killGrace)
        let result = await LuskoDLProcessRunner.run(executable: helpers.ytdlp,
                                                    arguments: LuskoDLHelpers.bundleArguments(bundlePath: bundlePath) + arguments,
                                                    environment: environment, handle: handle,
                                                    onSpawn: onSpawn) { line in
            let parsed = LuskoDLProgressParser.parse(line: line)
            tracker.observe(parsed)
            if parsed != .ignored { onEvent(parsed) }
        }
        if result.cancelled { return .cancelled }
        guard result.succeeded else { return downloadFailure(for: result) }
        return await verify(path: tracker.path, options: options, onEvent: onEvent)
    }

    // MARK: - D4 verification

    /// Ask ffprobe what the file is. For `.best` that is recorded and never fails the job. For
    /// `.mp4Compatible` / `.audioOnly` an unmet profile is repaired by ONE ffmpeg re-encode when
    /// only the codecs are wrong (never when the file already complies), then checked again.
    func verify(path: String?, options: LuskoDLOptions,
                onEvent: @escaping @Sendable (LuskoDLLine) -> Void) async -> LuskoDLDownloadOutcome {
        guard let path else { return .finished(path: nil) }
        // A site that blocks the download (9now outside Australia) can answer every chunk with its web page; yt-dlp
        // saves that as the video and exits 0. It is never a finished download: fail it and remove the page.
        if LuskoDLWebPageCheck.isWebPage(path: path) {
            try? FileManager.default.removeItem(atPath: path)
            return .failedWithDetail(.geoBlocked, LuskoDLWebPageCheck.detail)
        }
        let strict = options.profile != .best
        guard let report = await probeFile(path) else {
            return strict ? .unmet(path: path, result: .unreadable) : .finished(path: path)
        }
        var currentPath = path
        var result = LuskoDLVerifiedResult.evaluate(profile: options.profile, report: report,
                                                    fileExtension: URL(fileURLWithPath: currentPath).pathExtension)
        if options.profile == .mp4Compatible, result.fixableByReencode,
           let fixedPath = await reencode(path: currentPath, onEvent: onEvent),
           let fixedReport = await probeFile(fixedPath) {
            currentPath = fixedPath
            result = LuskoDLVerifiedResult.evaluate(profile: options.profile, report: fixedReport,
                                                    fileExtension: URL(fileURLWithPath: currentPath).pathExtension,
                                                    reencoded: true)
        }
        return result.isSatisfied ? .finished(path: currentPath, result: result)
                                  : .unmet(path: currentPath, result: result)
    }

    private func probeFile(_ path: String) async -> LuskoDLProbeReport? {
        guard let arguments = LuskoDLProbeReport.ffprobeArguments(path: path) else { return nil }
        let run = await LuskoDLProcessRunner.run(executable: helpers.ffmpegDirectory + "/ffprobe", arguments: arguments,
                                                 environment: environment, handle: LuskoDLProcessHandle(grace: killGrace),
                                                 captureStdout: true, timeout: 60)
        guard run.succeeded else { return nil }
        return try? LuskoDLProbeReport.parse(run.stdout)
    }

    /// Re-encode to H.264 + AAC in an .mp4 and swap it in. Returns the new path, or nil when it
    /// failed (the original is left exactly as it was).
    private func reencode(path: String, onEvent: @escaping @Sendable (LuskoDLLine) -> Void) async -> String? {
        guard let temp = LuskoDLPostProcess.recodeTemporaryPath(for: path),
              let final = LuskoDLPostProcess.recodeFinalPath(for: path),
              let arguments = LuskoDLPostProcess.recodeArguments(input: path, output: temp) else { return nil }
        onEvent(.postprocess(name: "LuskoRecode", finished: false, path: nil))
        let run = await LuskoDLProcessRunner.run(executable: helpers.ffmpegDirectory + "/ffmpeg", arguments: arguments,
                                                 environment: environment, handle: LuskoDLProcessHandle(grace: killGrace),
                                                 timeout: reencodeTimeout)
        let fm = FileManager.default
        guard run.succeeded else { try? fm.removeItem(atPath: temp); return nil }
        do {
            if final == path {
                _ = try fm.replaceItemAt(URL(fileURLWithPath: path), withItemAt: URL(fileURLWithPath: temp))
            } else {
                try? fm.removeItem(atPath: final)
                try fm.moveItem(atPath: temp, toPath: final)
                try? fm.removeItem(atPath: path)
            }
        } catch {
            try? fm.removeItem(atPath: temp)
            return nil
        }
        onEvent(.postprocess(name: "LuskoRecode", finished: true, path: final))
        return final
    }

    private func classified(_ result: LuskoDLProcessResult) -> (LuskoDLFailure, String?) {
        if case .launchFailed = result.termination { return (.engineMissing, nil) }
        let detail = LuskoDLDiagnostics.summary(stderr: result.stderrTail, termination: result.termination)
        return (LuskoDLFailure.classify(stderr: result.stderrTail), detail)
    }

    private func probeFailure(for result: LuskoDLProcessResult) -> LuskoDLProbeOutcome {
        let (failure, detail) = classified(result)
        return .make(failure: failure, detail: detail)
    }

    private func downloadFailure(for result: LuskoDLProcessResult) -> LuskoDLDownloadOutcome {
        let (failure, detail) = classified(result)
        return .make(failure: failure, detail: detail)
    }

    /// The last path a post-processor reported. `MoveFiles` runs last, so that is the final file.
    private final class FinalPathTracker: @unchecked Sendable {
        private let lock = NSLock()
        private var value: String?
        func observe(_ line: LuskoDLLine) {
            if case .postprocess(_, _, let path?) = line { lock.lock(); value = path; lock.unlock() }
        }
        var path: String? { lock.lock(); defer { lock.unlock() }; return value }
    }
}

/// Whether a "downloaded" file is really an HTML page. Reads the first bytes only.
enum LuskoDLWebPageCheck {
    static let detail = "The site sent a web page instead of the video, usually its \u{201C}not available where you are\u{201D} page. A VPN in the site's country may help."

    static func isWebPage(path: String) -> Bool {
        guard let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 512), !data.isEmpty else { return false }
        return isWebPage(head: data)
    }

    static func isWebPage(head: Data) -> Bool {
        let text = String(decoding: head, as: UTF8.self)
            .drop(while: { $0 == "\u{FEFF}" || $0.isWhitespace }).prefix(64).lowercased()
        return text.hasPrefix("<!doctype html") || text.hasPrefix("<html") || text.hasPrefix("<head")
    }
}
