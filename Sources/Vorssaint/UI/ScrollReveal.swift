// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import SwiftUI

/// Animation for a `ScrollViewProxy.scrollTo` reveal. macOS 27 drops an
/// animated scroll that travels far along a list or strip (for example a wrap
/// from the last item to the first), leaving the selection off screen, so
/// there the reveal is immediate. Wrap every animated `scrollTo` in this.
func scrollRevealAnimation(_ animation: Animation?) -> Animation? {
    if #available(macOS 27, *) { return nil }
    return animation
}
