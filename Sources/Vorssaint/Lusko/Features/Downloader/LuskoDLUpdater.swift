// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, D5. Keeping yt-dlp current without a Lusko release (docs/lusko/WPI-DOWNLOADER.md §4.2).
// Sites break weekly; the bundled engine is the known-good fallback and is NEVER modified. A newer
// engine is downloaded into
//
//   ~/Library/Application Support/<bundle id>/downloader/engine/<version>/   (the onedir tree)
//   ~/Library/Application Support/<bundle id>/downloader/engine/current      (text: the version in use)
//   ~/Library/Application Support/<bundle id>/downloader/engine/status.json  (last check and result)
//
// and used only after it has been verified and has run:
//
//   1. latest release JSON (host pinned), tag must be a plain date version, not a draft/prerelease;
//   2. newer than both the bundled and the installed engine, else stop;
//   3. yt-dlp_macos.zip and SHA2-256SUMS (URLs rebuilt from the tag and pinned, never taken from
//      the JSON unchecked); the zip's SHA-256 must equal the sums file's line, else nothing is kept;
//   4. unpack, prepare (quarantine stripped, signing recipe), self-test (`--version` equals the
//      tag, plus one probe of a stable public URL) in the final directory;
//   5. only then the marker is written and `current` is switched, atomically. Any failure removes the
//      new directory and leaves `current` exactly as it was, so the engine in use never changes.
//
// SECURITY. Only api.github.com and github.com are ever asked; a redirect may additionally land on
// *.githubusercontent.com (where release assets are served) and must stay https. Integrity is the
// published SHA-256, which is as trustworthy as the TLS channel to GitHub (the same trust the PIN's
// checksum places in the release at bump time); the engine runs unsandboxed as the user either way.
//
// The network, the unpacking/signing and the self-test sit behind protocols so the orchestration is
// tested with fakes; the real ones are `LuskoDLUpdaterLive.swift`.
//
// TEST-LINKED.

import CryptoKit
import Foundation

// MARK: - Strings (own enum: D5 does not touch LuskoDLStrings)

enum LuskoDLUpdateStrings {
    static let engineSection = "Download engine"
    static let autoCheckLabel = "Check for engine updates daily"
    static let autoCheckFootnote =
        "Sites change often and yt-dlp is updated to follow them. Lusko checks GitHub once a day, verifies the download, and tests the new engine before using it. If anything fails, the engine that ships with Lusko keeps working."
    static let checkNow = "Check now"
    static let checking = "Checking…"
    static let versionLabel = "Engine version"
    static let lastCheckLabel = "Last check"
    static let neverChecked = "Not checked yet"

    static func versionLine(version: String?, updated: Bool) -> String {
        guard let version else { return "Unknown" }
        return updated ? "\(version) (updated)" : "\(version) (built in)"
    }

    static func result(_ outcome: LuskoDLUpdateOutcome, version: String?) -> String {
        switch outcome {
        case .upToDate:  return "Up to date" + (version.map { " (\($0))" } ?? "")
        case .installed: return "Updated to " + (version ?? "the latest engine")
        case .failed(let failure): return failure.message
        }
    }

    static func lastCheck(_ date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "Just now" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min ago" }
        if seconds < 86_400 { return "\(Int(seconds / 3600)) h ago" }
        let days = Int(seconds / 86_400)
        return days == 1 ? "Yesterday" : "\(days) days ago"
    }
}

// MARK: - Versions

/// yt-dlp's `YYYY.MM.DD` (and the `YYYY.MM.DD.N` of a same-day re-release). Nothing else is a
/// version: the tag becomes a directory name and a URL path, so it is validated, not trusted.
struct LuskoDLEngineVersion: Equatable, Comparable, Hashable, Sendable {
    let text: String
    private let parts: [Int]

    init?(_ text: String) {
        guard text.utf8.count <= 20 else { return nil }
        let pieces = text.split(separator: ".", omittingEmptySubsequences: false)
        guard pieces.count == 3 || pieces.count == 4 else { return nil }
        func digits(_ s: Substring, count: ClosedRange<Int>) -> Int? {
            guard count.contains(s.count), s.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }) else { return nil }
            return Int(s)
        }
        guard let year = digits(pieces[0], count: 4...4), let month = digits(pieces[1], count: 2...2),
              let day = digits(pieces[2], count: 2...2),
              (1...12).contains(month), (1...31).contains(day) else { return nil }
        var numbers = [year, month, day]
        if pieces.count == 4 {
            guard let revision = digits(pieces[3], count: 1...8) else { return nil }
            numbers.append(revision)
        }
        self.text = text
        self.parts = numbers
    }

    static func < (lhs: LuskoDLEngineVersion, rhs: LuskoDLEngineVersion) -> Bool {
        let count = max(lhs.parts.count, rhs.parts.count)
        for index in 0..<count {
            let l = index < lhs.parts.count ? lhs.parts[index] : 0
            let r = index < rhs.parts.count ? rhs.parts[index] : 0
            if l != r { return l < r }
        }
        return false
    }

    static func == (lhs: LuskoDLEngineVersion, rhs: LuskoDLEngineVersion) -> Bool {
        !(lhs < rhs) && !(rhs < lhs)
    }

    func hash(into hasher: inout Hasher) { hasher.combine(parts.count > 3 && parts[3] != 0 ? parts : Array(parts.prefix(3))) }
}

// MARK: - Hosts

enum LuskoDLUpdateHosts {
    static let apiHost = "api.github.com"
    static let webHost = "github.com"
    static let assetHostSuffix = ".githubusercontent.com"
    static let latestReleaseURL = URL(string: "https://api.github.com/repos/yt-dlp/yt-dlp/releases/latest")!

    /// A URL Lusko may ask for: https, one of the two pinned hosts, default port, no credentials.
    static func isAllowedRequest(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443,
              let host = url.host?.lowercased() else { return false }
        return host == apiHost || host == webHost
    }

    /// Where a redirect may go: the pinned hosts, or the CDN GitHub serves release assets from.
    static func isAllowedRedirect(_ url: URL) -> Bool {
        if isAllowedRequest(url) { return true }
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443,
              let host = url.host?.lowercased() else { return false }
        return host.hasSuffix(assetHostSuffix) && host.count > assetHostSuffix.count
    }
}

// MARK: - Release JSON and the sums file

enum LuskoDLUpdateFailure: String, Error, Codable, Equatable, Sendable, CaseIterable {
    case network, badRelease, hostRefused, checksumMismatch, unpackFailed, prepareFailed, selfTestFailed, switchFailed

    var message: String {
        switch self {
        case .network:          return "Could not reach GitHub. Lusko will try again later."
        case .badRelease:       return "GitHub's release information was not in the expected form, so nothing was changed."
        case .hostRefused:      return "The download was refused because it did not come from GitHub."
        case .checksumMismatch: return "The download did not match its published checksum and was discarded."
        case .unpackFailed:     return "The download could not be unpacked, so the built-in engine stays in use."
        case .prepareFailed:    return "The new engine could not be prepared, so the built-in engine stays in use."
        case .selfTestFailed:   return "The new engine failed its test, so the built-in engine stays in use."
        case .switchFailed:     return "The new engine could not be switched in, so the previous engine stays in use."
        }
    }
}

struct LuskoDLRelease: Equatable, Sendable {
    static let zipName = "yt-dlp_macos.zip"
    static let sumsName = "SHA2-256SUMS"

    let version: LuskoDLEngineVersion
    let zipURL: URL
    let sumsURL: URL

    /// Throws `.badRelease` for anything unusual. The download URLs are REBUILT from the validated
    /// tag; the JSON's `browser_download_url` must equal them, so a release cannot point Lusko
    /// anywhere else.
    static func parse(_ data: Data) throws -> LuskoDLRelease {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = object["tag_name"] as? String, let version = LuskoDLEngineVersion(tag),
              (object["draft"] as? Bool) != true, (object["prerelease"] as? Bool) != true,
              let assets = object["assets"] as? [[String: Any]] else { throw LuskoDLUpdateFailure.badRelease }
        func assetURL(_ name: String) throws -> URL {
            let expected = "https://github.com/yt-dlp/yt-dlp/releases/download/\(tag)/\(name)"
            guard let asset = assets.first(where: { ($0["name"] as? String) == name }),
                  (asset["browser_download_url"] as? String) == expected,
                  let url = URL(string: expected), LuskoDLUpdateHosts.isAllowedRequest(url) else {
                throw LuskoDLUpdateFailure.badRelease
            }
            return url
        }
        return LuskoDLRelease(version: version, zipURL: try assetURL(zipName), sumsURL: try assetURL(sumsName))
    }
}

enum LuskoDLChecksums {
    /// The SHA-256 (lower-case hex) the sums file lists for `name`, or nil. Lines are
    /// `<64 hex>  <name>` (a `*` before the name marks binary mode). A name matches whole, never as a
    /// suffix, so `yt-dlp_macos.zip` cannot be satisfied by the line for `yt-dlp_macos`.
    static func sha256(for name: String, in sums: String) -> String? {
        for line in sums.split(whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: .whitespaces)
            guard text.count > 65 else { continue }
            let hash = String(text.prefix(64)).lowercased()
            var rest = text.dropFirst(64)
            guard rest.first == " " else { continue }
            rest = rest.drop(while: { $0 == " " })
            if rest.first == "*" { rest = rest.dropFirst() }
            guard String(rest) == name, isHex64(hash) else { continue }
            return hash
        }
        return nil
    }

    static func isHex64(_ text: String) -> Bool {
        text.utf8.count == 64 && text.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 102) }
    }

    /// Streams the file, so a 50 MB archive is never held in memory.
    static func sha256(ofFile url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Status

enum LuskoDLUpdateOutcome: Equatable, Sendable {
    case upToDate
    case installed
    case failed(LuskoDLUpdateFailure)
}

struct LuskoDLUpdateStatus: Codable, Equatable, Sendable {
    var lastCheck: Date
    /// "upToDate", "installed", or the failure's raw value.
    var result: String
    /// The version the result is about: the release found, or the engine kept.
    var version: String?

    init(lastCheck: Date, outcome: LuskoDLUpdateOutcome, version: String?) {
        self.lastCheck = lastCheck
        self.version = version
        switch outcome {
        case .upToDate: result = "upToDate"
        case .installed: result = "installed"
        case .failed(let failure): result = failure.rawValue
        }
    }

    var outcome: LuskoDLUpdateOutcome? {
        switch result {
        case "upToDate": return .upToDate
        case "installed": return .installed
        default: return LuskoDLUpdateFailure(rawValue: result).map { .failed($0) }
        }
    }
}

enum LuskoDLUpdateSchedule {
    static let interval: TimeInterval = 24 * 3600

    /// A check is due when auto-check is on and the last one (success or failure) was a day ago.
    static func isDue(auto: Bool, lastCheck: Date?, now: Date) -> Bool {
        guard auto else { return false }
        guard let lastCheck else { return true }
        // A last-check date in the future (clock change) counts as due rather than blocking forever.
        return now.timeIntervalSince(lastCheck) >= interval || lastCheck > now
    }
}

// MARK: - The engine store

struct LuskoDLResolvedEngine: Equatable, Sendable {
    let helpers: LuskoDLHelpers
    /// The updated version in use, or nil when the bundled engine is.
    let updatedVersion: String?
}

/// `…/downloader/engine`. All path pieces that come from files are validated as versions first.
struct LuskoDLEngineStore: Sendable {
    static let executableName = "yt-dlp_macos"
    static let markerName = ".mixer-selftest-ok"
    static let keepCount = 2

    let root: String

    private var fm: FileManager { .default }

    static func root(supportDirectory: String) -> String { supportDirectory + "/engine" }

    func directory(for version: LuskoDLEngineVersion) -> String { root + "/" + version.text }
    func executable(for version: LuskoDLEngineVersion) -> String { directory(for: version) + "/" + Self.executableName }
    private var pointerPath: String { root + "/current" }
    private var statusPath: String { root + "/status.json" }

    // Pointer

    /// The version `current` names, if it is a valid version string. Not checked against disk.
    func pointer() -> LuskoDLEngineVersion? {
        guard let text = try? String(contentsOfFile: pointerPath, encoding: .utf8) else { return nil }
        return LuskoDLEngineVersion(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Atomic: write a temp file beside it and rename over.
    func setPointer(_ version: LuskoDLEngineVersion) throws {
        try fm.createDirectory(atPath: root, withIntermediateDirectories: true)
        let temp = root + "/.current.\(UUID().uuidString)"
        try (version.text + "\n").write(toFile: temp, atomically: false, encoding: .utf8)
        do {
            _ = try fm.replaceItemAt(URL(fileURLWithPath: pointerPath), withItemAt: URL(fileURLWithPath: temp))
        } catch {
            try? fm.removeItem(atPath: temp)
            throw error
        }
    }

    func clearPointer() { try? fm.removeItem(atPath: pointerPath) }

    // Installed versions

    /// True only for a directory that finished its self-test: marker present, naming this version,
    /// and an executable beside it.
    func isUsable(_ version: LuskoDLEngineVersion) -> Bool {
        guard let marker = try? String(contentsOfFile: directory(for: version) + "/" + Self.markerName, encoding: .utf8),
              marker.trimmingCharacters(in: .whitespacesAndNewlines) == version.text else { return false }
        return fm.isExecutableFile(atPath: executable(for: version))
    }

    func markUsable(_ version: LuskoDLEngineVersion) throws {
        try (version.text + "\n").write(toFile: directory(for: version) + "/" + Self.markerName,
                                        atomically: true, encoding: .utf8)
    }

    /// Every usable installed version, newest first.
    func installedVersions() -> [LuskoDLEngineVersion] {
        guard let names = try? fm.contentsOfDirectory(atPath: root) else { return [] }
        return names.compactMap(LuskoDLEngineVersion.init).filter(isUsable).sorted(by: >)
    }

    /// The engine to run: the pointed-at updated engine when it is usable, else the bundled one.
    func resolve(bundled: LuskoDLHelpers) -> LuskoDLResolvedEngine {
        if let version = pointer(), isUsable(version) {
            return LuskoDLResolvedEngine(helpers: LuskoDLHelpers(ytdlp: executable(for: version),
                                                                  ffmpegDirectory: bundled.ffmpegDirectory),
                                         updatedVersion: version.text)
        }
        return LuskoDLResolvedEngine(helpers: bundled, updatedVersion: nil)
    }

    /// Every yt-dlp executable a running job might belong to (for orphan reaping).
    func knownExecutables(bundled: LuskoDLHelpers) -> [String] {
        [bundled.ytdlp] + installedVersions().map(executable(for:))
    }

    /// Keep `keepCount` usable versions, always including the one `current` names; delete the rest,
    /// and any unfinished directory (a version directory with no marker) that is not being written.
    func prune() {
        guard let names = try? fm.contentsOfDirectory(atPath: root) else { return }
        let current = pointer()
        var keep: [LuskoDLEngineVersion] = []
        if let current, isUsable(current) { keep.append(current) }
        for version in installedVersions() where keep.count < Self.keepCount && !keep.contains(version) {
            keep.append(version)
        }
        for name in names {
            guard let version = LuskoDLEngineVersion(name) else { continue }
            if !keep.contains(version) { try? fm.removeItem(atPath: root + "/" + name) }
        }
    }

    // Status

    func readStatus() -> LuskoDLUpdateStatus? {
        guard let data = fm.contents(atPath: statusPath) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(LuskoDLUpdateStatus.self, from: data)
    }

    func writeStatus(_ status: LuskoDLUpdateStatus) {
        try? fm.createDirectory(atPath: root, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        if let data = try? encoder.encode(status) { try? data.write(to: URL(fileURLWithPath: statusPath), options: .atomic) }
    }
}

// MARK: - Seams

protocol LuskoDLUpdateNetwork: Sendable {
    /// The latest-release JSON. Implementations MUST ask only `LuskoDLUpdateHosts.latestReleaseURL`.
    func latestReleaseJSON() async throws -> Data
    /// Downloads `url` to `file` (replacing it). Throws `LuskoDLUpdateFailure.hostRefused` if any
    /// hop leaves the allowed hosts.
    func download(_ url: URL, to file: URL) async throws
}

enum LuskoDLSelfTestResult: Equatable, Sendable {
    case passed
    case failed(String)
}

protocol LuskoDLEngineInstaller: Sendable {
    /// Unpack the release zip into `directory` (which exists and is empty).
    func unpack(zip: URL, into directory: URL) async throws
    /// Make the tree runnable: strip quarantine, apply the signing recipe.
    func prepare(directory: URL) async throws
    /// `--version` must print `expectedVersion`, and one probe of a stable public URL must succeed.
    func selfTest(executable: URL, expectedVersion: LuskoDLEngineVersion) async -> LuskoDLSelfTestResult
}

// MARK: - Orchestration

struct LuskoDLUpdater: Sendable {
    let store: LuskoDLEngineStore
    let network: any LuskoDLUpdateNetwork
    let installer: any LuskoDLEngineInstaller
    /// Where the zip and sums are downloaded; deleted afterwards.
    var scratchDirectory: URL = FileManager.default.temporaryDirectory
    var now: @Sendable () -> Date = { Date() }

    struct Report: Equatable, Sendable {
        let outcome: LuskoDLUpdateOutcome
        /// The release found (newer, equal or failed), or the engine kept.
        let version: String?
    }

    /// One check. `bundled` is the version of the engine inside the app (nil if unknown, then any
    /// valid release counts as newer than it). `force` skips the "is it newer" test (the live test
    /// uses it to install the latest even when the bundled copy is the same).
    @discardableResult
    func checkAndInstall(bundledVersion: LuskoDLEngineVersion?, force: Bool = false) async -> Report {
        let report = await perform(bundledVersion: bundledVersion, force: force)
        store.writeStatus(LuskoDLUpdateStatus(lastCheck: now(), outcome: report.outcome, version: report.version))
        return report
    }

    private func perform(bundledVersion: LuskoDLEngineVersion?, force: Bool) async -> Report {
        let json: Data
        do { json = try await network.latestReleaseJSON() }
        catch { return Report(outcome: .failed(Self.failure(error, default: .network)), version: nil) }

        let release: LuskoDLRelease
        do { release = try LuskoDLRelease.parse(json) }
        catch { return Report(outcome: .failed(.badRelease), version: nil) }

        let installed = [bundledVersion, store.pointer().flatMap { store.isUsable($0) ? $0 : nil }]
            .compactMap { $0 }.max()
        if !force, let installed, release.version <= installed {
            return Report(outcome: .upToDate, version: installed.text)
        }
        return await install(release)
    }

    private func install(_ release: LuskoDLRelease) async -> Report {
        func fail(_ failure: LuskoDLUpdateFailure) -> Report {
            Report(outcome: .failed(failure), version: release.version.text)
        }
        let fm = FileManager.default
        let work = scratchDirectory.appendingPathComponent("lusko-dl-update-\(UUID().uuidString)", isDirectory: true)
        guard (try? fm.createDirectory(at: work, withIntermediateDirectories: true)) != nil else { return fail(.network) }
        defer { try? fm.removeItem(at: work) }

        let zip = work.appendingPathComponent(LuskoDLRelease.zipName)
        let sums = work.appendingPathComponent(LuskoDLRelease.sumsName)
        do {
            for url in [release.sumsURL, release.zipURL] where !LuskoDLUpdateHosts.isAllowedRequest(url) {
                throw LuskoDLUpdateFailure.hostRefused
            }
            try await network.download(release.sumsURL, to: sums)
            try await network.download(release.zipURL, to: zip)
        } catch {
            return fail(Self.failure(error, default: .network))
        }

        // The published checksum, from the sums file, against the archive actually received.
        guard let sumsText = try? String(contentsOf: sums, encoding: .utf8),
              let expected = LuskoDLChecksums.sha256(for: LuskoDLRelease.zipName, in: sumsText) else { return fail(.badRelease) }
        guard let actual = LuskoDLChecksums.sha256(ofFile: zip), actual == expected else { return fail(.checksumMismatch) }

        // Install in place. The directory is only ever USED once it holds the marker, so a crash here
        // leaves something `prune()` removes and `resolve()` ignores.
        let directory = URL(fileURLWithPath: store.directory(for: release.version), isDirectory: true)
        try? fm.removeItem(at: directory)
        func discard(_ failure: LuskoDLUpdateFailure) -> Report {
            try? fm.removeItem(at: directory)
            return fail(failure)
        }
        do { try fm.createDirectory(at: directory, withIntermediateDirectories: true) } catch { return fail(.unpackFailed) }
        do { try await installer.unpack(zip: zip, into: directory) } catch { return discard(.unpackFailed) }
        do { try await installer.prepare(directory: directory) } catch { return discard(.prepareFailed) }
        let executable = directory.appendingPathComponent(LuskoDLEngineStore.executableName)
        guard fm.isExecutableFile(atPath: executable.path) else { return discard(.unpackFailed) }
        guard case .passed = await installer.selfTest(executable: executable, expectedVersion: release.version) else {
            return discard(.selfTestFailed)
        }

        let previous = store.pointer()
        do {
            try store.markUsable(release.version)
            try store.setPointer(release.version)
        } catch {
            restore(previous)
            return discard(.switchFailed)
        }
        // Prove the switch took before trusting it: what the app would run now must be the new engine.
        guard store.resolve(bundled: LuskoDLHelpers(ytdlp: "", ffmpegDirectory: "")).updatedVersion == release.version.text else {
            restore(previous)
            return discard(.switchFailed)
        }
        store.prune()
        return Report(outcome: .installed, version: release.version.text)
    }

    private func restore(_ previous: LuskoDLEngineVersion?) {
        if let previous { try? store.setPointer(previous) } else { store.clearPointer() }
    }

    private static func failure(_ error: Error, default fallback: LuskoDLUpdateFailure) -> LuskoDLUpdateFailure {
        (error as? LuskoDLUpdateFailure) ?? fallback
    }
}

// MARK: - Runtime resolution

/// The engine the queue talks to: resolves the updated-or-bundled engine on EVERY call, so an
/// update takes effect for the next job without a relaunch. If the updated engine will not even
/// launch (`engineMissing`), the pointer is dropped and the call is retried once on the bundled
/// engine, which is the runtime half of the rollback.
struct LuskoDLResolvingEngine: LuskoDLDownloading {
    let store: LuskoDLEngineStore
    let bundled: LuskoDLHelpers
    var make: @Sendable (LuskoDLHelpers) -> any LuskoDLDownloading = { LuskoDLEngine(helpers: $0) }

    func probe(url: URL) async -> LuskoDLProbeOutcome { await probe(url: url, browser: nil) }

    func probe(url: URL, browser: LuskoDLBrowser?) async -> LuskoDLProbeOutcome {
        await probe(url: url, browser: browser, referer: nil)
    }

    func probe(url: URL, browser: LuskoDLBrowser?, referer: String?) async -> LuskoDLProbeOutcome {
        let resolved = store.resolve(bundled: bundled)
        let outcome = await make(resolved.helpers).probe(url: url, browser: browser, referer: referer)
        if resolved.updatedVersion != nil, case .failed(.engineMissing) = outcome {
            store.clearPointer()
            return await make(bundled).probe(url: url, browser: browser, referer: referer)
        }
        return outcome
    }

    func download(url: URL, options: LuskoDLOptions,
                  onSpawn: @escaping @Sendable (Int32) -> Void,
                  onEvent: @escaping @Sendable (LuskoDLLine) -> Void) async -> LuskoDLDownloadOutcome {
        let resolved = store.resolve(bundled: bundled)
        let outcome = await make(resolved.helpers).download(url: url, options: options, onSpawn: onSpawn, onEvent: onEvent)
        if resolved.updatedVersion != nil, case .failed(.engineMissing) = outcome {
            store.clearPointer()
            return await make(bundled).download(url: url, options: options, onSpawn: onSpawn, onEvent: onEvent)
        }
        return outcome
    }
}
