// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I8.4: the pure core of the root tool's `--expand` phase (LuskoFlashCoreExpand.swift), run as part of
// `./build.sh --test-suite=lusko-flash-shrink`. Tables are laid out by the independent writer in
// LuskoFlashShrinkCoreTests.swift (not by the writers under test); every expectation is a hardcoded
// literal worked out by hand from the layout noted at each case. The real e2fsck/resize2fs are driven
// through FlashHelperProcess in the last cases (skipped, loudly, without Vendor/build-e2fsprogs).
// The device half (the real block node) lives in Tests/LuskoFlashExpandDeviceTests.sh.
// Mutations: Tests/LuskoFlashExpandMutations.sh (S14, S15, S19 and friends).

import CryptoKit
import Foundation

enum LuskoFlashExpandTests {
    typealias F = LuskoFlashShrinkFixtures

    // A SHRUNK Pi-style image on a 4 GiB card: 256 MiB FAT boot at 8192 (524,288 sectors), then a 384 MiB
    // ext4 root at 532,480 (786,432 sectors, 98,304 blocks of 4 KiB). The image ends at sector 1,318,912.
    static let cardSectors: UInt64 = 8_388_608
    static let cardBytes: UInt64 = 8_388_608 * 512
    static let rootStart: UInt64 = 532_480
    static let imageSectorsMBR: UInt64 = 1_318_912
    static let imageBytesMBR: UInt64 = 1_318_912 * 512
    // The same image as a GPT: the backup (32 entry sectors + header) is rounded up to 1 MiB, so it ends at 1,320,960.
    static let imageSectorsGPT: UInt64 = 1_320_960
    static let imageBytesGPT: UInt64 = 1_320_960 * 512

    static func shrunkMBROnCard(signature: UInt32 = 0xA1B2_C3D4, rootProbe: Data? = nil) -> LuskoFlashSparseSource {
        F.mbrImage(signature: signature, parts: [
            F.Part(type: 0x0C, start: 8192, sectors: 524_288),
            F.Part(type: 0x83, start: rootStart, sectors: 786_432, probe: rootProbe ?? F.extProbe(blocks: 98_304)),
        ], diskSectors: cardSectors)
    }

    static func shrunkGPTOnCard(rootProbe: Data? = nil) -> LuskoFlashSparseSource {
        let image = F.gptImage(parts: [
            F.GPTPart(type: F.fatType, unique: F.uniqueGUID(1), first: 8192, last: 532_479, probe: nil),
            F.GPTPart(type: F.linuxType, unique: F.uniqueGUID(2), first: rootStart, last: 1_318_911, probe: rootProbe ?? F.extProbe(blocks: 98_304)),
        ], diskSectors: imageSectorsGPT)
        var card = LuskoFlashSparseSource(length: cardBytes)
        for region in image.regions { card.write(region.offset, region.data) }
        return card
    }

    static func makePlan(_ card: LuskoFlashSparseSource, imageBytes: UInt64, deviceBytes: UInt64 = cardBytes) -> FlashExpandPlan? {
        if case .grow(let plan) = FlashExpand.decide(written: card, imageBytes: imageBytes, deviceBytes: deviceBytes, deviceBlockSize: 512) { return plan }
        return nil
    }

    static func skipReason(_ card: LuskoFlashByteSource, imageBytes: UInt64, deviceBytes: UInt64 = cardBytes, block: Int = 512) -> FlashExpandReason? {
        if case .skip(let reason) = FlashExpand.decide(written: card, imageBytes: imageBytes, deviceBytes: deviceBytes, deviceBlockSize: block) { return reason }
        return nil
    }

    /// Fake world for the runner: records every call in order.
    final class World {
        var ops: [String] = []
        var writes: [LuskoFlashTableWrite] = []
        var cancelAfter: String?        // `cancelled()` answers true once this op has been recorded
        var identityOK = true
        var fsckBefore: Int32? = 0
        var writeOK = true
        var syncOK = true
        var readsBack = true
        var resizeExit: Int32? = 0
        var fsckAfter: Int32? = 0
        /// (reason, which reacquire call fails: 1 = before the table write, 2 = after the final check)
        var reacquireFailure: (FlashExpandReason, Int)?

        func reacquire() -> FlashExpandReason? {
            ops.append("reacquire")
            guard let failure = reacquireFailure else { return nil }
            return ops.filter { $0 == "reacquire" }.count == failure.1 ? failure.0 : nil
        }

        func effects() -> FlashExpand.Effects {
            FlashExpand.Effects(
                identityStillTheSame: { self.ops.append("identity"); return self.identityOK },
                cancelled: { self.cancelAfter.map { self.ops.contains($0) } ?? false },
                releaseDevice: { self.ops.append("release") },
                reacquireDevice: { self.reacquire() },
                checkBefore: { self.ops.append("checkBefore"); return self.fsckBefore },
                writeTable: { self.ops.append("writeTable"); self.writes = $0; return self.writeOK },
                synchronize: { self.ops.append("synchronize"); return self.syncOK },
                afterTableSynced: { self.ops.append("afterTableSynced") },
                tableReadsBack: { _ in self.ops.append("tableReadsBack"); return self.readsBack },
                resize: { _ in self.ops.append("resize"); return self.resizeExit },
                checkAfter: { self.ops.append("checkAfter"); return self.fsckAfter })
        }
    }

    static func tempDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-expand-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func sha256(of data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    static func run(_ suite: TestSuite) -> Int {
        var count = 0
        func named(_ name: String, _ body: () -> Void) { count += 1; suite.run(name, body) }

        // MARK: plans

        named("expand.mbrPlan") {
            // 4 GiB card = 8,388,608 sectors; root starts at 532,480 => 7,856,128 sectors, a multiple of 8,
            // = 982,016 blocks of 4 KiB.
            let card = shrunkMBROnCard()
            guard let plan = makePlan(card, imageBytes: imageBytesMBR) else { suite.expect(false, "a shrunk MBR image on a bigger card is planned"); return }
            suite.expect(plan.layout.newRootSectors == 7_856_128, "the root fills the card: \(plan.layout.newRootSectors)")
            suite.expect(plan.toBlocks == 982_016 && plan.fromBlocks == 98_304, "grown from 98,304 to 982,016 blocks")
            suite.expect(plan.startByte == 272_629_760, "the offset resize2fs is given is the root's start byte")
            suite.expect(plan.writes.count == 1 && plan.writes[0].offset == 0 && plan.writes[0].data.count == 512, "an MBR rewrite is one sector at offset 0")
            let sector = plan.writes[0].data
            let before = card.read(at: 0, count: 512)!
            suite.expect(sector.flashLE32(0x1CE + 12) == 7_856_128, "the root entry's size field holds the new size")
            suite.expect(sector.flashLE32(0x1CE + 8) == 532_480, "the root entry's start is untouched")
            suite.expect(sector[0x1CE + 5] == 0xFE && sector[0x1CE + 6] == 0xFF && sector[0x1CE + 7] == 0xFF, "CHS end becomes FE FF FF")
            suite.expect(sector.flashLE32(0x1B8) == 0xA1B2_C3D4, "the disk signature survives (PARTUUID=<sig>-02 keeps resolving)")
            let differing = (0..<512).filter { before[$0] != sector[$0] }
            suite.expect(differing.allSatisfy { ($0 >= 0x1CE + 5 && $0 < 0x1CE + 8) || ($0 >= 0x1CE + 12 && $0 < 0x1CE + 16) },
                         "only the root entry's CHS end and size changed: \(differing)")
            suite.expect(Data(sector[0x1BE..<0x1CE]) == Data(before[0x1BE..<0x1CE]), "the boot entry is byte-identical")
        }

        named("expand.gptPlan") {
            // GPT: 32 entry sectors, so lastUsable = 8,388,607 - 32 - 1 = 8,388,574; the root runs from 532,480 to
            // 8,388,574 = 7,856,095 sectors, rounded down to 7,856,088 (a multiple of 8) = 982,011 blocks; it ends at 8,388,567.
            let card = shrunkGPTOnCard()
            guard let plan = makePlan(card, imageBytes: imageBytesGPT) else { suite.expect(false, "a shrunk GPT image on a bigger card is planned"); return }
            suite.expect(plan.layout.newRootSectors == 7_856_088 && plan.toBlocks == 982_011, "root sectors \(plan.layout.newRootSectors), blocks \(plan.toBlocks)")
            suite.expect(plan.layout.diskLastLBA == 8_388_607, "the backup goes to the last sector of the CARD")
            var patched = card
            patched.apply(plan.writes)
            switch LuskoGPT.parse(source: patched, sectorSize: 512) {
            case .failure(let error): suite.expect(false, "the rewritten table is a valid GPT with a backup at the card end: \(error)")
            case .success(let gpt):
                suite.expect(gpt.alternateLBA == 8_388_607 && gpt.lastUsableLBA == 8_388_574, "alternate and last usable LBA")
                suite.expect(gpt.diskGUID == F.diskGUID, "DiskGUID unchanged")
                let entries = gpt.entries
                suite.expect(entries.count == 2 && entries[1].uniqueGUID == F.uniqueGUID(2) && entries[0].uniqueGUID == F.uniqueGUID(1), "every UniquePartitionGUID unchanged")
                suite.expect(entries[1].firstLBA == 532_480 && entries[1].lastLBA == 8_388_567, "root runs to 8,388,567")
                suite.expect(entries[0].lastLBA == 532_479, "the boot partition is untouched")
            }
            suite.expect(FlashExpand.tableMatches(plan: plan, card: patched), "the table read back from the patched card matches the plan")
        }

        named("expand.gptWriteOrder") {
            // Highest offset first: backup header (8,388,607 * 512), backup entries (8,388,575 * 512), primary
            // entries (LBA 2), primary header (LBA 1), protective MBR (LBA 0). A valid table exists at every step.
            guard let plan = makePlan(shrunkGPTOnCard(), imageBytes: imageBytesGPT) else { suite.expect(false, "planned"); return }
            suite.expect(plan.writes.map(\.offset) == [4_294_966_784, 4_294_950_400, 1024, 512, 0],
                         "write order: \(plan.writes.map(\.offset))")
        }

        named("expand.mbrClamp2TiB") {
            // An 8 TiB card: the 32-bit size field clamps to 0xFFFFFFFF - 532,480 = 4,294,434,815, rounded down to a multiple of 8 = 4,294,434,808; it never wraps.
            let big = F.mbrImage(parts: [F.Part(type: 0x0C, start: 8192, sectors: 524_288),
                                         F.Part(type: 0x83, start: rootStart, sectors: 786_432, probe: F.extProbe(blocks: 98_304))],
                                 diskSectors: 1 << 34)
            guard let plan = makePlan(big, imageBytes: imageBytesMBR, deviceBytes: (1 << 34) * 512) else { suite.expect(false, "planned"); return }
            suite.expect(plan.layout.newRootSectors == 4_294_434_808, "clamped: \(plan.layout.newRootSectors)")
            suite.expect(plan.writes[0].data.flashLE32(0x1CE + 12) == 4_294_434_808, "the field holds the clamped value, not a wrapped one")
        }

        named("expand.refusals") {
            suite.expect(skipReason(shrunkMBROnCard(), imageBytes: imageBytesMBR, block: 4096) == .blockSize, "4 KiB-block devices are refused")
            suite.expect(skipReason(shrunkMBROnCard(), imageBytes: imageBytesMBR + 100) == .imageUnaligned, "an image that is not a whole number of sectors")
            suite.expect(skipReason(LuskoFlashSparseSource(length: cardBytes), imageBytes: imageBytesMBR) == .noTable, "no partition table")
            let notExt = F.mbrImage(parts: [F.Part(type: 0x0C, start: 8192, sectors: 524_288),
                                            F.Part(type: 0x83, start: rootStart, sectors: 786_432, probe: F.btrfs)], diskSectors: cardSectors)
            suite.expect(skipReason(notExt, imageBytes: imageBytesMBR) == .notExt, "btrfs root")
            let notLast = F.mbrImage(parts: [F.Part(type: 0x83, start: 8192, sectors: 524_288, probe: F.extProbe(blocks: 65_536)),
                                             F.Part(type: 0x0C, start: rootStart, sectors: 786_432)], diskSectors: cardSectors)
            suite.expect(skipReason(notLast, imageBytes: imageBytesMBR) == .rootNotLast, "ext partition followed by another one")
            let logical = F.mbrImage(parts: [F.Part(type: 0x0C, start: 8192, sectors: 524_288),
                                             F.Part(type: 0x0F, start: rootStart, sectors: 786_432)], diskSectors: cardSectors)
            suite.expect(skipReason(logical, imageBytes: imageBytesMBR) == .unsupportedLayout, "extended/logical layout")
            var damaged = shrunkGPTOnCard()
            damaged.write(512 + 20, Data([0xFF]))   // header CRC no longer matches
            suite.expect(skipReason(damaged, imageBytes: imageBytesGPT) == .unsupportedLayout, "a damaged GPT")
        }

        named("expand.nothingToGrow") {
            // The image already fills the card, or the card is not bigger: success without touching anything.
            func isNothing(_ decision: FlashExpandDecision) -> Bool { if case .nothingToGrow = decision { return true }; return false }
            let same = F.mbrImage(parts: [F.Part(type: 0x0C, start: 8192, sectors: 524_288),
                                          F.Part(type: 0x83, start: rootStart, sectors: 7_856_128, probe: F.extProbe(blocks: 982_016))], diskSectors: cardSectors)
            suite.expect(isNothing(FlashExpand.decide(written: same, imageBytes: cardBytes, deviceBytes: cardBytes, deviceBlockSize: 512)),
                         "an image as big as the card needs nothing")
            suite.expect(isNothing(FlashExpand.decide(written: shrunkMBROnCard(), imageBytes: imageBytesMBR, deviceBytes: imageBytesMBR, deviceBlockSize: 512)),
                         "a card exactly the size of the image needs nothing")
            suite.expect(!isNothing(FlashExpand.decide(written: shrunkMBROnCard(), imageBytes: imageBytesMBR, deviceBytes: cardBytes, deviceBlockSize: 512)),
                         "control: the same image on the bigger card does have something to grow")
        }

        // MARK: read-back

        named("expand.tableReadbackDetectsCorruption") {
            let card = shrunkMBROnCard()
            guard let plan = makePlan(card, imageBytes: imageBytesMBR) else { suite.expect(false, "planned"); return }
            suite.expect(!FlashExpand.tableMatches(plan: plan, card: card), "the OLD table does not match the plan")
            var good = card; good.apply(plan.writes)
            suite.expect(FlashExpand.tableMatches(plan: plan, card: good), "the planned table matches")
            var wrongSignature = good; wrongSignature.write(0x1B8, Data([1, 2, 3, 4]))
            suite.expect(!FlashExpand.tableMatches(plan: plan, card: wrongSignature), "a changed disk signature is detected")
            var wrongSize = good; wrongSize.write(0x1CE + 12, Data([0, 0, 0, 0x10]))
            suite.expect(!FlashExpand.tableMatches(plan: plan, card: wrongSize), "a different root size is detected")
            let gptCard = shrunkGPTOnCard()
            guard let gptPlan = makePlan(gptCard, imageBytes: imageBytesGPT) else { suite.expect(false, "gpt planned"); return }
            var gptGood = gptCard; gptGood.apply(gptPlan.writes)
            var staleBackup = gptCard; staleBackup.apply(gptPlan.writes.filter { $0.offset < 4_000_000_000 })   // backup never written
            suite.expect(FlashExpand.tableMatches(plan: gptPlan, card: gptGood), "GPT: all five writes match")
            suite.expect(!FlashExpand.tableMatches(plan: gptPlan, card: staleBackup), "GPT: a card whose backup header was not written does not match")
        }

        // MARK: the runner

        named("expand.tableBeforeFs") {  // S15
            guard let plan = makePlan(shrunkMBROnCard(), imageBytes: imageBytesMBR) else { suite.expect(false, "planned"); return }
            let world = World()
            let outcome = FlashExpand.run(plan: plan, effects: world.effects())
            suite.expect(outcome == .expanded(blocks: 982_016), "the run succeeds: \(outcome)")
            suite.expect(world.ops == ["identity", "release", "checkBefore", "reacquire", "writeTable", "synchronize", "afterTableSynced",
                                       "tableReadsBack", "release", "resize", "checkAfter", "reacquire", "synchronize"],
                         "the raw device is released for each helper and the partition table is written and flushed BEFORE the filesystem is grown: \(world.ops)")
            suite.expect(world.writes == plan.writes, "exactly the planned sectors were written")
        }

        named("expand.identityRecheck") {
            guard let plan = makePlan(shrunkMBROnCard(), imageBytes: imageBytesMBR) else { suite.expect(false, "planned"); return }
            let world = World(); world.identityOK = false
            suite.expect(FlashExpand.run(plan: plan, effects: world.effects()) == .notExpanded(.identity), "a swapped drive is refused")
            suite.expect(world.ops == ["identity"], "and nothing else was done: \(world.ops)")
        }

        named("expand.failuresStopTheRun") {
            guard let plan = makePlan(shrunkMBROnCard(), imageBytes: imageBytesMBR) else { suite.expect(false, "planned"); return }
            func run(_ configure: (World) -> Void) -> (FlashExpand.Outcome, [String]) {
                let world = World(); configure(world)
                return (FlashExpand.run(plan: plan, effects: world.effects()), world.ops)
            }
            let a = run { $0.fsckBefore = 4 }
            suite.expect(a.0 == .notExpanded(.fsckBefore) && !a.1.contains("writeTable"), "e2fsck >= 4 before: nothing is written")
            let b = run { $0.fsckBefore = nil }
            suite.expect(b.0 == .notExpanded(.fsckBefore) && !b.1.contains("writeTable"), "e2fsck could not run: nothing is written")
            let c = run { $0.fsckBefore = 1 }
            suite.expect(c.0 == .expanded(blocks: 982_016), "e2fsck exit 1 (errors corrected) continues")
            let d = run { $0.writeOK = false }
            suite.expect(d.0 == .notExpanded(.tableWrite) && !d.1.contains("resize"), "a failed table write never reaches resize2fs")
            let e = run { $0.readsBack = false }
            suite.expect(e.0 == .notExpanded(.tableReadback) && !e.1.contains("resize"), "a table that does not read back never reaches resize2fs")
            let f = run { $0.resizeExit = 1 }
            suite.expect(f.0 == .notExpanded(.resize) && !f.1.contains("checkAfter"), "a failed resize is reported as such")
            let g = run { $0.fsckAfter = 4 }
            suite.expect(g.0 == .notExpanded(.postCheck), "the post-resize check must exit 0")
            let h = run { $0.fsckAfter = 1 }
            suite.expect(h.0 == .notExpanded(.postCheck), "exit 1 after the resize is NOT clean enough")
            let i = run { $0.syncOK = false }
            suite.expect(i.0 == .notExpanded(.sync) && !i.1.contains("resize"), "a failed flush stops before the resize")
            let j = run { $0.reacquireFailure = (.reopen, 1) }
            suite.expect(j.0 == .notExpanded(.reopen) && !j.1.contains("writeTable"), "a raw device that cannot be reopened never gets a table write")
            let k = run { $0.reacquireFailure = (.identity, 1) }
            suite.expect(k.0 == .notExpanded(.identity) && !k.1.contains("writeTable"), "a drive that changed while the raw device was closed is refused before any write")
            let l = run { $0.reacquireFailure = (.reopen, 2) }
            suite.expect(l.0 == .notExpanded(.reopen) && l.1.contains("checkAfter"), "losing the device after a clean resize is reported, not hidden")
        }

        named("expand.cancelWindow") {
            guard let plan = makePlan(shrunkMBROnCard(), imageBytes: imageBytesMBR) else { suite.expect(false, "planned"); return }
            let early = World(); early.cancelAfter = "identity"
            suite.expect(FlashExpand.run(plan: plan, effects: early.effects()) == .notExpanded(.cancelled), "a cancel before anything ran")
            suite.expect(!early.ops.contains("checkBefore"), "and no helper was started")
            let beforeTable = World(); beforeTable.cancelAfter = "checkBefore"
            suite.expect(FlashExpand.run(plan: plan, effects: beforeTable.effects()) == .notExpanded(.cancelled), "a cancel during the first check")
            suite.expect(!beforeTable.ops.contains("writeTable"), "leaves the table alone")
            // After the table is written there is no way back: a cancel must NOT interrupt the resize.
            let late = World(); late.cancelAfter = "writeTable"
            suite.expect(FlashExpand.run(plan: plan, effects: late.effects()) == .expanded(blocks: 982_016), "a cancel after the table write does not stop the expand")
            suite.expect(late.ops.contains("resize") && late.ops.contains("checkAfter"), "the resize and the final check both ran")
        }

        // MARK: commands (S14)

        named("expand.blockNodeOnly") {  // S14
            suite.expect(FlashExpandCommands.blockNode(device: "disk4") == "/dev/disk4", "the block node")
            suite.expect(FlashExpandCommands.blockNode(device: "rdisk4") == nil && FlashExpandCommands.blockNode(device: "disk4s2") == nil
                         && FlashExpandCommands.blockNode(device: "../disk4") == nil && FlashExpandCommands.blockNode(device: "/dev/disk4") == nil,
                         "raw nodes, slices and paths are not accepted")
            suite.expect(FlashExpandCommands.resize(device: "disk4", offset: 272_629_760, blocks: 982_016)
                         == ["-p", "/dev/disk4?offset=272629760", "982016"], "resize2fs: block node, partition offset, EXPLICIT block count")
            suite.expect(FlashExpandCommands.fsckBefore(device: "disk4", offset: 272_629_760)
                         == ["-f", "-p", "-C", "1", "/dev/disk4?offset=272629760"], "e2fsck before")
            suite.expect(FlashExpandCommands.fsckAfter(device: "disk4", offset: 272_629_760)
                         == ["-f", "-n", "-C", "1", "/dev/disk4?offset=272629760"], "e2fsck after is read-only")
            for device in ["disk0", "disk4", "disk12", "disk999"] {
                let all = [FlashExpandCommands.resize(device: device, offset: 1, blocks: 2), FlashExpandCommands.fsckBefore(device: device, offset: 1),
                           FlashExpandCommands.fsckAfter(device: device, offset: 1)]
                suite.expect(all.allSatisfy { $0 != nil && !$0!.contains { $0.contains("rdisk") } && $0!.contains { $0.hasPrefix("/dev/disk") } },
                             "\(device): no argument names a raw device")
            }
            suite.expect(FlashExpandCommands.resize(device: "rdisk4", offset: 1, blocks: 2) == nil, "resize2fs is never built for a raw name")
        }

        // A dirty ext4 journal made `e2fsck -p /dev/diskN?offset=` replay it and then fail re-opening the device
        // (exit 12, "Bad magic number", journal never cleared), so the grow was skipped. The slice node needs no
        // offset, so the BEFORE check uses it, but only once it is proven to be the root partition.
        named("expand.fsckBeforeUsesVerifiedSliceNode") {
            suite.expect(FlashExpandCommands.fsckBefore(device: "disk4", offset: 272_629_760, verifiedSlice: 2)
                         == ["-f", "-p", "-C", "1", "/dev/disk4s2"], "verified slice: the slice node, no ?offset=")
            suite.expect(FlashExpandCommands.fsckBefore(device: "disk4", offset: 272_629_760, verifiedSlice: nil)
                         == ["-f", "-p", "-C", "1", "/dev/disk4?offset=272629760"], "no verified slice: the offset form exactly as before")
            suite.expect(FlashExpandCommands.fsckBefore(device: "disk4", offset: 272_629_760, verifiedSlice: 0)
                         == ["-f", "-p", "-C", "1", "/dev/disk4?offset=272629760"], "slice 0 is not a slice: offset form")
            suite.expect(FlashExpandCommands.fsckBefore(device: "rdisk4", offset: 1, verifiedSlice: 2) == nil
                         && FlashExpandCommands.fsckBefore(device: "disk4s2", offset: 1, verifiedSlice: 2) == nil, "never built for a raw name or a slice as the device")
            suite.expect(FlashExpandCommands.sliceNode(device: "disk12", slice: 3) == "/dev/disk12s3" && FlashExpandCommands.sliceNode(device: "rdisk4", slice: 1) == nil
                         && FlashExpandCommands.sliceNode(device: "disk4", slice: 129) == nil, "slice node: block node of a whole disk, slice 1...128")
            // The grow's own commands never use a slice node.
            suite.expect(FlashExpandCommands.fsckAfter(device: "disk4", offset: 7)?.last == "/dev/disk4?offset=7"
                         && FlashExpandCommands.resize(device: "disk4", offset: 7, blocks: 9)?[1] == "/dev/disk4?offset=7", "fsckAfter and resize keep the offset form")

            // Slice numbering: p1 FAT, p2 root on both table kinds.
            for (label, card, bytes) in [("MBR", shrunkMBROnCard(), imageBytesMBR), ("GPT", shrunkGPTOnCard(), imageBytesGPT)] {
                guard let plan = makePlan(card, imageBytes: bytes) else { suite.expect(false, "\(label) planned"); continue }
                suite.expect(plan.sliceNumber == 2 && plan.rootSectors == 786_432, "\(label): root is slice 2 of 786,432 sectors (\(plan.sliceNumber), \(plan.rootSectors))")
                let head = Data(repeating: 0xAB, count: 4096)
                let ok = FlashExpand.sliceNodeMatches(plan: plan, sliceSectors: 786_432, sliceHead: head, cardHead: head)
                suite.expect(ok, "\(label): size and first 4 KiB agree: accepted")
                suite.expect(!FlashExpand.sliceNodeMatches(plan: plan, sliceSectors: 524_288, sliceHead: head, cardHead: head), "\(label): wrong size (the FAT slice): refused")
                suite.expect(!FlashExpand.sliceNodeMatches(plan: plan, sliceSectors: 786_432, sliceHead: Data(repeating: 0xCD, count: 4096), cardHead: head), "\(label): different content (stale node): refused")
                suite.expect(!FlashExpand.sliceNodeMatches(plan: plan, sliceSectors: nil, sliceHead: head, cardHead: head)
                             && !FlashExpand.sliceNodeMatches(plan: plan, sliceSectors: 786_432, sliceHead: nil, cardHead: head)
                             && !FlashExpand.sliceNodeMatches(plan: plan, sliceSectors: 786_432, sliceHead: head, cardHead: nil)
                             && !FlashExpand.sliceNodeMatches(plan: plan, sliceSectors: 786_432, sliceHead: Data(count: 512), cardHead: Data(count: 512)),
                             "\(label): unreadable or short reads: refused")
            }
        }

        // MARK: helpers (S19)

        named("expand.helperHashMismatchRefused") {  // S19
            let root = tempDirectory(); defer { try? FileManager.default.removeItem(at: root) }
            let dir = root.appendingPathComponent("e2fs")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let fsck = Data("#!/bin/sh\necho fsck\n".utf8), resize = Data("#!/bin/sh\necho resize\n".utf8)
            for (name, data) in [("e2fsck", fsck), ("resize2fs", resize)] {
                FileManager.default.createFile(atPath: dir.appendingPathComponent(name).path, contents: data, attributes: [.posixPermissions: 0o755])
            }
            let owner = getuid()
            let pins = ["e2fsck": sha256(of: fsck), "resize2fs": sha256(of: resize)]
            suite.expect(pins["e2fsck"]?.count == 64 && pins["e2fsck"] != pins["resize2fs"], "two distinct 64-digit pins")
            switch FlashExpandHelpers.resolve(toolDirectory: root.path, pins: pins, trustedOwner: owner) {
            case .success(let paths): suite.expect(paths.e2fsck == dir.path + "/e2fsck" && paths.resize2fs == dir.path + "/resize2fs", "matching pins resolve to the absolute paths")
            case .failure(let reason): suite.expect(false, "matching pins are accepted: \(reason)")
            }
            // A helper replaced after the build (stale bundle, tampering) no longer matches its pin.
            FileManager.default.createFile(atPath: dir.appendingPathComponent("resize2fs").path, contents: Data("#!/bin/sh\necho evil\n".utf8), attributes: [.posixPermissions: 0o755])
            suite.expect({ if case .failure(.helperHashMismatch) = FlashExpandHelpers.resolve(toolDirectory: root.path, pins: pins, trustedOwner: owner) { return true }; return false }(),
                         "a helper whose SHA-256 differs from the compiled-in pin is refused")
            // A pin for the other helper is no substitute.
            let swapped = ["e2fsck": pins["resize2fs"]!, "resize2fs": pins["e2fsck"]!]
            FileManager.default.createFile(atPath: dir.appendingPathComponent("resize2fs").path, contents: resize, attributes: [.posixPermissions: 0o755])
            suite.expect({ if case .failure(.helperHashMismatch) = FlashExpandHelpers.resolve(toolDirectory: root.path, pins: swapped, trustedOwner: owner) { return true }; return false }(),
                         "pins are per helper")
        }

        named("expand.helperUnsafeRefused") {
            let root = tempDirectory(); defer { try? FileManager.default.removeItem(at: root) }
            let dir = root.appendingPathComponent("e2fs")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = Data("helper".utf8)
            let pins = ["e2fsck": sha256(of: data), "resize2fs": sha256(of: data)]
            let owner = getuid()
            func verdict(_ trustedOwner: uid_t = owner) -> FlashExpandReason? {
                if case .failure(let reason) = FlashExpandHelpers.resolve(toolDirectory: root.path, pins: pins, trustedOwner: trustedOwner) { return reason }
                return nil
            }
            suite.expect(verdict() == .helperMissing, "no helper files")
            suite.expect({ if case .failure(.helperMissing) = FlashExpandHelpers.resolve(toolDirectory: root.path, pins: [:], trustedOwner: owner) { return true }; return false }(),
                         "a build with no pins (helpers were not built) refuses with helperMissing")
            for name in ["e2fsck", "resize2fs"] {
                FileManager.default.createFile(atPath: dir.appendingPathComponent(name).path, contents: data, attributes: [.posixPermissions: 0o755])
            }
            suite.expect(verdict() == nil, "plain files with the right hash are fine")
            chmod(dir.appendingPathComponent("e2fsck").path, 0o775)
            suite.expect(verdict() == .helperUnsafe, "a group-writable helper is refused")
            chmod(dir.appendingPathComponent("e2fsck").path, 0o757)
            suite.expect(verdict() == .helperUnsafe, "a world-writable helper is refused")
            chmod(dir.appendingPathComponent("e2fsck").path, 0o755)
            suite.expect(verdict(owner &+ 1) == .helperUnsafe || owner == 0, "a helper owned by neither root nor the tool's owner is refused")
            try? FileManager.default.removeItem(at: dir.appendingPathComponent("resize2fs"))
            try? FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("resize2fs"), withDestinationURL: dir.appendingPathComponent("e2fsck"))
            suite.expect(verdict() == .helperUnsafe, "a symlink is refused even when its target has the right hash")
            try? FileManager.default.removeItem(at: dir.appendingPathComponent("resize2fs"))
            FileManager.default.createFile(atPath: dir.appendingPathComponent("resize2fs").path, contents: data, attributes: [.posixPermissions: 0o755])
            chmod(dir.path, 0o777)
            suite.expect(verdict() == .helperUnsafe, "a world-writable e2fs directory is refused")
        }

        // MARK: process runner

        named("expand.helperProcessEnvironment") {
            var out = Data()
            let status = FlashHelperProcess.run(executable: "/usr/bin/env", arguments: []) { out.append($0) }
            suite.expect(status == 0, "env exits 0")
            suite.expect(String(decoding: out, as: UTF8.self) == "LANG=C\n", "the helper's whole environment is LANG=C: \(String(decoding: out, as: UTF8.self))")
            var cat = Data()
            let catStatus = FlashHelperProcess.run(executable: "/bin/cat", arguments: []) { cat.append($0) }
            suite.expect(catStatus == 0 && cat.isEmpty, "stdin is /dev/null (cat sees end-of-file at once)")
            var merged = Data()
            _ = FlashHelperProcess.run(executable: "/bin/sh", arguments: ["-c", "echo out; echo err 1>&2"]) { merged.append($0) }
            suite.expect(String(decoding: merged, as: UTF8.self) == "out\nerr\n", "stdout and stderr both arrive")
            suite.expect(FlashHelperProcess.run(executable: "/bin/sh", arguments: ["-c", "exit 7"]) { _ in } == 7, "the exit status is returned")
            suite.expect(FlashHelperProcess.run(executable: "/bin/sh", arguments: ["-c", "kill -9 $$"]) { _ in } == 137, "a killed helper is 128 + signal")
            suite.expect(FlashHelperProcess.run(executable: "env", arguments: []) { _ in } == nil, "a relative path is never executed (no PATH lookup)")
            suite.expect(FlashHelperProcess.run(executable: "/nonexistent/helper", arguments: []) { _ in } == nil, "a program that cannot start is nil")
            // A descriptor the parent holds open WITHOUT close-on-exec must not reach the helper.
            let held = open("/dev/null", O_RDONLY)
            defer { close(held) }
            suite.expect(held > 2 && fcntl(held, F_GETFD) & FD_CLOEXEC == 0, "the probe descriptor is open and inheritable in the parent")
            var verdict = Data()
            _ = FlashHelperProcess.run(executable: "/bin/sh", arguments: ["-c", "if [ -e /dev/fd/\(held) ]; then echo leaked; else echo clean; fi"]) { verdict.append($0) }
            suite.expect(String(decoding: verdict, as: UTF8.self) == "clean\n", "no descriptor beyond 0-2 is inherited: \(String(decoding: verdict, as: UTF8.self))")
        }

        named("expand.helperBusyRetry") {
            // A helper that fails to OPEN the block node ("Resource busy") has changed nothing: run it again.
            // Anything else is final.
            let dir = tempDirectory(); defer { try? FileManager.default.removeItem(at: dir) }
            let counter = dir.appendingPathComponent("count").path
            let script = dir.appendingPathComponent("busy.sh")
            let body = "#!/bin/sh\nn=$(cat '\(counter)' 2>/dev/null || echo 0); n=$((n+1)); echo $n > '\(counter)'\n"
                + "if [ $n -le 2 ]; then echo 'Resource busy while trying to open /dev/disk9' ; exit 8; fi\necho done; exit 0\n"
            FileManager.default.createFile(atPath: script.path, contents: Data(body.utf8), attributes: [.posixPermissions: 0o755])
            var out = Data()
            let status = FlashHelperProcess.runRetryingWhileBusy(executable: script.path, arguments: [], attempts: 5, delayMicroseconds: 1000) { out.append($0) }
            suite.expect(status == 0 && (try? String(contentsOfFile: counter, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) == "3",
                         "busy twice, then succeeded on the third run: status \(String(describing: status))")
            try? FileManager.default.removeItem(atPath: counter)
            let other = dir.appendingPathComponent("other.sh")
            FileManager.default.createFile(atPath: other.path, contents: Data("#!/bin/sh\necho x >> '\(counter)'; echo 'Bad magic number in super-block'; exit 8\n".utf8), attributes: [.posixPermissions: 0o755])
            let final = FlashHelperProcess.runRetryingWhileBusy(executable: other.path, arguments: [], attempts: 5, delayMicroseconds: 1000) { _ in }
            suite.expect(final == 8 && ((try? String(contentsOfFile: counter, encoding: .utf8)) ?? "").split(separator: "\n").count == 1, "a failure that is not 'busy' runs once")
            try? FileManager.default.removeItem(atPath: counter)
            let stuck = FlashHelperProcess.runRetryingWhileBusy(executable: script.path, arguments: [], attempts: 2, delayMicroseconds: 1000) { _ in }
            suite.expect(stuck == 8, "still busy after the last attempt: the failure is returned")
            try? FileManager.default.removeItem(atPath: counter)
            var stops = 0
            let stopped = FlashHelperProcess.runRetryingWhileBusy(executable: script.path, arguments: [], attempts: 9, delayMicroseconds: 1000, stop: { stops += 1; return true }) { _ in }
            suite.expect(stopped == 8 && stops == 1, "a cancel ends the retries")
        }

        named("expand.fsckProgressChunks") {
            var parser = FlashFsckProgress()
            suite.expect(parser.feed("1 50 100 /dev/disk4") == nil, "an unfinished line yields nothing")
            let f = parser.feed("0\n2 ")
            suite.expect(f != nil && abs(f! - 0.1) < 0.0001, "the completed line '1 50 100' (pass 1, half way) is 0.5 of pass 1 of 5: \(String(describing: f))")
            let carriage = parser.feed("10 10 d\r")
            suite.expect(carriage != nil && abs(carriage! - 0.4) < 0.0001, "carriage returns end lines too: pass 2 complete is 2 of 5: \(String(describing: carriage))")
            var other = FlashFsckProgress()
            let g = other.feed("3 100 100 /dev/x\n")
            suite.expect(g != nil && abs(g! - 0.6) < 0.0001, "pass 3 complete is 3 of 5 = 0.6: \(String(describing: g))")
        }

        named("expand.alignedSource") {
            var calls: [(UInt64, Int)] = []
            let pattern = Data((0..<4096).map { UInt8($0 % 251) })
            let source = LuskoFlashAlignedSource(length: 4096, blockSize: 512) { offset, count in
                calls.append((offset, count))
                guard offset % 512 == 0, count % 512 == 0 else { return nil }
                return Data(pattern[Int(offset)..<Int(offset) + count])
            }
            suite.expect(source.read(at: 700, count: 100) == Data(pattern[700..<800]), "an unaligned read is served from aligned device reads")
            suite.expect(calls.last! == (512, 512), "700..800 reads exactly block 1: \(calls.last!)")
            suite.expect(source.read(at: 500, count: 600) == Data(pattern[500..<1100]) && calls.last! == (0, 1536), "a read across three blocks")
            suite.expect(source.read(at: 4090, count: 6) == Data(pattern[4090..<4096]), "a read ending at the last byte")
            suite.expect(source.read(at: 4090, count: 7) == nil && source.read(at: 5000, count: 1) == nil, "reads past the end are nil")
            let bounded = LuskoFlashBoundedSource(base: source, length: 1024)
            suite.expect(bounded.length == 1024 && bounded.read(at: 1000, count: 24) != nil && bounded.read(at: 1000, count: 25) == nil, "a bounded source stops at the image end")
        }

        // MARK: protocol

        named("expand.protocolContract") {
            suite.expect(FlashExit.notExpanded.rawValue == 10 && FlashExit.ejectFailed.rawValue == 8, "10 = written and verified but not expanded; 8 stays 'eject failed'")
            let sha = String(repeating: "a", count: 64)
            let base = ["lusko-flash", "write", "--target", "disk4:1:4294967296", "--size", "1000", "--sha256", sha, "--protocol", "2"]
            if case .write(let args) = FlashProtocol.parse(argv: base + ["--expand"]) { suite.expect(args.expand && args.verify, "--expand is parsed and keeps verification on") }
            else { suite.expect(false, "write --expand parses") }
            if case .usage(let message) = FlashProtocol.parse(argv: base + ["--expand", "--no-verify"]) {
                suite.expect(message.contains("--no-verify"), "--expand together with --no-verify is a usage error: \(message)")
            } else { suite.expect(false, "--expand --no-verify must be refused") }
            if case .usage = FlashProtocol.parse(argv: ["lusko-flash", "read", "--source", "disk5:1:100", "--expand", "--protocol", "2"]) {} else { suite.expect(false, "--expand belongs to write") }
            let codes = FlashExpandReason.allCases.map(\.code)
            suite.expect(Set(codes).count == codes.count && codes.allSatisfy { $0.hasPrefix("expand_") }, "every reason has its own expand_<reason> code")
            suite.expect(FlashExpandReason.helperHashMismatch.code == "expand_helperHashMismatch", "the code is the raw value, literally")
            suite.expect(FlashExpandReason.allCases.allSatisfy { $0.message.hasPrefix("Card written") }, "every message says the card itself is fine")
            let event = FlashJSON.encode(.error(code: FlashExpandReason.postCheck.code, message: "m", wrote: 7))
            suite.expect(event == "{\"v\":2,\"t\":\"error\",\"code\":\"expand_postCheck\",\"msg\":\"m\",\"wrote\":7}", "the reason travels in the error line: \(event)")
        }

        return count + runWithHelpers(suite)
    }

    // MARK: real helpers

    static func runWithHelpers(_ suite: TestSuite) -> Int {
        var count = 0
        func named(_ name: String, _ body: @escaping (LuskoFlashShrinkSessionTests.Env) -> Void) {
            count += 1
            suite.run(name) {
                guard let env = LuskoFlashShrinkSessionTests.shared else {
                    if LuskoFlashShrinkSessionTests.requireHelpers {
                        suite.expect(false, "\(name): the pinned e2fsprogs build or the fixtures are unavailable (LUSKO_SHRINK_REQUIRE_HELPERS=1)")
                    } else {
                        print("\(name): SKIPPED (no Vendor/build-e2fsprogs; run Tools/lusko-build-e2fsprogs.sh)")
                        suite.expect(true, "skipped")
                    }
                    return
                }
                body(env)
            }
        }

        named("expand.helperRunnerRealResize") { env in
            // The runner drives the REAL pinned helpers. resize2fs runs on a standalone file at offset 0 (design H1: the
            // file grows itself), then the runner's read-only check; progress parsers see real output.
            let dir = tempDirectory(); defer { try? FileManager.default.removeItem(at: dir) }
            let part = dir.appendingPathComponent("root.ext4")
            try? FileManager.default.copyItem(at: env.fixtures.appendingPathComponent("ext4.part"), to: part)   // 160 MiB, 40,960 blocks
            let want = LuskoFlashShrinkSessionTests.expectations(env, "ext4")
            var resizeProgress = LuskoFlashResizeProgress()
            var sawProgress = false
            let resize = FlashHelperProcess.run(executable: env.helpers.resize2fs.path, arguments: ["-p", part.path, "61440"]) { data in
                if let text = String(data: data, encoding: .utf8), resizeProgress.feed(text) != nil { sawProgress = true }
            }
            suite.expect(resize == 0, "resize2fs 40,960 -> 61,440 blocks exits 0 (got \(String(describing: resize)))")
            suite.expect(sawProgress, "resize2fs -p output was parsed into progress")
            suite.expect(LuskoFlashShrinkSessionTests.size(part) == 61_440 * 4096, "the file grew to exactly 61,440 blocks")
            var fsck = FlashFsckProgress()
            var fraction: Double?
            let check = FlashHelperProcess.run(executable: env.helpers.e2fsck.path, arguments: ["-f", "-n", "-C", "1", part.path]) { data in
                if let text = String(data: data, encoding: .utf8), let f = fsck.feed(text) { fraction = f }
            }
            suite.expect(check == 0, "e2fsck -f -n -C 1 exits 0 after the resize (got \(String(describing: check)))")
            suite.expect((fraction ?? 0) > 0.5, "e2fsck -C 1 progress was parsed: \(String(describing: fraction))")
            suite.expect(LuskoFlashShrinkSessionTests.debugfsCatSHA(env, part, offset: 0, "/data/tail.bin") == want["tail"], "the file in the last block group is intact")
            suite.expect(LuskoFlashShrinkSessionTests.debugfsCatSHA(env, part, offset: 0, "/data/blob.bin") == want["blob"], "so is the big blob")
        }

        named("expand.helperPinMatchesRealBuild") { env in
            // The pin the tool compiles in is `shasum -a 256` of the staged file; the runner's own hash must agree
            // with an independent computation, on the real binaries.
            for helper in [env.helpers.e2fsck, env.helpers.resize2fs] {
                let independent = LuskoFlashShrinkSessionTests.sha256(file: helper)
                suite.expect(independent?.count == 64 && FlashExpandHelpers.sha256(ofFileAt: helper.path) == independent, "\(helper.lastPathComponent): SHA-256 agrees with CryptoKit over the same bytes")
            }
            suite.expect(FlashExpandHelpers.sha256(ofFileAt: "/nonexistent") == nil, "an unreadable file has no hash")
        }

        return count
    }
}
