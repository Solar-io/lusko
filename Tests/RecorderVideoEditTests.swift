// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AVFoundation
import AudioToolbox
import CoreGraphics
import CryptoKit
import Foundation
import ImageIO

/// The video tools on a file opened from outside the recorder: turn, flip,
/// crop, cut, join, sound and GIF. Every input is a clip written here, so each
/// expected duration, size, orientation and audio track is a hard-coded value.
/// Orientation is read back from the pixels: the picture is split into four
/// quarters, top-left red and the rest blue, so a turn or flip shows where the
/// red went.
enum RecorderVideoEditTests {
    static func run(_ suite: TestSuite) {
        orientationMath(suite)
        savedProjectsStillOpen(suite)
        documentSteps(suite)
        cropPositionMath(suite)
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            do {
                try await exports(suite)
                try await cropPositions(suite)
            } catch {
                suite.expect(false, "video edit fixtures failed: \(error)")
            }
            done.signal()
        }
        suite.expect(done.wait(timeout: .now() + 900) == .success,
                     "video edit tests finish within their deadline")
    }

    private enum FixtureFailure: Error { case writeFailed, readFailed, timedOut }

    // MARK: - Pure geometry

    private static func orientationMath(_ suite: TestSuite) {
        var turned = RecorderOrientation.identity
        for _ in 0..<4 { turned = turned.applying(.turnClockwise) }
        suite.expect(turned == .identity, "four clockwise turns return the picture to where it was")
        var threeTurns = RecorderOrientation.identity
        for _ in 0..<3 { threeTurns = threeTurns.applying(.turnClockwise) }
        let counterclockwise = RecorderOrientation.identity.applying(.turnCounterclockwise)
        suite.expect(counterclockwise == threeTurns,
                     "a counterclockwise turn is the same picture as three clockwise turns")
        suite.expect(counterclockwise.map(CGPoint(x: 0, y: 1)) == CGPoint(x: 0, y: 0),
                     "a counterclockwise turn moves the top-left corner to the bottom-left")
        let flipThenTurn = RecorderOrientation.identity.applying(.flipHorizontal).applying(.turnClockwise)
        let turnThenFlip = RecorderOrientation.identity.applying(.turnClockwise).applying(.flipHorizontal)
        suite.expect(flipThenTurn != turnThenFlip,
                     "a flip and a turn do not commute, so the order the person made them is kept")
        suite.expect(turnThenFlip.quarterTurns == 1 && turnThenFlip.flipsHorizontally
                     && !turnThenFlip.flipsVertically,
                     "turn then flip decodes to one turn and one flip")

        let clockwise = RecorderOrientation.identity.applying(.turnClockwise)
        let topLeftQuarter = CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5)
        suite.expect(clockwise.map(rect: topLeftQuarter)
                     == CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5),
                     "a clockwise turn moves the top-left quarter of a blur to the top-right")
        let input = CGSize(width: 320, height: 240)
        suite.expect(clockwise.outputSize(for: input) == CGSize(width: 240, height: 320),
                     "a clockwise turn swaps the picture's width and height")
        let corner = CGPoint(x: 0, y: 240).applying(clockwise.transform(forInputSize: input))
        suite.expectClose(Double(corner.x), 240, "the top-left pixel of a turned picture lands at the right edge", tol: 0)
        suite.expectClose(Double(corner.y), 320, "the top-left pixel of a turned picture lands at the top", tol: 0)
        let flipped = RecorderOrientation.identity.applying(.flipHorizontal)
            .transform(forInputSize: input)
        let origin = CGPoint.zero.applying(flipped)
        suite.expectClose(Double(origin.x), 320, "a horizontal flip sends the left edge to the right", tol: 0)
    }

    /// A document saved before these fields existed must still open exactly as
    /// it did, and a join name that points outside the take must be dropped.
    private static func savedProjectsStillOpen(_ suite: TestSuite) {
        let saved = Data(#"{"trimStart":0.5,"trimEnd":2,"quality":"high","keepsSystemAudio":false}"#.utf8)
        let document = RecorderEditDocument.decoded(saved)
        suite.expect(document.trimStart == 0.5 && document.trimEnd == 2 && !document.keepsSystemAudio,
                     "a saved edit keeps the values it had")
        suite.expect(document.orientation.isIdentity && document.masterFile == nil,
                     "a saved edit opens with no turn, flip or joined master")
        suite.expect(document.isEdited(duration: 10),
                     "a saved edit with its sound removed still counts as edited")
        var hostile = RecorderEditDocument()
        hostile.masterFile = "../secret.mov"
        suite.expect(hostile.sanitized(duration: 10).masterFile == nil,
                     "a master name that leaves the take is dropped")
        suite.expect(RecorderEditDocument.isJoinedMasterName("joined-1a2b3c4d.mov"),
                     "a joined master name written by the editor is accepted")
    }

    /// The document changes behind the editor's undo: a turn turns the blur
    /// areas with the picture, and a join keeps an end that was "to the end".
    private static func documentSteps(_ suite: TestSuite) {
        var blurred = RecorderEditDocument()
        blurred.blurs = [RecorderBlurRegion(start: 0, end: 1,
                                            rect: CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5))]
        let turned = blurred.applyingOrientationStep(.turnClockwise)
        suite.expect(turned.orientation.quarterTurns == 1, "a turn step turns the picture")
        suite.expect(turned.blurs.first.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
                     == CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5),
                     "a blur area turns with the picture, so it still covers the same part")
        suite.expect(turned.applyingOrientationStep(.flipHorizontal).orientation.flipsHorizontally,
                     "a flip step adds a flip to the picture")

        var toEnd = RecorderEditDocument()
        let joinedToEnd = toEnd.joined(toMaster: "joined-aaaaaaaa.mov", previousDuration: 1.0)
        suite.expect(joinedToEnd.masterFile == "joined-aaaaaaaa.mov" && joinedToEnd.trimEnd == 0,
                     "joining keeps an end that was to the end")
        toEnd.trimEnd = 1.0
        suite.expect(toEnd.joined(toMaster: "joined-aaaaaaaa.mov", previousDuration: 1.0).trimEnd == 0,
                     "an end at the old duration counts as the end")
        toEnd.trimEnd = 0.6
        suite.expectClose(toEnd.joined(toMaster: "joined-aaaaaaaa.mov", previousDuration: 1.0).trimEnd,
                          0.6, "an end set earlier survives a join", tol: 0)
    }

    // MARK: - Crop position

    /// The part a crop keeps is set by its focus: the card hangs out of the
    /// canvas and the focus says how much lies to the left and above.
    private static func cropPositionMath(_ suite: TestSuite) {
        let wideCanvas = CGSize(width: 182, height: 324)
        let picture = CGSize(width: 576, height: 324)
        let centred = RecorderSupport.cardRect(canvas: wideCanvas, source: picture, padding: 0,
                                               fillsCanvas: true)
        suite.expect(centred.origin == CGPoint(x: -197, y: 0),
                     "a crop with no focus keeps the middle, as before")
        let leftmost = RecorderSupport.cardRect(canvas: wideCanvas, source: picture, padding: 0,
                                                fillsCanvas: true, focus: CGPoint(x: 0, y: 0.5))
        suite.expect(leftmost.origin.x == 0, "focus 0 keeps the left edge")
        let rightmost = RecorderSupport.cardRect(canvas: wideCanvas, source: picture, padding: 0,
                                                 fillsCanvas: true, focus: CGPoint(x: 1, y: 0.5))
        suite.expect(rightmost.origin.x == -394, "focus 1 keeps the right edge")
        let framed = RecorderSupport.cardRect(canvas: wideCanvas, source: picture, padding: 0,
                                              fillsCanvas: false, focus: CGPoint(x: 0, y: 0))
        suite.expect(framed.origin.x == 0 && framed.size.width == 182,
                     "a framed picture ignores the focus")

        let tallCanvas = CGSize(width: 324, height: 182)
        let turned = CGSize(width: 324, height: 576)
        let top = RecorderSupport.cardRect(canvas: tallCanvas, source: turned, padding: 0,
                                           fillsCanvas: true, focus: CGPoint(x: 0.5, y: 0))
        suite.expect(top.origin.y == -394, "focus 0 from the top keeps the top edge")
        let bottom = RecorderSupport.cardRect(canvas: tallCanvas, source: turned, padding: 0,
                                              fillsCanvas: true, focus: CGPoint(x: 0.5, y: 1))
        suite.expect(bottom.origin.y == 0, "focus 1 from the top keeps the bottom edge")

        // A drag of the whole canvas width moves the focus across the full range,
        // and anything further stops at the edge.
        let canvas = wideCanvas
        let card = CGSize(width: 576, height: 324)
        let leftward = RecorderSupport.cropFocus(after: CGSize(width: -98.5, height: 0),
                                                 from: CGPoint(x: 0.5, y: 0.5),
                                                 displayed: canvas, canvas: canvas, card: card)
        suite.expectClose(Double(leftward.x), 0.75, "dragging left shows more of the right side", tol: 1e-9)
        let beyond = RecorderSupport.cropFocus(after: CGSize(width: 5000, height: 0),
                                               from: CGPoint(x: 0.5, y: 0.5),
                                               displayed: canvas, canvas: canvas, card: card)
        suite.expect(beyond.x == 0, "a drag past the left edge stops at the edge")
        let down = RecorderSupport.cropFocus(after: CGSize(width: 0, height: 98.5),
                                             from: CGPoint(x: 0.5, y: 0.5),
                                             displayed: tallCanvas, canvas: tallCanvas,
                                             card: CGSize(width: 324, height: 576))
        suite.expectClose(Double(down.y), 0.25, "dragging down shows more of the top", tol: 1e-9)
        suite.expect(RecorderSupport.clampedFocus(2) == 1 && RecorderSupport.clampedFocus(.nan) == 0.5,
                     "a focus outside the picture is brought back to its edge, and a missing one is the middle")

        var decoded: RecorderEditDocument?
        decoded = try? JSONDecoder().decode(RecorderEditDocument.self, from: Data("{}".utf8))
        suite.expect(decoded?.cropFocusX == 0.5 && decoded?.cropFocusY == 0.5,
                     "a saved edit without a crop position opens centred")
        var moved = RecorderEditDocument()
        moved.cropFocusX = 0.2
        let roundTrip = moved.encoded().flatMap { try? JSONDecoder().decode(RecorderEditDocument.self, from: $0) }
        suite.expect(roundTrip?.cropFocusX == 0.2, "a crop position is saved with the edit")
    }

    /// A clip of three colour bands is cropped to a different part, and the
    /// export keeps exactly that part. Sizes are the ones the crop rules give
    /// for a 576 by 324 picture; colours are read at the centre and at the sides.
    private static func cropPositions(_ suite: TestSuite) async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("video-crop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        // Thirds are 192 columns wide. A 9:16 crop keeps 182 of the 576 columns.
        let bands = try await makeMovie(Spec(name: "bands.mov", fileType: .mov,
                                             width: 576, height: 324, fps: 30, frames: 30,
                                             audio: false, pattern: .verticalThirds), in: folder)
        let hashBefore = try sha256(bands)
        let take = try importedTake(of: bands, in: folder)

        /// Exports the document as an MP4 and reads its colour at each sample.
        func checkMP4(_ label: String, _ document: RecorderEditDocument, size: CGSize,
                      at seconds: Double = 0.5, samples: [(x: Double, y: Double, colour: String)]) async throws {
            let out = folder.appendingPathComponent("\(UUID().uuidString).mp4")
            suite.expect(await export(take, document, to: out) == nil, "\(label) exports")
            let probed = try await probe(out)
            suite.expect(probed.size == size, "\(label) is \(Int(size.width))x\(Int(size.height))")
            let image = try await frame(out, at: seconds)
            for sample in samples {
                let read = rgb(image, x: sample.x, y: sample.y).map { "\($0.red),\($0.green),\($0.blue)" } ?? "none"
                suite.expect(color(image, x: sample.x, y: sample.y) == sample.colour,
                             "\(label): the picture at (\(sample.x), \(sample.y)) is \(sample.colour) (read \(read))")
            }
        }

        func wide(_ focusX: Double, _ focusY: Double = 0.5) -> RecorderEditDocument {
            var document = RecorderEditDocument()
            document.aspect = RecorderSupport.Aspect.vertical.rawValue
            document.cropFocusX = focusX
            document.cropFocusY = focusY
            return document
        }
        let vertical = CGSize(width: 182, height: 324)

        // 9:16 from the left, the middle and the right.
        try await checkMP4("left crop", wide(0), size: vertical, samples: [
            (0.5, 0.5, "red"), (0.95, 0.5, "red"),
        ])
        try await checkMP4("centred crop", wide(0.5), size: vertical, samples: [
            (0.02, 0.5, "green"), (0.5, 0.5, "green"), (0.98, 0.5, "green"),
        ])
        try await checkMP4("right crop", wide(1), size: vertical, samples: [
            (0.02, 0.5, "blue"), (0.5, 0.5, "blue"),
        ])

        // 4:5 is offered for imports: 258 by 324 keeps the same rows.
        var fourFive = RecorderEditDocument()
        fourFive.aspect = RecorderSupport.Aspect.fourFive.rawValue
        fourFive.cropFocusX = 0
        try await checkMP4("4:5 left", fourFive, size: CGSize(width: 258, height: 324), samples: [
            (0.5, 0.5, "red"),
        ])
        fourFive.cropFocusX = 0.5
        try await checkMP4("4:5 centred", fourFive, size: CGSize(width: 258, height: 324), samples: [
            (0.5, 0.5, "green"),
        ])
        fourFive.cropFocusX = 1
        try await checkMP4("4:5 right", fourFive, size: CGSize(width: 258, height: 324), samples: [
            (0.5, 0.5, "blue"),
        ])

        // A turn first: the left band ends at the top. A wide crop of the turned
        // 324 by 576 picture keeps 182 of its rows, so focus Y picks the band.
        var turnedTop = wide(0.5, 0)
        turnedTop.orientation = RecorderOrientation.identity.applying(.turnClockwise)
        turnedTop.aspect = RecorderSupport.Aspect.wide.rawValue
        try await checkMP4("turned, top crop", turnedTop, size: CGSize(width: 324, height: 182), samples: [
            (0.5, 0.5, "red"),
        ])
        turnedTop.cropFocusY = 0.5
        try await checkMP4("turned, centred crop", turnedTop, size: CGSize(width: 324, height: 182), samples: [
            (0.5, 0.5, "green"),
        ])
        turnedTop.cropFocusY = 1
        try await checkMP4("turned, bottom crop", turnedTop, size: CGSize(width: 324, height: 182), samples: [
            (0.5, 0.5, "blue"),
        ])

        // A flip changes which band the left edge shows.
        var flipped = wide(0)
        flipped.orientation = RecorderOrientation.identity.applying(.flipHorizontal)
        try await checkMP4("flipped, left crop", flipped, size: vertical, samples: [
            (0.5, 0.5, "blue"),
        ])

        // A blur across the red and green edges. It is part of the picture, so
        // it moves with the crop: visible from the left and centre, not the right.
        var blurred = wide(0)
        blurred.blurs = [RecorderBlurRegion(start: 0, end: 1,
                                            rect: CGRect(x: 0.25, y: 0, width: 0.5, height: 1),
                                            strength: 5)]
        try await checkMP4("blur, left crop", blurred, size: vertical, samples: [
            (0.5, 0.5, "red"), (0.95, 0.5, "mixed"),
        ])
        blurred.cropFocusX = 0.5
        try await checkMP4("blur, centred crop", blurred, size: vertical, samples: [
            (0.5, 0.5, "mixed"),
        ])
        blurred.cropFocusX = 1
        try await checkMP4("blur, right crop", blurred, size: vertical, samples: [
            (0.5, 0.5, "blue"),
        ])

        // A join, then the crop: the joined master keeps its first clip's frame.
        let wideClip = try await makeMovie(Spec(name: "crop-wide.mov", fileType: .mov,
                                                width: 576, height: 320, fps: 60, frames: 30,
                                                audio: false), in: folder)
        let joinedName = "joined-crop.mov"
        let joinedURL = take.folder.appendingPathComponent(joinedName)
        suite.expect(await RecorderClipJoin.join(bands, wideClip, to: joinedURL) == nil,
                     "a band clip and a wide clip join for cropping")
        var joined = wide(0)
        joined.masterFile = joinedName
        try await checkMP4("joined, left crop", joined, size: vertical, samples: [
            (0.5, 0.5, "red"),
        ])
        joined.cropFocusX = 1
        try await checkMP4("joined, right crop", joined, size: vertical, samples: [
            (0.5, 0.5, "blue"),
        ])

        // GIF matches the MP4: the same part, first frame.
        var gif = wide(1)
        gif.gifSize = RecorderSupport.GIFSize.medium.rawValue
        let gifOut = folder.appendingPathComponent("crop.gif")
        suite.expect(await RecorderExporter().export(take: take, document: gif, output: .gif,
                                                     to: gifOut, progress: { _ in }) == nil,
                     "a right crop exports as a GIF")
        if let source = CGImageSourceCreateWithURL(gifOut as CFURL, nil),
           let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            suite.expect(image.width == 182 && image.height == 324, "the GIF is 182x324")
            suite.expect(color(image, x: 0.5, y: 0.5) == "blue", "the GIF keeps the right band")
        } else {
            suite.expect(false, "the GIF can be read back")
        }

        suite.expect(try sha256(bands) == hashBefore, "the cropped source is unchanged")
    }

    // MARK: - Exports and joins

    private static func exports(_ suite: TestSuite) async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("video-edit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        // A landscape clip in both containers, a phone clip with a rotation flag,
        // a wide clip at a different size and frame rate, and a clip without sound.
        let landscapeMP4 = try await makeMovie(Spec(name: "landscape.mp4", fileType: .mp4,
                                                    width: 320, height: 240, fps: 30, frames: 30, audio: true), in: folder)
        let landscapeMOV = try await makeMovie(Spec(name: "landscape.mov", fileType: .mov,
                                                    width: 320, height: 240, fps: 30, frames: 30, audio: true), in: folder)
        let phone = try await makeMovie(Spec(name: "phone.mov", fileType: .mov,
                                             width: 640, height: 360, fps: 30, frames: 30, audio: true,
                                             phoneRotation: true), in: folder)
        let wide = try await makeMovie(Spec(name: "wide.mov", fileType: .mov,
                                            width: 576, height: 320, fps: 60, frames: 30, audio: false), in: folder)
        let silent = try await makeMovie(Spec(name: "silent.mp4", fileType: .mp4,
                                              width: 320, height: 240, fps: 24, frames: 24, audio: false), in: folder)
        let long = try await makeMovie(Spec(name: "long.mp4", fileType: .mp4,
                                            width: 320, height: 240, fps: 30, frames: 60, audio: true), in: folder)
        let sources = [landscapeMP4, landscapeMOV, phone, wide, silent, long]
        let hashesBefore = try sources.map(sha256)

        for container in [landscapeMP4, landscapeMOV] {
            let label = container.pathExtension
            let take = try importedTake(of: container, in: folder)

            var plain = RecorderEditDocument()
            plain.backdrop = ""
            let plainOut = folder.appendingPathComponent("plain-\(label).mp4")
            let plainFailure = await export(take, plain, to: plainOut)
            suite.expect(plainFailure == nil, "an untouched \(label) exports")
            let plainProbe = try await probe(plainOut)
            suite.expectClose(plainProbe.duration, 1.0, "\(label) keeps its one-second length", tol: 0.1)
            suite.expect(plainProbe.size == CGSize(width: 320, height: 240),
                         "\(label) keeps its 320x240 frame")
            suite.expect(plainProbe.audioTracks == 1, "\(label) keeps its sound track")

            var trimmed = RecorderEditDocument()
            trimmed.trimStart = 0.2
            trimmed.trimEnd = 0.8
            trimmed.cuts = [RecorderTimeline.Cut(start: 0.3, end: 0.4)]
            let cutOut = folder.appendingPathComponent("cut-\(label).mp4")
            suite.expect(await export(take, trimmed, to: cutOut) == nil, "a trimmed and cut \(label) exports")
            suite.expectClose(try await probe(cutOut).duration, 0.5,
                              "trimming 0.2 to 0.8 and cutting 0.3 to 0.4 leaves 0.5 seconds", tol: 0.08)

            var turned = RecorderEditDocument()
            turned.orientation = RecorderOrientation.identity.applying(.turnClockwise)
            let turnedOut = folder.appendingPathComponent("turn-\(label).mp4")
            suite.expect(await export(take, turned, to: turnedOut) == nil, "a turned \(label) exports")
            let turnedProbe = try await probe(turnedOut)
            suite.expect(turnedProbe.size == CGSize(width: 240, height: 320),
                         "a clockwise turn of \(label) gives 240x320")
            let turnedFrame = try await frame(turnedOut, at: 0.4)
            suite.expect(color(turnedFrame, x: 0.75, y: 0.25) == "red",
                         "after a clockwise turn the red quarter is at the top-right (\(label))")
            suite.expect(color(turnedFrame, x: 0.25, y: 0.25) == "blue",
                         "after a clockwise turn the top-left is blue (\(label))")

            var flipped = RecorderEditDocument()
            flipped.orientation = RecorderOrientation.identity.applying(.flipHorizontal)
            let flippedOut = folder.appendingPathComponent("flip-\(label).mp4")
            suite.expect(await export(take, flipped, to: flippedOut) == nil, "a flipped \(label) exports")
            let flippedFrame = try await frame(flippedOut, at: 0.4)
            suite.expect(color(flippedFrame, x: 0.75, y: 0.25) == "red",
                         "a horizontal flip puts the red quarter on the right (\(label))")

            var verticalFlip = RecorderEditDocument()
            verticalFlip.orientation = RecorderOrientation.identity.applying(.flipVertical)
            let verticalOut = folder.appendingPathComponent("vflip-\(label).mp4")
            suite.expect(await export(take, verticalFlip, to: verticalOut) == nil, "a vertically flipped \(label) exports")
            suite.expect(color(try await frame(verticalOut, at: 0.4), x: 0.25, y: 0.75) == "red",
                         "a vertical flip puts the red quarter at the bottom-left (\(label))")

            var square = RecorderEditDocument()
            square.aspect = RecorderSupport.Aspect.square.rawValue
            let squareOut = folder.appendingPathComponent("square-\(label).mp4")
            suite.expect(await export(take, square, to: squareOut) == nil, "a square crop of \(label) exports")
            suite.expect(try await probe(squareOut).size == CGSize(width: 240, height: 240),
                         "a 1:1 crop of a 320x240 \(label) gives 240x240")

            var silentDocument = RecorderEditDocument()
            silentDocument.keepsSystemAudio = false
            silentDocument.keepsMicrophone = false
            let mutedOut = folder.appendingPathComponent("muted-\(label).mp4")
            suite.expect(await export(take, silentDocument, to: mutedOut) == nil, "a muted \(label) exports")
            let mutedProbe = try await probe(mutedOut)
            suite.expect(mutedProbe.audioTracks == 0, "removing the sound leaves no sound track (\(label))")
            suite.expectClose(mutedProbe.duration, 1.0, "removing the sound keeps the length (\(label))", tol: 0.1)

            var gif = RecorderEditDocument()
            gif.gifFrameRate = 12
            let gifOut = folder.appendingPathComponent("clip-\(label).gif")
            let gifFailure = await RecorderExporter().export(take: take, document: gif, output: .gif,
                                                             to: gifOut, progress: { _ in })
            suite.expect(gifFailure == nil, "a \(label) exports as a GIF")
            suite.expect(gifFrameCount(gifOut) == 12, "a one-second GIF at 12 frames a second has 12 frames (\(label))")

            var blurred = RecorderEditDocument()
            blurred.blurs = [RecorderBlurRegion(start: 0, end: 2,
                                                rect: CGRect(x: 0.3, y: 0, width: 0.4, height: 1),
                                                strength: 5)]
            let blurredOut = folder.appendingPathComponent("blur-\(label).mp4")
            suite.expect(await export(take, blurred, to: blurredOut) == nil, "a blurred \(label) exports")
            suite.expect(color(try await frame(blurredOut, at: 0.4), x: 0.45, y: 0.25) == "mixed",
                         "an area blurred across the red and blue boundary is mixed (\(label))")
        }

        // Cropping a wide clip to vertical, after turning it.
        let wideTake = try importedTake(of: wide, in: folder)
        var vertical = RecorderEditDocument()
        vertical.aspect = RecorderSupport.Aspect.vertical.rawValue
        let verticalOut = folder.appendingPathComponent("wide-vertical.mp4")
        suite.expect(await export(wideTake, vertical, to: verticalOut) == nil, "a wide clip cropped to vertical exports")
        let verticalProbe = try await probe(verticalOut)
        suite.expect(verticalProbe.size == CGSize(width: 180, height: 320),
                     "a 576x320 clip cropped to 9:16 is 180x320")
        suite.expectClose(verticalProbe.frameRate, 60, "a 60 fps clip keeps its frame rate", tol: 1)

        // Phone clip: the rotation flag is applied, so the picture is 360x640.
        let phoneTake = try importedTake(of: phone, in: folder)
        var phoneDocument = RecorderEditDocument()
        phoneDocument.backdrop = ""
        let phoneOut = folder.appendingPathComponent("phone-plain.mp4")
        suite.expect(await export(phoneTake, phoneDocument, to: phoneOut) == nil, "a phone clip exports")
        let phoneProbe = try await probe(phoneOut)
        suite.expect(phoneProbe.size == CGSize(width: 360, height: 640),
                     "a phone clip with a rotation flag exports upright at 360x640")
        suite.expect(color(try await frame(phoneOut, at: 0.4), x: 0.75, y: 0.25) == "red",
                     "the phone clip's red quarter is at the top-right, as it was filmed")

        // Crop, turn, trim and join together, on a joined master that lives in
        // the take the editor works from.
        let comboTake = try importedTake(of: landscapeMOV, in: folder)
        let joinedName = "joined-combo.mov"
        let joinedURL = comboTake.folder.appendingPathComponent(joinedName)
        suite.expect(await RecorderClipJoin.join(landscapeMOV, wide, to: joinedURL) == nil,
                     "a landscape mov and a 60 fps wide clip join")
        let joinedProbe = try await probe(joinedURL)
        suite.expectClose(joinedProbe.duration, 1.5, "joined clips run for the sum of their lengths", tol: 0.1)
        suite.expect(joinedProbe.size == CGSize(width: 320, height: 240),
                     "joined clips take the first clip's frame")
        suite.expectClose(joinedProbe.frameRate, 60, "joined clips run at the faster frame rate", tol: 1)
        suite.expect(joinedProbe.audioTracks == 1, "joined clips keep the first clip's sound")
        suite.expectClose(joinedProbe.audioSeconds, 1.0,
                          "a silent second clip leaves silence, so the sound stops after the first clip", tol: 0.1)

        var combo = RecorderEditDocument()
        combo.masterFile = joinedName
        combo.trimStart = 0.5
        combo.orientation = RecorderOrientation.identity.applying(.turnClockwise)
        combo.aspect = RecorderSupport.Aspect.wide.rawValue
        let comboOut = folder.appendingPathComponent("combo.mp4")
        suite.expect(await export(comboTake, combo, to: comboOut) == nil,
                     "crop, turn, trim and join together export")
        let comboProbe = try await probe(comboOut)
        suite.expectClose(comboProbe.duration, 1.0, "trimming 0.5 from a 1.5 second join leaves 1.0 second", tol: 0.1)
        // Turned, the joined clip is 240 wide and 320 high; a 16:9 crop keeps
        // the width, so the height is 240 / (16 / 9) = 135, made even as 134.
        suite.expect(comboProbe.size == CGSize(width: 240, height: 134),
                     "turned 240x320 then cropped to 16:9 is 240x134")
        suite.expect(comboProbe.audioTracks == 1, "the combination keeps its sound")

        // A cancelled export and a cancelled join leave nothing behind.
        let cancelOut = folder.appendingPathComponent("cancelled.mp4")
        let exporter = RecorderExporter()
        let cancelTake = try importedTake(of: long, in: folder)
        let exporting = Task { await exporter.export(take: cancelTake, document: RecorderEditDocument(),
                                                     output: .video, to: cancelOut, progress: { _ in }) }
        try await Task.sleep(nanoseconds: 50_000_000)
        exporter.cancel()
        let cancelFailure = await exporting.value
        suite.expect(cancelFailure == .cancelled, "a cancelled export reports that it was cancelled")
        suite.expect(!FileManager.default.fileExists(atPath: cancelOut.path),
                     "a cancelled export leaves no file behind")

        let cancelledJoinOut = folder.appendingPathComponent("joined-cancelled.mov")
        let joining = Task { await RecorderClipJoin.join(long, landscapeMP4, to: cancelledJoinOut) }
        joining.cancel()
        suite.expect(await joining.value == .cancelled, "a cancelled join reports that it was cancelled")
        suite.expect(!FileManager.default.fileExists(atPath: cancelledJoinOut.path),
                     "a cancelled join leaves no file behind")

        // Frame rate and the empty sound track of a joined clip, and that
        // nothing above wrote into a source file.
        suite.expect(RecorderClipJoin.frameRate(for: [24, 60]) == 60, "joins run at the faster rate")
        suite.expect(RecorderClipJoin.frameRate(for: [0, 0]) == 30, "unknown rates join at 30")
        suite.expect(RecorderClipJoin.frameRate(for: [12]) == 24, "very slow rates join at 24")

        let hashesAfter = try sources.map(sha256)
        suite.expect(hashesBefore == hashesAfter, "no source file changed by any edit, export or join")
    }

    // MARK: - Fixtures

    private struct Spec {
        var name: String
        var fileType: AVFileType
        var width: Int
        var height: Int
        var fps: Int32
        var frames: Int
        var audio: Bool
        /// A phone-style clip: encoded landscape, shown upright by a rotation
        /// flag. The encoded width is the displayed height.
        var phoneRotation = false
        var pattern: Pattern = .quarter
    }

    private enum Pattern {
        /// Top-left quarter red, the rest blue.
        case quarter
        /// Left third red, middle third green, right third blue.
        case verticalThirds
    }

    /// One pixel of a fixture, as BGRA read back little-endian.
    private static func colour(_ pattern: Pattern, x: Int, y: Int, width: Int, height: Int) -> UInt32 {
        let red: UInt32 = 0xFFFF_0000
        let green: UInt32 = 0xFF00_FF00
        let blue: UInt32 = 0xFF00_00FF
        switch pattern {
        case .quarter:
            return (x < width / 2 && y < height / 2) ? red : blue
        case .verticalThirds:
            if x * 3 < width { return red }
            return x * 3 < width * 2 ? green : blue
        }
    }

    private static func makeMovie(_ spec: Spec, in folder: URL) async throws -> URL {
        let url = folder.appendingPathComponent(spec.name)
        let writer = try AVAssetWriter(outputURL: url, fileType: spec.fileType)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: spec.width,
            AVVideoHeightKey: spec.height,
        ])
        if spec.phoneRotation {
            video.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0,
                                                tx: CGFloat(spec.height), ty: 0)
        }
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: spec.width,
                kCVPixelBufferHeightKey as String: spec.height,
            ])
        writer.add(video)
        let format = spec.audio ? pcmFormat() : nil
        var audio: AVAssetWriterInput?
        if let format {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 96_000,
            ], sourceFormatHint: format)
            writer.add(input)
            audio = input
        }
        guard writer.startWriting() else { throw writer.error ?? FixtureFailure.writeFailed }
        writer.startSession(atSourceTime: .zero)
        let feed = MovieFeed(spec: spec, video: video, adaptor: adaptor, audio: audio, format: format)
        await feed.run()
        guard !feed.failed else { throw FixtureFailure.writeFailed }
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? FixtureFailure.writeFailed }
        return url
    }

    /// Writes both inputs of a movie from one serial queue. The writer
    /// interleaves the two, so the inputs must be driven together: appending
    /// one after the other stalls the writer.
    private final class MovieFeed: @unchecked Sendable {
        let spec: Spec
        let video: AVAssetWriterInput
        let adaptor: AVAssetWriterInputPixelBufferAdaptor
        let audio: AVAssetWriterInput?
        let format: CMAudioFormatDescription?
        let queue = DispatchQueue(label: "video-edit.feed")
        var nextFrame = 0
        var audioWritten = 0
        var failed = false

        init(spec: Spec, video: AVAssetWriterInput, adaptor: AVAssetWriterInputPixelBufferAdaptor,
             audio: AVAssetWriterInput?, format: CMAudioFormatDescription?) {
            self.spec = spec
            self.video = video
            self.adaptor = adaptor
            self.audio = audio
            self.format = format
        }

        func run() async {
            let totalAudio = Int((Double(spec.frames) / Double(spec.fps) * 48_000).rounded())
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let done = DispatchGroup()
                done.enter()
                video.requestMediaDataWhenReady(on: queue) { [self] in
                    while video.isReadyForMoreMediaData {
                        guard nextFrame < spec.frames else {
                            video.markAsFinished()
                            done.leave()
                            return
                        }
                        guard let buffer = RecorderVideoEditTests.pixelBuffer(adaptor, spec: spec),
                              adaptor.append(buffer, withPresentationTime:
                                CMTime(value: Int64(nextFrame), timescale: spec.fps))
                        else {
                            failed = true
                            video.markAsFinished()
                            done.leave()
                            return
                        }
                        nextFrame += 1
                    }
                }
                if audio != nil, format != nil {
                    done.enter()
                    audio?.requestMediaDataWhenReady(on: queue) { [self] in
                        while let input = self.audio, input.isReadyForMoreMediaData {
                            guard let format = self.format else { return }
                            guard audioWritten < totalAudio else {
                                input.markAsFinished()
                                done.leave()
                                return
                            }
                            let count = min(1024, totalAudio - audioWritten)
                            guard let sample = RecorderVideoEditTests.audioSample(
                                frames: count, start: audioWritten, format: format)
                            else {
                                failed = true
                                input.markAsFinished()
                                done.leave()
                                return
                            }
                            input.append(sample)
                            audioWritten += count
                        }
                    }
                }
                done.notify(queue: queue) { continuation.resume() }
            }
        }
    }

    /// Top-left quarter red, the rest blue, in BGRA rows from the top.
    private static func pixelBuffer(_ adaptor: AVAssetWriterInputPixelBufferAdaptor, spec: Spec) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        if let pool = adaptor.pixelBufferPool {
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        } else {
            CVPixelBufferCreate(nil, spec.width, spec.height, kCVPixelFormatType_32BGRA, nil, &buffer)
        }
        guard let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self)
        else { return nil }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        // Whole pixels at a time: BGRA red is 0xFFFF0000 and blue 0xFF0000FF
        // in little-endian memory.
        for y in 0..<spec.height {
            let row = UnsafeMutableRawPointer(base + y * stride)
                .bindMemory(to: UInt32.self, capacity: spec.width)
            for x in 0..<spec.width {
                row[x] = colour(spec.pattern, x: x, y: y, width: spec.width, height: spec.height)
            }
        }
        return buffer
    }

    private static func pcmFormat() -> CMAudioFormatDescription? {
        var description = AudioStreamBasicDescription(
            mSampleRate: 48_000,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 8,
            mFramesPerPacket: 1,
            mBytesPerFrame: 8,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 32,
            mReserved: 0)
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &description, layoutSize: 0,
                                       layout: nil, magicCookieSize: 0, magicCookie: nil,
                                       extensions: nil, formatDescriptionOut: &format)
        return format
    }

    private static func audioSample(frames: Int, start: Int,
                                    format: CMAudioFormatDescription) -> CMSampleBuffer? {
        var samples = [Float](repeating: 0, count: frames * 2)
        for index in 0..<frames {
            let value = Float(0.25 * sin(Double(start + index) * 2 * .pi * 440 / 48_000))
            samples[index * 2] = value
            samples[index * 2 + 1] = value
        }
        let byteCount = samples.count * MemoryLayout<Float>.size
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil,
                                                 blockLength: byteCount, blockAllocator: nil,
                                                 customBlockSource: nil, offsetToData: 0,
                                                 dataLength: byteCount, flags: 0,
                                                 blockBufferOut: &block) == kCMBlockBufferNoErr,
              let block,
              samples.withUnsafeBytes({ bytes in
                  CMBlockBufferReplaceDataBytes(with: bytes.baseAddress!, blockBuffer: block,
                                                offsetIntoDestination: 0, dataLength: byteCount)
              }) == kCMBlockBufferNoErr
        else { return nil }
        var sample: CMSampleBuffer?
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: frames,
            presentationTimeStamp: CMTime(value: CMTimeValue(start), timescale: 48_000),
            packetDescriptions: nil, sampleBufferOut: &sample) == noErr
        else { return nil }
        return sample
    }

    /// Takes a copy of a clip the way the recorder does for a file opened from
    /// outside, so the editor sees an imported take.
    private static func importedTake(of source: URL, in folder: URL) throws -> RecorderTakeStore.Take {
        let takeFolder = folder.appendingPathComponent("take-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: takeFolder, withIntermediateDirectories: true)
        let take = RecorderTakeStore.Take(id: UUID(), folder: takeFolder)
        guard RecorderTakeStore.shared.importVideo(at: source, into: take) else {
            throw FixtureFailure.readFailed
        }
        return take
    }

    private static func export(_ take: RecorderTakeStore.Take, _ document: RecorderEditDocument,
                               to destination: URL) async -> RecorderExporter.Failure? {
        await RecorderExporter().export(take: take, document: document, output: .video,
                                        to: destination, progress: { _ in })
    }

    private struct Probe {
        let duration: Double
        let size: CGSize
        let frameRate: Double
        let audioTracks: Int
        let audioSeconds: Double
    }

    private static func probe(_ url: URL) async throws -> Probe {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        guard let video = try await asset.loadTracks(withMediaType: .video).first else {
            throw FixtureFailure.readFailed
        }
        let natural = try await video.load(.naturalSize)
        let transform = try await video.load(.preferredTransform)
        let size = RecorderSupport.videoGeometry(naturalSize: natural, preferredTransform: transform).size
        let rate = Double(try await video.load(.nominalFrameRate))
        let audio = try await asset.loadTracks(withMediaType: .audio)
        var audioSeconds = 0.0
        if let track = audio.first {
            audioSeconds = try await track.load(.timeRange).duration.seconds
        }
        return Probe(duration: duration, size: size, frameRate: rate,
                     audioTracks: audio.count, audioSeconds: audioSeconds)
    }

    private static func frame(_ url: URL, at seconds: Double) async throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
    }

    /// The red, green and blue at a point given from the top-left. Read back
    /// from a drawn copy, so it does not depend on the codec.
    private static func rgb(_ image: CGImage, x: Double, y: Double) -> (red: Int, green: Int, blue: Int)? {
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        return pixels.withUnsafeMutableBytes { buffer -> (red: Int, green: Int, blue: Int)? in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return nil }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            let column = min(width - 1, Int(x * Double(width)))
            let row = min(height - 1, Int(y * Double(height)))
            let offset = (row * width + column) * 4
            return (Int(buffer[offset]), Int(buffer[offset + 1]), Int(buffer[offset + 2]))
        }
    }

    /// The colour at a point, as "red", "green", "blue" or "mixed".
    private static func color(_ image: CGImage, x: Double, y: Double) -> String {
        guard let value = rgb(image, x: x, y: y) else { return "none" }
        // Codec colour is not exact: pure green reads as about (114, 251, 0).
        // Anything that is neither a clear band colour nor close to one is a blend.
        if value.red > 150, value.green < 100, value.blue < 100 { return "red" }
        if value.green > 200, value.red < 160, value.blue < 100 { return "green" }
        if value.blue > 150, value.red < 100, value.green < 100 { return "blue" }
        return "mixed"
    }

    private static func gifFrameCount(_ url: URL) -> Int {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return -1 }
        return CGImageSourceGetCount(source)
    }

    private static func sha256(_ url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
