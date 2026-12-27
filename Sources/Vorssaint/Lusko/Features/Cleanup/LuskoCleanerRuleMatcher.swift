// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner, the folder and file-type rules: what an entry means, which folders are looked in, and what must be left alone.
// TEST-LINKED.
//
// Include is where to look, exclude is what to leave out, and exclude always wins. A path covers everything beneath it, a
// bare name matches a folder of that name at any depth, and `*` and `?` match within one name, ignoring case. An include
// never lifts a protection. Where the answer cannot be had (an unreadable folder, rules that cannot be read), the answer
// is to leave things alone.

import Darwin
import Foundation

extension LuskoCleanerRules {
    /// The saved rules, or nil when something is saved that cannot be read: then nothing is scanned or cleaned.
    static func load(_ defaults: UserDefaults = .standard) -> LuskoCleanerRules? {
        decode(defaults.object(forKey: DefaultsKey.cleanerRules))
    }

    static func decode(_ saved: Any?) -> LuskoCleanerRules? {
        guard let saved else { return LuskoCleanerRules() }
        guard let text = saved as? String else { return nil }
        if text.isEmpty { return LuskoCleanerRules() }
        guard let rules = try? JSONDecoder().decode(LuskoCleanerRules.self, from: Data(text.utf8)),
              // An exclude nobody can act on must not be passed over in silence.
              rules.excludeFolders.allSatisfy({ LuskoCleanerPattern.folder($0, home: "/h") != nil }),
              rules.excludeTypes.allSatisfy({ LuskoCleanerPattern.type($0) != nil }) else { return nil }
        return rules
    }

    var saved: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}

enum LuskoCleanerPattern {
    enum Folder: Equatable, Sendable {
        /// Components from `/`, lowercased.
        case path([String])
        case name(String)
    }

    static func fold(_ text: String) -> String { text.precomposedStringWithCanonicalMapping.lowercased() }

    static func parts(_ path: String) -> [String] { fold(path).split(separator: "/").map(String.init) }

    /// `*` and `?` over characters; everything else, `[` and `\` included, is itself. Both sides are already folded.
    static func matches(_ pattern: String, _ name: String) -> Bool {
        let p = Array(pattern), n = Array(name)
        var i = 0, j = 0
        var star = -1, mark = 0
        while j < n.count {
            if i < p.count, p[i] == "*" {
                star = i
                mark = j
                i += 1
            } else if i < p.count, p[i] == "?" || p[i] == n[j] {
                i += 1
                j += 1
            } else if star >= 0 {
                i = star + 1
                mark += 1
                j = mark
            } else {
                return false
            }
        }
        while i < p.count, p[i] == "*" { i += 1 }
        return i == p.count
    }

    /// Nil for an entry that means nothing: empty, `..`, or a path that starts neither at `~` nor at `/`.
    static func folder(_ entry: String, home: String) -> Folder? {
        var text = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.count > 1, text.hasSuffix("/") { text.removeLast() }
        guard !text.isEmpty else { return nil }
        if text == "~" || text.hasPrefix("~/") {
            text = home + text.dropFirst()
        } else if !text.hasPrefix("/") {
            guard !text.contains("/"), !text.hasPrefix("~"), text != ".", text != ".." else { return nil }
            return .name(fold(text))
        }
        let parts = parts(text).filter { $0 != "." }
        guard !parts.contains("..") else { return nil }
        return .path(parts)
    }

    /// The dot-separated parts of an extension: `iso`, `.iso` and `*.iso` are one, `tar.gz` two. Empty for "every type".
    static func type(_ entry: String) -> [String]? {
        var text = fold(entry.trimmingCharacters(in: .whitespacesAndNewlines))
        if text == "*" || text == "*.*" { return [] }
        if text.hasPrefix("*.") { text.removeFirst(2) } else if text.hasPrefix(".") { text.removeFirst() }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard !text.isEmpty, !text.contains("/"), !parts.contains("") else { return nil }
        return parts
    }

    /// The extension of a file called `name` is one of these.
    static func isType(_ type: [String], _ name: String) -> Bool {
        if type.isEmpty { return true }
        let parts = fold(name).split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count > type.count else { return false }
        return zip(type, parts.suffix(type.count)).allSatisfy { matches($0, $1) }
    }
}

/// Why a folder cannot be looked in.
enum LuskoCleanerRootRefusal: Equatable, Sendable {
    /// System folders, the Library, packages, libraries, code projects, hidden folders and other places never looked in.
    case closed
    case network
    case readOnly
    case badEntry
}

/// The rules made ready to answer questions about paths.
struct LuskoCleanerRuleSet: Sendable {
    let rules: LuskoCleanerRules
    /// Resolved.
    let home: String
    private let excluded: [LuskoCleanerPattern.Folder]
    private let excludedTypes: [[String]]
    private let included: [LuskoCleanerPattern.Folder]
    private let includedTypes: [[String]]
    /// The folders to walk: the include entries that exist and may be looked in, none inside another.
    let roots: [String]

    var hasExcludes: Bool { !excluded.isEmpty || !excludedTypes.isEmpty }

    /// Nil when the saved rules cannot be read.
    static func saved(_ defaults: UserDefaults = .standard, home: String = NSHomeDirectory()) -> LuskoCleanerRuleSet? {
        LuskoCleanerRules.load(defaults).map { LuskoCleanerRuleSet($0, home: home) }
    }

    init(_ rules: LuskoCleanerRules, home rawHome: String = NSHomeDirectory(),
         volume: @Sendable (String) -> LuskoCleanerRootRefusal? = { LuskoCleanerRuleSet.volumeRefusal($0) }) {
        self.rules = rules
        let home = FilerDiscovery.realPath(rawHome)
        self.home = home
        var excluded: [LuskoCleanerPattern.Folder] = []
        for entry in rules.excludeFolders {
            guard let pattern = LuskoCleanerPattern.folder(entry, home: home) else { continue }
            excluded.append(pattern)
            // The walk never follows a link, so an exclusion named through one also names where it leads.
            if let real = Self.resolved(entry, home: home) { excluded.append(.path(LuskoCleanerPattern.parts(real))) }
        }
        self.excluded = excluded
        excludedTypes = rules.excludeTypes.compactMap(LuskoCleanerPattern.type)
        includedTypes = rules.includeTypes.compactMap(LuskoCleanerPattern.type)

        var included: [LuskoCleanerPattern.Folder] = []
        var found: [String] = []
        for entry in rules.includeFolders {
            guard Self.refusal(entry: entry, home: home, volume: volume) == nil,
                  let pattern = LuskoCleanerPattern.folder(entry, home: home) else { continue }
            switch pattern {
            case .name:
                included.append(pattern)
                found.append(home)
            case .path:
                for folder in Self.expand(entry, home: home) {
                    let real = FilerDiscovery.realPath(folder)
                    guard FilerDiscovery.isDirectory(real), Self.refusal(folder: real, home: home, volume: volume) == nil
                    else { continue }
                    found.append(real)
                    included.append(.path(LuskoCleanerPattern.parts(real)))
                }
            }
        }
        self.included = included
        var roots: [String] = []
        for folder in found.sorted() where !roots.contains(where: { folder == $0 || folder.hasPrefix($0 + "/") }) {
            roots.append(folder)
        }
        self.roots = roots
    }

    // MARK: Exclude

    private func isExcludedPath(_ parts: [String]) -> Bool {
        excluded.contains { pattern in
            guard case .path(let wanted) = pattern, wanted.count <= parts.count else { return false }
            return zip(wanted, parts).allSatisfy { LuskoCleanerPattern.matches($0, $1) }
        }
    }

    private func isExcludedName(_ folderNames: some Sequence<String>) -> Bool {
        excluded.contains { pattern in
            guard case .name(let wanted) = pattern else { return false }
            return folderNames.contains { LuskoCleanerPattern.matches(wanted, $0) }
        }
    }

    /// This folder, or one above it, is excluded.
    func excludesFolder(_ path: String) -> Bool {
        let parts = LuskoCleanerPattern.parts(path)
        return isExcludedPath(parts) || isExcludedName(parts)
    }

    /// The file is in an excluded folder, is itself named by an excluded path, or has an excluded type.
    func excludesFile(_ path: String) -> Bool {
        let parts = LuskoCleanerPattern.parts(path)
        if isExcludedPath(parts) || isExcludedName(parts.dropLast()) { return true }
        let name = (path as NSString).lastPathComponent
        return excludedTypes.contains { LuskoCleanerPattern.isType($0, name) }
    }

    /// A folder that would be moved whole: an excluded folder above, equal to or inside it, or an excluded type inside it.
    /// A folder that cannot be listed all the way down counts as holding one.
    func blocksFolder(_ path: String) -> Bool {
        if excludesFolder(path) { return true }
        guard hasExcludes else { return false }
        guard let folder = opendir(path) else { return true }
        var names: [String] = []
        errno = 0
        while let entry = readdir(folder) {
            let name = withUnsafeBytes(of: entry.pointee.d_name) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
            if name != ".", name != ".." { names.append(name) }
            errno = 0
        }
        let failed = errno != 0
        closedir(folder)
        if failed { return true }
        for name in names {
            let child = path + "/" + name
            var info = stat()
            guard lstat(child, &info) == 0 else { return true }
            if info.st_mode & S_IFMT == S_IFDIR ? blocksFolder(child) : excludesFile(child) { return true }
        }
        return false
    }

    /// The rules say this item, file or whole folder, stays where it is.
    func keeps(_ path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return excludesFile(path) }
        return info.st_mode & S_IFMT == S_IFDIR ? blocksFolder(path) : excludesFile(path)
    }

    /// The Cleaner's own items: fixed places are looked at whatever the includes say, so only excludes apply, except where
    /// the item is one of the person's files (`looked`). Emptying takes every disk's Trash, so each must be clear.
    func permits(_ path: String, looked: Bool = false, emptying: Bool = false, volumes: String = "/Volumes") -> Bool {
        if keeps(path) || looked && !takes(path) { return false }
        return !emptying || !hasExcludes || !Self.otherTrashes(volumes: volumes).contains(where: blocksFolder)
    }

    /// The Trash is emptied everywhere at once, so every disk's Trash is looked through.
    static func otherTrashes(volumes: String = "/Volumes") -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: volumes)) ?? []).compactMap { name in
            let trash = "\(volumes)/\(name)/.Trashes/\(getuid())"
            return FilerDiscovery.isDirectory(trash) && FilerDiscovery.realPath(trash).hasPrefix(volumes + "/") ? trash : nil
        }
    }

    // MARK: Include

    /// The file is somewhere the include entries say to look, and of a type they ask for.
    func includesFile(_ path: String) -> Bool {
        let parts = LuskoCleanerPattern.parts(path)
        let homeCount = LuskoCleanerPattern.parts(home).count
        let inHome = path.hasPrefix(home + "/")
        let placed = included.contains { pattern in
            switch pattern {
            case .path(let wanted): return wanted.count < parts.count && zip(wanted, parts).allSatisfy { $0 == $1 }
            case .name(let wanted):
                return inHome && parts.dropFirst(homeCount).dropLast().contains { LuskoCleanerPattern.matches(wanted, $0) }
            }
        }
        let name = (path as NSString).lastPathComponent
        return placed && includedTypes.contains { LuskoCleanerPattern.isType($0, name) }
    }

    /// For the person's files that are not found by walking the include folders (screenshots): the includes only narrow,
    /// so a screenshot folder outside home is still looked in until the person changes them.
    func takes(_ path: String) -> Bool {
        rules.includeFolders == ["~"] && rules.includeTypes == ["*"] || includesFile(path)
    }

    // MARK: What may be looked in

    /// Why the editor does not take this include entry; nil when it does. A folder that is not there now is taken.
    static func refusal(entry: String, home: String,
                        volume: @Sendable (String) -> LuskoCleanerRootRefusal? = { LuskoCleanerRuleSet.volumeRefusal($0) })
        -> LuskoCleanerRootRefusal? {
        guard let pattern = LuskoCleanerPattern.folder(entry, home: home) else { return .badEntry }
        switch pattern {
        case .name(let name):
            let closed = name.hasPrefix(".") || name == "library" || name == "node_modules"
                || LuskoCleanupGate.packageSuffixes.contains { name.hasSuffix($0) }
            return closed ? .closed : nil
        case .path:
            // Up to the first wildcard; what a wildcard finds is judged again when it is found.
            var literal: [String] = []
            var text = entry.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.hasPrefix("~") { text = home + text.dropFirst() }
            for part in text.split(separator: "/").map(String.init) {
                if part.contains("*") || part.contains("?") { break }
                literal.append(part)
            }
            let wild = literal.count < text.split(separator: "/").count
            let folder = "/" + literal.joined(separator: "/")
            let real = FilerDiscovery.realPath(folder)
            // "~/Work/*" is judged by ~/Work; "/*" and "/Volumes/*" by what they can reach.
            if wild, real == "/Volumes" || home.hasPrefix(real + "/") { return real == "/Volumes" ? nil : .closed }
            return refusal(folder: real, home: home, volume: volume)
        }
    }

    /// Home, anything ordinary inside it, and ordinary folders on a local disk under /Volumes.
    static func refusal(folder: String, home: String,
                        volume: @Sendable (String) -> LuskoCleanerRootRefusal? = { LuskoCleanerRuleSet.volumeRefusal($0) })
        -> LuskoCleanerRootRefusal? {
        let parts = folder.split(separator: "/").map(String.init)
        if folder.lowercased() == home.lowercased() { return nil }
        let base: Int
        if folder.hasPrefix(home + "/") {
            base = home.split(separator: "/").count
        } else if parts.count >= 2, parts[0] == "Volumes" {
            base = 2
        } else {
            return .closed
        }
        let below = parts.dropFirst(base)
        if let top = below.first?.lowercased(), ["library", "applications", "system"].contains(top) { return .closed }
        var at = "/" + parts.prefix(base).joined(separator: "/")
        for part in below {
            at += "/" + part
            if part.hasPrefix(".") || part == "node_modules" || LuskoCleanupGate.isPackage(path: at) || FilerDiscovery.exists(at + "/.git") {
                return .closed
            }
        }
        return base == 2 && !folder.hasPrefix(home + "/") ? volume(folder) : nil
    }

    /// A network disk has no Trash to count on and may belong to others.
    static func volumeRefusal(_ path: String) -> LuskoCleanerRootRefusal? {
        var info = statfs()
        guard statfs(path, &info) == 0 else { return nil }
        return volumeRefusal(flags: info.f_flags)
    }

    static func volumeRefusal(flags: UInt32) -> LuskoCleanerRootRefusal? {
        if flags & UInt32(MNT_LOCAL) == 0 { return .network }
        return flags & UInt32(MNT_RDONLY) == 0 ? nil : .readOnly
    }

    /// The folders a path entry names, wildcards filled in from the disk.
    static func expand(_ entry: String, home: String) -> [String] {
        var text = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("~") { text = home + text.dropFirst() }
        var folders = [""]
        for part in text.split(separator: "/").map(String.init) {
            if part.contains("*") || part.contains("?") {
                folders = folders.flatMap { folder in
                    ((try? FileManager.default.contentsOfDirectory(atPath: folder.isEmpty ? "/" : folder)) ?? [])
                        .filter { !$0.hasPrefix(".") && LuskoCleanerPattern.matches(LuskoCleanerPattern.fold(part), LuskoCleanerPattern.fold($0)) }
                        .map { folder + "/" + $0 }
                }
            } else {
                folders = folders.map { $0 + "/" + part }
            }
            if folders.count > 1000 { break }
        }
        return folders.map { $0.isEmpty ? "/" : $0 }
    }

    /// Where a path without wildcards really is, when that differs from how it was typed.
    private static func resolved(_ entry: String, home: String) -> String? {
        var text = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("~") { text = home + text.dropFirst() }
        guard text.hasPrefix("/"), !text.contains("*"), !text.contains("?") else { return nil }
        let real = FilerDiscovery.realPath(text)
        return real == text ? nil : real
    }
}
