// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-J, slice M4: draws the measurement into a picture (docs/lusko/MEASURE.md §2 row 16).
// APP-ONLY (`Surface/` is outside the test glob). What goes in, the crop and the size are
// decided by the pure `LuskoMeasureSave`; this file only paints that plan.
//
// The marks are drawn by the SAME view that draws them on screen, handed a CGContext, so
// a saved image cannot disagree with what the overlay showed.

import AppKit

@MainActor
enum LuskoMeasureExport {
    /// `source` cropped to the plan, with `render` drawn over it at the file's own scale.
    /// nil if the picture cannot be made (a crop off the capture, no memory).
    static func image(plan: LuskoMeasureSave.Plan, source: CGImage,
                      display: LuskoMeasureDisplay, render: LuskoMeasureRender) -> CGImage? {
        guard display.scale > 0,
              let cropped = source.cropping(to: CGRect(x: plan.crop.x, y: plan.crop.y,
                                                       width: plan.crop.width, height: plan.crop.height)),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: plan.outputWidth, height: plan.outputHeight,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: plan.outputWidth, height: plan.outputHeight))

        // File pixels per display point: the display's scale, or about 1 when downscaled.
        let k = Double(plan.outputWidth) / (Double(plan.crop.width) / display.scale)
        let view = LuskoMeasureView(frame: CGRect(origin: .zero, size: display.frame.size), display: display)
        view.exportScale = CGFloat(k)
        var drawn = render
        drawn.showBadges = false
        drawn.pill = nil
        drawn.banner = nil
        view.render = drawn

        // The view is flipped points with the origin at the display's top-left; the bitmap's
        // origin is bottom-left. Flip, scale to the file, and shift so the crop starts at (0, 0).
        context.saveGState()
        context.translateBy(x: 0, y: CGFloat(plan.outputHeight))
        context.scaleBy(x: CGFloat(k), y: -CGFloat(k))
        context.translateBy(x: -CGFloat(Double(plan.crop.x) / display.scale),
                            y: -CGFloat(Double(plan.crop.y) / display.scale))
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        view.draw(view.bounds)
        NSGraphicsContext.current = previous
        context.restoreGState()
        return context.makeImage()
    }

    /// The PNG in the screenshot save folder (the Desktop when none is set). The file keeps
    /// its stored resolution, so a 2x image opens at its point size.
    static func writePNG(_ image: CGImage, scale: Double, date: Date = Date()) -> URL? {
        guard let data = LuskoImageEncoder.data(from: image, scale: CGFloat(scale), format: .png) else { return nil }
        let manager = FileManager.default
        var folder = manager.urls(for: .desktopDirectory, in: .userDomainMask).first ?? manager.homeDirectoryForCurrentUser
        let stored = ((UserDefaults.standard.string(forKey: DefaultsKey.screenshotSaveFolder) ?? "") as NSString)
            .expandingTildeInPath
        var isDirectory: ObjCBool = false
        if !stored.isEmpty, manager.fileExists(atPath: stored, isDirectory: &isDirectory), isDirectory.boolValue {
            folder = URL(fileURLWithPath: stored)
        }
        let name = LuskoMeasureSave.fileName(date: date) { manager.fileExists(atPath: folder.appendingPathComponent($0).path) }
        let url = folder.appendingPathComponent(name)
        do {
            try data.write(to: url, options: .withoutOverwriting)
            return url
        } catch {
            return nil
        }
    }

    static func copyToPasteboard(_ image: CGImage, scale: Double) {
        let size = NSSize(width: Double(image.width) / scale, height: Double(image.height) / scale)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([NSImage(cgImage: image, size: size)])
    }
}
