// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, slice I5. The small decisions around a flash: the confirmation gate, the mount-dissent
// rule, the quit gate, the options, and the seams for the platform effects (sleep assertion,
// mount dissent, notifications). Foundation only and pure, so each is pinned by a named test.

import Foundation

// MARK: - Confirmation

enum FlashConfirmation {
    /// The word the owner types for a drive that needs it: its BSD name ("disk4").
    static func expectedText(for row: FlashDriveRow) -> String { row.facts.bsdName }

    /// Whether the Erase button may be pressed. Typed text is compared after trimming and ignoring case.
    static func isSatisfied(row: FlashDriveRow, typed: String) -> Bool {
        guard row.isSelectable else { return false }
        guard row.requiresTypedConfirmation else { return true }
        return typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == expectedText(for: row).lowercased()
    }

    /// Several drives: one drive keeps its own rule; more than one always needs the typed phrase "erase N drives"
    /// (design §4), and every drive must be selectable. An empty set is never satisfied.
    static func isSatisfied(rows: [FlashDriveRow], typed: String) -> Bool {
        guard !rows.isEmpty, rows.count <= flashMaximumTargets, rows.allSatisfy(\.isSelectable) else { return false }
        if rows.count == 1 { return isSatisfied(row: rows[0], typed: typed) }
        return typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            == LuskoFlashStrings.multiPhrase(count: rows.count)
    }
}

// MARK: - Clone

enum FlashCloneRules {
    /// The target list of a clone: the source drive stays listed but is never selectable (a blocking notice).
    static func targetRows(_ rows: [FlashDriveRow], source: FlashDriveRow) -> [FlashDriveRow] {
        rows.map { row in
            guard row.id == source.id, !row.notices.contains(where: { $0.kind == .cloneSource }) else { return row }
            var marked = row
            marked.notices.insert(FlashNotices.cloneSource, at: 0)
            return marked
        }
    }

    /// Whether this source and these targets may be handed to the tool: no target is the source, each one holds the
    /// whole source medium, and there are between one and eight of them.
    static func isValid(source: FlashDriveRow, targets: [FlashDriveRow]) -> Bool {
        guard !targets.isEmpty, targets.count <= flashMaximumTargets else { return false }
        return targets.allSatisfy { $0.id != source.id && $0.facts.sizeBytes >= source.facts.sizeBytes }
    }
}

// MARK: - Mount dissent

enum FlashMountDissent {
    /// True for the target disk and its slices ("disk4", "disk4s1", "disk4s2") and nothing else:
    /// "disk40" is a different disk.
    static func shouldDissent(bsdName: String, target: String) -> Bool {
        guard FlashProtocol.isWholeDiskName(target), bsdName.hasPrefix(target) else { return false }
        let rest = bsdName.dropFirst(target.count)
        if rest.isEmpty { return true }
        guard rest.first == "s" else { return false }
        let digits = rest.dropFirst()
        return !digits.isEmpty && digits.allSatisfy(\.isNumber)
    }
}

// MARK: - Quit gate

enum FlashQuitDecision: Equatable {
    case quitNow
    case confirm(message: String)
}

enum FlashQuitGate {
    static func decide(isWriting: Bool) -> FlashQuitDecision {
        isWriting ? .confirm(message: LuskoFlashStrings.quitBody) : .quitNow
    }
}

// MARK: - Options

/// The Settings options (Etcher parity: trim ext partitions, decompress first, notifications).
struct FlashOptions: Equatable {
    /// Etcher's `autoBlockmapping`. Stored but inert: the helper's protocol v1 writes every byte
    /// of the image; trimming needs the partition engine (WP-I8). The page shows it disabled.
    var trimPartitions = false
    var decompressFirst = true
    var notifications = true
    /// "Allow unencrypted downloads" (URL source): plain `http://`, never with credentials. Off by default.
    var allowUnencryptedDownloads = false
    /// Backup (I8 §3.5): free space left inside the shrunk partition, 0...4096 MiB.
    var shrinkExtraFreeMiB = LuskoFlashShrinkMath.defaultExtraFreeMiB
    /// Backup: also keep the full-size unshrunk image beside the backup.
    var keepUnshrunkImage = false

    static let extraFreeRange = 0...4096
    static let extraFreeStep = 256
}

final class FlashOptionsStore {
    static let trimKey = "mixer.flash.trimPartitions"
    static let decompressKey = "mixer.flash.decompressFirst"
    static let notificationsKey = "mixer.flash.notifications"
    static let allowHTTPKey = "mixer.flash.allowUnencryptedDownloads"
    static let extraFreeKey = "mixer.flash.shrinkExtraFreeMiB"
    static let keepRawKey = "mixer.flash.keepUnshrunkImage"

    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var options: FlashOptions {
        get {
            FlashOptions(
                trimPartitions: defaults.object(forKey: Self.trimKey) as? Bool ?? false,
                decompressFirst: defaults.object(forKey: Self.decompressKey) as? Bool ?? true,
                notifications: defaults.object(forKey: Self.notificationsKey) as? Bool ?? true,
                allowUnencryptedDownloads: defaults.object(forKey: Self.allowHTTPKey) as? Bool ?? false,
                shrinkExtraFreeMiB: Self.clampExtra(defaults.object(forKey: Self.extraFreeKey) as? Int
                                                    ?? LuskoFlashShrinkMath.defaultExtraFreeMiB),
                keepUnshrunkImage: defaults.object(forKey: Self.keepRawKey) as? Bool ?? false)
        }
        set {
            defaults.set(newValue.trimPartitions, forKey: Self.trimKey)
            defaults.set(newValue.decompressFirst, forKey: Self.decompressKey)
            defaults.set(newValue.notifications, forKey: Self.notificationsKey)
            defaults.set(newValue.allowUnencryptedDownloads, forKey: Self.allowHTTPKey)
            defaults.set(Self.clampExtra(newValue.shrinkExtraFreeMiB), forKey: Self.extraFreeKey)
            defaults.set(newValue.keepUnshrunkImage, forKey: Self.keepRawKey)
        }
    }

    /// A stored value outside 0...4096 MiB (an old or hand-edited default) is clamped, never used as is.
    static func clampExtra(_ value: Int) -> Int {
        min(max(value, FlashOptions.extraFreeRange.lowerBound), FlashOptions.extraFreeRange.upperBound)
    }
}

// MARK: - Platform seams

protocol FlashSleepHolding: AnyObject {
    /// Keeps the Mac awake while a drive is written. `release` is idempotent.
    func hold(reason: String)
    func release()
}

protocol FlashMountDissenting: AnyObject {
    func begin(target: String)
    /// Several drives at once (multi-target write, or a clone and its source). The default calls `begin(target:)` for
    /// each, which is right for a stand-in that only records; the live dissenter implements it itself because its
    /// `begin(target:)` replaces whatever it was dissenting for.
    func begin(targets: [String])
    func end()
}

extension FlashMountDissenting {
    func begin(targets: [String]) { targets.forEach { begin(target: $0) } }
}

protocol FlashNotifying: AnyObject {
    func notify(title: String, body: String)
}
