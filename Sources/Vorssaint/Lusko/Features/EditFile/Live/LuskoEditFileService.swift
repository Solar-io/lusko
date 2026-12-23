// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Edit File's one way in. The drop window, the file panel, Finder's Open With and a file dropped on the Dock icon all end in
// `open(_:)`, which decides what each file is, opens pictures in the editor window (`LuskoEditFileSession`) and hands videos
// to the recorder's editor, as Media tools does. A file it cannot take is answered with one sentence. APP-ONLY.

import AppKit
import AVFoundation
import UniformTypeIdentifiers

extension LuskoEditFileFeature {
    /// Adding the tool puts it in the Lusko menu once. Removing it closes its windows, like every other.
    static func sync() {
        LuskoEditFilePlacement.placeOnFirstInstall(isInstalled: AppFeature.editFile.isAvailable)
        guard !AppFeature.editFile.isAvailable else { return }
        MainActor.assumeIsolated { LuskoEditFileService.shared.closeAll() }
    }
}

/// Pictures chosen to be put into one, with what the preview needs of them.
struct LuskoEditFileCombineChoice {
    let urls: [URL]
    let sizes: [LuskoPixelSize]
    let thumbnails: [CGImage]
}

@MainActor
final class LuskoEditFileService: ObservableObject {
    static let shared = LuskoEditFileService()

    /// Files on their way to a window.
    @Published private(set) var opening = 0
    /// Why the last file was not opened, for the drop window.
    @Published private(set) var refusal: String?

    /// Set while the drop window is putting several pictures into one.
    @Published private(set) var combining: LuskoEditFileCombineChoice?

    private var words: LuskoEditFileStrings { .current }
    private static let reading = DispatchQueue(label: "cloud.noet.lusko.edit-file.open", qos: .userInitiated)

    private init() {}

    var isInstalled: Bool { AppFeature.editFile.isAvailable }

    static var fileTypes: [UTType] {
        (LuskoEditFilePlan.pictureExtensions.union(LuskoEditFilePlan.videoExtensions)).sorted()
            .compactMap { UTType(filenameExtension: $0) }
    }

    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.fileTypes
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = words.open
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { response in
            guard response == .OK else { return }
            MainActor.assumeIsolated { self.open(panel.urls) }
        }
    }

    // MARK: Several pictures in one

    func chooseToCombine() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = LuskoEditFilePlan.pictureExtensions.sorted().compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = words.choosePictures
        panel.message = words.combineMessage
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { response in
            guard response == .OK else { return }
            MainActor.assumeIsolated { self.prepareToCombine(panel.urls) }
        }
    }

    private func prepareToCombine(_ urls: [URL]) {
        refusal = nil
        guard urls.count > 1, urls.count <= LuskoEditFileCombine.maxPictures else {
            return refuse(words.combineCount(LuskoEditFileCombine.maxPictures))
        }
        opening += 1
        Self.reading.async {
            var sizes: [LuskoPixelSize] = [], thumbnails: [CGImage] = [], unread: String?
            for url in urls {
                let read = autoreleasepool { () -> (LuskoPixelSize, CGImage)? in
                    guard case .success(.picture) = LuskoEditFilePlan.check(path: url.path, facts: Self.facts(of: url)),
                          let size = LuskoEditFileCombine.size(of: url),
                          let small = LuskoEditFileCombine.thumbnail(of: url) else { return nil }
                    return (size, small)
                }
                guard let read else {
                    unread = url.lastPathComponent
                    break
                }
                sizes.append(read.0)
                thumbnails.append(read.1)
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.opening -= 1
                    if let unread { return self.refuse(self.words.unreadable(unread)) }
                    self.combining = LuskoEditFileCombineChoice(urls: urls, sizes: sizes, thumbnails: thumbnails)
                }
            }
        }
    }

    func forgetCombining() { combining = nil }

    /// Draws them as one picture and opens that. It is nobody's file until a copy is saved, beside the first of them.
    func combine(_ urls: [URL], _ options: LuskoEditFileCombine) {
        guard isInstalled, let first = urls.first else { return }
        opening += 1
        let name = words.combinedName
        Self.reading.async {
            let made = autoreleasepool { options.combined(urls) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.opening -= 1
                    self.combining = nil
                    guard self.isInstalled else { return }
                    switch made {
                    case .success(let image):
                        let clear = LuskoEditFilePicture.isSeeThrough(image)
                        let header = LuskoEditFileHeader(size: LuskoPixelSize(width: image.width, height: image.height), orientation: 1,
                                                         typeIdentifier: clear ? "public.png" : "public.jpeg", frames: 1, dpi: nil)
                        let source = first.deletingLastPathComponent().appendingPathComponent("\(name).\(clear ? "png" : "jpg")")
                        let session = LuskoEditFileSession(source: source, image: image, header: header,
                                                           options: LuskoEditFileDefaults.load())
                        session.wasMade(from: urls)
                        NotchService.shared.perform { ScreenshotService.shared.openEditor(luskoFile: session) }
                        self.opened()
                    case .failure(.unreadable(let file)): self.refuse(self.words.unreadable(file))
                    case .failure(.failed): self.refuse(self.words.editFailed)
                    }
                }
            }
        }
    }

    /// Finder's Open With and a drop on the Dock icon. Once Edit File is added it answers for pictures and videos. Until
    /// then a picture still goes to Capture+'s editor, for the person who has that.
    func openFromFinder(_ files: [URL]) {
        guard !files.isEmpty else { return }
        if isInstalled { return open(files) }
        let pictures = files.filter { !LuskoEditFilePlan.videoExtensions.contains($0.pathExtension.lowercased()) }
        if LuskoCapturePlusService.shared.isInstalled, !pictures.isEmpty {
            LuskoOpenFileController.open(urls: pictures)
        } else {
            QuickToolHUD.show(icon: LuskoEditFileFeature.descriptor.symbolName, message: words.notAdded)
        }
    }

    func open(_ urls: [URL]) {
        let files = urls.filter(\.isFileURL)
        guard isInstalled, !files.isEmpty else { return }
        refusal = nil
        var seen: Set<String> = []
        for url in files.filter({ seen.insert($0.standardizedFileURL.path).inserted }).prefix(LuskoEditFilePlan.maxFilesAtOnce) {
            switch LuskoEditFilePlan.check(path: url.path, facts: Self.facts(of: url)) {
            case .success(.picture): openPicture(url)
            case .success(.video): openVideo(url)
            case .failure(let error): refuse(words.refusal(error.refusal, name: url.lastPathComponent))
            }
        }
        if seen.count > LuskoEditFilePlan.maxFilesAtOnce { refuse(words.openedFirst(LuskoEditFilePlan.maxFilesAtOnce)) }
    }

    /// A link is judged by what it leads to.
    nonisolated private static func facts(of url: URL) -> LuskoFileFacts {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path) else {
            return LuskoFileFacts(exists: false, isRegularFile: false, size: 0)
        }
        return LuskoFileFacts(exists: true, isRegularFile: attributes[.type] as? FileAttributeType == .typeRegular,
                              size: (attributes[.size] as? NSNumber)?.int64Value ?? 0)
    }

    private func openPicture(_ url: URL) {
        opening += 1
        Self.reading.async {
            let read = autoreleasepool { LuskoEditFilePicture.read(url) }
            // A copy saved with marks is known by its bytes. Nothing is read twice while nothing was ever kept.
            let history = LuskoEditFileHistory.standard
            var kept: LuskoEditFileHistory.Kept?
            if LuskoEditFileDefaults.load().remember, FileManager.default.fileExists(atPath: history.root.path),
               case .success = read {
                autoreleasepool {
                    kept = (try? Data(contentsOf: url, options: .mappedIfSafe)).flatMap { history.kept(for: LuskoEditFileHistory.key(of: $0)) }
                }
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.opening -= 1
                    guard self.isInstalled else { return }
                    switch read {
                    case .success(let picture):
                        let session = LuskoEditFileSession(source: url, image: picture.image, header: picture.header,
                                                           options: LuskoEditFileDefaults.load(), kept: kept)
                        NotchService.shared.perform { ScreenshotService.shared.openEditor(luskoFile: session) }
                        self.opened()
                    case .failure(.unreadable):
                        self.refuse(self.words.unreadable(url.lastPathComponent))
                    case .failure(.tooLarge(let size)):
                        self.refuse(self.words.tooLarge(url.lastPathComponent, size))
                    }
                }
            }
        }
    }

    /// The recorder's editor works on a copy of its own, so the video itself is safe the same way.
    private func openVideo(_ url: URL) {
        opening += 1
        let file = url.resolvingSymlinksInPath()
        Task { @MainActor in
            let hasPicture = ((try? await AVURLAsset(url: file).loadTracks(withMediaType: .video)) ?? []).isEmpty == false
            let take = hasPicture ? await Task.detached(priority: .userInitiated) {
                RecorderTakeStore.shared.importVideo(at: file, named: url.lastPathComponent,
                                                     from: url.deletingLastPathComponent())
            }.value : nil
            opening -= 1
            guard let take else {
                refuse(words.notAVideo(url.lastPathComponent))
                return
            }
            guard ScreenRecorderService.shared.openEditor(with: take, owner: .editFile) else {
                RecorderTakeStore.shared.delete(take)
                return
            }
            opened()
        }
    }

    /// The drop window has done its job.
    private func opened() {
        if opening == 0, refusal == nil { LuskoAppWindow.existing(LuskoEditFileFeature.descriptor.id)?.closeIfOpen() }
    }

    /// Said in the drop window, which opens for it when the file came from Finder: the sentence stays readable there, and
    /// the next file can be picked right below it.
    private func refuse(_ sentence: String) {
        refusal = sentence
        if LuskoAppLaunch.open(LuskoEditFileFeature.descriptor.id) { return }
        QuickToolHUD.show(icon: "exclamationmark.triangle", message: sentence)
    }

    func forgetRefusal() { refusal = nil }

    fileprivate func closeAll() {
        LuskoAppWindow.existing(LuskoEditFileFeature.descriptor.id)?.closeIfOpen()
        ScreenshotService.shared.closeLuskoFileEditors()
        ScreenRecorderService.shared.closeEditors(ownedBy: .editFile)
    }
}
