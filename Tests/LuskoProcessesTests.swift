// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Processes module (docs/lusko/PROCESSES_MODULE_PLAN.md §9). Pure cores only: the parsers, grouping, origin,
// the memory ledger, the kill plan, the list model and the window rules. Every expected value is written out
// by hand (never derived from the constant it pins). Fixtures follow real `top` and `launchctl print` output
// captured on a test Mac (macOS 27.2).

import Foundation

enum LuskoProcessesTests {
    static func run(_ suite: TestSuite) {
        for (kind, allowed) in [(LuskoGroupKind.macOS, false), (.app, true)] {
            let group = LuskoProcessGroup(id: "g", name: "g", kind: kind, rule: .macOS, bundlePath: nil, members: [])
            suite.expect(group.allowsGroupKill == allowed, "group kill: macOS refused, apps allowed (\(kind))")
        }
        suite.run("LuskoProcessesTests.testTopParserReadsUnitsAndHeader") { testTopParser(suite) }
        suite.run("LuskoProcessesTests.testTopParserRefusesGarbage") { testTopGarbage(suite) }
        suite.run("LuskoProcessesTests.testLaunchctlServiceList") { testServiceList(suite) }
        suite.run("LuskoProcessesTests.testLaunchctlServiceDetail") { testServiceDetail(suite) }
        suite.run("LuskoProcessesTests.testBraveIsOneGroupAndSumsItsHelpers") { testBrave(suite) }
        suite.run("LuskoProcessesTests.testNestedHelperAppsFoldIntoTheOuterApp") { testNestedHelpers(suite) }
        suite.run("LuskoProcessesTests.testVendorDaemonsShareOneGroup") { testVendor(suite) }
        suite.run("LuskoProcessesTests.testHomebrewPythonJobsGroupByLabel") { testPythonJobs(suite) }
        suite.run("LuskoProcessesTests.testMacOSGroupAndAncestorRule") { testMacOSAndAncestors(suite) }
        suite.run("LuskoProcessesTests.testDeveloperToolsAreNotVendorGroups") { testDeveloperTools(suite) }
        suite.run("LuskoProcessesTests.testGroupLeadAndSameNamedApps") { testLeadAndDuplicates(suite) }
        suite.run("LuskoProcessesTests.testUnreadableMemoryIsCountedNotZeroed") { testUnreadable(suite) }
        suite.run("LuskoProcessesTests.testOriginKinds") { testOrigins(suite) }
        suite.run("LuskoProcessesTests.testMemoryLedgerMatchesTheFormulas") { testLedger(suite) }
        suite.run("LuskoProcessesTests.testKillPlanNeverTouchesAReusedPid") { testKillPlan(suite) }
        suite.run("LuskoProcessesTests.testListModelSortFilterSearch") { testListModel(suite) }
        suite.run("LuskoProcessesTests.testLaunchItems") { testLaunchItems(suite) }
        suite.run("LuskoProcessesTests.testLaunchItemPlanTargetsTheGuiDomain") { testLaunchPlanTargets(suite) }
        suite.run("LuskoProcessesTests.testLaunchItemPlanRefusals") { testLaunchPlanRefusals(suite) }
        suite.run("LuskoProcessesTests.testLaunchItemPlanExecution") { testLaunchPlanExecution(suite) }
        suite.run("LuskoProcessesTests.testPrintDisabledParser") { testPrintDisabled(suite) }
        suite.run("LuskoProcessesTests.testWindowRulesAndHold") { testWindow(suite) }
        suite.run("LuskoProcessesTests.testDefaultsAndRegistration") { testDefaults(suite) }
        suite.run("LuskoProcessesTests.testDumpIsJSONWithoutEnvironment") { testDump(suite) }
        suite.run("LuskoProcessesTests.testTopCPUUsesTheLastSampleBlock") { testTopCPU(suite) }
        suite.run("LuskoProcessesTests.testGPUUsageMath") { testGPUUsage(suite) }
        suite.run("LuskoProcessesTests.testCPUGPUGroupSumsAndSort") { testCPUGPUSort(suite) }
    }

    // MARK: Builders

    private static let me: UInt32 = 501

    private static func facts(_ pid: Int32, ppid: Int32 = 1, uid: UInt32 = 501, name: String, path: String? = nil,
                              mb: UInt64? = nil, app: LuskoAppRef? = nil, signature: LuskoCodeSignature? = nil,
                              start: UInt64? = nil) -> LuskoProcessFacts {
        LuskoProcessFacts(identity: LuskoProcessIdentity(pid: pid, startMicros: start ?? UInt64(pid) * 1_000),
                          ppid: ppid, uid: uid, name: name, path: path,
                          footprintBytes: mb.map { $0 * 1_048_576 }, responsibleApp: app, signature: signature)
    }

    private static let brave = LuskoAppRef(name: "Brave Browser", bundleID: "com.brave.Browser",
                                           bundlePath: "/Applications/Brave Browser.app")
    private static let braveMain = "/Applications/Brave Browser.app/Contents/MacOS/Brave Browser"
    private static let braveHelper = "/Applications/Brave Browser.app/Contents/Frameworks/Brave Browser Framework.framework/Versions/1/Helpers/Brave Browser Helper (Renderer).app/Contents/MacOS/Brave Browser Helper (Renderer)"

    private static func group(_ groups: [LuskoProcessGroup], _ name: String) -> LuskoProcessGroup? {
        groups.first { $0.name == name }
    }

    // MARK: Parsers

    private static let topSample = """
    Processes: 1731 total, 3 running, 1728 sleeping, 12279 threads
    PhysMem: 113G used (7899M wired, 21G compressor), 13G unused.

    PID    MEM
    99759  9825K
    99528  21M
    860    3135M
    4955   1.5G
    300    12M+
    301    7M-
    0      31M
    """

    private static func testTopParser(_ suite: TestSuite) {
        let parsed = LuskoTopParser.parse(topSample)
        suite.expect(parsed?.count == 7, "seven rows parse, header and summary lines are skipped")
        suite.expect(parsed?[99759] == 10_060_800, "9825K is 9825 * 1024 bytes")
        suite.expect(parsed?[99528] == 22_020_096, "21M is 21 * 1048576 bytes")
        suite.expect(parsed?[860] == 3_287_285_760, "3135M")
        suite.expect(parsed?[4955] == 1_610_612_736, "1.5G")
        suite.expect(parsed?[300] == 12_582_912, "a trailing + is dropped")
        suite.expect(parsed?[301] == 7_340_032, "a trailing - is dropped")
        suite.expect(parsed?[0] == 32_505_856, "pid 0 is kept")

        let reordered = LuskoTopParser.parse("MEM COMMAND PID\n12M launchd 1\n2K foo 22\n")
        suite.expect(reordered?[1] == 12_582_912 && reordered?[22] == 2_048, "columns are found by header, not position")
        suite.expect(LuskoTopParser.bytes(fromTopSize: "0B") == 0, "0B")
        suite.expect(LuskoTopParser.bytes(fromTopSize: "2T") == 2_199_023_255_552, "2T")
    }

    private static func testTopGarbage(_ suite: TestSuite) {
        suite.expect(LuskoTopParser.parse("") == nil, "empty input is nil")
        suite.expect(LuskoTopParser.parse("top: command not found") == nil, "no header is nil")
        suite.expect(LuskoTopParser.parse("PID MEM\n") == nil, "a header with no rows is nil")
        suite.expect(LuskoTopParser.parse("PID MEM\nabc xyz\n12 lots\n") == nil, "rows that do not parse give nil")
        suite.expect(LuskoTopParser.bytes(fromTopSize: "12Q") == nil, "an unknown unit is nil")
        suite.expect(LuskoTopParser.bytes(fromTopSize: "M") == nil, "a unit with no number is nil")
        suite.expect(LuskoTopParser.bytes(fromTopSize: "-3M") == nil, "a negative number is nil")
    }

    /// Real `top -l 2 -s 1 -n 3 -o cpu -stats pid,cpu,mem` output (a test Mac, 2026-11-21): the first block is the
    /// since-start sample with 0.0 everywhere, the second is the real rate.
    private static let topTwoSamples = """
    Processes: 1415 total, 4 running, 1411 sleeping, 10246 threads
    2026/11/21 19:33:44
    Load Avg: 4.43, 4.13, 5.54
    CPU usage: 13.74% user, 2.67% sys, 83.57% idle
    PhysMem: 124G used (5790M wired, 15G compressor), 2479M unused.

    PID    %CPU MEM
    99775  0.0  3760K
    99745  0.0  2400K
    99742  0.0  2272K
    Processes: 1415 total, 4 running, 1411 sleeping, 10246 threads
    2026/11/21 19:33:45
    PhysMem: 124G used (5790M wired, 15G compressor), 2479M unused.

    PID    %CPU MEM
    57029  74.6 199M+
    26089  38.4 8992K+
    63317  16.9 921M+
    """

    private static func testTopCPU(_ suite: TestSuite) {
        let rows = LuskoTopParser.parseRows(topTwoSamples)
        suite.expect(rows?.count == 3, "only the last block's three rows are kept")
        suite.expect(rows?[57029]?.cpu == 74.6 && rows?[57029]?.bytes == 208_666_624, "cpu and memory of the busiest process")
        suite.expect(rows?[26089]?.cpu == 38.4 && rows?[63317]?.cpu == 16.9, "the other rows")
        suite.expect(rows?[99775] == nil, "a process only in the first block is dropped")
        suite.expect(LuskoTopParser.parse(topTwoSamples)?.count == 3, "the memory-only parse reads the same last block")
        let memOnly = LuskoTopParser.parseRows("PID MEM\n12 5M\n")
        suite.expect(memOnly?[12]?.cpu == nil && memOnly?[12]?.bytes == 5_242_880, "no %CPU column leaves cpu nil")
        suite.expect(LuskoTopParser.parseRows("PID %CPU MEM\n12 abc xyz\n") == nil, "unparseable rows give nil")
    }

    private static func testGPUUsage(_ suite: TestSuite) {
        suite.expect(LuskoGPUUsage.pid(fromCreator: "pid 175, WindowServer") == 175, "creator string parses")
        suite.expect(LuskoGPUUsage.pid(fromCreator: "pid 452, AXVisualSupportA") == 452, "another real creator")
        suite.expect(LuskoGPUUsage.pid(fromCreator: "kernel_task") == nil && LuskoGPUUsage.pid(fromCreator: "pid x, y") == nil, "garbage is nil")
        // Real WindowServer AppUsage from a test Mac: two Metal clients, plus an empty one.
        var totals: LuskoGPUUsage.Totals = [:]
        let usage: [[String: Any]] = [["API": "Metal", "accumulatedGPUTime": NSNumber(value: 1_751_475_543_958 as UInt64)],
                                      ["API": "Metal", "accumulatedGPUTime": NSNumber(value: 461_377_833 as UInt64)]]
        LuskoGPUUsage.add(creator: "pid 175, WindowServer", appUsage: usage, to: &totals)
        LuskoGPUUsage.add(creator: "pid 175, WindowServer", appUsage: [], to: &totals)
        LuskoGPUUsage.add(creator: "pid 9, x", appUsage: [["API": "Metal"]], to: &totals)
        suite.expect(totals[175] == 1_751_936_921_791, "a pid's clients add up")
        suite.expect(totals[9] == 0, "an entry with no number counts as zero")

        // 0.5 s of GPU time over 2 s is 25 %; a dropped counter and a new pid have no figure.
        let pct = LuskoGPUUsage.percentages(previous: [1: 1_000, 2: 5_000, 3: 100],
                                            current: [1: 1_000 + 500_000_000, 2: 100, 4: 777, 3: 100],
                                            elapsedSeconds: 2)
        suite.expect(pct[1] == 25, "0.5 s busy in 2 s is 25 percent")
        suite.expect(pct[3] == 0, "an unchanged counter is 0")
        suite.expect(pct[2] == nil && pct[4] == nil, "a counter that fell, or a new pid, has no delta")
        let over = LuskoGPUUsage.percentages(previous: [1: 0], current: [1: 9_000_000_000], elapsedSeconds: 1)
        suite.expect(over[1] == 100, "clamped to 100")
        suite.expect(LuskoGPUUsage.percentages(previous: [1: 0], current: [1: 5], elapsedSeconds: 0).isEmpty, "no elapsed time gives nothing")
    }

    private static func testCPUGPUSort(_ suite: TestSuite) {
        func f(_ pid: Int32, _ name: String, cpu: Double?, gpu: Double?) -> LuskoProcessFacts {
            LuskoProcessFacts(identity: LuskoProcessIdentity(pid: pid, startMicros: UInt64(pid)), ppid: 1, uid: me, name: name,
                              path: "/Applications/\(name).app/Contents/MacOS/\(name)", footprintBytes: 1_048_576,
                              responsibleApp: LuskoAppRef(name: name, bundleID: nil, bundlePath: "/Applications/\(name).app"),
                              cpuPercent: cpu, gpuPercent: gpu)
        }
        let groups = LuskoProcessGrouping.group([f(1, "A", cpu: 10, gpu: 1), f(2, "A", cpu: 15.5, gpu: 2),
                                                 f(3, "B", cpu: 20, gpu: 40), f(4, "C", cpu: nil, gpu: nil)],
                                                jobsByPid: [:], currentUID: me)
        let a = group(groups, "A")
        suite.expect(a?.cpuPercent == 25.5 && a?.gpuPercent == 3, "a group sums its members")
        suite.expect(group(groups, "C")?.hasCPUReading == false && a?.hasGPUReading == true, "a group with no readings says so")
        var query = LuskoProcessesQuery()
        query.toggleSort(.cpu)
        suite.expect(!query.ascending && LuskoProcessesListModel.visible(groups, query: query).map(\.name) == ["A", "B", "C"], "cpu, highest first")
        query.toggleSort(.gpu)
        suite.expect(LuskoProcessesListModel.visible(groups, query: query).map(\.name) == ["B", "A", "C"], "gpu, highest first")
        query.toggleSort(.gpu)
        suite.expect(LuskoProcessesListModel.visible(groups, query: query).map(\.name) == ["C", "A", "B"], "gpu, lowest first")
        query.toggleSort(.cpu)
        let flat = LuskoProcessesListModel.flatMembers(groups, query: query).map(\.facts.pid)
        suite.expect(flat == [3, 2, 1, 4], "flat view sorts processes by cpu")
        let json = LuskoProcessesDump.json(LuskoProcessesSnapshot(takenAt: Date(), groups: groups, totals: LuskoProcessTotals([]), ledger: nil,
                                                                  usedFallbackMemory: false, launchdUnavailable: false,
                                                                  gpuUtilizationPercent: 7))
        suite.expect(json.contains("\"cpuPercent\" : 25.5") && json.contains("\"gpuUtilizationPercent\" : 7"), "the dump carries cpu, gpu and the device figure")
    }

    private static let listSample = "gui/501 = {\n\ttype = login\n\tenvironment = {\n\t\tSOME_TOKEN => do-not-read-me\n\t}\n\n\tservices = {\n"
        + "\t\t   97697      0 \tcom.example.agent.worker\n"
        + "\t\t   10618      - \tcom.dev.portfwd-fleetdir\n"
        + "\t\t       0      0 \tcom.dev.homeclaw\n"
        + "\t\t       0   (pe) \tcom.apple.kernelmanager_helper\n"
        + "\t\t     944      - \tapplication.com.shahine.homeclaw.20645943.20645951\n"
        + "\t}\n\n\tunrelated = {\n\t\t   55      - \tnot.a.service\n\t}\n}\n"

    private static func testServiceList(_ suite: TestSuite) {
        let entries = LuskoLaunchctlParser.parseServiceList(listSample)
        suite.expect(entries.count == 5, "five services, the later block is ignored")
        suite.expect(entries[0] == LuskoLaunchctlListing(label: "com.example.agent.worker", pid: 97697), "pid and label")
        suite.expect(entries[2].pid == nil, "pid 0 is no process")
        suite.expect(entries[3].label == "com.apple.kernelmanager_helper" && entries[3].pid == nil, "a (pe) status line parses")
        suite.expect(entries[4].pid == 944, "application job pid")
        suite.expect(!entries.contains { $0.label.contains("SOME_TOKEN") || $0.label == "not.a.service" }, "no environment or other blocks")
        suite.expect(LuskoLaunchctlParser.parseServiceList("nothing useful").isEmpty, "garbage is empty, not a crash")
    }

    private static let detailAgent = "gui/501/com.dev.tts-lab = {\n\tactive count = 1\n"
        + "\tpath = /Users/exampleuser/Library/LaunchAgents/com.dev.tts-lab.plist\n\ttype = LaunchAgent\n\tstate = running\n\n"
        + "\tprogram = /opt/homebrew/bin/exampletool\n\targuments = {\n\t\t/opt/homebrew/bin/exampletool\n\t\trun\n\t}\n\n"
        + "\tinherited environment = {\n\t\tSECRET_TOKEN => abc123\n\t}\n\n"
        + "\tpid = 4975\n\tspawn type = daemon (3)\n\tjob state = running\n"
        + "\tproperties = keepalive | runatload | inferred program | managed LWCR | has LWCR\n}\n"

    private static let detailApp = "gui/501/application.com.shahine.homeclaw.20645943.20645951 = {\n"
        + "\tpath = (submitted by runningboardd.178)\n\ttype = Submitted\n\tstate = running\n"
        + "\tbundle id = com.shahine.homeclaw\n\tbundle path = /Applications/HomeClaw.app\n"
        + "\tprogram = /Applications/HomeClaw.app/Contents/MacOS/HomeClaw\n\tpid = 944\n\tspawn type = app (1)\n"
        + "\tproperties = dataless file mode | wait for debugger | app\n}\n"

    private static func testServiceDetail(_ suite: TestSuite) {
        let agent = LuskoLaunchctlParser.parseServiceDetail(detailAgent, label: "com.dev.tts-lab", domain: .user)
        suite.expect(agent?.plistPath == "/Users/exampleuser/Library/LaunchAgents/com.dev.tts-lab.plist", "plist path")
        suite.expect(agent?.type == .agent, "LaunchAgent type")
        suite.expect(agent?.program == "/opt/homebrew/bin/exampletool", "program")
        suite.expect(agent?.pid == 4975, "pid")
        suite.expect(agent?.keepAlive == true && agent?.runAtLoad == true, "keepalive and runatload flags")
        suite.expect(agent?.submittedBy == nil && agent?.bundlePath == nil, "no submitter or bundle")

        let app = LuskoLaunchctlParser.parseServiceDetail(detailApp, label: "application.x", domain: .user)
        suite.expect(app?.type == .app, "spawn type app wins over Submitted")
        suite.expect(app?.submittedBy == "runningboardd.178", "submitted by")
        suite.expect(app?.plistPath == nil, "a submitted job has no plist")
        suite.expect(app?.bundleID == "com.shahine.homeclaw" && app?.bundlePath == "/Applications/HomeClaw.app", "bundle")
        suite.expect(app?.keepAlive == false, "no keepalive")

        suite.expect(LuskoLaunchctlParser.parseServiceDetail("Could not find service", label: "x", domain: .user) == nil,
                     "an error message is not a job")
    }

    // MARK: Grouping

    private static func testBrave(_ suite: TestSuite) {
        var all = [facts(100, name: "Brave Browser", path: braveMain, mb: 800, app: brave)]
        for i in 0..<20 {
            all.append(facts(200 + Int32(i), ppid: 100, name: "Brave Browser Helper (Renderer)", path: braveHelper,
                             mb: 100 + UInt64(i), app: brave))
        }
        all.append(facts(900, name: "Finder", path: "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder", mb: 50,
                         app: LuskoAppRef(name: "Finder", bundleID: "com.apple.finder", bundlePath: "/System/Library/CoreServices/Finder.app")))
        let groups = LuskoProcessGrouping.group(all, jobsByPid: [:], currentUID: me)
        let braveGroup = group(groups, "Brave Browser")
        suite.expect(groups.count == 2, "Brave's 21 processes are one row, Finder is the other")
        suite.expect(braveGroup?.processCount == 21, "all 21 members are listed")
        // 800 + (100 + 101 + ... + 119) = 800 + 2190 = 2990 MB
        suite.expect(braveGroup?.footprintBytes == 2_990 * 1_048_576, "the group is the plain sum of its members")
        suite.expect(braveGroup?.rule == .responsibleApp && braveGroup?.kind == .app, "placed by the responsibility rule")
        suite.expect(braveGroup?.members.first?.facts.pid == 100, "largest member first")
        suite.expect(groups.first?.name == "Brave Browser", "groups are ordered by memory")
    }

    private static func testNestedHelpers(_ suite: TestSuite) {
        // No responsibility answer (a root helper, or another user's process): the path decides.
        let all = [facts(10, name: "Brave Browser", path: braveMain, mb: 10),
                   facts(11, ppid: 10, name: "Helper", path: braveHelper, mb: 20)]
        let groups = LuskoProcessGrouping.group(all, jobsByPid: [:], currentUID: me)
        suite.expect(groups.count == 1 && groups[0].name == "Brave Browser", "the nested Helper.app folds into the OUTER app")
        suite.expect(groups[0].rule == .insideAppBundle, "recorded as the bundle rule")
        suite.expect(groups[0].bundlePath == "/Applications/Brave Browser.app", "bundle path is the outermost .app")
    }

    private static let bitdefender = LuskoCodeSignature(teamID: "GUNFMW623Y", organization: "Bitdefender SRL", isApple: false)

    private static func testVendor(_ suite: TestSuite) {
        let all = [facts(30, uid: 0, name: "EndpointSecurity", path: "/Library/Bitdefender/AVP/EndpointSecurityforMac.app/Contents/MacOS/x", mb: 3_000, signature: bitdefender),
                   facts(31, uid: 0, name: "bdservicehost", path: "/Library/Bitdefender/AVP/bdservicehost", mb: 700, signature: bitdefender),
                   facts(32, uid: 0, name: "bdsd", path: "/Library/Bitdefender/AVP/bdsd", mb: 70, signature: bitdefender)]
        let groups = LuskoProcessGrouping.group(all, jobsByPid: [:], currentUID: me)
        suite.expect(groups.count == 2, "the app-bundled daemon is its own app group, the two plain daemons are a vendor group")
        let vendor = group(groups, "Bitdefender SRL")
        suite.expect(vendor?.kind == .vendor && vendor?.rule == .vendor, "vendor rule")
        suite.expect(vendor?.processCount == 2 && vendor?.footprintBytes == 770 * 1_048_576, "two daemons, 770 MB")

        let plain = [facts(40, uid: 0, name: "a", path: "/Library/Bitdefender/a", mb: 1, signature: bitdefender),
                     facts(41, uid: 0, name: "b", path: "/Library/Bitdefender/b", mb: 2, signature: bitdefender)]
        suite.expect(LuskoProcessGrouping.group(plain, jobsByPid: [:], currentUID: me).count == 1, "same Team ID is one group")
    }

    private static func testPythonJobs(_ suite: TestSuite) {
        let python = "/opt/homebrew/Cellar/python@3.13/3.13.1/Frameworks/Python.framework/Versions/3.13/Resources/Python.app/Contents/MacOS/Python"
        let adHoc = LuskoCodeSignature(teamID: nil, organization: nil, isApple: false)
        func job(_ label: String, _ pid: Int32) -> LuskoLaunchJob {
            LuskoLaunchJob(label: label, pid: pid, domain: .user, type: .agent,
                           plistPath: "/Users/exampleuser/Library/LaunchAgents/\(label).plist", program: "/opt/homebrew/bin/python3")
        }
        let all = [facts(50, name: "Python", path: python, mb: 300, signature: adHoc),
                   facts(51, name: "Python", path: python, mb: 200, signature: adHoc),
                   facts(52, name: "Python", path: python, mb: 100, signature: adHoc)]
        let jobs: [Int32: LuskoLaunchJob] = [50: job("com.dev.portfwd", 50), 51: job("com.dev.tts-lab", 51)]
        let groups = LuskoProcessGrouping.group(all, jobsByPid: jobs, currentUID: me)
        suite.expect(groups.count == 3, "two jobs and one job-less python are three rows, not one \"Python\" row")
        suite.expect(group(groups, "com.dev.portfwd")?.rule == .jobLabel, "grouped by launchd label")
        suite.expect(group(groups, "com.dev.tts-lab")?.footprintBytes == 200 * 1_048_576, "each job keeps its own memory")
        suite.expect(group(groups, "Python")?.rule == .insideAppBundle, "a python that no job claims falls back to its bundle")

        // A real app's own LaunchAgent (tied to a bundle) is NOT split off by label.
        var appJob = job("com.example.helper", 60)
        appJob.bundlePath = "/Applications/Example.app"
        let tied = LuskoProcessGrouping.group([facts(60, name: "ExampleHelper", path: "/Applications/Example.app/Contents/Library/LoginItems/H.app/Contents/MacOS/H", mb: 5, signature: adHoc)],
                                              jobsByPid: [60: appJob], currentUID: me)
        suite.expect(tied.first?.name == "Example" && tied.first?.rule == .insideAppBundle, "an app's login item groups under the app")
    }

    private static func testMacOSAndAncestors(_ suite: TestSuite) {
        let apple = LuskoCodeSignature(teamID: nil, organization: nil, isApple: true)
        let all = [facts(1, uid: 0, name: "launchd", path: "/sbin/launchd", mb: 30, signature: apple),
                   facts(70, uid: 0, name: "logd", path: "/usr/libexec/logd", mb: 40),
                   facts(71, uid: 0, name: "WindowServer", path: "/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer", mb: 900),
                   // sshd (macOS) started this user's tool: the tool must not be hidden inside "macOS".
                   facts(72, ppid: 70, name: "mytool", path: "/Users/exampleuser/bin/mytool", mb: 15),
                   // A helper with no path under an app process is adopted by its parent's group.
                   facts(80, name: "Brave Browser", path: braveMain, mb: 100),
                   facts(81, ppid: 80, name: "node", path: "/opt/homebrew/bin/node", mb: 25)]
        let groups = LuskoProcessGrouping.group(all, jobsByPid: [:], currentUID: me)
        let macOS = group(groups, LuskoProcessesStrings.macOSGroup)
        suite.expect(macOS?.processCount == 3 && macOS?.kind == .macOS && macOS?.rule == .macOS, "launchd, logd and WindowServer are one macOS group")
        suite.expect(macOS?.footprintBytes == 970 * 1_048_576, "970 MB")
        suite.expect(group(groups, "mytool") != nil, "a child of a macOS process keeps its own row")
        let braveGroup = group(groups, "Brave Browser")
        suite.expect(braveGroup?.processCount == 2, "the node child joins its parent's app group")
        suite.expect(braveGroup?.rule == .insideAppBundle, "the group's rule is the one that placed its parent, not the adopted one")

        let orphans = [facts(90, name: "python3", path: "/opt/homebrew/bin/python3.13", mb: 40),
                       facts(91, name: "python3", path: "/opt/homebrew/bin/python3.13", mb: 60),
                       facts(92, name: "node", path: "/opt/homebrew/bin/node", mb: 5)]
        let standalone = LuskoProcessGrouping.group(orphans, jobsByPid: [:], currentUID: me)
        suite.expect(standalone.count == 2 && group(standalone, "python3")?.processCount == 2, "the same program merges, a different one does not")
        suite.expect(standalone.allSatisfy { $0.rule == .standalone }, "standalone rule recorded")
    }

    private static func testDeveloperTools(_ suite: TestSuite) {
        // A signed `node` under Homebrew says who built it, not that its processes belong together.
        let node = LuskoCodeSignature(teamID: "HX7739G8FX", organization: "Node.js Foundation", isApple: false)
        let all = [facts(120, name: "node", path: "/opt/homebrew/bin/node", mb: 10, signature: node),
                   facts(121, name: "node", path: "/opt/homebrew/bin/node", mb: 20, signature: node),
                   facts(122, name: "claude", path: "/Users/exampleuser/.local/bin/claude", mb: 30,
                         signature: LuskoCodeSignature(teamID: "Q6L2SF6YDW", organization: "Anthropic PBC", isApple: false))]
        let groups = LuskoProcessGrouping.group(all, jobsByPid: [:], currentUID: me)
        suite.expect(groups.map(\.name).sorted() == ["claude", "node"], "grouped by program, not into \"Node.js Foundation\" or \"Anthropic PBC\"")
        suite.expect(groups.allSatisfy { $0.rule == .standalone }, "standalone rule")
        suite.expect(LuskoProcessGrouping.isInstalledForAllUsers("/Library/Bitdefender/x") && !LuskoProcessGrouping.isInstalledForAllUsers("/opt/homebrew/bin/node"),
                     "only machine-wide install locations count")
    }

    private static func testLeadAndDuplicates(_ suite: TestSuite) {
        // The lead is the member nothing else in the group started, even when a helper is bigger.
        let all = [facts(10, ppid: 1, name: "Brave Browser", path: braveMain, mb: 100, app: brave),
                   facts(11, ppid: 10, name: "Helper", path: braveHelper, mb: 900, app: brave)]
        let group = LuskoProcessGrouping.group(all, jobsByPid: [:], currentUID: me)[0]
        suite.expect(group.members.first?.facts.pid == 11, "members are ordered by memory")
        suite.expect(group.lead?.facts.pid == 10, "but the group's origin is the main process's")
        let system = LuskoProcessGrouping.group([facts(1, uid: 0, name: "launchd", path: "/sbin/launchd", mb: 5)], jobsByPid: [:], currentUID: me)[0]
        suite.expect(system.origin.kind == .system, "the macOS group says it is part of macOS")

        // Two different bundles with one display name stay two rows, and the renamed copy says so.
        let copy = LuskoAppRef(name: "Brave Browser", bundleID: "com.brave.Browser", bundlePath: "/Users/exampleuser/.claude/agent-brave.app")
        let both = LuskoProcessGrouping.group([facts(20, name: "Brave Browser", path: braveMain, mb: 50, app: brave),
                                               facts(21, name: "Brave Browser", path: "/Users/exampleuser/.claude/agent-brave.app/Contents/MacOS/Brave Browser", mb: 40, app: copy)],
                                              jobsByPid: [:], currentUID: me)
        suite.expect(Set(both.map(\.name)) == ["Brave Browser", "Brave Browser (agent-brave)"], "one plain, one marked")

        // Same file name in two folders: the first folder that differs tells them apart.
        let py312 = LuskoAppRef(name: "Python", bundleID: nil, bundlePath: "/opt/homebrew/Cellar/python@3.12/3.12.16/Resources/Python.app")
        let py315 = LuskoAppRef(name: "Python", bundleID: nil, bundlePath: "/opt/homebrew/Cellar/python@3.15/3.15.2/Resources/Python.app")
        let pythons = LuskoProcessGrouping.group([facts(30, name: "Python", path: "/p", mb: 1, app: py312),
                                                  facts(31, name: "Python", path: "/q", mb: 2, app: py315)],
                                                 jobsByPid: [:], currentUID: me)
        suite.expect(Set(pythons.map(\.name)) == ["Python (python@3.12)", "Python (python@3.15)"], "both copies marked by the folder that differs")

        // A program named only by its version takes its folder's name too.
        let versioned = LuskoProcessGrouping.group([facts(40, name: "2.1.309-40c3", path: "/Users/exampleuser/.claude/remote/ccd-cli/2.1.309-40c3", mb: 3)],
                                                   jobsByPid: [:], currentUID: me)
        suite.expect(versioned.first?.name == "ccd-cli 2.1.309-40c3", "folder plus version")
    }

    private static func testUnreadable(_ suite: TestSuite) {
        let all = [facts(110, name: "a", path: "/opt/a", mb: 10), facts(111, name: "a", path: "/opt/a", mb: nil)]
        let group = LuskoProcessGrouping.group(all, jobsByPid: [:], currentUID: me)[0]
        suite.expect(group.unreadableCount == 1 && group.footprintBytes == 10 * 1_048_576, "an unreadable member adds nothing and is counted")
        let totals = LuskoProcessTotals(all)
        suite.expect(totals.processCount == 2 && totals.unreadableCount == 1 && totals.footprintBytes == 10_485_760, "totals")
    }

    // MARK: Origin

    private static func testOrigins(_ suite: TestSuite) {
        func classify(_ f: LuskoProcessFacts, job: LuskoLaunchJob? = nil, others: [LuskoProcessFacts] = []) -> LuskoProcessOrigin {
            let map = Dictionary((others + [f]).map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
            return LuskoProcessOriginClassifier.classify(f, job: job, byPid: map, currentUID: me)
        }
        let app = classify(facts(5, name: "HomeClaw", path: "/Applications/HomeClaw.app/Contents/MacOS/HomeClaw"),
                           job: LuskoLaunchJob(label: "application.com.shahine.homeclaw.1.2", pid: 5, domain: .user, type: .app,
                                               bundlePath: "/Applications/HomeClaw.app"))
        suite.expect(app.kind == .app && app.appName == "HomeClaw", "an application.* job is Opened as an app")

        let agent = classify(facts(6, name: "Python"), job: LuskoLaunchJob(
            label: "com.dev.portfwd-fleetdir", pid: 6, domain: .user, type: .agent,
            plistPath: "/Users/exampleuser/Library/LaunchAgents/com.dev.portfwd-fleetdir.plist", keepAlive: true, runAtLoad: true))
        suite.expect(agent.kind == .launchAgent && agent.location == .yours, "a user LaunchAgent")
        suite.expect(agent.label == "com.dev.portfwd-fleetdir" && agent.plistPath?.hasSuffix("com.dev.portfwd-fleetdir.plist") == true, "label and plist")
        suite.expect(agent.restartsIfQuit && agent.startsAtLogin, "KeepAlive and RunAtLoad are surfaced")

        let daemon = classify(facts(7, uid: 0, name: "bdsd"), job: LuskoLaunchJob(
            label: "com.bitdefender.bdsd", pid: 7, domain: .system, type: .daemon, plistPath: "/Library/LaunchDaemons/com.bitdefender.bdsd.plist"))
        suite.expect(daemon.kind == .launchDaemon && daemon.location == .allUsers, "a /Library LaunchDaemon")

        let apple = classify(facts(8, uid: 0, name: "logd"), job: LuskoLaunchJob(
            label: "com.apple.logd", pid: 8, domain: .system, type: .daemon, plistPath: "/System/Library/LaunchDaemons/com.apple.logd.plist"))
        suite.expect(apple.location == .apple, "Apple's folder")

        let undetailed = classify(facts(9, name: "assistantd"), job: LuskoLaunchJob(label: "com.apple.assistantd", pid: 9, domain: .user))
        suite.expect(undetailed.kind == .launchAgent, "a job whose detail was not read still says agent by its domain")

        let smd = classify(facts(12, name: "helper"), job: LuskoLaunchJob(
            label: "com.example.helper", pid: 12, domain: .user, type: .submitted, submittedBy: "smd.123",
            program: "/Applications/Example.app/Contents/Library/LoginItems/H.app/Contents/MacOS/H"))
        suite.expect(smd.kind == .registeredByApp && smd.appName == "Example", "an SMAppService item names its app")

        let ext = classify(facts(13, uid: 0, name: "ext"), job: LuskoLaunchJob(
            label: "com.vendor.ext", pid: 13, domain: .system, type: .daemon,
            program: "/Library/SystemExtensions/ABC/com.vendor.ext.systemextension/Contents/MacOS/ext"))
        suite.expect(ext.kind == .systemExtension, "a system extension")

        let terminal = facts(20, ppid: 1, name: "Terminal", path: "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal")
        let zsh = facts(21, ppid: 20, name: "zsh")
        let node = facts(22, ppid: 21, name: "node")
        let child = classify(node, others: [terminal, zsh])
        suite.expect(child.kind == .child && child.parentChain == ["zsh", "Terminal"], "the chain stops before launchd: node <- zsh <- Terminal")
        suite.expect(LuskoProcessesStrings.originSummary(child) == "Started by zsh ← Terminal", "summary text")

        let orphan = classify(facts(30, ppid: 1, name: "http-server"))
        suite.expect(orphan.kind == .orphaned, "a user process under launchd that no job claims is Orphaned")
        let xpc = classify(facts(33, ppid: 1, name: "SourceKitService",
                                 path: "/Applications/Xcode.app/Contents/XPCServices/SourceKitService.xpc/Contents/MacOS/SourceKitService"))
        suite.expect(xpc.kind == .launchdService, "an app's XPC service started by launchd is not Orphaned")
        suite.expect(classify(facts(34, ppid: 1, name: "quicklookd", path: "/System/Library/x/quicklookd")).kind == .launchdService,
                     "nor is a macOS helper")
        let orphanParentGone = classify(facts(31, ppid: 4040, name: "stray"))
        suite.expect(orphanParentGone.kind == .unknown, "a parent that is not in the sample is not claimed as an orphan")
        let foreign = classify(facts(32, ppid: 1, uid: 0, name: "mystery"))
        suite.expect(foreign.kind == .unknown, "another user's unclaimed process is Unknown, never wrongly Orphaned")
    }

    // MARK: Ledger

    private static func testLedger(_ suite: TestSuite) {
        let stats = VMStatisticsSnapshot(wiredPages: 500_000, purgeablePages: 100_000, compressorPages: 1_000_000,
                                         externalPages: 200_000, internalPages: 4_000_000, tagStoragePages: 0)
        // A real Mac's shape: 262,144 tag-storage pages of 16 KiB (4.3 GB) that Memory Used counts.
        let tagged = VMStatisticsSnapshot(wiredPages: 500_000, purgeablePages: 100_000, compressorPages: 1_000_000,
                                          externalPages: 200_000, internalPages: 4_000_000, tagStoragePages: 262_144)
        let withTags = LuskoMemoryLedger.make(stats: tagged, totalBytes: 137_438_953_472, pageSize: 16_384, swapUsedBytes: nil)
        suite.expect(withTags.tagStorageBytes == 4_294_967_296, "262,144 pages * 16 KiB is 4 GiB")
        suite.expect(withTags.usedBytes == 92_768_567_296, "the headline counts the tag storage: 88,473,600,000 + 4,294,967,296")
        suite.expect(withTags.splitSumBytes == withTags.usedBytes,
                     "App + Wired + Compressed + Tag storage adds up to the headline exactly")
        let ledger = LuskoMemoryLedger.make(stats: stats, totalBytes: 137_438_953_472, pageSize: 16_384, swapUsedBytes: 1_000)
        suite.expect(ledger.appBytes == 63_897_600_000, "(4,000,000 - 100,000) pages * 16 KiB")
        suite.expect(ledger.wiredBytes == 8_192_000_000, "500,000 pages")
        suite.expect(ledger.compressedBytes == 16_384_000_000, "1,000,000 pages")
        suite.expect(ledger.cachedBytes == 3_276_800_000, "200,000 file-backed pages")
        suite.expect(ledger.usedBytes == 88_473_600_000, "used = app + wired + compressed")
        suite.expect(ledger.swapUsedBytes == 1_000, "swap passes through")
        suite.expect(abs(ledger.usedFraction - 0.6437) < 0.001, "64 percent of 128 GiB")
        suite.expect(ledger.tagStorageBytes == 0 && ledger.splitSumBytes == ledger.usedBytes, "no tag storage: the three-part split already reconciles")

        // What no process holds: App + Compressed minus the footprints, never negative, ignoring rounding noise.
        suite.expect(withTags.heldByNoProcess(processFootprint: 60_000_000_000) == 20_281_600_000, "80.28e9 held - 60e9 in footprints")
        suite.expect(withTags.heldByNoProcess(processFootprint: 90_000_000_000) == 0, "footprints larger than App + Compressed (graphics counted): zero, not negative")
        suite.expect(withTags.heldByNoProcess(processFootprint: 80_000_000_000) == 0, "a 281 MB gap is rounding")
        let zero = LuskoMemoryLedger.make(stats: stats, totalBytes: 0, pageSize: 16_384, swapUsedBytes: nil)
        suite.expect(zero.usedBytes == 0 && zero.usedFraction == 0, "no total gives zeros, not a crash")
    }

    // MARK: Kill plan

    private static func testKillPlan(_ suite: TestSuite) {
        func member(_ pid: Int32, start: UInt64, name: String = "x", uid: UInt32 = 501) -> LuskoProcessMember {
            LuskoProcessMember(facts: facts(pid, uid: uid, name: name, start: start), origin: .unknown)
        }
        let rows = [member(200, start: 1_000), member(201, start: 2_000), member(202, start: 3_000), member(1, start: 4_000, name: "launchd")]
        // 200 is unchanged; 201's pid now belongs to a process that started later; 202 has exited.
        let current: [Int32: UInt64] = [200: 1_000, 201: 2_500, 1: 4_000]
        let plan = LuskoKillPlan.make(for: rows, currentStart: { current[$0] }, isProtected: { $0.name == "launchd" })
        suite.expect(plan.targets.map(\.identity.pid) == [200], "only the unchanged process is a target")
        suite.expect(plan.stale == 2, "a reused pid and an exited process are both stale")
        suite.expect(plan.protected == 1, "launchd is protected")

        let allStale = LuskoKillPlan.make(for: rows, currentStart: { _ in 999 }, isProtected: { _ in false })
        suite.expect(allStale.targets.isEmpty && allStale.stale == 4, "when every start time differs nothing is signalled")
    }

    // MARK: List model

    private static func testListModel(_ suite: TestSuite) {
        let all = [facts(1, name: "zeta", path: "/Applications/Zeta.app/Contents/MacOS/zeta", mb: 100, app: LuskoAppRef(name: "Zeta", bundleID: nil, bundlePath: "/Applications/Zeta.app")),
                   facts(2, name: "zeta2", path: "/Applications/Zeta.app/Contents/MacOS/zeta2", mb: 100, app: LuskoAppRef(name: "Zeta", bundleID: nil, bundlePath: "/Applications/Zeta.app")),
                   facts(3, name: "alpha", path: "/Applications/Alpha.app/Contents/MacOS/alpha", mb: 300, app: LuskoAppRef(name: "Alpha", bundleID: nil, bundlePath: "/Applications/Alpha.app")),
                   facts(4, uid: 0, name: "logd", path: "/usr/libexec/logd", mb: 900),
                   facts(5, name: "srv", path: "/opt/srv", mb: 50)]
        let groups = LuskoProcessGrouping.group(all, jobsByPid: [5: LuskoLaunchJob(label: "com.dev.srv", pid: 5, domain: .user, type: .agent)], currentUID: me)
        var query = LuskoProcessesQuery()
        suite.expect(LuskoProcessesListModel.visible(groups, query: query).map(\.name) == ["macOS", "Alpha", "Zeta", "com.dev.srv"],
                     "default is memory, largest first")
        query.toggleSort(.memory)
        suite.expect(LuskoProcessesListModel.visible(groups, query: query).map(\.name) == ["com.dev.srv", "Zeta", "Alpha", "macOS"],
                     "clicking the active column flips it")
        query.toggleSort(.name)
        suite.expect(query.ascending && LuskoProcessesListModel.visible(groups, query: query).map(\.name) == ["Alpha", "com.dev.srv", "macOS", "Zeta"],
                     "name starts A to Z")
        query.toggleSort(.processes)
        suite.expect(!query.ascending && LuskoProcessesListModel.visible(groups, query: query).first?.name == "Zeta", "process count, most first")

        query = LuskoProcessesQuery(filter: .apps)
        suite.expect(LuskoProcessesListModel.visible(groups, query: query).map(\.name) == ["Alpha", "Zeta"], "Apps chip")
        query.filter = .background
        suite.expect(LuskoProcessesListModel.visible(groups, query: query).map(\.name) == ["com.dev.srv"], "Background chip")
        query.filter = .macOS
        suite.expect(LuskoProcessesListModel.visible(groups, query: query).map(\.name) == ["macOS"], "macOS chip")

        query = LuskoProcessesQuery(search: "ALPHA")
        suite.expect(LuskoProcessesListModel.visible(groups, query: query).map(\.name) == ["Alpha"], "search by name, any case")
        query.search = "/opt/srv"
        suite.expect(LuskoProcessesListModel.visible(groups, query: query).map(\.name) == ["com.dev.srv"], "search by member path")
        query.search = "com.dev.srv"
        suite.expect(LuskoProcessesListModel.visible(groups, query: query).count == 1, "search by launchd label")
        query.search = "nothing-like-this"
        suite.expect(LuskoProcessesListModel.visible(groups, query: query).isEmpty, "no match is empty")
        suite.expect(LuskoProcessesListModel.percentOfMemory(1_000, total: 4_000) == 0.25 && LuskoProcessesListModel.percentOfMemory(1, total: 0) == 0, "percent")
    }

    // MARK: Launch items

    private static func testLaunchItems(_ suite: TestSuite) {
        let present: Set<String> = ["/opt/homebrew/bin/node", "/Applications/Live.app/Contents/MacOS/live"]
        func make(_ plist: [String: Any], _ path: String = "/Users/exampleuser/Library/LaunchAgents/x.plist",
                  loaded: [String: Int32?] = [:]) -> LuskoLaunchItem? {
            LuskoLaunchItems.item(plist: plist, path: path, scope: .yourAgents, loadedPIDs: loaded,
                                  appForBundleID: { $0 == "com.example.app" ? "Example" : nil },
                                  fileExists: { present.contains($0) })
        }
        let script = make(["Label": "com.dev.old", "ProgramArguments": ["/opt/homebrew/bin/node", "/Users/exampleuser/old/server.js"],
                           "RunAtLoad": true, "KeepAlive": ["SuccessfulExit": false]])
        suite.expect(script?.programMissing == true, "the script behind an interpreter is the thing checked: it is gone")
        suite.expect(script?.keepAlive == true && script?.runAtLoad == true, "KeepAlive as a dictionary still means it restarts")
        suite.expect(script?.isLoaded == false && script?.isRunning == false, "not loaded when launchd does not list it")

        let live = make(["Label": "com.example.live", "Program": "/Applications/Live.app/Contents/MacOS/live"], loaded: ["com.example.live": 321])
        suite.expect(live?.programMissing == false && live?.runningPID == 321 && live?.isRunning == true, "present program, running")
        suite.expect(live?.ownerApp == "Live", "owner from the app the program is inside")

        let idle = make(["Label": "com.example.idle", "ProgramArguments": ["/usr/bin/true"], "AssociatedBundleIdentifiers": ["com.example.app"]],
                        loaded: ["com.example.idle": nil])
        suite.expect(idle?.isLoaded == true && idle?.isRunning == false, "loaded but idle")
        suite.expect(idle?.ownerApp == "Example", "owner from the associated bundle id")
        suite.expect(idle?.programMissing == true, "/usr/bin/true is not in this test's file set, so it reads as missing")

        let relative = make(["Label": "com.example.rel", "ProgramArguments": ["launchctl", "load"]])
        suite.expect(relative?.programMissing == false, "a non-absolute program is never called missing")
        suite.expect(make(["Disabled": true], "/Users/exampleuser/Library/LaunchAgents/com.example.fromfile.plist")?.label == "com.example.fromfile",
                     "no Label key falls back to the file name")
        suite.expect(make(["Label": "a", "Disabled": true])?.disabledInPlist == true, "Disabled")

        let ordered = LuskoLaunchItems.ordered([live, idle, script].compactMap { $0 })
        suite.expect(ordered.map(\.label) == ["com.dev.old", "com.example.idle", "com.example.live"],
                     "leftovers first, then not running, then running")
    }

    // MARK: Launch item plans (phase 2)

    private static let planHome = "/Users/tester"

    private static func planItem(label: String = "com.example.job", path: String? = nil, scope: LuskoLaunchItem.Scope = .yourAgents,
                                 loaded: Bool = true) -> LuskoLaunchItem {
        LuskoLaunchItem(label: label, plistPath: path ?? "/Users/tester/Library/LaunchAgents/\(label).plist", scope: scope, program: nil,
                        programMissing: false, ownerApp: nil, runAtLoad: true, keepAlive: false, disabledInPlist: false,
                        isLoaded: loaded, runningPID: nil)
    }

    private static func testLaunchPlanTargets(_ suite: TestSuite) {
        let item = planItem()
        let disable = try? LuskoLaunchItemPlanner.plan(.disable, item: item, uid: 501, home: planHome).get()
        suite.expect(disable?.commands == [
            LuskoLaunchCommand(executable: "/bin/launchctl", arguments: ["bootout", "gui/501/com.example.job"], mustSucceed: true),
            LuskoLaunchCommand(executable: "/bin/launchctl", arguments: ["disable", "gui/501/com.example.job"], mustSucceed: true)],
                     "disable: bootout then disable, both in the user's gui domain")
        suite.expect(disable?.trashPath == nil, "disable leaves the file")
        let idle = try? LuskoLaunchItemPlanner.plan(.disable, item: planItem(loaded: false), uid: 501, home: planHome).get()
        suite.expect(idle?.commands.first?.mustSucceed == false, "bootout of a job that is not loaded may fail")
        let enable = try? LuskoLaunchItemPlanner.plan(.enable, item: item, uid: 501, home: planHome).get()
        suite.expect(enable?.commands == [
            LuskoLaunchCommand(executable: "/bin/launchctl", arguments: ["enable", "gui/501/com.example.job"], mustSucceed: true),
            LuskoLaunchCommand(executable: "/bin/launchctl", arguments: ["bootstrap", "gui/501", "/Users/tester/Library/LaunchAgents/com.example.job.plist"], mustSucceed: false)],
                     "enable: enable, then bootstrap, which may fail if it is already loaded")
        let remove = try? LuskoLaunchItemPlanner.plan(.remove, item: item, uid: 501, home: planHome).get()
        suite.expect(remove?.commands == [
            LuskoLaunchCommand(executable: "/bin/launchctl", arguments: ["bootout", "gui/501/com.example.job"], mustSucceed: true)],
                     "remove stops the job first and runs nothing else")
        suite.expect(remove?.trashPath == "/Users/tester/Library/LaunchAgents/com.example.job.plist", "remove trashes the plist")
        let all = [disable, enable, remove].compactMap { $0 }.flatMap(\.commands)
        suite.expect(all.count == 5 && all.allSatisfy { $0.executable == "/bin/launchctl" && !$0.arguments.contains("system") },
                     "only launchctl, never the system domain")
    }

    private static func testLaunchPlanRefusals(_ suite: TestSuite) {
        func refusal(_ item: LuskoLaunchItem, _ action: LuskoLaunchItemAction = .remove) -> LuskoLaunchItemRefusal? {
            if case .failure(let reason) = LuskoLaunchItemPlanner.plan(action, item: item, uid: 501, home: planHome) { return reason }
            return nil
        }
        suite.expect(refusal(planItem(path: "/System/Library/LaunchDaemons/com.example.job.plist", scope: .allUsersDaemons)) == .systemProtected,
                     "/System is refused with its own reason")
        suite.expect(refusal(planItem(path: "/System/Library/LaunchAgents/x.plist"), .disable) == .systemProtected,
                     "/System is refused even when the row claims to be the user's")
        suite.expect(refusal(planItem(path: "/Library/LaunchDaemons/com.example.job.plist", scope: .allUsersDaemons)) == .needsAdministrator,
                     "a daemon needs an administrator")
        suite.expect(refusal(planItem(path: "/Library/LaunchAgents/com.example.job.plist", scope: .allUsersAgents), .disable) == .needsAdministrator,
                     "an all-users agent needs an administrator")
        suite.expect(refusal(planItem(path: "/Users/tester/Documents/com.example.job.plist")) == .outsideLaunchFolders, "outside the launch folders")
        suite.expect(refusal(planItem(path: "/Users/tester/Library/LaunchAgents/../Documents/x.plist")) == .outsideLaunchFolders, "a .. path")
        suite.expect(refusal(planItem(path: "/Users/tester/Library/LaunchAgents/sub/x.plist")) == .outsideLaunchFolders, "a sub-folder")
        suite.expect(refusal(planItem(path: "/Users/tester/Library/LaunchAgentz/x.plist")) == .outsideLaunchFolders, "a look-alike folder of the same length")
        suite.expect(refusal(planItem(path: "/Users/tester/Library/LaunchAgents/x.txt")) == .outsideLaunchFolders, "not a plist")
        suite.expect(refusal(planItem(path: "/Users/other/Library/LaunchAgents/x.plist")) == .outsideLaunchFolders, "another user's folder")
        suite.expect(refusal(planItem(path: "/Users/tester/Library/LaunchAgents/x.plist", scope: .allUsersAgents)) == .outsideLaunchFolders,
                     "a scope that disagrees with the path is refused")
        suite.expect(refusal(planItem(label: "com.apple.something")) == .appleJob, "Apple jobs")
        suite.expect(refusal(planItem(label: "a/b", path: "/Users/tester/Library/LaunchAgents/ab.plist")) == .badLabel, "a slash in the label")
        suite.expect(refusal(planItem(label: "a b", path: "/Users/tester/Library/LaunchAgents/ab.plist")) == .badLabel, "a space in the label")
        suite.expect(refusal(planItem(label: "", path: "/Users/tester/Library/LaunchAgents/ab.plist")) == .badLabel, "an empty label")
        suite.expect(refusal(planItem()) == nil && refusal(planItem(), .disable) == nil && refusal(planItem(), .enable) == nil,
                     "a normal user agent is allowed for all three actions")
    }

    private static func testLaunchPlanExecution(_ suite: TestSuite) {
        guard let plan = try? LuskoLaunchItemPlanner.plan(.remove, item: planItem(), uid: 501, home: planHome).get() else {
            suite.expect(false, "plan for execution")
            return
        }
        var trashed: [String] = []
        let ok = LuskoLaunchItemPlanner.execute(plan, run: { _ in (0, "") }, trash: { trashed.append($0); return nil })
        suite.expect(ok == nil && trashed == ["/Users/tester/Library/LaunchAgents/com.example.job.plist"], "stopped, then trashed")
        trashed = []
        let failed = LuskoLaunchItemPlanner.execute(plan, run: { _ in (5, "Boot-out failed: 5") }, trash: { trashed.append($0); return nil })
        suite.expect(trashed.isEmpty, "a job that would not stop keeps its file")
        suite.expect(failed == "launchctl bootout failed (5): Boot-out failed: 5", "the error is shown as it came")
        let trashError = LuskoLaunchItemPlanner.execute(plan, run: { _ in (0, "") }, trash: { _ in "no permission" })
        suite.expect(trashError == "no permission", "a Trash failure is reported")
    }

    private static func testPrintDisabled(_ suite: TestSuite) {
        let output = "\tdisabled services = {\n\t\t\"com.a.on\" => enabled\n\t\t\"com.b.off\" => disabled\n\t\t\"com.c.old\" => true\n\t\t\"com.d.old\" => false\n\t}\n"
        suite.expect(LuskoLaunchItemPlanner.disabledLabels(from: output) == ["com.b.off", "com.c.old"], "disabled and true are disabled")
        suite.expect(LuskoLaunchItemPlanner.disabledLabels(from: "").isEmpty, "empty output")
    }

    // MARK: Window

    private static func testWindow(_ suite: TestSuite) {
        var hold = LuskoProcessesWindowHold()
        suite.expect(hold.windowOpened() && !hold.windowOpened(), "retain once however often it is shown")
        suite.expect(hold.windowClosed() && !hold.windowClosed(), "release once")
        let small = LuskoProcessesWindowRules.clamped(CGRect(x: 100, y: 500, width: 400, height: 300))
        suite.expect(small.width == 760 && small.height == 480, "grown to the minimum")
        suite.expect(small.maxY == 800, "the top-left corner stays put: 500 + 300 before, 320 + 480 after")
        suite.expect(LuskoProcessesWindowRules.clamped(CGRect(x: 0, y: 0, width: 1_200, height: 900)) == CGRect(x: 0, y: 0, width: 1_200, height: 900),
                     "a large frame is untouched")
        let fitted = LuskoProcessesWindowRules.fitted(CGRect(x: 2_000, y: 0, width: 1_000, height: 700), into: CGRect(x: 0, y: 0, width: 1_440, height: 800))
        suite.expect(fitted.maxX == 1_440, "moved back on screen")
        suite.expect(LuskoProcessesWindowRules.inspectorIsOverlay(windowWidth: 900) && !LuskoProcessesWindowRules.inspectorIsOverlay(windowWidth: 1_040),
                     "inspector overlays below 980 points")
        suite.expect(LuskoProcessesWindowRules.tableIsCompact(pageWidth: 780, inspectorBeside: false),
                     "a page narrower than 1000 points drops the bar and the secondary columns, so the name survives")
        suite.expect(!LuskoProcessesWindowRules.tableIsCompact(pageWidth: 1_200, inspectorBeside: false)
                        && LuskoProcessesWindowRules.tableIsCompact(pageWidth: 1_200, inspectorBeside: true),
                     "a wide page keeps every column until the inspector sits beside the table")
    }

    // MARK: Defaults and registration

    private static func testDefaults(_ suite: TestSuite) {
        let defaults = UserDefaults(suiteName: "com.vorssaint.tests.processes-\(UUID().uuidString)")!
        suite.expect(LuskoProcessesDefaults.refreshSeconds(defaults: defaults) == 3, "default refresh is 3 seconds")
        defaults.set(5, forKey: LuskoProcessesDefaults.refreshSecondsKey)
        suite.expect(LuskoProcessesDefaults.refreshSeconds(defaults: defaults) == 5, "a listed choice is kept")
        defaults.set(0, forKey: LuskoProcessesDefaults.refreshSecondsKey)
        suite.expect(LuskoProcessesDefaults.refreshSeconds(defaults: defaults) == 3, "zero (a spin) reads as the default")
        defaults.set("fast", forKey: LuskoProcessesDefaults.refreshSecondsKey)
        suite.expect(LuskoProcessesDefaults.refreshSeconds(defaults: defaults) == 3, "garbage reads as the default")
        suite.expect(Set(LuskoProcessesDefaults.registered.keys) == Set(LuskoProcessesDefaults.allKeys), "every key is registered, so it enters the settings backup")
        suite.expect(LuskoRegistry.preferenceDefaults[LuskoProcessesDefaults.refreshSecondsKey] as? Int == 3, "LuskoRegistry registers them")

        let descriptor = LuskoProcessesFeature.descriptor
        suite.expect(descriptor.id == "processes" && descriptor.settingsPageID == "processes" && descriptor.panelSectionID == "processes",
                     "page and panel ids equal the feature id")
        suite.expect(descriptor.availableByDefault && descriptor.permissions.isEmpty && descriptor.group == .monitor, "on by default, no permissions, Monitor group")
        suite.expect(LuskoRegistry.kind(forID: "processes") != nil && AppFeature(rawValue: "processes") != nil, "registered and in the catalog")
    }

    // MARK: Dump

    private static func testDump(_ suite: TestSuite) {
        let all = [facts(100, name: "Brave Browser", path: braveMain, mb: 800, app: brave),
                   facts(101, ppid: 100, name: "Helper", path: braveHelper, mb: 100, app: brave)]
        let groups = LuskoProcessGrouping.group(all, jobsByPid: [:], currentUID: me)
        let snapshot = LuskoProcessesSnapshot(takenAt: Date(timeIntervalSince1970: 0), groups: groups, totals: LuskoProcessTotals(all),
                                              ledger: nil, usedFallbackMemory: false, launchdUnavailable: false)
        let text = LuskoProcessesDump.json(snapshot)
        let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
        let first = (object?["groups"] as? [[String: Any]])?.first
        suite.expect(object?["processCount"] as? Int == 2 && object?["groupCount"] as? Int == 1, "counts")
        suite.expect(first?["name"] as? String == "Brave Browser" && first?["footprintBytes"] as? Int == 900 * 1_048_576, "the group and its summed bytes")
        suite.expect((first?["members"] as? [[String: Any]])?.count == 2, "members are listed")
        suite.expect(!text.lowercased().contains("environment"), "no launchd environment ever reaches the dump")
        let none = (try? JSONSerialization.jsonObject(with: Data(LuskoProcessesDump.json(snapshot, topCount: 0).utf8))) as? [String: Any]
        suite.expect((none?["groups"] as? [Any])?.isEmpty == true && none?["groupCount"] as? Int == 1, "topCount limits the groups listed, not the count")
    }
}
