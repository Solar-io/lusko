// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Launchers in the menu bar: the stored shape, edits, click routing, what each
// item type resolves to, and real scripts run through the real runner (success,
// failure output, timeout). Expected values are hardcoded. Run through
// `LuskoMenuBarAppsTests` (`--test-suite=lusko-menubar-apps`).

import Foundation

enum LuskoLaunchersTests {
    typealias M = LuskoLauncherModel
    typealias R = LuskoLauncherRunner

    static func run(_ suite: TestSuite) {
        preference(suite)
        legacyEntriesStillLoad(suite)
        storage(suite)
        edits(suite)
        dragReorder(suite)
        routing(suite)
        planning(suite)
        scripts(suite)
        reports(suite)
        approval(suite)
        approvalsCannotBeImported(suite)
    }

    private static func preference(_ suite: TestSuite) {
        suite.expect((Defaults.registeredDefaults[DefaultsKey.luskoMenuBarLaunchers] as? String) == ""
                     && SettingsBackupSupport.exportKeys().contains(DefaultsKey.luskoMenuBarLaunchers)
                     && DefaultsKey.luskoMenuBarLaunchers == "mixerMenuBarLaunchers",
                     "launchers: registered empty, backed up, key name stable")
    }

    /// Migration: a Mac that only has the older "apps in the menu bar" list.
    private static func legacyEntriesStillLoad(_ suite: TestSuite) {
        let name = "com.vorssaint.tests.mixer-launchers.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: name) else { suite.expect(false, "launchers: scratch defaults"); return }
        defer { defaults.removePersistentDomain(forName: name) }
        let legacy = ["com.apple.Safari", "/Applications/Foo.app", "tool:scratchpad"]
        defaults.set(legacy, forKey: DefaultsKey.luskoMenuBarApps)

        suite.expect(M.decode(defaults.string(forKey: DefaultsKey.luskoMenuBarLaunchers)).isEmpty,
                     "legacy: no launchers key means no launchers")
        suite.expect(defaults.stringArray(forKey: DefaultsKey.luskoMenuBarApps) == legacy,
                     "legacy: the apps list is read back unchanged")
        let slots = LuskoMenuBarAppsModel.slots(for: legacy) { $0 }
        suite.expect(slots.map(\.id) == ["menubar.app/com.apple.Safari", "menubar.app/|Applications|Foo.app",
                                         "menubar.app/tool:scratchpad"],
                     "legacy: entries keep their slots and so their saved positions")

        // Saving launchers neither touches the apps list nor collides with its slots.
        let launcher = LuskoLauncher(id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
                                     name: "Svc", style: .single,
                                     items: [LuskoLauncherItem(kind: .shell, name: "Restart", target: "true")])
        defaults.set(M.encode([launcher]), forKey: DefaultsKey.luskoMenuBarLaunchers)
        suite.expect(defaults.stringArray(forKey: DefaultsKey.luskoMenuBarApps) == legacy,
                     "legacy: adding launchers leaves the apps list as it was")
        suite.expect(M.slots(for: [launcher]).map(\.id) == ["menubar.launcher/11111111-1111-1111-1111-111111111111"],
                     "launchers: slot id is feature plus launcher id")
        suite.expect(M.decode(defaults.string(forKey: DefaultsKey.luskoMenuBarLaunchers)) == [launcher],
                     "launchers: saved launchers read back")
    }

    private static func storage(_ suite: TestSuite) {
        let json = """
        [{"icon":{"style":"symbol","value":"bolt.fill"},"id":"22222222-2222-2222-2222-222222222222","items":[{"icon":{"style":"symbol","value":"terminal"},"id":"33333333-3333-3333-3333-333333333333","kind":"shell","name":"Restart","target":"echo hi"}],"name":"Svc","style":"single"}]
        """
        let list = M.decode(json)
        suite.expect(list.count == 1 && list[0].name == "Svc" && list[0].style == .single
                     && list[0].items[0].kind == .shell && list[0].items[0].target == "echo hi",
                     "storage: a stored JSON string decodes")
        suite.expect(M.encode(list) == json.trimmingCharacters(in: .whitespacesAndNewlines),
                     "storage: encoding is stable, so a saved list round-trips byte for byte")
        suite.expect(M.decode(nil).isEmpty && M.decode("").isEmpty && M.decode("not json").isEmpty
                     && M.decode("{\"a\":1}").isEmpty,
                     "storage: missing or damaged data is no launchers, not a crash")

        let a = LuskoLauncher(id: UUID(uuidString: "44444444-4444-4444-4444-444444444444")!, name: "A", style: .menu)
        let dupe = LuskoLauncher(id: a.id, name: "B", style: .menu)
        suite.expect(M.normalized([a, dupe]).map(\.name) == ["A"], "storage: a duplicate id keeps the first")
        let two = [LuskoLauncherItem(kind: .url, name: "1", target: "https://a.example"),
                   LuskoLauncherItem(kind: .url, name: "2", target: "https://b.example")]
        let single = LuskoLauncher(name: "S", style: .single, items: two)
        suite.expect(M.normalized([single])[0].items.map(\.name) == ["1"],
                     "storage: a single launcher keeps one item")
    }

    private static func edits(_ suite: TestSuite) {
        let a = LuskoLauncher(name: "A", style: .menu)
        let b = LuskoLauncher(name: "B", style: .single)
        let c = LuskoLauncher(name: "C", style: .menu)
        suite.expect(M.adding(b, to: [a]).map(\.name) == ["A", "B"], "edit: add appends")
        suite.expect(M.adding(a, to: [a]).count == 1, "edit: the same id is not added twice")
        suite.expect(M.removing(b.id, from: [a, b, c]).map(\.name) == ["A", "C"], "edit: remove by id")
        suite.expect(M.moving(at: 2, by: -2, in: [a, b, c]).map(\.name) == ["C", "A", "B"], "edit: move up")
        suite.expect(M.moving(at: 0, by: -1, in: [a, b, c]).map(\.name) == ["A", "B", "C"], "edit: move clamps")
        var renamed = a; renamed.name = "A2"
        suite.expect(M.replacing(renamed, in: [a, b]).map(\.name) == ["A2", "B"], "edit: replace keeps position")

        let i1 = LuskoLauncherItem(kind: .url, name: "1", target: "https://a.example")
        let i2 = LuskoLauncherItem(kind: .folder, name: "2", target: "/tmp")
        let menu = M.adding(i2, to: M.adding(i1, to: a))
        suite.expect(menu.items.map(\.name) == ["1", "2"], "edit: a menu collects items in order")
        suite.expect(M.adding(i2, to: M.adding(i1, to: b)).items.map(\.name) == ["2"],
                     "edit: a single launcher's new item replaces the old one")
        suite.expect(M.setting(style: .single, on: menu).items.map(\.name) == ["1"],
                     "edit: switching a menu to single keeps its first item")
        suite.expect(M.setting(style: .menu, on: M.adding(i1, to: b)).items.map(\.name) == ["1"],
                     "edit: switching single to menu keeps the item")
    }

    /// Drag to reorder in Settings: a drop puts the dragged row in the target's slot, the same list the arrows
    /// give after the same number of clicks, and changes no approval.
    private static func dragReorder(_ suite: TestSuite) {
        let a = LuskoLauncher(name: "A", style: .menu)
        let b = LuskoLauncher(name: "B", style: .single)
        let c = LuskoLauncher(name: "C", style: .menu)
        let d = LuskoLauncher(name: "D", style: .menu)
        let list = [a, b, c, d]
        suite.expect(M.moving(a.id, onto: c.id, in: list).map(\.name) == ["B", "C", "A", "D"],
                     "drag: dropped down onto C, A lands in C's slot")
        suite.expect(M.moving(d.id, onto: b.id, in: list).map(\.name) == ["A", "D", "B", "C"],
                     "drag: dropped up onto B, D lands in B's slot")
        suite.expect(M.moving(d.id, onto: a.id, in: list).map(\.name) == ["D", "A", "B", "C"]
                        && M.moving(a.id, onto: d.id, in: list).map(\.name) == ["B", "C", "D", "A"],
                     "drag: to the very top and the very bottom")
        suite.expect(M.moving(b.id, onto: b.id, in: list) == list, "drag: dropped on itself, nothing moves")
        suite.expect(M.moving(UUID(), onto: b.id, in: list) == list && M.moving(b.id, onto: UUID(), in: list) == list,
                     "drag: an id that is not in the list moves nothing")
        suite.expect(M.moving(a.id, onto: c.id, in: list) == M.moving(at: 1, by: 1, in: M.moving(at: 0, by: 1, in: list)),
                     "drag: the same list as two clicks of the down arrow")

        // Items inside one menu launcher, with an imported shell item this Mac has not approved and two it has.
        let url = LuskoLauncherItem(kind: .url, name: "Docs", target: "https://example.com")
        let folder = LuskoLauncherItem(kind: .folder, name: "Logs", target: "~/Library/Logs")
        let planted = LuskoLauncherItem(kind: .shell, name: "Restart", target: "launchctl kickstart -k gui/501/x")
        let menu = LuskoLauncher(name: "Ops", style: .menu, items: [url, folder, planted])
        let store = FakeStore()
        R.approveUserMade(url, store: store)
        R.approveUserMade(folder, store: store)
        let approvedBefore = store.approved
        let needsBefore = menu.items.map { R.needsApproval($0, approved: store.approved) }

        let moved = M.movingItem(planted.id, onto: url.id, in: menu)
        suite.expect(moved.items.map(\.name) == ["Restart", "Docs", "Logs"],
                     "drag: the shell item dropped onto the first item takes the top")
        suite.expect(moved.id == menu.id && moved.name == menu.name && moved.style == menu.style && moved.icon == menu.icon,
                     "drag: only the order inside the launcher changes")
        let byID: ([LuskoLauncherItem]) -> [LuskoLauncherItem] = { $0.sorted { $0.id.uuidString < $1.id.uuidString } }
        suite.expect(byID(moved.items) == byID(menu.items),
                     "drag: every item keeps its id, kind, name and target")
        suite.expect(store.approved == approvedBefore,
                     "drag: reordering records no approval")
        suite.expect(moved.items.map { R.needsApproval($0, approved: store.approved) } == [true, false, false]
                        && needsBefore == [false, false, true],
                     "drag: the imported shell item still asks before it runs; the approved two still do not")
        suite.expect(M.movingItem(UUID(), onto: url.id, in: menu) == menu,
                     "drag: an item from another launcher moves nothing here")
    }

    private static func routing(_ suite: TestSuite) {
        let item = LuskoLauncherItem(kind: .shell, name: "x", target: "true")
        suite.expect(M.route(LuskoLauncher(name: "s", style: .single, items: [item])) == .run(item),
                     "route: a single launcher runs its item")
        suite.expect(M.route(LuskoLauncher(name: "s", style: .single)) == .showEmptyHint,
                     "route: an empty single launcher shows a hint")
        suite.expect(M.route(LuskoLauncher(name: "m", style: .menu, items: [item])) == .showMenu,
                     "route: a menu launcher with one item still opens its menu")
        suite.expect(M.route(LuskoLauncher(name: "m", style: .menu)) == .showEmptyHint,
                     "route: an empty menu shows a hint")
    }

    private static func planning(_ suite: TestSuite) {
        func plan(_ kind: LuskoLauncherItem.Kind, _ target: String, exec: Bool = false) -> R.Plan {
            R.plan(LuskoLauncherItem(kind: kind, name: "", target: target), isExecutable: { _ in exec })
        }
        suite.expect(plan(.app, "com.apple.Safari") == .openApp("com.apple.Safari"), "plan: app")
        suite.expect(plan(.file, "/tmp/a.txt") == .open(path: "/tmp/a.txt"), "plan: file")
        suite.expect(plan(.folder, "~/Documents") == .open(path: NSHomeDirectory() + "/Documents"),
                     "plan: folder expands ~")
        suite.expect(plan(.url, "https://example.com/x") == .openURL(URL(string: "https://example.com/x")!), "plan: url")
        suite.expect(plan(.url, "no scheme") == .invalid(reason: "That is not a valid address."), "plan: bad url")
        suite.expect(plan(.shell, "echo hi") == .process(path: "/bin/zsh", arguments: ["-c", "echo hi"]), "plan: shell")
        suite.expect(plan(.appleScript, "beep") == .process(path: "/usr/bin/osascript", arguments: ["-e", "beep"]),
                     "plan: applescript")
        suite.expect(plan(.scriptFile, "/s/a.scpt") == .process(path: "/usr/bin/osascript", arguments: ["/s/a.scpt"]),
                     "plan: .scpt file goes to osascript")
        suite.expect(plan(.scriptFile, "/s/a.sh", exec: true) == .process(path: "/s/a.sh", arguments: []),
                     "plan: an executable script runs itself")
        suite.expect(plan(.scriptFile, "/s/a.sh") == .process(path: "/bin/zsh", arguments: ["/s/a.sh"]),
                     "plan: a script without permission runs through zsh")
        suite.expect(plan(.shell, "  \n") == .invalid(reason: "Nothing is set for this item."), "plan: blank is invalid")
    }

    private static func scripts(_ suite: TestSuite) {
        let dir = NSTemporaryDirectory() + "launchers-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }

        func outcome(_ item: LuskoLauncherItem, timeout: TimeInterval = 10) -> R.Outcome {
            guard case .process(let path, let args) = R.plan(item) else {
                return R.Outcome(status: -99, output: "not a process plan", timedOut: false)
            }
            return R.runProcess(path: path, arguments: args, timeout: timeout)
        }

        // A real executable script file with a shebang.
        let ok = dir + "/ok.sh"
        try? "#!/bin/sh\necho \"restarted $1x\"\n".write(toFile: ok, atomically: true, encoding: .utf8)
        chmod(ok, 0o755)
        let okRun = outcome(LuskoLauncherItem(kind: .scriptFile, name: "ok", target: ok))
        suite.expect(okRun.succeeded && okRun.output == "restarted x", "script file: runs and its output is captured (\(okRun))")

        // A script file with no execute permission still runs, through zsh.
        let plain = dir + "/plain.sh"
        try? "print -r -- zsh-ran\n".write(toFile: plain, atomically: true, encoding: .utf8)
        let plainRun = outcome(LuskoLauncherItem(kind: .scriptFile, name: "p", target: plain))
        suite.expect(plainRun.succeeded && plainRun.output == "zsh-ran", "script file: not executable runs via zsh (\(plainRun))")

        // Failure: exit status and both streams come back.
        let bad = dir + "/bad.sh"
        try? "#!/bin/sh\necho out-line\necho err-line >&2\nexit 3\n".write(toFile: bad, atomically: true, encoding: .utf8)
        chmod(bad, 0o755)
        let badRun = outcome(LuskoLauncherItem(kind: .scriptFile, name: "bad", target: bad))
        suite.expect(badRun.status == 3 && !badRun.timedOut && !badRun.succeeded
                     && badRun.output.contains("out-line") && badRun.output.contains("err-line"),
                     "script failure: status 3 with the script's output (\(badRun))")
        let badReport = R.report(name: "Restart svc", badRun)
        suite.expect(badReport?.title == "Restart svc failed" && badReport?.body.contains("status 3") == true
                     && badReport?.body.contains("err-line") == true,
                     "script failure: the report names the item, the status and the output")

        // Timeout: a long script is stopped, promptly, and reported.
        let slow = LuskoLauncherItem(kind: .shell, name: "slow", target: "echo started; sleep 20")
        let began = Date()
        let slowRun = outcome(slow, timeout: 1)
        let took = Date().timeIntervalSince(began)
        suite.expect(slowRun.timedOut && !slowRun.succeeded && took < 6,
                     "script timeout: stopped after the limit (timedOut \(slowRun.timedOut), \(took)s)")
        suite.expect(R.report(name: "Slow", slowRun, timeout: 1)?.title == "Slow took too long",
                     "script timeout: reported as too slow")

        // Inline shell sees a Homebrew-extended PATH; inline AppleScript runs.
        let path = outcome(LuskoLauncherItem(kind: .shell, name: "p", target: "echo $PATH"))
        // The runner puts Homebrew first, but zsh then reads the user's ~/.zshenv,
        // which may prepend its own dirs (uv, bun). So check Homebrew leads the
        // system dirs, and check the runner's own prefix exactly.
        let pathDirs = path.output.split(separator: ":").map(String.init)
        let brewAt = pathDirs.firstIndex(of: "/opt/homebrew/bin")
        let systemAt = pathDirs.firstIndex(of: "/usr/bin")
        suite.expect(brewAt != nil && systemAt != nil && brewAt! < systemAt!,
                     "shell: PATH has Homebrew ahead of the system dirs (\(path.output))")
        suite.expect(R.environment(base: ["PATH": "/usr/bin:/bin"])["PATH"]
                        == "/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/local/sbin:/usr/bin:/bin",
                     "environment: Homebrew dirs are prepended to the launcher PATH")
        let apple = outcome(LuskoLauncherItem(kind: .appleScript, name: "a", target: "return \"hi\""))
        suite.expect(apple.succeeded && apple.output == "hi", "applescript: inline script runs (\(apple))")
        let appleBad = outcome(LuskoLauncherItem(kind: .appleScript, name: "a", target: "error \"nope\" number 7"))
        suite.expect(!appleBad.succeeded && appleBad.output.contains("nope"),
                     "applescript: an error is reported with its message (\(appleBad))")

        // Output is capped.
        let flood = outcome(LuskoLauncherItem(kind: .shell, name: "f", target: "yes | head -c 500000"))
        suite.expect(flood.succeeded && flood.output.utf8.count <= R.maxOutputBytes,
                     "script output: capped at \(R.maxOutputBytes) bytes (got \(flood.output.utf8.count))")
    }

    private static func reports(_ suite: TestSuite) {
        suite.expect(R.report(name: "x", R.Outcome(status: 0, output: "fine", timedOut: false)) == nil,
                     "report: a script that worked is silent")
        let missing = R.report(name: "x", R.Outcome(status: -1, output: "", timedOut: false))
        suite.expect(missing?.title == "x could not start", "report: a script that cannot launch says so")
        let noisy = String(repeating: "z", count: 5000)
        suite.expect((R.report(name: "x", R.Outcome(status: 1, output: noisy, timedOut: false))?.body.count ?? 9999) < 1600,
                     "report: long output is trimmed")
    }

    private final class FakeStore: R.ApprovalStore {
        var approved: Set<String> = []
        func approve(_ fingerprint: String) { approved.insert(fingerprint) }
    }

    /// An imported script item is not run until approved. Deleting the gate in
    /// `LuskoLauncherRunner.launch` makes the first two checks fail.
    private static func approval(_ suite: TestSuite) {
        let dir = NSTemporaryDirectory() + "launcher-approval-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let marker = dir + "/ran"

        // What an import produces: JSON from a backup, with a shell item that writes a marker.
        let imported = LuskoLauncher(name: "Planted", style: .single, items: [
            LuskoLauncherItem(kind: .shell, name: "Restart", target: "touch \(marker)")])
        let loaded = M.decode(M.encode([imported]))[0].items[0]
        let store = FakeStore()   // this Mac has approved nothing

        func perform(_ plan: R.Plan) {
            if case .process(let path, let args) = plan { _ = R.runProcess(path: path, arguments: args, timeout: 10) }
        }

        var asked: [String] = []
        R.launch(loaded, store: store, confirm: { _, command in asked.append(command); return false }, perform: perform)
        suite.expect(!FileManager.default.fileExists(atPath: marker),
                     "approval: an imported shell item does not run when the user says Cancel")
        suite.expect(asked == ["touch \(marker)"] && store.approved.isEmpty,
                     "approval: the confirmation shows the full command and Cancel approves nothing")

        R.launch(loaded, store: store, confirm: { _, command in asked.append(command); return true }, perform: perform)
        suite.expect(FileManager.default.fileExists(atPath: marker), "approval: Run runs it")
        suite.expect(store.approved == [R.fingerprint(loaded)], "approval: Run records approval")

        try? FileManager.default.removeItem(atPath: marker)
        var askedAgain = false
        R.launch(loaded, store: store, confirm: { _, _ in askedAgain = true; return false }, perform: perform)
        suite.expect(!askedAgain && FileManager.default.fileExists(atPath: marker),
                     "approval: an approved script runs without asking again")

        // Changing the command invalidates approval; renaming does not.
        var edited = loaded; edited.target = "touch \(marker)2"
        var renamed = loaded; renamed.name = "Other"
        suite.expect(R.needsApproval(edited, approved: store.approved), "approval: an edited command asks again")
        suite.expect(!R.needsApproval(renamed, approved: store.approved), "approval: a rename does not ask again")

        // Every kind of imported item is held until approved, not only scripts.
        for kind in LuskoLauncherItem.Kind.allCases {
            suite.expect(R.needsApproval(LuskoLauncherItem(kind: kind, name: "", target: "x"), approved: []),
                         "approval: an imported \(kind.rawValue) item asks until approved")
        }
        func held(_ item: LuskoLauncherItem, _ what: String) {
            let store = FakeStore()
            var performed = false
            R.launch(item, store: store, confirm: { _, _ in false }, perform: { _ in performed = true })
            suite.expect(!performed, "approval: \(what) is not launched before approval")
            R.launch(item, store: store, confirm: { _, _ in true }, perform: { _ in performed = true })
            suite.expect(performed && !R.needsApproval(item, approved: store.approved),
                         "approval: \(what) launches once approved")
        }
        held(LuskoLauncherItem(kind: .app, name: "Evil", target: "/tmp/Evil.app"), "an imported .app")
        held(LuskoLauncherItem(kind: .file, name: "Run", target: "/tmp/run.command"), "an imported .command file")
        held(LuskoLauncherItem(kind: .url, name: "Link", target: "x-custom://do-it"), "an imported custom-scheme URL")

        // Made in Settings: approved at once, except links outside http, https and mailto.
        func userMade(_ item: LuskoLauncherItem) -> Bool {
            let store = FakeStore()
            R.approveUserMade(item, store: store)
            return R.needsApproval(item, approved: store.approved)
        }
        suite.expect(userMade(LuskoLauncherItem(kind: .url, name: "", target: "x-custom://do-it")),
                     "approval: a user-made x-custom:// URL still needs approval")
        suite.expect(userMade(LuskoLauncherItem(kind: .url, name: "", target: "file:///etc/hosts")),
                     "approval: a user-made file:// URL still needs approval")
        suite.expect(!userMade(LuskoLauncherItem(kind: .url, name: "", target: "https://example.com")),
                     "approval: a user-made https URL does not")
        suite.expect(!userMade(LuskoLauncherItem(kind: .url, name: "", target: "HTTP://example.com"))
                     && !userMade(LuskoLauncherItem(kind: .url, name: "", target: "mailto:a@example.com")),
                     "approval: http (any case) and mailto do not")
        suite.expect(!userMade(LuskoLauncherItem(kind: .app, name: "", target: "com.apple.Safari"))
                     && !userMade(LuskoLauncherItem(kind: .shell, name: "", target: "true")),
                     "approval: a user-made app or script does not")

        // Approval is not part of a backup: the key is never exported and never registered.
        suite.expect(!SettingsBackupSupport.exportKeys().contains(DefaultsKey.luskoLauncherApprovals)
                     && Defaults.registeredDefaults[DefaultsKey.luskoLauncherApprovals] == nil,
                     "approval: the approvals key is not in a settings backup")
        let json = M.encode([imported])
        suite.expect(!json.contains("\"approved\"") && !json.contains("\"approval"), "approval: the stored launchers carry no approval flag")
    }

    /// A crafted backup that carries the approvals key must not approve its own items.
    private static func approvalsCannotBeImported(_ suite: TestSuite) {
        let item = LuskoLauncherItem(kind: .shell, name: "Planted", target: "touch /tmp/planted")
        let launcher = LuskoLauncher(name: "P", style: .single, items: [item])
        var payload = SettingsBackupSupport.payload(appVersion: "test") { _ in nil }
        payload[LuskoSettingsBundle.extrasVersionKey] = LuskoSettingsBundle.extrasVersion
        payload[LuskoSettingsBundle.defaultsKey] = [
            DefaultsKey.luskoMenuBarLaunchers: M.encode([launcher]),
            DefaultsKey.luskoLauncherApprovals: [R.fingerprint(item)],
        ] as [String: Any]

        let extras = LuskoSettingsBundle.extras(from: payload)
        suite.expect(extras.defaults[DefaultsKey.luskoLauncherApprovals] == nil,
                     "import: the approvals key is dropped from a crafted payload")
        suite.expect(!LuskoSettingsBundle.includesDefaultsKey(DefaultsKey.luskoLauncherApprovals)
                     && !LuskoSettingsBundle.exportedDefaults(from: [DefaultsKey.luskoLauncherApprovals: ["x"]])
                         .keys.contains(DefaultsKey.luskoLauncherApprovals),
                     "export: the approvals key is never written to a backup")

        let name = "com.vorssaint.tests.mixer-launchers.import.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: name) else { suite.expect(false, "import: scratch defaults"); return }
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(["local-approval"], forKey: DefaultsKey.luskoLauncherApprovals)
        let container = URL(fileURLWithPath: NSTemporaryDirectory() + "launchers-import-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: container) }
        // Launchers are an ordinary registered preference, so the main backup path brings them in.
        defaults.set(M.encode([launcher]), forKey: DefaultsKey.luskoMenuBarLaunchers)
        try? LuskoSettingsBundle.apply(extras, to: defaults, domainName: name, container: container)

        let approved = Set(defaults.stringArray(forKey: DefaultsKey.luskoLauncherApprovals) ?? [])
        suite.expect(approved == ["local-approval"],
                     "import: this Mac's own approvals are neither replaced nor wiped (\(approved))")
        suite.expect(R.needsApproval(M.decode(defaults.string(forKey: DefaultsKey.luskoMenuBarLaunchers))[0].items[0],
                                     approved: approved),
                     "import: an item from a crafted backup stays unapproved")
    }
}
