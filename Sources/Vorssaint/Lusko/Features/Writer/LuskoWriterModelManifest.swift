// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-2 (docs/lusko/WPW-WRITER.md §3.2). What Writer downloads, where it lives, and the
// decisions a download makes. PURE and TEST-LINKED: no networking here. The URLSession code is
// Live/LuskoWriterDownloader.swift and it only ACTS on what this file decides.
//
// The model is data: changing it later is a manifest edit plus a re-download. Vendor/llama/PIN
// repeats the same URL, size and hash for the people who build the helper, and a test pins the
// two together so they cannot drift.

import CryptoKit
import Foundation

/// One file a model needs on disk: its weights, or its vision projector (llama.cpp `--mmproj`). Each file is downloaded,
/// size-checked, hashed and renamed into place on its own, so a model with a projector is two of these.
struct LuskoWriterModelFile: Equatable {
    var fileName: String
    /// Pinned to a repository revision, never `main`.
    var url: URL
    var sizeBytes: Int64
    var sha256: String
}

struct LuskoWriterModelManifest: Equatable {
    var id: String
    var displayName: String
    /// Pinned to a repository revision, never `main`.
    var url: URL
    var sizeBytes: Int64
    var sha256: String
    var license: String
    /// WPW-8: "Fast" or "Best", the words the settings page uses (Charm's own split).
    var tier = "Fast"
    /// Context given to the helper. 4-8k is enough for typing checks; a larger default (Ornith's 262k) would hold 13-15 GB.
    var contextTokens = 4096
    /// The name a person reads on the Language Model page.
    var shortName = ""
    /// The vision projector, when the model reads pictures. Nil for a text-only model. Downloaded after the weights, as a second file.
    var projector: LuskoWriterModelFile? = nil

    var fileName: String { "\(id).gguf" }
    var host: String { url.host ?? "huggingface.co" }
    /// The weights as one of `files`, so downloads and checks treat every file the same way.
    var weights: LuskoWriterModelFile { LuskoWriterModelFile(fileName: fileName, url: url, sizeBytes: sizeBytes, sha256: sha256) }
    /// Every file the model needs, weights first. The order is the download order.
    var files: [LuskoWriterModelFile] { [weights] + (projector.map { [$0] } ?? []) }
    /// Bytes across every file: what the settings page shows and what a full download fetches.
    var totalBytes: Int64 { files.reduce(0) { $0 + $1.sizeBytes } }
    /// Whether the helper is started with a projector, so Strike can take pictures.
    var acceptsImages: Bool { projector != nil }

    /// Qwen3-4B-Instruct-2507, Q4_K_M. Measured in the S0 spike (§2.5): body pass 11/12, tie-break 11/12.
    static let qwen3_4bInstruct = LuskoWriterModelManifest(
        id: "qwen3-4b-instruct-2507-q4_k_m",
        displayName: "Qwen3 4B Instruct (2507), Q4_K_M",
        url: URL(string: "https://huggingface.co/unsloth/Qwen3-4B-Instruct-2507-GGUF/resolve/a06e946bb6b655725eafa393f4a9745d460374c9/Qwen3-4B-Instruct-2507-Q4_K_M.gguf")!,
        sizeBytes: 2_497_281_120,
        sha256: "3605803b982cb64aead44f6c1b2ae36e3acdb41d8e46c8a94c6533bc4c67e597",
        license: "Apache-2.0",
        shortName: "Qwen3 4B")

    /// WPW-8 (spec 4): the "Best" choice. Better at rewrites and screenshots, 5.8 GB on disk, 0.25-0.37 s per job.
    /// The repository revision, size and SHA-256 are the ones Hugging Face reported for `Ornith-1.5-9B-Q4_K_M.gguf` on
    /// 2026-10-25 (MIT licence); `Vendor/llama/MODEL-ORNITH` repeats them and a test pins the two together.
    static let ornith15_9b = LuskoWriterModelManifest(
        id: "ornith-1.5-9b-q4_k_m",
        displayName: "Ornith 1.5 9B, Q4_K_M",
        url: URL(string: "https://huggingface.co/ornith-ai/Ornith-1.5-9B-GGUF/resolve/abdd624b12ebf020b767fff532ff44fe552b28c3/Ornith-1.5-9B-Q4_K_M.gguf")!,
        sizeBytes: 5_780_090_816,
        sha256: "70c112196e0b7023803c9762752e46d29e612a92c83f995bc3ba1ceb07e8fab6",
        license: "MIT",
        tier: "Best",
        contextTokens: 4096,
        shortName: "Ornith 1.5 9B",
        projector: LuskoWriterModelFile(
            fileName: "ornith-1.5-9b-q4_k_m-mmproj.gguf",
            url: URL(string: "https://huggingface.co/ornith-ai/Ornith-1.5-9B-GGUF/resolve/abdd624b12ebf020b767fff532ff44fe552b28c3/mmproj-Ornith-1.5-9B-BF16.gguf")!,
            sizeBytes: 921_704_672,
            sha256: "626f9f90627402a6bf4a999111d0fbd69b5fcca7aa8ba089d69e5f10e8858e1d"))

    /// Qwen3.5 4B (Apache-2.0), Q4_K_M with its F16 vision projector. Repository revision, sizes and hashes are the ones Hugging Face
    /// reported on 2026-11-03 for unsloth/Qwen3.5-4B-GGUF; `Vendor/llama/MODEL-QWEN35` repeats them and a test pins the two together.
    static let qwen35_4b = LuskoWriterModelManifest(
        id: "qwen3.5-4b-q4_k_m",
        displayName: "Qwen3.5 4B, Q4_K_M (vision)",
        url: URL(string: "https://huggingface.co/unsloth/Qwen3.5-4B-GGUF/resolve/e87f176479d0855a907a41277aca2f8ee7a09523/Qwen3.5-4B-Q4_K_M.gguf")!,
        sizeBytes: 2_740_937_888,
        sha256: "00fe7986ff5f6b463e62455821146049db6f9313603938a70800d1fb69ef11a4",
        license: "Apache-2.0",
        shortName: "Qwen3.5 4B",
        projector: LuskoWriterModelFile(
            fileName: "qwen3.5-4b-q4_k_m-mmproj.gguf",
            url: URL(string: "https://huggingface.co/unsloth/Qwen3.5-4B-GGUF/resolve/e87f176479d0855a907a41277aca2f8ee7a09523/mmproj-F16.gguf")!,
            sizeBytes: 672_423_616,
            sha256: "cd88edcf8d031894960bb0c9c5b9b7e1fea6ebee02b9f7ce925a00d12891f864"))

    static let current = qwen3_4bInstruct

    /// Every model the settings page offers, in display order.
    static let all = [qwen3_4bInstruct, qwen35_4b, ornith15_9b]
    static let defaultID = qwen3_4bInstruct.id

    /// The manifest for a stored id. An id this build does not know (an old or edited setting) is the default model.
    static func with(id: String?) -> LuskoWriterModelManifest {
        all.first { $0.id == id } ?? qwen3_4bInstruct
    }

    /// 10 % headroom on top of the bytes still to fetch (§3.2).
    static let freeSpaceMargin = 0.10
}

// MARK: - how the helper is started

enum LuskoWriterEngineArguments {
    /// Typing checks need 4-8k of context; below that a long sentence is cut, above it memory runs away.
    static let contextRange = 4096...8192

    /// `projectorPath` is the vision projector (`--mmproj`); nil for a text-only model, which launches exactly as before.
    static func arguments(modelPath: String, socketPath: String, apiKey: String, contextTokens: Int, projectorPath: String? = nil) -> [String] {
        let context = min(max(contextTokens, contextRange.lowerBound), contextRange.upperBound)
        var args = ["-m", modelPath, "--host", socketPath, "--api-key", apiKey, "-ngl", "99", "-c", String(context),
                    "--parallel", "1", "--cache-prompt", "--reasoning", "off", "--no-webui", "--log-disable", "--offline"]
        if let projectorPath { args += ["--mmproj", projectorPath] }
        return args
    }
}

// MARK: - where files live

struct LuskoWriterModelPaths: Equatable {
    /// `<container>/writer`, where `container` is Lusko's Application Support folder.
    let root: URL

    init(container: URL) { root = container.appendingPathComponent("writer", isDirectory: true) }

    var modelsDirectory: URL { root.appendingPathComponent("models", isDirectory: true) }
    /// The weights: what the helper is started with (`-m`).
    func modelFile(_ manifest: LuskoWriterModelManifest) -> URL { modelFile(manifest.weights) }
    /// The vision projector, when the model has one: what the helper is started with (`--mmproj`).
    func projectorFile(_ manifest: LuskoWriterModelManifest) -> URL? { manifest.projector.map(modelFile) }
    func partialFile(_ manifest: LuskoWriterModelManifest) -> URL { partialFile(manifest.weights) }
    func modelFile(_ file: LuskoWriterModelFile) -> URL { modelsDirectory.appendingPathComponent(file.fileName) }
    func partialFile(_ file: LuskoWriterModelFile) -> URL { modelsDirectory.appendingPathComponent(file.fileName + ".partial") }
}

// MARK: - what is on disk

enum LuskoWriterModelState: Equatable {
    case absent
    case partial(bytes: Int64)
    /// File present with exactly the manifest size. The hash was checked when it was downloaded; hashing 2.5 GB on every
    /// launch would cost seconds, so launch checks the size only.
    case ready
    /// A final file exists but is not the size the manifest names (truncated or replaced). Treated as absent for launching.
    case wrongSize(bytes: Int64)

    var isReady: Bool { self == .ready }
}

enum LuskoWriterModelStore {
    /// One file's state. A model is ready only when every file it needs is ready (see `state(for:)`).
    static func state(of file: LuskoWriterModelFile, paths: LuskoWriterModelPaths,
                      fileManager: FileManager = .default) -> LuskoWriterModelState {
        func size(_ url: URL) -> Int64? {
            guard let value = (try? fileManager.attributesOfItem(atPath: url.path))?[.size] as? NSNumber else { return nil }
            return value.int64Value
        }
        if let bytes = size(paths.modelFile(file)) {
            return bytes == file.sizeBytes ? .ready : .wrongSize(bytes: bytes)
        }
        if let bytes = size(paths.partialFile(file)) { return .partial(bytes: bytes) }
        return .absent
    }

    /// The whole model: ready when every file is. A wrong-size file wins over the rest; otherwise the bytes on disk so far.
    /// An existing install that has only its weights reports `.partial` until the projector is downloaded too.
    static func state(for manifest: LuskoWriterModelManifest, paths: LuskoWriterModelPaths,
                      fileManager: FileManager = .default) -> LuskoWriterModelState {
        let pairs = manifest.files.map { (file: $0, state: state(of: $0, paths: paths, fileManager: fileManager)) }
        if let wrong = pairs.first(where: { if case .wrongSize = $0.state { return true } else { return false } }) { return wrong.state }
        if pairs.allSatisfy({ $0.state.isReady }) { return .ready }
        var bytes: Int64 = 0
        for pair in pairs {
            switch pair.state {
            case .ready: bytes += pair.file.sizeBytes
            case .partial(let got): bytes += got
            case .absent, .wrongSize: break
            }
        }
        return bytes == 0 ? .absent : .partial(bytes: bytes)
    }

    /// Creates `writer/` and `writer/models/` owner-only (0700). `createDirectory(attributes:)` does not change a directory
    /// that already exists, and with intermediate directories it may leave `models/` at the umask default, so both are set
    /// explicitly and an older, looser directory is tightened too.
    static func prepareDirectories(paths: LuskoWriterModelPaths, fileManager: FileManager = .default) throws {
        try fileManager.createDirectory(at: paths.modelsDirectory, withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: 0o700])
        for url in [paths.root, paths.modelsDirectory] {
            try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        }
    }

    /// "Remove model": deletes every final file and any partial one the model names. Never touches anything else.
    @discardableResult
    static func remove(_ manifest: LuskoWriterModelManifest, paths: LuskoWriterModelPaths,
                       fileManager: FileManager = .default) -> Bool {
        var removed = false
        let urls = manifest.files.flatMap { [paths.modelFile($0), paths.partialFile($0)] }
        for url in urls where fileManager.fileExists(atPath: url.path) {
            if (try? fileManager.removeItem(at: url)) != nil { removed = true }
        }
        return removed
    }
}

// MARK: - download decisions

enum LuskoWriterDownloadError: Error, Equatable {
    /// The network or huggingface.co could not be reached.
    case unreachable(host: String)
    case notEnoughSpace(neededBytes: Int64, availableBytes: Int64)
    case badStatus(Int)
    case hashMismatch
    case sizeMismatch(expected: Int64, got: Int64)
    case cancelled
    case io(String)

    /// One sentence a person can act on. Never contains typed text; there is none here.
    var message: String {
        switch self {
        case .unreachable(let host):
            return "Strike could not reach \(host) to download its language model. Check your internet connection and try again. This download is the only time Strike uses the network."
        case .notEnoughSpace(let needed, let available):
            return "Not enough free disk space for the language model: it needs about \(Self.megabytes(needed)) MB and \(Self.megabytes(available)) MB is free."
        case .badStatus(let code):
            return "The model server answered with an unexpected status (\(code)). Try again later."
        case .hashMismatch:
            return "The downloaded model did not match its checksum and was deleted. Try the download again."
        case .sizeMismatch(let expected, let got):
            return "The downloaded model was the wrong size (\(got) bytes, expected \(expected)) and was deleted. Try the download again."
        case .cancelled:
            return "The model download was cancelled. It can be resumed."
        case .io(let detail):
            return "Strike could not save the model: \(detail)"
        }
    }

    private static func megabytes(_ bytes: Int64) -> Int64 { bytes / 1_000_000 }

    /// Maps a URLSession failure (`URLError.Code.rawValue`) to the user's condition. Network-shaped codes mean "unreachable".
    static func classify(urlErrorCode code: Int, host: String) -> LuskoWriterDownloadError {
        // NSURLErrorTimedOut -1001, CannotFindHost -1003, CannotConnectToHost -1004, NetworkConnectionLost -1005,
        // DNSLookupFailed -1006, NotConnectedToInternet -1009, SecureConnectionFailed -1200, InternationalRoamingOff -1018,
        // DataNotAllowed -1020, CannotLoadFromNetwork -2000.
        let network: Set<Int> = [-1001, -1003, -1004, -1005, -1006, -1009, -1018, -1020, -1200, -2000]
        if code == -999 { return .cancelled }
        return network.contains(code) ? .unreachable(host: host) : .io("network error \(code)")
    }
}

enum LuskoWriterDownloadPlan {
    /// Where to resume from. A partial file larger than the model (or no partial file) restarts at zero.
    static func resumeOffset(partialBytes: Int64?, expected: Int64) -> Int64 {
        guard let partialBytes, partialBytes > 0, partialBytes < expected else { return 0 }
        return partialBytes
    }

    static func rangeHeader(offset: Int64) -> String? { offset > 0 ? "bytes=\(offset)-" : nil }

    /// Bytes still to fetch, plus the margin, must fit in what the volume has free.
    static func hasRoom(availableBytes: Int64, remainingBytes: Int64) -> Bool {
        let needed = Double(remainingBytes) * (1 + LuskoWriterModelManifest.freeSpaceMargin)
        return Double(availableBytes) >= needed
    }

    static func neededBytes(remainingBytes: Int64) -> Int64 {
        Int64((Double(remainingBytes) * (1 + LuskoWriterModelManifest.freeSpaceMargin)).rounded(.up))
    }

    enum ResponseAction: Equatable {
        /// Keep the partial file and append the body.
        case append
        /// Throw the partial file away and write the body from the start.
        case restart
        case fail(LuskoWriterDownloadError)
    }

    /// What to do with a server's answer. `contentRangeStart` is the first byte of a `Content-Range: bytes a-b/c` header.
    static func interpret(status: Int, requestedOffset: Int64, contentRangeStart: Int64?) -> ResponseAction {
        switch status {
        case 206:
            // The server must resume exactly where we asked; anything else would corrupt the file.
            return contentRangeStart == requestedOffset && requestedOffset > 0 ? .append : .restart
        case 200:
            return .restart                       // the server ignored Range and sent everything
        case 416:
            return .restart                       // our partial file does not fit the server's file
        default:
            return .fail(.badStatus(status))
        }
    }

    /// `Content-Range: bytes 100-199/200` -> 100.
    static func contentRangeStart(_ header: String?) -> Int64? {
        guard let header else { return nil }
        let trimmed = header.trimmingCharacters(in: .whitespaces)
        guard trimmed.lowercased().hasPrefix("bytes ") else { return nil }
        let spec = trimmed.dropFirst("bytes ".count).split(separator: "/").first ?? ""
        guard let first = spec.split(separator: "-").first else { return nil }
        return Int64(first)
    }
}

// MARK: - integrity

enum LuskoWriterModelVerifier {
    enum Result: Equatable {
        case ok
        case sizeMismatch(expected: Int64, got: Int64)
        case hashMismatch
        case unreadable
    }

    /// The weights of a model: its first file.
    static func verify(_ file: URL, against manifest: LuskoWriterModelManifest) -> Result { verify(file, against: manifest.weights) }

    /// Streams the file through SHA-256 in 4 MiB chunks and compares size first (cheap) then hash.
    static func verify(_ file: URL, against target: LuskoWriterModelFile) -> Result {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return .unreadable }
        defer { try? handle.close() }
        var hasher = SHA256()
        var total: Int64 = 0
        do {
            // read(upToCount:) returns nil (not empty data) at end of file
            while let chunk = try handle.read(upToCount: 4 * 1024 * 1024), !chunk.isEmpty {
                hasher.update(data: chunk)
                total += Int64(chunk.count)
            }
        } catch { return .unreadable }
        if total != target.sizeBytes { return .sizeMismatch(expected: target.sizeBytes, got: total) }
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return digest == target.sha256.lowercased() ? .ok : .hashMismatch
    }
}
