// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner, Docker images no container uses. Removal is for good, one image at a time, after looking at the containers
// again. Only ever a local socket, named on each call, never the current context (which may be a remote server). No
// `prune`, no `--force`; containers, volumes, networks and the build cache are never touched. Docker is never started.
// TEST-LINKED.

import Darwin
import Foundation

struct LuskoCleanerDocker: LuskoCleanerSource {
    private struct Image: Decodable {
        var Id: String
        var RepoTags: [String]?
        var RepoDigests: [String]?
        var Created: String?
    }

    /// What the scan listed, so removal goes to the same daemon and only takes the names that were shown.
    private final class Listed: @unchecked Sendable {
        private let lock = NSLock()
        private var shown: [String: (socket: String, tags: Set<String>)] = [:]
        func set(_ id: String, _ socket: String, _ tags: Set<String>) { lock.lock(); shown[id] = (socket, tags); lock.unlock() }
        func get(_ id: String) -> (socket: String, tags: Set<String>)? { lock.lock(); defer { lock.unlock() }; return shown[id] }
    }

    let job = LuskoCleanerJob.docker
    var language: AppLanguage
    /// Runs the docker tool; nil when there is none.
    var docker: (@Sendable ([String]) -> LuskoCleanerCommandResult?)?
    /// The local sockets that exist, best first.
    var sockets: @Sendable () -> [String]
    private let listed = Listed()

    init(language: AppLanguage = .enUS,
         docker: (@Sendable ([String]) -> LuskoCleanerCommandResult?)? = LuskoCleanerDocker.installed(),
         sockets: @escaping @Sendable () -> [String] = { LuskoCleanerDocker.localSockets() }) {
        self.language = language
        self.docker = docker
        self.sockets = sockets
    }

    static func installed(home: String = NSHomeDirectory()) -> (@Sendable ([String]) -> LuskoCleanerCommandResult?)? {
        let places = ["/usr/local/bin/docker", "/opt/homebrew/bin/docker", home + "/.docker/bin/docker",
                      home + "/.orbstack/bin/docker", "/Applications/Docker.app/Contents/Resources/bin/docker"]
        guard let tool = places.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return nil }
        return { arguments in
            var environment = ProcessInfo.processInfo.environment
            for key in ["DOCKER_HOST", "DOCKER_CONTEXT", "DOCKER_TLS", "DOCKER_TLS_VERIFY"] { environment[key] = nil }
            return LuskoCleanerCommand.run(tool, arguments, environment: environment, timeout: 60)
        }
    }

    static func localSockets(home: String = NSHomeDirectory(), system: String = "/var/run/docker.sock") -> [String] {
        [home + "/.docker/run/docker.sock", home + "/.orbstack/run/docker.sock", home + "/.colima/default/docker.sock",
         home + "/.rd/docker.sock", system].filter { path in
            var info = Darwin.stat()
            return stat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFSOCK
        }
    }

    private func call(_ socket: String, _ arguments: [String]) -> LuskoCleanerCommandResult? {
        guard let result = docker?(["-H", "unix://" + socket] + arguments), result.status == 0 else { return nil }
        return result
    }

    private func lines(_ result: LuskoCleanerCommandResult) -> [String] {
        result.text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// The images any container, running or stopped, was made from. Nil when that cannot be told.
    private func used(_ socket: String) -> Set<String>? {
        guard let containers = call(socket, ["ps", "--all", "--quiet", "--no-trunc"]) else { return nil }
        let ids = lines(containers)
        if ids.isEmpty { return [] }
        guard let images = call(socket, ["container", "inspect", "--format", "{{.Image}}"] + ids) else { return nil }
        let found = lines(images)
        return found.count == ids.count ? Set(found) : nil
    }

    private func inspect(_ socket: String, _ ids: [String]) -> [Image]? {
        guard let result = call(socket, ["image", "inspect", "--format", "{{json .}}"] + ids) else { return nil }
        let images = lines(result).compactMap { try? JSONDecoder().decode(Image.self, from: Data($0.utf8)) }
        return images.count == ids.count ? images : nil
    }

    private static func tags(_ image: Image) -> Set<String> {
        Set((image.RepoTags ?? []).filter { !$0.contains("<none>") })
    }

    /// Each image's own size, without the layers it shares.
    private func ownSizes(_ socket: String) -> [String: Int64] {
        guard let result = call(socket, ["system", "df", "--verbose", "--format", "{{json .}}"]),
              let root = try? JSONSerialization.jsonObject(with: result.output) as? [String: Any],
              let images = root["Images"] as? [[String: Any]] else { return [:] }
        var sizes: [String: Int64] = [:]
        for image in images {
            guard let id = image["ID"] as? String, let text = image["UniqueSize"] as? String, let bytes = Self.bytes(text)
            else { continue }
            sizes[Self.short(id)] = bytes
        }
        return sizes
    }

    static func short(_ id: String) -> String { String(id.replacingOccurrences(of: "sha256:", with: "").prefix(12)) }

    /// Docker's own spelling: `12.3MB`, `0B`, `1.04GB`, in thousands.
    static func bytes(_ text: String) -> Int64? {
        for (unit, scale) in [("TB", 1e12), ("GB", 1e9), ("MB", 1e6), ("kB", 1e3), ("KB", 1e3), ("B", 1.0)] where text.hasSuffix(unit) {
            // Docker can report a negative own size; nothing is freed then.
            return Double(text.dropLast(unit.count)).map { Int64(max(0, $0 * scale).rounded()) }
        }
        return nil
    }

    func scan(rules: LuskoCleanerRules, cancel: LuskoDUCancel,
              found: ([LuskoCleanerItem]) -> Void) -> LuskoCleanerJobState.Phase {
        let words = LuskoCleanerJobsStrings.localized(language)
        guard docker != nil else { return .unavailable(words.dockerMissing) }
        guard let socket = sockets().first(where: { call($0, ["version", "--format", "{{.Server.Version}}"]) != nil })
        else { return .unavailable(words.dockerNotRunning) }
        guard let used = used(socket), let listing = call(socket, ["image", "ls", "--quiet", "--no-trunc"])
        else { return .unavailable(words.dockerNotRunning) }
        let ids = Set(lines(listing)).subtracting(used).sorted()
        if ids.isEmpty || cancel.isCancelled { return .ready }
        guard let images = inspect(socket, ids) else { return .unavailable(words.dockerNotRunning) }
        let sizes = ownSizes(socket)
        let dates = ISO8601DateFormatter()
        dates.formatOptions = [.withInternetDateTime]
        var items: [LuskoCleanerItem] = []
        for image in images {
            let tags = Self.tags(image)
            listed.set(image.Id, socket, tags)
            let short = Self.short(image.Id)
            let title = tags.sorted().first.map { $0 + " · " + short } ?? words.untagged + " · " + short
            let created = image.Created.flatMap { dates.date(from: $0.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)) }
            var item = LuskoCleanerItem(id: "docker:" + image.Id, job: .docker, section: "", title: title,
                                        detail: tags.sorted().joined(separator: ", "), bytes: sizes[short] ?? 0,
                                        date: created, permanent: true)
            if (image.RepoDigests ?? []).isEmpty { item.marks.insert(.builtHere) }
            items.append(item)
        }
        found(items.sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.id < $1.id })
        return .ready
    }

    func clean(_ items: [LuskoCleanerItem], mover: any LuskoCleanerMoving,
               progress: (Int) -> Void) -> LuskoCleanerPassResult {
        let words = LuskoCleanerJobsStrings.localized(language)
        let cleanup = LuskoCleanupStrings.localized(language)
        var result = LuskoCleanerPassResult(removed: 0, bytes: 0, left: [])
        for (index, item) in items.enumerated() {
            defer { progress(index + 1) }
            if let reason = remove(item, words: words, cleanup: cleanup) {
                result.left.append(.init(title: item.title, reason: reason))
            } else {
                result.removed += 1
                result.bytes += item.bytes
            }
        }
        return result
    }

    /// Nil when the image is gone, else why it was left.
    private func remove(_ item: LuskoCleanerItem, words: LuskoCleanerJobsStrings, cleanup: LuskoCleanupStrings) -> String? {
        let id = String(item.id.dropFirst("docker:".count))
        guard item.job == .docker, item.id.hasPrefix("docker:"), let shown = listed.get(id) else { return cleanup.leftNotOffered }
        // Looked at again before each removal: a container may have been made since the scan.
        guard let used = used(shown.socket) else { return words.dockerNotRunning }
        if used.contains(id) { return words.imageInUse }
        guard let image = inspect(shown.socket, [id])?.first, image.Id == id else { return cleanup.leftGone }
        let tags = Self.tags(image)
        // A name added since the review was never shown.
        guard tags.isSubset(of: shown.tags) else { return cleanup.leftChanged }
        for name in tags.isEmpty ? [id] : tags.sorted() {
            guard call(shown.socket, ["image", "rm", "--no-prune", name]) != nil else { return cleanup.leftMoveFailed }
        }
        return inspect(shown.socket, [id]) == nil ? nil : cleanup.leftMoveFailed
    }
}
