// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I7.7 (docs/plans/LUSKO_FLASH_BACKUP_DESIGN.md §5). The Flash log window, PRESENTATIONAL: the redacted lines of
// `FlashLogStore` (every line passes `FlashLog.redact` before it is stored), with Copy, Save… and Clear. Log text is
// the one place the monospaced face is used, because it is machine output. APP-ONLY.

import SwiftUI

struct LuskoFlashLogActions {
    var copy: () -> Void = {}
    var save: () -> Void = {}
    var clear: () -> Void = {}
}

struct LuskoFlashLogView: View {
    let lines: [String]
    var mirrorPath = "~/Library/Logs/Lusko/Flash.log"
    var actions = LuskoFlashLogActions()

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(lines.isEmpty ? LuskoToolWords.text("Nothing logged yet")
                         : (lines.count == 1 ? LuskoToolWords.text("1 line") : String(format: LuskoToolWords.text("%d lines"), lines.count)))
                        .font(.system(size: 13, weight: .semibold))
                    Text(String(format: LuskoToolWords.text("Passwords and secret parts of addresses are removed before a line is kept. Also saved to %@."), mirrorPath))
                        .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Button(LuskoToolWords.text("Copy"), action: actions.copy).disabled(lines.isEmpty)
                Button(LuskoToolWords.text("Save…"), action: actions.save).disabled(lines.isEmpty)
                Button(LuskoToolWords.text("Clear"), action: actions.clear).disabled(lines.isEmpty)
            }
            .padding(14)
            Divider()
            if lines.isEmpty {
                Text(LuskoToolWords.text("Each write, backup, restore and image tool adds its steps here."))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(30)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                                logLine(line).id(index)
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .onAppear { proxy.scrollTo(lines.count - 1, anchor: .bottom) }
                    .onChange(of: lines.count) { _, count in proxy.scrollTo(count - 1, anchor: .bottom) }
                }
                .background(LuskoTheme.surface)
            }
        }
        .frame(minWidth: 560, minHeight: 320)
    }

    /// "2026-10-16T09:12:03Z Backup: Reading the drive": the time in grey in its own column, the message beside it
    /// (a long message wraps under itself, not under the time).
    private func logLine(_ line: String) -> some View {
        let split = line.firstIndex(of: " ")
        let stamp = split.map { String(line[..<$0]) } ?? ""
        let message = split.map { String(line[line.index(after: $0)...]) } ?? line
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(stamp).foregroundStyle(.secondary).fixedSize()
            Text(message).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 11, design: .monospaced))
        .textSelection(.enabled)
    }
}
