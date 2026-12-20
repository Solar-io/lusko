// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Permission to move (docs/lusko/WPN-FILER-REBUILD.md §0.2 "Nothing moves without approval or the folder's auto switch"). PURE and TEST-LINKED.
//
// `FilerMover.apply` takes a `FilerGrant`. There are two kinds, and neither can be made by the code that reads a reply:
//
//   PersonApproval    a person pressed Approve or Apply. Its initializer is private to this file, and the one function that makes it is
//                     `FilerPersonCommands.approval`, which only the screens' commands (`FilerService`) call. A text scan in the tests fails by name if anything else does.
//   FolderAutoGrant   a folder's Auto switch is on and `FilerAutoGate.allows` said yes to this one file. Its initializer is private to FilerAutoGate.swift.
//
// A reply is parsed into plain row values (`FilerOrganizeParse`) and has no way to name either. The AI proposes; a grant is what lets Swift move.

import Foundation

struct PersonApproval: Sendable, Equatable {
    /// What was approved, in a few words, for History: "Approved 12 files", "Applied a Preview".
    let what: String
    let at: Date

    fileprivate init(what: String, at: Date) {
        self.what = what
        self.at = at
    }
}

/// The only way to make a `PersonApproval`. It is called by a command a person triggers on screen (an Approve or an Apply button, a Redo), nowhere else.
enum FilerPersonCommands {
    static func approval(what: String, at: Date = Date()) -> PersonApproval { PersonApproval(what: what, at: at) }
}

enum FilerGrant: Sendable {
    case person(PersonApproval)
    case auto(FolderAutoGrant)

    /// `approved` for a person's click, `automatic` for a folder's switch: the kind History files the run under.
    var runKind: String {
        switch self {
        case .person: return "approved"
        case .auto: return "automatic"
        }
    }
}
