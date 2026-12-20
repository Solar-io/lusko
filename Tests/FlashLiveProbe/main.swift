// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I5: a test driver for the app's LIVE effects (Features/Flash/Live/LuskoFlashEffects.swift)
// against the real system. It never writes a disk and never runs sudo:
//
//   catalog <image-bytes>        the app's real drive list (diskutil + IOKit + the shared policy)
//   identity <disk>              the IOKit registry id and media size the helper compares
//   dissent <disk> <device>      DiskArbitration mount dissent: mount <device> while dissenting, then after
//   sleep                        the IOPMAssertion is visible to `pmset` while held, and gone after release
//
// Built by `Tools/lusko-flash-helper.sh build-live-probe`; used by Tests/LuskoFlashDeviceTests.sh on
// a test Mac, which only ever points `dissent` at a disk image it attached itself.

import Foundation

setvbuf(stdout, nil, _IOLBF, 0)
let args = CommandLine.arguments
let runner = FlashSystemRunner()

func pmsetShowsAssertion() -> Bool {
    guard let out = runner.run(["/usr/bin/pmset", "-g", "assertions"]) else { return false }
    return String(decoding: out, as: UTF8.self).contains("Lusko Flash probe")
}

switch args.count > 1 ? args[1] : "" {
case "catalog":
    guard args.count > 2, let bytes = UInt64(args[2]) else { fputs("usage: catalog <image-bytes>\n", stderr); exit(64) }
    let catalog = FlashDriveCatalog(runner: runner, identity: FlashIOKitIdentity.identity)
    switch catalog.scan(imageBytes: bytes, sourceWholeDisks: []) {
    case .unavailable(let why):
        print("unavailable: \(why)")
    case .drives(let rows):
        for row in rows {
            print("row id=\(row.id) name=\(row.name) size=\(row.facts.sizeBytes) selectable=\(row.isSelectable) "
                  + "notices=\(row.notices.map(\.kind.rawValue).joined(separator: ",")) volumes=\(row.volumes.count) "
                  + "registry=\(row.facts.registryID)")
        }
        print("rows=\(rows.count)")
    }
case "identity":
    guard args.count > 2 else { exit(64) }
    let identity = FlashIOKitIdentity.identity(args[2])
    print("registry=\(identity?.registryID ?? 0) media=\(identity?.mediaBytes ?? 0)")
case "dissent":
    guard args.count > 3 else { exit(64) }
    let dissenter = FlashMountDissenter()
    dissenter.begin(target: args[2])
    Thread.sleep(forTimeInterval: 1)
    let whileDissenting = runner.run(["/usr/sbin/diskutil", "mount", args[3]]) != nil
    print("mount_while_dissenting=\(whileDissenting)")
    dissenter.end()
    Thread.sleep(forTimeInterval: 1)
    let afterEnd = runner.run(["/usr/sbin/diskutil", "mount", args[3]]) != nil
    print("mount_after_end=\(afterEnd)")
case "sleep":
    let assertion = FlashSleepAssertion()
    print("before=\(pmsetShowsAssertion())")
    assertion.hold(reason: "Lusko Flash probe")
    print("while_held=\(pmsetShowsAssertion())")
    assertion.release()
    Thread.sleep(forTimeInterval: 0.5)
    print("after_release=\(pmsetShowsAssertion())")
default:
    fputs("usage: lusko-flash-live-probe catalog|identity|dissent|sleep …\n", stderr)
    exit(64)
}
