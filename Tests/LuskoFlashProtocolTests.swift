// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I1 + I7.1: the app <-> helper contract (argv, the exact sudo command line, JSON lines, exit
// codes), protocol v2. Every expectation is a literal. Mutations in Tests/LuskoFlashMutations.sh.

import Foundation

enum LuskoFlashProtocolTests {
    static let sha = "f0b65d997937764656ea93a270f9df706fff64c59552ef5dd3b736847b802504"

    static var args: FlashWriteArgs {
        FlashWriteArgs(device: "disk4", registryID: 4_294_971_234, mediaBytes: 31_914_983_424, size: 4_294_967_296,
                       sha256: sha, verify: true, protocolVersion: 2)
    }

    static func parse(_ extra: [String]) -> FlashProtocol.Parsed {
        FlashProtocol.parse(argv: ["lusko-flash", "write"] + extra)
    }

    static func parseAny(_ mode: String, _ extra: [String]) -> FlashProtocol.Parsed {
        FlashProtocol.parse(argv: ["lusko-flash", mode] + extra)
    }

    static func isUsage(_ p: FlashProtocol.Parsed) -> Bool { if case .usage = p { return true } else { return false } }

    static let full = ["--target", "disk4:4294971234:31914983424",
                       "--size", "4294967296", "--sha256", sha, "--protocol", "2"]

    static func run(_ suite: TestSuite) -> Int {
        var count = 0
        func named(_ name: String, _ body: () -> Void) { count += 1; suite.run(name, body) }

        named("FlashProtocol.testDeviceMustBeWholeDiskName") {  // M13
            for good in ["disk0", "disk4", "disk12", "disk999"] {
                suite.expect(FlashProtocol.isWholeDiskName(good), "\(good) is a whole-disk name")
            }
            for bad in ["", "disk", "disk4s1", "disk4s", "/dev/disk4", "/dev/rdisk4", "rdisk4", "Disk4", "disk 4", "disk4\n",
                        "disk4 ", "../disk4", "disk-1", "disk4/", "disk٤", "disk99999999999999999999"] {
                suite.expect(!FlashProtocol.isWholeDiskName(bad), "\(bad.debugDescription) is not a whole-disk name")
            }
            for bad in ["disk4s1:1:1", "/dev/disk4:1:1", "rdisk4:1:1", "disk4;rm:1:1"] {
                var argv = full; argv[1] = bad
                suite.expect(isUsage(parse(argv)), "parse refuses --target \(bad)")
            }
        }

        named("FlashProtocol.testTargetSyntax") {
            suite.expect(FlashProtocol.parseTarget("disk4:4294971234:31914983424")
                         == FlashTarget(device: "disk4", registryID: 4_294_971_234, mediaBytes: 31_914_983_424), "the canonical target")
            for bad in ["", "disk4", "disk4:1", "disk4:1:2:3", "disk4::2", "disk4:1:", "disk4:-1:2", "disk4:+1:2", "disk4:1:2x",
                        "disk4: 1:2", ":1:2", "disk4s1:1:2", "disk4:1.0:2", "disk4:99999999999999999999:2"] {
                suite.expect(FlashProtocol.parseTarget(bad) == nil, "\(bad.debugDescription) is not a target")
            }
        }

        named("FlashProtocol.testParseRoundTrip") {
            suite.expect(parse(full) == .write(args), "the canonical argv parses to the canonical request")
            suite.expect(parse(full + ["--no-verify"]) == .write({ var a = args; a.verify = false; return a }()), "--no-verify turns verify off")
            suite.expect(parse(full + ["--no-eject"]) == .write({ var a = args; a.noEject = true; return a }()), "--no-eject is parsed")
            suite.expect(parse(full + ["--expand"]) == .write({ var a = args; a.expand = true; return a }()), "--expand is parsed")
            suite.expect(FlashProtocol.parse(argv: ["lusko-flash", "--protocol-version"]) == .protocolVersion, "--protocol-version")
            suite.expect(FlashProtocol.parse(argv: ["lusko-flash", "MIXER_FLASH_ASKPASS"]) == .askpass, "askpass mode is exactly argv[1] == the prompt")
            suite.expect(FlashProtocol.parse(argv: ["lusko-flash", "MIXER_FLASH_ASKPASS", "x"]) != .askpass, "askpass takes no extra arguments")
            suite.expect(FlashProtocol.parse(argv: ["lusko-flash", "Password:"]) != .askpass, "another prompt string is not askpass mode")
        }

        named("FlashProtocol.testRejectionTable") {
            suite.expect(isUsage(FlashProtocol.parse(argv: ["lusko-flash"])), "no arguments")
            suite.expect(isUsage(FlashProtocol.parse(argv: ["lusko-flash", "erase"])), "unknown mode")
            suite.expect(isUsage(parse([])), "write with nothing")
            suite.expect(isUsage(parse(full + ["--force"])), "unknown flag")
            suite.expect(isUsage(parse(Array(full.dropLast(2)))), "missing --protocol")
            suite.expect(isUsage(parse(["--target", "disk4:1:2"])), "missing everything else")
            suite.expect(isUsage(parse(full.map { $0 == "4294967296" ? "4GB" : $0 })), "non-numeric size")
            suite.expect(isUsage(parse(full.map { $0 == sha ? sha.uppercased() : $0 })), "uppercase sha")
            suite.expect(isUsage(parse(full.map { $0 == sha ? String(sha.dropLast()) : $0 })), "63-digit sha")
            suite.expect(isUsage(parse(full.map { $0 == sha ? String(sha.dropLast()) + "g" : $0 })), "non-hex sha")
            suite.expect(isUsage(parse(full.map { $0 == "2" ? "1" : $0 })), "the old protocol version is refused")
            suite.expect(isUsage(parse(full.map { $0 == "2" ? "3" : $0 })), "a newer protocol version is refused")
            suite.expect(isUsage(parse(full + ["--target"])), "a flag with no value")
            suite.expect(isUsage(parse(["--device", "disk4", "--registry-id", "1", "--media-bytes", "2", "--size", "4294967296",
                                        "--sha256", sha, "--protocol", "2"])), "v1's --device argv no longer exists")
            suite.expect(isUsage(parse(full + ["--source", "disk5:1:2"])), "write takes no --source")
            suite.expect(isUsage(parse(full + ["--hash-only"])) && isUsage(parse(full + ["--force-unmount"])), "read-only flags are refused on write")
        }

        named("FlashProtocol.testMultiTargetLimits") {
            func targets(_ n: Int) -> [String] {
                (0..<n).flatMap { ["--target", "disk\(10 + $0):\(100 + $0):4000000"] }
            }
            let tail = ["--size", "1000", "--sha256", sha, "--protocol", "2"]
            if case .write(let w) = parse(targets(8) + tail) {
                suite.expect(w.targets.count == 8 && w.targets[7].device == "disk17" && w.targets[7].registryID == 107, "eight targets, in order")
            } else { suite.expect(false, "eight targets parse") }
            suite.expect(isUsage(parse(targets(9) + tail)), "nine targets are refused")
            suite.expect(isUsage(parse(tail)), "no target is refused")
            suite.expect(isUsage(parse(["--target", "disk4:1:4000000", "--target", "disk4:2:4000000"] + tail)), "the same disk twice is refused")
        }

        named("FlashProtocol.testReadAndCloneArgv") {
            let read = parseAny("read", ["--source", "disk5:77:64000000", "--protocol", "2"])
            suite.expect(read == .read(FlashReadArgs(source: FlashTarget(device: "disk5", registryID: 77, mediaBytes: 64_000_000),
                                                     forceUnmount: false, hashOnly: false, protocolVersion: 2)), "read parses")
            suite.expect(parseAny("read", ["--source", "disk5:77:64000000", "--force-unmount", "--hash-only", "--protocol", "2"])
                         == .read(FlashReadArgs(source: FlashTarget(device: "disk5", registryID: 77, mediaBytes: 64_000_000),
                                                forceUnmount: true, hashOnly: true, protocolVersion: 2)), "read flags parse")
            for bad: [String] in [["--protocol", "2"], ["--source", "disk5:77:64000000"], ["--source", "disk5s1:1:2", "--protocol", "2"],
                                 ["--target", "disk5:77:64000000", "--protocol", "2"],
                                 ["--source", "disk5:77:64000000", "--no-verify", "--protocol", "2"],
                                 ["--source", "disk5:77:64000000", "--no-eject", "--protocol", "2"],
                                 ["--source", "disk5:77:64000000", "--size", "1", "--protocol", "2"],
                                 ["--source", "disk5:77:64000000", "--source", "disk6:1:2", "--protocol", "2"]] {
                suite.expect(isUsage(parseAny("read", bad)), "read refuses \(bad)")
            }
            let clone = parseAny("clone", ["--source", "disk5:77:64000000", "--target", "disk4:12:64000000", "--target", "disk6:13:128000000",
                                           "--no-verify", "--protocol", "2"])
            suite.expect(clone == .clone(FlashCloneArgs(source: FlashTarget(device: "disk5", registryID: 77, mediaBytes: 64_000_000),
                                                        targets: [FlashTarget(device: "disk4", registryID: 12, mediaBytes: 64_000_000),
                                                                  FlashTarget(device: "disk6", registryID: 13, mediaBytes: 128_000_000)],
                                                        verify: false, protocolVersion: 2)), "clone parses")
            suite.expect(isUsage(parseAny("clone", ["--target", "disk4:12:64000000", "--protocol", "2"])), "clone needs a source")
            suite.expect(isUsage(parseAny("clone", ["--source", "disk5:77:64000000", "--protocol", "2"])), "clone needs a target")
            suite.expect(isUsage(parseAny("clone", ["--source", "disk5:77:64000000", "--target", "disk4:1:2", "--size", "5", "--protocol", "2"])), "clone takes no --size")
            if case .clone(let c) = clone {
                suite.expect(c.requests.map(\.imageBytes) == [64_000_000, 64_000_000],
                             "each target is judged against the source's whole medium")
            } else { suite.expect(false, "clone parsed") }
        }

        named("FlashProtocol.testSourceNotTarget") {  // B19
            let bad = parseAny("clone", ["--source", "disk5:77:64000000", "--target", "disk4:12:64000000", "--target", "disk5:77:64000000",
                                         "--protocol", "2"])
            suite.expect(isUsage(bad), "the clone source cannot also be a target: \(bad)")
            suite.expect(isUsage(parseAny("clone", ["--source", "disk5:77:64000000", "--target", "disk5:99:64000000", "--protocol", "2"])),
                         "nor under another identity")
            suite.expect(!isUsage(parseAny("clone", ["--source", "disk5:77:64000000", "--target", "disk6:77:64000000", "--protocol", "2"])),
                         "a different disk is fine")
        }

        named("FlashProtocol.testReadNoForce") {  // B5
            suite.expect(FlashProtocol.unmountArguments(mode: .read, device: "disk5", forceUnmount: false) == ["unmountDisk", "/dev/disk5"],
                         "a read does not force-unmount by default")
            suite.expect(FlashProtocol.unmountArguments(mode: .read, device: "disk5", forceUnmount: true) == ["unmountDisk", "force", "/dev/disk5"],
                         "unless the user asked")
            suite.expect(FlashProtocol.unmountArguments(mode: .write, device: "disk4", forceUnmount: false) == ["unmountDisk", "force", "/dev/disk4"],
                         "a write always forces (the user chose to erase)")
        }

        named("FlashElevation.testArgvIsExact") {  // M14
            let expected = ["/usr/bin/sudo", "-k", "-A", "-p", "MIXER_FLASH_ASKPASS", "--",
                            "/Applications/Lusko.app/Contents/Helpers/lusko-flash", "write",
                            "--target", "disk4:4294971234:31914983424",
                            "--size", "4294967296", "--sha256", sha, "--protocol", "2"]
            suite.expect(FlashElevation.argv(helperPath: "/Applications/Lusko.app/Contents/Helpers/lusko-flash", args: args) == expected,
                         "the sudo command line is exactly the documented one")
            var noVerify = args; noVerify.verify = false
            let withFlag = FlashElevation.argv(helperPath: "/h", args: noVerify)
            suite.expect(withFlag == ["/usr/bin/sudo", "-k", "-A", "-p", "MIXER_FLASH_ASKPASS", "--", "/h", "write",
                                      "--target", "disk4:4294971234:31914983424",
                                      "--size", "4294967296", "--sha256", sha, "--no-verify", "--protocol", "2"],
                         "--no-verify sits before --protocol: \(withFlag)")
            var two = args
            two.targets.append(FlashTarget(device: "disk6", registryID: 9, mediaBytes: 16_000_000_000))
            two.expand = true
            suite.expect(FlashElevation.argv(helperPath: "/h", args: two) ==
                         ["/usr/bin/sudo", "-k", "-A", "-p", "MIXER_FLASH_ASKPASS", "--", "/h", "write",
                          "--target", "disk4:4294971234:31914983424", "--target", "disk6:9:16000000000",
                          "--size", "4294967296", "--sha256", sha, "--expand", "--protocol", "2"],
                         "targets repeat in order; --expand sits before --protocol")
            suite.expect(!expected.contains("-E") && !expected.contains("--preserve-env"), "no environment is carried through sudo")
            suite.expect(FlashElevation.environment(helperPath: "/h", driveLabel: "Stick, 32 GB") ==
                         ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "SUDO_ASKPASS": "/h", "LANG": "en_US.UTF-8",
                          "LUSKO_FLASH_DRIVE": "Stick, 32 GB", "LUSKO_FLASH_ACTION": "erase"],
                         "the environment is three fixed variables plus the dialog's drive label and action")
            suite.expect(FlashElevation.environment(helperPath: "/h", driveLabel: "x", action: .clone)["LUSKO_FLASH_ACTION"] == "clone",
                         "the action rides in the environment")
            // What the app builds must be accepted by what the helper parses.
            suite.expect(FlashProtocol.parse(argv: ["lusko-flash"] + Array(expected.dropFirst(7))) == .write(args),
                         "the helper accepts exactly what the app sends")
            suite.expect(FlashProtocol.parse(argv: ["lusko-flash"] + Array(FlashElevation.argv(helperPath: "/h", args: two).dropFirst(7))) == .write(two),
                         "and the multi-target line too")
        }

        named("FlashElevation.testReadAndCloneArgvAreExactAndParse") {
            let readArgs = FlashReadArgs(source: FlashTarget(device: "disk5", registryID: 77, mediaBytes: 64_000_000),
                                         forceUnmount: false, hashOnly: false, protocolVersion: 2)
            let readLine = FlashElevation.argv(helperPath: "/h", read: readArgs)
            suite.expect(readLine == ["/usr/bin/sudo", "-k", "-A", "-p", "MIXER_FLASH_ASKPASS", "--", "/h", "read",
                                      "--source", "disk5:77:64000000", "--protocol", "2"], "read line: \(readLine)")
            var forced = readArgs; forced.forceUnmount = true; forced.hashOnly = true
            suite.expect(FlashElevation.argv(helperPath: "/h", read: forced) ==
                         ["/usr/bin/sudo", "-k", "-A", "-p", "MIXER_FLASH_ASKPASS", "--", "/h", "read",
                          "--source", "disk5:77:64000000", "--force-unmount", "--hash-only", "--protocol", "2"], "read flags")
            suite.expect(FlashProtocol.parse(argv: ["lusko-flash"] + Array(readLine.dropFirst(7))) == .read(readArgs), "read round trip")
            let cloneArgs = FlashCloneArgs(source: FlashTarget(device: "disk5", registryID: 77, mediaBytes: 64_000_000),
                                           targets: [FlashTarget(device: "disk4", registryID: 12, mediaBytes: 64_000_000)],
                                           verify: false, protocolVersion: 2)
            let cloneLine = FlashElevation.argv(helperPath: "/h", clone: cloneArgs)
            suite.expect(cloneLine == ["/usr/bin/sudo", "-k", "-A", "-p", "MIXER_FLASH_ASKPASS", "--", "/h", "clone",
                                       "--source", "disk5:77:64000000", "--target", "disk4:12:64000000", "--no-verify", "--protocol", "2"],
                         "clone line: \(cloneLine)")
            suite.expect(FlashProtocol.parse(argv: ["lusko-flash"] + Array(cloneLine.dropFirst(7))) == .clone(cloneArgs), "clone round trip")
        }

        named("FlashElevation.testAskpassDialogTextCannotBeInjected") {
            let plain = FlashElevation.askpassScript(driveLabel: "SanDisk Ultra, 32 GB")
            let expectedPlain = "text returned of (display dialog \"Lusko needs your password to erase SanDisk Ultra, 32 GB.\" "
                + "default answer \"\" with hidden answer with icon caution with title \"Lusko Flash\" "
                + "buttons {\"Cancel\", \"OK\"} default button \"OK\" cancel button \"Cancel\")"
            suite.expect(plain == expectedPlain, "the dialog text is exact: \(plain)")
            let hostile = FlashElevation.askpassScript(driveLabel: "x\" & (do shell script \"id\") & \"\\\n y")
            suite.expect(!hostile.contains("script \"id\"") && hostile.contains("erase x & (do shell script id) &  y."),
                         "quotes, backslashes and newlines are removed from a drive's name: \(hostile)")
            suite.expect(FlashElevation.askpassScript(driveLabel: "").contains("erase the selected drive."), "an empty label has a fallback")
            let long = FlashElevation.askpassScript(driveLabel: String(repeating: "a", count: 500))
            suite.expect(long.contains(String(repeating: "a", count: 80) + ".") && !long.contains(String(repeating: "a", count: 81)),
                         "the label is capped at 80 characters")
        }

        named("FlashElevation.testActionWhitelist") {  // B20
            func said(_ action: String?) -> String { FlashElevation.askpassScript(driveLabel: "Stick", action: action) }
            suite.expect(said("erase").contains("password to erase Stick.\""), "erase: \(said("erase"))")
            suite.expect(said("read").contains("password to read Stick.\""), "read: \(said("read"))")
            suite.expect(said("clone").contains("password to erase Stick and copy a drive onto it.\""), "clone: \(said("clone"))")
            suite.expect(said(nil) == FlashElevation.askpassScript(driveLabel: "Stick"), "no action is the erase wording")
            for hostile in ["do shell script \"id\"", "format", "erase\" & (do shell script \"id\") & \"", "READ", "read ", ""] {
                suite.expect(said(hostile) == said("erase"), "an action that is not in the table gets the erase wording: \(hostile.debugDescription)")
            }
        }

        named("FlashProtocol.testJSONLinesAreStableAndPrefixed") {
            let cases: [(FlashEvent, String)] = [
                (.phase("write"), #"{"v":2,"t":"phase","p":"write"}"#),
                (.progress(phase: "verify", done: 5, total: 10), #"{"v":2,"t":"progress","p":"verify","done":5,"total":10}"#),
                (.result(written: 4_194_304, sha256: "ab", verified: true), #"{"v":2,"t":"result","written":4194304,"sha256":"ab","verified":true}"#),
                (.error(code: "refused", message: "boot disk", wrote: 0), #"{"v":2,"t":"error","code":"refused","msg":"boot disk","wrote":0}"#),
                (.deviceResult(dev: "disk4", written: 4_194_304, sha256: "ab", verified: true),
                 #"{"v":2,"t":"result","dev":"disk4","written":4194304,"sha256":"ab","verified":true}"#),
                (.target(dev: "disk4", state: "failed", code: "io", message: "write failed", wrote: 1_048_576),
                 #"{"v":2,"t":"target","dev":"disk4","state":"failed","code":"io","msg":"write failed","wrote":1048576}"#),
                (.readResult(bytes: 67_108_864, sha256: "cd"), #"{"v":2,"t":"result","read":67108864,"sha256":"cd"}"#),
            ]
            for (event, line) in cases {
                suite.expect(FlashJSON.encode(event) == line, "encode: \(FlashJSON.encode(event))")
                suite.expect(FlashJSON.decode(line: line) == event, "decode: \(line)")
                suite.expect(line.hasPrefix(#"{"v":2,"#), "every line starts with the v2 prefix")
                suite.expect(line.utf8.count < 512, "every line fits one atomic write")
            }
            let tricky = FlashEvent.error(code: "io", message: "quote \" slash \\ newline \n tab \t bell \u{07}", wrote: 7)
            let encoded = FlashJSON.encode(tricky)
            suite.expect(!encoded.contains("\n") && FlashJSON.decode(line: encoded) == tricky, "escaping survives a round trip: \(encoded)")
        }

        named("FlashProtocol.testForeignLinesAreIgnored") {
            suite.expect(FlashJSON.decode(line: "Sorry, try again.") == nil, "sudo's own text")
            suite.expect(FlashJSON.decode(line: #"{"v":1,"t":"phase","p":"write"}"#) == nil, "the old protocol version")
            suite.expect(FlashJSON.decode(line: #"{"v":3,"t":"phase","p":"write"}"#) == nil, "a newer protocol version")
            suite.expect(FlashJSON.decode(line: #"{"t":"phase","v":2,"p":"write"}"#) == nil, "v must lead")
            suite.expect(FlashJSON.decode(line: #"{"v":2,"t":"mystery"}"#) == nil, "unknown event type")
            suite.expect(FlashJSON.decode(line: #"{"v":2,"t":"progress","p":"write","done":1}"#) == nil, "incomplete event")
            suite.expect(FlashJSON.decode(line: #"{"v":2,"t":"target","dev":"disk4","state":"failed"}"#) == nil, "incomplete target event")
            suite.expect(FlashJSON.decode(line: "") == nil, "empty line")
        }

        named("FlashProtocol.testExitCodesAreTheDocumentedNumbers") {
            suite.expect(FlashExit.ok.rawValue == 0 && FlashExit.usage.rawValue == 2 && FlashExit.refused.rawValue == 3
                         && FlashExit.identityMismatch.rawValue == 4 && FlashExit.ioError.rawValue == 5
                         && FlashExit.cancelledOrShortInput.rawValue == 6 && FlashExit.verifyMismatch.rawValue == 7
                         && FlashExit.ejectFailed.rawValue == 8 && FlashExit.partial.rawValue == 9
                         && FlashExit.notExpanded.rawValue == 10, "exit codes 0,2,3,4,5,6,7,8,9,10 (10 is reserved for I8.4)")
            suite.expect(FlashRefusal.boot.rawValue == "boot" && FlashRefusal.internal.rawValue == "internal"
                         && FlashRefusal.virtual.rawValue == "virtual" && FlashRefusal.tooSmall.rawValue == "tooSmall"
                         && FlashRefusal.identity.rawValue == "identity" && FlashRefusal.empty.rawValue == "empty",
                         "refusal reasons are the strings the device tests assert")
            suite.expect(FlashProtocol.version == 2, "this is protocol 2")
        }

        return count
    }
}
