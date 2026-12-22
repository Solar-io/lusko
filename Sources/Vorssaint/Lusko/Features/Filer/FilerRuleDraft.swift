// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// "Make this a rule" (docs/lusko/WPN-FILER-REBUILD.md Slice 8). PURE and TEST-LINKED: Foundation only.
//
// A row in Inbox says what a file is and where Filer would put it. If the person agrees, that pair is a rule waiting to be written: a sentence about files like this one, and a
// `file` action naming the folder. This builds the DRAFT and nothing else. It makes no request, saves nothing and changes no rule: the Rule Sheet opens on it, the person edits
// the sentence as they like, and only their Add Rule saves it. Nothing here learns from anything the person did without being asked.

import Foundation

/// A rule that has not been saved: what the Rule Sheet opens on.
struct FilerRuleDraft: Equatable, Identifiable, Sendable {
    var text: String
    var actions: [FilerRuleAction]
    var id: String { text + "|" + actions.map { $0.kind + ":" + $0.values.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",") }.joined(separator: ";") }

    /// Why a row cannot be made a rule, in words for the button's tooltip.
    static var noFolderWords: String { LuskoToolWords.text("This file has no folder yet. Choose one with Change, then make it a rule.") }

    /// Characters of the description the sentence quotes. A rule is a sentence, not a paste of the file.
    static let quotedCharacters = 110

    /// The draft for a row Filer proposed a place for, or nil when the row has no folder to make a rule about.
    static func make(from row: FilerInboxRow, home: String = NSHomeDirectory()) -> FilerRuleDraft? {
        guard row.bucket == .file || row.bucket == .archive, !row.destination.isEmpty else { return nil }
        var values: [String: String] = [:]
        let shown: String
        if !row.destEdited, !row.destPlace.isEmpty {
            // A folder Filer chose inside one of the template's places: the rule says it the same way, so it follows the place if the person moves it.
            values["place"] = row.destPlace
            if !row.destRel.isEmpty { values["folder"] = row.destRel }
            shown = row.destRel.isEmpty ? row.destination : row.destRel
        } else {
            // A folder the person chose, or one Decide proposed: the folder as a path of their own.
            let path = row.destDir.isEmpty ? row.destination : row.destDir
            let folder: String
            if path.hasPrefix(home + "/") { folder = "~/" + String(path.dropFirst(home.count + 1)) } else if path.hasPrefix("/") || path.hasPrefix("~") { folder = path } else { folder = "~/" + path }
            values["folder"] = folder
            shown = folder.hasPrefix("~/") ? String(folder.dropFirst(2)) : folder
        }
        let what = quoted(row)
        return FilerRuleDraft(text: String(format: LuskoToolWords.text("Files like \u{201C}%@\u{201D} go in %@."), "\(what)", "\(shown)"), actions: [FilerRuleAction(kind: FilerFileAction.id, values: values)])
    }

    /// The first sentence of the description (or the file's own name when it has none), short, with nothing in it that could close the quote.
    static func quoted(_ row: FilerInboxRow) -> String {
        let base = row.description.trimmingCharacters(in: .whitespacesAndNewlines)
        var sentence = base.isEmpty ? row.file : base
        if let end = sentence.range(of: #"[.!?](\s|$)"#, options: .regularExpression) { sentence = String(sentence[..<end.lowerBound]) }
        sentence = sentence.replacingOccurrences(of: "\u{201C}", with: "").replacingOccurrences(of: "\u{201D}", with: "").replacingOccurrences(of: "\"", with: "")
        sentence = sentence.split(whereSeparator: { $0 == "\n" || $0 == "\t" || $0 == " " }).joined(separator: " ")
        if sentence.count > quotedCharacters {
            let cut = sentence.prefix(quotedCharacters)
            sentence = (cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? String(cut)) + "\u{2026}"
        }
        return sentence
    }
}
