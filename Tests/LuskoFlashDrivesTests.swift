// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I5: the drive list and its notices (Etcher's system-drive, source-drive, locked, too-small,
// large-drive, unusual-size, Windows-image and missing-partition-table warnings), image
// inspection, and the formatters. Real `diskutil` captures from a test Mac (Tests/Fixtures/flash) where
// the host had the hardware; drives it did not have are SYNTHETIC and labelled so. Every
// expectation is a hardcoded literal. Mutation numbers refer to Tests/LuskoFlashMutations.sh.

import Foundation

final class FlashFakeRunner: FlashCommandRunning {
    var responses: [String: Data] = [:]
    private(set) var calls: [[String]] = []
    private let lock = NSLock()
    func run(_ argv: [String]) -> Data? {
        lock.lock(); defer { lock.unlock() }
        calls.append(argv)
        return responses[argv.joined(separator: " ")]
    }
}

enum LuskoFlashDrivesTests {
    static func fixture(_ name: String) -> Data { LuskoFlashPolicyTests.fixture(name) }

    /// SYNTHETIC `diskutil info -plist` for a whole disk.
    static func infoPlist(_ id: String, name: String = "USB Flash Disk", size: UInt64 = 31_914_983_424, bus: String = "USB",
                          internal isInternal: Bool = false, writable: Bool = true, removable: Bool = true,
                          ejectable: Bool = true, whole: Bool = true) -> Data {
        let dict: [String: Any] = [
            "DeviceIdentifier": id, "MediaName": name, "WholeDisk": whole, "WritableMedia": writable,
            "Writable": writable, "Removable": removable, "RemovableMedia": removable, "Ejectable": ejectable,
            "Size": size, "BusProtocol": bus, "Internal": isInternal, "VirtualOrPhysical": "Physical"]
        return (try? PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)) ?? Data()
    }

    /// SYNTHETIC `diskutil list -plist` with one partition per entry: (disk, [(volume, mountPoint?)]).
    static func listPlist(_ disks: [(String, [(String, String?)])]) -> Data {
        let all: [[String: Any]] = disks.map { disk, volumes in
            var parts: [[String: Any]] = []
            for (index, volume) in volumes.enumerated() {
                var part: [String: Any] = ["DeviceIdentifier": "\(disk)s\(index + 1)", "VolumeName": volume.0]
                if let mount = volume.1 { part["MountPoint"] = mount }
                parts.append(part)
            }
            return ["DeviceIdentifier": disk, "Partitions": parts]
        }
        return (try? PropertyListSerialization.data(fromPropertyList: ["AllDisksAndPartitions": all], format: .xml, options: 0)) ?? Data()
    }

    static let boot = FlashBootStores(wholeDisks: ["disk0", "disk3"])

    static func facts(_ id: String = "disk9", size: UInt64 = 31_914_983_424, writable: Bool = true, removable: Bool = true,
                      interconnect: String = "USB", location: String = "External") -> FlashDriveFacts {
        FlashDriveFacts(bsdName: id, model: "USB Flash Disk", isWholeDisk: true, isWritable: writable, isRemovable: removable,
                        isEjectable: true, sizeBytes: size, registryID: 4_294_971_234, interconnect: interconnect, location: location)
    }

    static func row(_ f: FlashDriveFacts, image: UInt64 = 4_194_304, source: Set<String> = [],
                    volumes: [FlashMountedVolume] = [], stores: FlashBootStores = boot) -> FlashDriveRow {
        FlashDriveRows.row(for: FlashDriveEntry(facts: f, volumes: volumes), bootStores: stores, imageBytes: image,
                           sourceWholeDisks: source)
    }

    static func kinds(_ r: FlashDriveRow) -> [FlashNoticeKind] { r.notices.map(\.kind) }

    // ISO / MBR / GPT heads, SYNTHETIC byte layouts of the real formats.
    static func head(mbr: Bool = false, gpt: Bool = false, isoLabel: String? = nil) -> Data {
        var bytes = [UInt8](repeating: 0, count: FlashImageInspector.headBytes)
        if mbr { bytes[510] = 0x55; bytes[511] = 0xAA }
        if gpt { bytes.replaceSubrange(512..<520, with: Array("EFI PART".utf8)) }
        if let label = isoLabel {
            bytes[32768] = 1
            bytes.replaceSubrange(32769..<32774, with: Array("CD001".utf8))
            var padded = Array(label.utf8)
            padded += [UInt8](repeating: 0x20, count: max(0, 32 - padded.count))
            bytes.replaceSubrange((32768 + 40)..<(32768 + 72), with: padded.prefix(32))
        }
        return Data(bytes)
    }

    static func run(_ suite: TestSuite) -> Int {
        var count = 0
        func named(_ name: String, _ body: () -> Void) { count += 1; suite.run(name, body) }

        // MARK: the list

        named("FlashDrives.testInternalDisksImagesAndSlicesNeverAppearButTheSDSlotDoes") {
            let d0 = LuskoFlashPolicyTests.disk0, img = LuskoFlashPolicyTests.diskImage
            let sd = LuskoFlashPolicyTests.sdCard, usb = LuskoFlashPolicyTests.usbStick
            var slice = usb; slice.bsdName = "disk9s1"; slice.isWholeDisk = false
            let rows = FlashDriveRows.build(
                entries: [d0, img, sd, usb, slice].map { FlashDriveEntry(facts: $0, volumes: []) },
                bootStores: boot, imageBytes: 4_194_304, sourceWholeDisks: [])
            suite.expect(rows.map(\.id) == ["disk5", "disk9"], "only the SD slot and the USB stick are listed, got \(rows.map(\.id))")
            suite.expect(rows.allSatisfy(\.isSelectable), "both are offerable for a 4 MiB image")
        }

        named("FlashDrives.testExternalDisksThatAreNotRemovableOrAreHugeAreShownButBlocked") {
            let ssd = row(LuskoFlashPolicyTests.externalSSD, image: 4_194_304)
            suite.expect(kinds(ssd).contains(.largeDrive) && ssd.requiresTypedConfirmation, "the real 4 TB external SSD gets the large-drive warning and the typed name, got \(kinds(ssd))")
            var fixed = facts("disk7", size: 1_000_000_000_000)
            fixed.isRemovable = false; fixed.isEjectable = false
            let hdd = row(fixed)
            suite.expect(!hdd.isSelectable && hdd.blockingNotice?.kind == .notRemovable, "a fixed external disk is blocked as not removable, got \(kinds(hdd))")
        }

        named("FlashDrives.testBootDiskOnAnExternalBusIsASystemDrive") {  // M21
            var ext = facts("disk6")
            ext.isRemovable = true
            let r = row(ext, stores: FlashBootStores(wholeDisks: ["disk6", "disk7"]))
            suite.expect(!r.isSelectable, "the disk the Mac runs from is never selectable")
            suite.expect(r.blockingNotice?.kind == .systemDrive, "the notice is 'System drive', got \(String(describing: r.blockingNotice?.kind))")
        }

        named("FlashDrives.testLockedDriveIsBlockedAsLocked") {
            let r = row(facts(writable: false))
            suite.expect(!r.isSelectable && kinds(r).contains(.locked), "a write-protected drive is blocked as locked, got \(kinds(r))")
        }

        named("FlashDrives.testTooSmallIsBlockedWithSizesAndHugeDrivesAreNot") {  // M22
            let small = row(facts(size: 2_000_000_000), image: 4_194_304_000)
            suite.expect(!small.isSelectable && kinds(small).contains(.tooSmall), "a 2 GB drive cannot take a 4.2 GB image")
            suite.expect(small.notices.first { $0.kind == .tooSmall }?.detail == "The image is 4.2 GB; this drive holds 2 GB.",
                         "the notice names both sizes, got \(String(describing: small.notices.first?.detail))")
            let huge = row(facts(size: 512_000_000_000))
            suite.expect(huge.isSelectable && huge.requiresTypedConfirmation, "a 512 GB drive is selectable and needs the typed name")
        }

        named("FlashDrives.testTheDriveHoldingTheImageIsBlockedAsSourceDrive") {  // M23
            let r = row(facts("disk9"), source: ["disk9"])
            suite.expect(!r.isSelectable && kinds(r).contains(.sourceDrive), "a drive holding the image is blocked, got \(kinds(r))")
            suite.expect(row(facts("disk9"), source: ["disk3"]).isSelectable, "an image on another disk is fine")
        }

        named("FlashDrives.testLargeDriveWarnsAndNeedsTheTypedName") {  // M24
            let big = row(facts(size: 64_000_000_000))
            suite.expect(big.isSelectable && kinds(big).contains(.largeDrive), "64 GB warns but stays selectable")
            suite.expect(big.requiresTypedConfirmation, "64 GB needs the typed name")
            let just = row(facts(size: 63_999_999_488))
            suite.expect(!kinds(just).contains(.largeDrive) && !just.requiresTypedConfirmation, "just under 64 GB does neither")
            let mounted = row(facts(size: 31_914_983_424), volumes: [FlashMountedVolume(name: "BOOT", mountPoint: "/Volumes/BOOT")])
            suite.expect(mounted.requiresTypedConfirmation, "any mounted volume needs the typed name")
            suite.expect(!row(facts()).requiresTypedConfirmation, "a small, unmounted stick does not")
        }

        named("FlashDrives.testUnusualSizeWarns") {
            suite.expect(kinds(row(facts(size: 31_914_983_425))).contains(.unusualSize), "a size that is not a multiple of 512")
            suite.expect(kinds(row(facts(size: 16_777_216), image: 1_048_576)).contains(.unusualSize), "under 64 MiB")
            suite.expect(!kinds(row(facts())).contains(.unusualSize), "an ordinary 32 GB stick is not unusual")
        }

        named("FlashDrives.testSelectableAgreesWithThePolicyForEveryCase") {
            let cases: [(FlashDriveFacts, Set<String>)] = [
                (facts(), []), (facts(writable: false), []), (facts(removable: false), []), (facts("disk0"), []),
                (facts(size: 1_000), []), (facts(size: 300_000_000_000), []), (facts(), ["disk9"]),
                (facts(interconnect: "Secure Digital", location: "Internal"), []),
                (facts(interconnect: "SATA", location: "Internal"), [])]
            var checked = 0
            for (f, source) in cases {
                let request = FlashRequest(device: f.bsdName, registryID: f.registryID, mediaBytes: f.sizeBytes, imageBytes: 4_194_304)
                let allowed = FlashPolicy.evaluate(facts: f, bootStores: boot, request: request, seamPermitted: false) == .allow
                    && !source.contains(f.bsdName)
                suite.expect(row(f, source: source).isSelectable == allowed, "\(f.bsdName) \(f.sizeBytes) agrees with FlashPolicy")
                checked += 1
            }
            suite.expect(checked == 9, "all nine cases were compared")
        }

        named("FlashDrives.testMountedVolumesOfAnAPFSDriveLandOnItsPhysicalDisk") {
            let found = FlashDiskutilList.entries(listPlist: fixture("list-multidisk.plist")) ?? []
            func volumes(_ disk: String) -> [String] { found.first { $0.whole == disk }?.volumes.map(\.name) ?? [] }
            suite.expect(volumes("disk8") == ["backup-8TB"], "the volume mounted from synthesized disk9 belongs to disk8, got \(volumes("disk8"))")
            suite.expect(volumes("disk6").isEmpty, "an unmounted APFS container's disk lists no volumes, got \(volumes("disk6"))")
            suite.expect(volumes("disk3").contains("Macintosh HD"), "the system container keeps its volumes")
            suite.expect(FlashDiskutilList.entries(listPlist: Data("garbage".utf8)) == nil, "an undecodable list is nil")
            suite.expect(found.count >= 8, "the capture has at least its 8 whole disks, got \(found.count)")
        }

        named("FlashDrives.testCatalogScanAgainstTheCapturesAndASyntheticStick") {
            let runner = FlashFakeRunner()
            let d = "/usr/sbin/diskutil"
            runner.responses["\(d) info -plist /"] = fixture("root.plist")
            runner.responses["\(d) apfs list -plist"] = fixture("apfs-list.plist")
            runner.responses["\(d) list -plist"] = listPlist([("disk0", []), ("disk6", []), ("disk10", [("BOOT", "/Volumes/BOOT"), ("DATA", nil)])])
            runner.responses["\(d) info -plist disk0"] = fixture("disk0.plist")
            runner.responses["\(d) info -plist disk6"] = fixture("external-ssd.plist")
            runner.responses["\(d) info -plist disk10"] = infoPlist("disk10")
            let catalog = FlashDriveCatalog(runner: runner, identity: { _ in FlashIdentity(registryID: 555, mediaBytes: nil) })
            guard case .drives(let rows) = catalog.scan(imageBytes: 4_194_304, sourceWholeDisks: []) else {
                return suite.expect(false, "the scan produced drives")
            }
            suite.expect(rows.map(\.id) == ["disk6", "disk10"], "the internal disk0 is hidden and disks sort numerically; got \(rows.map(\.id))")
            let stick = rows.first { $0.id == "disk10" }
            suite.expect(stick?.isSelectable == true, "the stick is selectable")
            suite.expect(stick?.volumes.map(\.mountPoint) == ["/Volumes/BOOT"], "its mounted volume is listed, got \(String(describing: stick?.volumes))")
            suite.expect(stick?.requiresTypedConfirmation == true, "a mounted volume needs the typed name")
            suite.expect(stick?.facts.registryID == 555, "the IOKit registry id is carried into the facts")
            suite.expect(rows.first { $0.id == "disk6" }?.isSelectable == true && rows.first { $0.id == "disk6" }?.requiresTypedConfirmation == true, "the 4 TB external SSD is listed, selectable, and needs the typed name")
        }

        named("FlashDrives.testCatalogOffersNothingWhenTheSystemDiskIsUnknown") {  // M25
            let runner = FlashFakeRunner()
            let d = "/usr/sbin/diskutil"
            runner.responses["\(d) info -plist /"] = Data("garbage".utf8)
            runner.responses["\(d) apfs list -plist"] = fixture("apfs-list.plist")
            runner.responses["\(d) list -plist"] = listPlist([("disk10", [])])
            runner.responses["\(d) info -plist disk10"] = infoPlist("disk10")
            let catalog = FlashDriveCatalog(runner: runner, identity: { _ in FlashIdentity(registryID: 1, mediaBytes: nil) })
            if case .unavailable = catalog.scan(imageBytes: 1, sourceWholeDisks: []) {} else {
                suite.expect(false, "an unreadable boot description must offer no drive at all")
            }
            suite.expect(!runner.calls.contains { $0.contains("disk10") }, "and no drive is even queried")
        }

        named("FlashDrives.testCatalogPrefersTheIOKitMediaSizeAndSkipsUnknownDisks") {
            let runner = FlashFakeRunner()
            let d = "/usr/sbin/diskutil"
            runner.responses["\(d) info -plist /"] = fixture("root.plist")
            runner.responses["\(d) apfs list -plist"] = fixture("apfs-list.plist")
            runner.responses["\(d) list -plist"] = listPlist([("disk10", []), ("disk11", [])])
            runner.responses["\(d) info -plist disk10"] = infoPlist("disk10", size: 31_914_983_424)
            runner.responses["\(d) info -plist disk11"] = infoPlist("disk11")
            let catalog = FlashDriveCatalog(runner: runner, identity: { $0 == "disk10" ? FlashIdentity(registryID: 9, mediaBytes: 31_914_983_936) : nil })
            guard case .drives(let rows) = catalog.scan(imageBytes: 1_048_576, sourceWholeDisks: []) else {
                return suite.expect(false, "the scan produced drives")
            }
            suite.expect(rows.map(\.id) == ["disk10"], "a disk IOKit cannot identify is not offered, got \(rows.map(\.id))")
            suite.expect(rows.first?.facts.sizeBytes == 31_914_983_936, "the IOKit size wins over diskutil's")
        }

        named("FlashDrives.testAnImageUnderTheDrivesMountedVolumeBlocksItWithoutAWholeDiskMatch") {  // M40
            let boot = LuskoFlashDrivesTests.boot
            let volumes = [FlashMountedVolume(name: "BOOT", mountPoint: "/Volumes/BOOT")]
            func blocked(_ paths: [String], _ vols: [FlashMountedVolume]) -> Bool {
                FlashDriveRows.row(for: FlashDriveEntry(facts: facts(), volumes: vols), bootStores: boot, imageBytes: 4_194_304,
                                   sourceWholeDisks: [], sourcePaths: paths).blockingNotice?.kind == .sourceDrive
            }
            suite.expect(blocked(["/Volumes/BOOT/pi/os.img"], volumes), "a file under the mount point")
            suite.expect(blocked(["/Volumes/BOOT"], volumes), "the mount point itself")
            suite.expect(!blocked(["/Volumes/BOOTCAMP/os.img"], volumes), "a different volume that shares a prefix")
            suite.expect(!blocked(["/Users/tester/os.img"], volumes), "a file elsewhere")
            suite.expect(!blocked(["/Users/tester/os.img"], [FlashMountedVolume(name: "Macintosh HD", mountPoint: "/")]), "a volume mounted at / never matches by prefix")
            suite.expect(!blocked([], volumes), "no source paths")
        }

        named("FlashFixtures.testTheScreenshotStatesCoverEveryNoticeAndEveryOutcome") {
            let fixtures = LuskoFlashFixtures.all
            suite.expect(fixtures.count == 21, "21 screen states, got \(fixtures.count)")
            suite.expect(Set(fixtures.map(\.name)).count == 21, "names are unique")
            var kinds = Set<FlashNoticeKind>()
            var outcomes = Set<String>()
            for fixture in fixtures {
                for row in fixture.state.rows { kinds.formUnion(row.notices.map(\.kind)) }
                kinds.formUnion((fixture.state.image?.notices ?? []).map(\.kind))
                if let outcome = fixture.state.outcome { outcomes.insert("\(outcome.kind)") }
            }
            let expected: Set<FlashNoticeKind> = [.systemDrive, .sourceDrive, .locked, .tooSmall, .largeDrive,
                                                  .unusualSize, .windowsImage, .missingPartitionTable]
            suite.expect(expected.isSubset(of: kinds), "every Etcher-style warning appears in a fixture, missing \(expected.subtracting(kinds))")
            suite.expect(outcomes == ["success", "ejectFailed", "failed", "cancelled", "notAuthorised"], "every outcome kind appears, got \(outcomes.sorted())")
            suite.expect(fixtures.filter(\.sheet).count == 3, "three confirm sheets")
        }

        // MARK: image inspection

        named("FlashImage.testPartitionTablesAndTheWindowsLabel") {
            suite.expect(FlashImageInspector.inspect(head: head(mbr: true)).hasPartitionTable, "an MBR signature counts")
            suite.expect(FlashImageInspector.inspect(head: head(gpt: true)).hasGPTHeader, "a GPT header counts")
            suite.expect(!FlashImageInspector.inspect(head: head()).hasPartitionTable, "zeros have no partition table")
            let win = FlashImageInspector.inspect(head: head(mbr: true, isoLabel: "CCCOMA_X64FRE_EN-US_DV9"))
            suite.expect(win.isISO9660 && win.isoLabel == "CCCOMA_X64FRE_EN-US_DV9" && win.looksLikeWindows, "a Windows installer label, got \(win.isoLabel)")
            suite.expect(FlashImageInspector.inspect(head: head(isoLabel: "Win11_23H2_English_x64")).looksLikeWindows, "a Win11_ label")
            let pi = FlashImageInspector.inspect(head: head(mbr: true, isoLabel: "Ubuntu 24.04 amd64"))
            suite.expect(pi.isISO9660 && !pi.looksLikeWindows, "Ubuntu is not Windows")
            suite.expect(!FlashImageInspector.inspect(head: Data(count: 100)).isISO9660, "a short head is no ISO")
        }

        named("FlashImage.testImageNoticesAreWindowsAndMissingPartitionTable") {  // M26
            suite.expect(FlashNotices.image(FlashImageInspector.inspect(head: head(mbr: true))).isEmpty, "a normal image has no notice")
            let bare = FlashNotices.image(FlashImageInspector.inspect(head: head()))
            suite.expect(bare.map(\.kind) == [.missingPartitionTable], "no table -> one warning, got \(bare.map(\.kind))")
            let win = FlashNotices.image(FlashImageInspector.inspect(head: head(mbr: true, isoLabel: "CCCOMA_X64FRE")))
            suite.expect(win.map(\.kind) == [.windowsImage], "a Windows ISO -> one warning, got \(win.map(\.kind))")
            suite.expect((bare + win).allSatisfy { $0.severity == .warning }, "image notices never block")
        }

        named("FlashImage.testTheRealFixtureImageHasNoPartitionTable") {
            let data = (try? Data(contentsOf: URL(fileURLWithPath: LuskoFlashSourcesTests.path("image.img")))) ?? Data()
            suite.expect(data.count == 4_194_304, "the fixture is 4 MiB")
            suite.expect(!FlashImageInspector.inspect(head: data.prefix(FlashImageInspector.headBytes)).hasPartitionTable,
                         "the random fixture has neither an MBR signature nor a GPT header")
        }

        // MARK: formatting

        named("FlashFormat.testBytesDurationAndSpeed") {
            suite.expect(FlashFormat.bytes(0) == "0 B" && FlashFormat.bytes(999) == "999 B", "plain bytes")
            suite.expect(FlashFormat.bytes(4_194_304) == "4.2 MB", "4 MiB, got \(FlashFormat.bytes(4_194_304))")
            suite.expect(FlashFormat.bytes(31_914_983_424) == "31.9 GB", "a 32 GB stick, got \(FlashFormat.bytes(31_914_983_424))")
            suite.expect(FlashFormat.bytes(2_000_000_000) == "2 GB", "a whole number drops .0, got \(FlashFormat.bytes(2_000_000_000))")
            suite.expect(FlashFormat.bytes(256_000_000_000) == "256 GB", "a three digit value has no decimal")
            suite.expect(FlashFormat.duration(seconds: 65) == "1:05" && FlashFormat.duration(seconds: 3723) == "1:02:03", "durations")
            suite.expect(FlashFormat.duration(seconds: nil) == nil && FlashFormat.duration(seconds: .infinity) == nil
                         && FlashFormat.duration(seconds: -1) == nil, "no ETA for nil, infinite or negative")
            suite.expect(FlashFormat.speed(bytesPerSecond: 23_500_000) == "23.5 MB/s" && FlashFormat.speed(bytesPerSecond: nil) == nil, "speed")
        }

        return count
    }
}
