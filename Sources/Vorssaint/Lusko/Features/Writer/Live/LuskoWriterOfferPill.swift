// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike RW3, decision 9. APP-ONLY. The pill that shows a pending rewrite offer. It is the design's offer state of the Strike HUD
// (docs/design/STRIKE_UPDATE_VISUALS.md sections 2.1 and 3.2): the dark pill with a dashed red glyph, the rewritten sentence as the
// title (cut with an ellipsis) and "<accept key> to accept · keep typing to dismiss" as the detail, 10 pt under the sentence and
// starting at its first letter. It never takes focus (a non-activating panel that ignores the mouse), and falls back to the bottom
// centre of the screen the mouse is on. The sentence is held only while the pill is on screen.

import AppKit

@MainActor
final class LuskoWriterOfferPill {
    private let hud = LuskoWriterStrikeHUD()

    /// `axRect` is the sentence's last glyph as Accessibility reports it (top-left origin), `startAX` its first glyph; either may be nil.
    func show(preview: String, keyName: String, axRect: CGRect?, startAX: CGRect? = nil) {
        let content = LuskoWriterHUDContent(glyph: .offer, title: preview, detail: LuskoWriterStrings.hudOfferDetail(key: keyName),
                                            seconds: LuskoWriterOfferBook.lifetime)
        hud.show(content, anchorAX: LuskoWriterHUDSpec.offerAnchor(first: startAX, last: axRect))
    }

    func hide() { hud.hide() }
}
