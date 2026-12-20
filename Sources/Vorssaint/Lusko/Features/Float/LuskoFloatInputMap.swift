// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F v2 W6. Scroll forwarded to an idle float's real window without
// activating it (docs/lusko/WPF-FLOAT-V2.md §3.3, spike S10). Pure: where a
// point on the float lands in the source window, and whether forwarding is on.
//
// S10 (does an inactive app accept a PID-routed scroll?) has not been measured,
// so nothing is forwarded unless the float's own switch is on or the app is on
// the allow list, and the allow list ships empty.

import CoreGraphics

enum LuskoFloatInputMap {
    /// Bundle IDs measured to accept PID-routed scroll while inactive. EMPTY until
    /// spike S10 is run (Tools/lusko-wpf-live-check.sh prints how).
    static let defaultAllowList: Set<String> = []

    /// A float forwards scroll only when asked: its own switch, or an app that
    /// S10 proved.
    static func allowsScrollForwarding(bundleID: String, floatSwitchOn: Bool,
                                       allowList: Set<String> = defaultAllowList) -> Bool {
        floatSwitchOn || allowList.contains(bundleID)
    }

    /// A point in the panel (top-left origin, y down) as a point in the source
    /// window (same convention). The picture is aspect-fitted and centred, so a
    /// scaled float letterboxes; a point on the bars is nil. At scale 1 (a glued
    /// float is the window's size) this is the identity.
    static func sourcePoint(panelPoint: CGPoint, panelSize: CGSize, sourceSize: CGSize) -> CGPoint? {
        guard panelSize.width > 0, panelSize.height > 0, sourceSize.width > 0, sourceSize.height > 0
        else { return nil }
        let scale = min(panelSize.width / sourceSize.width, panelSize.height / sourceSize.height)
        let drawn = CGSize(width: sourceSize.width * scale, height: sourceSize.height * scale)
        let origin = CGPoint(x: (panelSize.width - drawn.width) / 2, y: (panelSize.height - drawn.height) / 2)
        let inside = CGRect(origin: origin, size: drawn)
        guard inside.contains(panelPoint) else { return nil }
        return CGPoint(x: (panelPoint.x - origin.x) / scale, y: (panelPoint.y - origin.y) / scale)
    }

    /// The scroll's destination in CG global top-left coordinates.
    static func globalPoint(panelPoint: CGPoint, panelSize: CGSize, sourceFrame: CGRect) -> CGPoint? {
        guard let local = sourcePoint(panelPoint: panelPoint, panelSize: panelSize, sourceSize: sourceFrame.size)
        else { return nil }
        return CGPoint(x: sourceFrame.minX + local.x, y: sourceFrame.minY + local.y)
    }
}
