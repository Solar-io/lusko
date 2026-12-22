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

@MainActor
final class LuskoEditFileService: ObservableObject {
    static let shared = LuskoEditFileService()

    /// Files on their way to a window.
    @Published private(set) var opening = 0
    /// Why the last file was not opened, for the drop window.
    @Published private(set) var refusal: String?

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
    private static func facts(of url: URL) -> LuskoFileFacts {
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
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.opening -= 1
                    guard self.isInstalled else { return }
                    switch read {
                    case .success(let picture):
                        let session = LuskoEditFileSession(source: url, image: picture.image, header: picture.header,
                                                           options: LuskoEditFileDefaults.load())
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
