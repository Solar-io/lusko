// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Filer's AI from a shell, on Strike's on-device model: `Vorssaint --config-validate --filer-ai-run --filer-ai-files a,b,c --filer-ai-output <folder> [--filer-ai-trace <file>]`
// (the same road as `--clip-ai-run`). APP-ONLY: it is reached from `LuskoConfigValidate`, which the test binary does not link.
//
// It makes ONE Workbench run (deep read of each file, then the organize pass) through the same gate, provider, fitting and engine the app uses, with Strike's model as
// the only provider, and prints where each file WOULD go. NOTHING MOVES: Workbench holds no mover, and the output folder is only read for its folder names. It uses a
// scratch library under the temp folder, so the person's own library, config.json and providers are not read or changed. It exists so the live check can drive Filer
// on the real engine with no window. `--filer-ai-trace` writes every request and reply of the run to a file, to see what the model was given.

import Foundation

enum FilerAIRun {
    static let flag = "--filer-ai-run"

    private final class Box: @unchecked Sendable { var result: FilerWorkbenchResult?; var read: [String] = [] }

    static func lines(arguments: [String]) -> [String] {
        func value(_ name: String) -> String? { arguments.firstIndex(of: name).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil } }
        guard let list = value("--filer-ai-files"), let rawOutput = value("--filer-ai-output") else {
            return ["filer-ai-run: give --filer-ai-files a,b,c (files to read) and --filer-ai-output <folder> (its folder names are the places)"]
        }
        let paths = list.split(separator: ",").map { FilerDiscovery.realPath(LuskoRulePaths.expand(String($0))) }
        let output = FilerDiscovery.realPath(LuskoRulePaths.expand(rawOutput))
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("filer-ai-run-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        guard let store = try? FilerStore(directory: scratch) else { return ["filer-ai-run: the scratch library could not be opened"] }

        var ai = LuskoAIConfig()
        ai.enabled = true
        ai.providers = [.strike]
        ai.textProvider = LuskoAIProviderConfig.strikeID
        var config = FilerConfig()
        config.ai = ai
        var setup = FilerWorkbenchSetup()
        setup.files = paths
        setup.output = output
        setup.providerID = LuskoAIProviderConfig.strikeID
        setup.organizing = FilerDefaultPrompt.organizing
        setup.reading = FilerDefaultPrompt.reading
        setup = setup.fillingModels(from: ai)

        let availability = MainActor.assumeIsolated { LuskoWriterService.shared.strikeAvailability }
        guard availability.isReady else { return ["filer-ai-run: Strike's model is not available: \(availability.message)"] }
        let trace = value("--filer-ai-trace")
        let recorder = trace == nil ? nil : FilerCallRecorder(store: store, picturesDirectory: scratch.appendingPathComponent("pictures", isDirectory: true), keepTexts: true)
        let providers: FilerWorkbenchProviders
        switch FilerService.workbenchProviders(config: config, setup: setup, recorder: recorder) {
        case .success(let found): providers = found
        case .failure(let why): return ["filer-ai-run: \(why.words)"]
        }
        let bench = FilerWorkbench(store: store, recorder: recorder, appSupport: LuskoConfigPaths.containerURL.path)
        if let why = bench.refusal(setup) { return ["filer-ai-run: \(why)"] }
        let facts = bench.files(of: setup)
        guard !facts.isEmpty else { return ["filer-ai-run: none of those files could be listed"] }

        let box = Box()
        let finished = DispatchSemaphore(value: 0)
        let started = Date()
        Task.detached {
            box.result = await bench.run(setup, files: facts, providers: providers, rules: [], event: { event in
                if case .read(let outcome) = event { box.read.append("read: file \(outcome.fileID) \(outcome.kind)") }
            })
            finished.signal()
        }
        // The run reaches Strike's engine through the main actor, so the main thread keeps turning its run loop while it waits.
        while finished.wait(timeout: .now() + 0.05) == .timedOut { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
        var out = box.read
        guard let result = box.result else { return out + ["filer-ai-run: no result"] }
        let wall = Int(Date().timeIntervalSince(started).rounded())
        for row in result.rows.sorted(by: { $0.fromPath < $1.fromPath }) {
            let name = (row.fromPath as NSString).lastPathComponent
            switch row.doing {
            case .place where row.problem == nil: out.append("PROPOSAL \(name) -> \(row.folder.isEmpty ? "" : row.folder + "/")\(row.name) | why: \(row.why)")
            case .noHome: out.append("PROPOSAL \(name) -> (no home) | why: \(row.why)")
            default: out.append("PROPOSAL \(name) -> (waits) | \(row.problem.map { "problem: \($0)" } ?? "why: \(row.why)")")
            }
        }
        let info = store.planRun(id: result.runID)
        if let trace {
            let calls = store.calls(runID: result.runID, texts: true).map { "== \($0.stage) \($0.outcome) in=\($0.tokensIn ?? 0) out=\($0.tokensOut ?? 0) \($0.error)\n\($0.request)\n-- reply\n\($0.reply)" }
            try? calls.joined(separator: "\n\n").write(toFile: LuskoRulePaths.expand(trace), atomically: true, encoding: .utf8)
        }
        out.append("filer-ai-run: state=\(result.state.rawValue) files=\(facts.count) rows=\(result.rows.count) readRequests=\(result.readRequests) "
                   + "tokensIn=\(info?.tokensIn ?? 0) tokensOut=\(info?.tokensOut ?? 0) wall=\(wall)s" + (result.reason.isEmpty ? "" : " reason=\"\(result.reason)\""))
        return out
    }
}
