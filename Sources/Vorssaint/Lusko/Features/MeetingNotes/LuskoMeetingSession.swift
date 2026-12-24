// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The recording state machine. The OS capture is behind `LuskoMeetingCapturePort`, so every path (refused start, stop while
// starting, a lost device, sleep, quit) is tested with a fake. Only `start` records, and only a person's press calls it.
// Main thread only. PURE, TEST-LINKED.

import Foundation

/// Why a recording ended.
enum LuskoMeetingEnd: Equatable, Sendable { case person, sleep, quit, deviceLost, writeFailed }

enum LuskoMeetingCaptureError: Error, Equatable { case microphoneDenied, noMicrophone, noSystemAudio, cannotWrite }

protocol LuskoMeetingCapturePort: AnyObject {
    /// macOS 14.4 or later: audio-only capture of the Mac's sound.
    var isSupported: Bool { get }
    /// Records the microphone into `me` and the Mac's sound into `others`. `ended` reports a capture that cannot go on.
    /// `completion` gets nil once both are running. Both are called on the main thread.
    func start(me: URL, others: URL, ended: @escaping (LuskoMeetingEnd) -> Void,
               completion: @escaping (LuskoMeetingCaptureError?) -> Void)
    /// Closes both files before it returns, and answers how long the recording ran.
    func finish() -> Double
}

enum LuskoMeetingStart: Equatable {
    case started
    /// The person has not yet read that they must tell the others.
    case needsNotice
    case unsupported
    case busy
    /// Stop was pressed (or the Mac slept) before the capture was running.
    case cancelled
    case failed(LuskoMeetingCaptureError)
}

final class LuskoMeetingSession {
    enum Phase: Equatable {
        case idle
        case starting(id: String)
        case recording(id: String, since: Date)

        var id: String? {
            switch self {
            case .idle: return nil
            case .starting(let id): return id
            case .recording(let id, _): return id
            }
        }
    }

    private(set) var phase = Phase.idle
    /// A recording began, or ended for any reason.
    var onChange: (() -> Void)?
    /// A recording was closed and kept.
    var onFinished: ((String, LuskoMeetingEnd) -> Void)?

    private let store: LuskoMeetingStore
    private let capture: LuskoMeetingCapturePort
    private let noticeSeen: () -> Bool
    private let now: () -> Date
    private var endRequested: LuskoMeetingEnd?

    init(store: LuskoMeetingStore, capture: LuskoMeetingCapturePort, noticeSeen: @escaping () -> Bool, now: @escaping () -> Date = Date.init) {
        self.store = store
        self.capture = capture
        self.noticeSeen = noticeSeen
        self.now = now
    }

    func start(title: String, completion: @escaping (LuskoMeetingStart) -> Void) {
        guard phase == .idle else { return completion(.busy) }
        guard capture.isSupported else { return completion(.unsupported) }
        guard noticeSeen() else { return completion(.needsNotice) }
        guard let meeting = try? store.create(title: title, at: now()) else { return completion(.failed(.cannotWrite)) }
        let id = meeting.id
        endRequested = nil
        move(to: .starting(id: id))
        capture.start(me: store.audio(id, .me), others: store.audio(id, .others), ended: { [weak self] reason in
            guard let self, self.phase.id == id else { return }
            self.stop(reason)
        }, completion: { [weak self] error in
            guard let self, self.phase == .starting(id: id) else { return }
            if error == nil, self.endRequested == nil {
                self.move(to: .recording(id: id, since: self.now()))
                return completion(.started)
            }
            _ = self.capture.finish()
            try? self.store.delete(id)
            self.move(to: .idle)
            completion(error.map(LuskoMeetingStart.failed) ?? .cancelled)
        })
    }

    /// Safe to call at any time; only a running or starting recording is affected.
    func stop(_ reason: LuskoMeetingEnd = .person) {
        switch phase {
        case .idle:
            return
        case .starting:
            endRequested = reason
        case .recording(let id, _):
            let seconds = capture.finish()
            if var meeting = store.meeting(id) {
                meeting.seconds = seconds
                meeting.state = .recorded
                meeting.interrupted = reason != .person
                try? store.save(meeting)
            }
            move(to: .idle)
            onFinished?(id, reason)
        }
    }

    private func move(to next: Phase) {
        phase = next
        onChange?()
    }
}
