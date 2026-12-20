// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I8.1 (docs/plans/LUSKO_FLASH_SHRINK_DESIGN.md §3, §5). The decisions of a shrink, as pure
// functions: may this image be shrunk at all (and if not, why), how small, what the partition table
// becomes, whether there is room on the volume, and how helper progress is read. No I/O except
// through `LuskoFlashByteSource`; the runner that does the work is LuskoFlashShrinkSession.

import Foundation

// MARK: - Refusals

/// Why a shrink was not attempted. The backup itself still completes and the raw image is kept.
enum LuskoFlashShrinkRefusal: Equatable {
    case noPartitionTable
    case hybridMBR
    case gptInvalid(LuskoGPTError)
    case unsupportedSectorSize(Int)
    case noPartitions
    case logicalPartitions
    case overlappingPartitions
    case partitionBeyondImage
    /// The last partition is not ext2/3/4.
    case notExt(LuskoFlashFSKind)
    /// An ext partition exists but another partition lies after it: only the last one can shrink.
    case rootNotLast
    case journalDevice
    case extLargerThanPartition

    var message: String {
        switch self {
        case .noPartitionTable: return "The image has no MBR or GPT partition table."
        case .hybridMBR: return "The image has a hybrid MBR, which cannot be resized safely."
        case .gptInvalid: return "The GPT partition table is damaged or its backup does not match."
        case .unsupportedSectorSize(let size): return "Sector size \(size) is not supported for shrinking."
        case .noPartitions: return "The image has no partitions."
        case .logicalPartitions: return "The image uses extended and logical partitions (for example NOOBS or PINN), which cannot be shrunk."
        case .overlappingPartitions: return "Partitions in the image overlap."
        case .partitionBeyondImage: return "A partition extends past the end of the image."
        case .notExt(let kind): return "The last partition is \(kind.label), and only ext2, ext3 and ext4 can be shrunk."
        case .rootNotLast: return "The ext partition is not the last one, so the image cannot be shrunk."
        case .journalDevice: return "The last partition is an external ext journal device."
        case .extLargerThanPartition: return "The filesystem claims to be larger than its partition."
        }
    }
}

// MARK: - Assessment

struct LuskoFlashShrinkCandidate {
    var tableKind: LuskoFlashTableKind
    var table: LuskoFlashDiskTable
    /// Sector 0 exactly as read: the writers patch it, they never rebuild it.
    var mbrSector: Data
    var sectorSize: Int
    /// Index into the MBR entries (0...3) or the GPT entry array.
    var entryIndex: Int
    var startLBA: UInt64
    var sectors: UInt64
    var ext: LuskoExtInfo
    var diskSectors: UInt64

    var startByte: UInt64 { startLBA * UInt64(sectorSize) }
    var partitionBytes: UInt64 { sectors * UInt64(sectorSize) }
}

enum LuskoFlashShrinkAssessment {
    case candidate(LuskoFlashShrinkCandidate)
    case refused(LuskoFlashShrinkRefusal)
}

enum LuskoFlashShrinkAssess {
    private struct Part {
        var entryIndex: Int
        var startLBA: UInt64
        var sectors: UInt64
        var endLBA: UInt64 { startLBA + sectors - 1 }
    }

    static func assess(source: LuskoFlashByteSource) -> LuskoFlashShrinkAssessment {
        let table = LuskoFlashDiskTable.read(source: source)
        let sectorSize: Int
        let kind: LuskoFlashTableKind
        var parts: [Part] = []
        switch table {
        case .none: return .refused(.noPartitionTable)
        case .hybrid: return .refused(.hybridMBR)
        case .gptInvalid(let error): return .refused(.gptInvalid(error))
        case .mbr(let mbr):
            sectorSize = 512
            kind = .mbr
            if mbr.entries.contains(where: { $0.isExtended }) { return .refused(.logicalPartitions) }
            parts = mbr.entries.filter { !$0.isEmpty && $0.sectors > 0 }.map { Part(entryIndex: $0.index, startLBA: UInt64($0.startLBA), sectors: UInt64($0.sectors)) }
        case .gpt(let gpt, _):
            sectorSize = gpt.sectorSize
            kind = .gpt
            parts = gpt.entries.filter { $0.lastLBA >= $0.firstLBA }.map { Part(entryIndex: $0.index, startLBA: $0.firstLBA, sectors: $0.lastLBA - $0.firstLBA + 1) }
        }
        guard sectorSize == 512 else { return .refused(.unsupportedSectorSize(sectorSize)) }
        guard !parts.isEmpty else { return .refused(.noPartitions) }
        let diskSectors = source.length / UInt64(sectorSize)
        let ordered = parts.sorted { $0.endLBA < $1.endLBA }
        for (earlier, later) in zip(ordered, ordered.dropFirst()) {
            // Sorted by END, so also compare starts: a later-ending partition that starts before the earlier ends overlaps.
            if later.startLBA <= earlier.endLBA { return .refused(.overlappingPartitions) }
        }
        if ordered.contains(where: { ($0.endLBA + 1) * UInt64(sectorSize) > source.length }) { return .refused(.partitionBeyondImage) }

        func probeKind(of part: Part) -> LuskoFlashFSKind {
            let bytes = min(UInt64(LuskoFlashFSDetect.probeBytes), part.sectors * UInt64(sectorSize))
            var probe = source.read(at: part.startLBA * UInt64(sectorSize), count: Int(bytes)) ?? Data()
            if probe.count < LuskoFlashFSDetect.probeBytes { probe.append(Data(count: LuskoFlashFSDetect.probeBytes - probe.count)) }
            return LuskoFlashFSDetect.detect(probe: probe)
        }

        let last = ordered.last!
        let lastKind = probeKind(of: last)
        guard case .ext(let ext) = lastKind else {
            let anotherIsExt = ordered.dropLast().contains { if case .ext = probeKind(of: $0) { return true } else { return false } }
            return .refused(anotherIsExt ? .rootNotLast : .notExt(lastKind))
        }
        if ext.isJournalDevice { return .refused(.journalDevice) }
        if ext.bytes > last.sectors * UInt64(sectorSize) || ext.bytes == 0 { return .refused(.extLargerThanPartition) }

        guard let sector0 = source.read(at: 0, count: 512) else { return .refused(.noPartitionTable) }
        return .candidate(LuskoFlashShrinkCandidate(tableKind: kind, table: table, mbrSector: sector0, sectorSize: sectorSize,
                                                    entryIndex: last.entryIndex, startLBA: last.startLBA, sectors: last.sectors,
                                                    ext: ext, diskSectors: diskSectors))
    }
}

// MARK: - Sizes and table rewrite

struct LuskoFlashShrinkLayout: Equatable {
    var targetBlocks: UInt64
    var newRootSectors: UInt64
    /// Last sector of the shrunk disk (inclusive).
    var diskLastLBA: UInt64
    var imageSectors: UInt64
    var imageBytes: UInt64 { imageSectors * 512 }
}

enum LuskoFlashShrinkMath {
    static let oneMiB: UInt64 = 1 << 20
    static let defaultExtraFreeMiB = 256
    static let maxExtraFreeMiB = 4096

    /// minimum + max(extra free space, 5% of the minimum), rounded up to a whole MiB, in blocks.
    static func targetBlocks(minBlocks: UInt64, blockSize: UInt64, extraFreeMiB: Int) -> UInt64 {
        let extra = UInt64(min(max(extraFreeMiB, 0), maxExtraFreeMiB)) * oneMiB
        let minBytes = minBlocks * blockSize
        let margin = max(extra, minBytes / 20)
        let wanted = (minBytes + margin + oneMiB - 1) / oneMiB * oneMiB
        return wanted / blockSize
    }

    /// nil when the shrink would gain nothing ("already minimal").
    static func layout(candidate: LuskoFlashShrinkCandidate, minBlocks: UInt64, extraFreeMiB: Int) -> LuskoFlashShrinkLayout? {
        let blockSize = candidate.ext.blockSize
        let target = targetBlocks(minBlocks: minBlocks, blockSize: blockSize, extraFreeMiB: extraFreeMiB)
        guard target < candidate.ext.blocksCount else { return nil }
        let newRootSectors = target * blockSize / UInt64(candidate.sectorSize)
        let rootEnd = candidate.startLBA + newRootSectors - 1
        let lastLBA: UInt64
        switch candidate.table {
        case .gpt(let gpt, _): lastLBA = LuskoGPT.shrunkLastLBA(partitionEndLBA: rootEnd, entriesSectors: gpt.entriesSectors)
        default: lastLBA = rootEnd
        }
        let layout = LuskoFlashShrinkLayout(targetBlocks: target, newRootSectors: newRootSectors, diskLastLBA: lastLBA, imageSectors: lastLBA + 1)
        return layout.imageSectors < candidate.diskSectors ? layout : nil
    }

    /// "Expand existing .img to N bytes": the root grows to fill the new size; nil when that is not larger.
    /// GPT: the backup moves to the new end and the root ends at the new last usable LBA. MBR: the size is
    /// clamped to 32 bits and rounded down to 8 sectors. Rounded down to whole filesystem blocks either way.
    static func expandLayout(candidate: LuskoFlashShrinkCandidate, toBytes: UInt64) -> LuskoFlashShrinkLayout? {
        let sectorSize = UInt64(candidate.sectorSize)
        let totalSectors = toBytes / sectorSize
        guard totalSectors > candidate.diskSectors else { return nil }
        let newRootSectors: UInt64
        switch candidate.table {
        case .gpt(let gpt, _):
            let lastUsable = totalSectors - 1 - gpt.entriesSectors - 1
            let available = lastUsable + 1 - candidate.startLBA
            newRootSectors = available - available % 8
        default:
            newRootSectors = UInt64(LuskoMBR.expandedSectors(start: candidate.startLBA, deviceSectors: totalSectors))
        }
        let blocks = newRootSectors * sectorSize / candidate.ext.blockSize
        guard blocks > candidate.ext.blocksCount else { return nil }
        return LuskoFlashShrinkLayout(targetBlocks: blocks, newRootSectors: newRootSectors, diskLastLBA: totalSectors - 1, imageSectors: totalSectors)
    }

    /// The sectors to overwrite in the output image so its table describes the shrunk root.
    static func tableWrites(candidate: LuskoFlashShrinkCandidate, layout: LuskoFlashShrinkLayout) -> [LuskoFlashTableWrite] {
        switch candidate.table {
        case .gpt(let gpt, _):
            return gpt.rewritten(entryIndex: candidate.entryIndex, newEntryLastLBA: candidate.startLBA + layout.newRootSectors - 1,
                                 diskLastLBA: layout.diskLastLBA, mbrSector: candidate.mbrSector)
        default:
            let sectors = LuskoMBR.clampedSectors(start: candidate.startLBA, wanted: layout.newRootSectors)
            return [LuskoFlashTableWrite(offset: 0, data: LuskoMBR.patchingSize(sector: candidate.mbrSector, entry: candidate.entryIndex, sectors: sectors))]
        }
    }
}

// MARK: - Space

enum LuskoFlashSpaceDecision: Equatable {
    case ok
    /// Not enough room for a shrink, enough for a plain backup: offer "Back up without shrinking".
    case withoutShrinkOnly
    case refuse(neededBytes: UInt64)
}

enum LuskoFlashSpace {
    static let reserve: UInt64 = 1 << 30
    static let afterRawReserve: UInt64 = 512 << 20

    /// Before the disk is read. Shrink needs the raw image, the extracted root, and headroom; a plain
    /// backup needs the raw image and headroom.
    static func decide(freeBytes: UInt64, diskBytes: UInt64, rootPartitionBytes: UInt64, shrink: Bool) -> LuskoFlashSpaceDecision {
        let plain = diskBytes + reserve
        if shrink {
            let withShrink = diskBytes + rootPartitionBytes + reserve
            if freeBytes >= withShrink { return .ok }
            return freeBytes >= plain ? .withoutShrinkOnly : .refuse(neededBytes: plain)
        }
        return freeBytes >= plain ? .ok : .refuse(neededBytes: plain)
    }

    /// After the raw image exists: what is still needed is the extracted root (really allocated
    /// bytes), the shrunk output, and headroom.
    static func decideAfterRaw(freeBytes: UInt64, allocatedRootBytes: UInt64, estimatedTargetBytes: UInt64) -> Bool {
        freeBytes >= allocatedRootBytes + estimatedTargetBytes + afterRawReserve
    }

    /// Starts the read only when there is room: `read` is not called on a refusal.
    @discardableResult
    static func startIfRoom(freeBytes: UInt64?, diskBytes: UInt64, rootPartitionBytes: UInt64, shrink: Bool,
                            read: (_ shrinkAllowed: Bool) -> Void) -> LuskoFlashSpaceDecision {
        guard let freeBytes else { return .refuse(neededBytes: diskBytes + reserve) }
        let decision = decide(freeBytes: freeBytes, diskBytes: diskBytes, rootPartitionBytes: rootPartitionBytes, shrink: shrink)
        if case .refuse = decision { return decision }
        read(decision == .ok && shrink)
        return decision
    }
}

// MARK: - Progress

enum LuskoFlashShrinkPhase: Int, CaseIterable {
    case readDisk, extract, fsck, resize, postCheck, compose, verify

    /// Share of the whole job, in percent. Sums to 100 over all phases.
    var weight: Int {
        switch self {
        case .readDisk: return 30
        case .extract: return 10
        case .fsck: return 15
        case .resize: return 20
        case .postCheck: return 10
        case .compose: return 10
        case .verify: return 5
        }
    }

    /// Speed and ETA only make sense on phases that move bytes.
    var movesBytes: Bool { self == .readDisk || self == .extract || self == .compose }
}

enum LuskoFlashShrinkProgress {
    /// Overall fraction (0...1). A job that starts from an existing image has no `readDisk` phase,
    /// so its remaining phases are scaled to fill the bar.
    static func overall(phase: LuskoFlashShrinkPhase, fraction: Double, includesReadDisk: Bool) -> Double {
        let phases = LuskoFlashShrinkPhase.allCases.filter { includesReadDisk || $0 != .readDisk }
        let total = Double(phases.reduce(0) { $0 + $1.weight })
        let before = Double(phases.filter { $0.rawValue < phase.rawValue }.reduce(0) { $0 + $1.weight })
        let inside = Double(phase.weight) * min(max(fraction, 0), 1)
        return (before + inside) / total
    }

    /// `e2fsck -C 1` prints `pass current max device`; five passes.
    static func parseFsckLine(_ line: String) -> (pass: Int, current: UInt64, max: UInt64)? {
        let fields = line.split(separator: " ", omittingEmptySubsequences: true)
        guard fields.count >= 3, let pass = Int(fields[0]), let current = UInt64(fields[1]), let max = UInt64(fields[2]), max > 0, pass >= 1 else { return nil }
        return (pass, min(current, max), max)
    }

    static func fsckFraction(pass: Int, current: UInt64, total: UInt64) -> Double {
        guard total > 0 else { return 0 }
        return (Double(min(max(pass, 1), 5) - 1) + Double(min(current, total)) / Double(total)) / 5
    }
}

/// Reads `resize2fs -p` output: `Begin pass N (max = M)` then a 40-character `XXXX` bar per pass,
/// separated from its placeholder dashes by backspaces. Five passes.
struct LuskoFlashResizeProgress {
    private(set) var pass = 0
    private var lineBuffer = ""
    private var barX = 0

    /// Feed any chunk of output; returns the overall fraction (0...1) whenever it moved.
    mutating func feed(_ text: String) -> Double? {
        var moved = false
        for character in text {
            if character == "\n" {
                if let begun = Self.beginPass(lineBuffer) { pass = begun; barX = 0; moved = true }
                lineBuffer = ""
            } else if character == "X" {
                barX = min(barX + 1, 40)
                lineBuffer.append(character)
                moved = true
            } else {
                lineBuffer.append(character)
            }
        }
        guard moved, pass > 0 else { return nil }
        return (Double(min(pass, 5) - 1) + Double(barX) / 40) / 5
    }

    private static func beginPass(_ line: String) -> Int? {
        guard let range = line.range(of: "Begin pass ") else { return nil }
        let digits = line[range.upperBound...].prefix { $0.isNumber }
        return Int(digits)
    }
}
