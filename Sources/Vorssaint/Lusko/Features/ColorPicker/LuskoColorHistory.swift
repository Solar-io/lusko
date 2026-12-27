// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The colors picked so far, newest first, kept as sRGB "#RRGGBB" so the window
// can write each one in whatever copy format is set now. Foundation-only so the
// test binary drives it.

import Foundation

struct LuskoColorHistory {
    static let limit = 60

    var defaults: UserDefaults = .standard

    /// Stored entries that are still valid, newest first.
    var colors: [String] {
        (defaults.stringArray(forKey: DefaultsKey.colorPickerHistory) ?? []).filter { Self.components($0) != nil }
    }

    /// A color picked again moves to the front rather than appearing twice.
    func record(red: Double, green: Double, blue: Double) {
        let entry = Self.entry(red: red, green: green, blue: blue)
        save([entry] + colors.filter { $0 != entry })
    }

    func remove(_ entry: String) {
        save(colors.filter { $0 != entry })
    }

    func clear() {
        save([])
    }

    private func save(_ entries: [String]) {
        defaults.set(Array(entries.prefix(Self.limit)), forKey: DefaultsKey.colorPickerHistory)
    }

    static func entry(red: Double, green: Double, blue: Double) -> String {
        ColorValue.string(red: red, green: green, blue: blue, format: .hex, bareHex: false)
    }

    static func components(_ entry: String) -> (red: Double, green: Double, blue: Double)? {
        guard entry.count == 7, entry.hasPrefix("#"), let value = UInt32(entry.dropFirst(), radix: 16)
        else { return nil }
        return (Double(value >> 16 & 0xFF) / 255, Double(value >> 8 & 0xFF) / 255, Double(value & 0xFF) / 255)
    }

    /// The entry written in a copy format, as the window shows and copies it.
    static func value(_ entry: String, format: ColorCopyFormat, bareHex: Bool) -> String {
        guard let color = components(entry) else { return entry }
        return ColorValue.string(red: color.red, green: color.green, blue: color.blue,
                                 format: format, bareHex: bareHex)
    }
}

enum LuskoColorPickerStrings {
    static let history = "Past colors"
    static let empty = "Colors you pick are kept here."
    static let copyHint = "Click a color to copy it."
    static let copied = "Copied"
    static let remove = "Remove"
    static let clearAll = "Clear all"
    static let clearTitle = "Remove every saved color?"
}
