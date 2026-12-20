// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Renamer: turns the list Finder's selection script returns into paths. Foundation-only so the test binary
// drives it. Each list element is one POSIX path and stays one element, whatever characters the name holds
// (a newline included); nothing is joined into a string and split again.

import Foundation

enum LuskoRenamerFinderList {
    static func paths(from descriptor: NSAppleEventDescriptor) -> [String] {
        guard descriptor.numberOfItems > 0 else { return [] }
        return (1...descriptor.numberOfItems).compactMap { descriptor.atIndex($0)?.stringValue }
    }
}
