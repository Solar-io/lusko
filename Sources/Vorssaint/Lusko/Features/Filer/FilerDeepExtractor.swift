// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Deep read, local half (docs/lusko/WPN-FILER-REBUILD.md §0.9): everything Filer can learn about ONE file on this Mac before anything is
// sent. TEST-LINKED: Foundation, PDFKit, CryptoKit and the extraction layer.
//
//   text          the whole text within the budget, else head, spaced samples and tail with the skipped amount stated
//   PDF           the text of every page and the values filled in on it; pages with form fields or marks, then thin pages, rendered (in the helper) and read
//                 on this Mac, up to the page-image setting
//   Office        the text of every slide and sheet, and the document properties
//   picture       the picture itself at the set size, its recognised text and labels, and its EXIF, IPTC and (setting) GPS
//   video, audio  tags; frames where the picture changes and spread through the video, each read on this Mac; and what is said, as text (FilerSpeech)
//   anything else the printable strings from the start of the file
//
// Then ONE check (`FilerOutbound`) over every text that would leave: a hit keeps the file on this Mac as name only, with no picture and no
// text. The SHA-256 of the content is streamed here and kept, so Move can refuse a file changed since it was read. Nothing here sends anything.

import CryptoKit
import Foundation
import PDFKit

/// A picture that may be sent with a file: JPEG bytes and what it is.
struct FilerPicture: Equatable, Sendable {
    var data: Data
    var label: String
}

struct FilerDeepMaterial: Sendable {
    var state: String
    var note: String
    var kind: LuskoExtractionKind = .other
    /// The file as it was when read (size and modification time), as `FilerExtractor.hash`.
    var forHash = ""
    var size: Int64 = 0
    var contentSHA: String?
    var facts: [FilerFact] = []
    var blocks: [LuskoExtractedContent.ModelBlock] = []
    var pictures: [FilerPicture] = []
    /// What was left out of the text, in a sentence for the model.
    var leftOut = ""
    /// The type of the file, as the system names it.
    var type: String?

    /// A material the model gets nothing for: a name-only file, an unreadable one, one held by the secrets check.
    var needsModel: Bool { state == FilerReadState.content || state == FilerReadState.listing }
}

enum FilerDeepExtractor {
    private static let videoExtensions: Set<String> = ["mp4", "mov", "m4v", "mkv", "avi", "webm"]

    /// Reads one file. Never throws: every failure is a state. Blocks the calling thread (run it off the main thread).
    static func extract(_ row: FilerFileRow, settings: FilerDeepReadSettings, renderer: FilerRendering, vision: LuskoVisionPerforming,
                        speech: FilerTranscribing = FilerOCRClient.speech,
                        isDataless: (stat) -> Bool = { ($0.st_flags & FilerDataless.flag) != 0 }) -> FilerDeepMaterial {
        FilerDataless.refuseMaterializationOnThisThread()
        var info = stat()
        guard lstat(row.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
            return FilerDeepMaterial(state: FilerReadState.unreadable, note: "The file is no longer there.")
        }
        let modified = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
        var material = FilerDeepMaterial(state: FilerReadState.nameOnly, note: "", forHash: FilerExtractor.hash(size: Int64(info.st_size), modified: modified), size: Int64(info.st_size))
        if isDataless(info) {
            material.note = FilerDataless.note
            return material
        }
        material.facts = FilerProperties.fileDates(path: row.path)
        let url = URL(fileURLWithPath: row.path)
        let budget = max(0, settings.textBytes)

        // An archive: its names, never its contents.
        if FilerArchiveListing.isArchive(extension: row.ext), let listing = FilerArchiveListing.listing(path: row.path) {
            var lines = ["\(listing.kind) archive with \(listing.names.count)\(listing.truncated ? "+" : "") file names:"]
            lines += listing.names
            let sample = FilerTextSampler.sample(string: lines.joined(separator: "\n"), budgetBytes: budget)
            material.blocks = [LuskoExtractedContent.ModelBlock(label: "archive file names", text: sample.text)]
            material.leftOut = sample.statement
            material.kind = .other
            material.state = FilerReadState.listing
            return finish(material, row: row, settings: settings, info: info)
        }

        guard let facts = LuskoRuleFactsReader.facts(for: url) else {
            material.state = FilerReadState.unreadable
            material.note = "The file could not be opened."
            return material
        }
        material.type = facts.contentType
        let kind = LuskoExtractor.kind(for: facts)
        material.kind = kind
        var hasContent = false

        switch kind {
        case .text:
            if let sample = FilerTextSampler.sample(path: row.path, budget: budget), !sample.text.contains("\u{0}") {
                if !sample.text.isEmpty { material.blocks.append(.init(label: "file text", text: sample.text)); hasContent = true }
                material.leftOut = sample.statement
            } else { material.note = "It does not read as text." }

        case .pdf:
            hasContent = readPDF(url, settings: settings, renderer: renderer, into: &material)

        case .office:
            hasContent = readOffice(url, settings: settings, into: &material)

        case .image:
            hasContent = readPicture(url, settings: settings, vision: vision, into: &material)

        case .media:
            hasContent = readMedia(url, ext: row.ext.lowercased(), settings: settings, renderer: renderer, speech: speech, into: &material)

        case .other:
            break
        }

        if !hasContent {
            // An unknown binary: whatever readable strings its header holds.
            let strings = FilerProperties.headerStrings(path: row.path, bytes: settings.headerBytes)
            if !strings.isEmpty, kind == .other || kind == .text {
                material.blocks.append(.init(label: "strings from the start of the file", text: strings))
                hasContent = true
            }
        }
        if material.state == FilerReadState.unreadable { return material }
        material.state = hasContent ? FilerReadState.content : FilerReadState.nameOnly
        if !hasContent, material.note.isEmpty { material.note = "Only its name and type could be read." }
        return finish(material, row: row, settings: settings, info: info)
    }

    // MARK: kinds

    private static func readPDF(_ url: URL, settings: FilerDeepReadSettings, renderer: FilerRendering, into material: inout FilerDeepMaterial) -> Bool {
        guard let document = PDFDocument(url: url) else { material.note = "The PDF could not be opened."; return false }
        if document.isLocked { material.state = FilerReadState.unreadable; material.note = "Password protected, so Filer could not read it."; return false }
        var parts: [String] = []
        var marked: [Int] = []
        var thin: [Int] = []
        var filledIn: [String] = []
        for index in 0..<document.pageCount {
            let page = document.page(at: index)
            let text = page?.string ?? ""
            let solid = LuskoPDFExtractor.nonSpaceCount(text)
            // A page with form fields or marks holds something its text does not say, however much text it has.
            if let page, FilerPDFMarks.holdsMarks(page) {
                marked.append(index)
                filledIn += FilerPDFMarks.values(on: page).map { "[page \(index + 1)] \($0)" }
            } else if solid < settings.thinPageCharacters {
                thin.append(index)
            }
            if solid > 0 { parts.append("[page \(index + 1)]\n\(text.trimmingCharacters(in: .whitespacesAndNewlines))") }
        }
        material.facts += FilerProperties.pdfFacts(document)
        var hasContent = false
        if !parts.isEmpty {
            let sample = FilerTextSampler.sample(string: parts.joined(separator: "\n\n"), budgetBytes: max(0, settings.textBytes))
            material.blocks.append(.init(label: "file text", text: sample.text))
            material.leftOut = sample.statement
            hasContent = true
        }
        if !filledIn.isEmpty {
            material.blocks.append(.init(label: "values filled in on the pages", text: LuskoTextBudget.cut(filledIn.joined(separator: "\n"), toBytes: max(0, settings.textBytes)).text))
            hasContent = true
        }
        // These pages are rendered and read on this Mac. The picture goes with the request only if pictures may leave; the text of it always can. Pages with marks
        // come first, because their text layer gives no hint of what is missing. The setting says how many.
        let wanted = marked + thin
        let chosen = Array(wanted.prefix(max(0, settings.pageImages)))
        if !chosen.isEmpty {
            for shot in renderer.pages(path: url.path, pages: chosen, side: settings.imageSide, quality: settings.imageQuality, timeout: settings.helperTimeout) {
                if !shot.text.isEmpty {
                    material.blocks.append(.init(label: "recognised text, \(shot.label)", text: LuskoTextBudget.cut(shot.text, toBytes: settings.textBytes).text))
                    hasContent = true
                }
                material.pictures.append(FilerPicture(data: shot.jpeg, label: shot.label))
            }
            if wanted.count > chosen.count { material.leftOut += (material.leftOut.isEmpty ? "" : " ") + "\(wanted.count - chosen.count) pages with little text or with form fields were not rendered." }
        }
        if !hasContent, !material.pictures.isEmpty { hasContent = true }
        return hasContent
    }

    private static func readOffice(_ url: URL, settings: FilerDeepReadSettings, into material: inout FilerDeepMaterial) -> Bool {
        var options = LuskoExtractionOptions()
        options.maxTextBytes = max(settings.textBytes * 4, 262_144)
        options.officeSlides = slideCount(url)
        let read = LuskoOfficeExtractor.extract(url, options: options)
        material.facts += FilerProperties.officeFacts(url: url)
        guard !read.text.isEmpty else { material.note = read.notes.first ?? "No text was found in this Office file."; return false }
        let sample = FilerTextSampler.sample(string: read.text, budgetBytes: max(0, settings.textBytes))
        material.blocks.append(.init(label: "file text", text: sample.text))
        material.leftOut = sample.statement
        return true
    }

    /// How many slides a deck holds, from the zip's own listing; 1 for anything else.
    static func slideCount(_ url: URL) -> Int {
        guard url.pathExtension.lowercased() == "pptx" else { return 1 }
        let run = BoundedProcessRunner.run("/usr/bin/unzip", ["-Z1", url.path], timeout: LuskoOfficeExtractor.timeout, maxOutputBytes: 512 * 1_024)
        guard run.status == 0, !run.timedOut else { return 5 }
        let numbers = String(decoding: run.output, as: UTF8.self).split(whereSeparator: \.isNewline).compactMap { line -> Int? in
            let name = String(line)
            guard name.hasPrefix("ppt/slides/slide"), name.hasSuffix(".xml") else { return nil }
            return Int(name.dropFirst("ppt/slides/slide".count).dropLast(4))
        }
        return max(1, numbers.max() ?? 1)
    }

    private struct PictureJob: Sendable {
        var ocr = ""
        var labels: [String] = []
        var image: LuskoAIImage?
        var note: String?
    }

    private static func readPicture(_ url: URL, settings: FilerDeepReadSettings, vision: LuskoVisionPerforming, into material: inout FilerDeepMaterial) -> Bool {
        material.facts += FilerProperties.pictureFacts(url: url, sendLocation: settings.sendLocation)
        let side = settings.imageSide, quality = settings.imageQuality, textBytes = settings.textBytes
        let job = LuskoExtractionClock.run(timeout: settings.helperTimeout) { () -> PictureJob in
            var out = PictureJob()
            if let pixels = LuskoImageExtractor.pixelCount(url), pixels > LuskoImageExtractor.maxPixels {
                out.note = "The picture is too large to read, so only its name is used."
                return out
            }
            guard let small = LuskoImageExtractor.scaled(url, maxSide: max(side, 2_048)) else { out.note = "The picture could not be opened."; return out }
            out.ocr = LuskoTextBudget.cut(vision.recognizeText(in: small), toBytes: textBytes).text
            if out.ocr.count < 40 { out.labels = vision.classify(small, limit: 5) }
            out.image = LuskoImageExtractor.imageForModel(url, maxSide: side, quality: quality)
            return out
        }
        guard let job else { material.note = "Reading the picture took too long, so only its name is used."; return false }
        if let note = job.note { material.note = note }
        if !job.ocr.isEmpty { material.blocks.append(.init(label: "recognised text", text: job.ocr)) }
        if !job.labels.isEmpty { material.blocks.append(.init(label: "image contents", text: job.labels.joined(separator: ", "))) }
        if let image = job.image { material.pictures.append(FilerPicture(data: image.data, label: "the picture")) }
        return !job.ocr.isEmpty || !job.labels.isEmpty || job.image != nil || !material.facts.filter({ $0.label != "File created" && $0.label != "File modified" && $0.label != "File added to its folder" }).isEmpty
    }

    private static func readMedia(_ url: URL, ext: String, settings: FilerDeepReadSettings, renderer: FilerRendering, speech: FilerTranscribing,
                                  into material: inout FilerDeepMaterial) -> Bool {
        var hasContent = false
        if let media = LuskoMediaExtractor.extract(url, timeout: 5) {
            let facts = FilerProperties.mediaFacts(media)
            material.facts += facts
            hasContent = !facts.isEmpty
        }
        var gotFrames = false
        if videoExtensions.contains(ext), settings.videoFrames > 0 {
            let shots = settings.sceneFrames
                ? renderer.sceneFrames(path: url.path, count: settings.videoFrames, probes: settings.sceneProbes, side: settings.imageSide, quality: settings.imageQuality, timeout: settings.helperTimeout)
                : renderer.frames(path: url.path, count: settings.videoFrames, side: settings.imageSide, quality: settings.imageQuality, timeout: settings.helperTimeout)
            for shot in shots {
                if !shot.text.isEmpty { material.blocks.append(.init(label: "recognised text, \(shot.label)", text: LuskoTextBudget.cut(shot.text, toBytes: settings.textBytes).text)) }
                material.pictures.append(FilerPicture(data: shot.jpeg, label: shot.label))
                hasContent = true
                gotFrames = true
            }
        }
        if settings.speech {
            switch speech.transcribe(path: url.path, language: settings.speechLanguage, maxSeconds: Double(max(0, settings.speechMinutes)) * 60, timeout: settings.speechTimeout) {
            case .text(let words, let language):
                let sample = FilerTextSampler.sample(string: words, budgetBytes: max(0, settings.textBytes))
                material.blocks.append(.init(label: "what is said (speech to text on this Mac, \(language))", text: sample.text))
                if !sample.statement.isEmpty { material.leftOut += (material.leftOut.isEmpty ? "" : " ") + "The speech: " + sample.statement }
                hasContent = true
            case .silent:
                material.facts.append(FilerFact(label: "Speech", value: "none heard"))
            case .unavailable(let reason):
                material.leftOut += (material.leftOut.isEmpty ? "" : " ") + reason
            case .unreadable(let reason):
                // A video that cannot be played has no frames either. One that gave frames anyway is read from them.
                if !gotFrames { material.state = FilerReadState.unreadable; material.note = reason; return false }
            }
        }
        return hasContent
    }

    // MARK: the end

    /// The hash, then the one check over everything that would leave.
    private static func finish(_ input: FilerDeepMaterial, row: FilerFileRow, settings: FilerDeepReadSettings, info: stat) -> FilerDeepMaterial {
        var material = input
        material.contentSHA = sha256(path: row.path, size: Int64(info.st_size), limit: settings.hashLimitBytes)
        guard material.needsModel else { return material }
        var sources: [(label: String, text: String)] = material.blocks.map { ($0.label, $0.text) }
        sources += material.facts.map { ("property \($0.label)", $0.value) }
        if let hit = FilerOutbound.firstHit(in: sources) {
            material.state = FilerReadState.nameOnly
            material.note = FilerOutbound.note(for: hit)
            material.blocks = []
            material.facts = []
            material.pictures = []
            material.leftOut = ""
        }
        return material
    }

    /// SHA-256 of the file's bytes, streamed. nil for a file over `limit` (identity, size and time stand in) or one that cannot be read.
    static func sha256(path: String, size: Int64, limit: Int64) -> String? {
        guard size <= limit, let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
