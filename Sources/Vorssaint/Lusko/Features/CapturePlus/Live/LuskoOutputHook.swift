// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G5. The seams upstream's save paths call so a Save, Save As,
// quick save and pinned-picture save honour the output format
// (docs/lusko/WPG-SHOTTR.md section 22, matrix row O2). APP-ONLY.
//
// Each upstream call site is one marked line. They share the same shape:
//
//   * `retargeted(_:)`   - the name `saveDestination` picked ends in the chosen
//                          extension, before uniqueness is checked.
//   * `write(_:to:scale:)` - upstream encodes PNG as it always did; when the file
//                          being written is a JPEG (by its extension) the PNG
//                          bytes are re-encoded, otherwise they are written
//                          untouched, byte for byte as before.
//   * `configure(savePanel:)` - the Save As panel offers both types and the
//                          suggested name carries the chosen extension.
//
// While Capture+ is NOT installed every function is the identity: nothing about
// upstream's behaviour changes.

import AppKit
import UniformTypeIdentifiers

enum LuskoOutputHook {
    /// The settings in force, or nil while Capture+ is uninstalled.
    private static func active() -> LuskoOutputSettings? {
        MainActor.assumeIsolated {
            let service = LuskoCapturePlusService.shared
            return service.isInstalled ? service.config.output : nil
        }
    }

    /// `saveDestination`'s (name, consumed number), with the extension swapped.
    static func retargeted(_ pair: (name: String, consumedNumber: Int?)) -> (name: String, consumedNumber: Int?) {
        guard let settings = active() else { return pair }
        return (LuskoOutputFormat.retarget(fileName: pair.name, to: settings.format), pair.consumedNumber)
    }

    /// Writes `data` (upstream's PNG bytes) to `url`, as a JPEG when `url` says
    /// so. A failed or impossible conversion writes the original bytes: the
    /// file may then be a PNG with a .jpg name, which every viewer opens, never
    /// a lost capture.
    static func write(_ data: Data, to url: URL, scale: CGFloat) throws {
        var output = data
        if let settings = active(),
           LuskoOutputFormat.format(forFileName: url.lastPathComponent, configured: settings.format) == .jpeg,
           let converted = LuskoImageEncoder.transcode(png: data, to: .jpeg, scale: scale,
                                                       quality: settings.jpegQuality) {
            output = converted
        }
        try output.write(to: url, options: .atomic)
    }

    /// Save As: both formats on offer, the configured one first, and the
    /// suggested name carrying its extension.
    static func configure(savePanel panel: NSSavePanel) {
        guard let settings = active() else { return }
        let first: UTType = settings.format == .jpeg ? .jpeg : .png
        let second: UTType = settings.format == .jpeg ? .png : .jpeg
        panel.allowedContentTypes = [first, second]
        panel.nameFieldStringValue = LuskoOutputFormat.retarget(fileName: panel.nameFieldStringValue,
                                                                to: settings.format)
    }
}
