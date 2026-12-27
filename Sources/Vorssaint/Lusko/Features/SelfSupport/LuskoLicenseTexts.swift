// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import Foundation

/// The licence texts build.sh copies into `Contents/Resources/Licenses`.
enum LuskoLicenseTexts {
    static var bundledFolder: URL? {
        Bundle.main.resourceURL?.appendingPathComponent("Licenses", isDirectory: true)
    }

    /// Every text under the folder, the helpers' own subfolders included:
    /// LICENSE and NOTICE first, then the third-party texts by name.
    static func files(in folder: URL?) -> [URL] {
        guard let folder,
              let found = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                                                         options: .skipsHiddenFiles)
        else { return [] }
        let leading = ["LICENSE", "NOTICE"]
        return found.compactMap { $0 as? URL }
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            .sorted { a, b in
                let rankA = leading.firstIndex(of: a.lastPathComponent) ?? leading.count
                let rankB = leading.firstIndex(of: b.lastPathComponent) ?? leading.count
                if rankA != rankB { return rankA < rankB }
                return a.lastPathComponent.localizedStandardCompare(b.lastPathComponent) == .orderedAscending
            }
    }

    static func text(_ file: URL) -> String {
        (try? String(contentsOf: file, encoding: .utf8))
            ?? (try? String(contentsOf: file, encoding: .isoLatin1)) ?? ""
    }
}
