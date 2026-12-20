// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike's logs as one zip on the Desktop, for a bug report (the Overview page's Health group, "Logs"). PURE and TEST-LINKED: Foundation
// and /usr/bin/ditto only. The view calls `export` off the main thread and shows the result.
//
//   what goes in   the five support files Strike writes in its folder, whichever exist, plus `version.txt` (the app's version and build and
//                  the macOS version). The list is FIXED here and never read from the folder: the zip leaves a work computer, so nothing
//                  else in that folder (models, profiles, the dictionary) can ride along. A name in the list that is not a plain file (a
//                  link, a folder) is skipped, so it cannot pull in a file from somewhere else.
//   what it makes  `lusko-strike-<yyyy-MM-dd-HHmm>.zip`, flat, with `-2`, `-3`... when that name is already taken.
//   failure        a `Failure` value, never a throw or a crash; a half-written zip is removed.

import Foundation

enum LuskoWriterLogExport {
    /// The files Strike writes for support, in the order a reader wants them. `strike-events.jsonl` exists only from build 4226.
    static let fileNames = ["return-status.json", "tap-status.json", "capability.json", "engine.log", "strike-events.jsonl"]
    static let versionFileName = "version.txt"

    struct Saved: Equatable, Sendable {
        let url: URL
        /// The support files that went in, in `fileNames` order (`version.txt` always goes in too and is not listed).
        let included: [String]
    }

    enum Failure: Error, Equatable, Sendable {
        /// The folder is missing, or holds none of the files.
        case nothingToSave
        /// Copying, writing or zipping failed; a short reason.
        case couldNotSave(String)
    }

    /// `lusko-strike-2026-12-07-1432.zip`, in the Mac's own time zone.
    static func zipName(at date: Date, timeZone: TimeZone = .current) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = timeZone
        format.dateFormat = "yyyy-MM-dd-HHmm"
        return "lusko-strike-\(format.string(from: date)).zip"
    }

    /// Two lines: the app with its version and build, and the macOS version. Nothing else.
    static func versionText(app: String, version: String, build: String, system: String) -> String {
        "\(app) \(version) (build \(build))\nmacOS \(system)\n"
    }

    /// `versionText` for the running app.
    static func currentVersionText(bundle: Bundle = .main, process: ProcessInfo = .processInfo) -> String {
        let info = bundle.infoDictionary ?? [:]
        var system = process.operatingSystemVersionString
        if system.hasPrefix("Version ") { system.removeFirst("Version ".count) }
        return versionText(app: info["CFBundleName"] as? String ?? "Lusko", version: info["CFBundleShortVersionString"] as? String ?? "dev",
                           build: info["CFBundleVersion"] as? String ?? "dev", system: system)
    }

    /// Zips whichever of `fileNames` are plain files in `folder`, plus `version.txt`, into a new zip in `destination`. Blocking: call it
    /// off the main thread.
    static func export(from folder: URL, to destination: URL, versionText: String, now: Date = Date(),
                       timeZone: TimeZone = .current) -> Result<Saved, Failure> {
        let fm = FileManager.default
        let included = fileNames.filter { name in
            let type = (try? fm.attributesOfItem(atPath: folder.appendingPathComponent(name).path))?[.type] as? FileAttributeType
            return type == .typeRegular
        }
        guard !included.isEmpty else { return .failure(.nothingToSave) }

        let staging = fm.temporaryDirectory.appendingPathComponent("lusko-strike-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: staging) }
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            for name in included {
                try fm.copyItem(at: folder.appendingPathComponent(name), to: staging.appendingPathComponent(name))
            }
            try Data(versionText.utf8).write(to: staging.appendingPathComponent(versionFileName))
        } catch {
            return .failure(.couldNotSave(error.localizedDescription))
        }

        let target = freeURL(in: destination, name: zipName(at: now, timeZone: timeZone))
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        // -c -k: a PKZip archive of the folder's contents (no parent folder), with no resource forks, extended attributes or ACLs.
        ditto.arguments = ["-c", "-k", "--norsrc", "--noextattr", "--noacl", staging.path, target.path]
        let errors = Pipe()
        ditto.standardError = errors
        ditto.standardOutput = FileHandle.nullDevice
        do {
            try ditto.run()
        } catch {
            return .failure(.couldNotSave(error.localizedDescription))
        }
        let message = errors.fileHandleForReading.readDataToEndOfFile()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else {
            try? fm.removeItem(at: target)
            return .failure(.couldNotSave(dittoReason(String(decoding: message, as: UTF8.self)) ?? "ditto exited with \(ditto.terminationStatus)"))
        }
        return .success(Saved(url: target, included: included))
    }

    /// The reason from ditto's first error line, without the paths it names. ditto writes either "ditto: <path>: Permission denied" or
    /// "ditto: Cannot create parent directory for <path>"; those read "Permission denied" and "Cannot create parent directory". Nil when
    /// nothing is left.
    static func dittoReason(_ stderr: String) -> String? {
        guard let line = stderr.split(separator: "\n").first?.trimmingCharacters(in: .whitespaces), !line.isEmpty else { return nil }
        var reason = line.components(separatedBy: ": ").filter { $0 != "ditto" && !$0.hasPrefix("/") }.joined(separator: ": ")
        if let path = reason.range(of: " for /") { reason = String(reason[..<path.lowerBound]) }
        reason = reason.trimmingCharacters(in: .whitespaces)
        return reason.isEmpty ? nil : String(reason.prefix(160))
    }

    /// `name` in `folder`, or `name-2`, `name-3`... when it is taken.
    static func freeURL(in folder: URL, name: String) -> URL {
        let fm = FileManager.default
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = folder.appendingPathComponent(name)
        var n = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base)-\(n).\(ext)")
            n += 1
        }
        return candidate
    }
}
