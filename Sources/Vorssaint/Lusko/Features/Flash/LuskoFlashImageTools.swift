// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I8.3 (docs/plans/LUSKO_FLASH_SHRINK_DESIGN.md §3, §4 last paragraph, §5). The two standalone tools on the
// Disks page, "Shrink an .img" and "Expand an .img": no drive, no root. Each takes an uncompressed image the owner
// picks and writes a NEW file beside it (the input is never changed), through the same unprivileged
// `LuskoFlashShrinkSession` the backup uses.
//
// This file holds what the screens decide (which files are accepted, the output name, the new size typed for an
// expand, the step rows and the result sentence) plus a thin coordinator. Foundation only.

import Foundation

enum FlashImageToolKind: String, Equatable { case shrink, expand }

struct FlashImageToolResult: Equatable {
    var tone: BackupResultTone
    var title: String
    var detail: String
    var outputPath: String?
    var repaired = false
}

struct FlashImageToolState: Equatable {
    /// nil: the two tool rows are shown; otherwise this tool is open.
    var kind: FlashImageToolKind?
    var inputPath: String?
    var inputBytes: UInt64 = 0
    var inputProblem: String?
    var outputPath: String?
    /// Expand: the new size the owner typed, in GB.
    var targetText = ""
    var running = false
    var phase: LuskoFlashShrinkPhase?
    var fraction = 0.0
    var detail: String?
    var cancelling = false
    var result: FlashImageToolResult?
    /// The e2fsprogs helpers are in the bundle.
    var available = false

    var target: Result<UInt64, FlashImageToolMath.TargetProblem> {
        FlashImageToolMath.parseTarget(targetText, inputBytes: inputBytes)
    }

    var canStart: Bool {
        guard available, !running, result == nil, inputPath != nil, inputProblem == nil, outputPath != nil else { return false }
        if kind == .expand, case .failure = target { return false }
        return kind != nil
    }
}

enum FlashImageToolMath {
    /// The tools work on a plain image file: a compressed or archived one must be decompressed first.
    static let acceptedExtensions: Set<String> = ["img", "raw", "dd", "bin", "dump"]

    static func inputProblem(path: String) -> String? {
        let ext = (path as NSString).pathExtension.lowercased()
        guard acceptedExtensions.contains(ext) else {
            return LuskoToolWords.text("Choose an uncompressed image (.img, .raw, .dd, .bin or .dump). Decompress a .xz, .gz or .zip file first.")
        }
        return nil
    }

    /// "/x/pi.img" -> "/x/pi-shrunk.img" (or "-expanded"). A taken name gets " 2", " 3", ...
    static func defaultOutput(input: String, kind: FlashImageToolKind, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> String {
        let folder = (input as NSString).deletingLastPathComponent
        let ext = (input as NSString).pathExtension
        let base = ((input as NSString).lastPathComponent as NSString).deletingPathExtension
        let suffix = kind == .shrink ? "-shrunk" : "-expanded"
        func path(_ n: Int) -> String {
            let name = base + suffix + (n > 1 ? " \(n)" : "") + (ext.isEmpty ? "" : "." + ext)
            return (folder as NSString).appendingPathComponent(name)
        }
        var n = 1
        while exists(path(n)), n < 100 { n += 1 }
        return path(n)
    }

    enum TargetProblem: Error, Equatable {
        case empty, notANumber, notLarger(minimumBytes: UInt64), tooLarge

        var message: String {
            switch self {
            case .empty: return LuskoToolWords.text("Enter the new size in GB.")
            case .notANumber: return LuskoToolWords.text("Enter a number, for example 16 or 31.9.")
            case .notLarger(let minimum): return String(format: LuskoToolWords.text("The new size must be larger than the image (at least %@)."), FlashFormat.bytes(minimum))
            case .tooLarge: return LuskoToolWords.text("The new size can be at most 2 TB (the largest an MBR partition can address).")
            }
        }
    }

    static let maximumBytes: UInt64 = 2_000_000_000_000
    static let mebibyte: UInt64 = 1 << 20

    /// The typed size in decimal GB (like drive labels), rounded DOWN to whole MiB; it must be at least 1 MiB more
    /// than the image, and at most 2 TB.
    static func parseTarget(_ text: String, inputBytes: UInt64) -> Result<UInt64, TargetProblem> {
        let trimmed = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: "GB", with: "", options: .caseInsensitive).trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return .failure(.empty) }
        guard let gb = Double(trimmed), gb.isFinite, gb > 0 else { return .failure(.notANumber) }
        let raw = gb * 1_000_000_000
        guard raw <= Double(maximumBytes) else { return .failure(.tooLarge) }
        let bytes = UInt64(raw) / mebibyte * mebibyte
        let minimum = inputBytes + mebibyte
        guard bytes >= minimum else { return .failure(.notLarger(minimumBytes: minimum)) }
        return .success(bytes)
    }

    /// The rows under the bar. A tool starts from an image, so there is no "read the drive" step.
    static func rows(kind: FlashImageToolKind, phase: LuskoFlashShrinkPhase?, finished: Bool) -> [(title: String, state: FlashPhaseState)] {
        let phases = LuskoFlashShrinkPhase.allCases.filter { $0 != .readDisk }
        let current = phase?.rawValue ?? (finished ? Int.max : LuskoFlashShrinkPhase.extract.rawValue)
        return phases.map { p in
            let state: FlashPhaseState = finished || p.rawValue < current ? .done : (p.rawValue == current ? .active : .pending)
            return (title(p, kind: kind), state)
        }
    }

    static func title(_ phase: LuskoFlashShrinkPhase, kind: FlashImageToolKind) -> String {
        switch phase {
        case .readDisk: return LuskoToolWords.text("Reading the drive")
        case .extract: return LuskoToolWords.text("Copying out the Linux partition")
        case .fsck: return LuskoToolWords.text("Checking the filesystem")
        case .resize: return LuskoToolWords.text(kind == .shrink ? "Shrinking the filesystem" : "Growing the filesystem")
        case .postCheck: return LuskoToolWords.text("Checking it again")
        case .compose: return LuskoToolWords.text("Writing the new image")
        case .verify: return LuskoToolWords.text("Verifying the new image")
        }
    }

    static func result(shrink: ShrinkImageResult) -> FlashImageToolResult {
        switch shrink {
        case .shrunk(let input, let outputBytes, let repaired, let output):
            let base = String(format: LuskoToolWords.text("Shrunk from %@ to %@. The original file is unchanged."), FlashFormat.bytes(input), FlashFormat.bytes(outputBytes))
            let detail = repaired
                ? base + LuskoToolWords.text(" The filesystem needed repairs first, so data that was already damaged may be gone.")
                : base
            return FlashImageToolResult(tone: .success, title: LuskoToolWords.text("Image shrunk"), detail: detail, outputPath: output, repaired: repaired)
        case .alreadyMinimal:
            return FlashImageToolResult(tone: .caution, title: LuskoToolWords.text("Nothing to shrink"), detail: shrink.summary)
        case .refused:
            return FlashImageToolResult(tone: .caution, title: LuskoToolWords.text("This image cannot be shrunk"), detail: shrink.summary + LuskoToolWords.text(" The original file is unchanged."))
        case .failed:
            return FlashImageToolResult(tone: .failure, title: LuskoToolWords.text("Shrink failed"), detail: shrink.summary + LuskoToolWords.text(" The original file is unchanged."))
        case .cancelled:
            return FlashImageToolResult(tone: .caution, title: LuskoToolWords.text("Shrink cancelled"), detail: shrink.summary)
        }
    }

    static func result(expand outcome: LuskoFlashShrinkOutcome, output: String) -> FlashImageToolResult {
        switch outcome {
        case .shrunk(let report):
            let detail = String(format: LuskoToolWords.text("Grown from %@ to %@. The last partition and its filesystem now fill the new image. The original file is unchanged."), FlashFormat.bytes(report.inputBytes), FlashFormat.bytes(report.outputBytes))
            return FlashImageToolResult(tone: .success, title: LuskoToolWords.text("Image expanded"),
                                        detail: report.repaired ? detail + LuskoToolWords.text(" The filesystem needed repairs first, so data that was already damaged may be gone.") : detail,
                                        outputPath: output, repaired: report.repaired)
        case .alreadyMinimal:
            return FlashImageToolResult(tone: .caution, title: LuskoToolWords.text("Nothing to grow"), detail: LuskoToolWords.text("The image is already that size. The original file is unchanged."))
        case .refused(let refusal):
            return FlashImageToolResult(tone: .caution, title: LuskoToolWords.text("This image cannot be expanded"), detail: refusal.words + LuskoToolWords.text(" The original file is unchanged."))
        case .failed(let failure):
            return FlashImageToolResult(tone: .failure, title: LuskoToolWords.text("Expand failed"),
                                        detail: String(format: LuskoToolWords.text("The image could not be expanded: %@. The original file is unchanged."), BackupMessages.describe(failure)))
        case .cancelled:
            return FlashImageToolResult(tone: .caution, title: LuskoToolWords.text("Expand cancelled"), detail: LuskoToolWords.text("Cancelled. The original file is unchanged."))
        }
    }

    static var unavailable: String { LuskoToolWords.text("Not available: the filesystem tools are not in this copy of Lusko.") }
}

// MARK: - Coordinator

protocol FlashImageToolRunning: AnyObject {
    func shrink(input: URL, output: URL, extraFreeMiB: Int, progress: @escaping (LuskoFlashShrinkPhase, Double, String?) -> Void) -> ShrinkImageResult
    func expand(input: URL, output: URL, toBytes: UInt64, progress: @escaping (LuskoFlashShrinkPhase, Double, String?) -> Void) -> LuskoFlashShrinkOutcome
    func cancel()
}

/// The live runner: the backup's own shrink session, applied to a file.
final class FlashImageToolSessionRunner: FlashImageToolRunning {
    private let helpers: LuskoFlashE2fsHelpers
    private let lock = NSLock()
    private var session: LuskoFlashShrinkSession?

    init(helpers: LuskoFlashE2fsHelpers) { self.helpers = helpers }

    func shrink(input: URL, output: URL, extraFreeMiB: Int, progress: @escaping (LuskoFlashShrinkPhase, Double, String?) -> Void) -> ShrinkImageResult {
        let folder = output.deletingLastPathComponent().path
        guard FileManager.default.isWritableFile(atPath: folder) else { return .failed(message: BackupPreflightRefusal.destinationNotWritable.message) }
        let session = LuskoFlashShrinkSession(helpers: helpers)
        lock.lock(); self.session = session; lock.unlock()
        defer { lock.lock(); self.session = nil; lock.unlock() }
        switch session.shrink(input: input, output: output, options: LuskoFlashShrinkOptions(extraFreeMiB: extraFreeMiB), progress: progress) {
        case .shrunk(let report):
            return .shrunk(inputBytes: report.inputBytes, outputBytes: report.outputBytes, repaired: report.repaired, outputPath: output.path)
        case .alreadyMinimal: return .alreadyMinimal
        case .refused(let refusal): return .refused(message: refusal.words)
        case .failed(let failure): return .failed(message: String(format: LuskoToolWords.text("The image could not be shrunk: %@."), BackupMessages.describe(failure)))
        case .cancelled: return .cancelled
        }
    }

    func expand(input: URL, output: URL, toBytes: UInt64, progress: @escaping (LuskoFlashShrinkPhase, Double, String?) -> Void) -> LuskoFlashShrinkOutcome {
        let session = LuskoFlashShrinkSession(helpers: helpers)
        lock.lock(); self.session = session; lock.unlock()
        defer { lock.lock(); self.session = nil; lock.unlock() }
        return session.expand(input: input, output: output, toBytes: toBytes, progress: progress)
    }

    func cancel() { lock.lock(); let s = session; lock.unlock(); s?.cancel() }
}

final class FlashImageToolCoordinator {
    private let lock = NSLock()
    private let work = DispatchQueue(label: "mixer.flash.imagetool")
    private var state = FlashImageToolState()
    private let makeRunner: () -> FlashImageToolRunning?
    private let options: () -> FlashOptions
    private let size: (String) -> UInt64?
    private var runner: FlashImageToolRunning?
    var log: (String) -> Void = { _ in }
    var onChange: () -> Void = {}

    init(available: Bool, makeRunner: @escaping () -> FlashImageToolRunning?, options: @escaping () -> FlashOptions,
         size: @escaping (String) -> UInt64? = { (try? FileManager.default.attributesOfItem(atPath: $0)[.size] as? NSNumber)?.uint64Value }) {
        self.makeRunner = makeRunner
        self.options = options
        self.size = size
        state.available = available
    }

    var snapshot: FlashImageToolState { lock.lock(); defer { lock.unlock() }; return state }

    private func mutate(_ body: (inout FlashImageToolState) -> Void) {
        lock.lock(); body(&state); lock.unlock()
        onChange()
    }

    func open(_ kind: FlashImageToolKind) {
        mutate { s in
            guard !s.running else { return }
            let available = s.available
            s = FlashImageToolState(); s.available = available; s.kind = kind
        }
    }

    func close() {
        mutate { s in
            guard !s.running else { return }
            let available = s.available
            s = FlashImageToolState(); s.available = available
        }
    }

    func chooseInput(path: String) {
        let bytes = size(path) ?? 0
        mutate { s in
            guard let kind = s.kind, !s.running else { return }
            s.inputPath = path; s.inputBytes = bytes; s.result = nil
            s.inputProblem = FlashImageToolMath.inputProblem(path: path)
            s.outputPath = FlashImageToolMath.defaultOutput(input: path, kind: kind)
            if kind == .expand, s.targetText.isEmpty, bytes > 0 {
                // A sensible first suggestion: the next whole 8 GB above the image.
                let next = (bytes / 8_000_000_000 + 1) * 8
                s.targetText = "\(next)"
            }
        }
    }

    func setOutput(path: String) { mutate { if !$0.running { $0.outputPath = path } } }
    func setTarget(_ text: String) { mutate { if !$0.running { $0.targetText = text } } }

    func start() {
        let snap = snapshot
        guard snap.canStart, let kind = snap.kind, let input = snap.inputPath, let output = snap.outputPath else { return }
        guard let runner = makeRunner() else {
            return mutate { $0.result = FlashImageToolResult(tone: .failure, title: LuskoToolWords.text("Not available"), detail: FlashImageToolMath.unavailable) }
        }
        lock.lock(); self.runner = runner; lock.unlock()
        mutate { $0.running = true; $0.phase = .extract; $0.fraction = 0; $0.detail = nil; $0.cancelling = false }
        log(String(format: LuskoToolWords.text(kind == .shrink ? "Shrink .img: %@ to %@" : "Expand .img: %@ to %@"),
                   (input as NSString).lastPathComponent, (output as NSString).lastPathComponent))
        let extra = options().shrinkExtraFreeMiB
        let target = (try? snap.target.get()) ?? 0
        work.async { [self] in
            let progress: (LuskoFlashShrinkPhase, Double, String?) -> Void = { phase, overall, detail in
                self.mutate { $0.phase = phase; $0.fraction = overall; $0.detail = detail }
            }
            let result: FlashImageToolResult
            switch kind {
            case .shrink:
                result = FlashImageToolMath.result(shrink: runner.shrink(input: URL(fileURLWithPath: input), output: URL(fileURLWithPath: output),
                                                                         extraFreeMiB: extra, progress: progress))
            case .expand:
                result = FlashImageToolMath.result(expand: runner.expand(input: URL(fileURLWithPath: input), output: URL(fileURLWithPath: output),
                                                                         toBytes: target, progress: progress), output: output)
            }
            lock.lock(); self.runner = nil; lock.unlock()
            log(String(format: LuskoToolWords.text(kind == .shrink ? "Shrink .img: %@. %@" : "Expand .img: %@. %@"), result.title, result.detail))
            mutate { $0.running = false; $0.cancelling = false; $0.result = result }
        }
    }

    func cancel() {
        lock.lock(); let r = runner; lock.unlock()
        guard r != nil else { return }
        mutate { $0.cancelling = true }
        r?.cancel()
    }

    /// "Shrink another" / "Expand another": same tool, nothing chosen.
    func again() {
        mutate { s in
            guard !s.running, let kind = s.kind else { return }
            let available = s.available
            s = FlashImageToolState(); s.available = available; s.kind = kind
        }
    }
}
