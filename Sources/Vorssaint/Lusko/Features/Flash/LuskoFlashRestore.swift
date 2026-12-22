// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I7.6 (docs/plans/LUSKO_FLASH_BACKUP_DESIGN.md §3.4, LUSKO_FLASH_SHRINK_DESIGN.md §4). The decisions
// around a RESTORE that are not the flow itself:
//   * `FlashExpandProbe` watches the decoded image go by during the pre-prompt pass and predicts, with the very
//     function the root tool will run on the card (`LuskoFlashShrinkAssess`), whether its last partition can be
//     grown. No second read of the image.
//   * `RestoreExpandDecision.offer` (pure) decides whether the "Grow the Linux partition to fill the drive"
//     checkbox is shown, and whether it starts ticked.
// Foundation only.

import Foundation

// MARK: - Prediction

enum FlashExpandPrediction: Equatable {
    /// The last partition is a growable ext2/3/4; `nearEnd` is true when it ends within 1 MiB of the image end
    /// (a backup of a whole card, or a shrunk one).
    case growable(nearEnd: Bool)
    case notGrowable(FlashExpandReason)
}

/// Collects the parts of the decoded stream the assessment reads (the first 64 KiB, the last 256 KiB and a
/// 64 KiB window at each of the last partitions' starts) while the pre-pass hashes it. Memory: well under 1 MiB.
struct FlashExpandProbe {
    static let headBytes = 64 * 1024
    static let tailBytes = 256 * 1024
    static let maxWindows = 8

    private struct Window { var start: UInt64; var data = Data() }

    private(set) var offset: UInt64 = 0
    private var head = Data()
    private var tail = Data()
    private var windows: [Window] = []
    private var planned = false

    mutating func feed(_ chunk: UnsafeRawBufferPointer) {
        guard chunk.count > 0 else { return }
        var bytes = Data(chunk)
        tail.append(bytes)
        if tail.count > Self.tailBytes { tail = Data(tail.suffix(Self.tailBytes)) }
        if !planned {
            let take = min(Self.headBytes - head.count, bytes.count)
            head.append(bytes.prefix(take))
            offset += UInt64(take)
            bytes = Data(bytes.dropFirst(take))
            guard head.count == Self.headBytes else { return }
            plan()
        }
        feedWindows(at: offset, bytes)
        offset += UInt64(bytes.count)
    }

    private mutating func feedWindows(at streamOffset: UInt64, _ bytes: Data) {
        guard !bytes.isEmpty else { return }
        let wanted = UInt64(LuskoFlashFSDetect.probeBytes)
        for index in windows.indices {
            let next = windows[index].start + UInt64(windows[index].data.count)
            let end = windows[index].start + wanted
            guard next < end, next >= streamOffset, next < streamOffset + UInt64(bytes.count) else { continue }
            let from = Int(next - streamOffset)
            let count = Int(min(UInt64(bytes.count - from), end - next))
            windows[index].data.append(bytes.subdata(in: (bytes.startIndex + from)..<(bytes.startIndex + from + count)))
        }
    }

    /// Reads the partition table out of the head (no backup GPT needed yet) and opens a window per partition.
    private mutating func plan() {
        planned = true
        var spans: [(start: UInt64, end: UInt64)] = []
        if head.count >= 512, let mbr = LuskoMBR.parse(sector: head.prefix(512)) {
            if mbr.entries.contains(where: { $0.isGPTProtective }) {
                spans = gptSpans()
            } else {
                spans = mbr.entries.filter { !$0.isEmpty && $0.sectors > 0 }.map { (UInt64($0.startLBA) * 512, ($0.endLBA + 1) * 512) }
            }
        }
        let last = spans.sorted { $0.end < $1.end }.suffix(Self.maxWindows)
        windows = last.map { Window(start: $0.start) }
        // Back-fill from the head for windows that begin inside it (old images start a partition at sector 63).
        for index in windows.indices {
            let start = windows[index].start
            guard start < UInt64(head.count) else { continue }
            let count = min(UInt64(head.count) - start, UInt64(LuskoFlashFSDetect.probeBytes))
            windows[index].data = head.subdata(in: Int(start)..<Int(start + count))
        }
    }

    /// Primary GPT only, 512-byte sectors (anything else is refused by the assessment anyway).
    private func gptSpans() -> [(start: UInt64, end: UInt64)] {
        guard head.count >= 1024, head.subdata(in: 512..<520) == Data("EFI PART".utf8) else { return [] }
        let entriesLBA = head.flashLE64(512 + 72)
        let count = Int(head.flashLE32(512 + 80)), size = Int(head.flashLE32(512 + 84))
        guard size >= 128, size <= 1024, count > 0, count <= 256 else { return [] }
        var spans: [(UInt64, UInt64)] = []
        for index in 0..<count {
            let at = Int(entriesLBA) * 512 + index * size
            guard at >= 0, at + 48 <= head.count else { break }
            guard head.subdata(in: at..<(at + 16)).contains(where: { $0 != 0 }) else { continue }
            let first = head.flashLE64(at + 32), lastLBA = head.flashLE64(at + 40)
            if lastLBA >= first { spans.append((first * 512, (lastLBA + 1) * 512)) }
        }
        return spans
    }

    private struct Source: LuskoFlashByteSource {
        var length: UInt64
        var head: Data
        var tail: Data
        var windows: [(start: UInt64, data: Data)]

        func read(at offset: UInt64, count: Int) -> Data? {
            guard count >= 0 else { return nil }
            func slice(_ data: Data, base: UInt64) -> Data? {
                guard offset >= base, offset - base + UInt64(count) <= UInt64(data.count) else { return nil }
                let from = data.startIndex + Int(offset - base)
                return Data(data[from..<(from + count)])
            }
            if let hit = slice(head, base: 0) { return hit }
            if let hit = slice(tail, base: length - UInt64(tail.count)) { return hit }
            for window in windows { if let hit = slice(window.data, base: window.start) { return hit } }
            return nil
        }
    }

    /// The verdict the root tool would reach on this image written to a card, from what the pass saw.
    mutating func finish() -> FlashExpandPrediction {
        if !planned { plan() }
        let length = offset
        guard length > 0, length % 512 == 0 else { return .notGrowable(.imageUnaligned) }
        let source = Source(length: length, head: head, tail: tail, windows: windows.map { ($0.start, $0.data) })
        switch LuskoFlashShrinkAssess.assess(source: source) {
        case .refused(let refusal):
            return .notGrowable(FlashExpandReason(refusal: refusal))
        case .candidate(let candidate):
            let end = candidate.startByte + candidate.partitionBytes
            return .growable(nearEnd: length >= end && length - end <= (1 << 20))
        }
    }
}

// MARK: - The checkbox

struct FlashExpandOffer: Equatable {
    /// Show the "Grow the Linux partition to fill the drive" checkbox.
    var available: Bool
    /// Start ticked.
    var defaultOn: Bool
    /// Why a shrunk backup will NOT be grown (only for a backup that says it was shrunk).
    var notice: FlashNotice?

    static let hidden = FlashExpandOffer(available: false, defaultOn: false, notice: nil)
}

enum RestoreExpandDecision {
    /// - `meta`: the backup's `.lusko.json`, when it has one.
    /// - `prediction`: from `FlashExpandProbe` (nil until the image has been read).
    /// - `smallestTargetBytes`: the smallest selected drive (nil before one is chosen).
    /// - `helperCanExpand`: the filesystem tools are in the bundle next to the root tool.
    /// - `verify`: the write will be validated (the tool refuses `--expand` without it).
    static func offer(meta: BackupMeta?, prediction: FlashExpandPrediction?, imageBytes: UInt64,
                      smallestTargetBytes: UInt64?, helperCanExpand: Bool, verify: Bool) -> FlashExpandOffer {
        guard let prediction else { return .hidden }
        let shrunk = meta?.shrunk == true
        func blocked(_ why: String) -> FlashExpandOffer {
            FlashExpandOffer(
                available: false, defaultOn: false,
                notice: shrunk ? FlashNotice(kind: .shrunkWithoutExpand, severity: .warning, title: LuskoToolWords.text("The partition will not be grown"),
                                             detail: String(format: LuskoToolWords.text("This backup was shrunk, but its partition will not be grown on the drive: %@."), "\(why)"))
                    : nil)
        }
        guard helperCanExpand else { return blocked(LuskoFlashStrings.expandHelperMissing) }
        switch prediction {
        case .notGrowable(let reason):
            return blocked(explanation(reason))
        case .growable(let nearEnd):
            guard verify else { return blocked(LuskoFlashStrings.expandNeedsValidation) }
            if let target = smallestTargetBytes, target < imageBytes + (1 << 20) {
                return blocked(LuskoFlashStrings.expandNothingToGrow)
            }
            return FlashExpandOffer(available: true, defaultOn: shrunk || nearEnd, notice: nil)
        }
    }

    /// Why an image cannot be grown, in a clause ("the last partition is not ext2, ext3 or ext4").
    static func explanation(_ reason: FlashExpandReason) -> String {
        switch reason {
        case .noTable: return LuskoToolWords.text("the image has no partition table")
        case .notExt: return LuskoToolWords.text("its last partition is not ext2, ext3 or ext4")
        case .rootNotLast: return LuskoToolWords.text("the ext partition is not the last one")
        case .unsupportedLayout: return LuskoToolWords.text("its partition layout (hybrid, extended or damaged table) cannot be grown safely")
        case .imageUnaligned: return LuskoToolWords.text("the image is not a whole number of sectors")
        default: return LuskoToolWords.text("the layout cannot be grown safely")
        }
    }
}

// MARK: - Capability

enum FlashExpandCapability {
    /// The root tool execs `<its directory>/e2fs/{e2fsck,resize2fs}` (SHA-pinned). Without them `--expand` can only
    /// answer exit 10 `expand_helperMissing`, so the checkbox is not offered.
    static func helpersPresent(nextTo helperPath: String?, fileManager: FileManager = .default) -> Bool {
        guard let helperPath else { return false }
        let directory = ((helperPath as NSString).resolvingSymlinksInPath as NSString).deletingLastPathComponent
        return ["e2fsck", "resize2fs"].allSatisfy {
            fileManager.isExecutableFile(atPath: (directory as NSString).appendingPathComponent("e2fs/" + $0))
        }
    }
}
