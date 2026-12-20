// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I4: a test driver around FlashSourceReader, built by `Tools/lusko-flash-helper.sh
// build-source-probe`. `lusko-flash-source-probe <image file>` prints
// `bytes=<decoded size> sha256=<hex>` after the full pre-pass, or `error=<reason>` and exits 1.
// Tests/LuskoFlashDeviceTests.sh uses it for the dmg row, which needs `hdiutil attach` (a test Mac).

import Foundation

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: lusko-flash-source-probe <image>\n".utf8))
    exit(64)
}
do {
    let plan = try FlashSourceReader.plan(path: CommandLine.arguments[1])
    let prepared = try FlashSourceReader.prepare(plan: plan)
    print("bytes=\(prepared.bytes) sha256=\(prepared.sha256)")
} catch {
    print("error=\(error)")
    exit(1)
}
