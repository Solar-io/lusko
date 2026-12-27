// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What Filer's failures look like in the app log (Organizer's engine is Filer). PURE, TEST-LINKED. The log may be sent to
// someone else, so no file name and nothing a provider sent back goes into a line.

import Foundation

enum FilerLog {
    /// Cuts the text a provider sent back out of a reason ("The provider answered 500: ..." keeps the status).
    static func withoutProviderText(_ reason: String) -> String {
        var result = reason
        for template in ["The provider answered %@: %@", "Usage limit reached: %@"] {
            // The fixed words around the values, in the app's language: the value before the text is marked 1, the text itself 2.
            let takesTwo = template.components(separatedBy: "%@").count == 3
            let filled = String(format: LuskoToolWords.text(template), arguments: takesTwo ? ["\u{1}", "\u{2}"] : ["\u{2}"])
            let parts = filled.components(separatedBy: takesTwo ? "\u{1}" : "\u{2}")
            guard parts.count == 2, let start = result.range(of: parts[0]) else { continue }
            if takesTwo {
                let separator = parts[1].components(separatedBy: "\u{2}")[0]
                guard let end = result.range(of: separator, range: start.upperBound..<result.endIndex) else { continue }
                result = String(result[..<end.lowerBound])
            } else {
                result = String(result[..<start.upperBound]).trimmingCharacters(in: CharacterSet(charactersIn: " :"))
            }
        }
        return result
    }

    /// A mover's reason with the file's paths and names replaced.
    static func withoutNames(_ reason: String, paths: [String], names: [String]) -> String {
        let all = paths + names + paths.map { ($0 as NSString).lastPathComponent }
        // Longest first, so a whole path goes before the name inside it.
        return all.filter { $0.count > 1 }.sorted { $0.count > $1.count }
            .reduce(reason) { $0.replacingOccurrences(of: $1, with: "<file>") }
    }

    /// The last pass over any line: drops quoted text (macOS quotes file names), paths, and words that end like a file name.
    static func scrubbed(_ line: String) -> String {
        [("“[^”]*”|‘[^’]*’|\"[^\"]*\"|«[^»]*»|「[^」]*」|„[^“”]*[“”]|‚[^‘’]*[‘’]|»[^«]*«|『[^』]*』", "<name>"),
         ("~?/[^\\n]*", "<path>"),
         ("[^\\s:;,()<>]+\\.[A-Za-z][A-Za-z0-9]{0,15}\\b", "<file>")]
            .reduce(line) { $0.replacingOccurrences(of: $1.0, with: $1.1, options: .regularExpression) }
    }

    /// nil when every file moved.
    static func apply(_ result: FilerApplyResult) -> String? {
        let count = result.refused.count + result.failed.count
        guard count > 0 || result.stoppedEarly else { return nil }
        var line = "\(count) file(s) did not move."
        if result.stoppedEarly { line += " The run stopped with \(result.notAttempted) not tried." }
        if !result.causes.isEmpty { line += " " + Set(result.causes).sorted().prefix(3).joined(separator: " ") }
        return scrubbed(line)
    }
}
