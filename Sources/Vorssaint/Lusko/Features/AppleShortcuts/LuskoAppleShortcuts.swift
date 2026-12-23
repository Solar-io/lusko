// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The person's Apple Shortcuts, listed and run through `/usr/bin/shortcuts`. Foundation-only, with the
// executable injected, so the tests drive the shipped code against a stub;
// `Live/LuskoAppleShortcutsCommandBar.swift` turns each one into a Command Bar row.
//
// A shortcut is known by its identifier, never its name: names repeat, and a rename must not lose a pin.

import Foundation

enum LuskoAppleShortcuts {
    static let executable = "/usr/bin/shortcuts"

    /// Every row id starts with this, so the bar can tell which source a row belongs to.
    static let rowIDPrefix = "shortcut."

    struct Shortcut: Equatable {
        let id: String
        let name: String

        var rowID: String { LuskoAppleShortcuts.rowIDPrefix + id }
    }

    /// `shortcuts list --show-identifiers` prints one `Name (IDENTIFIER)` per line. The identifier is the
    /// last parenthesised group, so a name may hold parentheses of its own. Any other line is ignored.
    static func parse(_ output: String) -> [Shortcut] {
        // Only "\n" ends a line: a name may hold other Unicode line breaks, such as U+2028.
        output.split(separator: "\n").compactMap { line in
            guard line.hasSuffix(")"),
                  let open = line.range(of: " (", options: .backwards) else { return nil }
            let id = String(line[open.upperBound...].dropLast())
            let name = String(line[..<open.lowerBound])
            guard UUID(uuidString: id) != nil,
                  !name.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return Shortcut(id: id, name: name)
        }
    }

    /// The current list, or nil when the command could not answer. Blocks, so never call it on the main thread.
    static func list(executable: String = executable, timeLimit: TimeInterval = 20) -> [Shortcut]? {
        let run = BoundedProcessRunner.run(executable, ["list", "--show-identifiers"],
                                           timeout: timeLimit, maxOutputBytes: 1024 * 1024)
        guard !run.timedOut, run.status == 0 else { return nil }
        return parse(String(decoding: run.output, as: UTF8.self))
    }

    enum Outcome: Equatable {
        case succeeded
        /// The person dismissed one of the shortcut's own prompts, which is not a failure to report.
        case cancelled
        case failed
    }

    /// What `shortcuts run` writes when a prompt is dismissed. It exits 1 then, as for any failure.
    private static let cancelledMessage = "Error: Running was cancelled"

    /// How much of the end of its error output is kept, which is where the command says why it stopped.
    private static let errorTailLimit = 4096

    private final class ErrorTail: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()

        func append(_ chunk: Data) {
            lock.lock()
            defer { lock.unlock() }
            data.append(chunk)
            if data.count > errorTailLimit { data = Data(data.suffix(errorTailLimit)) }
        }

        var text: String {
            lock.lock()
            defer { lock.unlock() }
            return String(decoding: data, as: UTF8.self)
        }
    }

    /// Starts a shortcut and returns at once. There is deliberately no time limit: many shortcuts stop to
    /// ask the person something. `completion` is told how it ended, on the main queue.
    static func run(id: String, executable: String = executable,
                    completion: @escaping (Outcome) -> Void) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = ["run", id]
        // Nothing reads what it prints, and a pipe nobody drains would stall a talkative shortcut.
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        // The error output is drained as it arrives, and only its end is kept.
        let pipe = Pipe()
        let reader = pipe.fileHandleForReading
        let tail = ErrorTail()
        let drained = DispatchSemaphore(value: 0)
        reader.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                drained.signal()
            } else {
                tail.append(chunk)
            }
        }
        process.standardError = pipe
        process.terminationHandler = { finished in
            // Bounded: something the shortcut started may hold the pipe open long after it ended.
            _ = drained.wait(timeout: .now() + 0.5)
            reader.readabilityHandler = nil
            try? reader.close()
            let outcome: Outcome
            if finished.terminationReason == .exit && finished.terminationStatus == 0 {
                outcome = .succeeded
            } else {
                outcome = tail.text.contains(cancelledMessage) ? .cancelled : .failed
            }
            DispatchQueue.main.async { completion(outcome) }
        }
        do {
            try process.run()
        } catch {
            reader.readabilityHandler = nil
            try? reader.close()
            DispatchQueue.main.async { completion(.failed) }
        }
    }

    /// The list the bar reads while it types: kept in memory and replaced in the background, so opening
    /// the bar never waits for the command. Main thread only.
    final class Index {
        private(set) var shortcuts: [Shortcut] = []
        private var waiting: [(Bool) -> Void] = []
        private var isLoading = false
        private var generation = 0
        private let load: () -> [Shortcut]?

        init(load: @escaping () -> [Shortcut]? = { LuskoAppleShortcuts.list() }) {
            self.load = load
        }

        /// Lists again. Callers that arrive while a listing is going share its answer. `completion` is told
        /// whether the list changed. A listing that fails keeps the list there was.
        func reload(completion: @escaping (Bool) -> Void = { _ in }) {
            waiting.append(completion)
            guard !isLoading else { return }
            isLoading = true
            let started = generation
            let load = load
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let listed = load()
                DispatchQueue.main.async {
                    guard let self, self.generation == started else { return }
                    self.isLoading = false
                    let changed = listed.map { $0 != self.shortcuts } ?? false
                    if let listed { self.shortcuts = listed }
                    let callbacks = self.waiting
                    self.waiting = []
                    callbacks.forEach { $0(changed) }
                }
            }
        }

        func clear() {
            generation &+= 1
            isLoading = false
            waiting = []
            shortcuts = []
        }
    }
}
