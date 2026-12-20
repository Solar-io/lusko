// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F. What the panel's SwiftUI overlay observes (APP-ONLY).

import AppKit
import Combine

@MainActor
final class LuskoFloatModel: ObservableObject {
    @Published var state: LuskoFloatState = .resolving
    @Published var appName = ""
    @Published var windowTitle = ""
    @Published var icon: NSImage?
    @Published var frozenAt: Date?
    @Published var hovering = false
    /// A one-line message that is not a state, such as a refresh that failed.
    @Published var notice: String?
    @Published var canRaise = true
    /// V2: the user is inside the real window; the float is a see-through shell.
    @Published var engaged = false
    /// V2: a click on the float would hand it to the real window.
    @Published var canEngage = false
    /// V2: a standing limit worth naming (full screen, a window that will not
    /// move or resize). Unlike `notice` it is not transient.
    @Published var glueNote: String?

    /// Frames of the overlay's buttons, overlay space (top-left origin). Plain
    /// storage, not published: the root view reads it at hit-test time.
    var buttonFrames: [CGRect] = []

    var onGrant: () -> Void = {}
    var onRepick: () -> Void = {}
    var onClose: () -> Void = {}
    var onRaise: () -> Void = {}

    /// States whose overlay carries buttons. While one is showing, the overlay
    /// takes the clicks; otherwise the panel does, so a drag moves the float.
    var overlayNeedsClicks: Bool {
        switch state {
        case .permissionRequired, .sourceGone, .sourceMinimized, .unresolved: return true
        default: return false
        }
    }
}
