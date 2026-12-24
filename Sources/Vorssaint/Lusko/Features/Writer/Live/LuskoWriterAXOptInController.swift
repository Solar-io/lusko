// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The live half of the per-app "Chromium accessibility" (plan item 11; the rules and the named attributes are in `LuskoWriterAXOptIn`).
// When a Chromium browser or an Electron app comes to the front, it reads the app's role (the wake: text and selection) and switches on
// `LuskoWriterAXOptIn.attribute` (word geometry, for the red line). The switch STAYS on while Strike is on and the app runs; it is reverted
// when Strike is turned off or quits, or the app is excluded or its toggle is turned off. Every pid it sets is written to a flag file, and on
// the next launch every pid still in that file is set back to false (a crash cannot leave an app switched on). An app that already had it on
// is used and never reverted. Upstream's window mover (`EnhancedUserInterfaceSuspension`) turns the same attribute off around a frame change
// and puts it back; Strike never re-asserts it while an app is flagged, so the two do not fight.

import AppKit
import ApplicationServices

@MainActor
final class LuskoWriterAXOptInController {
    private let flagFile: URL
    /// pid -> bundle id of every running app Strike switched on.
    private var flaggedBundles = [Int32: String]()
    /// The bundle ids switched on right now, readable from the strike queue (the writer asks which spans to write with keys).
    nonisolated(unsafe) private var activeBundles = Set<String>()
    private let activeLock = NSLock()

    /// Apps whose spans are written with keys by default: a Chromium browser (by bundle id), an Electron app (its bundle holds the Electron
    /// framework; cached), or an app the accessibility opt-in is on for.
    nonisolated func writesWithKeys(bundleID: String) -> Bool {
        if LuskoWriterAXOptIn.isChromiumFamilyBundle(bundleID) || isActive(bundleID: bundleID) { return true }
        return Self.isElectron(bundleID: bundleID)
    }

    private nonisolated(unsafe) static var electronCache = [String: Bool]()
    private nonisolated(unsafe) static let electronLock = NSLock()

    /// An Electron app (it bundles the Electron framework) or a Chromium-based browser by its own layout (a framework named after the
    /// executable: "Brave Browser Framework.framework"), whatever its bundle id says. Cached per bundle id.
    nonisolated static func isElectron(bundleID: String) -> Bool {
        if let known = electronLock.withLock({ electronCache[bundleID] }) { return known }
        var found = false
        // The running copy first: an app Launch Services has not registered (a copy run from a folder) has no URL by bundle id. No URL at
        // all is not cached, so the next ask, with the app running, looks again.
        guard let url = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.bundleURL
                ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return false }
        do {
            let frameworks = url.appendingPathComponent("Contents/Frameworks")
            found = FileManager.default.fileExists(atPath: frameworks.appendingPathComponent("Electron Framework.framework").path)
            if !found, let executable = Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleExecutable") as? String {
                found = FileManager.default.fileExists(atPath: frameworks.appendingPathComponent("\(executable) Framework.framework").path)
            }
        }
        electronLock.withLock { electronCache[bundleID] = found }
        return found
    }

    nonisolated func isActive(bundleID: String) -> Bool { activeLock.withLock { activeBundles.contains(bundleID) } }

    private func publishActive() { activeLock.withLock { activeBundles = Set(flaggedBundles.values); unsupportedCopy = unsupported } }
    private(set) var unsupported = Set<String>()
    private var observer: NSObjectProtocol?
    private var listObserver: NSObjectProtocol?
    /// Set by the service: Strike is on, the saved opt-ins and the per-app rules.
    var provider: () -> (strikeOn: Bool, optIns: [String: Bool], rules: [String: LuskoWriterMode]) = { (false, [:], [:]) }

    init(flagFile: URL) { self.flagFile = flagFile }

    /// Counts for `writer status`: the apps set right now and the apps that do not have the attribute. Read from any queue (the status file is
    /// written off the main thread), so it comes from the lock-protected copies, never from the main-actor state.
    nonisolated var status: (active: Int, unsupported: [String]) { activeLock.withLock { (activeBundles.count, unsupportedCopy.sorted()) } }
    nonisolated(unsafe) private var unsupportedCopy = Set<String>()

    /// On launch: undo what a crashed run left behind, then start watching.
    func start() {
        revertLeftovers()
        guard observer == nil else { return }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.apply() } }
        listObserver = NotificationCenter.default.addObserver(
            forName: LuskoNeverLearn.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.apply() } }
        apply()
    }

    /// Strike turned off or quitting: nothing stays set.
    func stop() {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
        if let listObserver { NotificationCenter.default.removeObserver(listObserver) }
        listObserver = nil
        for pid in flaggedBundles.keys where kill(pid, 0) == 0 { _ = set(pid: pid, on: false) }
        flaggedBundles.removeAll()
        publishActive()
        persist()
    }

    /// The frontmost app or a setting changed. An app Strike switched on STAYS on when another app comes forward (turning it off tears
    /// Chromium's word geometry down, and it takes 1.4-4.4 s to come back); it is reverted when Strike is off, the app is excluded or its
    /// toggle is off, and forgotten when it quits.
    func apply() {
        let state = provider()
        for pid in Array(flaggedBundles.keys) where kill(pid, 0) != 0 { flaggedBundles.removeValue(forKey: pid) }
        notOurs = notOurs.filter { kill($0, 0) == 0 }
        let app = NSWorkspace.shared.frontmostApplication
        var front: LuskoWriterAXOptIn.Frontmost?
        if let app, let bundleID = app.bundleIdentifier {
            front = LuskoWriterAXOptIn.Frontmost(pid: app.processIdentifier, bundleID: bundleID, appName: app.localizedName,
                                                 executablePath: app.executableURL?.path,
                                                 excluded: LuskoWriterAppRules.isExcluded(bundleID, userRules: state.rules))
        }
        let family = front.map { LuskoWriterAXOptIn.isChromiumFamilyBundle($0.bundleID) || Self.isElectron(bundleID: $0.bundleID) } ?? false
        let excluded = Set(state.rules.filter { $0.value == .off }.keys)
            .union(flaggedBundles.values.filter { LuskoWriterAppRules.isLocked($0) })
        let plan = LuskoWriterAXOptIn.plan(front: front, frontIsChromiumFamily: family, strikeOn: state.strikeOn, optIns: state.optIns,
                                           excluded: excluded, unsupported: unsupported, flagged: flaggedBundles)
        for pid in plan.revert {
            _ = set(pid: pid, on: false)
            flaggedBundles.removeValue(forKey: pid)
        }
        woken = woken.filter { kill($0, 0) == 0 }
        if let front, let pid = LuskoWriterAXOptIn.wake(front: front, strikeOn: state.strikeOn, optIns: state.optIns,
                                                        keyWritten: writesWithKeys(bundleID: front.bundleID), woken: woken) {
            wake(pid: pid)
            woken.insert(pid)
        }
        if let pid = plan.enable, let front, !notOurs.contains(pid) {
            if isOn(pid: pid) {
                // Already on (VoiceOver or another assistive app): use it, never claim it, never turn it off.
                notOurs.insert(pid)
            } else {
                switch set(pid: pid, on: true) {
                case .accepted:
                    flaggedBundles[pid] = front.bundleID
                case .unsupported: unsupported.insert(front.bundleID)
                case .failed: break
                }
            }
        }
        publishActive()
        persist()
    }

    /// Pids that had the attribute on before Strike looked (not Strike's to revert).
    private var notOurs = Set<Int32>()

    private func isOn(pid: Int32) -> Bool {
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.5)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, LuskoWriterAXOptIn.attribute as CFString, &value) == .success else { return false }
        return (value as? Bool) == true
    }

    // MARK: the switch

    /// The one place the attribute is set: an app's own application element (switched on only while it is frontmost).
    @discardableResult
    private func set(pid: Int32, on: Bool) -> LuskoWriterAXOptIn.SetOutcome {
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.5)
        let error = AXUIElementSetAttributeValue(element, LuskoWriterAXOptIn.attribute as CFString, (on ? kCFBooleanTrue : kCFBooleanFalse) as CFTypeRef)
        return LuskoWriterAXOptIn.outcome(forAXError: error.rawValue)
    }

    /// Pids already woken (a Chromium app keeps its tree for its life, so once is enough).
    private var woken = Set<Int32>()

    /// The one place the wake is read (`LuskoWriterAXOptIn.wakeAttribute`): the frontmost app's own application element. Nothing is set.
    private func wake(pid: Int32) {
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.5)
        var answer: CFTypeRef?
        _ = AXUIElementCopyAttributeValue(element, LuskoWriterAXOptIn.wakeAttribute as CFString, &answer)
    }

    private func persist() {
        try? FileManager.default.createDirectory(at: flagFile.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        if flaggedBundles.isEmpty { try? FileManager.default.removeItem(at: flagFile) } else { try? LuskoWriterAXOptIn.encodeFlags(Set(flaggedBundles.keys)).write(to: flagFile, options: .atomic) }
    }

    private func revertLeftovers() {
        let left = LuskoWriterAXOptIn.decodeFlags(try? Data(contentsOf: flagFile))
        for pid in left where kill(pid, 0) == 0 { _ = set(pid: pid, on: false) }
        try? FileManager.default.removeItem(at: flagFile)
    }
}
