// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleanup, similar photos: camera photos taken within ten minutes of each other that look alike, compared on this Mac with
// Vision feature prints. TEST-LINKED.
//
// A distance alone is not safe (two pages of text look alike), so all of these hold: a JPEG, HEIC or TIFF with a camera
// capture date; taken within ten minutes of every other photo in the group; close to every one of them, so A-B-C never
// chains A to C; and not a picture of a page of text. A photo with a RAW, MOV, AAE or XMP of the same name beside it is left out, so a pair is not broken.

import Foundation
import ImageIO
import Vision

struct LuskoPhotoInfo: Equatable, Sendable {
    var captured: Date
    var pixels: Int
}

struct LuskoSimilarPhotos: Sendable {
    /// Calibrated on public camera bursts; missed pairs are preferred over wrong ones.
    static let threshold: Float = 0.35
    static let window: TimeInterval = 600
    static let extensions: Set<String> = ["jpg", "jpeg", "heic", "heif", "tif", "tiff"]
    /// A file of one of these kinds under the same name belongs to the photo.
    static let companions: Set<String> = ["3fr", "arw", "cr2", "cr3", "crw", "dcr", "dng", "erf", "iiq", "kdc", "mrw", "nef",
                                          "nrw", "orf", "pef", "raf", "raw", "rw2", "rwl", "sr2", "srf", "srw", "x3f",
                                          "mov", "aae", "xmp"]

    /// This many lines, or letters, make a picture a document.
    static let documentLines = 5
    static let documentLetters = 80
    /// This share of a picture in one bright, colourless tone makes it a mostly empty page.
    static let paperShare = 0.9

    var gate: LuskoCleanupGate
    var threshold: Float = Self.threshold
    var info: @Sendable (String) -> LuskoPhotoInfo? = { LuskoSimilarPhotos.info($0) }
    /// The feature print of a photo, or nil when it cannot be read.
    var feature: @Sendable (String) -> AnyObject? = { LuskoSimilarPhotos.featurePrint($0) }
    var distance: @Sendable (AnyObject, AnyObject) -> Float? = { LuskoSimilarPhotos.distance($0, $1) }

    /// A letter, a contract, a recipe: two of them look alike and say different things. Unreadable counts as one.
    var isDocument: @Sendable (String) -> Bool = { LuskoSimilarPhotos.isDocument($0) }

    static func mayBePhoto(_ path: String) -> Bool { extensions.contains((path as NSString).pathExtension.lowercased()) }

    private struct Photo {
        var row: LuskoCleanupRow
        var info: LuskoPhotoInfo
    }

    /// Blocking. `progress` is told how many of the photos that need comparing have been read.
    func groups(_ files: [LuskoCleanupFile], cancel: LuskoDUCancel,
                progress: (Int, Int) -> Void = { _, _ in }) -> [LuskoCleanupGroup] {
        LuskoCleanupThreads.forbidDownloads()
        var folders: [String: Set<String>] = [:]
        var photos: [Photo] = []
        for file in files where Self.mayBePhoto(file.path) {
            if cancel.isCancelled { return [] }
            guard case .success(let found) = gate.check(file.path), !Self.hasCompanion(file.path, folders: &folders),
                  let info = autoreleasepool(invoking: { self.info(file.path) }) else { continue }
            let row = LuskoCleanupRow(path: file.path, identity: found.identity, bytes: found.allocated, days: nil,
                                      synced: LuskoCleanupRow.isSynced(file.path))
            photos.append(Photo(row: row, info: info))
        }
        photos.sort { $0.info.captured != $1.info.captured ? $0.info.captured < $1.info.captured : $0.row.path < $1.row.path }

        // Only a photo with a neighbour in time can be in a group, so only those are decoded and compared.
        let near = photos.indices.filter { index in
            (index > 0 && isNear(photos[index - 1], photos[index]))
                || (index + 1 < photos.count && isNear(photos[index], photos[index + 1]))
        }
        var prints: [Int: AnyObject] = [:]
        var open: [[Int]] = []
        var closed: [[Int]] = []
        for (count, index) in near.enumerated() {
            if cancel.isCancelled { break }
            progress(count, near.count)
            // A group whose first photo is too long ago can take no more.
            closed += open.filter { !isNear(photos[$0[0]], photos[index]) }
            open.removeAll { !isNear(photos[$0[0]], photos[index]) }
            for old in Array(prints.keys) where !isNear(photos[old], photos[index]) { prints[old] = nil }
            guard let own = autoreleasepool(invoking: { self.feature(photos[index].row.path) }) else { continue }
            prints[index] = own
            var best: (group: Int, apart: Float)?
            for (at, group) in open.enumerated() {
                guard let apart = farthest(own, from: group, prints: prints), apart <= threshold else { continue }
                if apart < best?.apart ?? .infinity { best = (at, apart) }
            }
            if let best { open[best.group].append(index) } else { open.append([index]) }
        }
        progress(near.count, near.count)
        // Reading text is slow, so only what would be offered is read.
        return (closed + open).filter { $0.count > 1 }.compactMap { group in
            let pictures = group.filter { index in
                !cancel.isCancelled && !autoreleasepool(invoking: { self.isDocument(photos[index].row.path) })
            }
            guard pictures.count > 1 else { return nil }
            return LuskoCleanupGroup(rows: pictures.map { photos[$0] }.sorted(by: Self.better).map(\.row))
        }
    }

    private func isNear(_ first: Photo, _ second: Photo) -> Bool {
        abs(second.info.captured.timeIntervalSince(first.info.captured)) <= Self.window
    }

    /// The distance to the member least like this photo: it has to be close to every one of them.
    private func farthest(_ own: AnyObject, from group: [Int], prints: [Int: AnyObject]) -> Float? {
        var farthest: Float = 0
        for member in group {
            guard let other = prints[member], let apart = distance(own, other) else { return nil }
            farthest = max(farthest, apart)
        }
        return farthest
    }

    /// Suggested to keep: the most pixels, then the largest file.
    private static func better(_ first: Photo, _ second: Photo) -> Bool {
        if first.info.pixels != second.info.pixels { return first.info.pixels > second.info.pixels }
        if first.row.identity.size != second.row.identity.size { return first.row.identity.size > second.row.identity.size }
        return first.row.path < second.row.path
    }

    /// `name.RAW` beside `name.JPG`, and the `name.JPG.xmp` spelling. A folder that cannot be listed counts as having one.
    static func hasCompanion(_ path: String, folders: inout [String: Set<String>]) -> Bool {
        let folder = (path as NSString).deletingLastPathComponent
        let name = (path as NSString).lastPathComponent.lowercased()
        let stem = (name as NSString).deletingPathExtension
        if folders[folder] == nil {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return true }
            folders[folder] = Set(names.filter { companions.contains(($0 as NSString).pathExtension.lowercased()) }
                .map { ($0 as NSString).deletingPathExtension.lowercased() })
        }
        let beside = folders[folder] ?? []
        return beside.contains(stem) || beside.contains(name)
    }

    // MARK: Reading

    /// The camera's capture date and the picture's size. No capture date, no comparing.
    static func info(_ path: String) -> LuskoPhotoInfo? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let taken = exif[kCGImagePropertyExifDateTimeOriginal] as? String,
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(secondsFromGMT: 0)
        format.dateFormat = "yyyy:MM:dd HH:mm:ss"
        guard let captured = format.date(from: taken) else { return nil }
        return LuskoPhotoInfo(captured: captured, pixels: width * height)
    }

    static func isDocument(_ path: String) -> Bool {
        guard let image = thumbnail(path, side: 2048), !isEmptyPage(image) else { return true }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.automaticallyDetectsLanguage = true
        do { try VNImageRequestHandler(cgImage: image).perform([request]) } catch { return true }
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first }.filter { $0.confidence >= 0.3 }
        return lines.count >= documentLines
            || lines.reduce(0) { $0 + $1.string.filter { $0.isLetter || $0.isNumber }.count } >= documentLetters
    }

    /// A page with next to nothing on it has too few words to count as text, and two of them look the same. White
    /// snow or sky keeps enough shading, and a subject enough of the frame, to stay a photo.
    static func isEmptyPage(_ image: CGImage) -> Bool {
        let scale = min(1, 512 / Double(max(image.width, image.height)))
        let width = max(1, Int(Double(image.width) * scale)), height = max(1, Int(Double(image.height) * scale))
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return false }
        var tones = [Int](repeating: 0, count: 256)
        for start in stride(from: 0, to: pixels.count, by: 4) {
            let red = Int(pixels[start]), green = Int(pixels[start + 1]), blue = Int(pixels[start + 2])
            // Paper may be warm or cool under a lamp; a coloured ground is not paper.
            if max(red, green, blue) - min(red, green, blue) <= 30 { tones[(red + green + blue) / 3] += 1 }
        }
        // The fullest band of 25 tones, bright ones only.
        let most = (178...231).map { low in tones[low...(low + 24)].reduce(0, +) }.max() ?? 0
        return Double(most) >= paperShare * Double(width * height)
    }

    /// A small upright copy, decoded here and now, on the thread that may not download.
    static func thumbnail(_ path: String, side: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true,
                                        kCGImageSourceThumbnailMaxPixelSize: side]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Revision 2 is pinned so that distances stay comparable with the calibrated threshold.
    static func featurePrint(_ path: String) -> AnyObject? {
        guard let image = thumbnail(path, side: 512) else { return nil }
        let request = VNGenerateImageFeaturePrintRequest()
        request.revision = VNGenerateImageFeaturePrintRequestRevision2
        guard (try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])) != nil else { return nil }
        return request.results?.first
    }

    static func distance(_ first: AnyObject, _ second: AnyObject) -> Float? {
        guard let first = first as? VNFeaturePrintObservation, let second = second as? VNFeaturePrintObservation else { return nil }
        var apart: Float = 0
        guard (try? first.computeDistance(&apart, to: second)) != nil else { return nil }
        return apart
    }
}
