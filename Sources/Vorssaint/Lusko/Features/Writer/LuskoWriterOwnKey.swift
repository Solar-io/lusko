// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike engine/input reliability (STRIKE_INPUT_LAYER_REVIEW.md section 4, last bullet): which keys are Strike's own. PURE and TEST-LINKED.
//
// Upstream stamps its own synthetic keys with ONE constant marker (`OwnKeyEvent.textSnippetMarker`), shared by every copy of the app. Two
// copies running at once (the release app and a developer build, say) therefore took each other's posted keys for their own: the replay
// waited for keys that were not coming, and the shadow treated a stranger's typing as expected. Strike's own replayed keys now carry a
// marker that is that constant mixed with a per-launch nonce, so a key is "ours" only when:
//
//   * its marker is OUR marker (the replayer), or
//   * the window server says this process posted it, or
//   * it carries the old shared marker while Strike is posting right now (keys typed through the upstream snippet typist, which cannot be
//     re-stamped without editing upstream; the "right now" window keeps another copy's keys out except when both post at once).
//
// A key with the shared marker and no post in progress is somebody else's.

import Foundation

enum LuskoWriterOwnKey {
    /// The constant every copy shares (`OwnKeyEvent.textSnippetMarker`, restated: this file is Foundation-only).
    enum Marker { static let shared: Int64 = 0x564F5253 }

    /// A per-launch value that is never zero.
    static func makeNonce() -> Int64 {
        var value: Int64 = 0
        while value == 0 { value = Int64.random(in: 1...Int64(Int32.max)) << 8 }
        return value
    }

    static func marker(nonce: Int64) -> Int64 { Marker.shared ^ nonce }

    static func isOurs(sourceProcessID: Int64, userData: Int64, ownProcessID: Int64, ownMarker: Int64, selfPosting: Bool) -> Bool {
        if userData == ownMarker { return true }
        if sourceProcessID == ownProcessID { return true }
        return userData == Marker.shared && selfPosting
    }
}
