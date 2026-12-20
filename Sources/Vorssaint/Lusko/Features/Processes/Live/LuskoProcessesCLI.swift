// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Processes module, §9: `--processes-dump`, the real-machine check. Prints the grouped snapshot as JSON with no
// UI and changes nothing, so it is how the module is verified on a real machine and how the 50 GB question is answered on
// another one. APP-ONLY, started from main.swift like `--sensors`.
//
//   Lusko --processes-dump                 every group, with members
//   Lusko --processes-dump --top 20        only the 20 largest groups
//   Lusko --processes-dump --launch-items  also the installed launch items (running or not)
//
// Exit status 0 when it printed a snapshot, 1 when no process could be listed.

import Darwin
import Foundation

enum LuskoProcessesCLI {
    static let flag = "--processes-dump"

    static func handles(_ arguments: [String]) -> Bool { arguments.contains(flag) }

    static func runAndExit(arguments: [String] = CommandLine.arguments) -> Never {
        let top = value(after: "--top", in: arguments).flatMap(Int.init)
        let sampler = LuskoProcessSampler()
        // GPU % is a rate, so it needs two readings: one now, one a few seconds later (`top` is cached between).
        _ = sampler.sample(useTop: true)
        Thread.sleep(forTimeInterval: 3)
        let snapshot = sampler.sample(useTop: true)
        guard snapshot.totals.processCount > 0 else {
            FileHandle.standardError.write(Data("processes-dump: could not list processes\n".utf8))
            exit(1)
        }
        let items = arguments.contains("--launch-items") ? LuskoLaunchItemScanner.scan(loaded: sampler.loadedJobs) : []
        print(LuskoProcessesDump.json(snapshot, launchItems: items, topCount: top))
        exit(0)
    }

    private static func value(after name: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }
}
