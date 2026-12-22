// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, slice I5 (docs/plans/LUSKO_FLASH_DESIGN.md §3 "App-side rules"). The app's drive list:
// `diskutil` plists in, rows out, every row carrying the policy's verdict and the Etcher-style
// notices (system drive, source drive, locked, too small, large drive, unusual size, Windows
// image, missing partition table). The verdict is `FlashPolicy.evaluate` itself, the same code
// the root helper runs, so the list and the helper cannot disagree.
//
// Foundation only: `FlashDriveCatalog` takes its commands and its IOKit identity as injected
// closures, so the test binary drives it with the captures in Tests/Fixtures/flash.

import Foundation

// MARK: - Formatting

enum FlashFormat {
    /// Decimal units, as drives are sold: 31_914_983_424 -> "31.9 GB", 4_194_304 -> "4.2 MB".
    static func bytes(_ value: UInt64) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var amount = Double(value)
        var unit = 0
        while amount >= 1000, unit < units.count - 1 { amount /= 1000; unit += 1 }
        if unit == 0 { return "\(value) B" }
        let english = Locale(identifier: "en_US")
        let text = amount >= 100 ? String(format: "%.0f", locale: english, amount)
            : String(format: "%.1f", locale: english, amount)
        return (text.hasSuffix(".0") ? String(text.dropLast(2)) : text) + " " + units[unit]
    }

    /// "1:05" or "1:02:03". Nil for a non-finite or absurd value.
    static func duration(seconds: Double?) -> String? {
        guard let seconds, seconds.isFinite, seconds >= 0, seconds < 100 * 3600 else { return nil }
        let total = Int(seconds.rounded())
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    static func speed(bytesPerSecond: Double?) -> String? {
        guard let bytesPerSecond, bytesPerSecond.isFinite, bytesPerSecond >= 0 else { return nil }
        return bytes(UInt64(bytesPerSecond)) + "/s"
    }
}

// MARK: - Notices

enum FlashSeverity: String, Equatable { case blocking, warning }

enum FlashNoticeKind: String, Equatable {
    case systemDrive, sourceDrive, locked, notRemovable, tooSmall, unsupportedDrive
    case largeDrive, unusualSize
    case windowsImage, missingPartitionTable
    /// Restore (I7.6): the backup has no `.sha256` / `.lusko.json` beside it, or its filesystem was repaired when it was made.
    case noChecksumFile, backupRepaired
    /// A shrunk backup whose partition will not be grown on the chosen drive(s), and why.
    case shrunkWithoutExpand
    /// URL source (I7.4/I7.6): what was changed in the address the owner pasted.
    case urlFragmentRemoved, urlCredentialsMoved
    /// Clone (I7.6): the row is the drive being copied (blocking as a target), or a source that will be unmounted.
    case cloneSource, sourceUnmounted
}

struct FlashNotice: Equatable, Identifiable {
    var kind: FlashNoticeKind
    var severity: FlashSeverity
    var title: String
    var detail: String
    var id: String { kind.rawValue }
}

enum FlashNotices {
    static func refusal(_ reason: FlashRefusal, facts: FlashDriveFacts, imageBytes: UInt64) -> FlashNotice {
        switch reason {
        case .boot:
            return FlashNotice(kind: .systemDrive, severity: .blocking, title: LuskoToolWords.text("System drive"),
                               detail: LuskoToolWords.text("The Mac is running from this drive. It cannot be erased."))
        case .readOnly:
            return FlashNotice(kind: .locked, severity: .blocking, title: LuskoToolWords.text("Drive is locked"),
                               detail: LuskoToolWords.text("The drive is write-protected. Slide its lock switch and re-insert it."))
        case .notRemovable:
            return FlashNotice(kind: .notRemovable, severity: .blocking, title: LuskoToolWords.text("Not a removable drive"),
                               detail: LuskoToolWords.text("Only removable drives (USB sticks, SD cards) can be written."))
        case .tooSmall:
            return FlashNotice(kind: .tooSmall, severity: .blocking, title: LuskoToolWords.text("Too small"),
                               detail: String(format: LuskoToolWords.text("The image is %@; this drive holds %@."), "\(FlashFormat.bytes(imageBytes))", "\(FlashFormat.bytes(facts.sizeBytes))"))
        case .notWhole, .internal, .virtual, .identity, .empty:
            return FlashNotice(kind: .unsupportedDrive, severity: .blocking, title: LuskoToolWords.text("Cannot be written"),
                               detail: String(format: LuskoToolWords.text("This device is not a drive Lusko Flash can write (%@)."), "\(reason.rawValue)"))
        }
    }

    /// The drive a clone copies FROM can never also be a target.
    static var cloneSource: FlashNotice {
        FlashNotice(
            kind: .cloneSource, severity: .blocking, title: LuskoToolWords.text("The drive being copied"),
            detail: LuskoToolWords.text("This is the source of the clone. It cannot also be written."))
    }

    static func readRefusal(_ reason: FlashRefusal) -> FlashNotice {
        switch reason {
        case .boot:
            return FlashNotice(kind: .systemDrive, severity: .blocking, title: LuskoToolWords.text("System drive"),
                               detail: LuskoToolWords.text("The Mac is running from this drive. Lusko does not copy it."))
        case .internal:
            return FlashNotice(kind: .unsupportedDrive, severity: .blocking, title: LuskoToolWords.text("Internal drive"),
                               detail: LuskoToolWords.text("Internal drives are not copied: their data is encrypted for this Mac and cannot be used elsewhere."))
        case .empty:
            return FlashNotice(kind: .unsupportedDrive, severity: .blocking, title: LuskoToolWords.text("No medium"),
                               detail: LuskoToolWords.text("The drive reports no size (an empty card reader)."))
        case .notWhole, .virtual, .identity, .readOnly, .notRemovable, .tooSmall:
            return FlashNotice(kind: .unsupportedDrive, severity: .blocking, title: LuskoToolWords.text("Cannot be read"),
                               detail: String(format: LuskoToolWords.text("This device is not a drive Lusko Flash can copy (%@)."), "\(reason.rawValue)"))
        }
    }

    static var sourceUnmounted: FlashNotice {
        FlashNotice(
            kind: .sourceUnmounted, severity: .warning, title: LuskoToolWords.text("Volumes will be unmounted"),
            detail: LuskoToolWords.text("The drive's volumes are unmounted while it is copied, and nothing on it is changed."))
    }

    static var noChecksumFile: FlashNotice {
        FlashNotice(
            kind: .noChecksumFile, severity: .warning, title: LuskoToolWords.text("No checksum file"),
            detail: LuskoToolWords.text("There is no .sha256 or .lusko.json file beside this backup, so its integrity cannot be checked beyond decoding it."))
    }

    static var backupRepaired: FlashNotice {
        FlashNotice(
            kind: .backupRepaired, severity: .warning, title: LuskoToolWords.text("Repaired when it was backed up"),
            detail: LuskoToolWords.text("The filesystem in this backup needed repairs when the backup was made, which can remove damaged files."))
    }

    static func url(_ note: FlashURLNote) -> FlashNotice {
        switch note {
        case .fragmentRemoved:
            return FlashNotice(kind: .urlFragmentRemoved, severity: .warning, title: LuskoToolWords.text("Address changed"), detail: note.message)
        case .credentialsMovedFromURL:
            return FlashNotice(kind: .urlCredentialsMoved, severity: .warning, title: LuskoToolWords.text("Address changed"), detail: note.message)
        }
    }

    static var sourceDrive: FlashNotice {
        FlashNotice(
            kind: .sourceDrive, severity: .blocking, title: LuskoToolWords.text("Contains the image"),
            detail: LuskoToolWords.text("The image file (or its temporary copy) is on this drive. Writing would erase it."))
    }

    static var largeDrive: FlashNotice {
        FlashNotice(
            kind: .largeDrive, severity: .warning, title: LuskoToolWords.text("Large drive"),
            detail: LuskoToolWords.text("This drive is 64 GB or more. Make sure it is the one you mean."))
    }

    static func unusualSize(_ facts: FlashDriveFacts) -> FlashNotice {
        FlashNotice(kind: .unusualSize, severity: .warning, title: LuskoToolWords.text("Unusual size"),
                    detail: String(format: LuskoToolWords.text("The drive reports %@, which is unusual. Counterfeit or failing drives often report wrong sizes."), "\(FlashFormat.bytes(facts.sizeBytes))"))
    }

    static var windowsImage: FlashNotice {
        FlashNotice(
            kind: .windowsImage, severity: .warning, title: LuskoToolWords.text("Looks like a Windows installer"),
            detail: LuskoToolWords.text("Windows installer images usually do not boot after a plain copy. A tool that prepares Windows media (Rufus, WoeUSB) is the usual choice."))
    }

    static var missingPartitionTable: FlashNotice {
        FlashNotice(
            kind: .missingPartitionTable, severity: .warning, title: LuskoToolWords.text("No partition table found"),
            detail: LuskoToolWords.text("The image has no MBR or GPT partition table, so the drive may not boot or mount."))
    }

    /// Warnings about the image alone.
    static func image(_ traits: FlashImageTraits) -> [FlashNotice] {
        var out: [FlashNotice] = []
        if traits.looksLikeWindows { out.append(windowsImage) }
        if !traits.hasPartitionTable { out.append(missingPartitionTable) }
        return out
    }
}

// MARK: - Rows

struct FlashMountedVolume: Equatable {
    var name: String
    var mountPoint: String
}

/// One whole disk as the catalog found it, before any judgement.
struct FlashDriveEntry: Equatable {
    var facts: FlashDriveFacts
    var volumes: [FlashMountedVolume]
}

struct FlashDriveRow: Equatable, Identifiable {
    var facts: FlashDriveFacts
    var volumes: [FlashMountedVolume]
    var notices: [FlashNotice]

    var id: String { facts.bsdName }
    var isSelectable: Bool { !notices.contains { $0.severity == .blocking } }
    var blockingNotice: FlashNotice? { notices.first { $0.severity == .blocking } }
    var warnings: [FlashNotice] { notices.filter { $0.severity == .warning } }
    var requiresTypedConfirmation: Bool {
        FlashPolicy.requiresTypedConfirmation(facts: facts, hasMountedVolumes: !volumes.isEmpty)
    }
    var name: String { facts.model.isEmpty ? LuskoToolWords.text("Untitled drive") : facts.model }
    var sizeText: String { FlashFormat.bytes(facts.sizeBytes) }
    /// "SanDisk Ultra, 31.9 GB": what the password dialog and the messages call the drive.
    var label: String { "\(name), \(sizeText)" }
}

enum FlashDriveRows {
    /// Devices that are not drives at all and never appear: disk images, RAM disks, slices and the
    /// internal disks (the built-in SD slot is the one internal device that is listed).
    static func isListed(_ facts: FlashDriveFacts) -> Bool {
        guard facts.isWholeDisk else { return false }
        if facts.interconnect == "Virtual Interface" || facts.location == "File" { return false }
        let builtInSDSlot = facts.interconnect == "Secure Digital" && facts.isRemovable
        if facts.location == "Internal" && !builtInSDSlot { return false }
        return true
    }

    /// True when a file lives under one of the drive's mounted volumes: a second, path-based test
    /// of "the image is on the drive about to be erased" beside the whole-disk one.
    static func holdsAnySource(volumes: [FlashMountedVolume], sourcePaths: [String]) -> Bool {
        volumes.contains { volume in
            let mount = volume.mountPoint
            guard mount != "/", !mount.isEmpty else { return false }
            let prefix = mount.hasSuffix("/") ? mount : mount + "/"
            return sourcePaths.contains { $0 == mount || $0.hasPrefix(prefix) }
        }
    }

    static func row(for entry: FlashDriveEntry, bootStores: FlashBootStores, imageBytes: UInt64,
                    sourceWholeDisks: Set<String>, sourcePaths: [String] = []) -> FlashDriveRow {
        let facts = entry.facts
        let request = FlashRequest(device: facts.bsdName, registryID: facts.registryID,
                                   mediaBytes: facts.sizeBytes, imageBytes: imageBytes)
        var notices: [FlashNotice] = []
        func add(_ notice: FlashNotice) { if !notices.contains(where: { $0.kind == notice.kind }) { notices.append(notice) } }

        // The policy is the authority; the independent checks below only make sure that a second
        // reason is not hidden behind the first one it hit.
        if case .refuse(let reason) = FlashPolicy.evaluate(facts: facts, bootStores: bootStores,
                                                           request: request, seamPermitted: false) {
            add(FlashNotices.refusal(reason, facts: facts, imageBytes: imageBytes))
        }
        if bootStores.wholeDisks.contains(facts.bsdName) { add(FlashNotices.refusal(.boot, facts: facts, imageBytes: imageBytes)) }
        if !facts.isWritable { add(FlashNotices.refusal(.readOnly, facts: facts, imageBytes: imageBytes)) }
        if imageBytes > 0, facts.sizeBytes < imageBytes { add(FlashNotices.refusal(.tooSmall, facts: facts, imageBytes: imageBytes)) }
        if FlashSources.sourceIsOnTarget(sourceWholeDisks: sourceWholeDisks, target: facts.bsdName)
            || holdsAnySource(volumes: entry.volumes, sourcePaths: sourcePaths) { add(FlashNotices.sourceDrive) }

        if facts.sizeBytes >= FlashPolicy.typedConfirmationBytes { add(FlashNotices.largeDrive) }
        if facts.sizeBytes % 512 != 0 || facts.sizeBytes < 64 * 1024 * 1024 { add(FlashNotices.unusualSize(facts)) }
        return FlashDriveRow(facts: facts, volumes: entry.volumes, notices: notices)
    }

    /// A candidate SOURCE of a clone: judged by `FlashPolicy.evaluateRead` (the helper's own code). A locked or
    /// non-removable drive is fine; the boot disk and internal disks are not.
    static func readRow(for entry: FlashDriveEntry, bootStores: FlashBootStores) -> FlashDriveRow {
        let facts = entry.facts
        let request = FlashReadRequest(device: facts.bsdName, registryID: facts.registryID, mediaBytes: facts.sizeBytes)
        var notices: [FlashNotice] = []
        if case .refuse(let reason) = FlashPolicy.evaluateRead(facts: facts, bootStores: bootStores, request: request,
                                                               seamPermitted: false) {
            notices.append(FlashNotices.readRefusal(reason))
        }
        if bootStores.wholeDisks.contains(facts.bsdName), !notices.contains(where: { $0.kind == .systemDrive }) {
            notices.append(FlashNotices.readRefusal(.boot))
        }
        if !entry.volumes.isEmpty { notices.append(FlashNotices.sourceUnmounted) }
        if facts.sizeBytes % 512 != 0 { notices.append(FlashNotices.unusualSize(facts)) }
        return FlashDriveRow(facts: facts, volumes: entry.volumes, notices: notices)
    }

    static func buildSources(entries: [FlashDriveEntry], bootStores: FlashBootStores) -> [FlashDriveRow] {
        entries.filter { isListed($0.facts) }
            .map { readRow(for: $0, bootStores: bootStores) }
            .sorted { $0.facts.bsdName.localizedStandardCompare($1.facts.bsdName) == .orderedAscending }
    }

    static func build(entries: [FlashDriveEntry], bootStores: FlashBootStores, imageBytes: UInt64,
                      sourceWholeDisks: Set<String>, sourcePaths: [String] = []) -> [FlashDriveRow] {
        entries.filter { isListed($0.facts) }
            .map { row(for: $0, bootStores: bootStores, imageBytes: imageBytes, sourceWholeDisks: sourceWholeDisks,
                       sourcePaths: sourcePaths) }
            .sorted { $0.facts.bsdName.localizedStandardCompare($1.facts.bsdName) == .orderedAscending }
    }
}

// MARK: - Catalog

protocol FlashCommandRunning {
    /// Runs an absolute-path command and returns its stdout, or nil when it fails.
    func run(_ argv: [String]) -> Data?
}

/// What IOKit says about a whole disk (the helper reads the same two values).
struct FlashIdentity: Equatable {
    var registryID: UInt64
    var mediaBytes: UInt64?
}

enum FlashCatalogResult: Equatable {
    case drives([FlashDriveRow])
    /// The system disk could not be determined, so nothing is offered (never guess).
    case unavailable(String)
}

enum FlashDiskutilList {
    /// `diskutil list -plist`: every whole disk with the volumes mounted from its partitions.
    static func entries(listPlist: Data) -> [(whole: String, volumes: [FlashMountedVolume])]? {
        guard let dict = (try? PropertyListSerialization.propertyList(from: listPlist, format: nil)) as? [String: Any],
              let disks = dict["AllDisksAndPartitions"] as? [[String: Any]] else { return nil }
        func mounted(in disk: [String: Any]) -> [FlashMountedVolume] {
            var volumes: [FlashMountedVolume] = []
            for key in [LuskoToolWords.text("Partitions"), "APFSVolumes"] {
                for part in (disk[key] as? [[String: Any]]) ?? [] {
                    guard let mount = part["MountPoint"] as? String, !mount.isEmpty else { continue }
                    let name = (part["VolumeName"] as? String) ?? (mount as NSString).lastPathComponent
                    volumes.append(FlashMountedVolume(name: name, mountPoint: mount))
                }
            }
            return volumes
        }
        var byDisk: [String: [FlashMountedVolume]] = [:]
        var order: [String] = []
        for disk in disks {
            guard let id = disk["DeviceIdentifier"] as? String else { continue }
            if byDisk[id] == nil { order.append(id) }
            byDisk[id, default: []] += mounted(in: disk)
        }
        // An APFS volume is mounted from a synthesized disk (disk9) but lives on the physical
        // disk behind it (disk8): that is the disk the owner is about to erase.
        for disk in disks {
            guard let id = disk["DeviceIdentifier"] as? String else { continue }
            for store in (disk["APFSPhysicalStores"] as? [[String: Any]]) ?? [] {
                guard let storeID = store["DeviceIdentifier"] as? String,
                      let whole = FlashDiskutilDecoder.wholeDisk(of: storeID), whole != id else { continue }
                if byDisk[whole] == nil { order.append(whole) }
                byDisk[whole, default: []] += mounted(in: disk)
            }
        }
        return order.map { ($0, byDisk[$0] ?? []) }
    }
}

struct FlashDriveCatalog {
    var runner: FlashCommandRunning
    var identity: (String) -> FlashIdentity?

    static let diskutil = "/usr/sbin/diskutil"

    func scan(imageBytes: UInt64, sourceWholeDisks: Set<String>, sourcePaths: [String] = []) -> FlashCatalogResult {
        gather { entries, boot in
            FlashDriveRows.build(entries: entries, bootStores: boot, imageBytes: imageBytes,
                                 sourceWholeDisks: sourceWholeDisks, sourcePaths: sourcePaths)
        }
    }

    /// The drives a clone may copy FROM (read policy), for the "Drive..." source.
    func scanSources() -> FlashCatalogResult {
        gather { entries, boot in FlashDriveRows.buildSources(entries: entries, bootStores: boot) }
    }

    private func gather(_ build: ([FlashDriveEntry], FlashBootStores) -> [FlashDriveRow]) -> FlashCatalogResult {
        guard let rootInfo = runner.run([Self.diskutil, "info", "-plist", "/"]),
              let apfs = runner.run([Self.diskutil, "apfs", "list", "-plist"]),
              let boot = FlashDiskutilDecoder.bootStores(rootInfo: rootInfo, apfsList: apfs) else {
            return .unavailable(LuskoToolWords.text("Could not tell which disk the Mac is running from, so no drive is offered."))
        }
        guard let list = runner.run([Self.diskutil, "list", "-plist"]),
              let found = FlashDiskutilList.entries(listPlist: list) else {
            return .unavailable(LuskoToolWords.text("Could not list the drives."))
        }
        var entries: [FlashDriveEntry] = []
        for item in found where FlashProtocol.isWholeDiskName(item.whole) {
            guard let info = runner.run([Self.diskutil, "info", "-plist", item.whole]),
                  let ident = identity(item.whole),
                  var facts = FlashDiskutilDecoder.facts(infoPlist: info, registryID: ident.registryID) else { continue }
            // IOKit's media size is what the helper compares; prefer it over diskutil's.
            if let media = ident.mediaBytes, media > 0 { facts.sizeBytes = media }
            entries.append(FlashDriveEntry(facts: facts, volumes: item.volumes))
        }
        return .drives(build(entries, boot))
    }
}
