// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G7. Auto-scrolling capture, the half that touches the machine
// (docs/lusko/WPG-SHOTTR.md section 4.7 and section 24). APP-ONLY.
//
// It runs INSTEAD of upstream's manual scrolling capture when Capture+ is installed,
// Lusko is allowed to scroll for the person (Settings, or the script said so) and
// Accessibility is granted. Otherwise upstream's engine runs untouched, with a line
// on the controls saying why.
//
// Every decision is in the pure files (`LuskoScrollMatcher`, `LuskoScrollStitcher`,
// `LuskoAutoScrollPolicy`, tested). This file takes a picture, posts the wheel
// events, waits for the page to settle, hands both pictures to the matcher and acts
// on the answer. Public API only: ScreenCaptureKit for the pictures, `CGEvent` scroll
// wheel events for the scrolling (they need the Accessibility grant), no network.
//
// THE POINTER. A scroll wheel event goes to the window under the pointer, so the
// pointer is parked on the middle of the region for the run and put back afterwards.
// If it is moved away, the run stops and keeps what it has: the person has taken
// over.
//
// THE UPSTREAM SEAM. `ScreenshotService.captureScrolling(_:)` calls `begin` for the
// words on the controls and `capture` in place of `ScreenshotScrollingCapture.capture`,
// handing the upstream engine over as `manual`. The controls, Done, Cancel, Esc, the
// repeated shortcut and the routing of the finished picture are all upstream's.

import AppKit
import ApplicationServices
import CoreGraphics

enum LuskoAutoScroller {
    typealias Manual = (RecorderSupport.Region, Bool, Bool, Set<CGWindowID>,
                        ScreenshotScrollingCapture.FinishSignal,
                        @escaping @MainActor (Int) -> Void) async -> ScreenshotScrollingCapture.Result

    /// What `begin` decided for the capture about to start; `capture` consumes it.
    nonisolated(unsafe) private static var pending: LuskoScrollSettings?

    // MARK: Decide

    /// Called when the region is picked, before the controls show. Returns the line
    /// for the controls and remembers whether Lusko will scroll.
    static func begin(_ region: RecorderSupport.Region, fallback message: String) -> String {
        pending = nil
        LuskoScrollHook.notice = nil
        return MainActor.assumeIsolated {
            let service = LuskoCapturePlusService.shared
            guard service.isInstalled else { return message }
            let request = LuskoScrollHook.takeRequest() ?? LuskoScrollRequest()
            let settings = request.resolved(over: service.config.scrolling)
            guard settings.automatic else { return message }
            guard AXIsProcessTrusted() else {
                // The prompt appears once per reset; the capture carries on by hand.
                Permissions.shared.requestAccessibility()
                return LuskoScrollStrings.hudNeedsAccessibility
            }
            pending = settings
            return settings.reverse ? LuskoScrollStrings.hudAutomaticReverse : LuskoScrollStrings.hudAutomatic
        }
    }

    // MARK: Run

    /// Upstream's `ScreenshotScrollingCapture.capture` call, with the choice made.
    static func capture(manual: Manual,
                        region: RecorderSupport.Region,
                        includePointer: Bool,
                        hideVorssaintWindows: Bool,
                        protectedWindowIDs: Set<CGWindowID>,
                        finishSignal: ScreenshotScrollingCapture.FinishSignal,
                        onProgress: @escaping @MainActor (Int) -> Void) async -> ScreenshotScrollingCapture.Result {
        guard let settings = pending else {
            return await manual(region, includePointer, hideVorssaintWindows, protectedWindowIDs, finishSignal, onProgress)
        }
        pending = nil
        return await run(settings: settings, region: region, hideVorssaintWindows: hideVorssaintWindows,
                         protectedWindowIDs: protectedWindowIDs, finishSignal: finishSignal, onProgress: onProgress)
    }

    private static let settleStep: UInt64 = 100_000_000       // 0.1 s between settle pictures
    private static let firstLook: UInt64 = 180_000_000        // let the app start moving
    private static let settleTimeout: TimeInterval = 2.5

    @MainActor
    private static func run(settings: LuskoScrollSettings, region: RecorderSupport.Region,
                            hideVorssaintWindows: Bool, protectedWindowIDs: Set<CGWindowID>,
                            finishSignal: ScreenshotScrollingCapture.FinishSignal,
                            onProgress: @escaping @MainActor (Int) -> Void) async -> ScreenshotScrollingCapture.Result {
        let direction = settings.direction
        guard let source = await ScreenshotCaptureEngine.prepareDisplayRegion(
                displayID: region.displayID, pixelRect: region.pixelRect, includePointer: false,
                hideVorssaintWindows: hideVorssaintWindows, protectedWindowIDs: protectedWindowIDs),
              let firstImage = await source.image(),
              let first = await Task.detached(priority: .userInitiated, operation: { LuskoFrameConvert.frame(firstImage) }).value,
              var stitcher = LuskoScrollStitcher(first: first.rgba, direction: direction, heightCap: settings.heightCap),
              let primaryHeight = NSScreen.screens.first?.frame.height,
              let parked = LuskoScrollGeometry.eventPoint(anchor: region.anchorRect, primaryScreenHeight: primaryHeight)
        else { return Task.isCancelled ? .cancelled : .failed }

        let originalPointer = Self.pointerQuartz(primaryHeight: primaryHeight)
        CGWarpMouseCursorPosition(parked)
        defer { CGWarpMouseCursorPosition(originalPointer) }
        // The pointer takes a moment to land; reading it at once would see the old spot.
        try? await Task.sleep(nanoseconds: 120_000_000)

        var machine = LuskoAutoScrollMachine()
        var reference = first
        var frames = 1
        var backtrack = 0
        let startedAt = ProcessInfo.processInfo.systemUptime
        let scale = Double(region.scale)
        onProgress(stitcher.height)

        var end: LuskoScrollEnd = .cancelled
        while true {
            if let reason = LuskoAutoScrollMachine.precheck(
                cancelled: Task.isCancelled,
                accessibilityGranted: AXIsProcessTrusted(),
                pointerMoved: LuskoScrollGeometry.pointerMoved(
                    parked: parked, now: Self.pointerQuartz(primaryHeight: primaryHeight)),
                doneRequested: finishSignal.isRequested,
                elapsed: ProcessInfo.processInfo.systemUptime - startedAt,
                frames: frames) {
                end = reason
                break
            }

            if backtrack > 0 {
                // Lost the page: go back toward the last good picture and try a shorter step.
                await Self.post(points: backtrack, direction: direction.reversed, at: parked)
                _ = await Self.settle(source: source)
                backtrack = 0
            }
            let band = reference.luma.height - (stitcher.bands?.header ?? 0) - (stitcher.bands?.footer ?? 0)
            let points = machine.nextPoints(bandHeightPixels: band, scale: scale)
            await Self.post(points: points, direction: direction, at: parked)
            guard let shot = await Self.settle(source: source) else {
                end = Task.isCancelled ? .cancelled : .lostTrack
                break
            }
            frames += 1

            var decision: LuskoScrollDecision
            if !shot.settled {
                decision = machine.consume(.unsettled)
            } else {
                let before = reference, bands = stitcher.bands, hint = machine.expectedShift
                let analysis = await Task.detached(priority: .userInitiated) {
                    LuskoFrameConvert.analyze(reference: before, image: shot.image, direction: direction,
                                              bands: bands, hint: hint)
                }.value
                switch analysis {
                case .unreadable:
                    decision = machine.consume(.lost)
                case .match(_, .unchanged, _):
                    decision = machine.consume(.unchanged)
                case .match(_, .ambiguous, _), .match(_, .unmatched, _):
                    decision = machine.consume(.lost)
                case .match(let frame, .advanced(let shift, _), let used):
                    switch stitcher.advance(current: frame.rgba, shift: shift, bands: used) {
                    case .failure(.sizeMismatch), .failure(.badShift), .failure(.badBands):
                        decision = machine.consume(.lost)
                    case .failure:
                        end = .lostTrack
                        return Self.result(for: end, stitcher: stitcher, progressed: machine.progressed, region: region)
                    case .success(let stop):
                        reference = frame
                        decision = machine.consume(.moved(shift: shift, points: points))
                        onProgress(stitcher.height)
                        if let stop {
                            end = stop == .heightCap ? .heightCap : .pixelLimit
                            return Self.result(for: end, stitcher: stitcher, progressed: machine.progressed, region: region)
                        }
                    }
                }
            }
            switch decision {
            case .stop(let reason):
                end = reason
                return Self.result(for: end, stitcher: stitcher, progressed: machine.progressed, region: region)
            case .scroll(let back):
                backtrack = back
            }
        }
        return Self.result(for: end, stitcher: stitcher, progressed: machine.progressed, region: region)
    }

    // MARK: Pieces

    private static func pointerQuartz(primaryHeight: CGFloat) -> CGPoint {
        let cocoa = NSEvent.mouseLocation
        return CGPoint(x: cocoa.x, y: primaryHeight - cocoa.y)
    }

    @MainActor
    private static func post(points: Int, direction: LuskoScrollDirection, at point: CGPoint) async {
        for delta in LuskoScrollWheel.chunks(points: points, direction: direction) {
            guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                      wheel1: delta, wheel2: 0, wheel3: 0) else { continue }
            event.location = point
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            event.post(tap: .cghidEventTap)
            try? await Task.sleep(nanoseconds: 8_000_000)
        }
    }

    private struct Settled {
        let image: CGImage
        let settled: Bool
    }

    /// Takes pictures until two in a row are identical (the page has stopped), or the
    /// time runs out (`settled == false`, the picture is the latest).
    @MainActor
    private static func settle(source: ScreenshotCaptureEngine.RegionCapture) async -> Settled? {
        try? await Task.sleep(nanoseconds: firstLook)
        let deadline = ProcessInfo.processInfo.systemUptime + settleTimeout
        guard var latest = await source.image() else { return nil }
        while true {
            if Task.isCancelled { return nil }
            try? await Task.sleep(nanoseconds: settleStep)
            guard let next = await source.image() else { return nil }
            let same = await Task.detached(priority: .userInitiated) { LuskoFrameConvert.identical(latest, next) }.value
            latest = next
            if same { return Settled(image: next, settled: true) }
            if ProcessInfo.processInfo.systemUptime > deadline { return Settled(image: next, settled: false) }
        }
    }

    @MainActor
    private static func result(for end: LuskoScrollEnd, stitcher: LuskoScrollStitcher, progressed: Bool,
                               region: RecorderSupport.Region) -> ScreenshotScrollingCapture.Result {
        let kind = LuskoScrollOutcome.kind(for: end, progressed: progressed)
        LuskoScrollHook.notice = LuskoScrollStrings.message(for: end, progressed: progressed)
        if let line = LuskoScrollStrings.message(for: end, progressed: progressed) {
            // After upstream's own line for this result, so that this one is the one read.
            DispatchQueue.main.async { QuickToolHUD.show(icon: "rectangle.stack", message: line) }
        }
        guard kind != .cancelled else { return .cancelled }
        guard kind != .failed else { return .failed }
        guard let rgba = stitcher.finish(), let image = LuskoFrameConvert.image(rgba) else { return .failed }
        let capture = ScreenshotSelectionController.Capture(image: image, scale: region.scale,
                                                            anchorRect: region.anchorRect)
        switch kind {
        case .success: return .success(capture)
        case .limited: return .limited(capture)
        default: return .partial(capture)
        }
    }
}

/// A picture and its luma, kept together so the luma is computed once.
struct LuskoScrollFrame: @unchecked Sendable {
    let rgba: LuskoRGBAFrame
    let luma: LuskoLumaFrame
}

enum LuskoFrameConvert {
    enum Analysis {
        case unreadable
        case match(LuskoScrollFrame, LuskoScrollMatch, LuskoFixedBands)
    }

    private static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    /// Draws `image` into 8-bit RGBA after checking the size, trims a transparent
    /// edge, and takes the luma.
    static func frame(_ image: CGImage) -> LuskoScrollFrame? {
        guard LuskoRGBAFrame.isValidSize(width: image.width, height: image.height) else { return nil }
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let drawn = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: image.width, height: image.height,
                                          bitsPerComponent: 8, bytesPerRow: image.width * 4, space: colorSpace,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        guard drawn, let raw = LuskoRGBAFrame(width: image.width, height: image.height, bytes: bytes),
              let trimmed = raw.trimmingTransparentEdges(), let luma = trimmed.luma else { return nil }
        return LuskoScrollFrame(rgba: trimmed, luma: luma)
    }

    static func identical(_ a: CGImage, _ b: CGImage) -> Bool {
        guard let fa = frame(a), let fb = frame(b) else { return false }
        return LuskoScrollMatcher.isUnchanged(fa.luma, fb.luma)
    }

    /// Compares the new picture with the reference. Bands are detected on the first
    /// step and kept; a match found with them is preferred, and if they hide the
    /// answer the whole picture is tried.
    static func analyze(reference: LuskoScrollFrame, image: CGImage, direction: LuskoScrollDirection,
                        bands established: LuskoFixedBands?, hint: Int?) -> Analysis {
        guard let current = frame(image), current.luma.width == reference.luma.width,
              current.luma.height == reference.luma.height else { return .unreadable }
        let bands = established ?? LuskoScrollMatcher.detectBands(previous: reference.luma, current: current.luma)
        let band = reference.luma.height - bands.header - bands.footer
        let limit = max(1, band * 88 / 100)
        var match = LuskoScrollMatcher.estimate(previous: reference.luma, current: current.luma,
                                                direction: direction, bands: bands, hint: hint, maxShift: limit)
        var used = bands
        if established == nil, bands != .none {
            switch match {
            case .advanced, .unchanged: break
            default:
                let whole = LuskoScrollMatcher.estimate(previous: reference.luma, current: current.luma,
                                                        direction: direction, bands: .none, hint: hint,
                                                        maxShift: reference.luma.height * 88 / 100)
                if case .advanced = whole {
                    match = whole
                    used = .none
                }
            }
        }
        return .match(current, match, used)
    }

    /// The finished RGBA picture as a CGImage.
    static func image(_ frame: LuskoRGBAFrame) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(frame.bytes) as CFData) else { return nil }
        return CGImage(width: frame.width, height: frame.height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: frame.width * 4, space: colorSpace,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
