// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The bundled ffmpeg (Contents/Helpers, staged by Tools/lusko-downloader-helper.sh), used only for what macOS cannot read
// or write. It is given files and nothing else: its protocols are limited to local ones, so no input can make it use the
// network. TEST-LINKED.

import Foundation

struct LuskoConvertFFmpeg: Equatable, Sendable {
    let ffmpeg: String
    let ffprobe: String

    /// Nil in a build without the helpers.
    static func locate(bundlePath: String = Bundle.main.bundlePath,
                       isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) -> LuskoConvertFFmpeg? {
        let folder = bundlePath + "/" + LuskoDLHelperLocation.helpersRelative
        let found = LuskoConvertFFmpeg(ffmpeg: folder + "/ffmpeg", ffprobe: folder + "/ffprobe")
        return isExecutable(found.ffmpeg) && isExecutable(found.ffprobe) ? found : nil
    }

    struct Probe: Equatable, Sendable {
        var seconds = 0.0
        /// As shown, with the camera's rotation applied. Zero without a picture track.
        var width = 0
        var height = 0
        var frameRate = 0.0
        var hasSound = false
        /// Of the first sound track, which is the one an encode takes.
        var channels = 0
        var soundTracks = 0
        /// 16 or 24: what a copy that loses nothing is written with.
        var bits = 16
        var hasPicture: Bool { width > 0 && height > 0 }
    }

    private static let protocols = ["-protocol_whitelist", "file,pipe,crypto"]
    /// An input as ffmpeg is given it: never read as an option, or as another protocol.
    static func input(_ url: URL) -> [String] { protocols + ["-i", "file:" + url.path] }

    /// Nil when the file is not read, and when `isCancelled` says so first.
    func probe(_ url: URL, isCancelled: () -> Bool = { false }) -> Probe? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: ffprobe)
        process.arguments = ["-v", "error", "-print_format", "json", "-show_format", "-show_streams"] + Self.input(url)
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        // Read aside, so that a cancel is heard. A file that never stops being read is given up on.
        let read = DispatchSemaphore(value: 0)
        var data = Data()
        DispatchQueue.global().async {
            data = out.fileHandleForReading.readDataToEndOfFile()
            read.signal()
        }
        let limit = Date().addingTimeInterval(60)
        while read.wait(timeout: .now() + .milliseconds(50)) == .timedOut {
            guard isCancelled() || Date() > limit else { continue }
            kill(process.processIdentifier, SIGKILL)
            read.wait()
            break
        }
        process.waitUntilExit()
        guard !isCancelled(), process.terminationStatus == 0 else { return nil }
        return Self.parse(data)
    }

    static func parse(_ data: Data) -> Probe? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let streams = root["streams"] as? [[String: Any]] else { return nil }
        var probe = Probe()
        probe.seconds = ((root["format"] as? [String: Any])?["duration"] as? String).flatMap(Double.init) ?? 0
        for stream in streams {
            switch stream["codec_type"] as? String {
            case "audio":
                probe.hasSound = true
                probe.soundTracks += 1
                guard probe.soundTracks == 1 else { continue }
                probe.channels = stream["channels"] as? Int ?? 0
                // Lossless sound says how many bits in one of these two; the rest says nothing, or 0.
                let raw = (stream["bits_per_raw_sample"] as? String).flatMap { Int($0) } ?? 0
                if max(raw, stream["bits_per_sample"] as? Int ?? 0) > 16 { probe.bits = 24 }
            case "video":
                // Cover art in a music file is a "video" stream too.
                if (stream["disposition"] as? [String: Any])?["attached_pic"] as? Int == 1 { continue }
                var width = stream["width"] as? Int ?? 0, height = stream["height"] as? Int ?? 0
                let turns = (stream["side_data_list"] as? [[String: Any]])?.compactMap { $0["rotation"] as? Int }.first ?? 0
                if abs(turns) % 180 == 90 { swap(&width, &height) }
                (probe.width, probe.height) = (width, height)
                let rate = (stream["avg_frame_rate"] as? String)?.split(separator: "/").compactMap { Double($0) } ?? []
                if rate.count == 2, rate[1] > 0 { probe.frameRate = rate[0] / rate[1] }
            default: break
            }
        }
        return probe
    }

    enum RunError: Error, Equatable {
        case cancelled
        case failed(String)
    }

    /// Runs one encode. `arguments` are what follows the global options; the output must be a new file.
    func run(_ arguments: [String], seconds: Double, progress: @escaping (Double) -> Void,
             isCancelled: () -> Bool, stallSeconds: Double = 180) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: ffmpeg)
        process.arguments = ["-nostdin", "-hide_banner", "-loglevel", "error", "-n", "-nostats", "-progress", "pipe:1"] + arguments
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        let lock = NSLock()
        var log = ""
        var heard = Date()
        out.fileHandleForReading.readabilityHandler = { handle in
            lock.withLock { heard = Date() }
            let text = String(decoding: handle.availableData, as: UTF8.self)
            guard seconds > 0 else { return }
            for line in text.split(separator: "\n") where line.hasPrefix("out_time_us=") {
                if let done = Double(line.dropFirst("out_time_us=".count)) { progress(min(0.99, max(0, done / 1_000_000 / seconds))) }
            }
        }
        err.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            lock.withLock {
                log += String(decoding: data, as: UTF8.self)
                if log.count > 2_000 { log.removeFirst(log.count - 2_000) }
            }
        }
        defer {
            out.fileHandleForReading.readabilityHandler = nil
            err.fileHandleForReading.readabilityHandler = nil
        }
        do { try process.run() } catch { throw RunError.failed(error.localizedDescription) }
        while process.isRunning {
            let stalled = Date().timeIntervalSince(lock.withLock { heard }) > stallSeconds
            if stalled || isCancelled() {
                process.terminate()
                let deadline = Date().addingTimeInterval(2)
                while process.isRunning, Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                process.waitUntilExit()
                throw stalled ? RunError.failed("ffmpeg stopped responding") : RunError.cancelled
            }
            Thread.sleep(forTimeInterval: 0.03)
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = lock.withLock { log.trimmingCharacters(in: .whitespacesAndNewlines) }
            throw RunError.failed(message.split(separator: "\n").last.map(String.init) ?? "ffmpeg \(process.terminationStatus)")
        }
    }
}
