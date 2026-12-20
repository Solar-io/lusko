// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Which characters never belong in a name (docs/lusko/WPN-FILER-REBUILD.md §4.1). PURE, TEST-LINKED. The rest of Organizer's name rules (the template
// renderer's tidy, subfolder levels, field values) went with the validator and the templates in Slice 12; Filer's own checks are
// `FilerNameCheck` and `FilerRelativePath`.

import Foundation

enum LuskoOrganizerNames {
    /// Characters that never belong in a name: controls (including NUL and newlines), and the invisible
    /// direction and joiner characters that make "invoice‮fdp.exe" read as "invoiceexe.pdf".
    static func isUnsafe(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.value < 0x20 || scalar.value == 0x7F { return true }
        if (0x80...0x9F).contains(scalar.value) { return true }
        if (0x200B...0x200F).contains(scalar.value) { return true }       // zero-width, LRM, RLM
        if (0x202A...0x202E).contains(scalar.value) { return true }       // embeddings and overrides
        if (0x2060...0x2064).contains(scalar.value) { return true }       // word joiner and invisible operators
        if (0x2066...0x2069).contains(scalar.value) { return true }       // isolates
        return scalar.value == 0xFEFF
    }
}
