// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I7.5: a test driver that runs the APP's real `BackupPipeline` (preflight, read session, raw writer,
// shrink, compress, decode-back verify, sidecars) against a REAL helper binary and a REAL device, with one
// change: the launcher drops the `sudo -k -A -p … --` prefix and runs the helper as the current, non-root
// user. A non-root helper can only open a device the user already owns, which is why
// Tests/LuskoFlashBackupDeviceTests.sh may only point this at `hdiutil attach` disk images.
// Built by `Tools/lusko-flash-helper.sh build-backup-probe`; used by the device script.
//
//   lusko-flash-backup-probe <helper> <disk> <registry-id> <media-bytes> <dest-dir> <name> <format>
//                            [--shrink <e2fsck> <resize2fs>] [--keep-raw] [--extra-mib N]
//                            [--cancel-after-bytes N] [--no-remount]
//
// <format> is a file extension (img, img.xz, tar.xz, zip, 7z, ...). Prints ONE result line:
//   result=completed artifact=… artifactBytes=N artifactSha=H imageSha=H imageBytes=N shrunk=bool repaired=bool kept=a,b note=…
//   result=failed stage=… message=… kept=…        result=cancelled stage=… kept=…
// and exits 0 / 1 / 2 accordingly (70 for a usage error).

import Foundation

setvbuf(stdout, nil, _IOLBF, 0)

/// Runs `<helper> read …` directly: argv[7...] of the sudo line are the helper's own arguments.
final class DirectReadLauncher: BackupReadLaunching {
    let helper: String
    let inner = BackupReadSystemLauncher()
    init(helper: String) { self.helper = helper }

    func launch(argv: [String], environment: [String: String],
                onData: @escaping (UnsafeRawBufferPointer) -> Bool,
                onEventLine: @escaping (String) -> Void) throws -> BackupReadProcess {
        guard argv.count > 7, argv[0] == "/usr/bin/sudo", argv[5] == "--", argv[7] == "read" else {
            fputs("probe: the pipeline built an unexpected argv: \(argv)\n", stderr)
            exit(70)
        }
        // Only the TESTING build honours this; it lets the helper read an `hdiutil attach` disk image.
        let env = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8", "LUSKO_FLASH_ALLOW_DISK_IMAGE": "1"]
        return try inner.launch(argv: [helper] + Array(argv.dropFirst(7)), environment: env, onData: onData, onEventLine: onEventLine)
    }
}

func usage() -> Never {
    fputs("usage: lusko-flash-backup-probe <helper> <disk> <registry-id> <media-bytes> <dest-dir> <name> <format> [--shrink <e2fsck> <resize2fs>] [--keep-raw] [--extra-mib N] [--cancel-after-bytes N] [--no-remount]\n", stderr)
    exit(70)
}

let arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.count >= 7, let registry = UInt64(arguments[2]), let media = UInt64(arguments[3]),
      let format = BackupArchiveFormat.allCases.first(where: { $0.fileExtension == arguments[6] }) else { usage() }

var request = BackupRequest(source: FlashTarget(device: arguments[1], registryID: registry, mediaBytes: media),
                            sourceLabel: "Probe disk image", helperPath: arguments[0], destinationDirectory: arguments[4],
                            baseName: arguments[5], format: format, shrink: false)
request.afterwards = .nothing
var helpers: LuskoFlashE2fsHelpers?
var cancelAfter: UInt64?
var index = 7
while index < arguments.count {
    switch arguments[index] {
    case "--shrink":
        guard index + 2 < arguments.count else { usage() }
        helpers = LuskoFlashE2fsHelpers(e2fsck: URL(fileURLWithPath: arguments[index + 1]), resize2fs: URL(fileURLWithPath: arguments[index + 2]))
        request.shrink = true
        index += 2
    case "--keep-raw": request.keepRaw = true
    case "--extra-mib":
        guard index + 1 < arguments.count, let value = Int(arguments[index + 1]) else { usage() }
        request.extraFreeMiB = value
        index += 1
    case "--cancel-after-bytes":
        guard index + 1 < arguments.count, let value = UInt64(arguments[index + 1]) else { usage() }
        cancelAfter = value
        index += 1
    case "--no-remount": request.afterwards = .nothing
    default: usage()
    }
    index += 1
}

let pipeline = BackupPipeline(launcher: DirectReadLauncher(helper: arguments[0]), e2fs: helpers)
var cancelled = false
let result = pipeline.run(request) { progress in
    if let cancelAfter, progress.stage == .reading, progress.bytesDone >= cancelAfter, !cancelled {
        cancelled = true
        pipeline.cancel()
    }
}

func list(_ paths: [String]) -> String { paths.isEmpty ? "-" : paths.joined(separator: ",") }

switch result {
case .completed(let done):
    print("result=completed artifact=\(done.artifactPath) artifactBytes=\(done.artifactBytes) artifactSha=\(done.artifactSHA256) imageSha=\(done.imageSHA256) imageBytes=\(done.imageBytes) shrunk=\(done.shrunk) repaired=\(done.repaired) kept=\(list(done.keptImages)) note=\(done.shrinkNote ?? "-")")
    exit(0)
case .failed(let failure):
    print("result=failed stage=\(failure.stage.rawValue) message=\(failure.message) kept=\(list(failure.keptImages))")
    exit(1)
case .cancelled(let cancellation):
    print("result=cancelled stage=\(cancellation.stage.rawValue) kept=\(list(cancellation.keptImages))")
    exit(2)
}
