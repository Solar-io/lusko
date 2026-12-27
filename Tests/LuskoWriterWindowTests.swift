// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The Strike window (docs/lusko/WPW-WRITER.md §8): the pages and their deep links, the activation hold and the window's lifecycle rules,
// the hotkey table's trigger choice, what the toolbar, the Overview and the dropdown read from the panel model, the last fix's struck and
// bold words, the Apps table, and the Language Model cards. Run with `./build.sh --test-suite=lusko-writer` (called from
// LuskoWriterTests.run). Expected values are HARDCODED. Tests/LuskoWriterWindowMutations.sh breaks each mechanism and names the test that
// must fail.
//
// Not covered here, because it needs a person at a granted seat: the SwiftUI views, the window itself, Dock and Cmd-Tab. `--config-validate`
// checks the page and panel claims in the real binary.

import Combine
import Foundation

enum LuskoWriterWindowTests {
    static let caseNames = [
        "testPages", "testNavigation", "testActivationHold", "testWindowRules", "testHotkeyTrigger", "testHotkeyStorage",
        "testPanelForWindow", "testFixParts", "testAppsTable", "testModelCards", "testWindowStrings",
    ]
    static let expectedCases = 11

    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoWriterWindowTests"
        suite.run("\(t).testPages") { pages(suite) }
        suite.run("\(t).testNavigation") { navigation(suite) }
        suite.run("\(t).testActivationHold") { activationHold(suite) }
        suite.run("\(t).testWindowRules") { windowRules(suite) }
        suite.run("\(t).testHotkeyTrigger") { hotkeyTrigger(suite) }
        suite.run("\(t).testHotkeyStorage") { hotkeyStorage(suite) }
        suite.run("\(t).testPanelForWindow") { panelForWindow(suite) }
        suite.run("\(t).testFixParts") { fixParts(suite) }
        suite.run("\(t).testAppsTable") { appsTable(suite) }
        suite.run("\(t).testModelCards") { modelCards(suite) }
        suite.run("\(t).testWindowStrings") { windowStrings(suite) }
        return caseNames.count
    }

    // MARK: pages

    private static func pages(_ suite: TestSuite) {
        let name = "LuskoWriterWindowTests.testPages"
        typealias P = LuskoWriterPage
        suite.expect(P.allCases.map(\.title) == ["Overview", "Behavior", "Apps", "Dictionary", "Rewriting", "Appearance", "Prompt and Rules"],
                     "\(name): the seven pages, in sidebar order (\(P.allCases.map(\.title)))")
        suite.expect(P.Group.top.pages == [.overview] && P.Group.writing.pages == [.behavior, .apps, .dictionary, .rewriting]
                        && P.Group.system.pages == [.appearance, .rules],
                     "\(name): the sidebar's three groups")
        suite.expect(P.Group.top.title == nil && P.Group.writing.title == "Writing" && P.Group.system.title == "System", "\(name): the group headings")
        suite.expect(P.allCases.filter(\.followsMasterSwitch) == [.behavior, .apps, .dictionary, .rewriting],
                     "\(name): only the Writing pages go quiet while Strike is off")
        suite.expect(Set(P.allCases.map(\.symbol)).count == 7, "\(name): every page has its own symbol")
        suite.expect(P.allCases.map(\.stripTitle) == ["Overview", "Behavior", "Apps", "Dictionary", "Rewriting", "Look", "Rules"],
                     "\(name): the section strip's short words, in order (\(P.allCases.map(\.stripTitle)))")
        suite.expect(P.allCases.allSatisfy { $0.stripTitle.count <= 10 }, "\(name): every strip word is short enough for eight to share Lusko's narrowest page")
        suite.expect(P.named("apps") == .apps && P.named("rules") == .rules, "\(name): a deep link names a page by its id")
        suite.expect(P.named("nonsense") == nil && P.named(nil) == nil && P.named("Apps") == nil, "\(name): anything else is no page")
    }

    private static func navigation(_ suite: TestSuite) {
        let name = "LuskoWriterWindowTests.testNavigation"
        let navigation = LuskoWriterNavigation()
        suite.expect(navigation.take() == nil, "\(name): nothing asked for, nothing taken")
        navigation.page = .dictionary
        suite.expect(navigation.take() == .dictionary, "\(name): the window takes the page that was asked for")
        suite.expect(navigation.page == nil && navigation.take() == nil, "\(name): it is taken once, so reopening does not jump back")

        // A window already open subscribes; the request arrives whole, and only once.
        var received: [LuskoWriterPage] = []
        let watching = navigation.requests.sink { received.append($0) }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        suite.expect(received.isEmpty, "\(name): subscribing asks for nothing")
        navigation.page = .rules
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        suite.expect(received == [.rules], "\(name): a request made while the window is open reaches it (\(received))")
        suite.expect(navigation.page == nil, "\(name): and is cleared")
        // With the request stuck in `page`, the next assignment would take it from inside the setter, an exclusivity trap that kills the runner.
        guard received == [.rules] else { return watching.cancel() }
        navigation.page = .apps
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        suite.expect(received == [.rules, .apps], "\(name): the next one too (\(received))")
        watching.cancel()

        navigation.page = .appearance
        var late: [LuskoWriterPage] = []
        let opening = navigation.requests.sink { late.append($0) }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        suite.expect(late == [.appearance], "\(name): a window opening takes the request made just before it (\(late))")
        opening.cancel()
    }

    // MARK: the window's lifecycle

    private static func activationHold(_ suite: TestSuite) {
        let name = "LuskoWriterWindowTests.testActivationHold"
        var hold = LuskoWriterWindowHold()
        suite.expect(!hold.holding && !hold.windowClosed(), "\(name): closing what was never opened releases nothing")
        suite.expect(hold.windowOpened(), "\(name): the first open retains")
        suite.expect(!hold.windowOpened() && hold.holding, "\(name): showing an open window again does not retain twice")
        suite.expect(hold.windowClosed(), "\(name): the close releases")
        suite.expect(!hold.windowClosed() && !hold.holding, "\(name): a second close does not release twice")
        suite.expect(hold.windowOpened() && hold.windowClosed(), "\(name): a reopened window holds and releases again")
    }

    private static func windowRules(_ suite: TestSuite) {
        let name = "LuskoWriterWindowTests.testWindowRules"
        typealias R = LuskoWriterWindowRules
        suite.expect(R.defaultSize == CGSize(width: 1060, height: 620) && R.minimumSize == CGSize(width: 760, height: 520), "\(name): 1060 x 620, at least 760 x 520")
        suite.expect(R.rootMinimumSize == CGSize(width: 760, height: 468), "\(name): the root view leaves the toolbar's 52 points to the window")
        suite.expect(R.frameName == "MixerWriterWindow", "\(name): the frame autosave name is a stored key")
        suite.expect(R.mayOpen(installed: true) && !R.mayOpen(installed: false), "\(name): opening while Strike is not installed does nothing")
        suite.expect(R.mustClose(installed: false, isOpen: true), "\(name): uninstalled with the window up: it closes")
        suite.expect(!R.mustClose(installed: true, isOpen: true), "\(name): installed: it stays, master switch or not")
        suite.expect(!R.mustClose(installed: false, isOpen: false), "\(name): a closed window has nothing to close")
    }

    // MARK: the hotkey table

    private static func hotkeyTrigger(_ suite: TestSuite) {
        let name = "LuskoWriterWindowTests.testHotkeyTrigger"
        typealias C = LuskoWriterHotkeyConflicts
        let chord = LuskoWriterHotkeyBinding.chordTag
        let defaults = C.defaults()

        // The bug: Toggle ships with no key, and "Key combination" handed it the fix's default, which then collided with the fix.
        suite.expect(defaults[.toggle] == LuskoWriterHotkeyBinding.none, "\(name): Toggle ships with no hotkey")
        suite.expect(C.kindChange(tag: chord, for: .toggle, in: defaults) == .record,
                     "\(name): Key combination on a hotkey with no chord opens the recorder (\(C.kindChange(tag: chord, for: .toggle, in: defaults)))")
        suite.expect(C.defaultChord(for: .toggle) == nil, "\(name): Toggle has no default chord to fall back on")

        var withKey = defaults
        let mine = GlobalShortcut(keyCode: 40, modifiers: [.control, .option])
        withKey[.toggle] = .chord(mine)
        suite.expect(C.kindChange(tag: chord, for: .toggle, in: withKey) == .bind(.chord(mine)), "\(name): a chord already set stays")

        var doubled = defaults
        doubled[.rewrite] = .doubleTap(.shift)
        suite.expect(C.kindChange(tag: chord, for: .rewrite, in: doubled) == .bind(.chord(LuskoWriterDefaults.defaultRewriteHotkey)),
                     "\(name): back to a chord, an action with a default takes it")

        var taken = defaults
        taken[.fix] = .doubleTap(.control)
        taken[.toggle] = .chord(LuskoWriterDefaults.defaultHotkey)
        suite.expect(C.kindChange(tag: chord, for: .fix, in: taken) == .record, "\(name): a default another action holds opens the recorder, never a refusal")

        suite.expect(C.kindChange(tag: LuskoWriterHotkeyBinding.noneTag, for: .fix, in: defaults) == .bind(.none), "\(name): Off binds nothing")
        suite.expect(C.kindChange(tag: "double:option", for: .fix, in: defaults) == .bind(.doubleTap(.option)), "\(name): the fix row takes a double tap too")
        doubled[.toggle] = .doubleTap(.option)
        suite.expect(C.kindChange(tag: "double:option", for: .fix, in: doubled) == .refused("Another Strike action already uses this key."),
                     "\(name): a double tap another action holds is refused with the message")
        suite.expect(C.doubleTapActions.contains(.fix) && C.doubleTapActions.contains(.rewrite) && C.doubleTapActions.contains(.toggle),
                     "\(name): the driver registers a double tap on the fix row too")
        suite.expect(LuskoWriterHotkeyBinding.kindChoices.map(\.title) == ["Key combination", "Double-tap Shift", "Double-tap Control", "Double-tap Option", "Double-tap Command", "Off"],
                     "\(name): the Trigger popup")
        suite.expect(LuskoWriterHotkeyBinding.kindChoices.allSatisfy { choice in
            let binding: LuskoWriterHotkeyBinding = choice.tag == LuskoWriterHotkeyBinding.chordTag ? .chord(mine)
                : choice.tag == LuskoWriterHotkeyBinding.noneTag ? .none : LuskoWriterHotkeyBinding(storage: choice.tag)
            return binding.kindTag == choice.tag
        }, "\(name): every choice reads back as itself")
        suite.expect(LuskoWriterHotkeyBinding.doubleTap(.command).doubleTapGlyph == "\u{2318} \u{2318}" && LuskoWriterHotkeyBinding.none.doubleTapGlyph == nil,
                     "\(name): the Keys column's glyph")
    }

    private static func hotkeyStorage(_ suite: TestSuite) {
        let name = "LuskoWriterWindowTests.testHotkeyStorage"
        let suiteName = "vorss.tests.lusko-writer.window.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else { return suite.expect(false, "\(name): no defaults suite") }
        defer { defaults.removePersistentDomain(forName: suiteName) }
        func fix() -> LuskoWriterHotkeyBinding? { LuskoWriterSettings.load(from: defaults).hotkeyBindings[.fix] }

        suite.expect(fix() == .chord(LuskoWriterDefaults.defaultHotkey), "\(name): nothing stored: the default chord")
        let mine = GlobalShortcut(keyCode: 40, modifiers: [.control, .option])
        defaults.set(mine.storageValue, forKey: LuskoWriterDefaults.hotkeyKey)
        suite.expect(fix() == .chord(mine), "\(name): a stored chord is the fix key, not the default (\(String(describing: fix())))")
        defaults.set("double:shift", forKey: LuskoWriterDefaults.hotkeyKey)
        suite.expect(fix() == .doubleTap(.shift), "\(name): the fix key may be a double tap")
        defaults.set("", forKey: LuskoWriterDefaults.hotkeyKey)
        suite.expect(fix() == LuskoWriterHotkeyBinding.none, "\(name): the fix key may be off")
        defaults.set("not a shortcut", forKey: LuskoWriterDefaults.hotkeyKey)
        suite.expect(fix() == .chord(LuskoWriterDefaults.defaultHotkey), "\(name): garbage is the default chord")

        typealias D = LuskoWriterDefaults
        suite.expect(D.storageKey(for: .fix) == "mixer.writer.hotkey" && D.storageKey(for: .rewrite) == "mixer.writer.rewriteHotkey"
                        && D.storageKey(for: .toggle) == "mixer.writer.toggleHotkey" && D.storageKey(for: .accept) == "mixer.writer.acceptHotkey",
                     "\(name): each row writes its own key")
    }

    // MARK: the panel model, as the window reads it

    private static func input(app: String? = "com.apple.Notes") -> LuskoWriterPanelModel.Input {
        var input = LuskoWriterPanelModel.Input()
        if let app {
            input.appBundleID = app
            input.appName = "Notes"
            input.resolution = LuskoWriterResolution(mode: .automatic, source: .globalDefault)
        }
        input.timeText = { _ in "3:42 PM" }
        input.appDisplayName = { $0 == "com.apple.MobileSMS" ? "Messages" : "?" }
        return input
    }

    private static func panelForWindow(_ suite: TestSuite) {
        let name = "LuskoWriterWindowTests.testPanelForWindow"
        let on = LuskoWriterPanelModel.make(input())
        suite.expect(on.statusTitle == "On" && on.showsPause && on.showsModeRows && on.overviewDetail == "Automatic in Notes", "\(name): on")

        var paused = input()
        paused.paused = true
        let p = LuskoWriterPanelModel.make(paused)
        suite.expect(p.statusTitle == "Paused" && p.showsPause && p.showsModeRows && p.overviewDetail == "Resume it here or in the Lusko panel.", "\(name): paused")

        var off = input()
        off.enabled = false
        let o = LuskoWriterPanelModel.make(off)
        suite.expect(o.statusTitle == "Off" && !o.showsPause && !o.showsModeRows && o.overviewDetail == "Turn it on with the switch above.", "\(name): off")

        var access = input()
        access.accessibilityGranted = false
        let a = LuskoWriterPanelModel.make(access)
        suite.expect(a.statusTitle == "Needs access" && !a.showsPause, "\(name): needs access has nothing to pause")
        suite.expect(!a.showsModeRows && a.overviewDetail == "Allow it in System Settings to fix text as you type.", "\(name): and the dropdown hides its mode rows")

        var fixed = input()
        fixed.lastFix = LuskoWriterLastFix(before: "Did you recieve the new mix", line: "Did you receive the new mix", changedWords: ["recieve"], bundleID: "com.apple.MobileSMS")
        let f = LuskoWriterPanelModel.make(fixed).lastFix
        suite.expect(f?.kind == "Spelling" && f?.appName == "Messages", "\(name): the card names the kind and the app (\(String(describing: f?.kind)), \(String(describing: f?.appName)))")
        suite.expect(f?.addWords == ["recieve"], "\(name): the word to add")

        suite.expect(LuskoWriterStrings.fixKind([.article, .spelling]) == "Spelling" && LuskoWriterStrings.fixKind([.agreement]) == "Grammar"
                        && LuskoWriterStrings.fixKind([.endMark]) == "Punctuation" && LuskoWriterStrings.fixKind([.comma]) == "Punctuation"
                        && LuskoWriterStrings.fixKind([.capital]) == "Capital letter", "\(name): the chip's words")
        suite.expect(LuskoWriterStrings.fixKind([]) == nil && LuskoWriterStrings.fixKind([.other]) == nil, "\(name): no kind, no chip")
    }

    private static func fixParts(_ suite: TestSuite) {
        let name = "LuskoWriterWindowTests.testFixParts"
        typealias Run = LuskoWriterFixParts.Run
        func text(_ runs: [Run]) -> String { runs.map(\.text).joined() }
        func changed(_ runs: [Run]) -> [String] { runs.filter(\.changed).map(\.text) }

        let one = LuskoWriterFixParts.parts(before: "Did you recieve the new mix", after: "Did you receive the new mix")
        suite.expect(one.before == [Run(text: "Did you ", changed: false), Run(text: "recieve", changed: true), Run(text: " the new mix", changed: false)],
                     "\(name): the typed word is the one run struck (\(one.before))")
        suite.expect(one.after == [Run(text: "Did you ", changed: false), Run(text: "receive", changed: true), Run(text: " the new mix", changed: false)],
                     "\(name): the fixed word is the one run bold (\(one.after))")

        let two = LuskoWriterFixParts.parts(before: "teh plan works, i think", after: "the plan works, I think")
        suite.expect(changed(two.before) == ["teh", "i"] && changed(two.after) == ["the", "I"], "\(name): two changes, two runs on each side")
        suite.expect(text(two.before) == "teh plan works, i think" && text(two.after) == "the plan works, I think", "\(name): no text is lost")

        let grew = LuskoWriterFixParts.parts(before: "see you soon", after: "see you soon.")
        suite.expect(changed(grew.before).isEmpty && changed(grew.after) == ["."], "\(name): an insertion marks only the line as fixed")

        let same = LuskoWriterFixParts.parts(before: "all good", after: "all good")
        suite.expect(same.before == [Run(text: "all good", changed: false)] && same.after == same.before, "\(name): nothing changed, nothing marked")

        let cut = LuskoWriterFixParts.parts(before: "\u{2026}abc plan teh end", after: "\u{2026}bc plan the end")
        suite.expect(changed(cut.before) == ["teh"] && changed(cut.after) == ["the"], "\(name): the start of two excerpts is the cut, not a fix (\(changed(cut.before)))")
    }

    // MARK: the Apps table

    private static func appsTable(_ suite: TestSuite) {
        let name = "LuskoWriterWindowTests.testAppsTable"
        typealias R = LuskoWriterAppRules
        typealias M = LuskoWriterAppsModel
        let rows = R.rows(userRules: ["com.example.mine": .automatic, "com.apple.Terminal": .endingOnly], ownBundleID: "cloud.noet.lusko",
                          autoSwitched: ["com.tinyspeck.slackmacgap"], listed: ["com.brave.Browser", "com.example.mine", "com.1password.1password"])
        let names = ["com.brave.Browser": "Brave Browser", "com.example.mine": "mine", "com.tinyspeck.slackmacgap": "Slack",
                     "com.apple.Terminal": "Terminal", "com.apple.dt.Xcode": "Xcode"]
        let entries = M.entries(rows: rows, name: { names[$0] ?? $0 },
                                status: { row in
                                    if row.pattern == "com.tinyspeck.slackmacgap" {
                                        return LuskoWriterAppStatus(badge: .paste, autoSwitchReason: "Manual (auto-switched): 3 failed fixes")
                                    }
                                    return LuskoWriterAppStatus(badge: row.pattern == "com.example.mine" ? .ax : nil, autoSwitchReason: nil)
                                },
                                chromium: { $0 == "com.brave.Browser" })
        func entry(_ pattern: String) -> LuskoWriterAppsEntry? { entries.first { $0.pattern == pattern } }

        suite.expect(entry("com.brave.Browser")?.origin == .installed && entry("com.brave.Browser")?.originText == "Default mode"
                        && entry("com.brave.Browser")?.chromium == true,
                     "\(name): a browser with no rule is listed, so its accessibility switch is reachable")
        suite.expect(rows.filter { $0.pattern == "com.example.mine" }.count == 1 && entry("com.example.mine")?.origin == .custom, "\(name): listing never doubles a row")
        suite.expect(rows.filter { $0.pattern == "com.1password.1password" }.allSatisfy { $0.origin == .locked }, "\(name): listing never reopens a password manager")
        suite.expect(entries.last?.pattern == "com.jetbrains.*", "\(name): a prefix rule, with no name, sorts last")
        suite.expect(entries.prefix(5).map(\.name) == ["Brave Browser", "mine", "Slack", "Terminal", "Xcode"],
                     "\(name): the apps with names come first, in any case (\(entries.prefix(5).map(\.name)))")
        suite.expect(entries.dropFirst(5).dropLast().allSatisfy { $0.name == $0.pattern }, "\(name): then the ids of apps not on this Mac")

        let locked = entry("com.1password.1password")
        suite.expect(locked?.modeControl == .locked && locked?.originText == "Always off" && locked?.canChooseProfile == false
                        && locked?.canExclude == false && locked?.hasActions == false, "\(name): a password manager offers nothing")
        let terminal = entry("com.apple.Terminal")
        suite.expect(terminal?.modeControl == .picker([.off, .endingOnly]) && terminal?.originText == "Changed" && terminal?.canReset == true,
                     "\(name): a terminal keeps its two modes; a changed row can be reset")
        let slack = entry("com.tinyspeck.slackmacgap")
        suite.expect(slack?.modeControl == .switchedManual && slack?.originText == "Switched to Manual" && slack?.canExclude == false
                        && slack?.autoSwitchReason == "Manual (auto-switched): 3 failed fixes", "\(name): an auto-switched app shows why, with no picker")
        suite.expect(slack?.switchedModes == LuskoWriterAppRules.allowedModes(forPattern: "com.tinyspeck.slackmacgap") && slack?.switchedModes.isEmpty == false
                        && LuskoWriterStrings.modeManualAuto == "Manual (auto)",
                     "\(name): the auto-switched row is labelled Manual (auto) and its menu lists the app's modes")
        let mine = entry("com.example.mine")
        suite.expect(mine?.originText == "Yours" && mine?.canRemove == true && mine?.canExclude == true && mine?.showsProfileInTable == true && mine?.badge == .ax,
                     "\(name): the person's own rule")
        let xcode = entry("com.apple.dt.Xcode")
        suite.expect(xcode?.mode == .off && xcode?.showsProfileInTable == false && xcode?.canChooseProfile == true && xcode?.canExclude == false
                        && xcode?.originText == "Shipped" && xcode?.hasActions == false,
                     "\(name): an app that is off has no profile in the table and nothing to exclude")
        let jetbrains = entry("com.jetbrains.*")
        suite.expect(jetbrains?.isPattern == true && jetbrains?.canChooseProfile == false && jetbrains?.name == "com.jetbrains.*" && jetbrains?.chromium == false,
                     "\(name): a prefix rule has no profile")

        suite.expect(M.filtered(entries, query: "  ").count == entries.count, "\(name): an empty search shows everything")
        suite.expect(M.filtered(entries, query: "BRAVE").map(\.pattern) == ["com.brave.Browser"], "\(name): the search matches the name, any case")
        suite.expect(M.filtered(entries, query: "tinyspeck").map(\.pattern) == ["com.tinyspeck.slackmacgap"], "\(name): and the bundle id")
        suite.expect(M.filtered(entries, query: "no such app").isEmpty, "\(name): and nothing else")
    }

    // MARK: the Language Model page

    private static func modelCards(_ suite: TestSuite) {
        let name = "LuskoWriterWindowTests.testModelCards"
        typealias S = LuskoWriterModelStatus
        let qwen = LuskoWriterModelManifest.qwen3_4bInstruct
        let qwen35 = LuskoWriterModelManifest.qwen35_4b
        let ornith = LuskoWriterModelManifest.ornith15_9b
        suite.expect(qwen.shortName == "Qwen3 4B" && qwen35.shortName == "Qwen3.5 4B" && ornith.shortName == "Ornith 1.5 9B", "\(name): the short names")

        // Cards in manifest order: Qwen3 4B (index 0), Qwen3.5 4B (1), Ornith (2). The sizes shown are weights plus projector.
        let idle = S.cards(selectedID: qwen.id, states: [qwen.id: .ready, qwen35.id: .absent, ornith.id: .absent], downloadingID: nil, fraction: 0)
        suite.expect(idle.map(\.name) == ["Qwen3 4B", "Qwen3.5 4B", "Ornith 1.5 9B"] && idle.map(\.tier) == ["Fast", "Fast", "Best"], "\(name): one card per model")
        suite.expect(idle[0].isSelected && !idle[1].isSelected && !idle[2].isSelected && idle[0].isDefault && !idle[1].isDefault && !idle[2].isDefault,
                     "\(name): selected and default")
        suite.expect(idle[0].meta == "2.5 GB \u{00B7} Apache-2.0 licence" && idle[1].meta == "3.4 GB \u{00B7} Apache-2.0 licence"
                        && idle[2].meta == "6.7 GB \u{00B7} MIT licence", "\(name): size and licence (\(idle.map(\.meta)))")
        suite.expect(idle[0].status == "Downloaded" && idle[0].showsRemove && !idle[0].showsDownload && !idle[0].showsResume, "\(name): a ready model can be removed")
        suite.expect(idle[2].status == "Not downloaded" && idle[2].showsDownload && !idle[2].showsRemove && !idle[2].showsResume, "\(name): an absent one can be downloaded")

        let half = ornith.totalBytes / 2
        let partial = S.cards(selectedID: qwen.id, states: [ornith.id: .partial(bytes: half)], downloadingID: nil, fraction: 0)
        suite.expect(partial[2].status == "Partly downloaded (50%)" && partial[2].showsResume && partial[2].showsRemove && !partial[2].showsDownload, "\(name): a partial one resumes")
        suite.expect(partial[0].status == "Not downloaded", "\(name): a model missing from the states is absent")

        let running = S.cards(selectedID: qwen.id, states: [qwen.id: .ready, qwen35.id: .absent, ornith.id: .absent], downloadingID: ornith.id, fraction: 0.25)
        suite.expect(running[2].isDownloading && running[2].status == "Downloading... 25%" && running[2].fraction == 0.25, "\(name): the running download")
        suite.expect(!running[0].isDownloading && running[0].fraction == 0 && !running[1].isDownloading, "\(name): only that card shows it")
        suite.expect(running.allSatisfy { !$0.showsDownload && !$0.showsResume && !$0.showsRemove }, "\(name): one at a time: no card offers anything else meanwhile")

        let wrong = S.cards(selectedID: qwen.id, states: [qwen.id: .wrongSize(bytes: 3)], downloadingID: nil, fraction: 0)
        suite.expect(wrong[0].showsRemove && !wrong[0].showsDownload && wrong[0].status == "The model file is damaged. Remove it and download again.", "\(name): a damaged file is removed first")

        suite.expect(S.overviewLine(qwen, state: .ready, downloading: nil) == "Qwen3 4B, downloaded", "\(name): Health, ready")
        suite.expect(S.overviewLine(qwen, state: .absent, downloading: nil) == "Qwen3 4B, not downloaded", "\(name): Health, absent")
        suite.expect(S.overviewLine(qwen, state: .absent, downloading: 0.4) == "Qwen3 4B, downloading 40%", "\(name): Health, downloading")
        suite.expect(S.overviewLine(ornith, state: .partial(bytes: half), downloading: nil) == "Ornith 1.5 9B, partly downloaded (50%)", "\(name): Health, partial")

        typealias T = LuskoWriterStrings
        let shipped = LuskoWriterProfile.builtInProfiles()
        let mine = LuskoWriterProfile(name: "Mine", instruction: "x")
        suite.expect(LuskoWriterProfileResolution.displayOrder([mine] + shipped.reversed()).map(\.name) == ["Improve", "Spelling only", "Spelling and Grammar", "Professional", "Friendly", "Concise", "Plain", "Mine"],
                     "\(name): the shipped profiles in their order, then the person's own")
        let held = T.unloadDetail(rssBytes: 11_300_000_000, modelBytes: 6_701_795_488)
        suite.expect(held.contains(T.modelSize(11_300_000_000)) && !held.contains(T.modelSize(6_701_795_488)) && !held.contains("about 3 GB"),
                     "\(name): while loaded, the figure is what the helper holds: \(held)")
        let unloaded = T.unloadDetail(rssBytes: nil, modelBytes: 6_701_795_488)
        suite.expect(unloaded.contains(T.modelSize(6_701_795_488) + " or more"), "\(name): not loaded, the model's own size: \(unloaded)")
        let page = LuskoAIModelsStrings.en
        suite.expect(page.unloadDetail(rssBytes: 11_300_000_000, modelBytes: 1).contains(T.modelSize(11_300_000_000))
                     && page.unloadDetail(rssBytes: nil, modelBytes: 2_497_281_120).contains(T.modelSize(2_497_281_120) + " or more"),
                     "\(name): AI Models says the same figures")
        suite.expect(T.engineText(helperPresent: false, modelReady: true, runningState: nil, rssBytes: nil) == "Engine unavailable. Strike is using rules only.", "\(name): no helper")
        suite.expect(T.engineText(helperPresent: true, modelReady: false, runningState: nil, rssBytes: nil) == "Waiting for the model.", "\(name): no model")
        suite.expect(T.engineText(helperPresent: true, modelReady: true, runningState: nil, rssBytes: nil) == "Not loaded. Strike loads the model when you start typing.", "\(name): not loaded")
        suite.expect(T.engineText(helperPresent: true, modelReady: true, runningState: "ready", rssBytes: 3_000_000_000) == "Engine: ready (3.0 GB)", "\(name): running")
    }

    // MARK: strings

    private static func windowStrings(_ suite: TestSuite) {
        let name = "LuskoWriterWindowTests.testWindowStrings"
        typealias T = LuskoWriterStrings
        suite.expect(T.panelAddWord("recieve") == "Add \u{201C}recieve\u{201D} to dictionary", "\(name): the Add button")
        suite.expect(T.openStrike == "Open Strike\u{2026}", "\(name): the way into the window")
        suite.expect(T.overviewUndoLine("Messages") == "Undo from the Lusko menu or with \u{2318}Z in Messages", "\(name): the Overview's quiet line")
        suite.expect(LuskoWriterMode.automatic.help.hasPrefix("Automatic fixes") && LuskoWriterMode.sentenceEnd.help.hasPrefix("Sentence-end fixes")
                        && LuskoWriterMode.manual.help.hasPrefix("Manual only") && LuskoWriterMode.off.help.hasPrefix("Off leaves"), "\(name): each mode's line")
        let standard = LuskoWriterStrikeLine.Tuning.standard
        suite.expect(T.appearanceTiming(standard, opacity: 0.6) == "Sweep 600 ms \u{00B7} Hold 1000 ms \u{00B7} Fade 800 ms \u{00B7} Opacity 0.60 \u{00B7} 2400 ms in total",
                     "\(name): the stage's timing line reads the shipped defaults (\(T.appearanceTiming(standard, opacity: 0.6)))")
        suite.expect(T.triggerT3Value(1.2) == "1.2 s" && T.dictTab("Never change", 4) == "Never change  4" && T.appsSuggestedCount(1) == "1 app" && T.appsSuggestedCount(8) == "8 apps",
                     "\(name): the small counts")
        suite.expect(T.panelSettings == "Settings\u{2026}", "\(name): the dropdown's way to Strike's settings, beside Open Strike")
        let strings = LuskoWriterPage.allCases.map(\.title) + LuskoWriterPage.Group.allCases.compactMap(\.title) + [
            T.openStrike, T.panelSettings, T.openSystemSettings, T.statusOn, T.statusPaused, T.statusOff, T.statusNeedsAccess, T.pageAppearanceShort, T.pageModelShort, T.pageRulesShort,
            T.overviewOffDetail, T.overviewPausedDetail, T.overviewLastUsedApp, T.overviewNoFix, T.overviewHealth, T.rulesPromptDetail, T.rulesSafety,
            T.panelOffDetail, T.panelAutoSwitchedNote, T.panelEngineRulesOnly, T.modeHelpAutomatic, T.modeHelpSentenceEnd, T.modeHelpManual, T.modeHelpOff,
        ]
        suite.expect(strings.count == 33,"\(name): the list this test means to cover: got \(strings.count)")
        for text in strings {
            suite.expect(!text.contains("Writer"), "\(name): a user-visible string says Writer: \(text.prefix(60))")
            // The Strike window is Today's record now and holds no setting, so nothing may send a person there to change one.
            suite.expect(!text.contains("Strike window") && !text.contains("in the window"), "\(name): the setup lives on Strike's page now, not in its window: \(text.prefix(60))")
        }
        let pointers = [T.panelOffDetail, T.panelAutoSwitchedNote]
        suite.expect(pointers.allSatisfy { $0.contains("Strike\u{2019}s settings") || $0.contains("Strike's settings") },
                     "\(name): the dropdown's pointers name Strike's settings, where the switch and Apps are (\(pointers))")
    }
}
