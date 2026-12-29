// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Lusko's own "update available" check: the PURE half. TEST-LINKED: Foundation
// and CryptoKit only, no UI, no network, no Process. The live half is
// Lusko/Bridge/LuskoUpdater.swift.
//
// Why this exists instead of reusing upstream's UpdateService: that service
// installs upstream's notarized DMG, which on this fork is an uninstall, so
// LuskoBuild.selfUpdateDisabled switches it off. This is a separate, smaller
// path whose only source is the GitHub Releases of ONE repository
// (Config.defaultRepo), read through api.github.com.
//
// WHICH RELEASE. Public users see only non-prerelease, non-draft releases. A
// setting ("Include pre-release builds", off by default) also admits
// prereleases from the same repo; the newest build of either wins. A release
// is tagged `build-<CFBundleVersion>` and carries exactly one Lusko zip plus a
// `lusko-feed.json` asset (the integrity data, written by
// Tools/lusko-publish-github.sh). Both URLs must be github.com release assets
// of that tag in that repo, and the manifest must agree with the API about the
// build, the zip URL and the zip size.
//
// SAFETY MODEL. Every rule below fails CLOSED: anything unexpected means "no
// update", never "try anyway".
//   - the repo is fixed at build time (Config.defaultRepo; forks may set
//     Info.plist LuskoUpdateRepo, see CONTRIBUTING.md);
//   - the zip URL must be https, host exactly github.com, under
//     /<owner>/<repo>/releases/download/, a .zip, no credentials, no port, no
//     query; redirects may only land on GitHub's own hosts, over https;
//   - the zip's SHA-256 AND byte size must match the manifest;
//   - (live half) the unzipped app must be signed by Team ID ZRXRQEURGW, pass
//     spctl and carry a stapled ticket, and its own CFBundleVersion must equal
//     the manifest's build_number.
// The hash and the zip come from the same origin, so the hash catches a
// corrupt or swapped download; the Team ID, notarization and bundle checks are
// what stop a forged release. Ordering is by `build_number` only, a monotonic
// integer stamped by build.sh (`git rev-list --count HEAD`) into
// CFBundleVersion. The marketing version is display text and never compared.

import CryptoKit
import Foundation

enum LuskoUpdateSupport {

    // MARK: - Constants

    /// Where updates come from. Defaults are Lusko's own; a fork overrides them
    /// at build time through Info.plist (`LuskoUpdateRepo`, `LuskoUpdateTeamID`).
    /// Anything invalid falls back to the default, so a typo can never loosen
    /// the checks. THE one place the repo slug lives.
    struct Config: Equatable {
        /// `owner/name` of the GitHub repository whose releases are read.
        var repo: String
        /// Hosts a release asset may be named on: github.com only. Exact match.
        var allowedDownloadHosts: Set<String>
        /// `/<owner>/<name>/releases/download/`
        var allowedPathPrefix: String
        var teamID: String

        static let defaultRepo = "Solar-io/lusko"
        static let defaultTeamID = "ZRXRQEURGW"
        static let apiHost = "api.github.com"
        /// Where github.com's asset downloads may redirect to (and the API, for a renamed repo). https only.
        static let redirectHosts: Set<String> = [
            "github.com", apiHost, "objects.githubusercontent.com",
            "release-assets.githubusercontent.com", "github-releases.githubusercontent.com",
        ]

        /// The release list the app reads (newest first, one page).
        var releasesURL: URL { URL(string: "https://\(Config.apiHost)/repos/\(repo)/releases?per_page=30")! }

        init(repo: String, teamID: String) {
            self.repo = repo
            self.teamID = teamID
            allowedDownloadHosts = ["github.com"]
            allowedPathPrefix = "/\(repo)/releases/download/"
        }

        static func isValidRepo(_ text: String) -> Bool {
            let parts = text.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 2 else { return false }
            func ok(_ part: Substring, max: Int, extra: String) -> Bool {
                guard !part.isEmpty, part.count <= max, part != ".", part != "..",
                      !part.hasPrefix("-") else { return false }
                return part.utf8.allSatisfy {
                    ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x41 && $0 <= 0x5A) || ($0 >= 0x61 && $0 <= 0x7A)
                        || extra.utf8.contains($0)
                }
            }
            return ok(parts[0], max: 39, extra: "-") && ok(parts[1], max: 100, extra: "-_.")
        }

        static func resolve(info: [String: Any]?) -> Config {
            func value(_ key: String) -> String? {
                let text = (info?[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                return (text?.isEmpty ?? true) ? nil : text
            }
            var repo = defaultRepo
            if let text = value("LuskoUpdateRepo"), isValidRepo(text) { repo = text }
            var team = defaultTeamID
            if let text = value("LuskoUpdateTeamID"), text.count == 10,
               text.utf8.allSatisfy({ ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x41 && $0 <= 0x5A) }) {
                team = text
            }
            return Config(repo: repo, teamID: team)
        }

        static let current = resolve(info: Bundle.main.infoDictionary)
    }

    static var releasesURL: URL { Config.current.releasesURL }
    static var allowedDownloadHosts: Set<String> { Config.current.allowedDownloadHosts }
    static var allowedPathPrefix: String { Config.current.allowedPathPrefix }
    static let expectedBundleID = "cloud.noet.lusko"

    /// Whether `folder` is an unpacked update the updater may delete: a real folder (not a link), directly inside
    /// Downloads, named by a version and build that hold nothing but plain characters.
    static func isDownloadFolderName(_ name: String) -> Bool {
        name.range(of: #"\ALusko-[0-9A-Za-z.+_]+-build-[0-9]+\z"#, options: .regularExpression) != nil
    }

    static func isRemovableDownload(_ folder: URL, downloads: URL, fileManager: FileManager = .default) -> Bool {
        isDownloadFolderName(folder.lastPathComponent)
            && folder.deletingLastPathComponent().standardizedFileURL.path == downloads.standardizedFileURL.path
            && (try? fileManager.attributesOfItem(atPath: folder.path))?[.type] as? FileAttributeType == .typeDirectory
    }

    /// Set once the leftovers of older updaters have been looked for. Machine state, not registered.
    static let oldDownloadsClearedKey = "mixer.update.clearedOldDownloads"

    /// The unpacked updates that updaters up to build 4845 left in Downloads: `Lusko-<version>-build-<n>` holding
    /// nothing but the Lusko.app of exactly that version and build, no newer than the app now running (a newer one is
    /// a download not installed yet). Anything a person added to or changed in such a folder keeps it.
    static func staleDownloadFolders(in downloads: URL, runningBuild: Int, runningApp: URL,
                                     fileManager: FileManager = .default) throws -> [URL] {
        let running = runningApp.resolvingSymlinksInPath().path + "/"
        return try fileManager.contentsOfDirectory(atPath: downloads.path).sorted().compactMap { name throws -> URL? in
            let folder = downloads.appendingPathComponent(name, isDirectory: true)
            let app = folder.appendingPathComponent("Lusko.app")
            guard isRemovableDownload(folder, downloads: downloads, fileManager: fileManager),
                  !running.hasPrefix(folder.resolvingSymlinksInPath().path + "/") else { return nil }
            // An updater folder that cannot be opened has not been looked at, so this throws.
            let contents = try fileManager.contentsOfDirectory(atPath: folder.path)
            guard contents.filter({ $0 != ".DS_Store" }) == ["Lusko.app"],
                  (try? fileManager.attributesOfItem(atPath: app.path))?[.type] as? FileAttributeType == .typeDirectory,
                  let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
                    as? [String: Any],
                  info["CFBundleIdentifier"] as? String == expectedBundleID,
                  let version = info["CFBundleShortVersionString"] as? String,
                  let build = runningBuildNumber(infoDictionary: info), build <= runningBuild,
                  name == "Lusko-\(version)-build-\(build)" else { return nil }
            return folder
        }
    }

    /// Once per Mac: moves those folders to the Trash. A Mac that never checked for an update never downloaded one,
    /// so Downloads is not read there (reading it can raise macOS's folder permission question). `lastCheck` is the
    /// value from before this launch's own check. It is done only once Downloads was read and every such folder moved;
    /// otherwise the next launch tries again, silently: macOS asks once and then keeps refusing without asking.
    static func clearOldDownloads(in downloads: URL, runningBuild: Int, runningApp: URL, lastCheck: Date?,
                                  defaults: UserDefaults = .standard, fileManager: FileManager = .default,
                                  trash: (URL) throws -> Void) {
        guard !defaults.bool(forKey: oldDownloadsClearedKey) else { return }
        if lastCheck != nil {
            guard let folders = try? staleDownloadFolders(in: downloads, runningBuild: runningBuild,
                                                          runningApp: runningApp, fileManager: fileManager)
            else { return }
            var allMoved = true
            for folder in folders {
                do { try trash(folder) } catch { allMoved = false }
            }
            guard allMoved else { return }
        }
        defaults.set(true, forKey: oldDownloadsClearedKey)
    }

    static var expectedTeamID: String { Config.current.teamID }
    /// The feed is a few hundred bytes; anything bigger is not our feed.
    static let maxFeedBytes = 64 * 1024
    /// A Lusko zip is tens of MB. A feed claiming more than this is refused
    /// before a single byte is downloaded.
    static let maxZipBytes: Int64 = 2 * 1024 * 1024 * 1024
    static let checkInterval: TimeInterval = 6 * 60 * 60

    // MARK: - Settings keys (registered defaults, so they travel in SettingsBackup)

    static let autoCheckKey = "mixer.update.autoCheck"
    static let includePrereleasesKey = "mixer.update.includePrereleases"
    static let lastCheckKey = "mixer.update.lastCheck"

    /// Only the switch is registered (and so exported by SettingsBackup).
    /// `lastCheckKey` (Double, seconds since 1970) is machine state, not a
    /// preference, and stays out of backups on purpose.
    static let registered: [String: Any] = [
        autoCheckKey: true,
    ]

    static func autoCheckEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: autoCheckKey) as? Bool ?? true
    }

    /// Off unless the user turned it on. Anything but a saved `true` is off, so a
    /// public install can never drift onto pre-release builds.
    static func includePrereleases(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: includePrereleasesKey) as? Bool == true
    }

    static func lastCheck(defaults: UserDefaults = .standard) -> Date? {
        guard let seconds = defaults.object(forKey: lastCheckKey) as? Double,
              seconds.isFinite, seconds > 0 else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    // MARK: - Feed

    struct Feed: Equatable {
        let version: String
        /// git short sha the zip was built from; display only.
        let build: String
        let buildNumber: Int
        let sha256: String   // lowercase hex, 64 chars
        let size: Int64
        let url: URL
        let released: String?
        /// True when the release is a GitHub pre-release (only offered when the user opted in).
        var isPrerelease = false
    }

    enum FeedError: Error, Equatable {
        case tooLarge
        case notJSONObject
        case missing(String)
        case invalid(String)
    }

    static func parseFeed(_ data: Data) -> Result<Feed, FeedError> {
        guard data.count <= maxFeedBytes else { return .failure(.tooLarge) }
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let json = object as? [String: Any] else { return .failure(.notJSONObject) }

        guard let version = json["version"] else { return .failure(.missing("version")) }
        guard let version = version as? String, isPlainToken(version, maxLength: 64) else {
            return .failure(.invalid("version"))
        }
        // `build` is the sha7. Display only, but it is shown to the user.
        guard let build = json["build"] else { return .failure(.missing("build")) }
        guard let build = build as? String, isPlainToken(build, maxLength: 64) else {
            return .failure(.invalid("build"))
        }

        guard let rawNumber = json["build_number"] else { return .failure(.missing("build_number")) }
        guard let buildNumber = strictInt(rawNumber), buildNumber > 0 else {
            return .failure(.invalid("build_number"))
        }

        guard let rawSha = json["sha256"] else { return .failure(.missing("sha256")) }
        guard let sha = rawSha as? String, let normalized = normalizedSHA256(sha) else {
            return .failure(.invalid("sha256"))
        }

        guard let rawSize = json["size"] else { return .failure(.missing("size")) }
        guard let size = strictInt(rawSize), size > 0, Int64(size) <= maxZipBytes else {
            return .failure(.invalid("size"))
        }

        guard let rawURL = json["url"] else { return .failure(.missing("url")) }
        guard let urlText = rawURL as? String, let url = validatedDownloadURL(urlText) else {
            return .failure(.invalid("url"))
        }

        var released: String?
        if let rawReleased = json["released"] {
            guard let text = rawReleased as? String, text.count <= 40 else {
                return .failure(.invalid("released"))
            }
            released = text
        }

        return .success(Feed(version: version, build: build, buildNumber: buildNumber,
                             sha256: normalized, size: Int64(size), url: url,
                             released: released))
    }

    /// Letters, digits and `. _ + -` only: it is shown in the UI, so no
    /// control characters, no spaces, no markup.
    static func isPlainToken(_ text: String, maxLength: Int) -> Bool {
        guard !text.isEmpty, text.count <= maxLength else { return false }
        return text.unicodeScalars.allSatisfy {
            ($0.value < 128) && (CharacterSet.alphanumerics.contains($0) || "._+-".unicodeScalars.contains($0))
        }
    }

    /// JSON numbers only, whole, and not a Bool (NSNumber bridges `true` to 1).
    static func strictInt(_ value: Any) -> Int? {
        guard let number = value as? NSNumber else { return nil }
        if CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
        let double = number.doubleValue
        guard double.isFinite, double == double.rounded(),
              abs(double) < 9_007_199_254_740_992 else { return nil }
        return Int(double)
    }

    static func normalizedSHA256(_ text: String) -> String? {
        guard text.utf8.count == 64 else { return nil }
        let lower = text.lowercased()
        guard lower.utf8.allSatisfy({ ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }) else {
            return nil
        }
        return lower
    }

    /// The single gate for any release-asset URL the app will download from.
    /// https only, host exactly `github.com` (no subdomains, no look-alikes, no
    /// userinfo, no port), a file with `suffix` under
    /// `/<owner>/<repo>/releases/download/`, with no dot-segments or query.
    static func validatedDownloadURL(_ text: String, suffix: String = ".zip", config: Config = .current) -> URL? {
        guard let components = URLComponents(string: text),
              components.scheme == "https",
              config.allowedDownloadHosts.contains(components.host ?? ""),
              components.user == nil, components.password == nil,
              components.port == nil,
              components.query == nil, components.fragment == nil
        else { return nil }
        let path = components.path
        guard path.hasPrefix(config.allowedPathPrefix), path.hasSuffix(suffix),
              path.count > config.allowedPathPrefix.count + suffix.count,
              !path.contains(".."), !path.contains("//"), !path.contains("%")
        else { return nil }
        return components.url
    }

    /// Where a request for the release list, a manifest or a zip may end up after
    /// redirects: GitHub's own hosts, over https, no credentials, no port.
    static func isAllowedRedirect(_ url: URL?, config: Config = .current) -> Bool {
        guard let url, let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        let host = components.host ?? ""
        return components.scheme == "https"
            && (config.allowedDownloadHosts.contains(host) || Config.redirectHosts.contains(host))
            && components.user == nil && components.password == nil && components.port == nil
    }

    // MARK: - Release selection (GitHub API JSON)

    /// What the release list says about the one release worth fetching a manifest for.
    struct ReleaseChoice: Equatable {
        let tag: String
        let buildNumber: Int
        let isPrerelease: Bool
        let manifestURL: URL
        let zipURL: URL
        let zipSize: Int64
    }

    enum ReleaseError: Error, Equatable {
        case tooLarge
        case notJSONArray
        case noEligibleRelease
    }

    /// Name of the integrity-data asset on every release.
    static let manifestAssetName = "lusko-feed.json"
    /// The release list (30 releases with notes) is far below this.
    static let maxReleasesBytes = 4 * 1024 * 1024

    /// `build-<CFBundleVersion>`; the number is the ordering key.
    static func buildNumber(fromTag tag: String) -> Int? {
        guard tag.hasPrefix("build-") else { return nil }
        let digits = tag.dropFirst("build-".count)
        guard !digits.isEmpty, digits.count <= 9, digits.first != "0",
              digits.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }) else { return nil }
        return Int(digits)
    }

    /// Picks the release to offer from `GET /repos/<repo>/releases`. Drafts never;
    /// pre-releases only when `includePrereleases`; the highest build tag wins (not
    /// list order). A release that is malformed in any way (odd tag, no manifest,
    /// zero or several zips, an asset URL off the repo or the tag, an asset not yet
    /// fully uploaded) is skipped, never half-trusted.
    static func chooseRelease(_ data: Data, includePrereleases: Bool,
                              config: Config = .current) -> Result<ReleaseChoice, ReleaseError> {
        guard data.count <= maxReleasesBytes else { return .failure(.tooLarge) }
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let releases = object as? [Any] else { return .failure(.notJSONArray) }
        var best: ReleaseChoice?
        for case let release as [String: Any] in releases {
            guard let draft = release["draft"] as? Bool, !draft,
                  let prerelease = release["prerelease"] as? Bool,
                  includePrereleases || !prerelease,
                  let tag = release["tag_name"] as? String, let number = buildNumber(fromTag: tag),
                  let assets = release["assets"] as? [Any] else { continue }
            let folder = config.allowedPathPrefix + tag + "/"
            var manifest: URL?
            var zips: [(URL, Int64)] = []
            var broken = false
            for case let asset as [String: Any] in assets {
                guard let name = asset["name"] as? String else { continue }
                let isManifest = name == manifestAssetName
                guard isManifest || name.hasSuffix(".zip") else { continue }
                guard asset["state"] as? String == "uploaded",
                      let text = asset["browser_download_url"] as? String,
                      let url = validatedDownloadURL(text, suffix: isManifest ? ".json" : ".zip", config: config),
                      url.path == folder + name else { broken = true; continue }
                if isManifest {
                    if manifest != nil { broken = true }
                    manifest = url
                } else {
                    guard let size = strictInt(asset["size"] as Any), size > 0,
                          Int64(size) <= maxZipBytes else { broken = true; continue }
                    zips.append((url, Int64(size)))
                }
            }
            guard !broken, let manifest, zips.count == 1 else { continue }
            if let current = best, current.buildNumber >= number { continue }
            best = ReleaseChoice(tag: tag, buildNumber: number, isPrerelease: prerelease,
                                 manifestURL: manifest, zipURL: zips[0].0, zipSize: zips[0].1)
        }
        guard let best else { return .failure(.noEligibleRelease) }
        return .success(best)
    }

    /// The manifest is only trusted when it agrees with the release list on the
    /// build, the zip's address and the zip's size, on top of every `parseFeed` rule.
    static func feed(fromManifest data: Data, choice: ReleaseChoice) -> Result<Feed, FeedError> {
        switch parseFeed(data) {
        case .failure(let error):
            return .failure(error)
        case .success(var feed):
            guard feed.buildNumber == choice.buildNumber else { return .failure(.invalid("build_number")) }
            guard feed.url == choice.zipURL else { return .failure(.invalid("url")) }
            guard feed.size == choice.zipSize else { return .failure(.invalid("size")) }
            feed.isPrerelease = choice.isPrerelease
            return .success(feed)
        }
    }

    // MARK: - Ordering

    /// Offered only when the feed's build is strictly greater than the running
    /// one. A nil running build (a bare binary with no bundle) never offers:
    /// without a number to order by, "newer" cannot be established.
    static func isUpdateAvailable(feedBuild: Int, runningBuild: Int?) -> Bool {
        guard let runningBuild, runningBuild > 0 else { return false }
        return feedBuild > runningBuild
    }

    /// What the panel's Update button does with a feed answer. `feedBuild` is nil
    /// when the check itself failed (offline, bad feed). Only a strictly newer
    /// build installs; same and older are both "up to date".
    enum ClickAction: Equatable {
        case installNewer
        /// Newer, but a build the user went back from.
        case askFirst
        case upToDate
        case checkFailed
    }

    static func clickAction(feedBuild: Int?, runningBuild: Int?, leftBuild: Int = 0) -> ClickAction {
        guard let feedBuild else { return .checkFailed }
        guard isUpdateAvailable(feedBuild: feedBuild, runningBuild: runningBuild) else { return .upToDate }
        return feedBuild <= leftBuild ? .askFirst : .installNewer
    }

    /// The build the user went back from. Machine state, not registered and not in a settings export.
    static let leftBuildKey = "lusko.update.leftBuild"

    static func leftBuild(defaults: UserDefaults = .standard) -> Int { defaults.integer(forKey: leftBuildKey) }

    /// Whether a check shows a newer build: asked for by hand always; on its own only above the build left behind.
    static func offers(feedBuild: Int, manual: Bool, leftBuild: Int) -> Bool { manual || feedBuild > leftBuild }

    /// Body of the "Lusko is up to date" dialog.
    static func upToDateMessage(version: String, build: Int?) -> String {
        guard let build else { return "Version \(version)" }
        return "Version \(version) (build \(build))"
    }

    static func runningBuildNumber(infoDictionary: [String: Any]?) -> Int? {
        guard let text = infoDictionary?["CFBundleVersion"] as? String,
              !text.isEmpty, text.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }),
              let value = Int(text), value > 0 else { return nil }
        return value
    }

    // MARK: - Notification

    /// Builds already announced by a notification. Machine state, not registered and not in a settings export.
    static let notifiedBuildsKey = "lusko.update.notifiedBuilds"

    /// Whether to post the notification for `feedBuild` now, recording it when the answer is yes: only for an
    /// automatic check, with the switch on, for a build that check offers, once per build number.
    static func claimNotice(feedBuild: Int, runningBuild: Int?, manual: Bool,
                            defaults: UserDefaults = .standard) -> Bool {
        let notified = defaults.array(forKey: notifiedBuildsKey) as? [Int] ?? []
        guard !manual, autoCheckEnabled(defaults: defaults),
              isUpdateAvailable(feedBuild: feedBuild, runningBuild: runningBuild),
              offers(feedBuild: feedBuild, manual: manual, leftBuild: leftBuild(defaults: defaults)),
              !notified.contains(feedBuild) else { return false }
        defaults.set(notified + [feedBuild], forKey: notifiedBuildsKey)
        return true
    }

    static func noticeText(_ feed: Feed, language: AppLanguage) -> (title: String, body: String) {
        let name = "Lusko \(feed.version) (build \(feed.buildNumber))"
        if language == .de {
            return ("\(name) ist verfügbar",
                    feed.isPrerelease ? "Vorabversion. Zum Aktualisieren klicken." : "Zum Aktualisieren klicken.")
        }
        return ("\(name) is available", feed.isPrerelease ? "Pre-release build. Click to update." : "Click to update.")
    }

    // MARK: - Cadence

    /// At launch and then every 6 hours, only if the user has not turned it off.
    static func shouldAutoCheck(enabled: Bool, lastCheck: Date?, now: Date) -> Bool {
        guard enabled else { return false }
        guard let lastCheck else { return true }
        let elapsed = now.timeIntervalSince(lastCheck)
        // A clock moved backwards (elapsed < 0) checks again rather than waiting.
        return elapsed < 0 || elapsed >= checkInterval
    }

    // MARK: - Download verification

    enum DownloadError: Error, Equatable {
        case unreadable
        case sizeMismatch(expected: Int64, actual: Int64)
        case hashMismatch
    }

    /// Checks size first (cheap), then SHA-256, streaming so a large zip is not
    /// held in memory. Returns nil when both match.
    static func verifyDownload(at file: URL, against feed: Feed) -> DownloadError? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              let actual = (attributes[.size] as? NSNumber)?.int64Value,
              let handle = try? FileHandle(forReadingFrom: file) else { return .unreadable }
        defer { try? handle.close() }
        if actual != feed.size { return .sizeMismatch(expected: feed.size, actual: actual) }
        var hasher = SHA256()
        while true {
            let chunk: Data?
            do { chunk = try handle.read(upToCount: 1 << 20) } catch { return .unreadable }
            guard let chunk, !chunk.isEmpty else { break }   // nil or empty is end of file
            hasher.update(data: chunk)
        }
        let hex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return hex == feed.sha256 ? nil : .hashMismatch
    }

    // MARK: - Unzipped app checks (pure parsing of tool output)

    /// Notarization check. `codesign` ships with macOS; `xcrun stapler` needs the developer
    /// tools, so on a Mac without them it refused every update.
    static let notarizationTool = "/usr/bin/codesign"
    static func notarizationArguments(appPath: String) -> [String] {
        ["--verify", "--check-notarization", "-R=notarized", appPath]
    }

    /// `codesign -dv --verbose=4` writes `TeamIdentifier=ZRXRQEURGW` to stderr.
    /// Exact match on the whole value: a prefix or a longer id is not ours.
    static func teamIDMatches(codesignOutput: String, config: Config = .current) -> Bool {
        var found: [String] = []
        for line in codesignOutput.split(whereSeparator: \.isNewline) where line.hasPrefix("TeamIdentifier=") {
            found.append(String(line.dropFirst("TeamIdentifier=".count)))
        }
        return found.count == 1 && found[0] == config.teamID
    }

    /// The bundle inside the zip must be Lusko and the build the feed promised.
    static func bundleMatches(infoDictionary: [String: Any]?, feed: Feed) -> Bool {
        guard let info = infoDictionary,
              info["CFBundleIdentifier"] as? String == expectedBundleID,
              runningBuildNumber(infoDictionary: info) == feed.buildNumber else { return false }
        return true
    }

    typealias ToolRunner = (_ tool: String, _ arguments: [String]) -> (status: Int32, output: String)

    struct Rejection: Error, Equatable { let message: String }

    /// Why this app may not be installed: signature, Team ID, Gatekeeper, notarization.
    static func signatureProblem(app: URL, run: ToolRunner) -> String? {
        guard run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path]).status == 0 else {
            return "The app's signature is not valid."
        }
        guard teamIDMatches(codesignOutput: run("/usr/bin/codesign", ["-dv", "--verbose=4", app.path]).output) else {
            return "The app is not signed by Lusko's developer."
        }
        guard run("/usr/sbin/spctl", ["--assess", "--type", "execute", app.path]).status == 0 else {
            return "macOS Gatekeeper does not accept the app."
        }
        guard run(notarizationTool, notarizationArguments(appPath: app.path)).status == 0 else {
            return "The app is not notarized by Apple."
        }
        return nil
    }

    // MARK: - A full disk

    /// The room an update has to have, so that a full disk is named and not the zip.
    struct DiskSpace {
        var needed: Int64
        var available: () -> Int64?

        var isShort: Bool { available().map { $0 < needed } == true }
        var message: String { diskFullMessage(needed: needed, available: available()) }
        var problem: String? { isShort ? message : nil }
    }

    static func diskFullMessage(needed: Int64, available: Int64?) -> String {
        let format = ByteCountFormatter()
        // macOS counts space it could purge as free, so a write can fail with "enough" of it.
        let free = available.flatMap { $0 < needed ? ", \(format.string(fromByteCount: $0)) is free" : nil } ?? ""
        return "The disk is full. About \(format.string(fromByteCount: needed)) of free space is needed to update\(free). "
            + "Free some space and try again."
    }

    static func isOutOfSpace(_ error: Error) -> Bool {
        let error = error as NSError
        if error.domain == NSPOSIXErrorDomain && error.code == Int(ENOSPC) { return true }
        if error.domain == NSCocoaErrorDomain && error.code == NSFileWriteOutOfSpaceError { return true }
        return (error.userInfo[NSUnderlyingErrorKey] as? Error).map(isOutOfSpace) == true
    }

    /// Everything after the bytes are on disk, the same for a download and `--update-from`: size and SHA-256,
    /// unpack into `folder`, bundle id and build, signature, Team ID, Gatekeeper, notarization.
    static func unpackVerified(zip: URL, feed: Feed, into folder: URL, run: ToolRunner,
                               space: DiskSpace? = nil) -> Result<URL, Rejection> {
        if let problem = space?.problem { return .failure(Rejection(message: problem)) }
        if let problem = verifyDownload(at: zip, against: feed) {
            switch problem {
            case .sizeMismatch: return .failure(Rejection(message: "The download is not the size the feed promised. It was discarded."))
            case .hashMismatch: return .failure(Rejection(message: "The download does not match its SHA-256. It was discarded."))
            case .unreadable: return .failure(Rejection(message: "The download could not be read. It was discarded."))
            }
        }
        let app = folder.appendingPathComponent("Lusko.app")
        try? FileManager.default.removeItem(at: folder)
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        catch {
            if let space, isOutOfSpace(error) { return .failure(Rejection(message: space.message)) }
            return .failure(Rejection(message: "Could not create \(folder.path)."))
        }

        func discard(_ message: String) -> Result<URL, Rejection> {
            try? FileManager.default.removeItem(at: folder)
            return .failure(Rejection(message: message))
        }
        let unpacked = run("/usr/bin/ditto", ["-x", "-k", zip.path, folder.path])
        guard unpacked.status == 0 else {
            if let space, space.isShort || unpacked.output.contains("No space left on device") { return discard(space.message) }
            return discard("The zip could not be unpacked. It was discarded.")
        }
        let contents = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        guard contents == ["Lusko.app"] else {
            return discard("The zip does not contain just Lusko.app. It was discarded.")
        }
        let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any]
        guard bundleMatches(infoDictionary: info, feed: feed) else {
            return discard("The app inside is not the Lusko build the feed described. It was discarded.")
        }
        if let problem = signatureProblem(app: app, run: run) { return discard(problem + " It was discarded.") }
        return .success(app)
    }

    // MARK: - Update from a file

    /// `--update-from <manifest> <zip>`: replaces only the download.
    static let updateFromFlag = "--update-from"

    static func updateFromArguments(_ arguments: [String]) -> (manifest: String, zip: String)? {
        guard let index = arguments.firstIndex(of: updateFromFlag), index + 2 < arguments.count else { return nil }
        return (arguments[index + 1], arguments[index + 2])
    }

    static func localFeed(manifest: Data, runningBuild: Int?) -> Result<Feed, Rejection> {
        guard case .success(let feed) = parseFeed(manifest) else {
            return .failure(Rejection(message: "The update manifest is not valid."))
        }
        guard isUpdateAvailable(feedBuild: feed.buildNumber, runningBuild: runningBuild) else {
            return .failure(Rejection(message: "Build \(feed.buildNumber) is not newer than the one running."))
        }
        return .success(feed)
    }

    // MARK: - Download progress

    /// Whole percent (0...100) of a download, or nil when the total is unknown.
    /// Held at 99 until every byte has arrived: the last step is verification.
    static func progressPercent(received: Int64, total: Int64) -> Int? {
        guard total > 0, received >= 0 else { return nil }
        if received >= total { return 100 }
        return min(99, Int(Double(received) / Double(total) * 100))
    }

    /// "Updating…" before the first byte, "Updating… 42%" after.
    static func updatingLabel(percent: Int?) -> String {
        guard let percent else { return "Updating…" }
        return "Updating… \(min(max(percent, 0), 100))%"
    }

    /// The Settings/About row text while the zip downloads.
    static func downloadingRowText(percent: Int?) -> String {
        guard let percent else { return "Downloading and verifying…" }
        return "Downloading… \(min(max(percent, 0), 100))%"
    }

    // MARK: - Wording

    static func availableText(_ feed: Feed) -> String {
        "Update available: \(feed.version) (build \(feed.buildNumber))" + (feed.isPrerelease ? " pre-release" : "")
    }
}
