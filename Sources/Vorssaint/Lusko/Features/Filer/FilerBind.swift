// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// A value bound to a `?` in a SQL statement. Filer's stores bind every value this way and never build SQL text from file-derived text.
// PURE and TEST-LINKED. It was `LuskoBind` in Organizer's index file, which went with the index in Slice 12.

import Foundation

enum FilerBind: Equatable, Sendable {
    case text(String)
    case int(Int64)
    case real(Double)
    case blob(Data)
    case null
}
