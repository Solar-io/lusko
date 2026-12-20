// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F. ONE SCStream lifecycle per float (docs/lusko/WPF-FLOAT.md §4.2).
// APP-ONLY. Mirrors RecorderCaptureEngine's lifecycle, minus the recorder's
// writer: frames go to a callback and nowhere else. No frame is ever written
// to disk.

import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit

/// One delivered frame. The pixel buffer is kept alive by whoever displays it:
/// ScreenCaptureKit recycles buffers once they are released.
struct LuskoFloatFrame: @unchecked Sendable {
    let pixelBuffer: CVPixelBuffer
    let protectedContent: Bool
}

@available(macOS 14, *)
final class LuskoFloatStream: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    /// Called on the main queue.
    var onFrame: ((LuskoFloatFrame) -> Void)?
    /// Called on the main queue when the stream ended on its own (not via `stop`).
    var onEnded: ((Error?) -> Void)?

    private let queue = DispatchQueue(label: "cloud.noet.lusko.float.stream", qos: .userInteractive)
    private let lock = NSLock()
    private var stream: SCStream?
    private var accepting = false

    var isRunning: Bool { lock.withLock { stream != nil } }

    func start(window: SCWindow, width: Int, height: Int, rate: LuskoFloatRate) async throws {
        await stop()
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let configuration = LuskoFloatCapture.configuration(width: width, height: height, rate: rate)
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        lock.withLock {
            self.stream = stream
            accepting = true
        }
        do {
            try await stream.startCapture()
        } catch {
            lock.withLock {
                if self.stream === stream { self.stream = nil }
                accepting = false
            }
            throw error
        }
    }

    /// Output size or rate changed (a resize, or the user picked another rate).
    func update(width: Int, height: Int, rate: LuskoFloatRate) async {
        guard let stream = lock.withLock({ self.stream }) else { return }
        let configuration = LuskoFloatCapture.configuration(width: width, height: height, rate: rate)
        try? await stream.updateConfiguration(configuration)
    }

    func stop() async {
        let stream = lock.withLock { () -> SCStream? in
            accepting = false
            let current = self.stream
            self.stream = nil
            return current
        }
        if let stream { try? await stream.stopCapture() }
        // A callback may already have passed its check; draining the serial
        // queue makes it deliver (and be ignored) before we return.
        queue.sync {}
    }

    // MARK: SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
                of type: SCStreamOutputType) {
        guard type == .screen, lock.withLock({ accepting && self.stream === stream }),
              CMSampleBufferIsValid(sampleBuffer),
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              Self.carriesPixels(sampleBuffer) else { return }
        let frame = LuskoFloatFrame(pixelBuffer: pixelBuffer,
                                    protectedContent: Self.isProtected(sampleBuffer))
        DispatchQueue.main.async { [weak self] in self?.onFrame?(frame) }
    }

    /// Only `complete` and `started` frames carry a new picture; `idle` and
    /// `blank` frames must not repaint.
    private static func carriesPixels(_ sampleBuffer: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(
            sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
            let raw = attachments.first?[.status] as? Int,
            let status = SCFrameStatus(rawValue: raw) else { return false }
        return status == .complete || status == .started
    }

    /// DRM detection (§4.9). The design names
    /// `kCMSampleAttachmentKey_ProtectedContent`; that symbol is NOT in the
    /// macOS SDK headers (checked against MacOSX26.sdk, see the WP-F report),
    /// so this scans the sample's attachment dictionaries for any boolean-true
    /// value whose key mentions "ProtectedContent". Read by NAME from public
    /// attachment dictionaries, never through a private symbol. UNVERIFIED
    /// against real DRM playback (spike S2 needs a Screen Recording grant and a
    /// subscription); until it is, a miss degrades to the honest failure of a
    /// black picture, never a false `.protected` on ordinary content.
    static func isProtected(_ sampleBuffer: CMSampleBuffer) -> Bool {
        if let arrays = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
            as? [[CFString: Any]] {
            for dictionary in arrays where dictionaryFlagsProtected(dictionary) { return true }
        }
        if let buffer = CMCopyDictionaryOfAttachments(allocator: kCFAllocatorDefault, target: sampleBuffer,
                                                      attachmentMode: kCMAttachmentMode_ShouldPropagate)
            as? [CFString: Any], dictionaryFlagsProtected(buffer) {
            return true
        }
        return false
    }

    private static func dictionaryFlagsProtected(_ dictionary: [CFString: Any]) -> Bool {
        for (key, value) in dictionary where (key as String).localizedCaseInsensitiveContains("ProtectedContent") {
            if let flag = value as? Bool, flag { return true }
            if let number = value as? NSNumber, number.boolValue { return true }
        }
        return false
    }

    // MARK: SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        let wasOurs = lock.withLock { () -> Bool in
            guard self.stream === stream, accepting else { return false }
            self.stream = nil
            accepting = false
            return true
        }
        guard wasOurs else { return }
        DispatchQueue.main.async { [weak self] in self?.onEnded?(error) }
    }
}
