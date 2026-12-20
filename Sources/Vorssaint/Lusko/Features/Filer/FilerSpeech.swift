// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Speech to text for deep read (docs/lusko/WPN-FILER-REBUILD.md Slice 5B, decision 25). TEST-LINKED: Foundation, AVFoundation, Speech.
//
// A video or recording is turned into words ON THIS MAC. Nothing here sends anything: the words come back as text, go through the one secrets
// check with every other block, and only then may leave.
//
// Engine, chosen by a spike on 2026-11-01 (the sentence "Clone the repository from GitHub, then add two cups of flour and one egg to the bowl"
// spoken by `say`, read from a bare command-line binary):
//   SpeechAnalyzer + SpeechTranscriber (macOS 26)  read it correctly, on device, with no permission prompt and no Info.plist string
//   SFSpeechRecognizer (older macOS)               needs the Speech Recognition permission, which a helper process cannot ask for
// So the first is the engine. The second runs only when the person has already allowed it; otherwise the reason is plain and the frames,
// properties and text still work.
//
// This runs in the picture helper process (see `FilerOCRHelperLoop`), so a decoder or the speech engine that crashes or stalls takes the child
// down and not Lusko. The audio of a video is exported to a temporary file first (streamed to disk, so a two-hour video does not sit in memory)
// and the file is removed when the read ends.

import AVFoundation
import Foundation
import Speech

/// What listening to a file gave.
enum FilerSpeechOutcome: Equatable, Sendable {
    /// What was said, and the language it was read in.
    case text(String, language: String)
    /// No sound track, or nothing spoken in it.
    case silent
    /// There is sound, but this Mac could not turn it into words (no engine for the language, the engine stopped). The reason is plain.
    case unavailable(String)
    /// The file cannot be played at all: protected or broken. The reason is plain.
    case unreadable(String)
}

protocol FilerTranscribing: Sendable {
    /// `language` is "" for this Mac's own; `maxSeconds` 0 for the whole recording. Blocks the calling thread (run it off the main thread).
    func transcribe(path: String, language: String, maxSeconds: Double, timeout: TimeInterval) -> FilerSpeechOutcome
}

enum FilerSpeech {
    static let protectedNote = "This video is copy-protected, so Filer could not read it."
    static let brokenNote = "This file could not be played on this Mac, so Filer could not read it."

    // MARK: the child's side

    /// The reply the helper sends for a "speech" request, and the other end's reading of it.
    static func perform(header: [String: Any]) -> [String: Any] {
        guard let path = header["path"] as? String else { return ["ok": false] }
        let outcome = transcribe(path: path, language: header["language"] as? String ?? "", maxSeconds: (header["maxSeconds"] as? NSNumber)?.doubleValue ?? 0,
                                 timeout: (header["timeout"] as? NSNumber)?.doubleValue ?? 3_600)
        return reply(outcome)
    }

    static func reply(_ outcome: FilerSpeechOutcome) -> [String: Any] {
        switch outcome {
        case .text(let text, let language): return ["ok": true, "kind": "text", "text": text, "language": language]
        case .silent: return ["ok": true, "kind": "silent"]
        case .unavailable(let note): return ["ok": true, "kind": "unavailable", "note": note]
        case .unreadable(let note): return ["ok": true, "kind": "unreadable", "note": note]
        }
    }

    static func outcome(from header: [String: Any]) -> FilerSpeechOutcome {
        switch header["kind"] as? String {
        case "text": return .text(header["text"] as? String ?? "", language: header["language"] as? String ?? "")
        case "silent": return .silent
        case "unreadable": return .unreadable(header["note"] as? String ?? brokenNote)
        default: return .unavailable(header["note"] as? String ?? "The speech could not be read.")
        }
    }

    // MARK: the work

    /// Listens to one file. Never throws: every failure is an outcome.
    /// `contextualStrings` are words to hint to the engine (Dictation's custom words); Filer passes none.
    static func transcribe(path: String, language: String, maxSeconds: Double, timeout: TimeInterval, contextualStrings: [String] = []) -> FilerSpeechOutcome {
        let box = OutcomeBox()
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            box.set(await listen(path: path, language: language, maxSeconds: maxSeconds, contextualStrings: contextualStrings))
            done.signal()
        }
        if done.wait(timeout: .now() + max(1, timeout)) == .timedOut {
            return .unavailable("Reading the speech took longer than the time allowed, so only the pictures and properties are used.")
        }
        return box.value
    }

    private final class OutcomeBox: @unchecked Sendable {
        private let lock = NSLock()
        private var stored = FilerSpeechOutcome.unavailable("The speech could not be read.")
        func set(_ outcome: FilerSpeechOutcome) { lock.lock(); stored = outcome; lock.unlock() }
        var value: FilerSpeechOutcome { lock.lock(); defer { lock.unlock() }; return stored }
    }

    private static func listen(path: String, language: String, maxSeconds: Double, contextualStrings: [String]) async -> FilerSpeechOutcome {
        let url = URL(fileURLWithPath: path)
        let asset = AVURLAsset(url: url)
        guard let playable = try? await asset.load(.isPlayable, .hasProtectedContent, .duration) else { return .unreadable(brokenNote) }
        if playable.1 { return .unreadable(protectedNote) }
        if !playable.0 { return .unreadable(brokenNote) }
        guard let sound = try? await asset.loadTracks(withMediaType: .audio), !sound.isEmpty else { return .silent }
        let hasPictures = ((try? await asset.loadTracks(withMediaType: .video)) ?? []).isEmpty == false

        // A sound-only file the audio reader opens itself is read where it is. A video, or a cut-short read, goes through an exported copy.
        var source = url
        var temporary: URL?
        defer { if let temporary { try? FileManager.default.removeItem(at: temporary) } }
        if hasPictures || maxSeconds > 0 || (try? AVAudioFile(forReading: url)) == nil {
            guard let exported = await exportSound(of: asset, duration: playable.2, maxSeconds: maxSeconds) else {
                return .unavailable("The sound of this file could not be separated from it, so only the pictures and properties are used.")
            }
            source = exported
            temporary = exported
        }
        if #available(macOS 26.0, *) {
            return await analyze(source, language: language, contextualStrings: contextualStrings)
        }
        return await legacy(source, language: language, contextualStrings: contextualStrings)
    }

    private static func exportSound(of asset: AVURLAsset, duration: CMTime, maxSeconds: Double) async -> URL? {
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else { return nil }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("filer-speech-\(UUID().uuidString).m4a")
        session.outputURL = out
        session.outputFileType = .m4a
        if maxSeconds > 0, duration.isNumeric, CMTimeGetSeconds(duration) > maxSeconds {
            session.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: maxSeconds, preferredTimescale: 600))
        }
        let finished = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            session.exportAsynchronously { continuation.resume(returning: session.status == .completed) }
        }
        guard finished else { try? FileManager.default.removeItem(at: out); return nil }
        return out
    }

    /// The language to read in: the one named, else this Mac's own. nil when there is no engine for it.
    @available(macOS 26.0, *)
    private static func locale(for language: String) async -> (Locale, String)? {
        let wanted = language.isEmpty ? Locale.current : Locale(identifier: language)
        guard let found = await SpeechTranscriber.supportedLocale(equivalentTo: wanted) else { return nil }
        return (found, found.identifier)
    }

    /// macOS 26: the hint words go to the analyzer as its general contextual strings.
    @available(macOS 26.0, *)
    static func analysisContext(contextualStrings: [String]) -> AnalysisContext {
        let context = AnalysisContext()
        context.contextualStrings[.general] = contextualStrings
        return context
    }

    /// Before macOS 26: the request for a file, carrying the hint words.
    static func legacyRequest(url: URL, contextualStrings: [String]) -> SFSpeechURLRecognitionRequest {
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.contextualStrings = contextualStrings
        return request
    }

    @available(macOS 26.0, *)
    private static func analyze(_ url: URL, language: String, contextualStrings: [String]) async -> FilerSpeechOutcome {
        guard let (locale, name) = await locale(for: language) else {
            let wanted = language.isEmpty ? (Locale.current.identifier) : language
            return .unavailable("This Mac has no speech reader for the language \(wanted), so only the pictures and properties are used.")
        }
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [])
        do {
            // The language model is Apple's, on this Mac; it is fetched once if it is not here yet.
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) { try await request.downloadAndInstall() }
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            if !contextualStrings.isEmpty { try await analyzer.setContext(analysisContext(contextualStrings: contextualStrings)) }
            let file = try AVAudioFile(forReading: url)
            let collected = Task { () -> String in
                var words = ""
                for try await result in transcriber.results { words += String(result.text.characters) + " " }
                return words
            }
            if let last = try await analyzer.analyzeSequence(from: file) { try await analyzer.finalizeAndFinish(through: last) } else { await analyzer.cancelAndFinishNow() }
            let text = try await collected.value.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? .silent : .text(text, language: name)
        } catch {
            return .unavailable("The speech reader stopped (\(error.localizedDescription)), so only the pictures and properties are used.")
        }
    }

    /// Before macOS 26: only when the person has already allowed Speech Recognition, because a helper process cannot ask.
    private static func legacy(_ url: URL, language: String, contextualStrings: [String]) async -> FilerSpeechOutcome {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            return .unavailable("Reading speech needs macOS 26, or Speech Recognition allowed for Lusko, so only the pictures and properties are used.")
        }
        let locale = language.isEmpty ? Locale.current : Locale(identifier: language)
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            return .unavailable("This Mac has no on-device speech reader for \(locale.identifier), so only the pictures and properties are used.")
        }
        let request = legacyRequest(url: url, contextualStrings: contextualStrings)
        let gate = NSLock()
        nonisolated(unsafe) var finished = false
        return await withCheckedContinuation { continuation in
            recognizer.recognitionTask(with: request) { result, error in
                gate.lock(); defer { gate.unlock() }
                guard !finished else { return }
                if let result, result.isFinal {
                    finished = true
                    let text = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                    continuation.resume(returning: text.isEmpty ? .silent : .text(text, language: locale.identifier))
                } else if error != nil {
                    finished = true
                    continuation.resume(returning: .unavailable("The speech reader stopped, so only the pictures and properties are used."))
                }
            }
        }
    }
}
