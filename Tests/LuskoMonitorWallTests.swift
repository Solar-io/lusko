// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// System Monitor's card wall and the dropdown's six cards (docs/design/apps, option A). Drives the shipped rules in
// `LuskoMonitorWall.swift`: how a history becomes bars, how the cores are labelled, what each tab says in words,
// and the dropdown's numbers. Expected values are written out by hand, not derived from the code under test.

import Foundation

enum LuskoMonitorWallTests {
    static func run(_ suite: TestSuite) {
        let originalLocale = MetricFormat.locale
        MetricFormat.locale = Locale(identifier: "en_US_POSIX")
        defer { MetricFormat.locale = originalLocale }
        bars(suite)
        ring(suite)
        cores(suite)
        cpuSentences(suite)
        otherSentences(suite)
        durations(suite)
        dropdownNumbers(suite)
        tabStyles(suite)
        diskHealth(suite)
    }

    // MARK: History as bars

    private static func bars(_ suite: TestSuite) {
        let n = "wall bars"
        suite.expect(LuskoMonitorHistory.bars([1, 2, 3], count: 12) == [1, 2, 3],
                     "\(n): fewer readings than bars come back as they are")
        suite.expect(LuskoMonitorHistory.bars([1, 2, 3, 4, 5, 6], count: 3) == [1.5, 3.5, 5.5],
                     "\(n): pairs are averaged")
        // 7 readings into 3 bars: runs of 3 from the newest end, so the oldest bar holds the one left over.
        suite.expect(LuskoMonitorHistory.bars([10, 1, 2, 3, 4, 5, 6], count: 3) == [10, 2, 5],
                     "\(n): runs count back from the newest reading, so the last bar is the latest moment")
        suite.expect(LuskoMonitorHistory.bars([1, .nan, 3], count: 5) == [1, 0, 3],
                     "\(n): a reading that is not a number draws as nothing")
        suite.expect(LuskoMonitorHistory.bars([1, 2], count: 0).isEmpty, "\(n): no bars asked for, none given")
        suite.expect(LuskoMonitorHistory.peak([3, 9, .infinity, 4]) == 9 && LuskoMonitorHistory.peak([]) == nil,
                     "\(n): the peak skips readings that are not numbers, and an empty history has none")
        suite.expect(LuskoMonitorHistory.mean([2, 4, 9]) == 5 && LuskoMonitorHistory.mean([]) == nil,
                     "\(n): the mean")
        suite.expect(LuskoMonitorHistory.scale([200, 900], floor: 1000) == 1000
                        && LuskoMonitorHistory.scale([200, 4000], floor: 1000) == 4000,
                     "\(n): a quiet history keeps its floor, a busy one scales to its peak")
    }

    private static func ring(_ suite: TestSuite) {
        var ring = LuskoMonitorRing(capacity: 3)
        for value in [1.0, 2, 3, 4, 5] { ring.append(value) }
        suite.expect(ring.values == [3, 4, 5], "wall ring: keeps the newest readings, oldest first")
        suite.expect(LuskoMonitorRing(capacity: 0).capacity == 1, "wall ring: never smaller than one")
    }

    // MARK: Cores

    private static func cores(_ suite: TestSuite) {
        let n = "wall cores"
        let groups: [(name: String, indices: [Int])] = [("Performance", [0, 1]), ("Efficiency", [2, 3, 4])]
        let rows = LuskoMonitorCores.bars(usage: [0.5, 0.25, nil, 0.1, 0.05], groups: groups)
        suite.expect(rows.map { $0.map(\.label) } == [["P1", "P2"], ["E1", "E2", "E3"]],
                     "\(n): each class is numbered on its own, fastest first")
        suite.expect(rows[0].allSatisfy(\.isFast) && !rows[1].contains(where: \.isFast),
                     "\(n): the performance cores are the fast ones")
        suite.expect(rows[1][0].usage == nil && rows[0][1].usage == 0.25,
                     "\(n): a core with no reading yet stays empty")
        suite.expect(LuskoMonitorCores.summary(groups: groups) == "2 performance · 3 efficiency",
                     "\(n): the summary names both classes")

        let plain = LuskoMonitorCores.bars(usage: [0.3, 0.4], groups: [("CPU", [0, 1])])
        suite.expect(plain.map { $0.map(\.label) } == [["1", "2"]] && !plain[0].contains(where: \.isFast),
                     "\(n): one plain group is numbered without a letter, all in one colour")
        suite.expect(LuskoMonitorCores.summary(groups: [("CPU", [0, 1, 2, 3])]) == "4 cores"
                        && LuskoMonitorCores.summary(groups: [("CPU", [0])]) == "1 core",
                     "\(n): an unknown split is a plain count")
        suite.expect(LuskoMonitorCores.bars(usage: [0.1], groups: [("Performance", [0]), ("Efficiency", [5])])[1][0].usage == nil,
                     "\(n): an index past the readings is empty, not a crash")
    }

    // MARK: Sentences

    private static func cpuSentences(_ suite: TestSuite) {
        let n = "wall cpu sentence"
        suite.expect(LuskoMonitorSentence.cpu(usage: nil, topApp: "Xcode", topShare: 0.2) == "Measuring.",
                     "\(n): no reading yet")
        suite.expect(LuskoMonitorSentence.cpu(usage: 0.05, topApp: "Xcode", topShare: 0.04) == "Quiet. Nothing is working hard.",
                     "\(n): a quiet Mac names nobody")
        suite.expect(LuskoMonitorSentence.cpu(usage: 0.23, topApp: "Xcode", topShare: 0.15)
                        == "Busy but fine. Xcode is doing most of the work.",
                     "\(n): the mock's sentence, when one app has at least half the load")
        suite.expect(LuskoMonitorSentence.cpu(usage: 0.6, topApp: "Safari", topShare: 0.1)
                        == "Working hard. Safari is using the most.",
                     "\(n): a smaller share is only the most")
        suite.expect(LuskoMonitorSentence.cpu(usage: 0.95, topApp: nil, topShare: nil) == "Flat out.",
                     "\(n): no app known, the mood alone")
    }

    private static func otherSentences(_ suite: TestSuite) {
        let n = "wall sentences"
        suite.expect(LuskoMonitorSentence.memory(usedFraction: 0.61, state: .normal) == "Comfortable. No memory pressure.",
                     "\(n): memory in use with no pressure")
        suite.expect(LuskoMonitorSentence.memory(usedFraction: 0.3, state: .warning)
                        == "Getting tight. macOS is compressing memory to make room.",
                     "\(n): pressure outranks the fraction")
        suite.expect(LuskoMonitorSentence.memory(usedFraction: 0.99, state: .critical)
                        == "Memory is short. Quitting an app you are not using will help.",
                     "\(n): critical pressure says what to do")
        suite.expect(LuskoMonitorSentence.memory(usedFraction: nil, state: .unknown) == "Measuring.",
                     "\(n): no memory reading yet")

        suite.expect(LuskoMonitorSentence.disk(freeBytes: 412_000_000_000, totalBytes: 994_000_000_000)
                        == "Plenty of space. 412 GB free.",
                     "\(n): a roomy disk")
        suite.expect(LuskoMonitorSentence.disk(freeBytes: 150_000_000_000, totalBytes: 1_000_000_000_000)
                        == "Getting full. 150 GB free.",
                     "\(n): under a fifth free")
        suite.expect(LuskoMonitorSentence.disk(freeBytes: 8_000_000_000, totalBytes: 500_000_000_000)
                        == "Almost full. Only 8.0 GB left.",
                     "\(n): under a tenth free")

        suite.expect(LuskoMonitorSentence.network(down: 2_000, up: 1_000, topApp: "Mail") == "Quiet. Almost nothing is moving.",
                     "\(n): a trickle is quiet")
        suite.expect(LuskoMonitorSentence.network(down: 2_100_000, up: 184_000, topApp: "Downloader")
                        == "Mostly downloading. Downloader is using the most.",
                     "\(n): the busier direction and the top app")
        suite.expect(LuskoMonitorSentence.network(down: 10_000, up: 900_000, topApp: nil) == "Mostly uploading.",
                     "\(n): uploading with no app known")

        suite.expect(LuskoMonitorSentence.battery(LuskoBatteryState(hasBattery: false))
                        == "No battery. This Mac runs on its power adapter.",
                     "\(n): a desktop says so")
        suite.expect(LuskoMonitorSentence.battery(LuskoBatteryState(hasBattery: true, percent: 81, isCharging: true,
                                                                    onAdapter: true)) == "Charging.",
                     "\(n): charging")
        suite.expect(LuskoMonitorSentence.battery(LuskoBatteryState(hasBattery: true, percent: 100, onAdapter: true))
                        == "Full, and on the power adapter.",
                     "\(n): full on the adapter")
        suite.expect(LuskoMonitorSentence.battery(LuskoBatteryState(hasBattery: true, percent: 64,
                                                                    timeRemainingSeconds: 4_320))
                        == "On battery. About 1 hour 12 minutes left.",
                     "\(n): on battery with the system's estimate")
        suite.expect(LuskoMonitorSentence.battery(LuskoBatteryState(hasBattery: true, percent: 12,
                                                                    timeRemainingSeconds: 1_500))
                        == "Low. About 25 minutes left, so plug in soon.",
                     "\(n): low battery")
    }

    private static func durations(_ suite: TestSuite) {
        let n = "wall durations"
        suite.expect(LuskoMonitorSentence.duration(45) == nil && LuskoMonitorSentence.duration(.nan) == nil,
                     "\(n): under a minute says nothing")
        suite.expect(LuskoMonitorSentence.duration(60) == "1 minute" && LuskoMonitorSentence.duration(3_600) == "1 hour"
                        && LuskoMonitorSentence.duration(7_260) == "2 hours 1 minute",
                     "\(n): singular and plural")
        suite.expect(LuskoMonitorSentence.uptime(274_000) == "3 days, 4 hours",
                     "\(n): the mock's uptime")
        suite.expect(LuskoMonitorSentence.uptime(4 * 3_600 + 12 * 60) == "4 hours, 12 minutes"
                        && LuskoMonitorSentence.uptime(59) == "0 minutes"
                        && LuskoMonitorSentence.uptime(86_400 + 3_600) == "1 day, 1 hour",
                     "\(n): uptime under a day, under a minute, and singular units")
        suite.expect(LuskoMonitorSentence.loadAverage([2.414, 2.1, 1.875]) == "2.41 · 2.10 · 1.88"
                        && LuskoMonitorSentence.loadAverage([1, 2]) == nil,
                     "\(n): the load average, and nothing when it is incomplete")
        suite.expect(LuskoMonitorSentence.running(412) == "412 running", "\(n): the Processes tab's title")
    }

    // MARK: The title bar's tabs

    private static func tabStyles(_ suite: TestSuite) {
        let n = "wall tab bar"
        // Six tabs need 6 x 92 + 480 = 1,032 pt for glyphs and words; the window opens 1,040 wide.
        suite.expect(LuskoMonitorTabStyle.fitting(tabCount: 6, windowWidth: 1_040) == .full,
                     "\(n): six tabs at the default width keep their glyphs and words, as the mock has them")
        suite.expect(LuskoMonitorTabStyle.fitting(tabCount: 7, windowWidth: 1_040) == .words,
                     "\(n): a seventh tab (GPU) at the default width drops the glyphs")
        suite.expect(LuskoMonitorTabStyle.fitting(tabCount: 7, windowWidth: 1_124) == .full,
                     "\(n): seven tabs get their glyphs back from 1,124 pt")
        suite.expect(LuskoMonitorTabStyle.fitting(tabCount: 7, windowWidth: 760) == .glyphs
                        && LuskoMonitorTabStyle.fitting(tabCount: 7, windowWidth: 970) == .words
                        && LuskoMonitorTabStyle.fitting(tabCount: 7, windowWidth: 969) == .glyphs,
                     "\(n): the minimum window shows glyphs alone, words come back at 7 x 70 + 480 = 970")
    }

    // MARK: Disk health

    private static func diskHealth(_ suite: TestSuite) {
        let n = "wall disk health"
        suite.expect(!LuskoMonitorDiskHealth.isWorthShowing(status: "Not Supported", healthPercent: nil,
                                                            writtenBytes: nil, powerOnHours: nil),
                     "\(n): a disk without SMART leaves the card out")
        suite.expect(!LuskoMonitorDiskHealth.isWorthShowing(status: nil, healthPercent: nil,
                                                            writtenBytes: nil, powerOnHours: nil)
                        && !LuskoMonitorDiskHealth.isWorthShowing(status: "  ", healthPercent: nil,
                                                                  writtenBytes: nil, powerOnHours: nil),
                     "\(n): no status and no figures leaves the card out")
        suite.expect(LuskoMonitorDiskHealth.isWorthShowing(status: "Verified", healthPercent: nil,
                                                           writtenBytes: nil, powerOnHours: nil),
                     "\(n): a verified status is worth a card")
        suite.expect(LuskoMonitorDiskHealth.isWorthShowing(status: "Not Supported", healthPercent: 98,
                                                           writtenBytes: nil, powerOnHours: nil),
                     "\(n): a health figure shows even when the status word is unsupported")
    }

    // MARK: The dropdown's numbers

    private static func dropdownNumbers(_ suite: TestSuite) {
        let n = "dropdown cards"
        let disk = LuskoMonitorFormat.diskFull(freeBytes: 520_000_000_000, totalBytes: 1_000_000_000_000)
        suite.expect(disk?.value == "48" && disk?.unit == "%" && abs((disk?.fraction ?? 0) - 0.48) < 0.000_001,
                     "\(n): the disk card is how full the startup disk is, as the mock has it")
        suite.expect(LuskoMonitorFormat.diskFull(freeBytes: 1, totalBytes: 0) == nil
                        && LuskoMonitorFormat.diskFull(freeBytes: nil, totalBytes: 10) == nil,
                     "\(n): no disk, no number")
        suite.expect(LuskoMonitorFormat.percentSplit(0.234) == LuskoMonitorReadout("23", "%", fraction: 0.234)
                        && LuskoMonitorFormat.percentSplit(1.4) == LuskoMonitorReadout("100", "%", fraction: 1)
                        && LuskoMonitorFormat.percentSplit(nil) == nil,
                     "\(n): a percentage is a large number and a small sign, clamped")
        suite.expect(LuskoMonitorFormat.processCount(412) == LuskoMonitorReadout("412")
                        && LuskoMonitorFormat.processCount(0) == nil && LuskoMonitorFormat.processCount(nil) == nil,
                     "\(n): the Processes card is how many are running")
    }
}
