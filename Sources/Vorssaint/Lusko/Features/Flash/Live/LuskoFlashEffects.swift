// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, slice I5. The real effects behind `FlashDependencies` (docs/plans/LUSKO_FLASH_DESIGN.md
// §1, §3). APP-ONLY (`Live/`): every DECISION is in the test-linked files in `Features/Flash/`;
// this file only runs things, and none of it writes to a disk.
//
//   * `FlashSystemRunner`      a bounded `diskutil` call (a wedged disk can hang it; it is killed)
//   * `FlashIOKitIdentity`     the registry-entry id and media size the root helper compares
//   * `FlashSleepAssertion`    IOPMAssertion PreventUserIdleSystemSleep for the length of a flash
//   * `FlashMountDissenter`    DiskArbitration mount-approval callback that says no to the target
//   * `FlashNotifier`          UNUserNotificationCenter, only when the app has a bundle
//
// Nothing here takes the administrator password or runs sudo; that is `FlashSession`.

import AppKit
import DiskArbitration
import IOKit
import IOKit.pwr_mgt
import UserNotifications

// MARK: - Commands

final class FlashSystemRunner: FlashCommandRunning, @unchecked Sendable {
    private let deadline: TimeInterval
    init(deadline: TimeInterval = 15) { self.deadline = deadline }

    func run(_ argv: [String]) -> Data? {
        guard let executable = argv.first else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = Array(argv.dropFirst())
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8"]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do { try process.run() } catch { return nil }
        try? out.fileHandleForWriting.close()
        // Read on another thread: a plist larger than the pipe buffer would otherwise block the child.
        final class Box: @unchecked Sendable { var data = Data() }
        let box = Box()
        let read = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            box.data = out.fileHandleForReading.readDataToEndOfFile()
            read.signal()
        }
        if finished.wait(timeout: .now() + deadline) == .timedOut {
            kill(process.processIdentifier, SIGKILL)
            return nil
        }
        _ = read.wait(timeout: .now() + 2)
        return process.terminationStatus == 0 ? box.data : nil
    }
}

// MARK: - IOKit identity

enum FlashIOKitIdentity {
    /// The IOMedia node for a whole-disk BSD name: its registry entry id and `Size`, the two values
    /// the root helper re-reads and compares. nil when there is no such node.
    static func identity(_ bsdName: String) -> FlashIdentity? {
        guard FlashProtocol.isWholeDiskName(bsdName),
              let match = IOBSDNameMatching(kIOMainPortDefault, 0, bsdName) else { return nil }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, match)  // consumes `match`
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var registryID: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(service, &registryID) == KERN_SUCCESS else { return nil }
        let size = (IORegistryEntryCreateCFProperty(service, "Size" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? NSNumber)?.uint64Value
        return FlashIdentity(registryID: registryID, mediaBytes: size)
    }

    /// Whole disks behind the volume a path lives on (the image or its temporary copy).
    static func wholeDisksHosting(_ path: String, runner: FlashCommandRunning) -> Set<String> {
        guard let device = FlashSources.deviceIdentifier(ofPath: path),
              let info = runner.run(["/usr/sbin/diskutil", "info", "-plist", device]) else { return [] }
        return FlashSources.wholeDisks(infoPlist: info)
    }
}

// MARK: - Sleep

final class FlashSleepAssertion: FlashSleepHolding {
    private let lock = NSLock()
    private var assertion = IOPMAssertionID(0)
    private var held = false

    func hold(reason: String) {
        lock.lock(); defer { lock.unlock() }
        guard !held else { return }
        let result = IOPMAssertionCreateWithName("PreventUserIdleSystemSleep" as CFString,
                                                 IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                 reason as CFString, &assertion)
        held = result == kIOReturnSuccess
    }

    func release() {
        lock.lock(); defer { lock.unlock() }
        guard held else { return }
        IOPMAssertionRelease(assertion)
        held = false
    }
}

// MARK: - Mount dissent

/// Says no to every attempt to mount the target disk or one of its slices, from the confirm sheet
/// until the flash is over, so Finder cannot grab the drive between the unmount and the write.
/// `FlashMountDissent.shouldDissent` is the (unit-tested) decision; this is the DiskArbitration wiring.
final class FlashMountDissenter: FlashMountDissenting {
    private let queue = DispatchQueue(label: "cloud.noet.lusko.flash.dissent")
    private var session: DASession?
    private var context: Unmanaged<Target>?

    private final class Target {
        let names: [String]
        init(_ names: [String]) { self.names = names }
    }

    func begin(target: String) { begin(targets: [target]) }

    /// Every named whole disk (and its slices) is kept from mounting until `end()`: all the targets of a
    /// multi-target write, or a clone's source and its targets.
    func begin(targets: [String]) {
        queue.sync {
            endLocked()
            let names = targets.filter { FlashProtocol.isWholeDiskName($0) }
            guard !names.isEmpty, let session = DASessionCreate(kCFAllocatorDefault) else { return }
            let box = Unmanaged.passRetained(Target(names))
            DARegisterDiskMountApprovalCallback(session, nil, { disk, context in
                guard let context, let name = DADiskGetBSDName(disk) else { return nil }
                let names = Unmanaged<Target>.fromOpaque(context).takeUnretainedValue().names
                guard names.contains(where: { FlashMountDissent.shouldDissent(bsdName: String(cString: name), target: $0) }) else { return nil }
                return Unmanaged.passRetained(
                    DADissenterCreate(kCFAllocatorDefault, DAReturn(kDAReturnNotPermitted),
                                      LuskoToolWords.text("Lusko Flash is writing to this drive") as CFString))
            }, box.toOpaque())
            DASessionSetDispatchQueue(session, queue)
            self.session = session
            self.context = box
        }
    }

    func end() { queue.sync { endLocked() } }

    private func endLocked() {
        if let session {
            DASessionSetDispatchQueue(session, nil)
            self.session = nil
        }
        context?.release()
        context = nil
    }
}

// MARK: - Notifications

final class FlashNotifier: FlashNotifying {
    /// Asks for permission the first time the owner turns the option on.
    static func requestAuthorization() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func notify(title: String, body: String) {
        // UNUserNotificationCenter aborts in a process without a bundle (see AppDelegate).
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            center.add(UNNotificationRequest(identifier: "cloud.noet.lusko.flash.\(UUID().uuidString)",
                                             content: content, trigger: nil))
        }
    }
}
