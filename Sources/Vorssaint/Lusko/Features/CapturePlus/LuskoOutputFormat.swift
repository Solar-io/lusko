// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G5. The output format setting (docs/lusko/WPG-SHOTTR.md matrix row
// O2, section 22): PNG or JPEG, a JPEG quality, and the file-name and decision
// rules around them.
//
// TEST-LINKED and PURE (Foundation only). Every rule here has a named test:
//
//   * QUALITY is clamped to 0.1...1.0; NaN and infinity fall back to the default.
//   * A FILE NAME'S EXTENSION decides how a file is encoded when it names an
//     image type we write (a Save As typed "x.jpg" is a JPEG); anything else is
//     encoded the way the setting says. `retarget` swaps ONLY the extension and
//     never touches the rest of the name.
//   * JPEG HAS NO ALPHA: a picture with transparency is flattened over white,
//     never over black (what a bare ImageIO write produces).

import Foundation

enum LuskoOutputFormat: String, CaseIterable, Sendable {
    case png
    case jpeg

    static let defaultFormat = LuskoOutputFormat.png
    static let defaultQuality = 0.85
    static let minimumQuality = 0.1
    static let maximumQuality = 1.0

    /// The extension written for this format. JPEG is "jpg": the shorter one is
    /// what macOS itself and most web tools write.
    var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        }
    }

    /// The uniform type identifier ImageIO writes.
    var typeIdentifier: String {
        switch self {
        case .png: return "public.png"
        case .jpeg: return "public.jpeg"
        }
    }

    /// The format a file extension names, or nil for one Lusko does not write.
    /// Case-insensitive; "jpeg" and "jpg" are both JPEG.
    init?(fileExtension: String) {
        switch fileExtension.lowercased() {
        case "png": self = .png
        case "jpg", "jpeg": self = .jpeg
        default: return nil
        }
    }

    /// Quality is a fraction. Out of range is clamped; a number that is not a
    /// number (NaN) or is infinite is the default, never a crash or a 0.
    static func clampedQuality(_ value: Double) -> Double {
        guard value.isFinite else { return defaultQuality }
        return min(max(value, minimumQuality), maximumQuality)
    }

    /// How a file called `fileName` is encoded: by its extension if that names a
    /// format we write, otherwise by the `configured` setting.
    static func format(forFileName fileName: String, configured: LuskoOutputFormat) -> LuskoOutputFormat {
        let ext = (fileName as NSString).pathExtension
        return LuskoOutputFormat(fileExtension: ext) ?? configured
    }

    /// `fileName` with its image extension replaced by `format`'s. Only a
    /// recognised image extension is replaced ("shot.final" keeps ".final" and
    /// gains one); the stem is never altered, so a name that was already one
    /// safe component stays one.
    static func retarget(fileName: String, to format: LuskoOutputFormat) -> String {
        let ext = (fileName as NSString).pathExtension
        let stem = LuskoOutputFormat(fileExtension: ext) != nil
            ? (fileName as NSString).deletingPathExtension
            : fileName
        guard !stem.isEmpty else { return fileName }
        return stem + "." + format.fileExtension
    }

    /// True when the data is a PNG (the 8-byte signature). Used before a PNG is
    /// transcoded, so a non-PNG is never fed to the transcoder.
    static func isPNG(_ data: Data) -> Bool {
        data.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    }
}

/// Whether a JPEG write must first flatten the picture. JPEG cannot carry
/// transparency, and ImageIO fills it with black.
enum LuskoJPEGFlatten {
    /// `alphaInfoRawValue` is `CGImageAlphaInfo.rawValue`: 0 none, 1 premultipliedLast,
    /// 2 premultipliedFirst, 3 last, 4 first, 5 noneSkipLast, 6 noneSkipFirst, 7 alphaOnly.
    static func needsFlatten(alphaInfoRawValue: UInt32) -> Bool {
        switch alphaInfoRawValue {
        case 0, 5, 6: return false      // no alpha channel is stored
        default: return true            // an alpha channel exists, so it may be used
        }
    }
}

/// The three Capture+ output settings, as read from the config.
struct LuskoOutputSettings: Equatable, Sendable {
    var format = LuskoOutputFormat.defaultFormat
    var jpegQuality = LuskoOutputFormat.defaultQuality
    /// OCR text with its line breaks removed (matrix T2).
    var ocrJoinLines = false
}
