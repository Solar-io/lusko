// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Continue later. When a copy with marks is saved, the picture without them and the marks are kept on this Mac, filed
// under what the copy's bytes are, so opening that very copy can offer them again under any name. Nothing about it goes
// into the copy. A copy with something blurred or covered up is never kept, so that stays hidden. The folder is left out of
// backups. The room is limited and the oldest goes first. TEST-LINKED; the folder is given.

import CryptoKit
import Foundation
import ImageIO

struct LuskoEditFileHistory {
    static let budget: Int64 = 1_000_000_000

    let root: URL
    var budget = LuskoEditFileHistory.budget

    static var standard: LuskoEditFileHistory {
        LuskoEditFileHistory(root: LuskoConfigPaths.containerURL.appendingPathComponent("edit-file/saved-edits", isDirectory: true))
    }

    /// What a saved copy is known by: its content, so renaming or moving it changes nothing.
    static func key(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// A picture without its marks, and the marks on it.
    struct Kept {
        let picture: CGImage
        let marks: [ScreenshotSupport.Annotation]
        /// Pixels per point of the marks.
        let scale: CGFloat
    }

    /// Marks that hide what is under them. The picture without them would show it again.
    static func hides(_ marks: [ScreenshotSupport.Annotation]) -> Bool {
        marks.contains { $0.tool == .pixelate || $0.tool == .redact }
    }

    /// Keeps `kept` under `key`. It lands whole or not at all. False when it cannot be written, alone is over the budget, or
    /// hides something; what hides something also leaves nothing behind under `key`.
    @discardableResult
    func keep(_ kept: Kept, for key: String, now: Date = Date()) -> Bool {
        let files = FileManager.default
        guard !Self.hides(kept.marks) else {
            try? files.removeItem(at: folder(key))
            return false
        }
        let working = root.appendingPathComponent(".\(UUID().uuidString)", isDirectory: true)
        defer { try? files.removeItem(at: working) }
        do {
            try files.createDirectory(at: working, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            // Time Machine and the like would hold on to the pictures after they are forgotten here.
            var folderOnDisk = root
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folderOnDisk.setResourceValues(values)
            var assets: [ObjectIdentifier: Int] = [:]
            var saved: [Mark] = []
            for mark in kept.marks {
                var asset: Int?
                if let held = mark.imageAsset {
                    let id = ObjectIdentifier(held)
                    if assets[id] == nil {
                        assets[id] = assets.count
                        try Self.write(held.image, to: working.appendingPathComponent("image-\(assets.count - 1).png"))
                    }
                    asset = assets[id]
                }
                saved.append(Mark(mark, image: asset))
            }
            try Self.write(kept.picture, to: working.appendingPathComponent("picture.png"))
            try JSONEncoder().encode(File(scale: Double(kept.scale), marks: saved))
                .write(to: working.appendingPathComponent("marks.json"))
            guard Self.size(of: working) <= budget else { return false }
            let target = folder(key)
            try? files.removeItem(at: target)
            try files.moveItem(at: working, to: target)
            try files.setAttributes([.modificationDate: now], ofItemAtPath: target.path)
        } catch {
            return false
        }
        trim()
        return true
    }

    func holds(_ key: String) -> Bool {
        FileManager.default.fileExists(atPath: folder(key).appendingPathComponent("marks.json").path)
    }

    func kept(for key: String, now: Date = Date()) -> Kept? {
        let folder = folder(key)
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("marks.json")),
              let file = try? JSONDecoder().decode(File.self, from: data), file.scale > 0,
              let picture = Self.image(folder.appendingPathComponent("picture.png")) else { return nil }
        var assets: [Int: ScreenshotSupport.ImageAsset] = [:]
        var marks: [ScreenshotSupport.Annotation] = []
        for saved in file.marks {
            var asset: ScreenshotSupport.ImageAsset?
            if let number = saved.image {
                if assets[number] == nil {
                    assets[number] = Self.image(folder.appendingPathComponent("image-\(number).png"))
                        .map { ScreenshotSupport.ImageAsset(image: $0) }
                }
                guard let found = assets[number] else { return nil }
                asset = found
            }
            guard let mark = saved.mark(asset) else { return nil }
            marks.append(mark)
        }
        // Used again, so it is no longer the oldest.
        try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: folder.path)
        return Kept(picture: picture, marks: marks, scale: CGFloat(file.scale))
    }

    func forgetAll() {
        try? FileManager.default.removeItem(at: root)
    }

    /// Drops the longest unused until what is left fits.
    func trim() {
        let files = FileManager.default
        let entries = (try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey],
                                                      options: [.skipsHiddenFiles])) ?? []
        var total: Int64 = 0
        for entry in entries.sorted(by: { Self.date($0) > Self.date($1) }) {
            total += Self.size(of: entry)
            if total > budget { try? files.removeItem(at: entry) }
        }
    }

    private func folder(_ key: String) -> URL { root.appendingPathComponent(key, isDirectory: true) }

    private static func date(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    private static func size(of folder: URL) -> Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    static func write(_ image: CGImage, to url: URL) throws {
        guard let data = LuskoEditFilePicture.data(image, as: .png, quality: 1, dpi: nil) else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func image(_ url: URL) -> CGImage? {
        CGImageSourceCreateWithURL(url as CFURL, nil).flatMap {
            CGImageSourceCreateImageAtIndex($0, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }
    }

    // MARK: The file

    private struct File: Codable {
        let scale: Double
        let marks: [Mark]
    }

    private struct Mark: Codable {
        let tool: String
        let rect: CGRect
        let points: [CGPoint]
        let text: String
        let color: String
        let stroke: String
        let textSize: Int
        let blurLevel: Int
        let blurStyle: String
        let blurTextOnly: Bool
        let arrowStyle: String
        let scribbleSeed: UInt64
        let number: Int
        let reference: CGSize?
        let fillColor: String?
        let fillOpacity: Double
        let look: LuskoMarkLook?
        /// Which of the pictures laid on top this is.
        let image: Int?

        init(_ mark: ScreenshotSupport.Annotation, image: Int?) {
            (tool, rect, points, text) = (mark.tool.rawValue, mark.rect, mark.points, mark.text)
            (color, stroke, textSize) = (mark.color.rawValue, mark.stroke.rawValue, mark.textSize)
            (blurLevel, blurStyle, blurTextOnly) = (mark.blurLevel, mark.blurStyle.rawValue, mark.blurTextOnly)
            (arrowStyle, scribbleSeed, number) = (mark.arrowStyle.rawValue, mark.scribbleSeed, mark.number)
            (reference, fillColor, fillOpacity) = (mark.renderReferenceSize, mark.fillColor?.rawValue, mark.fillOpacity)
            (look, self.image) = (mark.look, image)
        }

        func mark(_ asset: ScreenshotSupport.ImageAsset?) -> ScreenshotSupport.Annotation? {
            guard let tool = ScreenshotSupport.Tool(rawValue: tool),
                  let color = ScreenshotSupport.ColorID(rawValue: color),
                  let stroke = ScreenshotSupport.StrokeID(rawValue: stroke),
                  let blurStyle = ScreenshotSupport.BlurStyleID(rawValue: blurStyle),
                  let arrowStyle = ScreenshotSupport.ArrowStyleID(rawValue: arrowStyle) else { return nil }
            return ScreenshotSupport.Annotation(
                tool: tool, rect: rect, points: points, text: text, color: color, stroke: stroke, textSize: textSize,
                blurLevel: blurLevel, blurStyle: blurStyle, blurTextOnly: blurTextOnly, arrowStyle: arrowStyle,
                scribbleSeed: scribbleSeed, number: number, imageAsset: asset, renderReferenceSize: reference,
                fillColor: fillColor.flatMap(ScreenshotSupport.ColorID.init(rawValue:)), fillOpacity: fillOpacity, look: look)
        }
    }
}
