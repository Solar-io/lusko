// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Filer reads pictures in a CHILD PROCESS, so that what Vision needs to read them is given back.
//
// Why: Vision's text recognizer keeps its network and working buffers for the life of the process. Measured in a VM (no Neural Engine), the
// app grew from 106 MB to about 750 MB over its first 40 pictures and stayed there after the read, however long it then sat idle (heap:
// reachable, zero leaks, a few dozen 13 to 15 MB blocks; it saturates, 860 MB at 40 scans and 874 MB at 100, so it is a cache and not a leak
// per picture). Nothing in the app can free it. A process can: the child is started the first time a picture needs reading, and it
// is stopped after `idleSeconds` without work, which returns all of it to the system. The side effect is containment: a picture that
// crashes Vision crashes the child, not Lusko, and the file simply comes back with no text.
//
// The app starts itself with `--filer-ocr-helper` (see main.swift); the child reads frames on stdin and answers on stdout, one at a time.
// A frame is: 4 bytes header length, 4 bytes body length (both big-endian), a JSON header, a body (a PNG for a request, empty for a reply).
//
// TEST-LINKED: Foundation, CoreGraphics and ImageIO only, plus the `LuskoVisionPerforming` protocol.

import CoreGraphics
import Foundation
import ImageIO

enum FilerOCRHelper {
    /// The command line flag that makes the app act as the picture-reading child instead of starting.
    static let flag = "--filer-ocr-helper"
}

// MARK: framing

enum FilerOCRFrames {
    /// Writes one frame. False when the other end has gone away.
    @discardableResult
    static func write(_ header: [String: Any], body: Data = Data(), to handle: FileHandle) -> Bool {
        guard let json = try? JSONSerialization.data(withJSONObject: header) else { return false }
        var out = Data()
        out.append(contentsOf: bigEndian(UInt32(json.count)))
        out.append(contentsOf: bigEndian(UInt32(body.count)))
        out.append(json)
        out.append(body)
        do { try handle.write(contentsOf: out); return true } catch { return false }
    }

    /// Reads one frame, or nil at the end of the stream (the other end closed or died) or when the frame is not well formed.
    static func read(from handle: FileHandle) -> (header: [String: Any], body: Data)? {
        guard let sizes = exactly(8, from: handle) else { return nil }
        let headerLength = Int(number(sizes.prefix(4))), bodyLength = Int(number(sizes.suffix(4)))
        guard headerLength > 0, headerLength <= 1 << 20, bodyLength >= 0, bodyLength <= 1 << 28 else { return nil }
        guard let headerData = exactly(headerLength, from: handle),
              let header = (try? JSONSerialization.jsonObject(with: headerData)) as? [String: Any] else { return nil }
        guard let body = exactly(bodyLength, from: handle) else { return nil }
        return (header, body)
    }

    private static func exactly(_ count: Int, from handle: FileHandle) -> Data? {
        var data = Data()
        while data.count < count {
            guard let part = try? handle.read(upToCount: count - data.count), !part.isEmpty else { return nil }
            data.append(part)
        }
        return data
    }

    private static func bigEndian(_ value: UInt32) -> [UInt8] { [UInt8(value >> 24 & 0xff), UInt8(value >> 16 & 0xff), UInt8(value >> 8 & 0xff), UInt8(value & 0xff)] }
    private static func number(_ bytes: Data) -> UInt32 { bytes.reduce(0) { $0 << 8 | UInt32($1) } }
}

// MARK: the child

enum FilerOCRHelperLoop {
    /// Answers requests until the input closes. One request at a time, each in its own autorelease pool.
    static func run(input: FileHandle, output: FileHandle, vision: LuskoVisionPerforming) {
        while let frame = FilerOCRFrames.read(from: input) {
            var reply: [String: Any] = ["ok": false]
            // Listening is a long job of its own and runs in a child of its own (`FilerOCRClient.speech`); the answer is words, no body.
            if frame.header["op"] as? String == "speech" {
                guard FilerOCRFrames.write(FilerSpeech.perform(header: frame.header), to: output) else { return }
                continue
            }
            // Frames and pages are made from a path in the header, not from a body. Everything a decoder can crash on stays in this process.
            if let op = frame.header["op"] as? String, op == "frames" || op == "pages" {
                var replyBody = Data()
                autoreleasepool {
                    guard let shots = FilerRender.perform(op: op, header: frame.header, vision: vision) else { return }
                    reply = ["ok": true, "shots": shots.map { ["label": $0.label, "text": $0.text, "size": $0.jpeg.count] as [String: Any] }]
                    for shot in shots { replyBody.append(shot.jpeg) }
                }
                guard FilerOCRFrames.write(reply, body: replyBody, to: output) else { return }
                continue
            }
            autoreleasepool {
                guard let source = CGImageSourceCreateWithData(frame.body as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return }
                switch frame.header["op"] as? String {
                case "text": reply = ["ok": true, "text": vision.recognizeText(in: image)]
                case "lines": reply = ["ok": true, "text": vision.recognizeLines(in: image).joined(separator: "\n")]
                case "classify": reply = ["ok": true, "labels": vision.classify(image, limit: frame.header["limit"] as? Int ?? 5)]
                default: break
                }
            }
            guard FilerOCRFrames.write(reply, to: output) else { return }
        }
    }

    /// The child's whole life: read stdin, answer on stdout, exit when stdin closes. Called from main.swift before anything else starts.
    static func runAndExit() -> Never {
        run(input: FileHandle.standardInput, output: FileHandle.standardOutput, vision: LuskoVisionOCR())
        exit(0)
    }
}

// MARK: the app's side

/// A `LuskoVisionPerforming` that does its work in the child, starting it on first use and stopping it after `idleSeconds` without work.
/// If the child cannot be started it does the work in this process instead, so reading never depends on it; if the child dies mid-request
/// the answer for that picture is empty (no text), the child is dropped, and the next request starts a fresh one.
final class FilerOCRClient: LuskoVisionPerforming, FilerRendering, FilerTranscribing, @unchecked Sendable {
    struct Channel {
        var input: FileHandle      // the child's stdin
        var output: FileHandle     // the child's stdout
        var terminate: () -> Void
        var processID: Int32
    }

    private let launch: () -> Channel?
    private let fallback: LuskoVisionPerforming
    private let idleSeconds: TimeInterval
    private let callTimeout: TimeInterval
    private let callLock = NSLock()        // one request at a time
    private let stateLock = NSLock()
    private var channel: Channel?
    private var lastUse = Date.distantPast
    private var callSerial = 0         // identifies the request the watchdog is watching
    private var watched = 0            // the serial of the request in flight, 0 when none
    private let timers = DispatchQueue(label: "cloud.noet.lusko.filer.ocr.timers", qos: .utility)

    /// Child processes started so far, and requests answered by one (for tests and the proof kit).
    private(set) var launches = 0
    private(set) var answered = 0
    private(set) var ranInProcess = 0
    var currentProcessID: Int32? { stateLock.lock(); defer { stateLock.unlock() }; return channel?.processID }

    init(launch: @escaping () -> Channel?, fallback: LuskoVisionPerforming = LuskoVisionOCR(), idleSeconds: TimeInterval = 10, callTimeout: TimeInterval = 25) {
        self.launch = launch
        self.fallback = fallback
        self.idleSeconds = idleSeconds
        self.callTimeout = callTimeout
    }

    func recognizeText(in image: CGImage) -> String {
        guard let reply = ask(["op": "text"], body: { Self.png(image) }) else { return ranLocally { fallback.recognizeText(in: image) } ?? "" }
        return reply["text"] as? String ?? ""
    }

    /// The lines in a picture file's bytes, read in the child only: nil when no child can be started, so this process never loads Vision for it.
    /// Empty when there is no text, or the child failed on this picture.
    func readLines(of picture: Data) -> [String]? {
        guard let reply = ask(["op": "lines"], body: { picture }) else { return nil }
        return (reply["text"] as? String ?? "").split(separator: "\n").map(String.init)
    }

    func classify(_ image: CGImage, limit: Int) -> [String] {
        guard let reply = ask(["op": "classify", "limit": limit], body: { Self.png(image) }) else { return ranLocally { fallback.classify(image, limit: limit) } ?? [] }
        return reply["labels"] as? [String] ?? []
    }

    // MARK: frames and pages (deep read)

    func frames(path: String, count: Int, side: Int, quality: Double, timeout: TimeInterval) -> [FilerShot] {
        render(op: "frames", ["path": path, "count": count, "side": side, "quality": quality, "timeout": timeout], timeout: timeout) {
            FilerRender.frames(path: path, count: count, side: side, quality: quality, timeout: timeout, vision: self.fallback)
        }
    }

    func sceneFrames(path: String, count: Int, probes: Int, side: Int, quality: Double, timeout: TimeInterval) -> [FilerShot] {
        render(op: "frames", ["path": path, "count": count, "side": side, "quality": quality, "timeout": timeout, "scenes": true, "probes": probes], timeout: timeout) {
            FilerRender.sceneFrames(path: path, count: count, probes: probes, side: side, quality: quality, timeout: timeout, vision: self.fallback)
        }
    }

    /// Listening happens in the child, so an audio decoder or the speech engine that crashes or stalls takes the child down and not Lusko. A child that dies
    /// or hangs past the timeout yields a plain "could not be read" and is replaced. Use `FilerOCRClient.speech`, so a long recording does not hold up pictures.
    func transcribe(path: String, language: String, maxSeconds: Double, timeout: TimeInterval) -> FilerSpeechOutcome {
        let header: [String: Any] = ["op": "speech", "path": path, "language": language, "maxSeconds": maxSeconds, "timeout": timeout]
        callLock.lock()
        guard let channel = ensureChannel() else {
            callLock.unlock()
            return ranLocally { FilerSpeech.transcribe(path: path, language: language, maxSeconds: maxSeconds, timeout: timeout) } ?? .silent
        }
        defer { callLock.unlock() }
        let id = armWatchdog(after: timeout + 10)
        let sent = FilerOCRFrames.write(header, to: channel.input)
        let frame = sent ? FilerOCRFrames.read(from: channel.output) : nil
        disarmWatchdog(id)
        guard let frame, frame.header["ok"] as? Bool == true else {
            drop(channel)
            return .unavailable(LuskoToolWords.text("Reading the speech stopped before it finished, so only the pictures and properties are used."))
        }
        stateLock.lock(); answered += 1; lastUse = Date(); stateLock.unlock()
        scheduleIdleStop()
        return FilerSpeech.outcome(from: frame.header)
    }

    func pages(path: String, pages: [Int], side: Int, quality: Double, timeout: TimeInterval) -> [FilerShot] {
        render(op: "pages", ["path": path, "pages": pages, "side": side, "quality": quality, "timeout": timeout], timeout: timeout) {
            FilerRender.pages(path: path, pages: pages, side: side, quality: quality, timeout: timeout, vision: self.fallback)
        }
    }

    /// Asks the child. With no child to ask, the work is done in this process. A child that dies or hangs yields no shots and is replaced.
    private func render(op: String, _ parameters: [String: Any], timeout: TimeInterval, inProcess: () -> [FilerShot]) -> [FilerShot] {
        var header = parameters
        header["op"] = op
        callLock.lock()
        guard let channel = ensureChannel() else { callLock.unlock(); return ranLocally(inProcess) ?? [] }
        defer { callLock.unlock() }
        let id = armWatchdog(after: timeout + 5)
        let sent = FilerOCRFrames.write(header, to: channel.input)
        let frame = sent ? FilerOCRFrames.read(from: channel.output) : nil
        disarmWatchdog(id)
        guard let frame, frame.header["ok"] as? Bool == true, let list = frame.header["shots"] as? [[String: Any]] else {
            drop(channel)
            return []
        }
        stateLock.lock(); answered += 1; lastUse = Date(); stateLock.unlock()
        scheduleIdleStop()
        var shots: [FilerShot] = []
        var offset = 0
        for item in list {
            let size = item["size"] as? Int ?? 0
            guard size >= 0, offset + size <= frame.body.count else { break }
            shots.append(FilerShot(jpeg: frame.body.subdata(in: offset..<(offset + size)), label: item["label"] as? String ?? "", text: item["text"] as? String ?? ""))
            offset += size
        }
        return shots
    }

    /// Stops the child now (a test, or the app quitting).
    func stop() {
        stateLock.lock(); let old = channel; channel = nil; stateLock.unlock()
        old?.terminate()
    }

    // MARK: private

    /// nil when there is no child to ask AND it could not be started (the caller then works in this process); an empty dictionary when a
    /// child was asked and failed.
    private func ask(_ header: [String: Any], body: () -> Data?) -> [String: Any]? {
        callLock.lock(); defer { callLock.unlock() }
        guard let channel = ensureChannel() else { return nil }
        guard let png = body() else { return [:] }
        let id = armWatchdog()
        let sent = FilerOCRFrames.write(header, body: png, to: channel.input)
        let frame = sent ? FilerOCRFrames.read(from: channel.output) : nil
        disarmWatchdog(id)
        guard let frame, frame.header["ok"] as? Bool == true else {
            drop(channel)          // it died, hung past the watchdog, or could not read the picture: the next request starts a fresh child
            return [:]
        }
        stateLock.lock(); answered += 1; lastUse = Date(); stateLock.unlock()
        scheduleIdleStop()
        return frame.header
    }

    private func ranLocally<T>(_ work: () -> T) -> T? {
        stateLock.lock(); ranInProcess += 1; stateLock.unlock()
        return work()
    }

    private func ensureChannel() -> Channel? {
        stateLock.lock(); defer { stateLock.unlock() }
        if let channel { return channel }
        guard let made = launch() else { return nil }
        channel = made
        launches += 1
        return made
    }

    private func drop(_ dead: Channel) {
        stateLock.lock()
        if channel?.processID == dead.processID { channel = nil }
        stateLock.unlock()
        dead.terminate()
    }

    private func armWatchdog(after seconds: TimeInterval? = nil) -> Int {
        stateLock.lock(); callSerial += 1; let id = callSerial; watched = id; stateLock.unlock()
        timers.asyncAfter(deadline: .now() + (seconds ?? callTimeout)) { [weak self] in
            guard let self else { return }
            self.stateLock.lock(); let stuck = self.watched == id ? self.channel : nil; self.stateLock.unlock()
            stuck?.terminate()    // closes the child's end: the blocked read returns and the call fails
        }
        return id
    }

    private func disarmWatchdog(_ id: Int) {
        stateLock.lock(); if watched == id { watched = 0 }; stateLock.unlock()
    }

    private func scheduleIdleStop() {
        timers.asyncAfter(deadline: .now() + idleSeconds) { [weak self] in
            guard let self else { return }
            self.stateLock.lock()
            let idle = self.watched == 0 && Date().timeIntervalSince(self.lastUse) >= self.idleSeconds
            let old = idle ? self.channel : nil
            if idle { self.channel = nil }
            self.stateLock.unlock()
            old?.terminate()
        }
    }

    private static func png(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    // MARK: launching the app itself as the child

    /// The real child: this executable with the helper flag, only when running as an app bundle (a test binary has none and works in process).
    static func appChannel() -> Channel? {
        guard let executable = Bundle.main.executableURL, Bundle.main.bundlePath.hasSuffix(".app") else { return nil }
        return childChannel(executable: executable)
    }

    static func childChannel(executable: URL) -> Channel? {
        let process = Process()
        process.executableURL = executable
        process.arguments = [FilerOCRHelper.flag]
        let toChild = Pipe(), fromChild = Pipe()
        process.standardInput = toChild
        process.standardOutput = fromChild
        process.standardError = FileHandle.nullDevice
        // A write to a child that has died must fail with an error, not kill Lusko with SIGPIPE.
        _ = fcntl(toChild.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        do { try process.run() } catch { return nil }
        return Channel(input: toChild.fileHandleForWriting, output: fromChild.fileHandleForReading,
                       terminate: {
                           try? toChild.fileHandleForWriting.close()
                           if process.isRunning { process.terminate() }
                       }, processID: process.processIdentifier)
    }

    /// The one the app's readers share. A test may swap it for a client that starts its own child.
    nonisolated(unsafe) static var shared = FilerOCRClient(launch: FilerOCRClient.appChannel)
    /// The one for listening, with a child of its own: a recording can take many minutes and must not make pictures wait.
    nonisolated(unsafe) static var speech = FilerOCRClient(launch: FilerOCRClient.appChannel)
}
