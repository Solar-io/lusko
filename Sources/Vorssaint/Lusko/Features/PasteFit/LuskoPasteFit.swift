// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Paste that fits: what a clip pasted from Lusko should be in the app it lands in. A Markdown or CSV table becomes
// tab-separated cells in a spreadsheet, files become paths in a terminal, and a formatted clip becomes plain text in a
// terminal or code editor. Nil means "paste as today", which is the answer for everything else.
//
// The clip stays on the clipboard as it was; the fitted text goes through `TransientPaste`, which puts it back.
// TEST-LINKED.

import Foundation

enum LuskoPasteFit {
    /// The writing rules' list, and the id current Numbers ships under.
    static let spreadsheets = LuskoWriterAppRules.spreadsheets + ["com.apple.Numbers"]

    /// The setting on the Clipboard page. Off by default.
    static var isOn: Bool { UserDefaults.standard.bool(forKey: DefaultsKey.clipboardPasteFits) }

    /// `text` when the setting is on, else nil.
    static func current(_ clips: [ClipboardHistoryEntry], formatted: Bool, bundleID: String?) -> String? {
        isOn ? text(clips, formatted: formatted, bundleID: bundleID) : nil
    }

    /// The text to paste instead of the clips, or nil to paste them as today. `formatted` says the clipboard carries
    /// the clip's formatting. `exists` drops files that are gone, as the ordinary paste does.
    static func text(_ clips: [ClipboardHistoryEntry], formatted: Bool, bundleID: String?,
                     exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> String? {
        guard let bundleID, !clips.isEmpty, !clips.contains(where: { $0.kind == .image }) else { return nil }
        let allFiles = clips.allSatisfy { $0.kind == .files }
        let combined = ClipboardHistoryBatch.combinedText(clips.map {
            $0.kind == .files ? $0.filePaths.joined(separator: "\n") : $0.text
        })
        if LuskoWriterAppRules.isTerminal(bundleID) {
            if allFiles { return shellPaths(clips.flatMap(\.filePaths).filter(exists)) }
            return formatted ? combined : nil
        }
        if isListed(bundleID, in: LuskoWriterAppRules.codeEditors) {
            return formatted && !allFiles ? combined : nil
        }
        if isListed(bundleID, in: spreadsheets), !allFiles,
           let rows = table(combined), !rows.contains(where: { $0.contains(where: isFormula) }) {
            return rows.map { row in row.map(cell).joined(separator: "\t") }.joined(separator: "\n")
        }
        return nil
    }

    private static func isListed(_ bundleID: String, in patterns: [String]) -> Bool {
        patterns.contains { LuskoWriterAppRules.matches(pattern: $0, bundleID: bundleID) }
    }

    // MARK: - Files

    private static let shellSafe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_@%+=:,./-"))

    /// Full paths, quoted where a shell would split or expand them, separated by spaces. Nil for no paths, and for a
    /// name holding a control character, which a terminal would act on as a key press.
    static func shellPaths(_ paths: [String]) -> String? {
        guard !paths.isEmpty,
              !paths.contains(where: { $0.unicodeScalars.contains { $0.properties.generalCategory == .control } })
        else { return nil }
        return paths.map { path in
            path.unicodeScalars.allSatisfy(shellSafe.contains)
                ? path
                : "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }.joined(separator: " ")
    }

    // MARK: - Tables

    /// The rows and cells of a Markdown or CSV table: at least 2 by 2, every row as wide as the others. Nil otherwise.
    static func table(_ text: String) -> [[String]]? {
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        while lines.first.map(isBlank) == true { lines.removeFirst() }
        while lines.last.map(isBlank) == true { lines.removeLast() }
        // Text with tabs already lands in cells; a list of numbers such as "1,200" is not two columns.
        guard !lines.isEmpty, !text.contains("\t"), !lines.allSatisfy(isNumber) else { return nil }
        if let rows = markdown(lines) { return isTable(rows) ? rows : nil }
        let body = lines.joined(separator: "\n")
        // Semicolon first: when both fit, the commas are usually decimals.
        for separator: Character in [";", ","] {
            if let rows = separated(body, by: separator), isTable(rows) { return rows }
        }
        return nil
    }

    private static func isTable(_ rows: [[String]]) -> Bool {
        guard rows.count >= 2, let width = rows.first?.count, width >= 2 else { return false }
        return rows.allSatisfy { $0.count == width }
    }

    private static func isBlank(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private static func isNumber(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces).range(
            of: #"^[-+(]?[$€£¥]?\s?(\d{1,3}([,. ']\d{3})+|\d+)([.,]\d+)?\s?[%€£$]?\)?$"#,
            options: .regularExpression) != nil
    }

    /// A cell a spreadsheet would run rather than show. Splitting a clip into cells would put text from the middle of a
    /// line at the start of one, so such a table is pasted as today. Quotes are skipped: a spreadsheet drops them.
    private static func isFormula(_ cell: String) -> Bool {
        let value = cell.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"")))
        guard let first = value.first else { return false }
        return first == "=" || first == "@" || ((first == "+" || first == "-") && !isNumber(value))
    }

    /// A tab or line break inside a cell would move the rest of the row.
    private static func cell(_ text: String) -> String {
        String(text.map { $0 == "\t" || $0.isNewline ? " " : $0 })
    }

    /// The rows of a pipe table whose second line is `|---|---|`, without that line.
    private static func markdown(_ lines: [String]) -> [[String]]? {
        guard lines.count >= 2, lines[1].contains("|"),
              pipeCells(lines[1]).allSatisfy({ $0.range(of: #"^:?-+:?$"#, options: .regularExpression) != nil })
        else { return nil }
        var rows = lines.map(pipeCells)
        guard rows[0].count == rows[1].count else { return nil }
        rows.remove(at: 1)
        return rows
    }

    /// One line split at every `|` that is not written `\|`, without the outer pipes.
    private static func pipeCells(_ line: String) -> [String] {
        var cells = [""]
        var escaped = false
        for character in line.trimmingCharacters(in: .whitespaces) {
            if escaped {
                if character != "|" { cells[cells.count - 1].append("\\") }
                cells[cells.count - 1].append(character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "|" {
                cells.append("")
            } else {
                cells[cells.count - 1].append(character)
            }
        }
        if escaped { cells[cells.count - 1].append("\\") }
        if cells.count > 1, isBlank(cells[0]) { cells.removeFirst() }
        if cells.count > 1, isBlank(cells[cells.count - 1]) { cells.removeLast() }
        return cells.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// CSV with `separator`, quotes respected. Nil when a quoted cell is not closed, or has text after it.
    private static func separated(_ text: String, by separator: Character) -> [[String]]? {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false, closed = false
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            index = text.index(after: index)
            if quoted {
                if character != "\"" {
                    field.append(character)
                } else if index < text.endIndex, text[index] == "\"" {
                    field.append("\"")
                    index = text.index(after: index)
                } else {
                    quoted = false
                    closed = true
                }
            } else if character == separator || character == "\n" {
                row.append(field)
                field = ""
                closed = false
                if character == "\n" {
                    rows.append(row)
                    row = []
                }
            } else if closed {
                return nil
            } else if character == "\"", field.isEmpty {
                quoted = true
            } else {
                field.append(character)
            }
        }
        guard !quoted else { return nil }
        row.append(field)
        rows.append(row)
        return rows
    }
}
