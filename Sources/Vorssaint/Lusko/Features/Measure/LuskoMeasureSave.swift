// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-J, slice M4: what "save the measurement as an image" decides (docs/lusko/MEASURE.md
// §2 row 16). TEST-LINKED: no AppKit. The pixels are drawn by `Surface/LuskoMeasureExport`;
// which marks go in, how far the crop reaches, how big the file is, what it is called and
// whether Capture+ can take it are all decided here.

import CoreGraphics
import Foundation

/// Where an exported image goes.
enum LuskoMeasureSaveAction: Equatable {
    /// A PNG in the screenshot save folder (the Desktop when none is set).
    case file
    /// The pasteboard, as an image.
    case clipboard
    /// A Capture+ destination, when Capture+ is installed.
    case send

    /// Measure's own keys: S saves, I copies the image, T sends. (Option-S is the
    /// vertical guide, so only the plain letters come here.)
    init?(key characters: String) {
        switch characters.lowercased() {
        case "s": self = .file
        case "i": self = .clipboard
        case "t": self = .send
        default: return nil
        }
    }
}

enum LuskoMeasureSave {
    static let defaultPadding = 40
    static let maxPadding = 200

    static func clampedPadding(_ points: Int) -> Int { min(max(points, 0), maxPadding) }

    /// The pixels a mark covers on its display. A guide spans the whole display and
    /// does not decide the crop, so it has none.
    static func extent(of mark: LuskoMeasureMark) -> LuskoPixelRect? {
        switch mark.kind {
        case .run(let m):
            return LuskoPixelRect(x: m.left.stop, y: m.up.stop, width: m.horizontalLength, height: m.verticalLength)
        case .area(let r), .object(let r):
            return r
        case .guide:
            return nil
        }
    }

    /// The display to export and the marks drawn on it: the measurement on screen
    /// wins, else the pointer's display when something is held there, else the
    /// display of the last held mark. The marks are everything held on that display
    /// plus the measurement on screen (once, when it is also held). nil with nothing
    /// to draw.
    static func marksToExport(held: [LuskoMeasureMark], current: LuskoMeasureMark?,
                              pointerDisplay: UInt32?) -> (displayID: UInt32, marks: [LuskoMeasureMark])? {
        let displayID: UInt32
        if let current {
            displayID = current.displayID
        } else if let pointerDisplay, held.contains(where: { $0.displayID == pointerDisplay }) {
            displayID = pointerDisplay
        } else if let last = held.last {
            displayID = last.displayID
        } else {
            return nil
        }
        var marks = held.filter { $0.displayID == displayID }
        if let current, !marks.contains(current) { marks.append(current) }
        return marks.isEmpty ? nil : (displayID, marks)
    }

    /// The crop and the file's size.
    struct Plan: Equatable {
        /// Pixels of the display's capture, origin top-left.
        let crop: LuskoPixelRect
        let outputWidth: Int
        let outputHeight: Int
        /// Pixels per point in the file, for its stored resolution.
        let outputScale: Double
    }

    /// The union of the marks plus `padding` points on every side, kept on the capture.
    /// Guides alone (or no extent at all) export the whole display. With `oneX` a
    /// Retina crop is downscaled to one pixel per point.
    static func plan(marks: [LuskoMeasureMark], display: LuskoMeasureDisplay,
                     padding: Int, oneX: Bool) -> Plan? {
        guard display.pixelWidth > 0, display.pixelHeight > 0, display.scale > 0 else { return nil }
        let rects = marks.compactMap(extent(of:))
        var crop = LuskoPixelRect(x: 0, y: 0, width: display.pixelWidth, height: display.pixelHeight)
        if let first = rects.first {
            var minX = first.x, minY = first.y, maxX = first.x + first.width, maxY = first.y + first.height
            for r in rects.dropFirst() {
                minX = min(minX, r.x); minY = min(minY, r.y)
                maxX = max(maxX, r.x + r.width); maxY = max(maxY, r.y + r.height)
            }
            let pad = Int((Double(clampedPadding(padding)) * display.scale).rounded())
            minX = max(0, minX - pad); minY = max(0, minY - pad)
            maxX = min(display.pixelWidth, maxX + pad); maxY = min(display.pixelHeight, maxY + pad)
            guard maxX > minX, maxY > minY else { return nil }
            crop = LuskoPixelRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        }
        guard oneX, display.scale > 1 else {
            return Plan(crop: crop, outputWidth: crop.width, outputHeight: crop.height, outputScale: display.scale)
        }
        return Plan(crop: crop,
                    outputWidth: max(1, Int((Double(crop.width) / display.scale).rounded())),
                    outputHeight: max(1, Int((Double(crop.height) / display.scale).rounded())),
                    outputScale: 1)
    }

    /// `Measure 2026-10-18 at 14.03.22.png`, with ` 2`, ` 3`... before the extension
    /// while `exists` says the name is taken.
    static func fileName(date: Date, calendar: Calendar = .current, exists: (String) -> Bool) -> String {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let stem = LuskoMeasureStrings.fileNamePrefix + " " + String(format: "%04d-%02d-%02d at %02d.%02d.%02d",
                          c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
        var name = stem + ".png"
        var n = 2
        while exists(name), n < 10_000 {
            name = "\(stem) \(n).png"
            n += 1
        }
        return name
    }

    /// What T does: Capture+ must be installed and have somewhere to send.
    enum SendDecision: Equatable {
        case send
        case notInstalled
        case noDestination
    }

    static func sendDecision(capturePlusInstalled: Bool, destinationCount: Int) -> SendDecision {
        guard capturePlusInstalled else { return .notInstalled }
        return destinationCount > 0 ? .send : .noDestination
    }
}
