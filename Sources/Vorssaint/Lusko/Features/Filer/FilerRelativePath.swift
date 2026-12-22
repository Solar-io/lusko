// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Checked relative paths (docs/lusko/WPN-FILER-REBUILD.md §0.2 "One rule changes"). PURE and TEST-LINKED: Foundation only.
//
// "Model picks keys, never paths" could not survive a designed tree, so the model answers with a PLACE KEY and a RELATIVE FOLDER. This is the
// only door from a reply to a location, and it is a narrow one: the folder is split at `/`, and every component is checked on its own. An
// absolute path, `..`, `~`, a hidden name, an empty part, a control character, a character the file system or a shell would read as something
// else, a component over 255 bytes and a whole path over 1,024 bytes are each refused, as is a place that is not in the list. What passes is
// joined to the place's own path and checked once more that it is still inside it.
//
// This is the first of two checks. `FilerPlanner` rechecks at apply time that no link on the way leaves the place (Slice 5). Nothing here
// touches the disk.

import Foundation

/// A place Filer may put files: an output folder the person chose. `path` is absolute and real; the model only ever sees `key` and `label`.
struct FilerPlace: Equatable, Sendable {
    var key: String
    var path: String
    /// A folder name, never a path.
    var label: String { (path as NSString).lastPathComponent }
}

extension FilerPlace {
    /// The key a reply means by `named`, or nil. A key is taken as it is. Otherwise the place is found by the one thing it has that is unique: its key in
    /// other case, its path, or its folder name (`label`). A reply often writes the folder name for the key (the 2026-11-25 run: `s1` for `o1`), so the name
    /// is read; two places that share a name are not guessed between, and nothing is read from a name that is in no place.
    static func key(for named: String, in places: [FilerPlace]) -> String? {
        let text = named.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        if places.contains(where: { $0.key == text }) { return text }
        let lower = text.lowercased()
        let byKey = places.filter { $0.key.lowercased() == lower }
        if byKey.count == 1 { return byKey[0].key }
        let byPath = places.filter { $0.path == text }
        if byPath.count == 1 { return byPath[0].key }
        let byLabel = places.filter { $0.label.lowercased() == lower }
        return byLabel.count == 1 ? byLabel[0].key : nil
    }
}

enum FilerPathProblem: Error, Equatable, Sendable, CaseIterable {
    case absolute, climbs, hidden, badName, empty, tooLong, leavesPlace, extensionChanged, trailingDot, unknownPlace, noPlace

    /// Plain words for the person, never the offending text.
    var words: String {
        switch self {
        case .absolute: return LuskoToolWords.text("Filer suggested a folder that starts at the top of the disk, not inside a place.")
        case .climbs: return LuskoToolWords.text("Filer suggested a folder that climbs out of its place.")
        case .hidden: return LuskoToolWords.text("Filer suggested a hidden name.")
        case .badName: return LuskoToolWords.text("Filer suggested a name that cannot be used.")
        case .empty: return LuskoToolWords.text("Filer suggested a folder with an empty part in its name.")
        case .tooLong: return LuskoToolWords.text("Filer suggested a name or path that is too long.")
        case .leavesPlace: return LuskoToolWords.text("Filer suggested a location outside its place.")
        case .extensionChanged: return LuskoToolWords.text("Filer suggested a name that changes the file's type.")
        case .trailingDot: return LuskoToolWords.text("Filer suggested a new name for a file whose name ends with a dot. That dot is its ending, so the file stays put.")
        case .unknownPlace: return LuskoToolWords.text("Filer picked a place that is not in your list.")
        case .noPlace: return LuskoToolWords.text("Filer did not say which place.")
        }
    }

    /// The same refusals for words a person typed: Filer suggested nothing there.
    var handWords: String {
        switch self {
        case .absolute: return LuskoToolWords.text("That folder starts at the top of the disk. Type a folder inside the place, such as Taxes/2026.")
        case .climbs: return LuskoToolWords.text("That folder climbs out of its place. Type a folder inside the place.")
        case .hidden: return LuskoToolWords.text("That name is hidden (it starts with a dot). Choose a name that does not.")
        case .badName: return LuskoToolWords.text("That name cannot be used. Leave out slashes, colons and other symbols a file name can't hold.")
        case .empty: return LuskoToolWords.text("That folder has an empty part in its name. Check for a doubled slash.")
        case .tooLong: return LuskoToolWords.text("That name or path is too long.")
        case .leavesPlace: return LuskoToolWords.text("That location is outside the place.")
        case .extensionChanged: return LuskoToolWords.text("That name changes the file's type. Keep the same ending.")
        case .trailingDot: return LuskoToolWords.text("That file's name ends with a dot, and a new name would change that ending. Keep the name, or rename the file in Finder first.")
        case .unknownPlace: return LuskoToolWords.text("That place is not in your list.")
        case .noPlace: return LuskoToolWords.text("Choose which place the file goes in.")
        }
    }

    /// The hand-typed wording for a refusal that arrived as a reply's wording, or nil when it was not one of these.
    static func handWords(forReplyWords words: String) -> String? { allCases.first { $0.words == words }?.handWords }
}

enum FilerRelativePath {
    /// The APFS limit for one name, in bytes.
    static let maxComponentBytes = 255
    /// macOS `PATH_MAX`.
    static let maxPathBytes = 1_024

    private static let refusedCharacters: Set<Character> = ["/", "\\", ":", "~", "<", ">", "|", "\"", "*", "?"]

    /// The checks below, said to the model, so a reply is not refused for a rule it never saw. Built from the same limits the checks use.
    static var rulesForModel: String {
        let characters = ["/", "\\", ":", "~", "<", ">", "|", "\"", "*", "?"].filter { refusedCharacters.contains(Character($0)) }.joined(separator: " ")
        return "Names and folders: a file or folder name never holds any of these characters: \(characters), never holds two dots in a row, never starts with a dot " +
            "or a space, and never ends with a space or a dot. Each name is at most \(maxComponentBytes) bytes and a whole path at most \(maxPathBytes). A folder is " +
            "relative to its place, with one / between folders: never starting with / or ~, and never with an empty part. A new file name keeps the file's own " +
            "extension exactly (a .jpg stays .jpg, not .jpeg)."
    }

    /// Why one folder or file name may not be used, or nil.
    static func problem(forComponent name: String) -> FilerPathProblem? {
        if name.isEmpty { return .empty }
        if name == "." || name.contains("..") { return .climbs }
        if name.hasPrefix(".") { return .hidden }
        guard name.utf8.count <= maxComponentBytes else { return .tooLong }
        guard !name.hasPrefix(" "), !name.hasSuffix(" "), !name.hasSuffix(".") else { return .badName }
        for scalar in name.unicodeScalars where LuskoOrganizerNames.isUnsafe(scalar) { return .badName }
        for character in name where refusedCharacters.contains(character) { return .badName }
        return nil
    }

    /// The folder components of `folder`, or why it is refused. An empty folder is the place itself. One trailing `/` is allowed.
    static func components(of folder: String) -> Result<[String], FilerPathProblem> {
        // Not trimmed: a folder is checked as it was given, so a space at the edge of a name is a refusal, not a quiet change.
        var text = folder
        if text.isEmpty { return .success([]) }
        if text.hasPrefix("/") || text.hasPrefix("~") || text.hasPrefix("\\") { return .failure(text.hasPrefix("~") ? .badName : .absolute) }
        if text.hasSuffix("/") { text.removeLast() }
        var out: [String] = []
        for part in text.split(separator: "/", omittingEmptySubsequences: false) {
            if let why = problem(forComponent: String(part)) { return .failure(why) }
            out.append(String(part))
        }
        return .success(out)
    }

    /// The name of a file, checked: a plain component whose extension is the original's, up to case.
    static func fileName(_ name: String, original: String) -> Result<String, FilerPathProblem> {
        if let why = problem(forComponent: name) { return .failure(why) }
        // A file whose own name ends with a dot has no extension to keep, and a new name gives it one. Named as the dot, not as a change of type.
        if original.hasSuffix("."), name != original { return .failure(.trailingDot) }
        if (name as NSString).pathExtension.lowercased() != (original as NSString).pathExtension.lowercased() { return .failure(.extensionChanged) }
        return .success(name)
    }

    /// True when `path` is `place` or lies inside it, judged on the text after `..` and `.` are resolved.
    static func contains(place: String, path: String) -> Bool {
        let root = URL(fileURLWithPath: place).standardized.path
        let candidate = URL(fileURLWithPath: path).standardized.path
        return candidate == root || candidate.hasPrefix(root.hasSuffix("/") ? root : root + "/")
    }

    /// The absolute folder and the absolute path of the file, or why not.
    static func destination(place: FilerPlace, folder: [String], name: String) -> Result<(directory: String, path: String), FilerPathProblem> {
        // The name is checked here too, so a file that keeps its own name is held up front for the same reason Apply would refuse it.
        if let why = problem(forComponent: name) { return .failure(why) }
        let directory = folder.isEmpty ? place.path : place.path + "/" + folder.joined(separator: "/")
        let path = directory + "/" + name
        guard path.utf8.count <= maxPathBytes else { return .failure(.tooLong) }
        guard contains(place: place.path, path: path) else { return .failure(.leavesPlace) }
        return .success((directory, path))
    }
}
