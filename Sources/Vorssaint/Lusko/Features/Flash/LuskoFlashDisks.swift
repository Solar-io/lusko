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
        case .mount: return LuskoToolWords.text("Mount")
        case .unmount: return LuskoToolWords.text("Unmount")
        case .eject: return LuskoToolWords.text("Eject")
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
    case system, `internal`, locked, diskImage, macOSImage, inUse

    var text: String {
        switch self {
        case .system: return LuskoToolWords.text("Mac runs from this")
        case .internal: return LuskoToolWords.text("Internal")
        case .locked: return LuskoToolWords.text("Locked")
        case .diskImage: return LuskoToolWords.text("Disk image")
        case .macOSImage: return LuskoToolWords.text("Used by macOS")
        case .inUse: return LuskoToolWords.text("In use by Flash")
        }
    }
}

/// The three kinds of disk the Disks page lists, each under its own heading, in this order. A disk image is a file macOS
/// attached (a .dmg, or a Cryptex the system mounts for itself); diskutil calls it external, but it is not a drive.
enum FlashDiskGroup: String, Equatable, CaseIterable {
    case drives, images, `internal`

    var title: String {
        switch self {
        case .drives: return LuskoToolWords.text("Removable drives")
        case .images: return LuskoToolWords.text("Disk images")
        case .internal: return LuskoToolWords.text("Internal disks")
        }
    }

    /// The line a group shows when it has nothing in it. Only the drives group is shown empty: it is what the page is for.
    var emptyLine: String? {
        self == .drives ? LuskoToolWords.text("No USB stick, SD card or external drive is connected.") : nil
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
    var name: String { facts.model.isEmpty ? LuskoToolWords.text("Untitled disk") : facts.model }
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
            out[id] = ((disk[LuskoToolWords.text("Partitions")] as? [[String: Any]]) ?? []).compactMap { part in
                guard let pid = part["DeviceIdentifier"] as? String else { return nil }
                let content = (part[LuskoToolWords.text("Content")] as? String) ?? ""
                let volume = (part["VolumeName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                let mount = (part["MountPoint"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                let unnamed = content == "Apple_APFS_ISC" ? LuskoToolWords.text("System firmware") : readableContent(content)
                return FlashDiskPartition(id: pid, name: volume ?? unnamed, content: content,
                                          sizeBytes: (part[LuskoToolWords.text("Size")] as? NSNumber)?.uint64Value ?? 0, mountPoint: mount)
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
        case nil, ""?: return LuskoToolWords.text("No partition table")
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
        case "Apple_APFS_Recovery": return LuskoToolWords.text("APFS (recovery)")
        case "Apple_HFS": return "Mac OS Extended"
        case "Linux_Swap": return "Linux swap"
        case "": return LuskoToolWords.text("Unknown")
        default: return content.replacingOccurrences(of: "_", with: " ")
        }
    }

    /// One card. `busy` is every whole disk the running Flash job reads or writes.
    static func card(facts: FlashDriveFacts, table: String, partitions: [FlashDiskPartition], volumes: [FlashMountedVolume],
                     bootStores: FlashBootStores, busy: Set<String>) -> FlashDiskCard {
        var tags: [FlashDiskTag] = []
        let isBoot = bootStores.wholeDisks.contains(facts.bsdName)
        let isImage = isDiskImage(facts)
        let usedByMacOS = isImage && isMacOSImage(partitions: partitions, volumes: volumes)
        let builtInSD = facts.interconnect == "Secure Digital" && facts.isRemovable
        let isInternal = facts.location == "Internal" && !builtInSD
        if isBoot { tags.append(.system) }
        if isInternal { tags.append(.internal) }
        // An image macOS mounted for itself says so instead; "Locked" adds nothing to that.
        if usedByMacOS { tags.append(.macOSImage) } else {
            if isImage { tags.append(.diskImage) }
            if !facts.isWritable { tags.append(.locked) }
        }
        if busy.contains(facts.bsdName) { tags.append(.inUse) }

        var reason: String?
        if isBoot { reason = LuskoToolWords.text("The Mac is running from this disk, so it is shown read-only.") }
        else if isInternal { reason = LuskoToolWords.text("Internal disks are shown read-only.") }
        else if usedByMacOS { reason = LuskoToolWords.text("macOS attached this image for its own use, so it is shown read-only.") }
        else if busy.contains(facts.bsdName) { reason = LuskoToolWords.text("Flash is using this drive. Its buttons return when the job ends.") }
        else if !FlashProtocol.isWholeDiskName(facts.bsdName) { reason = LuskoToolWords.text("Not a whole disk.") }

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

    /// A file attached as a disk. diskutil reports one as external and removable, so neither flag tells it from a drive:
    /// the decoder turns its "Disk Image" bus or "Virtual" kind into these two values.
    static func isDiskImage(_ facts: FlashDriveFacts) -> Bool {
        facts.interconnect == "Virtual Interface" || facts.location == "File"
    }

    /// Where macOS mounts images it attaches for itself: Cryptexes (Safari, the system's own, Xcode's developer disk), and
    /// simulator runtimes. A .dmg a person opens mounts under /Volumes or wherever they chose, never here.
    static let macOSImageMountPrefixes = ["/System/", "/private/var/run/com.apple.security.cryptexd/", "/Library/Developer/CoreSimulator/"]

    /// An image macOS attached for its own use. Detaching one can break the app or tool that relies on it, so it gets no
    /// buttons. Known by where its volume is mounted, or by a Cryptex volume name when it is not mounted.
    static func isMacOSImage(partitions: [FlashDiskPartition], volumes: [FlashMountedVolume]) -> Bool {
        let mounts = volumes.map(\.mountPoint) + partitions.compactMap(\.mountPoint)
        if mounts.contains(where: { mount in macOSImageMountPrefixes.contains { mount.hasPrefix($0) } }) { return true }
        let names = volumes.map(\.name) + partitions.map(\.name)
        return names.contains { $0.range(of: "cryptex", options: .caseInsensitive) != nil }
    }

    static func group(of card: FlashDiskCard) -> FlashDiskGroup {
        if card.tags.contains(.system) || card.tags.contains(.internal) { return .internal }
        if card.tags.contains(.diskImage) || card.tags.contains(.macOSImage) { return .images }
        return .drives
    }

    /// The page's sections: drives always (empty says so), then images and internal disks when there are any. Cards keep
    /// the order `sorted` gives them.
    static func groups(_ cards: [FlashDiskCard]) -> [(group: FlashDiskGroup, cards: [FlashDiskCard])] {
        FlashDiskGroup.allCases.compactMap { group in
            let members = sorted(cards).filter { self.group(of: $0) == group }
            return members.isEmpty && group.emptyLine == nil ? nil : (group, members)
        }
    }

    /// The page's first line: how many drives are plugged in. Disk images and internal disks are not drives.
    static func headline(_ cards: [FlashDiskCard]) -> String {
        let drives = cards.filter { group(of: $0) == .drives }.count
        switch drives {
        case 0: return LuskoToolWords.text("No removable drive")
        case 1: return LuskoToolWords.text("1 removable drive")
        default: return String(format: LuskoToolWords.text("%@ removable drives"), "\(drives)")
        }
    }

    /// Removable drives first (what the owner came for), then disk images, then internal disks; by name inside each.
    static func sorted(_ cards: [FlashDiskCard]) -> [FlashDiskCard] {
        func rank(_ c: FlashDiskCard) -> Int {
            switch group(of: c) {
            case .drives: return 0
            case .images: return 1
            case .internal: return 2
            }
        }
        return cards.sorted { a, b in
            rank(a) != rank(b) ? rank(a) < rank(b) : a.facts.bsdName.compare(b.facts.bsdName, options: .numeric) == .orderedAscending
        }
    }

    static func resultLine(_ action: FlashDiskAction, card: FlashDiskCard, ok: Bool) -> String {
        let done: String
        switch action {
        case .mount: done = LuskoToolWords.text("mounted")
        case .unmount: done = LuskoToolWords.text("unmounted")
        case .eject: done = LuskoToolWords.text("ejected")
        }
        return String(format: ok ? LuskoToolWords.text("%@ was %@.") : LuskoToolWords.text("%@ could not be %@. A volume may be in use."), card.name, done)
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
            return ([], LuskoToolWords.text("Could not tell which disk the Mac is running from, so no disk is shown."))
        }
        guard let list = runner.run([FlashDriveCatalog.diskutil, "list", "-plist"]),
              let found = FlashDiskutilList.entries(listPlist: list),
              let parts = FlashDisksPanel.partitions(listPlist: list) else { return ([], LuskoToolWords.text("Could not list the disks.")) }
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
