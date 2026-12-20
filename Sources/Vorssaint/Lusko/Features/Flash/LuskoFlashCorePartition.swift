// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I8.1 (docs/plans/LUSKO_FLASH_SHRINK_DESIGN.md §3, §5). The pure half of shrink and expand:
// MBR and GPT parse/write, CRC32, ext superblock, filesystem magic detection. Foundation only,
// no I/O of its own (bytes come through `LuskoFlashByteSource`), so it links into the app, the
// root helper (I8.4 reuses the writers for the device expand) and the test binary, and every one
// of them rewrites a partition table the same way.
//
// What the writers promise (each one is a named test and a named mutation):
//  - an MBR rewrite changes the root entry's size and CHS end and NOTHING else, so the disk
//    signature survives and `PARTUUID=<sig>-02` still resolves;
//  - a GPT rewrite keeps the DiskGUID and every UniquePartitionGUID, recomputes both CRCs, and
//    puts the backup header and entries at the new last LBA.

import Foundation

// MARK: - Bytes

/// Random-access read of an image. `read` returns exactly `count` bytes or nil.
protocol LuskoFlashByteSource {
    var length: UInt64 { get }
    func read(at offset: UInt64, count: Int) -> Data?
}

/// An in-memory image, for tests and for the table sectors the writers produce.
struct LuskoFlashDataSource: LuskoFlashByteSource {
    var data: Data
    var length: UInt64 { UInt64(data.count) }
    func read(at offset: UInt64, count: Int) -> Data? {
        guard count >= 0, offset <= UInt64(data.count), UInt64(count) <= UInt64(data.count) - offset else { return nil }
        let start = data.startIndex + Int(offset)
        return Data(data[start..<start + count])
    }
}

/// One positioned write produced by a table rewrite.
struct LuskoFlashTableWrite: Equatable {
    var offset: UInt64
    var data: Data
}

extension Data {
    func flashLE16(_ offset: Int) -> UInt16 {
        UInt16(self[startIndex + offset]) | UInt16(self[startIndex + offset + 1]) << 8
    }
    func flashLE32(_ offset: Int) -> UInt32 {
        var value: UInt32 = 0
        for byte in 0..<4 { value |= UInt32(self[startIndex + offset + byte]) << UInt32(8 * byte) }
        return value
    }
    func flashLE64(_ offset: Int) -> UInt64 {
        var value: UInt64 = 0
        for byte in 0..<8 { value |= UInt64(self[startIndex + offset + byte]) << UInt64(8 * byte) }
        return value
    }
    mutating func flashPutLE32(_ value: UInt32, at offset: Int) {
        for byte in 0..<4 { self[startIndex + offset + byte] = UInt8(truncatingIfNeeded: value >> UInt32(8 * byte)) }
    }
    mutating func flashPutLE64(_ value: UInt64, at offset: Int) {
        for byte in 0..<8 { self[startIndex + offset + byte] = UInt8(truncatingIfNeeded: value >> UInt64(8 * byte)) }
    }
}

// MARK: - CRC32

/// CRC-32/ISO-HDLC (the GPT CRC): reflected, polynomial 0xEDB88320, init and xorout 0xFFFFFFFF.
enum LuskoFlashCRC32 {
    private static let table: [UInt32] = (0..<256).map { index in
        var value = UInt32(index)
        for _ in 0..<8 { value = value & 1 == 1 ? (value >> 1) ^ 0xEDB8_8320 : value >> 1 }
        return value
    }

    static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data { crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFF_FFFF
    }
}

// MARK: - MBR

struct LuskoMBREntry: Equatable {
    var index: Int
    var status: UInt8
    var type: UInt8
    var startLBA: UInt32
    var sectors: UInt32

    var isEmpty: Bool { type == 0 }
    /// 0x05 CHS extended, 0x0F LBA extended, 0x85 Linux extended: the container of logical partitions.
    var isExtended: Bool { type == 0x05 || type == 0x0F || type == 0x85 }
    var isGPTProtective: Bool { type == 0xEE }
    /// Last sector of the partition (inclusive). Only meaningful when `sectors > 0`.
    var endLBA: UInt64 { UInt64(startLBA) + UInt64(max(sectors, 1)) - 1 }
}

struct LuskoMBR: Equatable {
    static let diskSignatureOffset = 0x1B8
    static let entryTableOffset = 0x1BE
    static let entrySize = 16

    var diskSignature: UInt32
    var entries: [LuskoMBREntry]

    /// nil when the sector is too short or has no 0x55AA boot signature.
    static func parse(sector: Data) -> LuskoMBR? {
        guard sector.count >= 512, sector[sector.startIndex + 510] == 0x55, sector[sector.startIndex + 511] == 0xAA else { return nil }
        let entries = (0..<4).map { index -> LuskoMBREntry in
            let at = entryTableOffset + index * entrySize
            return LuskoMBREntry(index: index, status: sector[sector.startIndex + at], type: sector[sector.startIndex + at + 4],
                                 startLBA: sector.flashLE32(at + 8), sectors: sector.flashLE32(at + 12))
        }
        return LuskoMBR(diskSignature: sector.flashLE32(diskSignatureOffset), entries: entries)
    }

    /// The same sector with ONE entry's size changed, and nothing else: the disk signature, the
    /// boot code, the other entries and the start LBA are byte-identical (a changed signature would
    /// break `PARTUUID=<sig>-02` in cmdline.txt and fstab). The CHS end becomes FE FF FF ("use LBA").
    static func patchingSize(sector: Data, entry: Int, sectors: UInt32, rewriteCHSEnd: Bool = true) -> Data {
        var out = Data(sector)
        let at = entryTableOffset + entry * entrySize
        if rewriteCHSEnd {
            out[out.startIndex + at + 5] = 0xFE
            out[out.startIndex + at + 6] = 0xFF
            out[out.startIndex + at + 7] = 0xFF
        }
        out.flashPutLE32(sectors, at: at + 12)
        return out
    }

    /// A 32-bit sector count cannot describe more than 2 TiB: clamp instead of wrapping.
    static func clampedSectors(start: UInt64, wanted: UInt64) -> UInt32 {
        let room = UInt64(UInt32.max) - min(start, UInt64(UInt32.max))
        return UInt32(min(wanted, room))
    }

    /// Size of the last partition after an expand onto a `deviceSectors` device: to the end of the
    /// device, clamped to 32 bits, rounded down to 8 sectors (a 4 KiB boundary).
    static func expandedSectors(start: UInt64, deviceSectors: UInt64) -> UInt32 {
        let toEnd = deviceSectors > start ? deviceSectors - start : 0
        let size = UInt64(clampedSectors(start: start, wanted: toEnd))
        return UInt32(size - size % 8)
    }
}

// MARK: - GPT

enum LuskoGPTError: Error, Equatable {
    case badSignature
    case badHeader
    case headerCRC
    case entriesCRC
    case backupMissing
    case backupMismatch
}

struct LuskoGPTEntry: Equatable {
    var index: Int
    var typeGUID: Data
    var uniqueGUID: Data
    var firstLBA: UInt64
    var lastLBA: UInt64
    var attributes: UInt64

    var isUsed: Bool { typeGUID.contains { $0 != 0 } }
}

struct LuskoGPT: Equatable {
    static let signature = Data("EFI PART".utf8)

    var sectorSize: Int
    /// The primary header's first `headerSize` bytes, exactly as read.
    var headerBytes: Data
    var myLBA: UInt64
    var alternateLBA: UInt64
    var firstUsableLBA: UInt64
    var lastUsableLBA: UInt64
    var diskGUID: Data
    var entriesLBA: UInt64
    var numEntries: Int
    var entrySize: Int
    var entriesCRC: UInt32
    /// The whole entry array exactly as read (including empty entries).
    var rawEntries: Data
    var totalSectors: UInt64

    var entries: [LuskoGPTEntry] {
        (0..<numEntries).map { entry(at: $0) }.filter { $0.isUsed }
    }

    var entriesSectors: UInt64 {
        (UInt64(numEntries * entrySize) + UInt64(sectorSize) - 1) / UInt64(sectorSize)
    }

    func entry(at index: Int) -> LuskoGPTEntry {
        let at = rawEntries.startIndex + index * entrySize
        return LuskoGPTEntry(index: index, typeGUID: Data(rawEntries[at..<at + 16]), uniqueGUID: Data(rawEntries[at + 16..<at + 32]),
                             firstLBA: rawEntries.flashLE64(index * entrySize + 32), lastLBA: rawEntries.flashLE64(index * entrySize + 40),
                             attributes: rawEntries.flashLE64(index * entrySize + 48))
    }

    // MARK: parse

    private struct Header {
        var bytes: Data
        var myLBA: UInt64
        var alternateLBA: UInt64
        var firstUsable: UInt64
        var lastUsable: UInt64
        var diskGUID: Data
        var entriesLBA: UInt64
        var numEntries: Int
        var entrySize: Int
        var entriesCRC: UInt32
    }

    private static func readHeader(_ source: LuskoFlashByteSource, lba: UInt64, sectorSize: Int) -> Result<Header, LuskoGPTError> {
        let (offset, overflow) = lba.multipliedReportingOverflow(by: UInt64(sectorSize))
        guard !overflow, let sector = source.read(at: offset, count: sectorSize) else { return .failure(.badHeader) }
        guard Data(sector[0..<8]) == signature else { return .failure(.badSignature) }
        let headerSize = Int(sector.flashLE32(12))
        guard headerSize >= 92, headerSize <= sectorSize else { return .failure(.badHeader) }
        var zeroed = Data(sector[0..<headerSize])
        let stored = zeroed.flashLE32(16)
        zeroed.flashPutLE32(0, at: 16)
        guard LuskoFlashCRC32.checksum(zeroed) == stored else { return .failure(.headerCRC) }
        let numEntries = Int(sector.flashLE32(80))
        let entrySize = Int(sector.flashLE32(84))
        guard entrySize >= 128, entrySize <= 4096, entrySize % 8 == 0, numEntries > 0, numEntries <= 4096,
              numEntries * entrySize <= 1 << 20 else { return .failure(.badHeader) }
        return .success(Header(bytes: Data(sector[0..<headerSize]), myLBA: sector.flashLE64(24), alternateLBA: sector.flashLE64(32),
                               firstUsable: sector.flashLE64(40), lastUsable: sector.flashLE64(48), diskGUID: Data(sector[56..<72]),
                               entriesLBA: sector.flashLE64(72), numEntries: numEntries, entrySize: entrySize, entriesCRC: sector.flashLE32(88)))
    }

    private static func readEntries(_ source: LuskoFlashByteSource, header: Header, sectorSize: Int) -> Data? {
        let (offset, overflow) = header.entriesLBA.multipliedReportingOverflow(by: UInt64(sectorSize))
        guard !overflow else { return nil }
        return source.read(at: offset, count: header.numEntries * header.entrySize)
    }

    /// Full validation: primary header and entries CRC, backup header and entries CRC, and that the
    /// backup matches the primary and sits at the very end of the image.
    static func parse(source: LuskoFlashByteSource, sectorSize: Int) -> Result<LuskoGPT, LuskoGPTError> {
        guard sectorSize > 0, source.length % UInt64(sectorSize) == 0, source.length >= UInt64(sectorSize) * 4 else { return .failure(.badHeader) }
        let total = source.length / UInt64(sectorSize)
        let primary: Header
        switch readHeader(source, lba: 1, sectorSize: sectorSize) {
        case .failure(let error): return .failure(error)
        case .success(let header): primary = header
        }
        guard primary.myLBA == 1, primary.entriesLBA >= 2, primary.firstUsable <= primary.lastUsable, primary.lastUsable < total else { return .failure(.badHeader) }
        guard let entries = readEntries(source, header: primary, sectorSize: sectorSize) else { return .failure(.badHeader) }
        guard LuskoFlashCRC32.checksum(entries) == primary.entriesCRC else { return .failure(.entriesCRC) }

        guard primary.alternateLBA == total - 1 else { return .failure(.backupMissing) }
        let backup: Header
        switch readHeader(source, lba: primary.alternateLBA, sectorSize: sectorSize) {
        case .failure(let error): return .failure(error == .badSignature ? .backupMissing : error)
        case .success(let header): backup = header
        }
        guard backup.myLBA == primary.alternateLBA, backup.alternateLBA == 1, backup.diskGUID == primary.diskGUID,
              backup.numEntries == primary.numEntries, backup.entrySize == primary.entrySize,
              backup.entriesCRC == primary.entriesCRC else { return .failure(.backupMismatch) }
        guard let backupEntries = readEntries(source, header: backup, sectorSize: sectorSize),
              LuskoFlashCRC32.checksum(backupEntries) == backup.entriesCRC, backupEntries == entries else { return .failure(.backupMismatch) }

        return .success(LuskoGPT(sectorSize: sectorSize, headerBytes: primary.bytes, myLBA: primary.myLBA, alternateLBA: primary.alternateLBA,
                                 firstUsableLBA: primary.firstUsable, lastUsableLBA: primary.lastUsable, diskGUID: primary.diskGUID,
                                 entriesLBA: primary.entriesLBA, numEntries: primary.numEntries, entrySize: primary.entrySize,
                                 entriesCRC: primary.entriesCRC, rawEntries: entries, totalSectors: total))
    }

    // MARK: write

    /// `lastLBA` of a shrunk disk: the partition end, then the backup entries and header, rounded up
    /// to a 1 MiB boundary (2048 sectors of 512 bytes).
    static func shrunkLastLBA(partitionEndLBA: UInt64, entriesSectors: UInt64) -> UInt64 {
        let needed = partitionEndLBA + 1 + entriesSectors + 1
        let aligned = (needed + 2047) / 2048 * 2048
        return aligned - 1
    }

    /// Everything the disk end needs after one partition's last LBA changed and the disk's last LBA
    /// moved to `diskLastLBA`. DiskGUID, every UniquePartitionGUID, type GUIDs, names and attributes
    /// are carried over untouched; only the CRCs, the LBA fields and the one entry's last LBA change.
    func rewritten(entryIndex: Int, newEntryLastLBA: UInt64, diskLastLBA: UInt64, mbrSector: Data) -> [LuskoFlashTableWrite] {
        var entries = rawEntries
        let at = entries.startIndex + entryIndex * entrySize
        let lastLBABytes = (0..<8).map { UInt8(truncatingIfNeeded: newEntryLastLBA >> UInt64(8 * $0)) }
        entries.replaceSubrange(at + 40..<at + 48, with: lastLBABytes)
        let entriesCRC = LuskoFlashCRC32.checksum(entries)

        let lastUsable = diskLastLBA - entriesSectors - 1
        let backupEntriesLBA = diskLastLBA - entriesSectors
        func header(myLBA: UInt64, alternateLBA: UInt64, entriesLBA: UInt64) -> Data {
            var h = headerBytes
            h.flashPutLE32(0, at: 16)
            h.flashPutLE64(myLBA, at: 24)
            h.flashPutLE64(alternateLBA, at: 32)
            h.flashPutLE64(lastUsable, at: 48)
            h.flashPutLE64(entriesLBA, at: 72)
            h.flashPutLE32(entriesCRC, at: 88)
            let crc = LuskoFlashCRC32.checksum(h)
            h.flashPutLE32(crc, at: 16)
            var sector = Data(count: sectorSize)
            sector.replaceSubrange(0..<h.count, with: h)
            return sector
        }
        let primaryHeader = header(myLBA: 1, alternateLBA: diskLastLBA, entriesLBA: entriesLBA)
        let backupHeader = header(myLBA: diskLastLBA, alternateLBA: 1, entriesLBA: backupEntriesLBA)

        // Protective MBR: its 0xEE entry covers the disk (clamped to 32 bits).
        var protective = mbrSector
        if let mbr = LuskoMBR.parse(sector: mbrSector), let ee = mbr.entries.first(where: { $0.isGPTProtective }) {
            // A protective entry keeps its CHS end (FF FF FF by convention); only the size field moves.
            protective = LuskoMBR.patchingSize(sector: mbrSector, entry: ee.index, sectors: UInt32(min(diskLastLBA, UInt64(UInt32.max))), rewriteCHSEnd: false)
        }

        let ss = UInt64(sectorSize)
        return [
            LuskoFlashTableWrite(offset: 0, data: protective),
            LuskoFlashTableWrite(offset: ss, data: primaryHeader),
            LuskoFlashTableWrite(offset: entriesLBA * ss, data: entries),
            LuskoFlashTableWrite(offset: backupEntriesLBA * ss, data: entries),
            LuskoFlashTableWrite(offset: diskLastLBA * ss, data: backupHeader),
        ]
    }
}

// MARK: - Table

enum LuskoFlashTableKind: Equatable { case mbr, gpt }

/// What the first sectors of an image say.
enum LuskoFlashDiskTable {
    case mbr(LuskoMBR)
    case gpt(LuskoGPT, protective: LuskoMBR)
    case none
    case gptInvalid(LuskoGPTError)
    /// A protective 0xEE entry next to real partition entries: refused, never rewritten.
    case hybrid

    static func read(source: LuskoFlashByteSource) -> LuskoFlashDiskTable {
        guard let sector0 = source.read(at: 0, count: 512), let mbr = LuskoMBR.parse(sector: sector0) else { return .none }
        guard mbr.entries.contains(where: { $0.isGPTProtective }) else { return .mbr(mbr) }
        if mbr.entries.contains(where: { !$0.isEmpty && !$0.isGPTProtective }) { return .hybrid }
        var firstError = LuskoGPTError.badSignature
        for sectorSize in [512, 4096] {
            switch LuskoGPT.parse(source: source, sectorSize: sectorSize) {
            case .success(let gpt): return .gpt(gpt, protective: mbr)
            case .failure(let error):
                // A 4096 probe of a 512-byte-sector image fails on the signature; report the 512 verdict.
                if sectorSize == 512 { firstError = error }
            }
        }
        return .gptInvalid(firstError)
    }
}

// MARK: - Filesystem detection

struct LuskoExtInfo: Equatable {
    var blockSize: UInt64
    var blocksCount: UInt64
    var featureCompat: UInt32
    var featureIncompat: UInt32
    var featureRoCompat: UInt32
    var state: UInt16

    static let incompatJournalDev: UInt32 = 0x0008
    static let incompatNeedsRecovery: UInt32 = 0x0004
    static let incompat64Bit: UInt32 = 0x0080
    static let compatHasJournal: UInt32 = 0x0004
    static let incompatExtents: UInt32 = 0x0040

    var isJournalDevice: Bool { featureIncompat & Self.incompatJournalDev != 0 }
    var needsRecovery: Bool { featureIncompat & Self.incompatNeedsRecovery != 0 }
    var bytes: UInt64 { blocksCount * blockSize }
    /// ext2 has no journal, ext3 has one without extents, ext4 has extents.
    var generation: Int {
        if featureIncompat & Self.incompatExtents != 0 { return 4 }
        return featureCompat & Self.compatHasJournal != 0 ? 3 : 2
    }

    /// The superblock sits 1024 bytes in; `probe` is the partition's first bytes.
    static func parse(probe: Data) -> LuskoExtInfo? {
        guard probe.count >= 2048, probe.flashLE16(1024 + 0x38) == 0xEF53 else { return nil }
        let logBlockSize = probe.flashLE32(1024 + 0x18)
        guard logBlockSize <= 6 else { return nil }
        let incompat = probe.flashLE32(1024 + 0x60)
        var blocks = UInt64(probe.flashLE32(1024 + 0x04))
        if incompat & incompat64Bit != 0 { blocks |= UInt64(probe.flashLE32(1024 + 0x150)) << 32 }
        return LuskoExtInfo(blockSize: 1024 << UInt64(logBlockSize), blocksCount: blocks, featureCompat: probe.flashLE32(1024 + 0x5C),
                            featureIncompat: incompat, featureRoCompat: probe.flashLE32(1024 + 0x64), state: probe.flashLE16(1024 + 0x3A))
    }
}

enum LuskoFlashFSKind: Equatable {
    case ext(LuskoExtInfo)
    case btrfs, xfs, luks, lvm, f2fs, squashfs
    /// A filesystem or content this code does not recognise (FAT, NTFS, swap, blank, ...).
    case other

    var label: String {
        switch self {
        case .ext(let info): return "ext\(info.generation)"
        case .btrfs: return "btrfs"
        case .xfs: return "XFS"
        case .luks: return "LUKS"
        case .lvm: return "LVM"
        case .f2fs: return "F2FS"
        case .squashfs: return "SquashFS"
        case .other: return "an unrecognised filesystem"
        }
    }
}

enum LuskoFlashFSDetect {
    /// Bytes `detect` needs from the start of a partition (the btrfs magic is the furthest, at 65600).
    static let probeBytes = 65_608

    /// By magic only. Containers (LUKS, LVM) are checked first: an encrypted or logical volume's
    /// header can look like nothing else, but they must never be mistaken for a bare filesystem.
    static func detect(probe: Data) -> LuskoFlashFSKind {
        func has(_ bytes: [UInt8], at offset: Int) -> Bool {
            guard probe.count >= offset + bytes.count else { return false }
            return probe[probe.startIndex + offset..<probe.startIndex + offset + bytes.count].elementsEqual(bytes)
        }
        if has([0x4C, 0x55, 0x4B, 0x53, 0xBA, 0xBE], at: 0) { return .luks }
        if has(Array("LABELONE".utf8), at: 512) { return .lvm }
        if has(Array("hsqs".utf8), at: 0) { return .squashfs }
        if has(Array("XFSB".utf8), at: 0) { return .xfs }
        if has(Array("_BHRfS_M".utf8), at: 65_600) { return .btrfs }
        if has([0x10, 0x20, 0xF5, 0xF2], at: 1024) { return .f2fs }
        if let ext = LuskoExtInfo.parse(probe: probe) { return .ext(ext) }
        return .other
    }
}
