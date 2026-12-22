// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The decisions behind the video tools for an opened file: what a saved copy is called, and which part the scissors pick.
// TEST-LINKED and PURE.

import Foundation

enum LuskoVideoEditPlan {

    // MARK: The copy

    /// "Beach.mov" is saved as "Beach edited.mp4", then "Beach edited 2.mp4", the way Edit File names pictures. Never a
    /// name that `isTaken`, so nothing is written over.
    static func copy(of originalName: String, in folder: URL, word: String, fileExtension: String,
                     isTaken: (URL) -> Bool) -> URL {
        var number = 1
        while true {
            let target = folder.appendingPathComponent(
                LuskoEditFilePlan.copyName(of: originalName, word: word, fileExtension: fileExtension, number: number))
            if !isTaken(target) { return target }
            number += 1
        }
    }

    /// Where the copy goes. A video opened by Edit File follows that tool's own setting, as its pictures do; anything else,
    /// or a folder nothing can be written to, goes where recordings go.
    static func folder(for originalName: String?, from originalFolder: URL?, options: LuskoEditFileOptions, otherwise usual: URL,
                       isWritable: (URL) -> Bool) -> URL {
        guard let originalName, let originalFolder else { return usual }
        let folder = options.destination(for: originalFolder.appendingPathComponent(originalName))
        return isWritable(folder) ? folder : usual
    }

    // MARK: The part to cut out

    /// The part picked first: a fifth of what is kept, around the playhead. With the playhead still at either end there is
    /// no moment to go by, so it is the middle.
    static func firstCut(playhead: Double, kept: ClosedRange<Double>) -> ClosedRange<Double> {
        let span = kept.upperBound - kept.lowerBound
        let length = span / 5
        let atAnEnd = playhead <= kept.lowerBound + 0.05 || playhead >= kept.upperBound - 0.05
        let middle = atAnEnd ? kept.lowerBound + span / 2 : playhead
        return sliding(kept.lowerBound...(kept.lowerBound + length), to: middle - length / 2, inside: kept)
    }

    /// One end moved. It stops `shortest` before the other end instead of passing it.
    static func moving(_ edge: RecorderTimeline.Edge, of cut: ClosedRange<Double>, to seconds: Double,
                       shortest: Double, inside kept: ClosedRange<Double>) -> ClosedRange<Double> {
        switch edge {
        case .start:
            let lower = max(kept.lowerBound, min(seconds, cut.upperBound - shortest))
            return min(lower, cut.upperBound)...cut.upperBound
        case .end:
            let upper = min(kept.upperBound, max(seconds, cut.lowerBound + shortest))
            return cut.lowerBound...max(upper, cut.lowerBound)
        }
    }

    /// The whole part moved, as long as it was.
    static func sliding(_ cut: ClosedRange<Double>, to start: Double,
                        inside kept: ClosedRange<Double>) -> ClosedRange<Double> {
        let length = cut.upperBound - cut.lowerBound
        let lower = max(kept.lowerBound, min(start, kept.upperBound - length))
        return lower...(lower + length)
    }
}
