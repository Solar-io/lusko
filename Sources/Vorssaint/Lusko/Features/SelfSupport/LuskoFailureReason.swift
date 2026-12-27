// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Why a backup, export or restore failed, in words a user can act on: the system's own reason, then what to do.

import Foundation

enum LuskoFailureReason {
    static func describe(_ error: Error) -> String {
        "\(error.localizedDescription) \(advice(for: error))"
    }

    static func advice(for error: Error) -> String {
        let error = error as NSError
        let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError
        let posix = [error, underlying].compactMap { $0 }.first { $0.domain == NSPOSIXErrorDomain }?.code
        let cocoa = error.domain == NSCocoaErrorDomain ? error.code : nil
        if cocoa == NSFileWriteOutOfSpaceError || posix == Int(ENOSPC) || posix == Int(EDQUOT) {
            return LuskoStrings.adviceDiskFull
        }
        if cocoa == NSFileWriteVolumeReadOnlyError || posix == Int(EROFS) { return LuskoStrings.adviceReadOnly }
        if cocoa == NSFileWriteNoPermissionError || cocoa == NSFileReadNoPermissionError
            || posix == Int(EACCES) || posix == Int(EPERM) {
            return LuskoStrings.advicePermission
        }
        if cocoa == NSFileNoSuchFileError || cocoa == NSFileReadNoSuchFileError || posix == Int(ENOENT) {
            return LuskoStrings.adviceMissing
        }
        return LuskoStrings.adviceOther
    }
}

/// Why a chosen file cannot be imported.
enum LuskoBackupFileFailure: Error, Equatable {
    case unreadable(String)
    case notABackup
    case newerVersion

    /// The parsed payload of `data`, or why it is not one this build can import.
    static func payload(from data: Data) -> Result<[String: Any], LuskoBackupFileFailure> {
        guard let payload = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil))
                as? [String: Any],
              let version = SettingsBackupSupport.formatVersion(from: payload), version >= 1
        else { return .failure(.notABackup) }
        guard version <= SettingsBackupSupport.formatVersion else { return .failure(.newerVersion) }
        guard SettingsBackupSupport.sanitizedSettings(from: payload) != nil else { return .failure(.notABackup) }
        return .success(payload)
    }

    var message: String {
        switch self {
        case .unreadable(let reason): return LuskoStrings.importUnreadable(reason)
        case .notABackup: return LuskoStrings.importNotABackup
        case .newerVersion: return LuskoStrings.importNewerVersion
        }
    }
}
