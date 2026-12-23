// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The same edits on other pictures, from the picture in this window: choosing them, saying what will be done, doing it
// with a way to stop, and saying how it went. It all shows where the copy panel is. APP-ONLY.

import AppKit
import UniformTypeIdentifiers

/// Where "the same edits on other pictures" stands.
enum LuskoEditFileBatchPhase {
    case asking([URL], LuskoEditFileBatch)
    case running(done: Int, of: Int, LuskoEditFileCancel)
    case finished(LuskoEditFileBatch.Report)
}

extension LuskoEditFileSession {
    /// What another picture would get, as this one stands.
    var batchRecipe: LuskoEditFileBatch {
        LuskoEditFileBatch(steps: steps, light: light, format: chosenFormat, quality: quality, limit: limit)
    }

    func chooseMore() {
        whenIdle { [self] in
            finishTyping()
            guard batch == nil, let window, window.attachedSheet == nil else { return }
            let recipe = batchRecipe
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = true
            panel.canChooseDirectories = false
            panel.allowedContentTypes = LuskoEditFilePlan.pictureExtensions.sorted().compactMap { UTType(filenameExtension: $0) }
            panel.prompt = LuskoEditFileStrings.current.choosePictures
            panel.beginSheetModal(for: window) { [weak self] response in
                guard response == .OK, !panel.urls.isEmpty else { return }
                self?.batch = .asking(panel.urls, recipe)
            }
        }
    }

    func startBatch() {
        guard case .asking(let urls, let recipe) = batch else { return }
        let cancel = LuskoEditFileCancel()
        batch = .running(done: 0, of: urls.count, cancel)
        let options = LuskoEditFileDefaults.load(), word = LuskoEditFileStrings.current.editedWord
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let report = recipe.run(urls, folder: { options.destination(for: $0) }, word: word,
                                    isCancelled: { cancel.isCancelled }, progress: { done in
                DispatchQueue.main.async { [weak self] in
                    guard case .running(_, let total, let current) = self?.batch, current === cancel else { return }
                    self?.batch = .running(done: done, of: total, cancel)
                }
            })
            DispatchQueue.main.async { [weak self] in
                guard case .running(_, _, let current) = self?.batch, current === cancel else { return }
                self?.batch = .finished(report)
            }
        }
    }

    /// Stops after the picture being worked on. What is saved stays.
    func cancelBatch() {
        if case .running(_, _, let cancel) = batch { cancel.cancel() } else { batch = nil }
    }

    /// Asked before the window closes, so copies are not left half made without a word.
    func mayLeaveBatch() -> Bool {
        guard case .running(_, _, let cancel) = batch else { return true }
        let words = LuskoEditFileStrings.current
        let alert = NSAlert()
        alert.messageText = words.stopBatchTitle
        alert.informativeText = words.stopBatchMessage
        alert.addButton(withTitle: words.keepGoing)
        alert.addButton(withTitle: words.stopAndClose)
        guard alert.runModal() == .alertSecondButtonReturn else { return false }
        cancel.cancel()
        return true
    }
}
