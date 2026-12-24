// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import AVFoundation
import Foundation

/// What a save writes and what a quit does to one still running, with real clips and exports.
enum RecorderSaveTests {
    private typealias Fixtures = RecorderVideoEditTests

    static func run(_ suite: TestSuite) {
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            do {
                try await mutedExports(suite)
                try await quitDuringSave(suite)
                try await stalledSave(suite)
            } catch {
                suite.expect(false, "save fixtures failed: \(error)")
            }
            done.signal()
        }
        suite.expect(done.wait(timeout: .now() + 300) == .success, "save tests finish within their deadline")
    }

    /// A reader that stops answering fails the save instead of spinning for ever,
    /// and the recording and the file already at the destination both stay.
    private static func stalledSave(_ suite: TestSuite) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("stall-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let clip = try await Fixtures.makeMovie(.init(name: "clip.mp4", fileType: .mp4, width: 320, height: 240,
                                                      fps: 30, frames: 30, audio: true), in: folder)
        let take = try Fixtures.importedTake(of: clip, in: folder)
        let document = RecorderEditDocument()
        let output = folder.appendingPathComponent("stalled.mp4")
        let earlier = Data("earlier save".utf8)
        try earlier.write(to: output)

        for cancels in [false, true] {
            let exporter = RecorderExporter()
            exporter.stallLimit = cancels ? 60 : 3
            let held = DispatchSemaphore(value: 0)
            let entered = DispatchSemaphore(value: 0)
            exporter.beforeVideoSample = {
                entered.signal()
                held.wait()
                held.signal()
            }
            if cancels {
                DispatchQueue.global().async {
                    _ = entered.wait(timeout: .now() + 20)
                    exporter.cancel()
                }
            }
            let started = Date()
            let failure = await exporter.export(take: take, document: document, output: .video,
                                                to: output) { _ in }
            suite.expect(failure == (cancels ? .cancelled : .stalled),
                         "a stuck reader ends the save as \(cancels ? "cancelled" : "stalled"): \(String(describing: failure))")
            suite.expect(Date().timeIntervalSince(started) < 30, "a stuck save ends without waiting for its reader")
            suite.expect((try? Data(contentsOf: output)) == earlier, "a stuck save leaves the destination alone")
            suite.expect(RecorderSavesInProgress.shared.isEmpty, "a stuck save no longer holds up a quit")
            // The read comes back late: the abandoned reader and writer are cancelled then.
            held.signal()
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
        suite.expect(FileManager.default.fileExists(atPath: take.masterURL(named: document.masterFile).path),
                     "a stuck save keeps the recording")
        let after = await Fixtures.export(take, document, to: output)
        suite.expect(after == nil, "the recording saves normally after a stall")
    }

    private static func mutedExports(_ suite: TestSuite) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("save-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let clip = try await Fixtures.makeMovie(.init(name: "clip.mp4", fileType: .mp4, width: 320, height: 240,
                                                      fps: 30, frames: 30, audio: true), in: folder)

        func audioTracks(_ name: String, _ change: (inout RecorderEditDocument) -> Void) async throws -> Int {
            var document = RecorderEditDocument()
            change(&document)
            let output = folder.appendingPathComponent(name)
            let failure = await Fixtures.export(try Fixtures.importedTake(of: clip, in: folder), document, to: output)
            suite.expect(failure == nil, "\(name) exports")
            return try await Fixtures.probe(output).audioTracks
        }

        let heard = try await audioTracks("heard.mp4") { _ in }
        suite.expect(heard == 1, "a clip left alone keeps its sound")
        // The file has one source; the switch for the one it lacks is still on.
        let muted = try await audioTracks("muted.mp4") { $0.keepsSystemAudio = false }
        suite.expect(muted == 0, "a muted clip is written without an audio track, got \(muted)")
        let zero = try await audioTracks("zero.mp4") { $0.systemAudioGain = 0 }
        suite.expect(zero == 0, "a clip turned down to nothing has no audio track either, got \(zero)")
    }

    private static func quitDuringSave(_ suite: TestSuite) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("quit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let clip = try await Fixtures.makeMovie(.init(name: "long.mp4", fileType: .mp4, width: 640, height: 480,
                                                      fps: 30, frames: 300, audio: true), in: folder)
        let take = try Fixtures.importedTake(of: clip, in: folder)
        let output = folder.appendingPathComponent("saved.mp4")
        try Data("the earlier file".utf8).write(to: output)
        let saves = RecorderSavesInProgress.shared
        var asked = 0
        func quit(keepSaving: Bool) -> Bool {
            saves.shouldCancelQuit { asked += 1; return keepSaving }
        }
        func partials() throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix(".") }
        }

        suite.expect(!quit(keepSaving: true) && asked == 0, "with nothing saving, a quit is not questioned")
        let saving = Task { await Fixtures.export(take, RecorderEditDocument(), to: output) }
        for _ in 0..<10_000 where saves.isEmpty { try await Task.sleep(nanoseconds: 1_000_000) }
        suite.expect(quit(keepSaving: true) && asked == 1, "a quit during a save asks, and can be called off")
        suite.expect(!quit(keepSaving: false) && asked == 2, "or goes ahead")
        saves.abandonAll()
        suite.expect(try partials().isEmpty, "quitting removes the half-written file at once")
        let result = await saving.value
        suite.expect(result == .cancelled, "and stops the save")
        suite.expect(try Data(contentsOf: output) == Data("the earlier file".utf8),
                     "what was at the destination is left as it was")
        suite.expect(saves.isEmpty, "a finished save is no longer counted")
    }
}
