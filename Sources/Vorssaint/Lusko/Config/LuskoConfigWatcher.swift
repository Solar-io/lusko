// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// "Applies without relaunch" — the half of agent-modifiability that a JSON
// file alone does not give you.
//
// THE TRAP THIS IS BUILT AROUND, stated first because every naive version of
// this class has it: a `DISPATCH_SOURCE_TYPE_VNODE` source watches an INODE,
// not a path. Every safe writer on this platform — ours included, `vim`,
// `jq > tmp && mv`, `sed -i` — replaces the file by RENAME. The moment that
// happens the watched inode is no longer the file at that path, the source
// goes quiet, and the watcher looks like it works for exactly one edit and then
// silently stops. It is a false pass that only shows up on the second edit,
// which is why the test for this makes TWO edits.
//
// So two sources are kept:
//
//   * one on the FILE, for in-place writes (`.write`, `.extend`, `.attrib`);
//     when it reports `.rename`/`.delete`/`.revoke` it tears itself down and
//     re-arms on the path;
//   * one on the DIRECTORY, which survives any replacement of the file and
//     catches creation, rename-into-place and deletion.
//
// Events are coalesced: a single `mv` can produce several, and a rebuild of
// the document per event would be wasteful and racy.

import Foundation

final class LuskoConfigWatcher {
    /// How long events are coalesced before the file is re-read. Long enough
    /// that one `mv` is one reload; short enough that an edit feels immediate.
    static let debounce: TimeInterval = 0.2

    private let url: URL
    private let onChange: () -> Void
    /// Answers "did the file actually move since we last wrote or read it?".
    /// Injected so the watcher never has to guess which writes were its own —
    /// the store's compare-and-swap token already knows.
    private let currentStampIsOurs: () -> Bool

    private let queue = DispatchQueue(label: "cloud.noet.lusko.config-watch")
    private var fileSource: (any DispatchSourceFileSystemObject)?
    private var directorySource: (any DispatchSourceFileSystemObject)?
    private var pending: DispatchWorkItem?
    private var isRunning = false

    init(url: URL,
         currentStampIsOurs: @escaping () -> Bool,
         onChange: @escaping () -> Void) {
        self.url = url
        self.currentStampIsOurs = currentStampIsOurs
        self.onChange = onChange
    }

    /// Watches `store` and reloads it in place. The ordinary way to build one.
    convenience init(store: LuskoConfigStore) {
        self.init(url: store.fileURL,
                  currentStampIsOurs: { [weak store] in
                      guard let store else { return true }
                      return LuskoFileStamp.of(store.fileURL) == store.expectedStamp
                  },
                  onChange: { [weak store] in store?.reload() })
    }

    deinit { stop() }

    func start() {
        queue.sync {
            guard !isRunning else { return }
            isRunning = true
            armDirectorySource()
            armFileSource()
        }
    }

    func stop() {
        queue.sync {
            isRunning = false
            pending?.cancel()
            pending = nil
            fileSource?.cancel()
            fileSource = nil
            directorySource?.cancel()
            directorySource = nil
        }
    }

    /// True while at least the directory source is live. Exposed so a test can
    /// assert the instrument is actually running before trusting a negative
    /// result from it — a watcher that never armed reports "no changes"
    /// forever and looks exactly like a file that never changed.
    var isWatching: Bool {
        queue.sync { directorySource != nil || fileSource != nil }
    }

    // MARK: - Sources

    private func armFileSource() {
        fileSource?.cancel()
        fileSource = nil
        let descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else { return }  // absent: the directory source covers it
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .extend, .attrib, .link, .rename, .delete, .revoke],
            queue: queue)
        source.setEventHandler { [weak self] in
            guard let self else { return }
            let events = source.data
            if events.contains(.rename) || events.contains(.delete)
                || events.contains(.revoke) {
                // The path now points at a different inode (or at nothing).
                // Re-arm on the path, or this watcher works exactly once.
                self.armFileSource()
            }
            self.scheduleReload()
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        fileSource = source
    }

    private func armDirectorySource() {
        directorySource?.cancel()
        directorySource = nil
        let directory = url.deletingLastPathComponent()
        // The container may not exist yet on a first run; create it so there is
        // something to watch, rather than silently not watching.
        try? FileManager.default.createDirectory(at: directory,
                                                 withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let descriptor = open(directory.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .delete, .rename, .revoke],
            queue: queue)
        source.setEventHandler { [weak self] in
            guard let self else { return }
            // A replacement lands here as a directory write. Re-arm the file
            // source so in-place edits to the NEW inode are seen too.
            self.armFileSource()
            self.scheduleReload()
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        directorySource = source
    }

    // MARK: - Coalescing

    private func scheduleReload() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isRunning else { return }
            // Our own writes move the file too. The store's compare-and-swap
            // token is the authority on whose write this was; asking it is
            // cheaper and more honest than trying to suppress by timing.
            guard !self.currentStampIsOurs() else { return }
            DispatchQueue.main.async { self.onChange() }
        }
        pending = work
        queue.asyncAfter(deadline: .now() + LuskoConfigWatcher.debounce, execute: work)
    }
}
