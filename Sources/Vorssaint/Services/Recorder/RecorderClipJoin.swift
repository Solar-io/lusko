// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AVFoundation
import CoreMedia

/// How clips of different shapes and rates share one video: each is scaled to fit
/// the first clip's frame, with bars where the shapes differ, at the faster rate.
enum RecorderClipJoin {

    /// The frame rate of a joined movie: the faster input, kept between 24 and
    /// 60, and 30 when neither input says what its rate is.
    static func frameRate(for rates: [Double]) -> Int {
        let fastest = rates.filter { $0.isFinite && $0 > 0 }.max() ?? 30
        return min(60, max(24, Int(fastest.rounded())))
    }

    /// Where a clip's picture sits in the joined frame: its own orientation,
    /// then scaled to fit and centred. A clip that already fills the frame is
    /// untouched apart from its orientation.
    static func fitTransform(for geometry: RecorderSupport.VideoGeometry,
                             into frame: CGSize) -> CGAffineTransform {
        guard geometry.size.width > 0, geometry.size.height > 0 else { return .identity }
        let scale = min(frame.width / geometry.size.width, frame.height / geometry.size.height)
        let translateX = (frame.width - geometry.size.width * scale) / 2
        let translateY = (frame.height - geometry.size.height * scale) / 2
        return geometry.transform
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: translateX, y: translateY))
    }
}
