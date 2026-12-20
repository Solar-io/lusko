// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I5, I7.6: a test driver that runs the APP's real `FlashSession` (the same argv builder, the same
// stdin streaming, the same JSON parser, progress tracker and outcome mapping) against a REAL helper binary and
// a REAL device, with one change: the launcher drops the `sudo -k -A -p … --` prefix and runs the helper as the
// current, non-root user. A non-root helper can only ever open a device the user already owns, which is why
// Tests/LuskoFlashDeviceTests.sh and Tests/LuskoFlashRestoreDeviceTests.sh may only point this at
// `hdiutil attach` disk images. Built by `Tools/lusko-flash-helper.sh build-session-probe`.
//
// v1 (I5), one drive:
//   lusko-flash-session-probe <helper> <image-file> <disk> <registry-id> <media-bytes>
//                             [--no-verify] [--cancel-at-first-progress] [--allow-image]
//
// v2 (I7.6), several drives, restore, clone, expand:
//   lusko-flash-session-probe v2 <helper> write   <image-file>  --target <disk:registry:media> … [flags]
//   lusko-flash-session-probe v2 <helper> restore <backup-file> --target <disk:registry:media> … [flags]
//   lusko-flash-session-probe v2 <helper> clone   --source <disk:registry:media> --target <disk:registry:media> … [flags]
//     flags: --no-verify  --expand  --cancel-at-first-progress
//            --pull-after-mib <N> --pull-cmd <shell command>   (stop streaming after N MiB, run the command, go on:
//                                                               how a test "unplugs" a disk image mid-write)
//   `restore` checks the backup's sidecars first (as the app does before any prompt) and prints what it found.
//
// Prints one line of `key=value` fields; the last one is `detail=<text>` (it may contain spaces).

import Foundation

setvbuf(stdout, nil, _IOLBF, 0)

/// Wraps the helper's stdin so a test can stop the image after `pauseAfter` bytes, run a command (the "unplug"), then go on.
final class PausingHandle: FlashProcessHandle {
    private let inner: FlashProcessHandle
    private let pauseAfter: UInt64
    private let command: String
    private var written: UInt64 = 0
    private var paused = false

    init(_ inner: FlashProcessHandle, pauseAfter: UInt64, command: String) {
        self.inner = inner; self.pauseAfter = pauseAfter; self.command = command
    }

    func write(_ bytes: UnsafeRawBufferPointer) throws {
        try inner.write(bytes)
        written += UInt64(bytes.count)
        if !paused, written >= pauseAfter {
            paused = true
            Thread.sleep(forTimeInterval: 2)           // let the tool put everything it was given on the drives
            let run = Process()
            run.executableURL = URL(fileURLWithPath: "/bin/sh")
            run.arguments = ["-c", command]
            try? run.run(); run.waitUntilExit()
            Thread.sleep(forTimeInterval: 1)
        }
    }
    func closeStdin() { inner.closeStdin() }
    func terminate() { inner.terminate() }
    func waitForExit() -> Int32 { inner.waitForExit() }
    var stderrTail: String { inner.stderrTail }
}

/// Runs `<helper> write|clone …` directly: argv[7...] of the sudo line are the helper's own arguments.
final class DirectLauncher: FlashLaunching {
    let helper: String
    let allowImage: Bool
    var pull: (afterBytes: UInt64, command: String)?
    var launched: [String] = []
    init(helper: String, allowImage: Bool) { self.helper = helper; self.allowImage = allowImage }

    func launch(argv: [String], environment: [String: String],
                onLine: @escaping (String) -> Void) throws -> FlashProcessHandle {
        guard argv.count > 7, argv[0] == "/usr/bin/sudo", argv[5] == "--", argv[7] == "write" || argv[7] == "clone" else {
            fputs("probe: the session built an unexpected argv: \(argv)\n", stderr)
            exit(70)
        }
        launched = argv
        var env = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8"]
        if allowImage { env["LUSKO_FLASH_ALLOW_DISK_IMAGE"] = "1" }
        // `--no-eject` exists only in the testing build (a disk image would otherwise detach itself).
        let extra = allowImage ? ["--no-eject"] : []
        let handle = try FlashSystemLauncher().launch(argv: [helper] + Array(argv[7...]) + extra, environment: env, onLine: onLine)
        if let pull { return PausingHandle(handle, pauseAfter: pull.afterBytes, command: pull.command) }
        return handle
    }
}

func kindName(_ kind: FlashOutcomeKind) -> String {
    switch kind {
    case .success: return "success"
    case .ejectFailed: return "ejectFailed"
    case .failed: return "failed"
    case .cancelled: return "cancelled"
    case .notAuthorised: return "notAuthorised"
    case .partial: return "partial"
    case .notExpanded: return "notExpanded"
    }
}

func stageName(_ stage: FlashStage) -> String {
    switch stage {
    case .authorising: return "authorising"
    case .preparing: return "preparing"
    case .flashing: return "flashing"
    case .verifying: return "verifying"
    case .expanding: return "expanding"
    case .finishing: return "finishing"
    case .finished: return "finished"
    }
}

func sanitise(_ text: String) -> String { text.replacingOccurrences(of: "\n", with: " ") }

// MARK: - v1

func legacyMain(_ arguments: [String]) -> Never {
    var args = arguments
    let flags = Set(args.filter { $0.hasPrefix("--") })
    args.removeAll { $0.hasPrefix("--") }
    guard args.count == 5, let registry = UInt64(args[3]), let media = UInt64(args[4]) else {
        fputs("usage: lusko-flash-session-probe <helper> <image-file> <disk> <registry-id> <media-bytes> [flags]\n", stderr)
        exit(64)
    }
    do {
        let plan = try FlashSourceReader.plan(path: args[1])
        let prepared = try FlashSourceReader.prepare(plan: plan)
        let job = FlashJob(
            plan: plan,
            args: FlashWriteArgs(device: args[2], registryID: registry, mediaBytes: media, size: prepared.bytes,
                                 sha256: prepared.sha256, verify: !flags.contains("--no-verify"),
                                 protocolVersion: FlashProtocol.version),
            helperPath: "/Applications/Lusko.app/Contents/Helpers/lusko-flash", driveLabel: "Test image")
        let launcher = DirectLauncher(helper: args[0], allowImage: flags.contains("--allow-image"))
        var events = 0
        var session: FlashSession?
        session = FlashSession(job: job, launcher: launcher) { event in
            events += 1
            if flags.contains("--cancel-at-first-progress"), case .progress = event { session?.cancel() }
        }
        guard let record = session?.run() else { print("outcome=busy"); exit(1) }
        let outcome = FlashOutcomes.map(record, driveLabel: "Test image")
        print("outcome=\(kindName(outcome.kind)) exit=\(record.exitStatus) wrote=\(outcome.wroteBytes) verified=\(outcome.verified) "
              + "events=\(events) bytes=\(prepared.bytes) sha256=\(prepared.sha256) detail=\(sanitise(outcome.detail))")
        exit(0)
    } catch {
        print("outcome=error detail=\(error)")
        exit(1)
    }
}

// MARK: - v2

func v2Main(_ arguments: [String]) -> Never {
    func usage() -> Never {
        fputs("usage: lusko-flash-session-probe v2 <helper> write|restore <file> --target T… | clone --source S --target T… [flags]\n", stderr)
        exit(64)
    }
    guard arguments.count >= 3 else { usage() }
    let helper = arguments[0], mode = arguments[1]
    guard ["write", "restore", "clone"].contains(mode) else { usage() }
    var rest = Array(arguments.dropFirst(2))
    var file: String?
    var source: FlashTarget?
    var targets: [FlashTarget] = []
    var verify = true, expand = false, cancelAtFirstProgress = false
    var pullAfter: UInt64?, pullCommand: String?
    var index = 0
    func next() -> String { index += 1; guard index < rest.count else { usage() }; return rest[index] }
    while index < rest.count {
        switch rest[index] {
        case "--target": guard let t = FlashProtocol.parseTarget(next()) else { usage() }; targets.append(t)
        case "--source": guard let s = FlashProtocol.parseTarget(next()) else { usage() }; source = s
        case "--no-verify": verify = false
        case "--expand": expand = true
        case "--cancel-at-first-progress": cancelAtFirstProgress = true
        case "--pull-after-mib": guard let n = UInt64(next()) else { usage() }; pullAfter = n << 20
        case "--pull-cmd": pullCommand = next()
        default:
            if rest[index].hasPrefix("--") || file != nil { usage() }
            file = rest[index]
        }
        index += 1
    }
    rest = []
    guard !targets.isEmpty else { usage() }

    let launcher = DirectLauncher(helper: helper, allowImage: true)
    if let pullAfter, let pullCommand { launcher.pull = (pullAfter, pullCommand) }
    var fields: [String] = []
    let job: FlashJob
    var compressed = false
    var prediction = "n/a"
    let helperPath = "/Applications/Lusko.app/Contents/Helpers/lusko-flash"
    var imageBytes: UInt64 = 0

    if mode == "clone" {
        guard let source else { usage() }
        job = FlashJob.clone(FlashCloneArgs(source: source, targets: targets, verify: verify, protocolVersion: FlashProtocol.version),
                             helperPath: helperPath, driveLabel: "Test clone")
        imageBytes = source.mediaBytes
        fields.append("checksum=n/a shrunk=n/a")
    } else {
        guard let file else { usage() }
        do {
            let plan = try FlashSourceReader.plan(path: file)
            compressed = plan.kind != .raw
            var probe = FlashExpandProbe()
            let observe: (UnsafeRawBufferPointer) throws -> Void = { probe.feed($0) }
            let prepared: FlashPreparedSource
            if mode == "restore" {
                // The sidecar check the app makes before any drive is offered or any password asked for.
                let restore = try LuskoFlashRestoreSource.prepare(path: file, observe: observe)
                prepared = restore.source
                fields.append("checksum=\(restore.checksum == .verified ? "verified" : "absent") shrunk=\(restore.meta.map { String($0.shrunk) } ?? "n/a")")
            } else {
                prepared = try FlashSourceReader.prepare(plan: plan, observe: observe)
                fields.append("checksum=n/a shrunk=n/a")
            }
            switch probe.finish() {
            case .growable(let nearEnd): prediction = nearEnd ? "growable-near-end" : "growable"
            case .notGrowable(let reason): prediction = "notGrowable-\(reason.rawValue)"
            }
            imageBytes = prepared.bytes
            let args = FlashWriteArgs(targets: targets, size: prepared.bytes, sha256: prepared.sha256, verify: verify,
                                      protocolVersion: FlashProtocol.version, noEject: false, expand: expand)
            job = FlashJob(plan: plan, args: args, helperPath: helperPath, driveLabel: "Test image")
            fields.append("bytes=\(prepared.bytes) sha256=\(prepared.sha256)")
        } catch {
            print("outcome=error detail=\(sanitise("\(error)"))")
            exit(1)
        }
    }

    var tracker = FlashProgressTracker(compressedSource: compressed, verify: verify, expand: expand)
    var stages: [String] = []
    var expandSteps: [String] = []
    var maxExpandFraction: Double?
    var events = 0
    var clock = 0.0
    var session: FlashSession?
    session = FlashSession(job: job, launcher: launcher) { event in
        events += 1
        clock += 0.1
        tracker.apply(event, now: clock)
        let name = stageName(tracker.stage)
        if stages.last != name { stages.append(name) }
        if let step = tracker.expandStep, expandSteps.last != step.rawValue { expandSteps.append(step.rawValue) }
        if tracker.stage == .expanding, let fraction = tracker.fraction { maxExpandFraction = max(maxExpandFraction ?? 0, fraction) }
        if cancelAtFirstProgress, case .progress = event { session?.cancel() }
    }
    guard let record = session?.run() else { print("outcome=busy"); exit(1) }
    let labels = Dictionary(uniqueKeysWithValues: targets.map { ($0.device, $0.device) })
    let outcome = FlashOutcomes.map(record, driveLabel: "Test drives", driveLabels: labels, expectedDevices: targets.map(\.device))

    let devices = outcome.devices.map { device -> String in
        let state: String
        switch device.state {
        case .verified: state = "verified"
        case .written: state = "written"
        case .failed: state = "failed"
        case .notExpanded: state = "notExpanded"
        case .unknown: state = "unknown"
        }
        return "\(device.dev):\(state)"
    }.joined(separator: ",")
    fields.insert("outcome=\(kindName(outcome.kind)) exit=\(record.exitStatus) wrote=\(outcome.wroteBytes) verified=\(outcome.verified) events=\(events) imageBytes=\(imageBytes)", at: 0)
    fields.append("prediction=\(prediction) expandCode=\(outcome.expandCode ?? "-") needsAttention=\(outcome.needsAttention)")
    fields.append("stages=\(stages.joined(separator: ",")) expandSteps=\(expandSteps.isEmpty ? "-" : expandSteps.joined(separator: ",")) "
                  + "expandFraction=\(maxExpandFraction.map { String($0) } ?? "-")")
    fields.append("devices=\(devices.isEmpty ? "-" : devices) failedRecords=\(record.devices.filter { $0.failureCode != nil }.map(\.dev).joined(separator: ","))")
    fields.append("detail=\(sanitise(outcome.detail))")
    print(fields.joined(separator: " "))
    exit(0)
}

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.first == "v2" { v2Main(Array(arguments.dropFirst())) } else { legacyMain(arguments) }
