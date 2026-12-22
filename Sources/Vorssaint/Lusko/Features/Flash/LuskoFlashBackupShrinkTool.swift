// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I7.5 (LUSKO_FLASH_SHRINK_DESIGN.md §3, §5; BACKUP_DESIGN §5 "Shrink .img…"). The standalone
// "Shrink an existing .img" entry point: the same unprivileged ShrinkSession the backup uses, applied to
// a file the user picks, with no drive and no root. The input is never modified; the output appears
// only by an atomic rename at the very end.
// Foundation only.

import Foundation

enum ShrinkImageResult: Equatable {
    case shrunk(inputBytes: UInt64, outputBytes: UInt64, repaired: Bool, outputPath: String)
    /// The filesystem is already near its minimum; no output was written.
    case alreadyMinimal
    /// The layout is one the shrink does not handle (btrfs, logical partitions, ...); `message` says which.
    case refused(message: String)
    case failed(message: String)
    case cancelled

    /// One line for the result sheet. A repaired filesystem is called out: repairs can drop data that was
    /// already damaged.
    var summary: String {
        switch self {
        case .shrunk(let input, let output, let repaired, _):
            let base = String(format: LuskoToolWords.text("Shrunk from %@ to %@."), BackupFormat.size(input), BackupFormat.size(output))
            return repaired ? base + LuskoToolWords.text(" The filesystem needed repairs first, so some already-damaged data may be gone. The original file is unchanged.") : base
        case .alreadyMinimal: return LuskoToolWords.text("The filesystem is already close to its minimum size, so nothing was shrunk.")
        case .refused(let message): return message
        case .failed(let message): return message
        case .cancelled: return LuskoToolWords.text("Cancelled. The original file is unchanged.")
        }
    }
}

final class BackupImageShrinker {
    private let session: LuskoFlashShrinkSession

    init(helpers: LuskoFlashE2fsHelpers, freeSpace: @escaping (URL) -> UInt64? = LuskoFlashShrinkSession.volumeFreeBytes) {
        session = LuskoFlashShrinkSession(helpers: helpers, freeSpace: freeSpace)
    }

    func cancel() { session.cancel() }

    /// Shrinks `input` into `output` (a different file, in a writable folder). `progress` gets the overall
    /// fraction 0...1 and the shrink's detail text.
    func run(input: URL, output: URL, extraFreeMiB: Int = LuskoFlashShrinkMath.defaultExtraFreeMiB,
             progress: @escaping (Double, String?) -> Void = { _, _ in }) -> ShrinkImageResult {
        let folder = output.deletingLastPathComponent().path
        guard FileManager.default.isWritableFile(atPath: folder) else {
            return .failed(message: BackupPreflightRefusal.destinationNotWritable.message)
        }
        let outcome = session.shrink(input: input, output: output,
                                     options: LuskoFlashShrinkOptions(extraFreeMiB: extraFreeMiB)) { _, overall, detail in
            progress(overall, detail)
        }
        switch outcome {
        case .shrunk(let report):
            return .shrunk(inputBytes: report.inputBytes, outputBytes: report.outputBytes, repaired: report.repaired,
                           outputPath: output.path)
        case .alreadyMinimal: return .alreadyMinimal
        case .refused(let refusal): return .refused(message: refusal.words)
        case .failed(let failure): return .failed(message: BackupMessages.describe(failure))
        case .cancelled: return .cancelled
        }
    }
}

extension LuskoFlashShrinkRefusal {
    /// `message` in the language the app speaks. The English stays in the core file, which the root helper also builds
    /// and which knows nothing of the app's words.
    var words: String {
        switch self {
        case .unsupportedSectorSize(let size):
            return String(format: LuskoToolWords.text("Sector size %@ is not supported for shrinking."), "\(size)")
        case .notExt(let kind):
            return String(format: LuskoToolWords.text("The last partition is %@, and only ext2, ext3 and ext4 can be shrunk."), kind.label)
        default:
            return LuskoToolWords.text(message)
        }
    }
}
