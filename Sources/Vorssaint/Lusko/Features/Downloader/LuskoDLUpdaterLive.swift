// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, D5. The real network, unpack/sign and self-test behind the seams in `LuskoDLUpdater.swift`.
// Foundation only, so the unit-test binary links it and `Tests/LuskoDownloaderUpdaterLiveTests.sh`
// can run the REAL path against GitHub (the app has no other caller of the network for the engine).
//
// SIGNING (spec §4.2 asked for this to be verified, and it was; results in §10 of the spec):
// a downloaded, non-quarantined, ad-hoc-signed yt-dlp tree runs when exec'd from a hardened-runtime
// app as shipped by upstream, because library validation is decided by the CHILD's own signature
// flags and upstream's is ad-hoc without the runtime flag. Nothing here is therefore needed to make
// it launch. The recipe is applied anyway because it makes the tree verify (`codesign --verify
// --deep --strict` fails on upstream's flattened Python.framework) and because it is exactly what the
// bundled engine gets: repair the three framework symlinks, sign inner Mach-O files, sign the
// framework as a bundle, sign yt-dlp_macos LAST with disable-library-validation. The identity is
// ad-hoc (`-`): the app holds no signing identity at run time, and the downloaded tree is never
// notarized. The hardened runtime is NOT requested for ad-hoc (a runtime-flagged child without the
// entitlement cannot load its Python: measured, "different Team IDs").
//
// TEST-LINKED.

import Foundation

// MARK: - Network

struct LuskoDLGitHubNetwork: LuskoDLUpdateNetwork {
    static let maxJSONBytes = 5 * 1024 * 1024
    static let maxDownloadBytes: Int64 = 400 * 1024 * 1024

    /// Cancels any redirect that leaves the allowed hosts; the 3xx response then reads as a refusal.
    private final class PinnedRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var refusedValue = false
        var refused: Bool { lock.lock(); defer { lock.unlock() }; return refusedValue }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            if let url = request.url, LuskoDLUpdateHosts.isAllowedRedirect(url) {
                completionHandler(request)
            } else {
                lock.lock(); refusedValue = true; lock.unlock()
                completionHandler(nil)
            }
        }
    }

    private func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 900
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }

    private func request(_ url: URL, accept: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue("Lusko-Downloader-Updater", forHTTPHeaderField: "User-Agent")
        return request
    }

    func latestReleaseJSON() async throws -> Data {
        let url = LuskoDLUpdateHosts.latestReleaseURL
        guard LuskoDLUpdateHosts.isAllowedRequest(url) else { throw LuskoDLUpdateFailure.hostRefused }
        let redirects = PinnedRedirects()
        let session = session()
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request(url, accept: "application/vnd.github+json"),
                                                      delegate: redirects)
        if redirects.refused { throw LuskoDLUpdateFailure.hostRefused }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, data.count <= Self.maxJSONBytes else {
            throw LuskoDLUpdateFailure.network
        }
        return data
    }

    func download(_ url: URL, to file: URL) async throws {
        guard LuskoDLUpdateHosts.isAllowedRequest(url) else { throw LuskoDLUpdateFailure.hostRefused }
        let redirects = PinnedRedirects()
        let session = session()
        defer { session.finishTasksAndInvalidate() }
        let (temp, response) = try await session.download(for: request(url, accept: "application/octet-stream"),
                                                          delegate: redirects)
        defer { try? FileManager.default.removeItem(at: temp) }
        if redirects.refused { throw LuskoDLUpdateFailure.hostRefused }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw LuskoDLUpdateFailure.network }
        // The final hop must also be an allowed host (a redirect the delegate let through is fine,
        // but the URL we ended on is the authoritative answer).
        if let final = http.url, !LuskoDLUpdateHosts.isAllowedRedirect(final) { throw LuskoDLUpdateFailure.hostRefused }
        let size = (try? FileManager.default.attributesOfItem(atPath: temp.path)[.size] as? Int64) ?? 0
        guard size > 0, size <= Self.maxDownloadBytes else { throw LuskoDLUpdateFailure.network }
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: temp, to: file)
    }
}

// MARK: - Unpack, prepare, self-test

struct LuskoDLEngineInstallerLive: LuskoDLEngineInstaller {
    /// A short, stable public video. The same one the packaging live test downloads.
    var probeURL = "https://www.youtube.com/watch?v=jNQXAC9IVRw"
    var versionTimeout: TimeInterval = 30
    var probeTimeout: TimeInterval = 90
    /// Where the bundled JavaScript runtime is: the downloaded engine uses it for the probe.
    var bundlePath: String = Bundle.main.bundlePath

    private struct StepFailed: Error { let step: String }

    func unpack(zip: URL, into directory: URL) async throws {
        let result = await LuskoDLProcessRunner.run(executable: "/usr/bin/ditto",
                                                    arguments: ["-x", "-k", zip.path, directory.path], timeout: 300)
        guard result.succeeded else { throw StepFailed(step: "ditto") }
    }

    func prepare(directory: URL) async throws {
        // Nothing downloaded through URLSession is quarantined; this covers a file that somehow is.
        _ = await LuskoDLProcessRunner.run(executable: "/usr/bin/xattr",
                                           arguments: ["-dr", "com.apple.quarantine", directory.path], timeout: 60)
        try Self.repairFrameworkSymlinks(in: directory)
        try await Self.sign(directory: directory)
    }

    func selfTest(executable: URL, expectedVersion: LuskoDLEngineVersion) async -> LuskoDLSelfTestResult {
        let environment = LuskoDLProcessRunner.minimalEnvironment()
        let version = await LuskoDLProcessRunner.run(executable: executable.path, arguments: ["--version"],
                                                     environment: environment, captureStdout: true,
                                                     timeout: versionTimeout)
        guard version.succeeded else { return .failed("--version did not run") }
        let printed = String(decoding: version.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard printed == expectedVersion.text else { return .failed("--version printed \(printed)") }

        let probe = await LuskoDLProcessRunner.run(
            executable: executable.path,
            arguments: LuskoDLHelpers.jsRuntimeArguments(bundlePath: bundlePath)
                + ["--ignore-config", "--no-colors", "-J", "--no-playlist", "--no-warnings", "--", probeURL],
            environment: environment, captureStdout: true, timeout: probeTimeout)
        guard probe.succeeded else { return .failed("probe failed") }
        guard let object = try? JSONSerialization.jsonObject(with: probe.stdout) as? [String: Any],
              (object["id"] as? String)?.isEmpty == false else { return .failed("probe returned no video") }
        return .passed
    }

    // MARK: Signing recipe (mirrors Tools/lusko-downloader-helper.sh stage-sign, minus the bundle)

    /// Upstream's zip stores Python.framework's three symlinks (Python, Resources, Versions/Current)
    /// as real copies, which cannot be signed as a bundle. Recreate them. Idempotent.
    static func repairFrameworkSymlinks(in directory: URL) throws {
        let fm = FileManager.default
        let framework = directory.appendingPathComponent("_internal/Python.framework")
        let versions = framework.appendingPathComponent("Versions")
        guard fm.fileExists(atPath: versions.path) else { return }
        let names = ((try? fm.contentsOfDirectory(atPath: versions.path)) ?? []).filter { $0.first?.isNumber == true }.sorted()
        guard let version = names.first,
              fm.fileExists(atPath: versions.appendingPathComponent(version + "/Python").path),
              fm.fileExists(atPath: versions.appendingPathComponent(version + "/Resources").path) else {
            throw StepFailed(step: "Python.framework layout")
        }
        for path in [framework.appendingPathComponent("Python"), framework.appendingPathComponent("Resources"),
                     versions.appendingPathComponent("Current")] {
            try? fm.removeItem(at: path)
        }
        try fm.createSymbolicLink(atPath: versions.appendingPathComponent("Current").path, withDestinationPath: version)
        try fm.createSymbolicLink(atPath: framework.appendingPathComponent("Python").path,
                                  withDestinationPath: "Versions/Current/Python")
        try fm.createSymbolicLink(atPath: framework.appendingPathComponent("Resources").path,
                                  withDestinationPath: "Versions/Current/Resources")
    }

    /// Mach-O magic numbers (thin and fat, both byte orders).
    static func isMachO(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 4), head.count == 4 else { return false }
        let bytes = [UInt8](head)
        let known: [[UInt8]] = [[0xCF, 0xFA, 0xED, 0xFE], [0xCE, 0xFA, 0xED, 0xFE],
                                [0xFE, 0xED, 0xFA, 0xCF], [0xFE, 0xED, 0xFA, 0xCE],
                                [0xCA, 0xFE, 0xBA, 0xBE], [0xBE, 0xBA, 0xFE, 0xCA]]
        return known.contains(bytes)
    }

    /// Mach-O files outside Python.framework and other than the executable itself.
    static func innerMachO(in directory: URL) -> [URL] {
        let fm = FileManager.default
        guard let walker = fm.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else {
            return []
        }
        var found: [URL] = []
        for case let url as URL in walker {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values?.isRegularFile == true, values?.isSymbolicLink != true else { continue }
            if url.path.contains("/Python.framework/") { continue }
            if url.lastPathComponent == LuskoDLEngineStore.executableName,
               url.deletingLastPathComponent().resolvingSymlinksInPath().path == directory.resolvingSymlinksInPath().path { continue }
            if isMachO(url) { found.append(url) }
        }
        return found.sorted { $0.path < $1.path }
    }

    static let entitlements = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict><key>com.apple.security.cs.disable-library-validation</key><true/></dict></plist>
        """

    private static func codesign(_ arguments: [String]) async throws {
        let result = await LuskoDLProcessRunner.run(executable: "/usr/bin/codesign", arguments: arguments, timeout: 120)
        guard result.succeeded else { throw StepFailed(step: "codesign " + (arguments.last ?? "")) }
    }

    static func sign(directory: URL) async throws {
        let base = ["--force", "--strip-disallowed-xattrs", "--sign", "-"]
        for file in innerMachO(in: directory) { try await codesign(base + [file.path]) }                    // 2
        let framework = directory.appendingPathComponent("_internal/Python.framework")
        if FileManager.default.fileExists(atPath: framework.path) { try await codesign(base + [framework.path]) } // 3
        let plist = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-dl-ents-\(UUID().uuidString).plist")
        try entitlements.write(to: plist, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: plist) }
        let main = directory.appendingPathComponent(LuskoDLEngineStore.executableName)
        try await codesign(["--force", "--strip-disallowed-xattrs", "--entitlements", plist.path, "--sign", "-", main.path]) // 4, last
        try await codesign(["--verify", "--deep", "--strict", main.path])
        if FileManager.default.fileExists(atPath: framework.path) {
            try await codesign(["--verify", "--deep", "--strict", framework.path])
        }
    }
}
