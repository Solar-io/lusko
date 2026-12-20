// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// A DEV-ONLY way to hand Filer files without a modal open panel (a modal panel hangs the accessibility bridge the proof kit drives the
// window with). PURE and TEST-LINKED: Foundation only. A developer build reads the paths from launch arguments
// (`--filer-dev-file <path>`, repeatable) and from the `MIXER_FILER_DEV_FILES` environment variable (newline separated). A release build
// returns nothing, whatever it was launched with.

import Foundation

enum FilerDevFiles {
    static let argument = "--filer-dev-file"
    static let environmentKey = "MIXER_FILER_DEV_FILES"
    static let limit = 500

    /// The existing regular files named, in the order given, each once.
    static func paths(arguments: [String], environment: [String: String], isDeveloperBuild: Bool,
                      isRegularFile: (String) -> Bool = FilerDevFiles.isRegularFile) -> [String] {
        guard isDeveloperBuild else { return [] }
        var named: [String] = []
        var index = 0
        while index < arguments.count {
            if arguments[index] == argument, index + 1 < arguments.count {
                named.append(arguments[index + 1])
                index += 1
            }
            index += 1
        }
        named += (environment[environmentKey] ?? "").split(separator: "\n").map(String.init)
        var seen = Set<String>()
        var result: [String] = []
        for raw in named {
            let path = (raw as NSString).expandingTildeInPath.trimmingCharacters(in: .whitespaces)
            guard path.hasPrefix("/"), !seen.contains(path), isRegularFile(path) else { continue }
            seen.insert(path)
            result.append(path)
            if result.count == limit { break }
        }
        return result
    }

    static let folderArgument = "--filer-dev-folder"
    static let folderEnvironmentKey = "MIXER_FILER_DEV_FOLDERS"

    /// The existing folders a developer build uses INSTEAD of an open panel when Add Folder is pressed, in order (`--filer-dev-folder
    /// <path>`, repeatable, and `MIXER_FILER_DEV_FOLDERS`, newline separated). The button, the confirm and the config write are the real
    /// ones; only the choosing is replaced, because a modal panel hangs the accessibility bridge. A release build returns nothing.
    static func folders(arguments: [String], environment: [String: String], isDeveloperBuild: Bool,
                        isDirectory: (String) -> Bool = FilerDevFiles.isDirectory) -> [String] {
        guard isDeveloperBuild else { return [] }
        var named: [String] = []
        var index = 0
        while index < arguments.count {
            if arguments[index] == folderArgument, index + 1 < arguments.count {
                named.append(arguments[index + 1])
                index += 1
            }
            index += 1
        }
        named += (environment[folderEnvironmentKey] ?? "").split(separator: "\n").map(String.init)
        var seen = Set<String>()
        return named.map { ($0 as NSString).expandingTildeInPath.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("/") && isDirectory($0) && seen.insert($0).inserted }
    }

    static func isDirectory(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
    }

    static func isRegularFile(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
    }
}

/// DEV-ONLY: where the window writes an in-app render of itself after each page change (`MIXER_FILER_DEV_SNAPSHOT_DIR`). The proof kit
/// uses it because a screen capture is impossible while the Mac's GUI session is locked, and it also separates "the page renders" from
/// "the window server would not hand the pixels over". A release build never writes one.
enum FilerDevSnapshot {
    static let environmentKey = "MIXER_FILER_DEV_SNAPSHOT_DIR"

    static func directory(environment: [String: String], isDeveloperBuild: Bool) -> String? {
        guard isDeveloperBuild, let path = environment[environmentKey], path.hasPrefix("/") else { return nil }
        return path
    }

    static func fileName(for page: FilerPage) -> String { "filer-\(page.rawValue).png" }
}

/// DEV-ONLY: where the timing probe writes (`MIXER_FILER_DEV_TIMING`, an absolute path): every long main-thread step in the running app, for the proof
/// kit's 5,000-row numbers. A release build measures nothing and writes nothing, whatever it was launched with.
enum FilerDevTimingPath {
    static let environmentKey = "MIXER_FILER_DEV_TIMING"

    static func path(environment: [String: String], isDeveloperBuild: Bool) -> String? {
        guard isDeveloperBuild, let path = environment[environmentKey], path.hasPrefix("/") else { return nil }
        return path
    }
}
