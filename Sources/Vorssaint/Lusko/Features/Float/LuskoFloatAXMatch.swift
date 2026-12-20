// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F v2 W2. Which Accessibility window is the float's source
// (docs/lusko/WPF-FLOAT-V2.md §4, T4). Matching by title alone picks the wrong
// window when an app has several with the same title. The window ID cannot be
// read through public AX API (`_AXUIElementGetWindow` is private), so the match
// is by frame, with the title as a tie-break. Pure.

import CoreGraphics

enum LuskoFloatAXMatch {
    /// Frames this close (points, every edge of position and size) are the same window.
    static let frameTolerance: CGFloat = 2

    struct Candidate: Equatable {
        /// The AX window's frame in CG top-left global coordinates, if readable.
        var frame: CGRect?
        var title: String?
    }

    /// The index of the candidate that is the source window, or nil when there is
    /// no safe answer.
    /// 1. Candidates whose frame equals `frame`. One -> it. Several -> the first
    ///    whose title equals `title`; none of them -> nil, because guessing
    ///    between identical frames would act on the wrong window.
    /// 2. No frame matches (the window moved since `frame` was read, or AX could
    ///    not report frames): a UNIQUE title match, otherwise nil.
    static func pick(frame: CGRect?, title: String, candidates: [Candidate]) -> Int? {
        if let frame {
            let byFrame = candidates.indices.filter { index in
                guard let candidateFrame = candidates[index].frame else { return false }
                return isSame(candidateFrame, frame)
            }
            if byFrame.count == 1 { return byFrame[0] }
            if byFrame.count > 1 { return byFrame.first { candidates[$0].title == title } }
        }
        let byTitle = candidates.indices.filter { candidates[$0].title == title }
        return byTitle.count == 1 ? byTitle[0] : nil
    }

    static func isSame(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= frameTolerance && abs(a.minY - b.minY) <= frameTolerance
            && abs(a.width - b.width) <= frameTolerance && abs(a.height - b.height) <= frameTolerance
    }
}
