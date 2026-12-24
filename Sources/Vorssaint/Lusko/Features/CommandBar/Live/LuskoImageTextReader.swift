// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Reads the text in clipboard history images and recent screenshots, one at a time, newest first, only while the Command Bar
// and the source that would show the result are on. The reading is done by a helper process of its own. APP-ONLY. Main thread.

import AppKit
import Combine

final class LuskoImageTextReader {
    static let shared = LuskoImageTextReader()

    private enum Job {
        case clip(ClipboardHistoryEntry)
        case capture(RecentCaptureEntry)

        var id: UUID {
            switch self {
            case .clip(let entry): return entry.id
            case .capture(let entry): return entry.id
            }
        }
    }

    /// A helper of its own, so a Filer job cannot hold a fresh copy up.
    private let client = FilerOCRClient(launch: FilerOCRClient.appChannel)
    private let queue = DispatchQueue(label: "cloud.noet.lusko.image-text", qos: .utility)
    private var subscriptions = Set<AnyCancellable>()
    private var reading = false
    /// Asked once this launch: a picture that cannot be loaded is not tried again and again.
    private var tried = Set<UUID>()

    private var barIsOn: Bool {
        AppFeature.commandBar.isAvailable && UserDefaults.standard.bool(forKey: DefaultsKey.commandBarShortcutEnabled)
    }

    private func sourceIsOn(_ source: CommandBarSource) -> Bool {
        CommandBarPreferences.isEnabled(source, disabledRaw: UserDefaults.standard.string(forKey: DefaultsKey.commandBarDisabledSources) ?? "")
    }

    private var readsClips: Bool { barIsOn && AppFeature.clipboardHistory.isAvailable && sourceIsOn(.clipboard) }
    private var readsCaptures: Bool { barIsOn && AppFeature.screenshot.isAvailable && sourceIsOn(.screenshots) }

    /// Called when the bar's settings change, and once at launch.
    func sync() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard self.readsClips || self.readsCaptures else {
                self.subscriptions.removeAll()
                return
            }
            if self.subscriptions.isEmpty {
                // `@Published` fires before the change, so the next turn reads the new list.
                ClipboardHistoryService.shared.$entries
                    .receive(on: DispatchQueue.main)
                    .sink { [weak self] _ in self?.readNext() }
                    .store(in: &self.subscriptions)
                RecentCaptureService.shared.$entries
                    .receive(on: DispatchQueue.main)
                    .sink { [weak self] _ in self?.readNext() }
                    .store(in: &self.subscriptions)
            }
            self.readNext()
        }
    }

    private func nextJob() -> Job? {
        let listed = Set(ClipboardIgnoredApps.shared.apps)
        let ignored: (String) -> Bool = { listed.contains($0) || LuskoNeverLearn.covers($0) }
        let readsUnnamed = listed.isEmpty && LuskoNeverLearn.apps().isEmpty
        let captures = RecentCaptureService.shared.entries
        let clip = readsClips
            ? LuskoImageText.nextClip(ClipboardHistoryService.shared.entries, ignored: ignored,
                                      blockedHashes: LuskoImageText.blockedHashes(captures, ignored: ignored), skipping: tried)
            : nil
        let capture = readsCaptures ? LuskoImageText.nextCapture(captures, ignored: ignored, readsUnnamed: readsUnnamed, skipping: tried) : nil
        if let clip, clip.copiedAt >= capture?.createdAt ?? .distantPast { return .clip(clip) }
        return capture.map(Job.capture) ?? clip.map(Job.clip)
    }

    private func readNext() {
        guard !reading, !subscriptions.isEmpty, let job = nextJob() else { return }
        reading = true
        tried.insert(job.id)
        switch job {
        case .clip(let entry):
            queue.async { [weak self] in
                self?.read(entry.imageFile.flatMap(ClipboardImageStore.imageData(named:))) {
                    ClipboardHistoryService.shared.setImageText($0, for: entry.id, hash: entry.imageHash)
                }
            }
        case .capture(let entry):
            RecentCaptureService.shared.imageData(for: entry) { [weak self] data in
                self?.queue.async {
                    self?.read(data) { RecentCaptureService.shared.setImageText($0, for: entry.id) }
                }
            }
        }
    }

    /// On `queue`. No helper to ask, or no picture: nothing is stored, and it is read after the next launch.
    private func read(_ data: Data?, store: @escaping (String) -> Void) {
        let lines = data.flatMap(client.readLines(of:))
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.reading = false
            if let lines {
                store(LuskoImageText.kept(lines, filterSensitive: UserDefaults.standard.bool(forKey: DefaultsKey.clipboardHistoryFilterSensitiveText)))
            }
            self.readNext()
        }
    }
}
