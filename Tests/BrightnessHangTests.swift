// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CoreGraphics
import Foundation
import IOKit
import os

/// Runs the production rebuild and write paths, on real queues, against a
/// monitor that never answers DDC. Every display call is scripted here, so no
/// screen is read or written.
enum BrightnessHangTests {
    /// The displays on the desk and what their I2C channels do.
    final class Desk {
        static var shared = Desk()
        let lock = NSLock()
        var online: [CGDirectDisplayID] = [1]
        /// Calls to these displays block until `release` is signalled, then fail.
        var hung = Set<CGDirectDisplayID>()
        /// Calls to these displays take this long and fail.
        var slow: [CGDirectDisplayID: TimeInterval] = [:]
        /// The next write to this display blocks until `release` is signalled.
        var holdNextWrite: CGDirectDisplayID?
        var holding = false
        let release = DispatchSemaphore(value: 0)
        var systemLevels: [Float] = []
        var writes: [CGDirectDisplayID: [UInt16]] = [:]
        var calls: [CGDirectDisplayID: Int] = [:]
        var dims: [CGDirectDisplayID] = []

        func locked<T>(_ body: () -> T) -> T {
            lock.lock()
            defer { lock.unlock() }
            return body()
        }

        /// False when the call fails.
        func call(_ id: CGDirectDisplayID) -> Bool {
            let (isHung, delay) = locked { () -> (Bool, TimeInterval?) in
                calls[id, default: 0] += 1
                return (hung.contains(id), slow[id])
            }
            if isHung {
                release.wait()
                release.signal()
                return false
            }
            if let delay {
                Thread.sleep(forTimeInterval: delay)
                return false
            }
            return true
        }
    }

    enum BrightnessBridge {
        static let ddcAvailable = true
        static let getBrightness: ((UInt32, UnsafeMutablePointer<Float>) -> Int32)? = { id, level in
            guard id == 1 else { return -1 }
            level.pointee = 0.5
            return 0
        }
        static let setBrightness: ((UInt32, Float) -> Int32)? = { _, value in
            Desk.shared.locked { Desk.shared.systemLevels.append(value) }
            return 0
        }
        static let setBrightnessSmooth: ((UInt32, Float) -> Int32)? = nil
        static let writeI2C: ((CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn)? = {
            service, _, _, bytes, length in
            let id = CGDirectDisplayID((service as! NSNumber).uint32Value)
            let desk = Desk.shared
            guard desk.call(id) else { return KERN_FAILURE }
            // A level is the six byte Set VCP packet.
            guard length == 6 else { return KERN_SUCCESS }
            let packet = bytes.assumingMemoryBound(to: UInt8.self)
            let value = UInt16(packet[3]) << 8 | UInt16(packet[4])
            let hold = desk.locked { () -> Bool in
                desk.writes[id, default: []].append(value)
                guard desk.holdNextWrite == id else { return false }
                desk.holdNextWrite = nil
                desk.holding = true
                return true
            }
            if hold { desk.release.wait() }
            return KERN_SUCCESS
        }
        /// A healthy monitor at 80 of 100.
        static let readI2C: ((CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn)? = {
            service, _, _, bytes, length in
            guard Desk.shared.call(CGDirectDisplayID((service as! NSNumber).uint32Value)) else {
                return KERN_FAILURE
            }
            var reply: [UInt8] = [0x6E, 0x88, 0x02, 0, BrightnessSupport.luminanceCode, 0, 0, 100, 0, 80]
            reply.append(reply.reduce(UInt8(0x50)) { $0 ^ $1 })
            reply.withUnsafeBytes { bytes.copyMemory(from: $0.baseAddress!, byteCount: Int(length)) }
            return KERN_SUCCESS
        }
    }

    enum DisplayConfigurationBridge {
        static let configureEnabled: Int? = nil
    }

    final class NotchService {
        static let shared = NotchService()
        func showBrightness(_ value: Double) -> Bool { false }
    }

    enum BrightnessOSD {
        static func show(displayID: CGDirectDisplayID, brightness: Double) {}
    }

    /// Runs the main queue until the condition holds.
    static func wait(_ timeout: TimeInterval = 2, until condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > end { return false }
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        return true
    }

    static func run(expect: (Bool, String) -> Void) {
        neverAnswering(expect)
        coalescing(expect)
        slowFailures(expect)
    }

    private static func neverAnswering(_ expect: (Bool, String) -> Void) {
        let desk = Desk()
        Desk.shared = desk
        desk.online = [1, 2, 3]
        desk.hung = [2]
        let service = Service()
        service.start()
        func row(_ id: CGDirectDisplayID) -> BrightnessDisplay? { service.displays.first { $0.id == id } }

        expect(wait { row(1)?.method == .system },
               "the built-in slider appears while another monitor's probe hangs")
        service.setBrightness(0.25, for: 1)
        expect(wait { desk.locked { desk.systemLevels == [0.25] } },
               "the built-in slider moves the panel while another monitor's probe hangs")
        expect(wait { row(3)?.method == .ddc && row(3)?.readable == true },
               "a healthy monitor gets its slider while another's probe hangs")
        service.setBrightness(0.4, for: 3)
        expect(wait { desk.locked { desk.writes[3]?.last == 40 } },
               "a healthy monitor moves while another's probe hangs")

        desk.release.signal()
        expect(wait { row(2)?.method == .software },
               "the monitor that never answered falls back to software dimming")
        expect(row(1)?.brightness == 0.25 && row(3)?.brightness == 0.4,
               "a late probe keeps the levels set while it was running")
    }

    private static func coalescing(_ expect: (Bool, String) -> Void) {
        let desk = Desk()
        Desk.shared = desk
        desk.online = [1, 3]
        let service = Service()
        service.start()
        expect(wait { service.routes(3) == .ddc && service.routes(1) == .system }, "both routes are ready")
        desk.holdNextWrite = 3
        service.setBrightness(0.1, for: 3)
        expect(wait { desk.locked { desk.holding } }, "the first write is under way")
        for value in [0.2, 0.3, 0.6] { service.setBrightness(value, for: 3) }
        service.setBrightness(0.7, for: 1)
        expect(wait { desk.locked { desk.systemLevels == [0.7] } },
               "the built-in panel moves while another monitor's write is stuck")
        desk.release.signal()
        expect(wait { desk.locked { desk.writes[3]?.last == 60 } }, "the newest level is written")
        _ = wait(0.3) { false }
        expect(desk.locked { Set(desk.writes[3] ?? []) == [10, 60] },
               "moves queued behind a stuck write fold into the newest one")
    }

    private static func slowFailures(_ expect: (Bool, String) -> Void) {
        let desk = Desk()
        Desk.shared = desk
        desk.online = [2]
        desk.slow = [2: 0.6]
        let service = Service()
        service.start()
        expect(wait(20) { service.displays.first?.method == .software }, "a slow failing channel is given up on")
        expect(desk.locked { desk.calls[2] == 2 },
               "a probe starts no further call once its time budget is spent")
        desk.locked { desk.calls = [:] }
        _ = service.send(to: 2)
        expect(desk.locked { desk.calls[2] == 2 },
               "a write starts no further call once its time budget is spent")
    }
}
