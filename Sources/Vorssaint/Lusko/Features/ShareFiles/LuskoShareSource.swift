// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What a drop becomes: the list of files to upload. The person's files are only ever READ; a zip is built from
// copies in a staging folder of Lusko's own. TEST-LINKED.

import Foundation

struct LuskoShareSource: Sendable {
    /// Each file to upload and its path inside the share folder.
    var uploads: [(local: URL, path: String)]
    var name: String
    var isFolderLink: Bool
    var linkTarget: String
    /// Links and special files that were found and not shared.
    var leftOut = 0

    static let maxFiles = 2000

    /// Several files or a folder become one cloud folder with one link, or a zip (`zip`, and always for S3,
    /// which cannot link a folder). An app or other package is always zipped.
    ///
    /// Zipping or not, the files come from one walk (`Contents`), and no link inside what was dropped is followed
    /// or included, since it could point anywhere on this Mac. One exception, zip only: an app or framework does
    /// not work without its own links, so a relative link that stays inside its package is kept as a link.
    ///
    /// `identities`, one for each of `urls`, is what a person said yes to. Then an item that is no longer that very file,
    /// or is a link by now, stops the share, and only Lusko's own copy of it is read from there on
    /// (`LuskoShareApprovedCopy`). Without them a dropped link is followed, as Finder shows it.
    static func make(_ urls: [URL], identities: [LuskoShareIdentity]? = nil, zip: Bool, provider: LuskoCloudProviderKind, staging: URL,
                     strings: LuskoShareStrings, isCancelled: () -> Bool) throws -> LuskoShareSource {
        let files = FileManager.default
        var items: [(url: URL, name: String, isDirectory: Bool, contents: Contents)] = []
        var taken: Set<String> = []
        var mustZip = provider == .s3 && urls.count > 1
        var special = 0
        if let identities, identities.count != urls.count { throw LuskoShareError.changedWhileAsking }
        for (index, dropped) in urls.enumerated() {
            let url = try identities.map {
                try LuskoShareApprovedCopy.make(of: dropped, $0[index], in: staging.appendingPathComponent("approved/\(index)"),
                                                leftOut: &special, isCancelled: isCancelled)
            } ?? dropped.resolvingSymlinksInPath()
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isPackageKey])
            let isDirectory = values?.isDirectory == true
            guard isDirectory || values?.isRegularFile == true, files.isReadableFile(atPath: url.path) else {
                throw LuskoShareError.unreadable(url.lastPathComponent)
            }
            let contents = isDirectory ? try Contents(of: url, isCancelled: isCancelled) : Contents()
            if values?.isPackage == true || (isDirectory && provider == .s3) || !contents.links.isEmpty { mustZip = true }
            items.append((url, unique(url.lastPathComponent, taken: &taken), isDirectory, contents))
        }
        guard let first = items.first else { throw LuskoShareError.nothingToShare }
        let single = items.count == 1
        let displayName = single ? first.name : "\(first.name) +\(items.count - 1)"
        let leftOut = items.reduce(special) { $0 + $1.contents.leftOut }
        guard items.contains(where: { !$0.isDirectory || !$0.contents.files.isEmpty }) else {
            throw LuskoShareError.nothingToShare
        }

        if mustZip || (zip && (!single || first.isDirectory)) {
            let base = single ? (first.name as NSString).deletingPathExtension : strings.zipBaseName
            let input = staging.appendingPathComponent("in", isDirectory: true)
            try fill(input, with: items, isCancelled: isCancelled)
            let archive = try makeZip(input, to: staging.appendingPathComponent(base + ".zip"), isCancelled: isCancelled)
            return LuskoShareSource(uploads: [(archive, base + ".zip")], name: base + ".zip",
                                    isFolderLink: false, linkTarget: base + ".zip", leftOut: leftOut)
        }
        var uploads: [(local: URL, path: String)] = []
        for item in items {
            if !item.isDirectory {
                uploads.append((item.url, item.name))
                continue
            }
            for relative in item.contents.files {
                uploads.append((item.url.appendingPathComponent(relative), item.name + "/" + relative))
                if uploads.count > maxFiles { throw LuskoShareError.tooManyFiles }
            }
        }
        guard !uploads.isEmpty else { throw LuskoShareError.nothingToShare }
        if uploads.count > maxFiles { throw LuskoShareError.tooManyFiles }
        if let bad = uploads.first(where: { !LuskoSharePath.isRelative($0.path) }) {
            throw LuskoShareError.unreadable(bad.local.lastPathComponent)
        }
        let isFolderLink = !single || first.isDirectory
        return LuskoShareSource(uploads: uploads, name: displayName, isFolderLink: isFolderLink,
                                linkTarget: single ? first.name : "", leftOut: leftOut)
    }

    /// Dropbox and OneDrive ignore case, so two names that differ only in case would be one file there.
    private static func unique(_ name: String, taken: inout Set<String>) -> String {
        let stem = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var candidate = name, number = 2
        while !taken.insert(candidate.lowercased()).inserted {
            candidate = "\(stem) \(number)" + (ext.isEmpty ? "" : "." + ext)
            number += 1
        }
        return candidate
    }

    /// A copy of exactly what the walk found, to zip. Links are only ever the kept ones, written as links.
    private static func fill(_ input: URL, with items: [(url: URL, name: String, isDirectory: Bool, contents: Contents)],
                             isCancelled: () -> Bool) throws {
        let files = FileManager.default
        try files.createDirectory(at: input, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for item in items {
            let target = input.appendingPathComponent(item.name)
            do {
                if !item.isDirectory {
                    try files.copyItem(at: item.url, to: target)
                    unlock(target)
                    continue
                }
                try files.createDirectory(at: target, withIntermediateDirectories: false)
                for directory in item.contents.directories {
                    try files.createDirectory(at: target.appendingPathComponent(directory), withIntermediateDirectories: true)
                }
                for relative in item.contents.files {
                    if isCancelled() { throw LuskoShareError.cancelled }
                    try files.copyItem(at: item.url.appendingPathComponent(relative),
                                       to: target.appendingPathComponent(relative))
                    unlock(target.appendingPathComponent(relative))
                }
                for link in item.contents.links {
                    try files.createSymbolicLink(atPath: target.appendingPathComponent(link.path).path,
                                                 withDestinationPath: link.destination)
                }
            } catch let error as LuskoShareError {
                throw error
            } catch {
                throw LuskoShareError.unreadable(item.name)
            }
        }
    }

    /// The copy of a file locked in Finder is locked too, and Lusko could not delete it afterwards.
    private static func unlock(_ copy: URL) {
        try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: copy.path)
    }

    private static func makeZip(_ input: URL, to archive: URL, isCancelled: () -> Bool) throws -> URL {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--norsrc", "--noextattr", "--noqtn", input.path, archive.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw LuskoShareError.failed }
        while process.isRunning {
            if isCancelled() { process.terminate(); process.waitUntilExit(); throw LuskoShareError.cancelled }
            Thread.sleep(forTimeInterval: 0.05)
        }
        guard process.terminationStatus == 0 else { throw LuskoShareError.failed }
        return archive
    }
}

/// What one dropped folder or package holds, as paths inside it. The walk never goes through a link.
private struct Contents {
    var directories: [String] = []
    var files: [String] = []
    /// A package's own relative links, which only a zip can carry.
    var links: [(path: String, destination: String)] = []
    var leftOut = 0

    init() {}

    init(of root: URL, isCancelled: () -> Bool) throws {
        let manager = FileManager.default
        guard let walker = manager.enumerator(atPath: root.path) else {
            throw LuskoShareError.unreadable(root.lastPathComponent)
        }
        // The outermost package the walk is inside, as a path under `root` ("" is `root` itself).
        var package = Self.isPackage(root) ? "" : nil
        while let relative = walker.nextObject() as? String {
            if isCancelled() { throw LuskoShareError.cancelled }
            if let inside = package, !inside.isEmpty, !relative.hasPrefix(inside + "/") { package = nil }
            let url = root.appendingPathComponent(relative)
            switch walker.fileAttributes?[.type] as? FileAttributeType {
            case .typeDirectory?:
                // The enumerator passes silently over a folder it cannot open.
                guard manager.isReadableFile(atPath: url.path) else {
                    throw LuskoShareError.unreadable(url.lastPathComponent)
                }
                directories.append(relative)
                if package == nil, Self.isPackage(url) { package = relative }
            case .typeRegular?:
                if url.lastPathComponent != ".DS_Store" { files.append(relative) }
            case .typeSymbolicLink?:
                if let inside = package, let destination = try? manager.destinationOfSymbolicLink(atPath: url.path),
                   Self.stays(url, destination: destination, relative: relative, inside: inside, root: root) {
                    links.append((relative, destination))
                } else {
                    leftOut += 1
                }
            default:
                leftOut += 1
            }
        }
    }

    private static func isPackage(_ url: URL) -> Bool {
        // A framework is browsable in Finder, so it is not a "package" there, but it is built out of links.
        url.pathExtension.lowercased() == "framework"
            || (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true
    }

    /// True for a relative link that works, and still works, wherever its package is unpacked: the path it spells
    /// never climbs out of the package, and what it really resolves to is inside it too.
    private static func stays(_ link: URL, destination: String, relative: String, inside: String, root: URL) -> Bool {
        guard !destination.hasPrefix("/") else { return false }
        let below = inside.isEmpty ? relative : String(relative.dropFirst(inside.count + 1))
        var depth = below.split(separator: "/").count - 1
        for part in destination.split(separator: "/") where part != "." {
            depth += part == ".." ? -1 : 1
            if depth < 0 { return false }
        }
        let package = inside.isEmpty ? root : root.appendingPathComponent(inside)
        guard let target = realPath(link.path), let top = realPath(package.path) else { return false }
        return target == top || target.hasPrefix(top + "/")
    }

    private static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
