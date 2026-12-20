// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Processes module, §4 and §6: reads `launchctl print`. PURE and TEST-LINKED.
//
// `launchctl print` is documented as not being API, so the parser takes only what it knows and ignores the
// rest: unknown keys, missing keys and new blocks must never fail a parse. Two shapes are read:
//   * a DOMAIN (`launchctl print system`, `gui/501`): the `services = { ... }` block, one line per job:
//     `   10618      - \tcom.dev.portfwd-fleetdir` (pid or `-`, last exit status, label);
//   * ONE SERVICE (`launchctl print gui/501/<label>`): only the keys one tab deep are read.
//
// SECRETS: a domain print includes the launchd environment, which on a developer machine holds tokens. Only
// the two blocks above are ever read, and no environment value is stored or returned.

import Foundation

struct LuskoLaunchctlListing: Equatable, Sendable {
    var label: String
    var pid: Int32?
}

enum LuskoLaunchctlParser {
    static func parseServiceList(_ output: String) -> [LuskoLaunchctlListing] {
        var inServices = false
        var entries: [LuskoLaunchctlListing] = []
        for rawLine in output.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = String(rawLine)
            if !inServices {
                if line == "\tservices = {" { inServices = true }
                continue
            }
            if line == "\t}" { break }
            let tokens = line.split(maxSplits: 2, omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" })
            // pid, status, label. The status can be `-`, a number or `(pe)`, and the label is everything after it.
            guard tokens.count == 3 else { continue }
            let pid: Int32? = Int32(tokens[0])
            let label = tokens[2].trimmingCharacters(in: .whitespaces)
            // Loaded-but-idle jobs show pid `-` or 0; neither is a process.
            guard !label.isEmpty else { continue }
            entries.append(LuskoLaunchctlListing(label: label, pid: (pid ?? 0) > 0 ? pid : nil))
        }
        return entries
    }

    /// The job described by `launchctl print <domain>/<label>`, or nil when the text is not one.
    static func parseServiceDetail(_ output: String, label: String, domain: LuskoLaunchJob.Domain) -> LuskoLaunchJob? {
        var job = LuskoLaunchJob(label: label, pid: nil, domain: domain)
        var seenAny = false
        var inArguments = false
        var firstArgument: String?
        for rawLine in output.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = String(rawLine)
            if line.hasPrefix("\t\t") {
                if inArguments, firstArgument == nil {
                    firstArgument = line.trimmingCharacters(in: .whitespaces)
                }
                continue
            }
            inArguments = false
            guard line.hasPrefix("\t"), let split = line.range(of: " = ") else { continue }
            let key = line[line.index(after: line.startIndex)..<split.lowerBound]
            let value = String(line[split.upperBound...]).trimmingCharacters(in: .whitespaces)
            if value == "{" {
                inArguments = key == "arguments"
                continue
            }
            seenAny = true
            switch key {
            case "path":
                if value.hasPrefix("(submitted by ") {
                    job.submittedBy = String(value.dropFirst("(submitted by ".count)).trimmingCharacters(in: CharacterSet(charactersIn: ")"))
                } else if !value.hasPrefix("(") {
                    job.plistPath = value
                }
            case "type":
                switch value {
                case "LaunchAgent": job.type = .agent
                case "LaunchDaemon": job.type = .daemon
                case "Submitted": job.type = .submitted
                case "Application", "App": job.type = .app
                default: job.type = .other
                }
            case "program": job.program = value
            case "bundle id": job.bundleID = value
            case "bundle path": job.bundlePath = value
            case "pid": job.pid = Int32(value).flatMap { $0 > 0 ? $0 : nil }
            case "spawn type": if value.hasPrefix("app") { job.type = .app }
            case "properties":
                let words = value.lowercased().split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                job.keepAlive = words.contains("keepalive")
                job.runAtLoad = words.contains("runatload")
            default: break
            }
        }
        if job.program == nil { job.program = firstArgument }
        return seenAny ? job : nil
    }
}
