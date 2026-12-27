// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Lusko's own update check: the LIVE half (network, Process, SwiftUI). The rules
// it enforces are in Lusko/LuskoUpdateSupport.swift, which is unit-tested; this
// file is NOT compiled into the test binary (Bridge is SwiftUI), so everything
// decidable lives there and this file only wires it up.
//
// What it does: GET the GitHub Releases of the configured repo (the slug lives in
// LuskoUpdateSupport.Config) at launch and every
// 24 hours (switchable, default on), says "Update available: <ver> (build N)"
// when the manifest's build_number is higher than the running CFBundleVersion, and
// on the user's click downloads the zip, verifies it, then offers to install it.
//
// INSTALL: "Install and relaunch" hands a detached shell the verified bundle,
// quits, swaps it over the installed copy, trashes the old one and reopens. A
// failed copy restores the old bundle. "Show in Finder" remains as the manual path.
//
// No telemetry: the only requests that leave are the release list GET and the chosen release's manifest GET (no query string,
// no identifiers, ephemeral session so no cookies or cache). Network failures
// are silent on automatic checks.

import AppKit
import SwiftUI

@MainActor
final class LuskoUpdateService: NSObject, ObservableObject, URLSessionTaskDelegate {
    static let shared = LuskoUpdateService()

    enum State: Equatable {
        case idle
        case checking
        case upToDate(build: Int?)
        case available(LuskoUpdateSupport.Feed)
        case downloading(LuskoUpdateSupport.Feed)
        case ready(LuskoUpdateSupport.Feed, app: URL)
        /// A manual check that could not reach the feed. Never set by an automatic check.
        case unreachable
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var lastChecked: Date?
    /// Whole percent of the zip downloaded so far; nil until the first byte.
    @Published private(set) var downloadPercent: Int?

    private var timer: Timer?
    private var busy = false

    /// Test-only hook, honoured ONLY in the local "Lusko (Developer)" build: a
    /// file path whose contents stand in for the feed response, so the compare
    /// and banner logic can be exercised without publishing anything. It never
    /// widens what may be downloaded: the zip URL inside the feed still has to
    /// pass `LuskoUpdateSupport.validatedDownloadURL`.
    private var feedFileOverride: URL? {
        guard AppInfo.isDeveloperBuild,
              let path = ProcessInfo.processInfo.environment["LUSKO_UPDATE_FEED_FILE"],
              !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path)
    }

    private var runningBuild: Int? {
        LuskoUpdateSupport.runningBuildNumber(infoDictionary: Bundle.main.infoDictionary)
    }

    // MARK: - Scheduling

    /// Called once at launch. The Developer variant never checks on its own.
    func startAutomaticChecks() {
        lastChecked = LuskoUpdateSupport.lastCheck()
        #if LUSKO_NO_RCLONE
        return   // the no-rclone variant never checks for, downloads or installs an update
        #endif
        guard !AppInfo.isDeveloperBuild else { return }
        clearOldDownloads()
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            self?.checkIfDue()
        }
        let timer = Timer(timeInterval: 60 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkIfDue() }
        }
        timer.tolerance = 60 * 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Builds up to 4845 installed an update and left its unpacked copy in Downloads.
    private func clearOldDownloads() {
        guard let build = runningBuild,
              let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return }
        let app = Bundle.main.bundleURL
        let checked = lastChecked
        Task.detached(priority: .utility) {
            LuskoUpdateSupport.clearOldDownloads(in: downloads, runningBuild: build, runningApp: app,
                                                 lastCheck: checked) {
                try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
            }
        }
    }

    private func checkIfDue() {
        guard LuskoUpdateSupport.shouldAutoCheck(enabled: LuskoUpdateSupport.autoCheckEnabled(),
                                                 lastCheck: LuskoUpdateSupport.lastCheck(),
                                                 now: Date()) else { return }
        check(manual: false)
    }

    // MARK: - Check

    func check(manual: Bool) {
        #if LUSKO_NO_RCLONE
        if manual { state = .upToDate(build: runningBuild) }
        return
        #endif
        guard !busy else { return }
        switch state {
        case .downloading, .ready: return   // never replace a verified download with a fresh check
        default: break
        }
        busy = true
        if manual { state = .checking }
        Task {
            let outcome = await fetchFeed()
            busy = false
            switch outcome {
            case .failure:
                // Fail open: an automatic check says nothing at all.
                if manual { state = .unreachable } else if case .checking = state { state = .idle }
            case .success(let feed):
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: LuskoUpdateSupport.lastCheckKey)
                lastChecked = Date()
                if LuskoUpdateSupport.isUpdateAvailable(feedBuild: feed.buildNumber, runningBuild: runningBuild) {
                    state = .available(feed)
                } else {
                    state = .upToDate(build: runningBuild)
                }
            }
        }
    }

    private func fetchFeed() async -> Result<LuskoUpdateSupport.Feed, Error> {
        struct Rejected: Error {}
        do {
            if let file = feedFileOverride {
                // Developer variant only: the file stands in for the manifest, so no release list is involved.
                guard case .success(let feed) = LuskoUpdateSupport.parseFeed(try Data(contentsOf: file)) else { throw Rejected() }
                return .success(feed)
            }
            // 1. the release list: which release, by the user's channel choice (prod only unless they opted in).
            let list = try await fetchData(LuskoUpdateSupport.releasesURL, limit: LuskoUpdateSupport.maxReleasesBytes)
            guard case .success(let choice) = LuskoUpdateSupport.chooseRelease(
                list, includePrereleases: LuskoUpdateSupport.includePrereleases()) else { throw Rejected() }
            // 2. that release's integrity data, which must agree with the list.
            let manifest = try await fetchData(choice.manifestURL, limit: LuskoUpdateSupport.maxFeedBytes)
            switch LuskoUpdateSupport.feed(fromManifest: manifest, choice: choice) {
            case .success(let feed): return .success(feed)
            case .failure: throw Rejected()
            }
        } catch {
            return .failure(error)
        }
    }

    /// One GET, 200 only, ending on a GitHub host, capped at `limit` bytes.
    private func fetchData(_ url: URL, limit: Int) async throws -> Data {
        var request = URLRequest(url: url)
        if url.host == LuskoUpdateSupport.Config.apiHost {
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        }
        request.setValue("Lusko-update-check", forHTTPHeaderField: "User-Agent")
        let (body, response) = try await session().data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              LuskoUpdateSupport.isAllowedRedirect(response.url), body.count <= limit else { throw URLError(.badServerResponse) }
        return body
    }

    /// Ephemeral: no cookies, no disk cache, nothing stored about this app.
    private func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 3600  // a 160 MB zip on a slow link must outlive 10 minutes; the 20 s request timeout still catches a stall
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.httpCookieStorage = nil
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    /// A redirect off GitHub's hosts (or off https) cancels the request.
    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask,
                                willPerformHTTPRedirection response: HTTPURLResponse,
                                newRequest request: URLRequest,
                                completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(LuskoUpdateSupport.isAllowedRedirect(request.url) ? request : nil)
    }

    // MARK: - Download and verify

    func download() {
        #if LUSKO_NO_RCLONE
        return
        #endif
        guard !busy, case .available(let feed) = state else { return }
        busy = true
        downloadPercent = nil
        state = .downloading(feed)
        Task {
            let result = await downloadAndVerify(feed)
            busy = false
            switch result {
            case .success(let app): state = .ready(feed, app: app)
            case .failure(let failure): state = .failed(failure.message)
            }
        }
    }

    struct Failure: Error { let message: String }

    // MARK: - Update button (panel footer)

    /// Short label for the footer button while it works; nil when idle.
    var buttonProgress: String? {
        switch state {
        case .checking: return "Checking…"
        case .downloading: return LuskoUpdateSupport.updatingLabel(percent: downloadPercent)
        default: return nil
        }
    }

    /// The panel's Update button: check, and if a newer build exists download,
    /// verify (same gates as the Settings path) and install and relaunch with no
    /// second click. Up to date or an unreachable feed gets an alert. Only this
    /// click auto-installs; the daily check still just offers.
    func updateNow() {
        #if LUSKO_NO_RCLONE
        return
        #endif
        guard !busy else { return }
        busy = true
        state = .checking
        Task {
            let outcome = await fetchFeed()
            var feed: LuskoUpdateSupport.Feed?
            if case .success(let value) = outcome {
                feed = value
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: LuskoUpdateSupport.lastCheckKey)
                lastChecked = Date()
            }
            switch LuskoUpdateSupport.clickAction(feedBuild: feed?.buildNumber, runningBuild: runningBuild) {
            case .checkFailed:
                busy = false
                state = .unreachable
                Self.alert("Couldn't check for updates",
                           "Lusko couldn't reach the update server or read its answer. Check your connection and try again.")
            case .upToDate:
                busy = false
                state = .upToDate(build: runningBuild)
                let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
                Self.alert("Lusko is up to date", LuskoUpdateSupport.upToDateMessage(version: version, build: runningBuild))
            case .installNewer:
                guard let feed else { busy = false; return }
                downloadPercent = nil
                state = .downloading(feed)
                let result = await downloadAndVerify(feed)
                busy = false
                switch result {
                case .success(let app):
                    state = .ready(feed, app: app)
                    installAndRelaunch()
                    if case .failed(let message) = state {
                        Self.alert("Update could not be installed", message + " The current Lusko is unchanged.")
                    }
                case .failure(let failure):
                    state = .failed(failure.message)
                    Self.alert("Update failed", failure.message + " The current Lusko is unchanged.")
                }
            }
        }
    }

    private static func alert(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    /// Downloads the zip, publishing whole-percent progress. The total is the feed's
    /// size (verified against the file afterwards), so progress works even without a
    /// Content-Length. The file is moved out of URLSession's temporary spot inside
    /// the completion handler, which deletes it on return.
    private func fetchZip(_ url: URL, expectedSize: Int64) async throws -> (URL, URLResponse) {
        let urlSession = session()
        defer { urlSession.finishTasksAndInvalidate() }
        var observation: NSKeyValueObservation?
        defer { observation?.invalidate() }
        return try await withCheckedThrowingContinuation { continuation in
            let task = urlSession.downloadTask(with: url) { location, response, error in
                guard let location, let response else {
                    continuation.resume(throwing: error ?? URLError(.unknown))
                    return
                }
                let kept = FileManager.default.temporaryDirectory
                    .appendingPathComponent("lusko-update-\(UUID().uuidString).zip")
                do {
                    try FileManager.default.moveItem(at: location, to: kept)
                    continuation.resume(returning: (kept, response))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
            // Bytes, not task.progress: that Progress counts 0...100 units, not bytes (a live download only
            // reported 5 then 100), which froze the label at 0% and never tripped the size cap.
            observation = task.observe(\.countOfBytesReceived, options: [.new]) { [weak self] task, _ in
                let received = task.countOfBytesReceived
                // The feed's size bounds the transfer: a server sending more than promised is cut off now,
                // not after an hour of writing to disk (the size check afterwards rejects the file anyway).
                if received > expectedSize { task.cancel(); return }
                let percent = LuskoUpdateSupport.progressPercent(received: received, total: expectedSize)
                Task { @MainActor in
                    guard let self, self.downloadPercent != percent else { return }
                    self.downloadPercent = percent
                }
            }
            task.resume()
        }
    }

    private func downloadAndVerify(_ feed: LuskoUpdateSupport.Feed) async -> Result<URL, Failure> {
        // Re-validate here: the Feed value is only ever built by parseFeed, but
        // the gate is cheap and this is the one place bytes are fetched.
        guard let url = LuskoUpdateSupport.validatedDownloadURL(feed.url.absoluteString) else {
            return .failure(Failure(message: "The update address is not on an allowed Lusko host. Nothing was downloaded."))
        }
        let temporary: URL
        do {
            let (location, response) = try await fetchZip(url, expectedSize: feed.size)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  LuskoUpdateSupport.isAllowedRedirect(response.url) else {
                try? FileManager.default.removeItem(at: location)
                return .failure(Failure(message: "The download did not complete. Nothing was installed."))
            }
            temporary = location
        } catch {
            return .failure(Failure(message: "The download did not complete. Nothing was installed."))
        }
        defer { try? FileManager.default.removeItem(at: temporary) }

        if let problem = LuskoUpdateSupport.verifyDownload(at: temporary, against: feed) {
            switch problem {
            case .sizeMismatch: return .failure(Failure(message: "The download is not the size the feed promised. It was discarded."))
            case .hashMismatch: return .failure(Failure(message: "The download does not match its SHA-256. It was discarded."))
            case .unreadable: return .failure(Failure(message: "The download could not be read. It was discarded."))
            }
        }

        let folderName = "Lusko-\(feed.version)-build-\(feed.buildNumber)"
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
        guard LuskoUpdateSupport.isDownloadFolderName(folderName) else {
            return .failure(Failure(message: "The update's version is not one Lusko can use."))
        }
        let folder = downloads.appendingPathComponent(folderName)
        let app = folder.appendingPathComponent("Lusko.app")
        return await Task.detached(priority: .userInitiated) { () -> Result<URL, Failure> in
            try? FileManager.default.removeItem(at: folder)
            do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
            catch { return .failure(Failure(message: "Could not create \(folder.path).")) }

            func discard(_ message: String) -> Result<URL, Failure> {
                try? FileManager.default.removeItem(at: folder)
                return .failure(Failure(message: message))
            }
            guard Self.run("/usr/bin/ditto", ["-x", "-k", temporary.path, folder.path]).status == 0 else {
                return discard("The zip could not be unpacked. It was discarded.")
            }
            let contents = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            guard contents == ["Lusko.app"] else {
                return discard("The zip does not contain just Lusko.app. It was discarded.")
            }
            let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any]
            guard LuskoUpdateSupport.bundleMatches(infoDictionary: info, feed: feed) else {
                return discard("The app inside is not the Lusko build the feed described. It was discarded.")
            }
            guard Self.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path]).status == 0 else {
                return discard("The app's signature is not valid. It was discarded.")
            }
            let details = Self.run("/usr/bin/codesign", ["-dv", "--verbose=4", app.path])
            guard LuskoUpdateSupport.teamIDMatches(codesignOutput: details.output) else {
                return discard("The app is not signed by Lusko's developer. It was discarded.")
            }
            guard Self.run("/usr/sbin/spctl", ["--assess", "--type", "execute", app.path]).status == 0 else {
                return discard("macOS Gatekeeper does not accept the app. It was discarded.")
            }
            guard Self.run(LuskoUpdateSupport.notarizationTool,
                           LuskoUpdateSupport.notarizationArguments(appPath: app.path)).status == 0 else {
                return discard("The app is not notarized by Apple. It was discarded.")
            }
            return .success(app)
        }.value
    }

    /// stdout and stderr together (codesign -dv writes to stderr).
    nonisolated private static func run(_ tool: String, _ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return (-1, "") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    func reveal() {
        guard case .ready(_, let app) = state else { return }
        NSWorkspace.shared.activateFileViewerSelecting([app])
    }

    /// Quit, swap the verified bundle over the installed one, trash the old
    /// copy, relaunch. A detached shell does the swap because this process has
    /// to be gone first. If the copy fails the old bundle is put back and
    /// relaunched, so a failed update never leaves Lusko missing.
    func installAndRelaunch() {
        #if LUSKO_NO_RCLONE
        return
        #endif
        guard case .ready(_, let newApp) = state else { return }
        let installed = Bundle.main.bundleURL
        guard installed.pathExtension == "app", installed.path != newApp.path,
              FileManager.default.isWritableFile(atPath: installed.deletingLastPathComponent().path) else {
            state = .failed("Lusko can't replace itself where it is running. Use Show in Finder and drag it over the installed copy.")
            return
        }
        let script = """
        pid="$1"; new="$2"; old="$3"
        n=0; while kill -0 "$pid" 2>/dev/null && [ $n -lt 200 ]; do sleep 0.1; n=$((n+1)); done
        kill -0 "$pid" 2>/dev/null && exit 1
        trash="$HOME/.Trash/Lusko-replaced-$(date +%Y%m%d-%H%M%S).app"
        mv "$old" "$trash" || { open "$old"; exit 1; }
        if /usr/bin/ditto "$new" "$old"; then
            open "$old"
            # The unpacked download has done its job. $4 is set only for a folder the updater may delete.
            [ -n "$4" ] && [ ! -L "$4" ] && rm -rf "$4"
        else
            rm -rf "$old"; mv "$trash" "$old"; open "$old"
        fi
        """
        let unpacked = newApp.deletingLastPathComponent()
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        let spent = downloads.map { LuskoUpdateSupport.isRemovableDownload(unpacked, downloads: $0) } == true
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/nohup")
        process.arguments = ["/bin/sh", "-c", script, "lusko-update",
                             String(ProcessInfo.processInfo.processIdentifier), newApp.path, installed.path,
                             spent ? unpacked.path : ""]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch {
            state = .failed("Couldn't start the installer: \(error.localizedDescription)")
            return
        }
        NSApp.terminate(nil)
    }
}

// MARK: - Settings (About page)

struct LuskoUpdatesView: View {
    @ObservedObject private var updater = LuskoUpdateService.shared
    @AppStorage(LuskoUpdateSupport.autoCheckKey) private var autoCheck = true
    @AppStorage(LuskoUpdateSupport.includePrereleasesKey) private var includePrereleases = false

    var body: some View {
        Section("Updates") {
            Toggle("Check for updates automatically", isOn: $autoCheck)
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Include pre-release builds", isOn: $includePrereleases)
                    .onChange(of: includePrereleases) { _, _ in updater.check(manual: true) }
                Text("Also offer test builds from the same GitHub project before they are released to everyone. Off by default.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            statusRow

            HStack {
                Button("Check for updates") { updater.check(manual: true) }
                    .disabled(isBusy)
                if case .available = updater.state {
                    Button("Download update") { updater.download() }
                        .buttonStyle(.luskoProminent)
                }
                if case .ready = updater.state {
                    Button("Install and relaunch") { updater.installAndRelaunch() }
                        .buttonStyle(.luskoProminent)
                    Button("Show in Finder") { updater.reveal() }
                }
            }

            if let last = updater.lastChecked {
                Text("Last checked \(Self.format(last))")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    @ViewBuilder
    private var statusRow: some View {
        switch updater.state {
        case .idle:
            EmptyView()
        case .checking:
            row("Checking for updates…", system: "arrow.triangle.2.circlepath", tint: .secondary)
        case .upToDate(let build):
            row(build.map { "Lusko is up to date (build \($0))" } ?? "Lusko is up to date",
                system: "checkmark.circle.fill", tint: .green)
        case .available(let feed):
            row(LuskoUpdateSupport.availableText(feed), system: "arrow.down.circle.fill", tint: .accentColor)
        case .downloading:
            row(LuskoUpdateSupport.downloadingRowText(percent: updater.downloadPercent), system: "arrow.down.circle", tint: .secondary)
        case .ready(let feed, _):
            VStack(alignment: .leading, spacing: 4) {
                row("Lusko \(feed.version) (build \(feed.buildNumber)) downloaded and verified",
                    system: "checkmark.seal.fill", tint: .green)
                Text("Install and relaunch quits Lusko, replaces it with the new version, moves the old copy to the Trash and reopens.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .unreachable:
            row("Couldn't reach the update server. Try again later.", system: "wifi.slash", tint: .secondary)
        case .failed(let message):
            row(message, system: "exclamationmark.triangle.fill", tint: .orange)
        }
    }

    private func row(_ text: String, system: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: system).foregroundStyle(tint)
            Text(text).font(.callout)
            Spacer()
        }
    }

    private var isBusy: Bool {
        switch updater.state {
        case .checking, .downloading: return true
        default: return false
        }
    }

    private static func format(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .short
        return f.string(from: date)
    }
}
