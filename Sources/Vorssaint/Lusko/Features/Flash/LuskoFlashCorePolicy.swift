// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I (docs/plans/LUSKO_FLASH_DESIGN.md §3). The pure safety policy of Lusko Flash: which
// drives may be erased, and why not. Foundation only, so it links into the app, the root
// helper (Sources/LuskoFlashTool) and the test binary, and the UI and the helper cannot
// disagree about what is refused.
//
// The root helper builds `FlashDriveFacts` itself from IOKit and never trusts argv for them;
// argv carries only EXPECTATIONS (registry id, media size, image size).

import Foundation

/// What is true of one whole disk right now. Vocabulary follows IOKit's
/// "Protocol Characteristics": interconnect is "USB", "Secure Digital", "Apple Fabric",
/// "Virtual Interface"; location is "Internal", "External" or "File".
struct FlashDriveFacts: Equatable {
    var bsdName: String
    var model: String = ""
    var isWholeDisk: Bool
    var isWritable: Bool
    var isRemovable: Bool
    var isEjectable: Bool
    var sizeBytes: UInt64
    var registryID: UInt64
    var interconnect: String
    var location: String
    var bsdMajor: UInt32 = 0
    var bsdMinor: UInt32 = 0
}

/// What the caller expects the target to be. `registryID`/`mediaBytes` are the identity
/// recorded when the user confirmed; `imageBytes` is the size of the decoded image.
struct FlashRequest: Equatable {
    var device: String
    var registryID: UInt64
    var mediaBytes: UInt64
    var imageBytes: UInt64
}

/// What the caller expects the SOURCE of a `read` or `clone` to be.
struct FlashReadRequest: Equatable {
    var device: String
    var registryID: UInt64
    var mediaBytes: UInt64
}

/// Whole disks that must never be erased because the running system lives on them.
struct FlashBootStores: Equatable {
    var wholeDisks: Set<String>
}

/// Why a drive is refused. `rawValue` is the machine reason printed in the helper's
/// `error` line and asserted by the device tests.
enum FlashRefusal: String, Equatable {
    case boot
    case notWhole
    case readOnly
    case notRemovable
    case `internal`
    case virtual
    case tooSmall
    case identity
    /// Read only (v2): a zero-byte medium has nothing to back up.
    case empty

    /// Exit code the helper uses: 4 for a changed identity, 3 for every other refusal.
    /// Either way nothing has been written.
    var exitCode: Int32 { self == .identity ? FlashExit.identityMismatch.rawValue : FlashExit.refused.rawValue }
}

enum FlashDecision: Equatable {
    case allow
    case refuse(FlashRefusal)
}

/// The testing build's escape hatch for disk images. Only `rule` is always compiled (so the
/// test binary can pin it); the environment lookup, and the variable's NAME, exist only in a
/// binary built with `-D LUSKO_FLASH_TESTING`. `check-release` fails a staged helper that
/// contains that name.
enum FlashTestingSeam {
    /// Permitted only for a non-root process whose flag is exactly "1": a non-root process
    /// can only ever open devices its user already owns (an `hdiutil attach` image).
    static func rule(euid: UInt32, flagValue: String?) -> Bool {
        euid != 0 && flagValue == "1"
    }

    #if LUSKO_FLASH_TESTING
    static var permitted: Bool {
        rule(euid: UInt32(geteuid()), flagValue: ProcessInfo.processInfo.environment["LUSKO_FLASH_ALLOW_DISK_IMAGE"])
    }
    #else
    static var permitted: Bool { false }
    #endif
}

enum FlashPolicy {
    /// Drives at or above this, or with any mounted volume, need the typed confirmation.
    static let typedConfirmationBytes: UInt64 = 64_000_000_000

    /// Every rule, in order. All of it runs before the first byte is written.
    /// `seamPermitted` relaxes the `virtual` rule for a Virtual Interface + File disk image
    /// and nothing else.
    static func evaluate(facts: FlashDriveFacts, bootStores: FlashBootStores,
                         request: FlashRequest, seamPermitted: Bool) -> FlashDecision {
        if bootStores.wholeDisks.contains(facts.bsdName) { return .refuse(.boot) }
        if !facts.isWholeDisk { return .refuse(.notWhole) }
        if !facts.isWritable { return .refuse(.readOnly) }
        if !(facts.isRemovable || facts.isEjectable) { return .refuse(.notRemovable) }
        let builtInSDSlot = facts.interconnect == "Secure Digital" && facts.isRemovable
        if facts.location == "Internal" && !builtInSDSlot { return .refuse(.internal) }
        let isDiskImage = facts.interconnect == "Virtual Interface" && facts.location == "File"
        let virtual = facts.interconnect == "Virtual Interface" || facts.location == "File"
        if virtual && !(seamPermitted && isDiskImage) { return .refuse(.virtual) }
        if request.imageBytes == 0 || facts.sizeBytes < request.imageBytes { return .refuse(.tooSmall) }
        if facts.registryID != request.registryID || facts.sizeBytes != request.mediaBytes {
            return .refuse(.identity)
        }
        return .allow
    }

    /// WP-I7 (docs/plans/LUSKO_FLASH_BACKUP_DESIGN.md §1). The policy of `read` and of the SOURCE of
    /// `clone`. Refused: boot/system disks, slices, internal disks (the built-in SD slot excepted, as for
    /// write), virtual disks (the testing seam unchanged), a changed identity, a zero-byte medium.
    /// Allowed here and not for write: `readOnly` (a locked SD card is the classic backup), `notRemovable`
    /// (a USB SSD/HDD); size is never a refusal.
    /// Boot and internal disks are NOT backed up: their data is SEP-key encrypted and sealed, a mounted
    /// root cannot be unmounted, and a root raw read of disk0 behind one prompt is an exfiltration primitive.
    static func evaluateRead(facts: FlashDriveFacts, bootStores: FlashBootStores,
                             request: FlashReadRequest, seamPermitted: Bool) -> FlashDecision {
        if bootStores.wholeDisks.contains(facts.bsdName) { return .refuse(.boot) }
        if !facts.isWholeDisk { return .refuse(.notWhole) }
        let builtInSDSlotRead = facts.interconnect == "Secure Digital" && facts.isRemovable
        if facts.location == "Internal" && !builtInSDSlotRead { return .refuse(.internal) }
        let isDiskImageRead = facts.interconnect == "Virtual Interface" && facts.location == "File"
        let virtualRead = facts.interconnect == "Virtual Interface" || facts.location == "File"
        if virtualRead && !(seamPermitted && isDiskImageRead) { return .refuse(.virtual) }
        if facts.registryID != request.registryID || facts.sizeBytes != request.mediaBytes { return .refuse(.identity) }
        if facts.sizeBytes == 0 { return .refuse(.empty) }
        return .allow
    }

    /// The multi-target write policy: EVERY target is judged and the first refusal (in argv order) wins,
    /// so one bad drive among eight refuses all of them before anything is unmounted or opened.
    /// Returns nil when every target is allowed.
    static func evaluateEvery(targets: [(facts: FlashDriveFacts, request: FlashRequest)], bootStores: FlashBootStores,
                              seamPermitted: Bool) -> (index: Int, reason: FlashRefusal)? {
        for (index, target) in targets.enumerated() {
            if case .refuse(let reason) = evaluate(facts: target.facts, bootStores: bootStores,
                                                   request: target.request, seamPermitted: seamPermitted) {
                return (index, reason)
            }
        }
        return nil
    }

    /// The app asks this before it lists a drive: the same rules, with the identity the
    /// drive itself reports (so identity can only refuse inside the helper).
    static func isOfferable(facts: FlashDriveFacts, bootStores: FlashBootStores, imageBytes: UInt64) -> Bool {
        let request = FlashRequest(device: facts.bsdName, registryID: facts.registryID,
                                   mediaBytes: facts.sizeBytes, imageBytes: imageBytes)
        return evaluate(facts: facts, bootStores: bootStores, request: request, seamPermitted: false) == .allow
    }

    static func requiresTypedConfirmation(facts: FlashDriveFacts, hasMountedVolumes: Bool) -> Bool {
        facts.sizeBytes >= typedConfirmationBytes || hasMountedVolumes
    }
}

// MARK: - Fixture decoding (diskutil -plist)

/// Decoders for `diskutil` plists, so the policy is exercised against real captures
/// (Tests/Fixtures/flash). The helper reads IOKit directly; the app's drive list reads these.
enum FlashDiskutilDecoder {
    /// `diskutil info -plist diskN`. `registryID` is not in diskutil's output and comes from IOKit.
    static func facts(infoPlist: Data, registryID: UInt64) -> FlashDriveFacts? {
        guard let dict = (try? PropertyListSerialization.propertyList(from: infoPlist, format: nil)) as? [String: Any],
              let name = dict["DeviceIdentifier"] as? String,
              let size = (dict["Size"] as? NSNumber)?.uint64Value else { return nil }
        func flag(_ key: String) -> Bool { (dict[key] as? Bool) ?? false }
        let bus = (dict["BusProtocol"] as? String) ?? ""
        let isImage = bus == "Disk Image" || (dict["VirtualOrPhysical"] as? String) == "Virtual"
        let interconnect = isImage ? "Virtual Interface" : bus
        let location = isImage ? "File" : (flag("Internal") ? "Internal" : "External")
        return FlashDriveFacts(
            bsdName: name,
            model: (dict["MediaName"] as? String) ?? "",
            isWholeDisk: flag("WholeDisk"),
            isWritable: flag("WritableMedia") || flag("Writable"),
            isRemovable: flag("Removable") || flag("RemovableMedia"),
            isEjectable: flag("Ejectable"),
            sizeBytes: size,
            registryID: registryID,
            interconnect: interconnect,
            location: location)
    }

    /// `diskutil info -plist /` plus `diskutil apfs list -plist`. Protects the whole disk of the
    /// root volume, every physical store behind it, and every APFS container that holds a
    /// System, Data, Preboot, Recovery or VM volume (so a system booted from an external disk
    /// protects that disk). Returns nil on undecodable input: the caller must then refuse
    /// everything rather than guess.
    static func bootStores(rootInfo: Data, apfsList: Data) -> FlashBootStores? {
        guard let root = (try? PropertyListSerialization.propertyList(from: rootInfo, format: nil)) as? [String: Any],
              let list = (try? PropertyListSerialization.propertyList(from: apfsList, format: nil)) as? [String: Any],
              let containers = list["Containers"] as? [[String: Any]] else { return nil }
        var protected = Set<String>()
        if let parent = root["ParentWholeDisk"] as? String { protected.insert(parent) }
        if let id = root["DeviceIdentifier"] as? String, let whole = wholeDisk(of: id) { protected.insert(whole) }
        for store in (root["APFSPhysicalStores"] as? [[String: Any]]) ?? [] {
            if let id = store["APFSPhysicalStore"] as? String, let whole = wholeDisk(of: id) { protected.insert(whole) }
        }
        let systemRoles: Set<String> = ["System", "Data", "Preboot", "Recovery", "VM"]
        for container in containers {
            let volumes = (container["Volumes"] as? [[String: Any]]) ?? []
            let holdsSystem = volumes.contains { volume in
                !systemRoles.isDisjoint(with: Set((volume["Roles"] as? [String]) ?? []))
            }
            guard holdsSystem else { continue }
            if let reference = container["ContainerReference"] as? String { protected.insert(reference) }
            for store in (container["PhysicalStores"] as? [[String: Any]]) ?? [] {
                if let id = store["DeviceIdentifier"] as? String, let whole = wholeDisk(of: id) { protected.insert(whole) }
            }
        }
        return protected.isEmpty ? nil : FlashBootStores(wholeDisks: protected)
    }

    /// "disk3s1s1" -> "disk3"; "disk4" -> "disk4"; anything else -> nil.
    static func wholeDisk(of identifier: String) -> String? {
        guard identifier.hasPrefix("disk") else { return nil }
        let digits = identifier.dropFirst(4).prefix { $0.isNumber }
        guard !digits.isEmpty else { return nil }
        return "disk" + digits
    }
}
