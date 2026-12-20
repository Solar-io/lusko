// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// A bounded list of the NAMES inside a zip or tar archive (docs/lusko/WPN-FILER-REBUILD.md §7 step 3). Foundation only, TEST-LINKED. It never
// unpacks anything, never decompresses, never mounts, and never reads more than `maxBytesRead` of the file: a zip is read from its central
// directory at the end, a tar from its 512-byte headers by seeking over the data. A compressed tar (.tar.gz) would need decompressing, so it
// is not listed (the caller then has the file's name only).

import Foundation

enum FilerArchiveListing {
    static let maxEntries = 200
    static let maxBytesRead = 1_048_576
    static let maxNameLength = 160
    static let extensions: Set<String> = ["zip", "tar"]

    struct Listing: Equatable {
        var names: [String]
        /// More entries than `names` shows.
        var truncated: Bool
        var kind: String
    }

    static func isArchive(extension ext: String) -> Bool { extensions.contains(ext.lowercased()) }

    /// The listing, or nil when the file is not a readable archive of a kind that can be listed without decompressing.
    static func listing(path: String) -> Listing? {
        var info = stat()
        guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_size > 0,
              let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let size = UInt64(info.st_size)
        if let zip = zipListing(handle, size: size) { return zip }
        return tarListing(handle, size: size)
    }

    /// A name made safe to show and to send as data: control characters and direction overrides removed, cut to length.
    /// macOS's own bookkeeping inside archives (AppleDouble files and the __MACOSX folder): not something the person put there.
    static func isMacMetadata(_ name: String) -> Bool {
        name.hasPrefix("__MACOSX/") || name.split(separator: "/").last.map { $0.hasPrefix("._") || $0 == ".DS_Store" } == true
    }

    static func clean(_ raw: String) -> String {
        let scalars = raw.unicodeScalars.filter { !LuskoOrganizerNames.isUnsafe($0) }
        return String(String.UnicodeScalarView(scalars)).prefix(maxNameLength).trimmingCharacters(in: .whitespaces)
    }

    // MARK: zip

    private static func u16(_ d: Data, _ o: Int) -> Int { Int(d[d.startIndex + o]) | Int(d[d.startIndex + o + 1]) << 8 }
    private static func u32(_ d: Data, _ o: Int) -> Int { u16(d, o) | u16(d, o + 2) << 16 }

    private static func zipListing(_ handle: FileHandle, size: UInt64) -> Listing? {
        let tail = min(size, 65_557)
        guard tail >= 22, (try? handle.seek(toOffset: size - tail)) != nil, let end = try? handle.read(upToCount: Int(tail)) else { return nil }
        // The end-of-central-directory record: "PK\5\6", searched from the back.
        var at = end.count - 22
        while at >= 0 {
            if end[end.startIndex + at] == 0x50, end[end.startIndex + at + 1] == 0x4B, end[end.startIndex + at + 2] == 5, end[end.startIndex + at + 3] == 6 { break }
            at -= 1
        }
        guard at >= 0 else { return nil }
        let total = u16(end, at + 10)
        let directorySize = u32(end, at + 12)
        let directoryOffset = u32(end, at + 16)
        guard directoryOffset >= 0, UInt64(directoryOffset) < size, directorySize > 0 else { return nil }
        let readSize = min(directorySize, maxBytesRead, Int(size) - directoryOffset)
        guard (try? handle.seek(toOffset: UInt64(directoryOffset))) != nil, let directory = try? handle.read(upToCount: readSize), directory.count >= 46 else { return nil }
        var names: [String] = []
        var cursor = 0
        while cursor + 46 <= directory.count, names.count < maxEntries {
            guard u32(directory, cursor) == 0x0201_4B50 else { break }
            let nameLength = u16(directory, cursor + 28), extra = u16(directory, cursor + 30), comment = u16(directory, cursor + 32)
            guard cursor + 46 + nameLength <= directory.count else { break }
            let nameData = directory.subdata(in: (directory.startIndex + cursor + 46)..<(directory.startIndex + cursor + 46 + nameLength))
            let name = clean(String(data: nameData, encoding: .utf8) ?? String(decoding: nameData, as: UTF8.self))
            if !name.isEmpty, !name.hasSuffix("/"), !isMacMetadata(name) { names.append(name) }
            cursor += 46 + nameLength + extra + comment
        }
        return Listing(names: names, truncated: total > names.count || names.count >= maxEntries, kind: "zip")
    }

    // MARK: tar

    private static func tarListing(_ handle: FileHandle, size: UInt64) -> Listing? {
        var names: [String] = []
        var offset: UInt64 = 0
        var truncated = false
        var spent = 0
        while offset + 512 <= size {
            guard (try? handle.seek(toOffset: offset)) != nil, let header = try? handle.read(upToCount: 512), header.count == 512 else { break }
            spent += 512
            if header.allSatisfy({ $0 == 0 }) { break }
            // A tar header must check out: its checksum field is the sum of its bytes with the field itself read as spaces.
            let storedField = String(decoding: header[148..<156], as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: " \0"))
            guard let stored = Int(storedField, radix: 8) else { return names.isEmpty ? nil : Listing(names: names, truncated: truncated, kind: "tar") }
            var sum = 0
            for (index, byte) in header.enumerated() { sum += (148..<156).contains(index) ? 32 : Int(byte) }
            guard sum == stored else { return names.isEmpty ? nil : Listing(names: names, truncated: truncated, kind: "tar") }
            let sizeField = String(decoding: header[124..<136], as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: " \0"))
            let entrySize = UInt64(sizeField, radix: 8) ?? 0
            let type = header[156]
            var name = String(decoding: header[0..<100].prefix { $0 != 0 }, as: UTF8.self)
            if header[257..<262] == Data("ustar".utf8) {
                let prefix = String(decoding: header[345..<500].prefix { $0 != 0 }, as: UTF8.self)
                if !prefix.isEmpty { name = prefix + "/" + name }
            }
            if (type == 0 || type == 0x30), !name.isEmpty {   // a regular file ('0' or NUL); folders, links and extension headers are skipped
                if names.count >= maxEntries { truncated = true; break }
                let cleaned = clean(name)
                if !cleaned.isEmpty, !isMacMetadata(cleaned) { names.append(cleaned) }
            }
            offset += 512 + ((entrySize + 511) / 512) * 512
            if spent >= maxBytesRead { truncated = true; break }
        }
        return names.isEmpty ? nil : Listing(names: names, truncated: truncated, kind: "tar")
    }
}
