// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I7.5 (docs/plans/LUSKO_FLASH_BACKUP_DESIGN.md §2.1). Everything a backup checks BEFORE the
// password prompt, so a doomed job never touches the drive:
//   - no other Flash job is running;
//   - the destination folder exists and is writable;
//   - the destination is NOT on the drive being read (that drive is unmounted for the read, so the
//     image would be written to a volume that disappears under it);
//   - the destination volume has room: media + 1 GiB, plus the root partition when shrink is on
//     (otherwise "Back up without shrinking" is offered). The arithmetic is LuskoFlashSpace's,
//     shared with the shrink tools.
// The platform questions (free space, writability, which disks host a path) are injected so the
// decisions are pinned by tests without filling a disk. Foundation only.

import Foundation

enum BackupPreflightRefusal: Equatable {
    case busy
    case destinationMissing
    case destinationNotWritable
    /// The destination folder lives on the drive being backed up.
    case destinationOnSource
    case spaceLow(neededBytes: UInt64, freeBytes: UInt64)
    case spaceUnknown
    case badName

    var message: String {
        switch self {
        case .busy: return LuskoToolWords.text("Another Flash job is already running.")
        case .destinationMissing: return LuskoToolWords.text("The destination folder does not exist.")
        case .destinationNotWritable: return LuskoToolWords.text("Lusko cannot write to the destination folder.")
        case .destinationOnSource: return LuskoToolWords.text("The destination is on the drive being backed up. Choose a folder on another drive.")
        case .spaceLow(let needed, let free):
            return String(format: LuskoToolWords.text("Not enough free space for this backup: it needs about %@, the destination has %@."), BackupFormat.size(needed), BackupFormat.size(free))
        case .spaceUnknown: return LuskoToolWords.text("Lusko could not tell how much space the destination has.")
        case .badName: return LuskoToolWords.text("The backup name is not valid.")
        }
    }
}

enum BackupPreflightDecision: Equatable {
    /// Go ahead. `shrink` says whether the shrink stage fits (it can be off by the user's choice).
    case proceed(shrink: Bool)
    /// There is room for a plain backup but not for the shrink's working copy: offer
    /// "Back up without shrinking".
    case withoutShrinkOnly(neededWithShrink: UInt64)
    case refuse(BackupPreflightRefusal)
}

struct BackupPreflightInput: Equatable {
    var destinationDirectory: String
    var baseName: String
    var sourceDevice: String          // "disk4"
    var mediaBytes: UInt64
    /// The last partition's size when the drive list knows it; nil is treated as the whole medium.
    var rootPartitionBytes: UInt64?
    var shrink: Bool
}

/// The platform answers a preflight needs.
struct BackupPreflightEnvironment {
    var freeSpace: (String) -> UInt64?
    var isWritableDirectory: (String) -> Bool
    var directoryExists: (String) -> Bool
    /// Whole disks behind the volume `path` lives on (APFS volumes resolve to their physical stores).
    var wholeDisksHosting: (String) -> Set<String>
    var jobRunning: () -> Bool

    static let system = BackupPreflightEnvironment(
        freeSpace: { LuskoFlashShrinkSession.volumeFreeBytes(at: URL(fileURLWithPath: $0)) },
        isWritableDirectory: { FileManager.default.isWritableFile(atPath: $0) },
        directoryExists: { var isDir: ObjCBool = false; return FileManager.default.fileExists(atPath: $0, isDirectory: &isDir) && isDir.boolValue },
        wholeDisksHosting: { path in
            guard let device = FlashSources.deviceIdentifier(ofPath: path),
                  let data = BackupPreflightEnvironment.diskutilInfo(device) else { return [] }
            return FlashSources.wholeDisks(infoPlist: data)
        },
        jobRunning: { FlashSession.isBusy || BackupPipeline.isBusy })

    private static func diskutilInfo(_ device: String) -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
        process.arguments = ["info", "-plist", device]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? data : nil
    }
}

enum BackupPreflight {
    static func evaluate(_ input: BackupPreflightInput, environment: BackupPreflightEnvironment) -> BackupPreflightDecision {
        if environment.jobRunning() { return .refuse(.busy) }
        guard BackupArchive.validEntryName(input.baseName) else { return .refuse(.badName) }
        guard environment.directoryExists(input.destinationDirectory) else { return .refuse(.destinationMissing) }
        guard environment.isWritableDirectory(input.destinationDirectory) else { return .refuse(.destinationNotWritable) }
        if FlashSources.sourceIsOnTarget(sourceWholeDisks: environment.wholeDisksHosting(input.destinationDirectory),
                                         target: input.sourceDevice) {
            return .refuse(.destinationOnSource)
        }
        guard let free = environment.freeSpace(input.destinationDirectory) else { return .refuse(.spaceUnknown) }
        let root = min(input.rootPartitionBytes ?? input.mediaBytes, input.mediaBytes)
        switch LuskoFlashSpace.decide(freeBytes: free, diskBytes: input.mediaBytes, rootPartitionBytes: root, shrink: input.shrink) {
        case .ok:
            return .proceed(shrink: input.shrink)
        case .withoutShrinkOnly:
            return .withoutShrinkOnly(neededWithShrink: input.mediaBytes + root + LuskoFlashSpace.reserve)
        case .refuse(let needed):
            return .refuse(.spaceLow(neededBytes: needed, freeBytes: free))
        }
    }
}

enum BackupFormat {
    /// "1.5 GB"-style sizes for messages (decimal, like the drive labels).
    static func size(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(min(bytes, UInt64(Int64.max))), countStyle: .file)
    }
}
