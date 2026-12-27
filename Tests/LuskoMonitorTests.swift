// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// IA track C: System Monitor and the Lusko dropdown. Drives the shipped rules
// (`LuskoMonitorTabs`, `LuskoMonitorFormat`, `LuskoMenuRows`); expected values
// are written out by hand, not derived from the code under test.

import Foundation

enum LuskoMonitorTests {
    static func run(_ suite: TestSuite) {
        let monitor = LuskoNavCatalog.item(forID: "systemMonitor")
        suite.expect(monitor?.members.contains("processes") == true && monitor?.kind == .monitor,
                     "monitor: Processes is a tab of the one System Monitor item")
        tabsFollowInstalls(suite)
        readoutLandsOnItsTab(suite)
        rememberedTab(suite)
        dropdownOpensTheWindow(suite)
        numbers(suite)
        rowsFollowTheList(suite)
        cloudMountWithoutItsHelper(suite)
        reorderKeepsHiddenEntries(suite)
        whatAClickDoes(suite)
    }

    private static func installed(_ features: Set<String>) -> (String) -> Bool { { features.contains($0) } }

    private static let everything: Set<String> = ["monitorCPU", "monitorMemory", "monitorDisk", "monitorNetwork",
                                                  "monitorPower", "processes", "monitorGPU", "fanControl",
                                                  "connectedDevices"]

    // MARK: Tabs

    private static func tabsFollowInstalls(_ suite: TestSuite) {
        let n = "monitor tabs"
        let all = installed(everything)
        suite.expect(LuskoMonitorTabs.tabs(for: .window, isInstalled: all).map(\.rawValue)
                        == ["cpu", "memory", "disk", "network", "battery", "processes", "gpu", "fans", "devices"],
                     "\(n): the window has every installed tab, solar.io's six first")
        suite.expect(LuskoMonitorTabs.tabs(for: .menu, isInstalled: all).map(\.rawValue)
                        == ["cpu", "memory", "disk", "network", "battery", "processes"],
                     "\(n): the dropdown strip holds the six")

        let noProcessesNoDisk = installed(everything.subtracting(["processes", "monitorDisk"]))
        suite.expect(LuskoMonitorTabs.tabs(for: .menu, isInstalled: noProcessesNoDisk).map(\.rawValue)
                        == ["cpu", "memory", "network", "battery"],
                     "\(n): an uninstalled module loses its tab")

        let onlyFans = installed(["fanControl"])
        suite.expect(LuskoMonitorTabs.tabs(for: .menu, isInstalled: onlyFans).isEmpty
                        && LuskoMonitorTabs.tabs(for: .window, isInstalled: onlyFans) == [.fans]
                        && LuskoMonitorTabs.hasAnyTab(isInstalled: onlyFans),
                     "\(n): an optional tab alone still opens the window")
        suite.expect(!LuskoMonitorTabs.hasAnyTab(isInstalled: installed(["mixer", "keepAwake"])),
                     "\(n): nothing installed, no System Monitor")

        suite.expect(LuskoMenuRows.isInstalled("systemMonitor", isFeatureInstalled: installed(["processes"]))
                        && !LuskoMenuRows.isInstalled("systemMonitor", isFeatureInstalled: installed(["mixer"])),
                     "\(n): the item counts as installed while any tab is")
    }

    private static func readoutLandsOnItsTab(_ suite: TestSuite) {
        let n = "monitor readout"
        let window = LuskoMonitorTabs.tabs(for: .window, isInstalled: installed(everything))
        let expected: [(String, LuskoMonitorTab)] = [("cpu", .cpu), ("memory", .memory), ("disk", .disk),
                                                     ("network", .network), ("battery", .battery), ("power", .battery),
                                                     ("gpu", .gpu), ("fan", .fans), ("connectedDevices", .devices)]
        for (metric, tab) in expected {
            let got = LuskoMonitorTabs.tab(forMetric: metric, in: window)
            suite.expect(got == tab, "\(n): the \(metric) readout opens \(tab.rawValue), got \(got?.rawValue ?? "nil")")
        }
        let six = LuskoMonitorTabs.tabs(for: .menu, isInstalled: installed(everything))
        suite.expect(LuskoMonitorTabs.tab(forMetric: "gpu", in: six) == .cpu
                        && LuskoMonitorTabs.tab(forMetric: "fan", in: six) == .cpu
                        && LuskoMonitorTabs.tab(forMetric: "connectedDevices", in: six) == .cpu,
                     "\(n): GPU, fan and devices fall back to CPU, whose System card carries them")
        let noCPU = LuskoMonitorTabs.tabs(for: .window, isInstalled: installed(["monitorNetwork", "processes"]))
        suite.expect(LuskoMonitorTabs.tab(forMetric: "cpu", in: noCPU) == .network,
                     "\(n): a readout whose tab is gone opens the first tab")
        suite.expect(LuskoMonitorTabs.tab(forMetric: "cpu", in: []) == nil, "\(n): no tabs, nowhere to land")
    }

    // MARK: Dropdown to window

    private static func dropdownOpensTheWindow(_ suite: TestSuite) {
        let n = "monitor dropdown"
        let window = LuskoMonitorTabs.tabs(for: .window, isInstalled: installed(everything))
        // The six cards each open the window on their own tab; Open (nil) opens it on the remembered tab.
        let cards = LuskoMonitorTabs.tabs(for: .menu, isInstalled: installed(everything))
        suite.expect(cards == [.cpu, .memory, .disk, .network, .battery, .processes],
                     "\(n): six cards")
        for card in cards {
            suite.expect(LuskoMonitorTabs.landing(for: card, in: window) == card, "\(n): \(card.rawValue) card opens its own tab")
        }
        suite.expect(LuskoMonitorTabs.landing(for: nil, in: window) == nil, "\(n): Open keeps the remembered tab")
        let noDisk = LuskoMonitorTabs.tabs(for: .window, isInstalled: installed(everything.subtracting(["monitorDisk"])))
        suite.expect(LuskoMonitorTabs.landing(for: .disk, in: noDisk) == nil, "\(n): a tab the window lacks falls back to the remembered one")
    }

    private static func rememberedTab(_ suite: TestSuite) {
        let n = "monitor remembered tab"
        let domain = "vorss.tests.lusko-monitor-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }

        LuskoMonitorTabs.save(.disk, for: .window, in: defaults)
        suite.expect(defaults.string(forKey: "mixer.systemMonitor.tab") == "disk", "\(n): the window keeps its tab")
        let six = LuskoMonitorTabs.tabs(for: .menu, isInstalled: installed(everything))
        suite.expect(LuskoMonitorTabs.resolve(LuskoMonitorTabs.savedTab(.window, in: defaults), in: six) == .disk,
                     "\(n): the saved tab comes back")
        let noDisk = LuskoMonitorTabs.tabs(for: .menu, isInstalled: installed(everything.subtracting(["monitorDisk"])))
        suite.expect(LuskoMonitorTabs.resolve("disk", in: noDisk) == .cpu
                        && LuskoMonitorTabs.resolve("nonsense", in: six) == .cpu
                        && LuskoMonitorTabs.resolve(nil, in: six) == .cpu,
                     "\(n): an uninstalled, unknown or missing tab falls back to the first")
    }

    // MARK: Numbers

    private static func numbers(_ suite: TestSuite) {
        let n = "monitor numbers"
        let originalLocale = MetricFormat.locale
        MetricFormat.locale = Locale(identifier: "en_US_POSIX")
        defer { MetricFormat.locale = originalLocale }

        suite.expect(LuskoMonitorFormat.cpu(usage: 0.234) == LuskoMonitorReadout("23%", fraction: 0.234),
                     "\(n): CPU is a percent with its bar")
        suite.expect(LuskoMonitorFormat.cpu(usage: nil) == nil, "\(n): no CPU reading yet, no number")

        let memory = LuskoMonitorFormat.memory(used: 12 * 1_073_741_824, total: 16 * 1_073_741_824)
        suite.expect(memory?.value == "75%" && memory?.unit == "" && memory?.fraction == 0.75,
                     "\(n): memory is the used share, got \(String(describing: memory))")
        suite.expect(LuskoMonitorFormat.memory(used: 1, total: 0) == nil, "\(n): a zero total is not 100%")

        let disk = LuskoMonitorFormat.disk(freeBytes: 412_000_000_000, totalBytes: 1_000_000_000_000)
        suite.expect(disk?.value == "412" && disk?.unit == "GB free",
                     "\(n): disk reads free space, got \(String(describing: disk))")
        suite.expect(disk.map { abs(($0.fraction ?? 0) - 0.588) < 0.0001 } == true,
                     "\(n): the disk bar is how full it is")
        suite.expect(LuskoMonitorFormat.disk(freeBytes: 2_500_000_000, totalBytes: nil)
                        == LuskoMonitorReadout("2.5", "GB free", fraction: nil),
                     "\(n): no total, no bar")

        let down = LuskoMonitorFormat.network(downBytesPerSec: 1_500_000, recentPeak: 3_000_000, inBits: false)
        suite.expect(down == LuskoMonitorReadout("1.4", "MB/s", fraction: 0.5),
                     "\(n): download speed against the recent peak, got \(String(describing: down))")
        let bits = LuskoMonitorFormat.network(downBytesPerSec: 125_000, recentPeak: 0, inBits: true)
        suite.expect(bits == LuskoMonitorReadout("1.0", "Mbps", fraction: 1),
                     "\(n): the bits unit when the panel uses it, got \(String(describing: bits))")
        suite.expect(LuskoMonitorFormat.network(downBytesPerSec: 0, recentPeak: 0, inBits: false)?.fraction == 0,
                     "\(n): an idle link has an empty bar, not a full one")
        suite.expect(LuskoMonitorFormat.network(downBytesPerSec: .nan, recentPeak: 0, inBits: false) == nil,
                     "\(n): a broken reading is no number")

        suite.expect(LuskoMonitorFormat.battery(percent: 80, hasBattery: true) == LuskoMonitorReadout("80%", fraction: 0.8),
                     "\(n): battery charge")
        suite.expect(LuskoMonitorFormat.battery(percent: nil, hasBattery: false) == LuskoMonitorReadout("AC", "power"),
                     "\(n): a Mac with no battery says AC power")
        suite.expect(LuskoMonitorFormat.battery(percent: nil, hasBattery: true) == nil,
                     "\(n): a battery not read yet is no number")

        suite.expect(LuskoMonitorFormat.topProcess(name: "Safari", footprintBytes: 3 * 1_073_741_824)
                        == LuskoMonitorReadout("Safari", "3.0 GB"),
                     "\(n): the top process and its memory")
        suite.expect(LuskoMonitorFormat.topProcess(name: "", footprintBytes: 1) == nil,
                     "\(n): no name, no tile text")

        suite.expect(LuskoMonitorFormat.split("412 GB") == ("412", "GB") && LuskoMonitorFormat.split("AC") == ("AC", ""),
                     "\(n): the number and its unit split on the last space")
    }

    // MARK: Rows

    private static func rowsFollowTheList(_ suite: TestSuite) {
        let n = "menu rows"
        let stored = ["keepAwake", "systemMonitor", "downloader", "notARealItem", "cloudMount", "keepAwake", "mixerConfig"]
        let all: (String) -> Bool = { _ in true }
        suite.expect(LuskoMenuRows.rowIDs(stored: stored, isFeatureInstalled: all)
                        == ["keepAwake", "downloader", "cloudMount"],
                     "\(n): stored order, without the monitor card, unknown items, repeats or gear items")
        suite.expect(LuskoMenuRows.showsMonitor(stored: stored, isFeatureInstalled: all)
                        && !LuskoMenuRows.showsMonitor(stored: ["keepAwake"], isFeatureInstalled: all),
                     "\(n): the System Monitor card shows only while it is in the list")

        let noDownloader: (String) -> Bool = { $0 != "downloader" }
        suite.expect(LuskoMenuRows.rowIDs(stored: stored, isFeatureInstalled: noDownloader) == ["keepAwake", "cloudMount"],
                     "\(n): an uninstalled item is skipped")
        suite.expect(!LuskoMenuRows.showsMonitor(stored: stored, isFeatureInstalled: { !everything.contains($0) }),
                     "\(n): no monitor tab installed, no card")

        let addable = LuskoMenuRows.addable(stored: ["keepAwake", "systemMonitor"], ownIcons: ["downloader"],
                                            isFeatureInstalled: { $0 != "mixer" })
        suite.expect(addable.contains("brightness") && addable.contains("screenshot"),
                     "\(n): an installed item that is in neither list can be added")
        suite.expect(!addable.contains("keepAwake") && !addable.contains("systemMonitor") && !addable.contains("downloader")
                        && !addable.contains("mixer") && !addable.contains("mixerConfig"),
                     "\(n): rows, own icons, uninstalled and gear items cannot, got \(addable)")
    }

    /// A build without `lusko-rclone`: Cloud Mount's "Show in menu bar" reads Off and is locked, the Lusko menu
    /// has no Cloud Mount row and does not offer one, and the stored choice survives for a build that has it.
    private static func cloudMountWithoutItsHelper(_ suite: TestSuite) {
        let n = "cloud mount unavailable"
        let bundle = "/Applications/Lusko.app"
        let helper = bundle + "/Contents/Helpers/lusko-rclone"
        suite.expect(!LuskoBuildAvailability.canRun("cloudMount", bundlePath: bundle, isExecutable: { _ in false }),
                     "\(n): no helper in the bundle, Cloud Mount cannot run")
        suite.expect(LuskoBuildAvailability.canRun("cloudMount", bundlePath: bundle, isExecutable: { $0 == helper }),
                     "\(n): the helper at Contents/Helpers/lusko-rclone, it can")
        suite.expect(LuskoBuildAvailability.canRun("downloader", bundlePath: bundle, isExecutable: { _ in false })
                        && LuskoBuildAvailability.canRun("keepAwake", bundlePath: bundle, isExecutable: { _ in false }),
                     "\(n): items without a bundled helper are never held back by it")

        typealias Control = LuskoMenuPlacement.Control
        suite.expect(LuskoMenuPlacement.control(stored: .inMenu, canRun: false) == Control(mode: .off, isEnabled: false),
                     "\(n): In Lusko menu stored, the control shows Off, locked")
        suite.expect(LuskoMenuPlacement.control(stored: .ownIcon, canRun: false) == Control(mode: .off, isEnabled: false),
                     "\(n): Own icon stored, the control shows Off, locked")
        suite.expect(LuskoMenuPlacement.control(stored: .inMenu, canRun: true) == Control(mode: .inMenu, isEnabled: true)
                        && LuskoMenuPlacement.control(stored: .off, canRun: true) == Control(mode: .off, isEnabled: true),
                     "\(n): a build that can run it shows the stored choice and lets it change")

        let stored = ["keepAwake", "cloudMount", "downloader"]
        let all: (String) -> Bool = { _ in true }
        let noCloud: (String) -> Bool = { $0 != "cloudMount" }
        suite.expect(LuskoMenuRows.rowIDs(stored: stored, isFeatureInstalled: all, canRun: noCloud)
                        == ["keepAwake", "downloader"],
                     "\(n): the Lusko menu has no Cloud Mount row")
        suite.expect(LuskoMenuRows.rowIDs(stored: stored, isFeatureInstalled: all) == ["keepAwake", "cloudMount", "downloader"],
                     "\(n): with the helper the row is back in its stored place")
        suite.expect(!LuskoMenuRows.addable(stored: ["keepAwake"], ownIcons: [], isFeatureInstalled: all, canRun: noCloud)
                        .contains("cloudMount")
                        && LuskoMenuRows.addable(stored: ["keepAwake"], ownIcons: [], isFeatureInstalled: all)
                        .contains("cloudMount"),
                     "\(n): the menu editor does not offer Cloud Mount while it cannot run")
        let hidden = LuskoMenuRows.rowIDs(stored: stored, isFeatureInstalled: all, canRun: noCloud)
        suite.expect(LuskoMenuRows.reordered(stored: stored, visible: hidden, from: IndexSet(integer: 1), to: 0)
                        == ["downloader", "cloudMount", "keepAwake"],
                     "\(n): reordering the menu keeps Cloud Mount's stored slot")
    }

    private static func reorderKeepsHiddenEntries(_ suite: TestSuite) {
        let n = "menu reorder"
        let stored = ["keepAwake", "systemMonitor", "downloader", "flash", "cloudMount", "mixer"]
        // flash uninstalled: the user sees four rows and the card.
        let visible = ["keepAwake", "downloader", "cloudMount", "mixer"]
        suite.expect(LuskoMenuRows.reordered(stored: stored, visible: visible, from: IndexSet(integer: 3), to: 0)
                        == ["mixer", "systemMonitor", "keepAwake", "flash", "downloader", "cloudMount"],
                     "\(n): moving the last row to the top keeps the card and the hidden item in their slots")
        suite.expect(LuskoMenuRows.reordered(stored: stored, visible: visible, from: IndexSet(integer: 0), to: 2)
                        == ["downloader", "systemMonitor", "keepAwake", "flash", "cloudMount", "mixer"],
                     "\(n): moving down one place, as List.onMove counts it")
        suite.expect(LuskoMenuRows.reordered(stored: stored, visible: visible, from: IndexSet(integer: 1), to: 1) == stored,
                     "\(n): dropping a row on itself changes nothing")
        let reordered = LuskoMenuRows.reordered(stored: stored, visible: visible, from: IndexSet(integer: 2), to: 0)
        suite.expect(Set(reordered) == Set(stored) && reordered.count == stored.count,
                     "\(n): nothing is lost or doubled")
    }

    private static func whatAClickDoes(_ suite: TestSuite) {
        let n = "menu row click"
        let none: (String) -> Bool = { _ in false }
        let expected: [(String, LuskoMenuRowAction)] = [
            ("keepAwake", .section("keepAwake")),
            ("brightness", .section("brightness")),
            ("mixer", .section("mixer")),
            ("audioPriority", .section("mixer")),
            ("quickToggles", .section("toggles")),
            ("wallpaper", .section("wallpaper")),
            ("downloader", .section("mixer.panel/downloader")),
            ("cloudMount", .section("mixer.panel/cloudMount")),
            ("cameraMic", .section("mixer.panel/cameraMic")),
            ("clipboardHistory", .tool(.clipboard)),
            ("uninstaller", .tool(.uninstaller)),
            ("mediaTools", .tool(.media)),
            ("screenshot", .perform),
            ("scratchpad", .perform),
            ("cleaningMode", .perform),
            ("dockClick", .toggle),
            ("middleClick", .toggle),
            ("notARealItem", .settings),
        ]
        for (id, action) in expected {
            let got = LuskoMenuRows.action(for: id, canOpen: none)
            suite.expect(got == action, "\(n): \(id) does \(action), got \(got)")
        }
        // Once an app registers its window, the row opens it instead.
        let downloaderOpens: (String) -> Bool = { $0 == "downloader" }
        suite.expect(LuskoMenuRows.action(for: "downloader", canOpen: downloaderOpens) == .openApp,
                     "\(n): an app with a window opens it")
        suite.expect(LuskoMenuRows.action(for: "cleaner", canOpen: { _ in true }) == .tool(.cleaner),
                     "\(n): Cleaner shows its panel, which leads into its window")
        suite.expect(LuskoMenuRows.action(for: "uninstaller", canOpen: { _ in true }) == .openApp,
                     "\(n): the Uninstaller goes straight to its screen")
        suite.expect(LuskoMenuRows.action(for: "cloudMount", canOpen: { $0 == "cloudMount" }) == .section("mixer.panel/cloudMount"),
                     "\(n): a utility with a card still drills in")
        suite.expect(LuskoMenuRows.hasInlineSwitch("keepAwake", action: .section("keepAwake"))
                        && LuskoMenuRows.hasInlineSwitch("dockClick", action: .toggle)
                        && !LuskoMenuRows.hasInlineSwitch("downloader", action: .section("mixer.panel/downloader")),
                     "\(n): Keep awake and plain utilities carry a switch")
    }
}
