// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I1: the safety policy of Lusko Flash, against real `diskutil` captures from a test Mac
// (Tests/Fixtures/flash) plus a few labelled-synthetic drives for hardware the capture host did
// not have attached (a built-in SD slot with a card, an internal SATA disk). Run with
// `./build.sh --test-suite=lusko-flash`. Every expectation is a hardcoded literal.
//
// Each test names the mutation (Tests/LuskoFlashMutations.sh, M-numbers from
// docs/plans/LUSKO_FLASH_DESIGN.md §6) that turns it red.

import Foundation

enum LuskoFlashPolicyTests {
    static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Fixtures/flash")

    static func fixture(_ name: String) -> Data {
        (try? Data(contentsOf: fixtures.appendingPathComponent(name))) ?? Data()
    }

    // Real captures. The registry ids are arbitrary but fixed: diskutil does not print them.
    static var disk0: FlashDriveFacts { FlashDiskutilDecoder.facts(infoPlist: fixture("disk0.plist"), registryID: 100)! }
    static var externalSSD: FlashDriveFacts { FlashDiskutilDecoder.facts(infoPlist: fixture("external-ssd.plist"), registryID: 200)! }
    static var diskImage: FlashDriveFacts { FlashDiskutilDecoder.facts(infoPlist: fixture("diskimage.plist"), registryID: 300)! }

    /// SYNTHETIC: a 32 GB USB stick as IOKit reports one (USB, External, removable, ejectable).
    static var usbStick: FlashDriveFacts {
        FlashDriveFacts(bsdName: "disk9", model: "USB Flash Disk", isWholeDisk: true, isWritable: true,
                        isRemovable: true, isEjectable: true, sizeBytes: 31_914_983_424, registryID: 4_294_971_234,
                        interconnect: "USB", location: "External")
    }

    /// SYNTHETIC: the built-in SD reader on a Mac17,6 with a card in it: internal, removable, Secure Digital.
    static var sdCard: FlashDriveFacts {
        var f = usbStick
        f.bsdName = "disk5"; f.model = "SD Card"; f.interconnect = "Secure Digital"; f.location = "Internal"
        f.isEjectable = true; f.sizeBytes = 31_914_983_424
        return f
    }

    static func request(_ f: FlashDriveFacts, image: UInt64 = 4_194_304) -> FlashRequest {
        FlashRequest(device: f.bsdName, registryID: f.registryID, mediaBytes: f.sizeBytes, imageBytes: image)
    }

    static let boot = FlashBootStores(wholeDisks: ["disk0", "disk3"])

    static func decide(_ f: FlashDriveFacts, image: UInt64 = 4_194_304, seam: Bool = false,
                       stores: FlashBootStores = boot) -> FlashDecision {
        FlashPolicy.evaluate(facts: f, bootStores: stores, request: request(f, image: image), seamPermitted: seam)
    }

    // MARK: tests

    static func run(_ suite: TestSuite) -> Int {
        var count = 0
        func named(_ name: String, _ body: () -> Void) { count += 1; suite.run(name, body) }

        named("FlashPolicy.testFixturesDecodeToTheCapturedFacts") {
            let d0 = disk0, ssd = externalSSD, img = diskImage
            suite.expect(d0.bsdName == "disk0" && d0.location == "Internal" && d0.interconnect == "Apple Fabric",
                         "disk0 is the internal Apple Fabric SSD: \(d0)")
            suite.expect(d0.sizeBytes == 4_002_222_325_760 && d0.isWholeDisk && d0.isWritable && !d0.isRemovable && !d0.isEjectable,
                         "disk0 is a 4 TB writable whole disk, neither removable nor ejectable")
            suite.expect(ssd.bsdName == "disk6" && ssd.location == "External" && ssd.interconnect == "USB" && ssd.isEjectable && !ssd.isRemovable,
                         "disk6 is a USB SSD that is ejectable but not 'removable': \(ssd)")
            suite.expect(img.bsdName == "disk4" && img.location == "File" && img.interconnect == "Virtual Interface" && img.sizeBytes == 67_108_864,
                         "disk4 is a 64 MiB disk image, normalised to Virtual Interface + File: \(img)")
            suite.expect(img.isRemovable && img.isEjectable, "diskutil reports a disk image as removable and ejectable")
        }

        named("FlashPolicy.testBootStoreIsRefused") {  // M1
            suite.expect(decide(disk0) == .refuse(.boot), "disk0 holds the running system: refused as boot, not as internal: \(decide(disk0))")
            var synthesized = usbStick; synthesized.bsdName = "disk3"
            suite.expect(decide(synthesized) == .refuse(.boot), "the synthesized APFS container disk is protected too")
        }

        named("FlashPolicy.testBootStoresDecodeFromRealCaptures") {
            let stores = FlashDiskutilDecoder.bootStores(rootInfo: fixture("root.plist"), apfsList: fixture("apfs-list.plist"))
            suite.expect(stores?.wholeDisks == ["disk0", "disk1", "disk2", "disk3"],
                         "root volume on disk3 backed by disk0s2, plus the iSC and recovery containers: \(String(describing: stores?.wholeDisks))")
            suite.expect(stores?.wholeDisks.contains("disk6") == false && stores?.wholeDisks.contains("disk7") == false,
                         "the external SSD and its container are not boot stores")
            suite.expect(FlashDiskutilDecoder.bootStores(rootInfo: Data("nope".utf8), apfsList: fixture("apfs-list.plist")) == nil,
                         "undecodable input yields nil, so the caller refuses everything")
        }

        named("FlashPolicy.testBootingFromAnExternalDiskProtectsThatDisk") {
            // SYNTHETIC: the system volume group lives in container disk7 backed by external disk6s2.
            func plist(_ object: [String: Any]) -> Data {
                (try? PropertyListSerialization.data(fromPropertyList: object, format: .xml, options: 0)) ?? Data()
            }
            let root = plist(["DeviceIdentifier": "disk7s1s1", "ParentWholeDisk": "disk7",
                              "APFSPhysicalStores": [["APFSPhysicalStore": "disk6s2"]]])
            let list = plist(["Containers": [[
                "ContainerReference": "disk7",
                "PhysicalStores": [["DeviceIdentifier": "disk6s2"]],
                "Volumes": [["Roles": ["System"]], ["Roles": ["Data"]]]]]])
            let stores = FlashDiskutilDecoder.bootStores(rootInfo: root, apfsList: list)
            suite.expect(stores?.wholeDisks == ["disk6", "disk7"], "the external boot disk is protected: \(String(describing: stores?.wholeDisks))")
            suite.expect(decide(externalSSD, stores: stores!) == .refuse(.boot), "and refused as the target")
        }

        named("FlashPolicy.testInternalSataIsRefused") {  // M2
            // SYNTHETIC: an internal SATA disk that reports itself ejectable.
            var sata = usbStick; sata.bsdName = "disk2"; sata.interconnect = "SATA"; sata.location = "Internal"
            sata.isRemovable = false; sata.isEjectable = true
            suite.expect(decide(sata) == .refuse(.internal), "internal SATA is refused: \(decide(sata))")
        }

        named("FlashPolicy.testInternalRemovableNonSDIsRefused") {  // M3
            // SYNTHETIC: internal and removable, but not an SD reader.
            var odd = usbStick; odd.bsdName = "disk2"; odd.interconnect = "PCI-Express"; odd.location = "Internal"
            suite.expect(decide(odd) == .refuse(.internal), "the SD exception needs the Secure Digital protocol: \(decide(odd))")
        }

        named("FlashPolicy.testBuiltInSDSlotIsAccepted") {
            suite.expect(decide(sdCard) == .allow, "a card in the built-in SD slot is a valid target: \(decide(sdCard))")
            var fixedSD = sdCard; fixedSD.isRemovable = false; fixedSD.isEjectable = false
            suite.expect(decide(fixedSD) == .refuse(.notRemovable), "but an SD-protocol disk that is neither removable nor ejectable is not")
        }

        named("FlashPolicy.testUSBStickAndExternalSSDAreOffered") {
            suite.expect(decide(usbStick) == .allow, "a USB stick is allowed")
            var ssd = externalSSD; ssd.sizeBytes = 128_000_000_000
            suite.expect(decide(ssd) == .allow, "an external USB SSD (ejectable, not removable) is allowed: \(decide(ssd))")
        }

        named("FlashPolicy.testNotWholeReadOnlyNotRemovable") {
            var slice = usbStick; slice.isWholeDisk = false
            var ro = usbStick; ro.isWritable = false
            var fixed = usbStick; fixed.isRemovable = false; fixed.isEjectable = false
            suite.expect(decide(slice) == .refuse(.notWhole), "a slice is refused")
            suite.expect(decide(ro) == .refuse(.readOnly), "read-only media is refused")
            suite.expect(decide(fixed) == .refuse(.notRemovable), "media that is neither removable nor ejectable is refused")
        }

        named("FlashPolicy.testDiskImageIsRefusedInRelease") {
            suite.expect(decide(diskImage) == .refuse(.virtual), "a disk image is virtual: \(decide(diskImage))")
            var ram = usbStick; ram.interconnect = "Virtual Interface"; ram.location = "Internal"
            suite.expect(decide(ram) == .refuse(.internal), "a Virtual Interface disk at an Internal location hits the internal rule first: \(decide(ram))")
            var ramExternal = usbStick; ramExternal.interconnect = "Virtual Interface"
            suite.expect(decide(ramExternal) == .refuse(.virtual), "a Virtual Interface disk elsewhere is refused as virtual")
            var file = usbStick; file.location = "File"
            suite.expect(decide(file) == .refuse(.virtual), "a file-backed disk is refused")
        }

        named("FlashPolicy.testSeamRelaxesOnlyTheDiskImageRule") {
            suite.expect(decide(diskImage, seam: true) == .allow, "the testing seam admits a disk image: \(decide(diskImage, seam: true))")
            var viOnly = diskImage; viOnly.location = "External"
            var fileOnly = diskImage; fileOnly.interconnect = "USB"
            suite.expect(decide(viOnly, seam: true) == .refuse(.virtual), "Virtual Interface at a non-File location is still refused")
            suite.expect(decide(fileOnly, seam: true) == .refuse(.virtual), "File location on a non-virtual interconnect is still refused")
            suite.expect(decide(disk0, seam: true) == .refuse(.boot), "the seam never admits the boot disk")
            var smallImage = diskImage; smallImage.sizeBytes = 1_000
            suite.expect(decide(smallImage, image: 2_000, seam: true) == .refuse(.tooSmall), "the seam does not relax size")
        }

        named("FlashTestingSeam.testRootIsNeverPermitted") {  // M5
            suite.expect(FlashTestingSeam.rule(euid: 0, flagValue: "1") == false, "root is never permitted")
            suite.expect(FlashTestingSeam.rule(euid: 501, flagValue: "1") == true, "a user with the flag is permitted")
            suite.expect(FlashTestingSeam.rule(euid: 501, flagValue: nil) == false, "no flag, no seam")
            suite.expect(FlashTestingSeam.rule(euid: 501, flagValue: "0") == false && FlashTestingSeam.rule(euid: 501, flagValue: "yes") == false,
                         "only the exact value 1 counts")
        }

        named("FlashPolicy.testOversizeRefused") {  // M6
            suite.expect(decide(usbStick, image: 31_914_983_425) == .refuse(.tooSmall), "one byte over the drive is refused")
            suite.expect(decide(usbStick, image: 31_914_983_424) == .allow, "an exact fit is allowed")
            suite.expect(decide(usbStick, image: 0) == .refuse(.tooSmall), "a zero-byte image is refused")
        }

        named("FlashPolicy.testLargeDrivesAreAllowedButNeedTheTypedName") {  // M16
            var big = usbStick; big.sizeBytes = 500_107_862_016
            suite.expect(decide(big) == .allow, "a 500 GB external drive is allowed: \(decide(big))")
            var huge = externalSSD; huge.sizeBytes = 4_000_787_030_016
            suite.expect(decide(huge) == .allow, "a 4 TB external SSD is allowed: \(decide(huge))")
            suite.expect(FlashPolicy.isOfferable(facts: big, bootStores: boot, imageBytes: 4_194_304), "and it is offered")
            suite.expect(FlashPolicy.requiresTypedConfirmation(facts: big, hasMountedVolumes: false),
                         "but a 500 GB drive requires the typed name")
            suite.expect(!FlashPolicy.requiresTypedConfirmation(facts: usbStick, hasMountedVolumes: false),
                         "while a 32 GB stick with nothing mounted does not")
        }

        named("FlashPolicy.testIdentityMismatch") {  // M7
            let f = usbStick
            let replugged = FlashRequest(device: f.bsdName, registryID: f.registryID &+ 1, mediaBytes: f.sizeBytes, imageBytes: 1_000_000)
            let swapped = FlashRequest(device: f.bsdName, registryID: f.registryID, mediaBytes: f.sizeBytes - 512, imageBytes: 1_000_000)
            suite.expect(FlashPolicy.evaluate(facts: f, bootStores: boot, request: replugged, seamPermitted: false) == .refuse(.identity),
                         "a new registry id on the same diskN is a different drive")
            suite.expect(FlashPolicy.evaluate(facts: f, bootStores: boot, request: swapped, seamPermitted: false) == .refuse(.identity),
                         "a different media size is a different drive")
            suite.expect(FlashRefusal.identity.exitCode == 4 && FlashRefusal.boot.exitCode == 3 && FlashRefusal.tooSmall.exitCode == 3,
                         "identity exits 4, every other refusal exits 3")
        }

        named("FlashPolicy.testOfferabilityMatchesTheHelperPolicy") {
            suite.expect(FlashPolicy.isOfferable(facts: usbStick, bootStores: boot, imageBytes: 1_000_000), "the app lists a usable stick")
            suite.expect(!FlashPolicy.isOfferable(facts: disk0, bootStores: boot, imageBytes: 1_000_000), "the app never lists the boot disk")
            suite.expect(!FlashPolicy.isOfferable(facts: diskImage, bootStores: boot, imageBytes: 1_000_000), "the app never lists a disk image")
            suite.expect(!FlashPolicy.isOfferable(facts: usbStick, bootStores: boot, imageBytes: 40_000_000_000), "the app does not list a drive that is too small")
        }

        named("FlashPolicy.testTypedConfirmationRules") {
            var small = usbStick; small.sizeBytes = 63_999_999_999
            var edge = usbStick; edge.sizeBytes = 64_000_000_000
            suite.expect(!FlashPolicy.requiresTypedConfirmation(facts: small, hasMountedVolumes: false), "63.99 GB with nothing mounted: no typed confirm")
            suite.expect(FlashPolicy.requiresTypedConfirmation(facts: edge, hasMountedVolumes: false), "64 GB: typed confirm")
            suite.expect(FlashPolicy.requiresTypedConfirmation(facts: small, hasMountedVolumes: true), "any mounted volume: typed confirm")
        }

        // MARK: read policy (v2) and the multi-target rule

        func decideRead(_ f: FlashDriveFacts, seam: Bool = false, registry: UInt64? = nil, media: UInt64? = nil,
                        stores: FlashBootStores = boot) -> FlashDecision {
            FlashPolicy.evaluateRead(facts: f, bootStores: stores,
                                     request: FlashReadRequest(device: f.bsdName, registryID: registry ?? f.registryID, mediaBytes: media ?? f.sizeBytes),
                                     seamPermitted: seam)
        }

        named("ReadPolicy.testBootRefused") {  // B1
            suite.expect(decideRead(disk0) == .refuse(.boot), "disk0 is never read: \(decideRead(disk0))")
            var synthesized = usbStick; synthesized.bsdName = "disk3"
            suite.expect(decideRead(synthesized) == .refuse(.boot), "the synthesized APFS container disk is protected too")
            var ext = externalSSD; ext.bsdName = "disk6"
            suite.expect(decideRead(ext, stores: FlashBootStores(wholeDisks: ["disk6"])) == .refuse(.boot), "a system booted from an external disk protects it from backup")
        }

        named("ReadPolicy.testInternalRefused") {  // B2
            var sata = usbStick; sata.bsdName = "disk2"; sata.interconnect = "SATA"; sata.location = "Internal"
            sata.isRemovable = false; sata.isEjectable = true
            suite.expect(decideRead(sata) == .refuse(.internal), "internal SATA is not backed up: \(decideRead(sata))")
            var odd = usbStick; odd.bsdName = "disk2"; odd.interconnect = "PCI-Express"; odd.location = "Internal"
            suite.expect(decideRead(odd) == .refuse(.internal), "an internal removable non-SD disk is not backed up either")
            suite.expect(decideRead(sdCard) == .allow, "the built-in SD slot is: \(decideRead(sdCard))")
        }

        named("ReadPolicy.testTable") {
            suite.expect(decideRead(usbStick) == .allow, "a USB stick")
            var locked = usbStick; locked.isWritable = false
            suite.expect(decideRead(locked) == .allow, "a LOCKED card or stick is the classic backup: \(decideRead(locked))")
            var ssd = usbStick; ssd.isRemovable = false; ssd.isEjectable = false
            suite.expect(decideRead(ssd) == .allow, "a non-removable USB SSD is backed up: \(decideRead(ssd))")
            var huge = usbStick; huge.sizeBytes = 4_000_787_030_016
            suite.expect(decideRead(huge) == .allow, "size is never a refusal")
            var slice = usbStick; slice.isWholeDisk = false
            suite.expect(decideRead(slice) == .refuse(.notWhole), "a slice")
            suite.expect(decideRead(diskImage) == .refuse(.virtual), "a disk image in release: \(decideRead(diskImage))")
            suite.expect(decideRead(diskImage, seam: true) == .allow, "the testing seam relaxes only that")
            suite.expect(decideRead(usbStick, registry: usbStick.registryID &+ 1) == .refuse(.identity), "a replugged drive")
            suite.expect(decideRead(usbStick, media: usbStick.sizeBytes - 512) == .refuse(.identity), "a different size")
            var empty = usbStick; empty.sizeBytes = 0
            suite.expect(decideRead(empty, media: 0) == .refuse(.empty), "a zero-byte medium has nothing to back up: \(decideRead(empty, media: 0))")
            suite.expect(FlashRefusal.empty.exitCode == 3 && FlashRefusal.identity.exitCode == 4, "exit codes")
        }

        named("FlashPolicy.testEveryTargetEvaluated") {  // B18
            let good = usbStick
            var small = usbStick; small.bsdName = "disk10"; small.registryID = 5; small.sizeBytes = 1_000_000
            var third = usbStick; third.bsdName = "disk11"; third.registryID = 6
            func pair(_ f: FlashDriveFacts) -> (facts: FlashDriveFacts, request: FlashRequest) { (f, request(f, image: 4_194_304)) }
            let verdict = FlashPolicy.evaluateEvery(targets: [pair(good), pair(small), pair(third)], bootStores: boot, seamPermitted: false)
            suite.expect(verdict?.index == 1 && verdict?.reason == .tooSmall, "a bad SECOND target refuses the whole set: \(String(describing: verdict))")
            var last = usbStick; last.bsdName = "disk12"; last.registryID = 7
            let boots = FlashPolicy.evaluateEvery(targets: [pair(good), pair(third), pair(disk0)], bootStores: boot, seamPermitted: false)
            suite.expect(boots?.index == 2 && boots?.reason == .boot, "and a bad LAST one: \(String(describing: boots))")
            suite.expect(FlashPolicy.evaluateEvery(targets: [pair(good), pair(third), pair(last)], bootStores: boot, seamPermitted: false) == nil,
                         "three good drives are all allowed")
            let two = FlashPolicy.evaluateEvery(targets: [pair(small), pair(disk0)], bootStores: boot, seamPermitted: false)
            suite.expect(two?.index == 0, "the first refusal in argv order wins")
        }

        return count
    }
}
