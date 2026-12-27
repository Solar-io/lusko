// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Converter's list and queue: the one way in (`open(urls:preset:)`), one job at a time through `LuskoConvertEngine`.
// PDFs go to the page board beside it (`LuskoConvertPDFDesk`). APP-ONLY.

import AppKit
import UniformTypeIdentifiers

extension LuskoConvertFeature {
    /// Adding the tool puts it in the Lusko menu once. Removing it stops the work and closes its window.
    static func sync() {
        LuskoConvertPlacement.placeOnFirstInstall(isInstalled: AppFeature.convert.isAvailable)
        guard !AppFeature.convert.isAvailable else { return }
        MainActor.assumeIsolated { LuskoConvertService.shared.close() }
    }
}

struct LuskoConvertItem: Identifiable, Equatable {
    enum State: Equatable {
        case waiting
        case working(Double)
        case done(LuskoConvertOutput)
        case failed(LuskoConvertFailure)
    }

    let id = UUID()
    let url: URL
    let kind: LuskoConvertKind
    var state = State.waiting
    /// A video's picture, once read. Nil for the rest, and for what macOS does not read.
    var picture: LuskoConvertMedia.Picture?

    var isDone: Bool { if case .done = state { return true } else { return false } }
}

/// The two halves of the window. Only the one with something in it shows; with both, there is a switch.
enum LuskoConvertPart: Hashable { case files, pages }

@MainActor
final class LuskoConvertService: ObservableObject {
    static let shared = LuskoConvertService()

    @Published private(set) var items: [LuskoConvertItem] = []
    @Published private(set) var running = false
    /// Why the last file was not taken.
    @Published private(set) var refusal: String?
    /// The half that was added to, or chosen, last.
    @Published var part = LuskoConvertPart.files
    /// True while the size field has the keyboard.
    @Published var isTypingSize = false
    /// Changing what comes out makes finished files ready to convert again.
    @Published var options = LuskoConvertDefaults.load() {
        didSet {
            guard options != oldValue else { return }
            LuskoConvertDefaults.save(options)
            var before = oldValue
            before.pages = options.pages  // the board's own, nothing to do with these files
            if !running, options != before { for index in items.indices { items[index].state = .waiting } }
        }
    }

    private var flag = LuskoConvertFlag()
    private static let working = DispatchQueue(label: "cloud.noet.lusko.convert", qos: .userInitiated)
    private var words: LuskoConvertStrings { .current }

    private init() {}

    var isInstalled: Bool { AppFeature.convert.isAvailable }
    var hasFFmpeg: Bool { LuskoConvertEngine.app.ffmpeg != nil }
    var kinds: [LuskoConvertKind] { LuskoConvertKind.allCases.filter { kind in items.contains { $0.kind == kind } } }

    /// The one way in from elsewhere (the Shelf, the command bar): adds the files, applies what the caller chose and brings
    /// the window forward. Nothing is converted until Convert is pressed.
    func open(urls: [URL], preset: LuskoConvertPreset? = nil) {
        guard isInstalled else {
            QuickToolHUD.show(icon: LuskoConvertFeature.descriptor.symbolName, message: words.notAdded)
            return
        }
        if let preset, !running { options = preset.applied(to: options) }
        add(urls)
        _ = LuskoAppLaunch.open(LuskoConvertFeature.descriptor.id)
    }

    func add(_ urls: [URL]) {
        refusal = nil
        let pdfs = urls.filter { $0.isFileURL && LuskoConvertKind.isPDF($0) }.map(\.standardizedFileURL)
        if let first = urls.first { part = LuskoConvertKind.isPDF(first) ? .pages : .files }
        LuskoConvertPDFDesk.shared.add(pdfs) { self.refusal = $0 }
        for url in urls where url.isFileURL && !LuskoConvertKind.isPDF(url)
            && !items.contains(where: { $0.url.standardizedFileURL == url.standardizedFileURL }) {
            var folder: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &folder), !folder.boolValue,
               let kind = LuskoConvertKind.of(url) {
                let item = LuskoConvertItem(url: url, kind: kind)
                items.append(item)
                if kind == .video { read(item) }
            } else {
                refusal = words.notTaken(url.lastPathComponent)
            }
        }
    }

    /// Reads a video aside, so its row can say what it is and what it will become.
    private func read(_ item: LuskoConvertItem) {
        let id = item.id, url = item.url
        DispatchQueue.global(qos: .userInitiated).async {
            var picture = LuskoConvertMedia.picture(of: url)
            if picture == nil, let probe = LuskoConvertEngine.app.ffmpeg?.probe(url), probe.hasPicture {
                picture = LuskoConvertMedia.Picture(size: CGSize(width: probe.width, height: probe.height), seconds: probe.seconds,
                                                    frameRate: probe.frameRate, hasSound: probe.hasSound,
                                                    bytes: LuskoConvertEngine.size(of: url))
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let index = self.items.firstIndex(where: { $0.id == id }) else { return }
                    self.items[index].picture = picture
                }
            }
        }
    }

    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = LuskoConvertKind.allExtensions.sorted().compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.beginOnKeyWindow { response in
            guard response == .OK else { return }
            MainActor.assumeIsolated { self.add(panel.urls) }
        }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        if !options.folder.isEmpty { panel.directoryURL = URL(fileURLWithPath: options.folder, isDirectory: true) }
        panel.beginOnKeyWindow { response in
            guard response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated {
                var changed = self.options
                changed.folder = url.path
                changed.place = .folder
                self.options = changed
            }
        }
    }

    func remove(_ id: UUID) {
        guard !running else { return }
        items.removeAll { $0.id == id }
    }

    func clear() {
        guard !running else { return }
        items = []
        refusal = nil
    }

    func clearPages() {
        LuskoConvertPDFDesk.shared.clear()
        refusal = nil
    }

    func show(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }

    func cancel() { flag.set() }

    fileprivate func close() {
        cancel()
        LuskoConvertPDFDesk.shared.cancel()
        LuskoAppWindow.existing(LuskoConvertFeature.descriptor.id)?.closeIfOpen()
    }

    /// Converts everything not already done, one file at a time.
    func convert() {
        guard isInstalled, !running else { return }
        let options = options
        let pending = items.filter { !$0.isDone }
        guard !pending.isEmpty else { return }
        running = true
        flag = LuskoConvertFlag()
        for item in pending { setState(item.id, .waiting) }

        let pictures = pending.filter { $0.kind == .picture }
        let combined = options.onePDF && options.format(for: .picture) == .pdf && pictures.count > 1 ? pictures : []
        let single = pending.filter { item in !combined.contains { $0.id == item.id } }
        let flag = flag, word = words.copyWord, engine = LuskoConvertEngine.app
        Self.working.async {
            func folder(_ source: URL) -> URL { options.target ?? LuskoConvertPlace.beside(source) }
            func report(_ ids: [UUID], _ state: LuskoConvertItem.State) {
                DispatchQueue.main.async { MainActor.assumeIsolated { for id in ids { self.setState(id, state) } } }
            }
            func progress(_ ids: [UUID]) -> (Double) -> Void {
                var shown = -1
                return { value in
                    // Whole percents, not a hop to the main thread for every frame.
                    let percent = Int(value * 100)
                    guard percent != shown else { return }
                    shown = percent
                    report(ids, .working(value))
                }
            }
            func finish(_ ids: [UUID], _ result: Result<LuskoConvertOutput, LuskoConvertFailure>) {
                switch result {
                case .success(let output): report(ids, .done(output))
                case .failure(.cancelled): report(ids, .waiting)
                case .failure(let failure): report(ids, .failed(failure))
                }
            }
            if !combined.isEmpty, !flag.isSet {
                let ids = combined.map(\.id)
                report(ids, .working(0))
                finish(ids, engine.combinePDF(combined.map(\.url), limit: options.limit, folder: folder(combined[0].url), word: word,
                                              progress: progress(ids), isCancelled: { flag.isSet }))
            }
            for item in single where !flag.isSet {
                report([item.id], .working(0))
                let job = LuskoConvertJob(source: item.url, format: options.format(for: item.kind), limit: options.limit,
                                          resolution: item.kind == .video ? options.resolution : nil,
                                          crop: item.kind == .video ? options.crop : .original,
                                          folder: folder(item.url), word: word)
                finish([item.id], engine.convert(job, progress: progress([item.id]), isCancelled: { flag.isSet }))
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { self.running = false } }
        }
    }

    private func setState(_ id: UUID, _ state: LuskoConvertItem.State) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].state = state
    }
}
