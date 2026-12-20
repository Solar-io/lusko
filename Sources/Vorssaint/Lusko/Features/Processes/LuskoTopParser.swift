// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Processes module, §4: reads `top -l 1 -stats pid,mem`. PURE and TEST-LINKED.
//
// WHY `top`: a normal user cannot read another user's footprint through libproc on current macOS, but `top`
// is setuid and prints it, rounded to its unit (`944M`). Its output is not documented, so the columns are
// found by the header row and never by position, and anything that does not parse returns nil so the caller
// can fall back to `ps` rather than show a blank.

import Foundation

enum LuskoTopParser {
    /// One process as `top` printed it.
    struct Row: Equatable, Sendable {
        var bytes: UInt64?
        /// `%CPU`: percent of ONE core, so a busy multithreaded process exceeds 100.
        var cpu: Double?
    }

    /// pid -> bytes, or nil when the text has no `PID`/`MEM` header or yields no rows.
    static func parse(_ output: String) -> [Int32: UInt64]? {
        guard let rows = parseRows(output) else { return nil }
        let bytes = rows.compactMapValues(\.bytes)
        return bytes.isEmpty ? nil : bytes
    }

    /// pid -> memory and CPU of the LAST sample block in the text. With `-l 2` the first block's `%CPU` is
    /// `top`'s since-start figure (0.0 for nearly everything), so only the final block is kept: each `PID`
    /// header row starts a fresh block. Nil when there is no `PID` header or no row parses.
    static func parseRows(_ output: String) -> [Int32: Row]? {
        var columns: (pid: Int, mem: Int?, cpu: Int?)?
        var block: [Int32: Row] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            let tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            if let pid = tokens.firstIndex(of: "PID") {
                columns = (pid, tokens.firstIndex(of: "MEM"), tokens.firstIndex(of: "%CPU"))
                block = [:]
                continue
            }
            guard let columns, tokens.count > columns.pid, let pid = Int32(tokens[columns.pid]) else { continue }
            var row = Row()
            if let mem = columns.mem, tokens.count > mem { row.bytes = bytes(fromTopSize: String(tokens[mem])) }
            if let cpu = columns.cpu, tokens.count > cpu, let value = Double(tokens[cpu]), value >= 0, value.isFinite {
                row.cpu = value
            }
            guard row.bytes != nil || row.cpu != nil else { continue }
            block[pid] = row
        }
        return block.isEmpty ? nil : block
    }

    /// `944M`, `1.5G`, `12K+`, `0B`, `3M-` -> bytes. Base 1024, as `top` prints it. Nil for anything else.
    static func bytes(fromTopSize text: String) -> UInt64? {
        var body = Substring(text)
        if let last = body.last, last == "+" || last == "-" { body = body.dropLast() }
        guard let unit = body.last else { return nil }
        let multiplier: Double
        switch unit {
        case "B": multiplier = 1
        case "K": multiplier = 1_024
        case "M": multiplier = 1_048_576
        case "G": multiplier = 1_073_741_824
        case "T": multiplier = 1_099_511_627_776
        default: return nil
        }
        guard let value = Double(body.dropLast()), value >= 0, value.isFinite else { return nil }
        return UInt64((value * multiplier).rounded())
    }
}
