// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I7.7 (docs/plans/LUSKO_FLASH_BACKUP_DESIGN.md §5, ApplePi-Baker's "Advanced Disk panel"). The Disks
// panel: every physical disk and attached disk image from `diskutil list -plist` and `diskutil info -plist`, with its
// model, bus, size, partition table, partitions and mounted volumes, and the three UNPRIVILEGED actions Mount,
// Unmount and Eject.
//
// Which actions a disk gets is a pure decision pinned by tests: never on the disk the Mac runs from, never on an
// internal disk (shown read-only), never on a drive the running Flash job owns. The command is built here too and
// is only ever `/usr/sbin/diskutil mountDisk|unmountDisk|eject /dev/diskN` for a whole-disk name. No root, no
// `force`. Foundation only.

import Foundation

struct FlashDiskPartition: Equatable, Identifiable {
    var id: String          // "disk4s2"
    var name: String        // volume name, or the partition type when it has none
    var content: String     // "Linux", "Windows_FAT_32", "Apple_APFS", ...
    var sizeBytes: UInt64
    var mountPoint: String?
}

enum FlashDiskAction: String, Equatable, CaseIterable {
    case mount, unmount, eject

    var title: String {
        switch self {
        case .mount: return "Mount"
        case .unmount: return "Unmount"
        case .eject: return "Eject"
        }
    }

    var verb: String {
        switch self {
        case .mount: return "mountDisk"
        case .unmount: return "unmountDisk"
        case .eject: return "eject"
        }
    }
}

enum FlashDiskTag: String, Equatable {
    case system, `internal`, locked, diskImage, inUse

    var text: String {
        switch self {
        case .system: return "Mac runs from this"
        case .internal: return "Internal"
        case .locked: return "Locked"
        case .diskImage: return "Disk image"
        case .inUse: return "In use by Flash"
        }
    }
}

struct FlashDiskCard: Equatable, Identifiable {
    var facts: FlashDriveFacts
    /// "GUID (GPT)", "MBR", "None".
    var table: String
    var partitions: [FlashDiskPartition]
    var volumes: [FlashMountedVolume]
    var tags: [FlashDiskTag]
    var actions: [FlashDiskAction]
    /// Why there are no actions (read-only disks), in a sentence.
    var lockedReason: String?

    var id: String { facts.bsdName }
    var name: String { facts.model.isEmpty ? "Untitled disk" : facts.model }
    var subtitle: String {
        var parts = [FlashFormat.bytes(facts.sizeBytes)]
        if !facts.interconnect.isEmpty, facts.interconnect != "Virtual Interface" { parts.append(facts.interconnect) }
        parts.append(table)
        parts.append(facts.bsdName)
        return parts.joined(separator: " · ")
    }
}

struct FlashDisksState: Equatable {
    var cards: [FlashDiskCard] = []
    var message: String?
    var scanning = false
    /// The disk an action is running on, and the last action's result line.
    var working: String?
    var lastResult: String?
}

enum FlashDisksPanel {
    /// `diskutil list -plist`: partitions of each whole disk. Synthesised APFS containers are not listed as disks;
    /// their volumes appear under the physical disk that stores them (the same rule as the drive list).
    static func partitions(listPlist: Data) -> [String: [FlashDiskPartition]]? {
        guard let dict = (try? PropertyListSerialization.propertyList(from: listPlist, format: nil)) as? [String: Any],
              let disks = dict["AllDisksAndPartitions"] as? [[String: Any]] else { return nil }
        var out: [String: [FlashDiskPartition]] = [:]
        for disk in disks {
            guard let id = disk["DeviceIdentifier"] as? String, (disk["APFSPhysicalStores"] as? [[String: Any]]) == nil else { continue }
            out[id] = ((disk["Partitions"] as? [[String: Any]]) ?? []).compactMap { part in
                guard let pid = part["DeviceIdentifier"] as? String else { return nil }
                let content = (part["Content"] as? String) ?? ""
                let volume = (part["VolumeName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                let mount = (part["MountPoint"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                let unnamed = content == "Apple_APFS_ISC" ? "System firmware" : readableContent(content)
                return FlashDiskPartition(id: pid, name: volume ?? unnamed, content: content,
                                          sizeBytes: (part["Size"] as? NSNumber)?.uint64Value ?? 0, mountPoint: mount)
            }
        }
        return out
    }

    /// Whole disks that are synthesised APFS containers (not physical: never shown as their own card).
    static func synthesized(listPlist: Data) -> Set<String> {
        guard let dict = (try? PropertyListSerialization.propertyList(from: listPlist, format: nil)) as? [String: Any],
              let disks = dict["AllDisksAndPartitions"] as? [[String: Any]] else { return [] }
        return Set(disks.compactMap { disk in
            (disk["APFSPhysicalStores"] as? [[String: Any]]) != nil ? disk["DeviceIdentifier"] as? String : nil
        })
    }

    /// `Content` of a whole disk from `diskutil info -plist`.
    static func tableName(_ content: String?) -> String {
        switch content {
        case "GUID_partition_scheme": return "GUID (GPT)"
        case "FDisk_partition_scheme": return "MBR"
        case nil, ""?: return "No partition table"
        case let other?: return readableContent(other)
        }
    }

    static func readableContent(_ content: String) -> String {
        switch content {
        case "Linux": return "Linux"
        case "Windows_FAT_32", "DOS_FAT_32": return "FAT32"
        case "Windows_FAT_16", "DOS_FAT_16": return "FAT16"
        case "Windows_NTFS": return "NTFS"
        case "Microsoft Basic Data": return "Basic data"
        case "EFI": return "EFI"
        case "Apple_APFS": return "APFS"
        case "Apple_APFS_ISC": return "APFS (firmware)"
        case "Apple_APFS_Recovery": return "APFS (recovery)"
        case "Apple_HFS": return "Mac OS Extended"
        case "Linux_Swap": return "Linux swap"
        case "": return "Unknown"
        default: return content.replacingOccurrences(of: "_", with: " ")
        }
    }

    /// One card. `busy` is every whole disk the running Flash job reads or writes.
    static func card(facts: FlashDriveFacts, table: String, partitions: [FlashDiskPartition], volumes: [FlashMountedVolume],
                     bootStores: FlashBootStores, busy: Set<String>) -> FlashDiskCard {
        var tags: [FlashDiskTag] = []
        let isBoot = bootStores.wholeDisks.contains(facts.bsdName)
        let isImage = facts.interconnect == "Virtual Interface" || facts.location == "File"
        let builtInSD = facts.interconnect == "Secure Digital" && facts.isRemovable
        let isInternal = facts.location == "Internal" && !builtInSD
        if isBoot { tags.append(.system) }
        if isInternal { tags.append(.internal) }
        if isImage { tags.append(.diskImage) }
        if !facts.isWritable { tags.append(.locked) }
        if busy.contains(facts.bsdName) { tags.append(.inUse) }

        var reason: String?
        if isBoot { reason = "The Mac is running from this disk, so it is shown read-only." }
        else if isInternal { reason = "Internal disks are shown read-only." }
        else if busy.contains(facts.bsdName) { reason = "Flash is using this drive. Its buttons return when the job ends." }
        else if !FlashProtocol.isWholeDiskName(facts.bsdName) { reason = "Not a whole disk." }

        var actions: [FlashDiskAction] = []
        if reason == nil {
            let mounted = !volumes.isEmpty
            // A plain partition with a filesystem macOS reads and no mount point; an APFS partition's volumes are
            // mounted from a synthesised disk, so "not mounted" there means no volume of this disk is mounted.
            let plain = partitions.contains { $0.mountPoint == nil && isMountable($0.content) && $0.content != "Apple_APFS" }
            let apfs = !mounted && partitions.contains { $0.content == "Apple_APFS" }
            if plain || apfs { actions.append(.mount) }
            if mounted { actions.append(.unmount) }
            if facts.isEjectable || facts.isRemovable || isImage { actions.append(.eject) }
        }
        return FlashDiskCard(facts: facts, table: table, partitions: partitions, volumes: volumes, tags: tags,
                             actions: actions, lockedReason: reason)
    }

    /// Contents macOS can mount (Linux ext, swap and EFI are not offered as a reason to show Mount).
    static func isMountable(_ content: String) -> Bool {
        ["Windows_FAT_32", "DOS_FAT_32", "Windows_FAT_16", "DOS_FAT_16", "Windows_NTFS", "Microsoft Basic Data",
         "Apple_APFS", "Apple_HFS", "Windows_FAT_12", "DOS_FAT_12", "ExFAT"].contains(content)
    }

    /// The exact command for an action, or nil when the card does not offer it. Unprivileged `diskutil` on
    /// `/dev/diskN` only; never `force`.
    static func command(_ action: FlashDiskAction, card: FlashDiskCard) -> [String]? {
        guard card.actions.contains(action), FlashProtocol.isWholeDiskName(card.facts.bsdName) else { return nil }
        return ["/usr/sbin/diskutil", action.verb, "/dev/" + card.facts.bsdName]
    }

    /// External drives first (what the owner came for), then disk images, then internal disks; by name inside each.
    static func sorted(_ cards: [FlashDiskCard]) -> [FlashDiskCard] {
        func rank(_ c: FlashDiskCard) -> Int {
            if c.tags.contains(.system) || c.tags.contains(.internal) { return 2 }
            if c.tags.contains(.diskImage) { return 1 }
            return 0
        }
        return cards.sorted { a, b in
            rank(a) != rank(b) ? rank(a) < rank(b) : a.facts.bsdName.compare(b.facts.bsdName, options: .numeric) == .orderedAscending
        }
    }

    static func resultLine(_ action: FlashDiskAction, card: FlashDiskCard, ok: Bool) -> String {
        let done: String
        switch action {
        case .mount: done = "mounted"
        case .unmount: done = "unmounted"
        case .eject: done = "ejected"
        }
        return ok ? "\(card.name) was \(done)." : "\(card.name) could not be \(done). A volume may be in use."
    }
}

/// Builds the cards from the system (or from fixtures in tests).
struct FlashDisksCatalog {
    var runner: FlashCommandRunning
    var identity: (String) -> FlashIdentity?

    func scan(busy: Set<String>) -> (cards: [FlashDiskCard], message: String?) {
        guard let rootInfo = runner.run([FlashDriveCatalog.diskutil, "info", "-plist", "/"]),
              let apfs = runner.run([FlashDriveCatalog.diskutil, "apfs", "list", "-plist"]),
              let boot = FlashDiskutilDecoder.bootStores(rootInfo: rootInfo, apfsList: apfs) else {
            return ([], "Could not tell which disk the Mac is running from, so no disk is shown.")
        }
        guard let list = runner.run([FlashDriveCatalog.diskutil, "list", "-plist"]),
              let found = FlashDiskutilList.entries(listPlist: list),
              let parts = FlashDisksPanel.partitions(listPlist: list) else { return ([], "Could not list the disks.") }
        let synthesized = FlashDisksPanel.synthesized(listPlist: list)
        var cards: [FlashDiskCard] = []
        for item in found where FlashProtocol.isWholeDiskName(item.whole) && !synthesized.contains(item.whole) {
            guard let info = runner.run([FlashDriveCatalog.diskutil, "info", "-plist", item.whole]),
                  var facts = FlashDiskutilDecoder.facts(infoPlist: info, registryID: identity(item.whole)?.registryID ?? 0) else { continue }
            if let media = identity(item.whole)?.mediaBytes, media > 0 { facts.sizeBytes = media }
            let content = ((try? PropertyListSerialization.propertyList(from: info, format: nil)) as? [String: Any])?["Content"] as? String
            cards.append(FlashDisksPanel.card(facts: facts, table: FlashDisksPanel.tableName(content),
                                              partitions: parts[item.whole] ?? [], volumes: item.volumes,
                                              bootStores: boot, busy: busy))
        }
        return (FlashDisksPanel.sorted(cards), nil)
    }
}
