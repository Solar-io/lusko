// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E. Frames for *Fix my color* (docs/lusko/WPE-CAMERA-MIC.md §4.5 step 2).
//
// APP-ONLY. A one-shot `AVCaptureSession` on the matched camera at 640×480
// BGRA, alive only while Fix my color runs. macOS lets it run alongside a call
// app that holds the camera. It is the tuner's `LuskoColorProbe`:
//
//   measure() = wait 500 ms (the camera settles after a write) → discard 10
//               frames → average 5 → (face mode) Vision's largest face →
//               `LuskoColorCastEstimator.measure`
//
// The first measure also waits 1.0 s for auto-exposure to converge. Frames are
// copied out of the pixel buffer on the capture queue and averaged there; the
// tuner blocks on a semaphore on its own background queue, never on main.
// No frame leaves the process. Two thumbnails (before / after) are kept as
// CGImages for the page and dropped with the grabber.

import AVFoundation
import CoreImage
import Foundation
import Vision

final class LuskoCameraFrameGrabber: NSObject, LuskoColorProbe, AVCaptureVideoDataOutputSampleBufferDelegate {
    static let settleAfterWrite: TimeInterval = 0.5
    static let aeConvergence: TimeInterval = 1.0
    static let discardFrames = 10
    static let averageFrames = 5
    static let frameTimeout: TimeInterval = 5

    enum GrabError: Error, CustomStringConvertible {
        case noDevice, cannotOpen(String), noFrames, nothingMeasurable
        var description: String {
            switch self {
            case .noDevice: return "the camera is not available to AVFoundation"
            case let .cannotOpen(detail): return "could not open the camera (\(detail))"
            case .noFrames: return "no frames arrived"
            case .nothingMeasurable: return "nothing in the picture could be measured"
            }
        }
    }

    let mode: LuskoColorCastMode
    let skinHueTarget: Double
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "cloud.noet.lusko.cameraMic.frames", qos: .userInitiated)
    private let lock = NSLock()
    // Guarded by `lock`:
    private var wanted = 0
    private var skip = 0
    private var collected: [LuskoFrame] = []
    private var done: DispatchSemaphore?
    private var firstMeasure = true

    /// The last averaged frame, for the before/after thumbnails.
    private(set) var lastFrame: LuskoFrame?
    /// True when the last face-mode measurement found no face.
    private(set) var lastFellBack = false

    init(device: AVCaptureDevice, mode: LuskoColorCastMode, skinHueTarget: Double) throws {
        self.mode = mode
        self.skinHueTarget = skinHueTarget
        super.init()
        session.beginConfiguration()
        if session.canSetSessionPreset(.vga640x480) { session.sessionPreset = .vga640x480 }
        do {
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else { throw GrabError.cannotOpen("input refused") }
            session.addInput(input)
        } catch let error as GrabError {
            throw error
        } catch {
            throw GrabError.cannotOpen(error.localizedDescription)
        }
        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { throw GrabError.cannotOpen("output refused") }
        session.addOutput(output)
        session.commitConfiguration()
    }

    /// The AVCaptureDevice for a UVC camera identity: `modelID` carries the
    /// USB ids; with two identical cameras the `uniqueID`'s locationID breaks
    /// the tie.
    static func device(for identity: LuskoCameraIdentity) -> AVCaptureDevice? {
        let candidates = LuskoCMIOStreamWatcher.captureDevices().filter {
            guard let ids = LuskoCameraIdentity.usbIDs(fromModelID: $0.modelID) else { return false }
            return ids.vendor == identity.vendorID && ids.product == identity.productID
        }
        if candidates.count > 1, let location = identity.locationID,
           let exact = candidates.first(where: { LuskoCameraIdentity.locationID(fromUniqueID: $0.uniqueID) == location }) {
            return exact
        }
        return candidates.first
    }

    func start() { session.startRunning() }
    func stop() { session.stopRunning() }

    // MARK: LuskoColorProbe

    func measure() throws -> LuskoColorCast {
        let wait = firstMeasure ? Self.aeConvergence : Self.settleAfterWrite
        firstMeasure = false
        Thread.sleep(forTimeInterval: wait)
        let semaphore = DispatchSemaphore(value: 0)
        lock.withLock {
            collected = []
            skip = Self.discardFrames
            wanted = Self.averageFrames
            done = semaphore
        }
        guard semaphore.wait(timeout: .now() + Self.frameTimeout) == .success else {
            lock.withLock { done = nil; wanted = 0 }
            throw GrabError.noFrames
        }
        let frames = lock.withLock { collected }
        guard let frame = Self.average(frames) else { throw GrabError.noFrames }
        lastFrame = frame
        let face = mode == .face ? Self.largestFace(in: frame) : nil
        guard let cast = LuskoColorCastEstimator.measure(frame, mode: mode, face: face,
                                                         skinHueTarget: skinHueTarget) else {
            throw GrabError.nothingMeasurable
        }
        lastFellBack = cast.fellBack
        return cast
    }

    // MARK: Capture

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let take: Bool = lock.withLock {
            guard wanted > 0 else { return false }
            if skip > 0 { skip -= 1; return false }
            return true
        }
        guard take, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              let frame = Self.copy(buffer) else { return }
        lock.withLock {
            guard wanted > 0 else { return }
            collected.append(frame)
            wanted -= 1
            if wanted == 0 { done?.signal(); done = nil }
        }
    }

    private static func copy(_ buffer: CVPixelBuffer) -> LuskoFrame? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        let bytes = Array(UnsafeRawBufferPointer(start: base, count: stride * height))
        return LuskoFrame(width: width, height: height, bytesPerRow: stride, pixels: bytes)
    }

    static func average(_ frames: [LuskoFrame]) -> LuskoFrame? {
        guard let first = frames.first else { return nil }
        let same = frames.filter { $0.width == first.width && $0.height == first.height && $0.bytesPerRow == first.bytesPerRow }
        var sums = [UInt32](repeating: 0, count: first.pixels.count)
        for frame in same { for i in 0..<min(sums.count, frame.pixels.count) { sums[i] += UInt32(frame.pixels[i]) } }
        let n = UInt32(same.count)
        return LuskoFrame(width: first.width, height: first.height, bytesPerRow: first.bytesPerRow,
                          pixels: sums.map { UInt8(($0 + n / 2) / n) })
    }

    // MARK: Vision

    static func cgImage(_ frame: LuskoFrame) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(frame.pixels) as CFData) else { return nil }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        return CGImage(width: frame.width, height: frame.height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: frame.bytesPerRow, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: false,
                       intent: .defaultIntent)
    }

    /// The largest face, in top-left-origin normalised coordinates.
    static func largestFace(in frame: LuskoFrame) -> LuskoNormalizedRect? {
        guard let image = cgImage(frame) else { return nil }
        let request = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        guard let face = (request.results ?? []).max(by: {
            $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height
        }) else { return nil }
        let box = face.boundingBox
        return LuskoNormalizedRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
    }
}
