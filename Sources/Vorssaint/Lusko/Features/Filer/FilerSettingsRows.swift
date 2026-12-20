// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The numbers on Filer's settings page (docs/lusko/WPN-FILER-REBUILD.md Slice 5A, §0.2: "every number and every sentence here is the person's to change"). PURE and TEST-LINKED: Foundation only.
// One table, so a number on the page, its label and the setting it writes cannot drift apart.

import Foundation

/// A number under the sync server or Library, typed. Its range is what the setting can really hold.
struct FilerSettingNumber<Value>: Identifiable {
    var id: String
    var label: String
    var help: String
    var range: ClosedRange<Int>
    var get: (Value) -> Int
    var set: (inout Value, Int) -> Void

    func apply(_ number: Int, to value: inout Value) { set(&value, min(max(number, range.lowerBound), range.upperBound)) }
}

extension FilerSyncSettings {
    private typealias Number = FilerSettingNumber<FilerSyncSettings>

    private static func int(_ id: String, _ label: String, _ help: String, _ range: ClosedRange<Int>, _ path: WritableKeyPath<FilerSyncSettings, Int>) -> FilerSettingNumber<FilerSyncSettings> {
        FilerSettingNumber(id: id, label: label, help: help, range: range, get: { $0[keyPath: path] }, set: { $0[keyPath: path] = $1 })
    }

    static let numbers: [FilerSettingNumber<FilerSyncSettings>] = [
        int("textCharacters", "Text per file, characters", "How much of one file's text the Write step is given.", 1_000...4_000_000, \.textCharacters),
        int("picturesPerNote", "Pictures per note", "Pictures the Write step is shown for one note.", 0...100, \.picturesPerNote),
        int("pictureSide", "Longest picture side", "Pixels, for the pictures the Write step is shown.", 256...4_096, \.pictureSide),
        int("candidateFrames", "Frames to choose from", "Frames of a video the Write step may choose from.", 0...500, \.candidateFrames),
        int("framesPerNote", "Frames kept in a note", "Frames of a video a note may keep.", 0...100, \.framesPerNote),
        int("frameProbes", "Moments compared", "Moments of a video compared to find where the picture changes.", 2...5_000, \.frameProbes),
        FilerSettingNumber(id: "attachmentMB", label: "Attachment limit, MB", help: "the sync server's own limit on one attachment. A picture over it is resized; anything else is left out and named.", range: 1...4_096,
                           get: { Int($0.attachmentLimitBytes / 1_048_576) }, set: { $0.attachmentLimitBytes = Int64($1) * 1_048_576 }),
        FilerSettingNumber(id: "timeout", label: "Timeout, s", help: "How long one call to the sync server may take.", range: 5...1_800, get: { Int($0.timeout) }, set: { $0.timeout = TimeInterval($1) }),
    ]

    /// `heldBackWords`, one per line in a text box. Empty lines go; an empty box is an empty list, which holds nothing back.
    static func words(from text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

extension FilerLibrarySettings {
    static let numbers: [FilerSettingNumber<FilerLibrarySettings>] = [
        FilerSettingNumber(id: "whyFiles", label: "Results explained", help: "How many of the top results are asked about.", range: 1...50, get: { $0.whyFiles }, set: { $0.whyFiles = $1 }),
        FilerSettingNumber(id: "whyCharacters", label: "Description sent, characters", help: "How much of each description goes with the search.", range: 100...16_000, get: { $0.whyCharacters }, set: { $0.whyCharacters = $1 }),
        FilerSettingNumber(id: "whyTimeout", label: "Timeout, s", help: "How long to wait before leaving the matched words in place.", range: 5...600, get: { Int($0.whyTimeout) }, set: { $0.whyTimeout = TimeInterval($1) }),
    ]
}
