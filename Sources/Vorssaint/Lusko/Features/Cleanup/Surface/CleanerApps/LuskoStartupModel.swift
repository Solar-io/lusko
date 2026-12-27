// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Startup, the live side: reads the launch folders with the Processes tab's scanner, finds the apps that start a helper
// of their own, and asks System Events for "Open at Login" only when the person says so or already allowed it. The switch
// runs the Processes tab's plan, which stops and disables a job and never deletes its file. APP-ONLY.

import AppKit

@MainActor
final class LuskoStartupModel: ObservableObject {
    /// What System Events told about "Open at Login".
    enum Told: Equatable {
        case notAsked, asking, denied
        case apps([LuskoLoginApp])
    }

    @Published private(set) var rows: [LuskoStartupRow] = []
    @Published private(set) var helping: [LuskoLoginApp] = []
    @Published private(set) var told = Told.notAsked
    @Published private(set) var isLoaded = false
    /// Being switched.
    @Published private(set) var busy: Set<String> = []
    /// Why a switch did not work, by row.
    @Published private(set) var errors: [String: String] = [:]

    private var generation = 0
    private static let events = "com.apple.systemevents"

    var loginApps: [LuskoLoginApp] {
        guard case let .apps(apps) = told else { return helping }
        return LuskoLoginApp.joined(apps, helping)
    }

    var starting: Int { LuskoStartup.starting(rows) + loginApps.count }

    // MARK: Reading

    func refresh() {
        read()
        if told != .asking { ask(prompting: false) }
    }

    private func read() {
        generation += 1
        let mine = generation
        Task.detached(priority: .userInitiated) { [weak self] in
            var loaded: [String: Int32?] = [:]
            for domain in ["gui/\(getuid())", "system"] {
                let printed = Shell.run(LuskoLaunchItemPlanner.launchctl, ["print", domain], timeout: 8, maxOutputBytes: 8 << 20)
                guard printed.status == 0 else { continue }
                for job in LuskoLaunchctlParser.parseServiceList(printed.output) { loaded[job.label] = .some(job.pid) }
            }
            let items = LuskoLaunchItemScanner.scan(loaded: loaded)
            let rows = items.map { LuskoStartup.row($0, uid: getuid(), home: NSHomeDirectory()) }
            let helping = LuskoLoginApp.helping(Self.carriers(), loaded: Set(loaded.keys), listed: Set(items.map(\.label)))
            await self?.show(rows, helping, mine)
        }
    }

    private func show(_ rows: [LuskoStartupRow], _ helping: [LuskoLoginApp], _ mine: Int) {
        guard mine == generation else { return }
        self.rows = rows
        self.helping = helping
        isLoaded = true
    }

    /// The installed apps that carry something launchd can start.
    private nonisolated static func carriers() -> [LuskoLoginApp.Carrier] {
        let files = FileManager.default
        return InstalledApps.installedApplications().compactMap { app in
            let library = app.url.appendingPathComponent("Contents/Library", isDirectory: true)
            var labels: [String] = []
            for name in (try? files.contentsOfDirectory(atPath: library.appendingPathComponent("LoginItems").path)) ?? [] {
                let helper = library.appendingPathComponent("LoginItems/\(name)")
                if let id = Bundle(url: helper)?.bundleIdentifier { labels.append(id) }
            }
            for folder in ["LaunchAgents", "LaunchDaemons"] {
                for name in (try? files.contentsOfDirectory(atPath: library.appendingPathComponent(folder).path)) ?? []
                where name.hasSuffix(".plist") {
                    labels.append(String(name.dropLast(6)))
                }
            }
            return labels.isEmpty ? nil : .init(name: app.name, path: app.url.path, labels: labels)
        }
    }

    // MARK: Open at Login

    /// `prompting`: macOS may ask the person whether this app may use System Events. Without it, only an earlier yes counts.
    func ask(prompting: Bool) {
        if prompting { told = .asking }
        Task.detached(priority: .userInitiated) { [weak self] in
            let answer = Self.tell(prompting: prompting)
            await self?.heard(answer)
        }
    }

    private func heard(_ answer: Told) {
        // A quiet question that got no answer changes nothing on the screen.
        if answer == .notAsked, told != .asking { return }
        told = answer
    }

    private nonisolated static func tell(prompting: Bool) -> Told {
        // System Events must run before an earlier yes can be read. It has no window and quits by itself.
        if NSRunningApplication.runningApplications(withBundleIdentifier: events).isEmpty {
            Shell.run("/usr/bin/open", ["-g", "-b", events])
        }
        switch consent(asking: prompting) {
        case noErr: break
        case OSStatus(errAEEventNotPermitted): return .denied
        default: return .notAsked
        }
        let answer = AppleScriptRunner.runDetailed(LuskoLoginApp.script)
        guard answer.ok else { return [-1743, -1744].contains(answer.errorNumber ?? 0) ? .denied : .notAsked }
        return .apps(LuskoLoginApp.parse(answer.output))
    }

    private nonisolated static func consent(asking: Bool) -> OSStatus {
        var target = AEAddressDesc()
        guard events.withCString({ AECreateDesc(typeApplicationBundleID, $0, events.utf8.count, &target) }) == noErr else {
            return OSStatus(errAEEventNotHandled)
        }
        defer { AEDisposeDesc(&target) }
        // The app may need a moment after it was started.
        for _ in 0..<10 {
            let status = AEDeterminePermissionToAutomateTarget(&target, typeWildCard, typeWildCard, asking)
            guard status == OSStatus(procNotFound) else { return status }
            Thread.sleep(forTimeInterval: 0.3)
        }
        return OSStatus(procNotFound)
    }

    // MARK: The switch

    func turn(_ on: Bool, _ row: LuskoStartupRow) {
        guard row.canSwitch, !busy.contains(row.id),
              case let .success(plan) = LuskoLaunchItemActions.plan(on ? .enable : .disable, for: row.item) else { return }
        busy.insert(row.id)
        errors[row.id] = nil
        LuskoLaunchItemActions.run(plan) { [weak self] error in
            guard let self else { return }
            busy.remove(row.id)
            errors[row.id] = error
            // The row stands as it was asked for until the folders are read again.
            if error == nil, let index = rows.firstIndex(where: { $0.id == row.id }) {
                var item = rows[index].item
                item.launchdDisabled = !on
                rows[index] = LuskoStartup.row(item, uid: getuid(), home: NSHomeDirectory())
            }
            read()
        }
    }
}
