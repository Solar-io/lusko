// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Renamer, the rules half: what a name becomes. Foundation-only and PURE (no disk, no clock of its own), so the
// test binary drives the shipped code. Which names are allowed, who collides with whom and how the renames are
// carried out is `LuskoRenamerPlan` and `LuskoRenamerRunner`.
//
// Steps run in a fixed order on the name's stem: find and replace, change case, add text, numbering, date.
// The extension is kept apart and put back unchanged unless the user opts in (`includeExtension`). A folder, a
// package such as an .app, a dotfile and a name with no dot never have an extension split off.

import Foundation

enum LuskoRenamerCase: String, CaseIterable, Codable, Equatable {
    case unchanged, lower, upper, title

    func apply(_ text: String) -> String {
        switch self {
        case .unchanged: return text
        case .lower: return text.lowercased()
        case .upper: return text.uppercased()
        case .title: return text.capitalized
        }
    }
}

enum LuskoRenamerPosition: String, CaseIterable, Codable, Equatable {
    case before, after
}

enum LuskoRenamerDateSource: String, CaseIterable, Codable, Equatable {
    case created, modified, today
}

struct LuskoRenamerRules: Equatable, Codable {
    // Find and replace.
    var findEnabled = false
    var find = ""
    var replace = ""
    var useRegex = false
    var matchCase = false

    // Change case.
    var caseMode = LuskoRenamerCase.unchanged

    // Add text.
    var prefix = ""
    var suffix = ""

    // Numbering.
    var numberingEnabled = false
    var numberStart = 1
    var numberStep = 1
    var numberPadding = 1
    var numberPosition = LuskoRenamerPosition.after
    var numberSeparator = " "

    // Date.
    var dateEnabled = false
    var dateSource = LuskoRenamerDateSource.modified
    var dateFormat = "yyyy-MM-dd"
    var datePosition = LuskoRenamerPosition.before
    var dateSeparator = " "

    /// False (the default) keeps every extension exactly as it is.
    var includeExtension = false

    static let dateFormatChoices = ["yyyy-MM-dd", "yyyyMMdd", "dd-MM-yyyy", "yyyy-MM-dd HH.mm", "yyyy-MM-dd HH.mm.ss", "MMM d, yyyy"]
}

/// One thing to rename, with the facts the rules may read. Plain values: no disk access here.
struct LuskoRenamerItem: Equatable {
    let path: String
    let isDirectory: Bool
    /// Packages (.app, .rtfd) are directories that are named like files.
    let isPackage: Bool
    let created: Date?
    let modified: Date?

    init(path: String, isDirectory: Bool = false, isPackage: Bool = false, created: Date? = nil, modified: Date? = nil) {
        self.path = path
        self.isDirectory = isDirectory
        self.isPackage = isPackage
        self.created = created
        self.modified = modified
    }

    var name: String { (path as NSString).lastPathComponent }
    var parent: String { (path as NSString).deletingLastPathComponent }

    /// The name split into stem and extension (extension without the dot). Plain folders, dotfiles and names
    /// with no dot keep their whole name as the stem.
    var splitExtension: (stem: String, ext: String) {
        let name = self.name
        if isDirectory && !isPackage { return (name, "") }
        let ns = name as NSString
        let ext = ns.pathExtension
        if ext.isEmpty { return (name, "") }
        let stem = ns.deletingPathExtension
        if stem.isEmpty { return (name, "") }
        return (stem, ext)
    }
}

enum LuskoRenamerError: Error, Equatable {
    case badPattern(String)
}

enum LuskoRenamerNamer {
    /// The new name for each item, in order; position drives numbering. Throws only for a regex that does not
    /// compile. Every other input has a defined result, and the plan then judges the name.
    static func names(for items: [LuskoRenamerItem], rules: LuskoRenamerRules, now: Date,
                      timeZone: TimeZone = .current) throws -> [String] {
        let regex = try compiledPattern(rules)
        return items.enumerated().map { index, item in
            name(for: item, index: index, rules: rules, regex: regex, now: now, timeZone: timeZone)
        }
    }

    private static func compiledPattern(_ rules: LuskoRenamerRules) throws -> NSRegularExpression? {
        guard rules.findEnabled, rules.useRegex, !rules.find.isEmpty else { return nil }
        do {
            return try NSRegularExpression(pattern: rules.find, options: rules.matchCase ? [] : [.caseInsensitive])
        } catch {
            throw LuskoRenamerError.badPattern(error.localizedDescription)
        }
    }

    private static func name(for item: LuskoRenamerItem, index: Int, rules: LuskoRenamerRules,
                             regex: NSRegularExpression?, now: Date, timeZone: TimeZone) -> String {
        let parts = item.splitExtension
        var ext = parts.ext
        var text = parts.stem
        if rules.includeExtension, !ext.isEmpty {
            text = "\(parts.stem).\(ext)"
            ext = ""
        }

        if rules.findEnabled, !rules.find.isEmpty {
            if let regex {
                let range = NSRange(text.startIndex..., in: text)
                text = regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: rules.replace)
            } else {
                let options: String.CompareOptions = rules.matchCase ? [.literal] : [.literal, .caseInsensitive]
                text = text.replacingOccurrences(of: rules.find, with: rules.replace, options: options)
            }
        }

        text = rules.caseMode.apply(text)
        text = rules.prefix + text + rules.suffix

        if rules.numberingEnabled {
            let number = rules.numberStart + index * rules.numberStep
            let digits = String(abs(number))
            let padded = String(repeating: "0", count: max(0, rules.numberPadding - digits.count)) + digits
            let label = (number < 0 ? "-" : "") + padded
            text = rules.numberPosition == .before ? label + rules.numberSeparator + text
                                                   : text + rules.numberSeparator + label
        }

        if rules.dateEnabled, let stamp = dateText(for: item, rules: rules, now: now, timeZone: timeZone) {
            text = rules.datePosition == .before ? stamp + rules.dateSeparator + text
                                                 : text + rules.dateSeparator + stamp
        }

        return ext.isEmpty ? text : "\(text).\(ext)"
    }

    /// nil when the chosen date is unknown for this item (the step is then skipped for it).
    private static func dateText(for item: LuskoRenamerItem, rules: LuskoRenamerRules, now: Date,
                                 timeZone: TimeZone) -> String? {
        let date: Date?
        switch rules.dateSource {
        case .created: date = item.created
        case .modified: date = item.modified
        case .today: date = now
        }
        guard let date, !rules.dateFormat.isEmpty else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = rules.dateFormat
        return formatter.string(from: date)
    }
}
