// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner, running another program for a finder (git, docker, hdiutil): arguments only, no shell, with a time limit.
// TEST-LINKED.

import Darwin
import Foundation

struct LuskoCleanerCommandResult: Equatable, Sendable {
    var status: Int32
    var output: Data
    var text: String { String(decoding: output, as: UTF8.self) }
}

enum LuskoCleanerCommand {
    private final class Sink: @unchecked Sendable { var data = Data() }

    /// Nil when it could not be started or did not finish in time, which every caller takes as "leave things alone".
    static func run(_ tool: String, _ arguments: [String], environment: [String: String] = ProcessInfo.processInfo.environment,
                    timeout: TimeInterval = 15) -> LuskoCleanerCommandResult? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        let ended = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in ended.signal() }
        do { try process.run() } catch { return nil }
        let sink = Sink()
        let read = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            sink.data = pipe.fileHandleForReading.readDataToEndOfFile()
            read.signal()
        }
        let deadline = DispatchTime.now() + timeout
        guard ended.wait(timeout: deadline) == .success, read.wait(timeout: deadline) == .success else {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            return nil
        }
        return LuskoCleanerCommandResult(status: process.terminationStatus, output: sink.data)
    }
}
