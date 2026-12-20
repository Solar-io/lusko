// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I (docs/plans/LUSKO_FLASH_DESIGN.md §2). The contract between the app and the root
// helper `lusko-flash`: exit codes, the argv the helper accepts, the exact `sudo` command line
// the app builds, and the JSON-line protocol on the helper's event channel. Foundation only.
//
// WP-I7.1 (docs/plans/LUSKO_FLASH_BACKUP_DESIGN.md §1): protocol v2. `write` takes up to eight
// `--target disk<N>:<registry>:<media>`; `read` and `clone` are new; v1's --device/--registry-id/
// --media-bytes are gone and the tool accepts only `--protocol 2`.

import Foundation

/// The helper's exit codes. The UI keys off these; `wrote` in the `error` line says whether
/// the drive is now in an unknown state.
enum FlashExit: Int32 {
    case ok = 0
    case usage = 2
    /// Refused by policy. Nothing written.
    case refused = 3
    /// The drive is not the one the user confirmed. Nothing written.
    case identityMismatch = 4
    /// Open, unmount or I/O error.
    case ioError = 5
    /// Cancelled, or the input ended early / ran long. A partial write is possible.
    case cancelledOrShortInput = 6
    case verifyMismatch = 7
    /// Eject failed; the data was written and verified.
    case ejectFailed = 8
    /// Multi-target: at least one target was written and verified and at least one failed.
    /// The per-target `target`/`result` lines say which.
    case partial = 9
    /// `--expand` (I8.4): written and verified, but the partition was not grown. The `error` line's `code` is
    /// `expand_<reason>` (FlashExpandReason). (I8's draft used 8, which I5 already spent on a failed eject.)
    case notExpanded = 10
}

/// The most targets one `write` or `clone` may name.
let flashMaximumTargets = 8

/// One drive the tool is told to touch: its name and the identity the user confirmed.
struct FlashTarget: Equatable {
    var device: String
    var registryID: UInt64
    var mediaBytes: UInt64

    var argument: String { "\(device):\(registryID):\(mediaBytes)" }
}

/// The parsed `write` command line.
struct FlashWriteArgs: Equatable {
    var targets: [FlashTarget]
    var size: UInt64
    var sha256: String
    var verify: Bool
    var protocolVersion: Int
    /// Testing builds only: leave the device attached (a disk image would otherwise vanish).
    var noEject: Bool = false
    /// Grow the last ext partition and its filesystem after the write has been verified (I8.4). Needs verification.
    var expand: Bool = false

    /// One-target form, used by the single-drive flow.
    init(device: String, registryID: UInt64, mediaBytes: UInt64, size: UInt64, sha256: String,
         verify: Bool, protocolVersion: Int, noEject: Bool = false, expand: Bool = false) {
        self.init(targets: [FlashTarget(device: device, registryID: registryID, mediaBytes: mediaBytes)],
                  size: size, sha256: sha256, verify: verify, protocolVersion: protocolVersion,
                  noEject: noEject, expand: expand)
    }

    init(targets: [FlashTarget], size: UInt64, sha256: String, verify: Bool, protocolVersion: Int,
         noEject: Bool = false, expand: Bool = false) {
        self.targets = targets
        self.size = size
        self.sha256 = sha256
        self.verify = verify
        self.protocolVersion = protocolVersion
        self.noEject = noEject
        self.expand = expand
    }

    /// The first target (the single-drive flow has exactly one).
    var device: String { targets.first?.device ?? "" }
    var registryID: UInt64 { targets.first?.registryID ?? 0 }
    var mediaBytes: UInt64 { targets.first?.mediaBytes ?? 0 }

    /// One policy request per target, all with the same image size.
    var requests: [FlashRequest] {
        targets.map { FlashRequest(device: $0.device, registryID: $0.registryID, mediaBytes: $0.mediaBytes, imageBytes: size) }
    }
    var request: FlashRequest { requests[0] }
}

/// The parsed `read` command line: the drive's bytes go to stdout, events to stderr.
struct FlashReadArgs: Equatable {
    var source: FlashTarget
    var forceUnmount: Bool
    /// Read and hash but write no data (the optional "verify the backup by re-reading the drive" pass).
    var hashOnly: Bool
    var protocolVersion: Int

    var request: FlashReadRequest {
        FlashReadRequest(device: source.device, registryID: source.registryID, mediaBytes: source.mediaBytes)
    }
}

/// The parsed `clone` command line: one source drive onto up to eight target drives.
struct FlashCloneArgs: Equatable {
    var source: FlashTarget
    var targets: [FlashTarget]
    var verify: Bool
    var protocolVersion: Int
    var noEject: Bool = false

    var readRequest: FlashReadRequest {
        FlashReadRequest(device: source.device, registryID: source.registryID, mediaBytes: source.mediaBytes)
    }
    /// The image is the source's whole medium, so each target must be at least that large.
    var requests: [FlashRequest] {
        targets.map { FlashRequest(device: $0.device, registryID: $0.registryID, mediaBytes: $0.mediaBytes,
                                   imageBytes: source.mediaBytes) }
    }
}

/// What a command line does to a disk. Decides how `diskutil unmountDisk` is invoked.
enum FlashMode: String, Equatable {
    case write, read, clone
}

enum FlashProtocol {
    static let version = 2
    static let askpassPrompt = "MIXER_FLASH_ASKPASS"

    enum Parsed: Equatable {
        case write(FlashWriteArgs)
        case read(FlashReadArgs)
        case clone(FlashCloneArgs)
        case protocolVersion
        case askpass
        case usage(String)
    }

    /// `^disk[0-9]+$`, nothing else: no slices, no paths, no `/dev/` prefix.
    static func isWholeDiskName(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        guard bytes.count > 4, bytes.count <= 20, bytes.starts(with: Array("disk".utf8)) else { return false }
        return bytes.dropFirst(4).allSatisfy { $0 >= 0x30 && $0 <= 0x39 }
    }

    static func isLowercaseSHA256(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }
    }

    /// `disk<N>:<registry id>:<media bytes>`, digits only (no sign, no space, no slice).
    static func parseTarget(_ value: String) -> FlashTarget? {
        let parts = value.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, isWholeDiskName(parts[0]) else { return nil }
        func digits(_ text: String) -> UInt64? {
            guard !text.isEmpty, text.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }) else { return nil }
            return UInt64(text)
        }
        guard let registry = digits(parts[1]), let media = digits(parts[2]) else { return nil }
        return FlashTarget(device: parts[0], registryID: registry, mediaBytes: media)
    }

    /// The `diskutil` arguments that release a disk before it is opened. A write always forces (the
    /// user chose to erase the drive). A READ never forces unless the user asked: force-unmounting a
    /// drive they want to preserve can drop another app's unsaved writes, so a busy drive is reported
    /// (exit 5, code `busy`) and the app offers "Force unmount and retry".
    static func unmountArguments(mode: FlashMode, device: String, forceUnmount: Bool) -> [String] {
        let force = mode == .read ? forceUnmount : true
        return force ? ["unmountDisk", "force", "/dev/" + device] : ["unmountDisk", "/dev/" + device]
    }

    /// `arguments` is argv without the program name... except that sudo passes the askpass prompt
    /// as argv[1], so the caller hands over the whole argv (program name first).
    static func parse(argv: [String]) -> Parsed {
        let args = Array(argv.dropFirst())
        if args == [askpassPrompt] { return .askpass }
        if args == ["--protocol-version"] { return .protocolVersion }
        guard let mode = args.first.flatMap(FlashMode.init(rawValue:)) else {
            return .usage("expected: write | read | clone | --protocol-version")
        }

        var source: FlashTarget?
        var targets: [FlashTarget] = []
        var sha: String?
        var size: UInt64?, proto: Int?
        var verify = true, noEject = false, expand = false, forceUnmount = false, hashOnly = false
        var index = 1
        func value(_ flag: String) -> String? {
            index += 1
            guard index < args.count else { return nil }
            return args[index]
        }
        while index < args.count {
            let flag = args[index]
            switch flag {
            case "--target":
                guard mode != .read else { return .usage("read takes --source, not --target") }
                guard let v = value(flag), let t = parseTarget(v) else {
                    return .usage("--target must look like disk4:<registry id>:<media bytes>")
                }
                targets.append(t)
            case "--source":
                guard mode != .write else { return .usage("write takes --target, not --source") }
                guard source == nil else { return .usage("--source given twice") }
                guard let v = value(flag), let t = parseTarget(v) else {
                    return .usage("--source must look like disk5:<registry id>:<media bytes>")
                }
                source = t
            case "--size":
                guard mode == .write else { return .usage("--size belongs to write") }
                guard let v = value(flag), let n = UInt64(v) else { return .usage("--size needs a number") }
                size = n
            case "--sha256":
                guard mode == .write else { return .usage("--sha256 belongs to write") }
                guard let v = value(flag), isLowercaseSHA256(v) else { return .usage("--sha256 needs 64 lowercase hex digits") }
                sha = v
            case "--protocol":
                guard let v = value(flag), let n = Int(v) else { return .usage("--protocol needs a number") }
                proto = n
            case "--no-verify":
                guard mode != .read else { return .usage("--no-verify does not apply to read") }
                verify = false
            case "--expand":
                guard mode == .write else { return .usage("--expand belongs to write") }
                expand = true
            case "--force-unmount":
                guard mode == .read else { return .usage("--force-unmount belongs to read") }
                forceUnmount = true
            case "--hash-only":
                guard mode == .read else { return .usage("--hash-only belongs to read") }
                hashOnly = true
            case "--no-eject":
                guard mode != .read else { return .usage("--no-eject does not apply to read") }
                noEject = true
            default: return .usage("unknown argument \(flag)")
            }
            index += 1
        }
        guard let proto else { return .usage("missing --protocol") }
        guard proto == version else { return .usage("unsupported protocol \(proto)") }
        // An expand grows a card only after the write has been proven to be the image (design §4 step 1).
        if expand && !verify { return .usage("--expand needs the write to be verified; do not combine it with --no-verify") }

        // Targets: at least one, at most eight, no drive twice, and the clone source is never a target.
        func targetProblem() -> String? {
            if targets.isEmpty { return "at least one --target is required" }
            if targets.count > flashMaximumTargets { return "at most \(flashMaximumTargets) targets" }
            if Set(targets.map(\.device)).count != targets.count { return "a disk is named twice" }
            if let source, targets.contains(where: { $0.device == source.device }) { return "the source disk is also a target" }
            return nil
        }

        switch mode {
        case .write:
            guard let size, let sha else { return .usage("write needs --size and --sha256") }
            if let problem = targetProblem() { return .usage(problem) }
            return .write(FlashWriteArgs(targets: targets, size: size, sha256: sha, verify: verify,
                                         protocolVersion: proto, noEject: noEject, expand: expand))
        case .read:
            guard let source else { return .usage("read needs --source") }
            return .read(FlashReadArgs(source: source, forceUnmount: forceUnmount, hashOnly: hashOnly,
                                       protocolVersion: proto))
        case .clone:
            guard let source else { return .usage("clone needs --source") }
            if let problem = targetProblem() { return .usage(problem) }
            return .clone(FlashCloneArgs(source: source, targets: targets, verify: verify,
                                         protocolVersion: proto, noEject: noEject))
        }
    }
}

/// What the password dialog says the elevation is for. Display only.
enum FlashAction: String, Equatable {
    case erase, read, clone
}

/// The exact elevation command the app runs (design §2). `-k` with a command ignores cached
/// credentials and does not create one, so no sudo timestamp outlives the flash; there is no `-E`.
enum FlashElevation {
    static let sudoPath = "/usr/bin/sudo"

    private static func prefix(_ helperPath: String, _ mode: String) -> [String] {
        [sudoPath, "-k", "-A", "-p", FlashProtocol.askpassPrompt, "--", helperPath, mode]
    }

    static func argv(helperPath: String, args: FlashWriteArgs) -> [String] {
        var out = prefix(helperPath, "write")
        for target in args.targets { out += ["--target", target.argument] }
        out += ["--size", String(args.size),
                "--sha256", args.sha256]
        if !args.verify { out.append("--no-verify") }
        if args.expand { out.append("--expand") }
        out += ["--protocol", String(args.protocolVersion)]
        return out
    }

    static func argv(helperPath: String, read args: FlashReadArgs) -> [String] {
        var out = prefix(helperPath, "read") + ["--source", args.source.argument]
        if args.forceUnmount { out.append("--force-unmount") }
        if args.hashOnly { out.append("--hash-only") }
        out += ["--protocol", String(args.protocolVersion)]
        return out
    }

    static func argv(helperPath: String, clone args: FlashCloneArgs) -> [String] {
        var out = prefix(helperPath, "clone") + ["--source", args.source.argument]
        for target in args.targets { out += ["--target", target.argument] }
        if !args.verify { out.append("--no-verify") }
        out += ["--protocol", String(args.protocolVersion)]
        return out
    }

    /// `driveLabel` ("SanDisk Ultra, 32 GB") is shown in the password dialog and used for nothing else;
    /// `action` selects the dialog's verb from a fixed table.
    static func environment(helperPath: String, driveLabel: String, action: FlashAction = .erase) -> [String: String] {
        ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "SUDO_ASKPASS": helperPath, "LANG": "en_US.UTF-8",
         "LUSKO_FLASH_DRIVE": driveLabel, "LUSKO_FLASH_ACTION": action.rawValue]
    }

    /// The dialog's phrase for each action. The environment value is looked up here and never
    /// interpolated: anything not in the table gets the erase wording.
    static let actionPhrases: [String: String] = [
        "erase": "erase %@",
        "read": "read %@",
        "clone": "erase %@ and copy a drive onto it",
    ]

    /// The password dialog's AppleScript. The label comes from a drive's own name, so it is
    /// reduced to printable characters that cannot close the string literal, and capped.
    /// `action` is the raw `LUSKO_FLASH_ACTION` value (display only, whitelisted).
    static func askpassScript(driveLabel: String, action: String? = nil) -> String {
        let kept = driveLabel.unicodeScalars.filter {
            $0.value >= 0x20 && $0.value != 0x7f && $0 != "\"" && $0 != "\\"
        }
        let safe = String(String.UnicodeScalarView(kept.prefix(80)))
        let what = safe.isEmpty ? "the selected drive" : safe
        let phrase = (actionPhrases[action ?? ""] ?? actionPhrases["erase"]!).replacingOccurrences(of: "%@", with: what)
        return "text returned of (display dialog \"Lusko needs your password to \(phrase).\" "
            + "default answer \"\" with hidden answer with icon caution with title \"Lusko Flash\" "
            + "buttons {\"Cancel\", \"OK\"} default button \"OK\" cancel button \"Cancel\")"
    }
}

/// One line of the helper's event channel (stdout for write/clone, stderr for read). The app ignores
/// any line not starting `{"v":2,`.
enum FlashEvent: Equatable {
    case phase(String)
    case progress(phase: String, done: UInt64, total: UInt64)
    case result(written: UInt64, sha256: String, verified: Bool)
    case error(code: String, message: String, wrote: UInt64)
    /// Multi-target (v2): one drive's result.
    case deviceResult(dev: String, written: UInt64, sha256: String, verified: Bool)
    /// Multi-target (v2): one drive dropped out (`state` is "failed"); the others carry on.
    case target(dev: String, state: String, code: String, message: String, wrote: UInt64)
    /// `read` (v2): the whole drive was read; `bytes` is the medium size, `sha256` the hash of the stream.
    case readResult(bytes: UInt64, sha256: String)
}

enum FlashJSON {
    static let linePrefix = "{\"v\":2,"

    /// Hand-written so "v" always leads and the line is byte-stable.
    static func encode(_ event: FlashEvent) -> String {
        switch event {
        case .phase(let phase):
            return linePrefix + "\"t\":\"phase\",\"p\":\(quote(phase))}"
        case .progress(let phase, let done, let total):
            return linePrefix + "\"t\":\"progress\",\"p\":\(quote(phase)),\"done\":\(done),\"total\":\(total)}"
        case .result(let written, let sha, let verified):
            return linePrefix + "\"t\":\"result\",\"written\":\(written),\"sha256\":\(quote(sha)),\"verified\":\(verified)}"
        case .error(let code, let message, let wrote):
            return linePrefix + "\"t\":\"error\",\"code\":\(quote(code)),\"msg\":\(quote(message)),\"wrote\":\(wrote)}"
        case .deviceResult(let dev, let written, let sha, let verified):
            return linePrefix + "\"t\":\"result\",\"dev\":\(quote(dev)),\"written\":\(written),\"sha256\":\(quote(sha)),\"verified\":\(verified)}"
        case .target(let dev, let state, let code, let message, let wrote):
            return linePrefix + "\"t\":\"target\",\"dev\":\(quote(dev)),\"state\":\(quote(state)),\"code\":\(quote(code)),\"msg\":\(quote(message)),\"wrote\":\(wrote)}"
        case .readResult(let bytes, let sha):
            return linePrefix + "\"t\":\"result\",\"read\":\(bytes),\"sha256\":\(quote(sha))}"
        }
    }

    private static func quote(_ text: String) -> String {
        var out = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 { out += String(format: "\\u%04x", scalar.value) } else { out.unicodeScalars.append(scalar) }
            }
        }
        return out + "\""
    }

    static func decode(line: String) -> FlashEvent? {
        guard line.hasPrefix(linePrefix),
              let object = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
              (object["v"] as? Int) == 2, let kind = object["t"] as? String else { return nil }
        func number(_ key: String) -> UInt64? { (object[key] as? NSNumber)?.uint64Value }
        switch kind {
        case "phase":
            return (object["p"] as? String).map(FlashEvent.phase)
        case "progress":
            guard let p = object["p"] as? String, let done = number("done"), let total = number("total") else { return nil }
            return .progress(phase: p, done: done, total: total)
        case "result":
            guard let sha = object["sha256"] as? String else { return nil }
            if let bytes = number("read") { return .readResult(bytes: bytes, sha256: sha) }
            guard let written = number("written"), let verified = object["verified"] as? Bool else { return nil }
            if let dev = object["dev"] as? String { return .deviceResult(dev: dev, written: written, sha256: sha, verified: verified) }
            return .result(written: written, sha256: sha, verified: verified)
        case "error":
            guard let code = object["code"] as? String, let msg = object["msg"] as? String,
                  let wrote = number("wrote") else { return nil }
            return .error(code: code, message: msg, wrote: wrote)
        case "target":
            guard let dev = object["dev"] as? String, let state = object["state"] as? String,
                  let code = object["code"] as? String, let msg = object["msg"] as? String,
                  let wrote = number("wrote") else { return nil }
            return .target(dev: dev, state: state, code: code, message: msg, wrote: wrote)
        default:
            return nil
        }
    }
}
