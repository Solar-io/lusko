// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-M, slice M7. An FSEvents stream on one folder. Event-driven: no polling, so an idle watcher
// costs nothing. CoreServices only, so it is test-linked and the tests drop real files into a real
// folder and wait for the real event.

import CoreServices
import Foundation

/// One FSEvents record: the path, FSEvents' flags and the event id (ids only grow, and survive a quit: see `sinceWhen`).
struct LuskoRuleFolderEvent: Equatable, Sendable {
    var path: String
    var flags: UInt32
    var id: UInt64

    /// FSEvents lost track of what changed (too many events, or it dropped some): the folder must be scanned, not patched.
    var mustRescan: Bool {
        flags & UInt32(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped
                       | kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagRootChanged) != 0
    }
    /// The marker FSEvents sends once a replay from `sinceWhen` has caught up. It names no file.
    var isHistoryDone: Bool { flags & UInt32(kFSEventStreamEventFlagHistoryDone) != 0 }
}

final class LuskoRuleFolderWatcher {
    private final class Box {
        let onEvent: () -> Void
        let onEvents: (([LuskoRuleFolderEvent]) -> Void)?
        var latestID: UInt64 = 0
        init(_ onEvent: @escaping () -> Void, onEvents: (([LuskoRuleFolderEvent]) -> Void)?) {
            self.onEvent = onEvent
            self.onEvents = onEvents
        }
    }

    let path: String
    private let queue: DispatchQueue
    private let latency: TimeInterval
    private let box: Box
    private let sinceWhen: FSEventStreamEventId
    private var stream: FSEventStreamRef?

    /// The newest event id this watcher has delivered (0 before the first). Persist it, and give it back as `sinceWhen` next launch
    /// to be told what changed while Lusko was quit. Read it on the watcher's queue.
    var latestEventID: UInt64 { box.latestID }

    /// `latency` is FSEvents' own coalescing window: bursts (a download writing, a folder copy)
    /// arrive as one callback after things go quiet for that long.
    ///
    /// `sinceWhen` replays the events after that id first (FSEvents keeps a journal per volume), so a change made while the app
    /// was quit is delivered on start. Replay is an optimisation only: it can be refused or purged, so callers still scan.
    /// `onEvents` gets each record (path, flags, id) for callers that patch instead of rescan; `onEvent` is called as before.
    init(path: String, queue: DispatchQueue, latency: TimeInterval = 2, sinceWhen: UInt64? = nil,
         onEvents: (([LuskoRuleFolderEvent]) -> Void)? = nil, onEvent: @escaping () -> Void = {}) {
        self.path = path
        self.queue = queue
        self.latency = latency
        self.sinceWhen = sinceWhen ?? FSEventStreamEventId(kFSEventStreamEventIdSinceNow)
        self.box = Box(onEvent, onEvents: onEvents)
    }

    deinit { stop() }

    var isRunning: Bool { stream != nil }

    /// Starts the stream. Idempotent. Returns false if the system refused it.
    @discardableResult
    func start() -> Bool {
        if stream != nil { return true }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passRetained(box).toOpaque(), retain: nil,
                                           release: { info in if let info { Unmanaged<Box>.fromOpaque(info).release() } },
                                           copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, ids in
            guard let info else { return }
            let box = Unmanaged<Box>.fromOpaque(info).takeUnretainedValue()
            if count > 0 {
                box.latestID = max(box.latestID, (0..<count).map { ids[$0] }.max() ?? 0)
                if let onEvents = box.onEvents, let list = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] {
                    onEvents((0..<min(count, list.count)).map { LuskoRuleFolderEvent(path: list[$0], flags: flags[$0], id: ids[$0]) })
                }
            }
            box.onEvent()
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes)
        guard let made = FSEventStreamCreate(nil, callback, &context, [path] as CFArray,
                                             sinceWhen, latency, flags) else {
            Unmanaged<Box>.fromOpaque(context.info!).release()
            return false
        }
        FSEventStreamSetDispatchQueue(made, queue)
        guard FSEventStreamStart(made) else {
            FSEventStreamInvalidate(made)
            FSEventStreamRelease(made)
            return false
        }
        stream = made
        return true
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }
}
