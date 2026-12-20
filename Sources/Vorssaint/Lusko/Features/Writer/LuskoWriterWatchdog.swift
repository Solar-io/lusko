// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike's language-model helper must never outlive the app that started it (2026-10-26: three `lusko-llm` helpers, 8 h, 4 h and 3 h old,
// each holding about 3 GB, left by developer builds that died). PURE and TEST-LINKED. Two rules:
//
//   * a WATCHDOG: a tiny `/bin/sh` loop started with the helper. It checks once a second that the app and the helper both still exist; when
//     the app is gone (a crash, `kill -9`, a debugger stop) and the helper is not, it ends the helper (TERM, then KILL after a second). It
//     ends by itself when the helper is gone. llama.cpp's server has no flag for "exit when my parent dies", so this is the supervisor.
//   * a REAPER rule for the next launch: a helper whose parent is launchd (pid 1) belongs to nobody. It is matched by what it is (an
//     executable named `lusko-llm` (or the older `lusko-llm`) inside a bundle's Helpers folder, or our own helper path), not by which build started it, so a copy left
//     by another build is reaped too. A helper with a live parent is never touched.

import Foundation

enum LuskoWriterWatchdog {
    /// `sh -c <script> name <app pid> <helper pid>`.
    static let script = """
    while kill -0 "$1" 2>/dev/null && kill -0 "$2" 2>/dev/null; do sleep 1; done
    if kill -0 "$2" 2>/dev/null && ! kill -0 "$1" 2>/dev/null; then kill "$2" 2>/dev/null; sleep 1; kill -9 "$2" 2>/dev/null; fi
    """

    static func arguments(appPID: Int32, helperPID: Int32) -> [String] {
        ["-c", script, "lusko-writer-watchdog", String(appPID), String(helperPID)]
    }
}

enum LuskoWriterOrphanRule {
    /// Whether the process at `path` with parent `parentPID` is an orphaned Strike helper that may be ended.
    static func shouldReap(path: String, parentPID: Int32, ourHelperPath: String?) -> Bool {
        guard parentPID == 1 else { return false }
        if let ourHelperPath, path == ourHelperPath { return true }
        // `lusko-llm` is the pre-rename name: a helper an older build left running across an update is still reaped.
        return path.hasSuffix("/Contents/Helpers/lusko-llm") || path.hasSuffix("/Contents/Helpers/mixer-llm")
    }

    /// A socket directory the engine made (`lusko-writer-<8 hex>`, or the pre-rename `lusko-writer-<8 hex>`), by name only.
    static func isEngineSocketDirectory(_ name: String) -> Bool {
        for prefix in ["lusko-writer-", "mixer-writer-"] where name.hasPrefix(prefix) {
            let tail = name.dropFirst(prefix.count)
            return tail.count == 8 && tail.allSatisfy { $0.isHexDigit }
        }
        return false
    }
}
