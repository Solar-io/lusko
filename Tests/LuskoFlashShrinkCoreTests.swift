// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I8.1: the pure core of shrink (LuskoFlashCorePartition / LuskoFlashCoreShrinkPlan), driven
// through `./build.sh --test-suite=lusko-flash-shrink`. Images here are SPARSE in memory (only the
// bytes a table or a probe needs), built by a writer in THIS file that does not call the writers
// under test, so a writer bug cannot hide behind a reader that has the same bug.
// Every expectation is a hardcoded literal. Each case names its mutation (S-numbers from
// docs/plans/LUSKO_FLASH_SHRINK_DESIGN.md §6, driven by Tests/LuskoFlashShrinkMutations.sh).

import Foundation

/// A disk image that is mostly zeros: reads compose the declared regions over a zero background.
struct LuskoFlashSparseSource: LuskoFlashByteSource {
    var length: UInt64
    private(set) var regions: [(offset: UInt64, data: Data)] = []

    init(length: UInt64) { self.length = length }

    mutating func write(_ offset: UInt64, _ data: Data) { regions.append((offset, data)) }
    mutating func apply(_ writes: [LuskoFlashTableWrite]) { writes.forEach { write($0.offset, $0.data) } }

    func read(at offset: UInt64, count: Int) -> Data? {
        guard count >= 0, offset <= length, UInt64(count) <= length - offset else { return nil }
        var out = Data(count: count)
        let end = offset + UInt64(count)
        for region in regions {
            let regionEnd = region.offset + UInt64(region.data.count)
            let from = max(offset, region.offset), to = min(end, regionEnd)
            guard from < to else { continue }
            let source = region.data.startIndex + Int(from - region.offset)
            out.replaceSubrange(Int(from - offset)..<Int(to - offset), with: region.data[source..<source + Int(to - from)])
        }
        return out
    }
}

enum LuskoFlashShrinkFixtures {
    static let gib: UInt64 = 1 << 30

    /// First 2 KiB of an ext partition: a superblock at 1024.
    static func extProbe(blockSize: UInt64 = 4096, blocks: UInt64, compat: UInt32 = 0x3C, incompat: UInt32 = 0x2C2, roCompat: UInt32 = 0x46B) -> Data {
        var data = Data(count: 2048)
        let sb = 1024
        data.flashPutLE32(UInt32(truncatingIfNeeded: blocks), at: sb + 0x04)
        data.flashPutLE32(UInt32(blockSize.trailingZeroBitCount - 10), at: sb + 0x18)
        data[sb + 0x38] = 0x53
        data[sb + 0x39] = 0xEF
        data[sb + 0x3A] = 1
        data.flashPutLE32(compat, at: sb + 0x5C)
        data.flashPutLE32(incompat, at: sb + 0x60)
        data.flashPutLE32(roCompat, at: sb + 0x64)
        data.flashPutLE32(UInt32(truncatingIfNeeded: blocks >> 32), at: sb + 0x150)
        return data
    }

    /// 64 KiB + a bit of probe carrying only the given magic.
    static func magicProbe(_ bytes: [UInt8], at offset: Int) -> Data {
        var data = Data(count: LuskoFlashFSDetect.probeBytes)
        data.replaceSubrange(offset..<offset + bytes.count, with: bytes)
        return data
    }

    static let luks = magicProbe([0x4C, 0x55, 0x4B, 0x53, 0xBA, 0xBE], at: 0)
    static let lvm = magicProbe(Array("LABELONE".utf8), at: 512)
    static let btrfs = magicProbe(Array("_BHRfS_M".utf8), at: 65_600)
    static let xfs = magicProbe(Array("XFSB".utf8), at: 0)
    static let f2fs = magicProbe([0x10, 0x20, 0xF5, 0xF2], at: 1024)
    static let squashfs = magicProbe(Array("hsqs".utf8), at: 0)

    struct Part {
        var type: UInt8 = 0x83
        var start: UInt64
        var sectors: UInt64
        var probe: Data?
    }

    static func mbrSector(signature: UInt32, parts: [Part]) -> Data {
        var sector = Data(count: 512)
        for index in 0..<446 { sector[index] = UInt8(truncatingIfNeeded: index &* 7 &+ 3) }  // recognisable "boot code"
        sector.flashPutLE32(signature, at: 0x1B8)
        for (index, part) in parts.enumerated() {
            let at = 0x1BE + index * 16
            sector[at + 1] = 0xFE; sector[at + 2] = 0xFF; sector[at + 3] = 0xFF
            sector[at + 4] = part.type
            sector[at + 5] = 0xFE; sector[at + 6] = 0xFF; sector[at + 7] = 0xFF
            sector.flashPutLE32(UInt32(part.start), at: at + 8)
            sector.flashPutLE32(UInt32(part.sectors), at: at + 12)
        }
        sector[510] = 0x55; sector[511] = 0xAA
        return sector
    }

    static func mbrImage(signature: UInt32 = 0xA1B2_C3D4, parts: [Part], diskSectors: UInt64) -> LuskoFlashSparseSource {
        var image = LuskoFlashSparseSource(length: diskSectors * 512)
        image.write(0, mbrSector(signature: signature, parts: parts))
        for part in parts { if let probe = part.probe { image.write(part.start * 512, probe) } }
        return image
    }

    static let fatType = Data([0xA2, 0xA0, 0xD0, 0xEB, 0xE5, 0xB9, 0x33, 0x44, 0x87, 0xC0, 0x68, 0xB6, 0xB7, 0x26, 0x99, 0xC7])
    static let linuxType = Data([0xAF, 0x3D, 0xC6, 0x0F, 0x83, 0x84, 0x72, 0x47, 0x8E, 0x79, 0x3D, 0x69, 0xD8, 0x47, 0x7D, 0xE4])
    static let diskGUID = Data((0..<16).map { UInt8(0xD0 + $0) })
    static func uniqueGUID(_ n: UInt8) -> Data { Data((0..<16).map { UInt8(truncatingIfNeeded: Int(n) * 16 + $0 + 1) }) }

    struct GPTPart {
        var type: Data
        var unique: Data
        var first: UInt64
        var last: UInt64
        var probe: Data?
    }

    /// A conforming 512-byte-sector GPT with 128 entries, primary at LBA 1 and backup at the end.
    static func gptImage(parts: [GPTPart], diskSectors: UInt64, sectorSize: Int = 512) -> LuskoFlashSparseSource {
        var image = LuskoFlashSparseSource(length: diskSectors * UInt64(sectorSize))
        let ss = UInt64(sectorSize)
        var entries = Data(count: 128 * 128)
        for (index, part) in parts.enumerated() {
            let at = index * 128
            entries.replaceSubrange(at..<at + 16, with: part.type)
            entries.replaceSubrange(at + 16..<at + 32, with: part.unique)
            entries.flashPutLE64(part.first, at: at + 32)
            entries.flashPutLE64(part.last, at: at + 40)
            entries.flashPutLE64(index == 0 ? 0x8000_0000_0000_0001 : 0, at: at + 48)
            for (position, byte) in Array("part\(index + 1)".utf16).enumerated() { entries[at + 56 + position * 2] = UInt8(byte) }
        }
        let crcOfEntries = LuskoFlashCRC32.checksum(entries)
        let entrySectors = UInt64(128 * 128) / ss
        func header(my: UInt64, alternate: UInt64, entriesLBA: UInt64) -> Data {
            var h = Data(count: 92)
            h.replaceSubrange(0..<8, with: Data("EFI PART".utf8))
            h.flashPutLE32(0x0001_0000, at: 8)
            h.flashPutLE32(92, at: 12)
            h.flashPutLE64(my, at: 24)
            h.flashPutLE64(alternate, at: 32)
            h.flashPutLE64(34, at: 40)
            h.flashPutLE64(diskSectors - entrySectors - 2 + 0, at: 48)
            h.replaceSubrange(56..<72, with: diskGUID)
            h.flashPutLE64(entriesLBA, at: 72)
            h.flashPutLE32(128, at: 80)
            h.flashPutLE32(128, at: 84)
            h.flashPutLE32(crcOfEntries, at: 88)
            h.flashPutLE32(LuskoFlashCRC32.checksum(h), at: 16)
            var sector = Data(count: sectorSize)
            sector.replaceSubrange(0..<92, with: h)
            return sector
        }
        var protective = Data(count: 512)
        protective.flashPutLE32(0x1234_5678, at: 0x1B8)
        protective[0x1BE + 4] = 0xEE
        protective[0x1BE + 5] = 0xFF; protective[0x1BE + 6] = 0xFF; protective[0x1BE + 7] = 0xFF
        protective.flashPutLE32(1, at: 0x1BE + 8)
        protective.flashPutLE32(UInt32(min(diskSectors - 1, UInt64(UInt32.max))), at: 0x1BE + 12)
        protective[510] = 0x55; protective[511] = 0xAA
        image.write(0, protective)
        image.write(ss, header(my: 1, alternate: diskSectors - 1, entriesLBA: 2))
        image.write(2 * ss, entries)
        image.write((diskSectors - 1 - entrySectors) * ss, entries)
        image.write((diskSectors - 1) * ss, header(my: diskSectors - 1, alternate: 1, entriesLBA: diskSectors - 1 - entrySectors))
        for part in parts { if let probe = part.probe { image.write(part.first * ss, probe) } }
        return image
    }

    /// The standard Pi-style layout used throughout: 256 MiB FAT boot, then a 2 GiB ext4 root, on a 4 GiB disk.
    static let diskSectors: UInt64 = 8_388_608
    static func piMBR(signature: UInt32 = 0xA1B2_C3D4, rootBlocks: UInt64 = 524_288, rootProbe: Data? = nil) -> LuskoFlashSparseSource {
        mbrImage(signature: signature, parts: [
            Part(type: 0x0C, start: 8192, sectors: 524_288, probe: nil),
            Part(type: 0x83, start: 532_480, sectors: 4_194_304, probe: rootProbe ?? extProbe(blocks: rootBlocks)),
        ], diskSectors: diskSectors)
    }
    static func piGPT(rootProbe: Data? = nil) -> LuskoFlashSparseSource {
        gptImage(parts: [
            GPTPart(type: fatType, unique: uniqueGUID(1), first: 8192, last: 532_479, probe: nil),
            GPTPart(type: linuxType, unique: uniqueGUID(2), first: 532_480, last: 4_726_783, probe: rootProbe ?? extProbe(blocks: 524_288)),
        ], diskSectors: diskSectors)
    }
}

enum LuskoFlashShrinkCoreTests {
    typealias F = LuskoFlashShrinkFixtures

    static func candidate(_ image: LuskoFlashByteSource) -> LuskoFlashShrinkCandidate? {
        if case .candidate(let c) = LuskoFlashShrinkAssess.assess(source: image) { return c }
        return nil
    }
    static func refusal(_ image: LuskoFlashByteSource) -> LuskoFlashShrinkRefusal? {
        if case .refused(let r) = LuskoFlashShrinkAssess.assess(source: image) { return r }
        return nil
    }

    static func run(_ suite: TestSuite) -> Int {
        var count = 0
        func named(_ name: String, _ body: () -> Void) { count += 1; suite.run(name, body) }

        named("table.crc32Vectors") {
            suite.expect(LuskoFlashCRC32.checksum(Data("123456789".utf8)) == 0xCBF4_3926, "CRC-32 of the standard check string")
            suite.expect(LuskoFlashCRC32.checksum(Data()) == 0, "CRC-32 of nothing is 0")
            suite.expect(LuskoFlashCRC32.checksum(Data(count: 4)) == 0x2144_DF1C, "CRC-32 of four zero bytes")
        }

        named("table.mbrParse") {
            let mbr = LuskoMBR.parse(sector: F.mbrSector(signature: 0xA1B2_C3D4, parts: [F.Part(type: 0x0C, start: 8192, sectors: 524_288), F.Part(start: 532_480, sectors: 4_194_304)]))
            suite.expect(mbr?.diskSignature == 0xA1B2_C3D4, "disk signature is read from 0x1B8")
            suite.expect(mbr?.entries[0].type == 0x0C && mbr?.entries[0].startLBA == 8192 && mbr?.entries[0].sectors == 524_288, "entry 1")
            suite.expect(mbr?.entries[1].type == 0x83 && mbr?.entries[1].endLBA == 4_726_783, "entry 2 ends at start + size - 1")
            suite.expect(mbr?.entries[2].isEmpty == true && mbr?.entries[3].isEmpty == true, "unused entries are empty")
            var noSignature = F.mbrSector(signature: 1, parts: [])
            noSignature[510] = 0
            suite.expect(LuskoMBR.parse(sector: noSignature) == nil, "a sector without 0x55AA is not an MBR")
        }

        named("table.mbrSignaturePreserved") {  // S5
            let before = F.mbrSector(signature: 0xA1B2_C3D4, parts: [F.Part(type: 0x0C, start: 8192, sectors: 524_288), F.Part(start: 532_480, sectors: 4_194_304)])
            let after = LuskoMBR.patchingSize(sector: before, entry: 1, sectors: 1_325_056)
            suite.expect(after.flashLE32(0x1B8) == 0xA1B2_C3D4, "the disk signature is unchanged (PARTUUID=<sig>-02 must keep resolving)")
            let differing = (0..<512).filter { before[$0] != after[$0] }
            // Entry 2 starts at 0x1CE: CHS end is bytes +5...+7, size is +12...+15. The old size's low
            // bytes are 00 00 40 00 and the new ones 00 E0 14 00, so only the bytes that really differ show.
            suite.expect(differing.allSatisfy { ($0 >= 0x1CE + 5 && $0 < 0x1CE + 8) || ($0 >= 0x1CE + 12 && $0 < 0x1CE + 16) },
                         "only the CHS end and the size field of the root entry changed: \(differing)")
            suite.expect(after.flashLE32(0x1CE + 12) == 1_325_056 && after.flashLE32(0x1CE + 8) == 532_480, "size updated, start untouched")
            suite.expect(after[0x1CE + 5] == 0xFE && after[0x1CE + 6] == 0xFF && after[0x1CE + 7] == 0xFF, "CHS end becomes FE FF FF")
            suite.expect(Data(after[0..<446]) == Data(before[0..<446]) && after[510] == 0x55 && after[511] == 0xAA, "boot code and boot signature are untouched")
            suite.expect(Data(after[0x1BE..<0x1CE]) == Data(before[0x1BE..<0x1CE]), "the other entry is byte-identical")
        }

        named("table.mbrClamp2TiB") {  // S16
            suite.expect(LuskoMBR.clampedSectors(start: 2048, wanted: 1 << 33) == 4_294_965_247, "a root that would pass 2 TiB is clamped to 0xFFFFFFFF - start")
            suite.expect(LuskoMBR.clampedSectors(start: 2048, wanted: 1_000_000) == 1_000_000, "a small size passes through")
            suite.expect(LuskoMBR.expandedSectors(start: 2048, deviceSectors: 1 << 33) == 4_294_965_240, "expand onto a 4 TiB device clamps, then rounds down to 8 sectors")
            suite.expect(LuskoMBR.expandedSectors(start: 2048, deviceSectors: 100_000) == 97_952, "expand onto a small device fills it")
            suite.expect(LuskoMBR.expandedSectors(start: 2048, deviceSectors: 100_003) == 97_952, "the size is rounded DOWN to a multiple of 8")
            suite.expect(LuskoMBR.expandedSectors(start: 5000, deviceSectors: 4000) == 0, "a start beyond the device gives 0, not a wrapped size")
        }

        named("table.gptParseValid") {
            let image = F.piGPT()
            guard case .gpt(let gpt, let protective) = LuskoFlashDiskTable.read(source: image) else { suite.expect(false, "a valid GPT parses"); return }
            suite.expect(gpt.sectorSize == 512 && gpt.totalSectors == 8_388_608 && gpt.numEntries == 128 && gpt.entrySize == 128, "geometry")
            suite.expect(gpt.entries.count == 2 && gpt.entries[1].firstLBA == 532_480 && gpt.entries[1].lastLBA == 4_726_783, "two used entries with their LBAs")
            suite.expect(gpt.diskGUID == F.diskGUID && gpt.entries[1].uniqueGUID == F.uniqueGUID(2), "GUIDs")
            suite.expect(protective.entries.contains { $0.isGPTProtective }, "the protective MBR is reported")
            // Negative controls: the parser really checks what it claims to.
            var badEntries = F.piGPT(); badEntries.write(2 * 512 + 40, Data([0x99]))
            if case .gptInvalid(let error) = LuskoFlashDiskTable.read(source: badEntries) { suite.expect(error == .entriesCRC, "a flipped entry byte is an entries CRC error: \(error)") } else { suite.expect(false, "corrupt entries must not parse") }
            var badHeader = F.piGPT(); badHeader.write(512 + 48, Data([0x99]))
            if case .gptInvalid(let error) = LuskoFlashDiskTable.read(source: badHeader) { suite.expect(error == .headerCRC, "a flipped header byte is a header CRC error: \(error)") } else { suite.expect(false, "corrupt header must not parse") }
            var noBackup = F.piGPT(); noBackup.write((8_388_608 - 1) * 512, Data(count: 512))
            if case .gptInvalid(let error) = LuskoFlashDiskTable.read(source: noBackup) { suite.expect(error == .backupMissing, "a blank last sector is a missing backup: \(error)") } else { suite.expect(false, "a missing backup must not parse") }
        }

        // The shrunk GPT image for a given layout, built from the writers under test.
        func shrunkGPT(extraFreeMiB: Int = 256, minBlocks: UInt64 = 100_000) -> (image: LuskoFlashSparseSource, layout: LuskoFlashShrinkLayout, candidate: LuskoFlashShrinkCandidate)? {
            let source = F.piGPT()
            guard let c = candidate(source), let layout = LuskoFlashShrinkMath.layout(candidate: c, minBlocks: minBlocks, extraFreeMiB: extraFreeMiB) else { return nil }
            var image = source
            image.apply(LuskoFlashShrinkMath.tableWrites(candidate: c, layout: layout))
            image.length = layout.imageBytes
            return (image, layout, c)
        }

        named("table.gptLayoutNumbers") {
            guard let shrunk = shrunkGPT() else { suite.expect(false, "the Pi GPT layout shrinks"); return }
            suite.expect(shrunk.layout.targetBlocks == 165_632 && shrunk.layout.newRootSectors == 1_325_056, "target for min 100000 blocks + 256 MiB: \(shrunk.layout)")
            suite.expect(shrunk.layout.diskLastLBA == 1_859_583 && shrunk.layout.imageSectors == 1_859_584 && shrunk.layout.imageBytes == 952_107_008,
                         "last LBA is the root end + 33 sectors, rounded up to 1 MiB, minus 1: \(shrunk.layout)")
            guard case .gpt(let gpt, let protective) = LuskoFlashDiskTable.read(source: shrunk.image) else { suite.expect(false, "the shrunk image parses as GPT"); return }
            suite.expect(gpt.alternateLBA == 1_859_583 && gpt.lastUsableLBA == 1_859_550 && gpt.myLBA == 1, "primary header: alternate, last usable")
            suite.expect(gpt.entries[1].lastLBA == 1_857_535 && gpt.entries[1].firstLBA == 532_480, "root entry now ends at start + 1325056 - 1")
            suite.expect(protective.entries[0].sectors == 1_859_583, "the protective MBR covers the shrunk disk")
        }

        named("table.gptCrcValid") {  // S7
            guard let shrunk = shrunkGPT() else { suite.expect(false, "shrinks"); return }
            // `parse` verifies the primary header CRC, the entries CRC, the backup header CRC and the
            // backup entries CRC: a rewrite that leaves any of them stale does not parse.
            if case .gpt = LuskoFlashDiskTable.read(source: shrunk.image) { suite.expect(true, "ok") } else { suite.expect(false, "all four CRCs of the rewritten table must verify: \(LuskoFlashDiskTable.read(source: shrunk.image))") }
            let ss: UInt64 = 512
            let primary = shrunk.image.read(at: ss, count: 512)!
            let backup = shrunk.image.read(at: 1_859_583 * ss, count: 512)!
            var zeroedPrimary = Data(primary[0..<92]); let primaryCRC = zeroedPrimary.flashLE32(16); zeroedPrimary.flashPutLE32(0, at: 16)
            suite.expect(LuskoFlashCRC32.checksum(zeroedPrimary) == primaryCRC, "primary header CRC matches its contents")
            var zeroedBackup = Data(backup[0..<92]); let backupCRC = zeroedBackup.flashLE32(16); zeroedBackup.flashPutLE32(0, at: 16)
            suite.expect(LuskoFlashCRC32.checksum(zeroedBackup) == backupCRC, "backup header CRC matches its contents")
            suite.expect(primary.flashLE32(88) == backup.flashLE32(88), "both headers carry the same entries CRC")
            suite.expect(primary.flashLE32(88) != F.piGPT().read(at: ss, count: 512)!.flashLE32(88), "the entries CRC changed because an entry changed")
        }

        named("table.gptBackupAtEnd") {  // S6
            guard let shrunk = shrunkGPT() else { suite.expect(false, "shrinks"); return }
            let last = shrunk.image.length / 512 - 1
            let backup = shrunk.image.read(at: last * 512, count: 512)
            suite.expect(backup.map { Data($0[0..<8]) } == Data("EFI PART".utf8), "the backup header is the very last sector of the shrunk image")
            suite.expect(backup?.flashLE64(24) == last && backup?.flashLE64(32) == 1 && backup?.flashLE64(72) == last - 32, "backup header: my LBA, alternate = 1, entries at last - 32")
            suite.expect(shrunk.image.read(at: (last - 32) * 512 + 128 + 16, count: 16) == F.uniqueGUID(2), "the backup entry array sits just before the backup header")
            // The old end of the disk must not have been left holding a header: the image is simply cut there.
            suite.expect(shrunk.image.length == 952_107_008, "the shrunk image ends right after the backup header")
        }

        named("table.gptPartUUIDPreserved") {  // S8
            guard let shrunk = shrunkGPT(), case .gpt(let gpt, _) = LuskoFlashDiskTable.read(source: shrunk.image) else { suite.expect(false, "shrinks"); return }
            suite.expect(gpt.diskGUID == F.diskGUID, "the DiskGUID is unchanged")
            suite.expect(gpt.entries[0].uniqueGUID == F.uniqueGUID(1) && gpt.entries[1].uniqueGUID == F.uniqueGUID(2), "every UniquePartitionGUID is unchanged (PARTUUID= keeps resolving)")
            suite.expect(gpt.entries[0].typeGUID == F.fatType && gpt.entries[1].typeGUID == F.linuxType, "type GUIDs are unchanged")
            suite.expect(gpt.entries[0].firstLBA == 8192 && gpt.entries[0].lastLBA == 532_479 && gpt.entries[1].firstLBA == 532_480, "no other LBA moved")
            suite.expect(gpt.entries[0].attributes == 0x8000_0000_0000_0001, "attributes are unchanged")
            let nameBytes = gpt.rawEntries.subdata(in: 56..<56 + 10)
            suite.expect(nameBytes == Data([0x70, 0, 0x61, 0, 0x72, 0, 0x74, 0, 0x31, 0]), "the partition name is unchanged")
        }

        named("table.protectiveMBRClamp") {  // S16 (GPT side)
            let source = F.piGPT()
            guard case .gpt(let gpt, _) = LuskoFlashDiskTable.read(source: source), let sector0 = source.read(at: 0, count: 512) else { suite.expect(false, "parses"); return }
            let big = gpt.rewritten(entryIndex: 1, newEntryLastLBA: 4_726_783, diskLastLBA: 1 << 33, mbrSector: sector0)
            suite.expect(big[0].data.flashLE32(0x1BE + 12) == UInt32.max, "a protective MBR for a >2 TiB disk says 0xFFFFFFFF")
            suite.expect(big[0].data[0x1BE + 5] == 0xFF && big[0].data.flashLE32(0x1B8) == 0x1234_5678, "its CHS end and disk signature are untouched")
            let small = gpt.rewritten(entryIndex: 1, newEntryLastLBA: 4_726_783, diskLastLBA: 8_388_607, mbrSector: sector0)
            suite.expect(small[0].data.flashLE32(0x1BE + 12) == 8_388_607, "a small disk says its last LBA")
        }

        named("detect.magics") {
            suite.expect(LuskoFlashFSDetect.detect(probe: F.luks) == .luks, "LUKS")
            suite.expect(LuskoFlashFSDetect.detect(probe: F.lvm) == .lvm, "LVM2 label")
            suite.expect(LuskoFlashFSDetect.detect(probe: F.btrfs) == .btrfs, "btrfs")
            suite.expect(LuskoFlashFSDetect.detect(probe: F.xfs) == .xfs, "XFS")
            suite.expect(LuskoFlashFSDetect.detect(probe: F.f2fs) == .f2fs, "F2FS")
            suite.expect(LuskoFlashFSDetect.detect(probe: F.squashfs) == .squashfs, "SquashFS")
            suite.expect(LuskoFlashFSDetect.detect(probe: Data(count: LuskoFlashFSDetect.probeBytes)) == .other, "zeros are no filesystem")
            var padded = F.extProbe(blocks: 524_288); padded.append(Data(count: LuskoFlashFSDetect.probeBytes - padded.count))
            guard case .ext(let ext) = LuskoFlashFSDetect.detect(probe: padded) else { suite.expect(false, "ext4 detected"); return }
            suite.expect(ext.blockSize == 4096 && ext.blocksCount == 524_288 && ext.generation == 4 && !ext.isJournalDevice && !ext.needsRecovery, "ext4 superblock fields: \(ext)")
            let ext2 = LuskoExtInfo.parse(probe: F.extProbe(blockSize: 1024, blocks: 100, compat: 0x38, incompat: 0x2, roCompat: 0x1))
            suite.expect(ext2?.generation == 2 && ext2?.blockSize == 1024, "ext2: no journal, no extents")
            let ext3 = LuskoExtInfo.parse(probe: F.extProbe(blocks: 100, compat: 0x3C, incompat: 0x2, roCompat: 0x1))
            suite.expect(ext3?.generation == 3, "ext3: a journal without extents")
            let wide = LuskoExtInfo.parse(probe: F.extProbe(blocks: (3 << 32) | 5, incompat: 0x2C2 | 0x80))
            suite.expect(wide?.blocksCount == (3 << 32) | 5, "64bit filesystems carry the high block-count word")
            suite.expect(LuskoExtInfo.parse(probe: F.extProbe(blocks: 1, incompat: 0x2C2 | 0x8))?.isJournalDevice == true, "journal_dev is read")
            suite.expect(LuskoExtInfo.parse(probe: F.extProbe(blocks: 1, incompat: 0x2C2 | 0x4))?.needsRecovery == true, "needs_recovery is read")
        }

        named("detect.mbrCandidate") {
            guard let c = candidate(F.piMBR()) else { suite.expect(false, "a Pi MBR image is a shrink candidate: \(String(describing: refusal(F.piMBR())))"); return }
            suite.expect(c.tableKind == .mbr && c.entryIndex == 1 && c.startLBA == 532_480 && c.sectors == 4_194_304 && c.ext.blocksCount == 524_288, "the last partition is the candidate: \(c)")
            guard let g = candidate(F.piGPT()) else { suite.expect(false, "a Pi GPT image is a shrink candidate"); return }
            suite.expect(g.tableKind == .gpt && g.entryIndex == 1 && g.startLBA == 532_480 && g.sectors == 4_194_304, "GPT candidate: \(g)")
        }

        named("detect.unsupportedSkipped") {  // S11
            let cases: [(String, Data, LuskoFlashFSKind)] = [("btrfs", F.btrfs, .btrfs), ("xfs", F.xfs, .xfs), ("luks", F.luks, .luks), ("lvm", F.lvm, .lvm), ("f2fs", F.f2fs, .f2fs), ("squashfs", F.squashfs, .squashfs)]
            for (name, probe, kind) in cases {
                suite.expect(refusal(F.piMBR(rootProbe: probe)) == .notExt(kind), "\(name) as the last partition is refused as notExt(\(kind)): \(String(describing: refusal(F.piMBR(rootProbe: probe))))")
            }
            suite.expect(refusal(F.piGPT(rootProbe: F.btrfs)) == .notExt(.btrfs), "the same on GPT")
            suite.expect(refusal(F.piMBR(rootProbe: Data(count: 4096))) == .notExt(.other), "blank content is refused too")
        }

        named("detect.rootNotLastRefused") {  // S10
            // ext first, a FAT (no ext magic) AFTER it: only the last partition may be shrunk, so no shrink.
            let image = F.mbrImage(parts: [
                F.Part(start: 8192, sectors: 1_048_576, probe: F.extProbe(blocks: 131_072)),
                F.Part(type: 0x0C, start: 1_056_768, sectors: 524_288, probe: nil),
            ], diskSectors: 2_097_152)
            suite.expect(refusal(image) == .rootNotLast, "an ext partition followed by another partition is rootNotLast: \(String(describing: refusal(image)))")
            let gpt = F.gptImage(parts: [
                F.GPTPart(type: F.linuxType, unique: F.uniqueGUID(1), first: 8192, last: 1_056_767, probe: F.extProbe(blocks: 131_072)),
                F.GPTPart(type: F.fatType, unique: F.uniqueGUID(2), first: 1_056_768, last: 1_581_055, probe: nil),
            ], diskSectors: 2_097_152)
            suite.expect(refusal(gpt) == .rootNotLast, "and on GPT")
        }

        named("detect.logicalRefused") {  // S12
            // NOOBS-like: p2 is an extended container spanning the rest of the disk.
            let noobs = F.mbrImage(parts: [
                F.Part(type: 0x0C, start: 8192, sectors: 262_144, probe: nil),
                F.Part(type: 0x05, start: 270_336, sectors: 1_826_816, probe: nil),
            ], diskSectors: 2_097_152)
            suite.expect(refusal(noobs) == .logicalPartitions, "an extended container is refused: \(String(describing: refusal(noobs)))")
            // An extended entry that does not span the ext partition: only the explicit rule refuses it,
            // so a shrink that accepted logical layouts would plan this image.
            let beside = F.mbrImage(parts: [
                F.Part(type: 0x0F, start: 8192, sectors: 8192, probe: nil),
                F.Part(start: 20_480, sectors: 1_048_576, probe: F.extProbe(blocks: 131_072)),
            ], diskSectors: 2_097_152)
            suite.expect(refusal(beside) == .logicalPartitions, "any extended entry refuses the shrink: \(String(describing: refusal(beside)))")
            for type in [UInt8(0x05), 0x0F, 0x85] {
                let image = F.mbrImage(parts: [F.Part(type: type, start: 8192, sectors: 8192, probe: nil), F.Part(start: 20_480, sectors: 1_048_576, probe: F.extProbe(blocks: 131_072))], diskSectors: 2_097_152)
                suite.expect(refusal(image) == .logicalPartitions, "partition type \(String(type, radix: 16)) is an extended container")
            }
            suite.expect(candidate(F.mbrImage(parts: [F.Part(start: 20_480, sectors: 1_048_576, probe: F.extProbe(blocks: 131_072))], diskSectors: 2_097_152)) != nil, "control: the same ext partition without the extended entry is a candidate")
        }

        named("detect.otherRefusals") {
            var hybrid = F.piGPT(); var sector0 = hybrid.read(at: 0, count: 512)!
            sector0[0x1CE + 4] = 0x83; sector0.flashPutLE32(2048, at: 0x1CE + 8); sector0.flashPutLE32(2048, at: 0x1CE + 12)
            hybrid.write(0, sector0)
            suite.expect(refusal(hybrid) == .hybridMBR, "a protective entry next to a real one is a hybrid MBR")
            suite.expect(refusal(F.piGPT().withBadBackup()) == .gptInvalid(.backupMissing), "a GPT without its backup at the end is refused")
            suite.expect(refusal(LuskoFlashSparseSource(length: 1 << 20)) == .noPartitionTable, "an image with no table")
            suite.expect(refusal(F.mbrImage(parts: [], diskSectors: 2048)) == .noPartitions, "a table with no partitions")
            suite.expect(refusal(F.piMBR(rootProbe: F.extProbe(blocks: 100, incompat: 0x2C2 | 0x8))) == .journalDevice, "an external journal device")
            suite.expect(refusal(F.piMBR(rootBlocks: 524_289)) == .extLargerThanPartition, "an ext fs one block larger than its partition")
            suite.expect(candidate(F.piMBR(rootBlocks: 524_288)) != nil, "control: exactly the partition size is fine")
            suite.expect(refusal(F.mbrImage(parts: [F.Part(start: 100, sectors: 4000, probe: F.extProbe(blocks: 100)), F.Part(start: 3000, sectors: 4000, probe: F.extProbe(blocks: 100))], diskSectors: 8192)) == .overlappingPartitions, "overlapping partitions")
            suite.expect(refusal(F.mbrImage(parts: [F.Part(start: 100, sectors: 8000, probe: F.extProbe(blocks: 100))], diskSectors: 4000)) == .partitionBeyondImage, "a partition past the end of the image")
            let sector4k = F.gptImage(parts: [F.GPTPart(type: F.linuxType, unique: F.uniqueGUID(1), first: 256, last: 4000, probe: F.extProbe(blocks: 100))], diskSectors: 8192, sectorSize: 4096)
            suite.expect(refusal(sector4k) == .unsupportedSectorSize(4096), "a 4096-byte-sector image is parsed but not shrunk: \(String(describing: refusal(sector4k)))")
        }

        named("plan.targetBlocks") {
            suite.expect(LuskoFlashShrinkMath.targetBlocks(minBlocks: 100_000, blockSize: 4096, extraFreeMiB: 256) == 165_632, "min + 256 MiB, rounded up to 1 MiB")
            suite.expect(LuskoFlashShrinkMath.targetBlocks(minBlocks: 2_000_000, blockSize: 4096, extraFreeMiB: 0) == 2_100_224, "extra 0: the 5% margin applies")
            suite.expect(LuskoFlashShrinkMath.targetBlocks(minBlocks: 2_000_000, blockSize: 4096, extraFreeMiB: 256) == 2_100_224, "5% of 7.6 GiB beats 256 MiB")
            suite.expect(LuskoFlashShrinkMath.targetBlocks(minBlocks: 100_000, blockSize: 4096, extraFreeMiB: 99_999) == 1_148_672, "extra free space is clamped to 4096 MiB: \(LuskoFlashShrinkMath.targetBlocks(minBlocks: 100_000, blockSize: 4096, extraFreeMiB: 99_999))")
            suite.expect(LuskoFlashShrinkMath.targetBlocks(minBlocks: 100_000, blockSize: 4096, extraFreeMiB: -5) == 105_216, "a negative setting is treated as 0 and the 5% floor applies: \(LuskoFlashShrinkMath.targetBlocks(minBlocks: 100_000, blockSize: 4096, extraFreeMiB: -5))")
            suite.expect(LuskoFlashShrinkMath.targetBlocks(minBlocks: 50_001, blockSize: 1024, extraFreeMiB: 16) == 66_560, "1 KiB blocks: \(LuskoFlashShrinkMath.targetBlocks(minBlocks: 50_001, blockSize: 1024, extraFreeMiB: 16))")
        }

        named("plan.layoutAndAlreadyMinimal") {
            guard let mbr = candidate(F.piMBR()) else { suite.expect(false, "candidate"); return }
            let layout = LuskoFlashShrinkMath.layout(candidate: mbr, minBlocks: 100_000, extraFreeMiB: 256)
            suite.expect(layout?.imageSectors == 1_857_536 && layout?.imageBytes == 951_058_432 && layout?.newRootSectors == 1_325_056, "MBR image ends exactly at the root end: \(String(describing: layout))")
            suite.expect(LuskoFlashShrinkMath.layout(candidate: mbr, minBlocks: 500_000, extraFreeMiB: 256) == nil, "a filesystem already near its minimum is left alone")
            suite.expect(LuskoFlashShrinkMath.layout(candidate: mbr, minBlocks: 524_288, extraFreeMiB: 0) == nil, "min equal to the current size cannot shrink")
            if let layout {
                let writes = LuskoFlashShrinkMath.tableWrites(candidate: mbr, layout: layout)
                suite.expect(writes.count == 1 && writes[0].offset == 0 && writes[0].data.flashLE32(0x1CE + 12) == 1_325_056, "an MBR shrink rewrites sector 0 only")
            }
        }

        named("preflight.decisions") {
            let disk: UInt64 = 64_000_000_000, root: UInt64 = 60_000_000_000, gib = F.gib
            suite.expect(LuskoFlashSpace.decide(freeBytes: disk + root + gib, diskBytes: disk, rootPartitionBytes: root, shrink: true) == .ok, "exactly disk + root + 1 GiB is enough to shrink")
            suite.expect(LuskoFlashSpace.decide(freeBytes: disk + root + gib - 1, diskBytes: disk, rootPartitionBytes: root, shrink: true) == .withoutShrinkOnly, "one byte less offers a plain backup")
            suite.expect(LuskoFlashSpace.decide(freeBytes: disk + gib, diskBytes: disk, rootPartitionBytes: root, shrink: true) == .withoutShrinkOnly, "disk + 1 GiB is enough for a plain backup")
            suite.expect(LuskoFlashSpace.decide(freeBytes: disk + gib - 1, diskBytes: disk, rootPartitionBytes: root, shrink: true) == .refuse(neededBytes: 65_073_741_824), "less than that refuses and names the need")
            suite.expect(LuskoFlashSpace.decide(freeBytes: disk + gib, diskBytes: disk, rootPartitionBytes: root, shrink: false) == .ok, "no shrink: disk + 1 GiB")
            suite.expect(LuskoFlashSpace.decide(freeBytes: disk + gib - 1, diskBytes: disk, rootPartitionBytes: root, shrink: false) == .refuse(neededBytes: 65_073_741_824), "no shrink: one byte less refuses")
            suite.expect(LuskoFlashSpace.decideAfterRaw(freeBytes: 6_000_000_000 + 700_000_000 + 536_870_912, allocatedRootBytes: 6_000_000_000, estimatedTargetBytes: 700_000_000), "after the raw exists: allocated root + target + 512 MiB")
            suite.expect(!LuskoFlashSpace.decideAfterRaw(freeBytes: 6_000_000_000 + 700_000_000 + 536_870_911, allocatedRootBytes: 6_000_000_000, estimatedTargetBytes: 700_000_000), "one byte less is not")
        }

        named("preflight.refusesBeforeRead") {  // S18
            var reads: [Bool] = []
            let refused = LuskoFlashSpace.startIfRoom(freeBytes: 10_000_000_000, diskBytes: 64_000_000_000, rootPartitionBytes: 60_000_000_000, shrink: true) { reads.append($0) }
            suite.expect(refused == .refuse(neededBytes: 65_073_741_824) && reads.isEmpty, "no room: refused and the disk is NEVER read: \(reads)")
            let unknown = LuskoFlashSpace.startIfRoom(freeBytes: nil, diskBytes: 1, rootPartitionBytes: 1, shrink: true) { reads.append($0) }
            suite.expect(unknown == .refuse(neededBytes: 1_073_741_825) && reads.isEmpty, "free space that cannot be determined is a refusal, not a guess")
            let plain = LuskoFlashSpace.startIfRoom(freeBytes: 70_000_000_000, diskBytes: 64_000_000_000, rootPartitionBytes: 60_000_000_000, shrink: true) { reads.append($0) }
            suite.expect(plain == .withoutShrinkOnly && reads == [false], "room for a plain backup only: the read starts with shrink OFF: \(reads)")
            reads = []
            let roomy = LuskoFlashSpace.startIfRoom(freeBytes: 200_000_000_000, diskBytes: 64_000_000_000, rootPartitionBytes: 60_000_000_000, shrink: true) { reads.append($0) }
            suite.expect(roomy == .ok && reads == [true], "plenty of room: the read starts with shrink ON")
        }

        named("progress.parsing") {
            let line = LuskoFlashShrinkProgress.parseFsckLine("2 37 120 root.ext4")
            suite.expect(line?.pass == 2 && line?.current == 37 && line?.max == 120, "e2fsck -C 1 line")
            suite.expect(LuskoFlashShrinkProgress.parseFsckLine("Pass 1: Checking inodes, blocks, and sizes") == nil, "text lines are not progress")
            suite.expect(LuskoFlashShrinkProgress.parseFsckLine("1 0 0 x") == nil, "max 0 is rejected")
            suite.expectClose(LuskoFlashShrinkProgress.fsckFraction(pass: 3, current: 50, total: 100), 0.5, "pass 3 half done is 50%")
            suite.expectClose(LuskoFlashShrinkProgress.fsckFraction(pass: 5, current: 100, total: 100), 1.0, "last pass done is 100%")
            var resize = LuskoFlashResizeProgress()
            suite.expect(resize.feed("Resizing the filesystem on t.img to 25600 (4k) blocks.\n") == nil, "no progress before a pass begins")
            _ = resize.feed("Begin pass 2 (max = 10)\nBlock relocation             ")
            let half = resize.feed(String(repeating: "-", count: 40) + String(repeating: "\u{8}", count: 40) + String(repeating: "X", count: 20))
            suite.expectClose(half ?? -1, 0.3, "pass 2 of 5 with 20 of 40 X is 30%")
            let done = resize.feed(String(repeating: "X", count: 25))
            suite.expectClose(done ?? -1, 0.4, "the bar saturates at 40 X")
            let next = resize.feed("\nBegin pass 3 (max = 4)\nScanning inode table          XXXX")
            suite.expectClose(next ?? -1, (2.0 + 4.0 / 40) / 5, "a new pass resets the bar")
        }

        named("progress.overall") {
            var last = -1.0
            for phase in LuskoFlashShrinkPhase.allCases {
                for step in 0...10 {
                    let value = LuskoFlashShrinkProgress.overall(phase: phase, fraction: Double(step) / 10, includesReadDisk: true)
                    suite.expect(value >= last - 1e-12 && value >= 0 && value <= 1, "overall is monotonic in [0,1]: \(phase) \(step) \(value)")
                    last = value
                }
            }
            suite.expectClose(LuskoFlashShrinkProgress.overall(phase: .verify, fraction: 1, includesReadDisk: true), 1.0, "the last phase ends at 100%")
            suite.expectClose(LuskoFlashShrinkProgress.overall(phase: .extract, fraction: 0, includesReadDisk: true), 0.3, "extract starts after the 30% read")
            suite.expectClose(LuskoFlashShrinkProgress.overall(phase: .extract, fraction: 0, includesReadDisk: false), 0.0, "without a read phase extract starts at 0")
            suite.expectClose(LuskoFlashShrinkProgress.overall(phase: .verify, fraction: 1, includesReadDisk: false), 1.0, "and still ends at 100%")
            suite.expect(LuskoFlashShrinkPhase.allCases.reduce(0) { $0 + $1.weight } == 100, "weights sum to 100")
            suite.expect(LuskoFlashShrinkPhase.allCases.filter { $0.movesBytes } == [.readDisk, .extract, .compose], "only byte phases show speed and ETA")
        }

        return count
    }
}

private extension LuskoFlashSparseSource {
    /// The same image with its last sector blanked: no backup GPT header at the end.
    func withBadBackup() -> LuskoFlashSparseSource {
        var copy = self
        copy.write(length - 512, Data(count: 512))
        return copy
    }
}
