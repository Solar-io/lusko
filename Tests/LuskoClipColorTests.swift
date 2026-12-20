// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R10 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.9, RM28, RM29). Run from `LuskoClipClassifyTests.run`, so part of `./build.sh --test-suite=lusko-clip-classify`.
//
// Every expectation is a hardcoded value. WHERE THE NUMBERS CAME FROM, so nobody re-derives them from the code under test:
//   * Display P3, A98, ProPhoto, XYZ D50 and sRGB-linear: macOS ColorSync (CGColorSpace) converting the same input to sRGB, relative colorimetric. A98 differs by one level in a channel
//     because ColorSync uses gamma 2.2 where CSS uses 563/256.
//   * Rec. 2020: worked by hand from the CSS transfer function and matrix. ColorSync's own Rec. 2020 uses another transfer curve, so it is not a reference for CSS here.
//   * Lab: the CSS Color 4 value for sRGB red, lab(54.29% 80.8 69.89), and L = 50 with no chroma, which is #777777 in every Lab calculator.
//   * OKLab and OKLCH: Ottosson's published values for sRGB red, (0.62796, 0.22486, 0.12585) and (0.628, 0.2577, 29.23), and the grey of L = 0.5, whose linear value is 0.5 cubed.
//   * HWB, CMYK, HSB, HSL: arithmetic done by hand on the 8-bit values.

import Foundation

enum LuskoClipColorTests {
    static func run(_ suite: TestSuite) {
        var cases = 0
        func check(_ name: String, _ body: () -> Void) { cases += 1; suite.run(name, body) }

        check("ClipColor.table") { table(suite) }
        check("ClipColor.rejects") { rejects(suite) }
        check("ClipColor.convert") { convert(suite) }
        check("ClipColor.roundTrip") { roundTrip(suite) }
        check("ClipColor.wideGamutSurvives") { wideGamut(suite) }
        check("ClipColor.formatList") { formatList(suite) }
        check("ClipColor.menu") { menu(suite) }
        check("ClipColor.classifier") { classifier(suite) }
        check("ClipClassify.relabelKeepsUserColumn") { relabelKeepsUserColumn(suite) }
        check("ClipClassify.relabelYields") { relabelYields(suite) }
        suite.expect(cases == 10, "ClipColor ran 10 cases (ran \(cases))")
    }

    private static func hex(_ c: ColorValue) -> String { ColorValue.string(red: c.red, green: c.green, blue: c.blue, format: .hex) }
    private static func swatchHex(_ text: String) -> String { LuskoClipColorParser.swatch(text).map(hex) ?? "nil" }

    // MARK: RM29: 24 families, hardcoded inputs and expected sRGB

    private static let tableRows: [(text: String, family: String, hex: String)] = [
        ("#336699", "hex", "#336699"),
        ("#369", "hex", "#336699"),
        ("rgb(51, 102, 153)", "rgb", "#336699"),
        ("hsl(210, 50%, 40%)", "hsl", "#336699"),
        ("hsb(0, 100%, 100%)", "hsb", "#FF0000"),
        ("hsv(120, 100%, 100%)", "hsb", "#00FF00"),
        ("hsb(240, 100%, 50%)", "hsb", "#000080"),
        ("hwb(210 20% 40%)", "hwb", "#336699"),
        ("hwb(120 50% 50%)", "hwb", "#808080"),
        ("cmyk(0%, 100%, 100%, 0%)", "cmyk", "#FF0000"),
        ("cmyk(0, 0, 0, 100)", "cmyk", "#000000"),
        ("device-cmyk(0 1 1 0)", "cmyk", "#FF0000"),
        ("lab(54.29% 80.8 69.89)", "lab", "#FF0000"),
        ("lab(50 0 0)", "lab", "#777777"),
        ("lch(54.29% 106.84 40.86)", "lch", "#FF0000"),
        ("oklab(0.62796 0.22486 0.12585)", "oklab", "#FF0000"),
        ("oklab(0.5 0 0)", "oklab", "#636363"),
        ("oklch(0.628 0.2577 29.23)", "oklch", "#FF0000"),
        ("color(srgb 0.2 0.4 0.6)", "srgb", "#336699"),
        ("color(srgb 100% 0% 0% / 0.5)", "srgb", "#FF0000"),
        ("color(srgb-linear 0.2 0.4 0.6)", "srgb-linear", "#7CAACB"),
        ("color(display-p3 0.5 0.25 0.75)", "display-p3", "#893BC6"),
        ("color(a98-rgb 0.6 0.6 0.3)", "a98-rgb", "#9A9A45"),
        ("color(prophoto-rgb 0.5 0.4 0.3)", "prophoto-rgb", "#AB735A"),
        ("color(rec2020 0.5 0.25 0.75)", "rec2020", "#9E40CE"),
        ("color(xyz 0.1187 0.1251 0.3192)", "xyz", "#336699"),
        ("color(xyz-d65 0.1187 0.1251 0.3192)", "xyz-d65", "#336699"),
        ("color(xyz-d50 0.3 0.4 0.2)", "xyz-d50", "#7AB87F"),
        ("Color(red: 0.2, green: 0.4, blue: 0.6)", "swiftui", "#336699"),
        ("Color(.displayP3, red: 0.5, green: 0.25, blue: 0.75, opacity: 1)", "swiftui", "#893BC6"),
        ("Color(0xFF336699)", "android", "#336699"),
        ("Color.argb(255, 51, 102, 153)", "android", "#336699"),
        ("Color.fromRGBO(51, 102, 153, 1.0)", "android", "#336699"),
        ("Color(red = 0.2f, green = 0.4f, blue = 0.6f)", "android", "#336699"),
        ("UIColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1)", "uicolor", "#336699"),
        ("UIColor(displayP3Red: 0.5, green: 0.25, blue: 0.75, alpha: 1)", "uicolor", "#893BC6"),
        ("NSColor(srgbRed: 0.2, green: 0.4, blue: 0.6, alpha: 1)", "nscolor", "#336699"),
        ("new THREE.Color(0x336699)", "threejs", "#336699"),
        ("new THREE.Color(1, 0.5, 0)", "threejs", "#FF8000"),
    ]

    private static func table(_ suite: TestSuite) {
        for row in tableRows {
            let parsed = LuskoClipColorParser.parse(row.text)
            suite.expect(parsed?.family.rawValue == row.family, "\(row.text) reads as \(row.family), got \(parsed?.family.rawValue ?? "nothing")")
            suite.expect(swatchHex(row.text) == row.hex, "\(row.text) is \(row.hex), got \(swatchHex(row.text))")
        }
        suite.expect(Set(tableRows.map(\.family)).count == 24, "the table covers all 24 families (\(Set(tableRows.map(\.family)).count))")
        suite.expect(LuskoClipColorFamily.allCases.count == 24, "there are 24 families")
        // Case, spacing and a trailing newline do not change the answer; alpha is kept.
        suite.expect(swatchHex("  LAB(50 0 0)\n") == "#777777", "case and surrounding space do not matter")
        suite.expect(LuskoClipColorParser.parse("color(srgb 1 0 0 / 0.5)")?.alpha == 0.5, "the slash alpha is read")
        suite.expect(LuskoClipColorParser.parse("hsba(0, 100%, 100%, 25%)")?.alpha == 0.25, "a percent alpha is read")
        // The old reader's answers are untouched, including rgb() with percentages.
        suite.expect(swatchHex("rgb(100%, 0%, 0%)") == "#FF0000", "rgb with percentages")
        suite.expect(swatchHex("#FF000080") == "#FF0000" && LuskoClipColorParser.parse("#FF000080")?.alpha ?? 0 > 0.5, "eight-digit hex keeps its alpha")
    }

    private static func rejects(_ suite: TestSuite) {
        let rows = [
            "336699", "0x336699", "FF0000", "123456",                          // bare hex and bare numbers
            "color: #336699;", "background: rgb(1, 2, 3)", "see #336699 here",  // a colour inside longer text
            "#33669", "#GGGGGG", "rgb(300, 0, 0)", "rgb(1, 2)",
            "lab(200% 0 0)", "lab(50)", "lab(50 0 0", "oklch(2 0 0)", "oklab(0.5 0)",
            "hsb(0, 200%, 10%)", "hwb(0 0%)", "cmyk(0, 0, 0)", "cmyk(150, 0, 0, 0)", "device-cmyk(2 0 0 0)",
            "color(display-p3 1 0)", "color(unknown-space 1 0 0)", "color(srgb 1 0 0 / 3)",
            "Color(0xZZ336699)", "Color(0x336)", "Color.rgb(1, 2)", "Color.argb(256, 0, 0, 0)", "Color(red = 2f, green = 0f, blue = 0f)",
            "UIColor(red: 2, green: 0, blue: 0, alpha: 1)", "UIColor(red: 0.2, green: 0.4)", "NSColor(0.2, 0.4, 0.6)",
            "new THREE.Color(0x3366)", "new THREE.Color(2, 0, 0)", "new Date(0x336699)", "THREE.Color(0x336699)",
            "hello", "", "   ", "lab()", "xyz(1, 2)",
        ]
        for text in rows { suite.expect(LuskoClipColorParser.parse(text) == nil, "\"\(text)\" is not a colour") }
        suite.expect(LuskoClipColorParser.parse("rgb(1, 2, 3)" + String(repeating: " ", count: 200)) == nil, "a very long entry is not read")
    }

    // MARK: The converter

    private static func convert(_ suite: TestSuite) {
        func all(_ text: String) -> [String: String] {
            guard let color = LuskoClipColorParser.parse(text) else { suite.expect(false, "\(text) parses"); return [:] }
            return Dictionary(uniqueKeysWithValues: LuskoClipColorFamily.allCases.map { ($0.rawValue, LuskoClipColorConvert.string(color, as: $0)) })
        }
        let red = all("#FF0000")
        let redWant: [String: String] = [
            "hex": "#FF0000", "rgb": "rgb(255, 0, 0)", "hsl": "hsl(0, 100%, 50%)", "hsb": "hsb(0, 100%, 100%)", "hwb": "hwb(0 0% 0%)", "cmyk": "cmyk(0%, 100%, 100%, 0%)",
            "lab": "lab(54.29% 80.8 69.89)", "lch": "lch(54.29% 106.84 40.86)", "oklab": "oklab(0.628 0.2249 0.1258)", "oklch": "oklch(0.628 0.2577 29.23)",
            "srgb": "color(srgb 1 0 0)", "srgb-linear": "color(srgb-linear 1 0 0)", "display-p3": "color(display-p3 0.9175 0.2003 0.1386)", "a98-rgb": "color(a98-rgb 0.8586 0 0)",
            "prophoto-rgb": "color(prophoto-rgb 0.7023 0.2757 0.1035)", "rec2020": "color(rec2020 0.792 0.231 0.0738)", "xyz": "color(xyz 0.4124 0.2126 0.0193)",
            "xyz-d50": "color(xyz-d50 0.4361 0.2225 0.0139)", "xyz-d65": "color(xyz-d65 0.4124 0.2126 0.0193)", "swiftui": "Color(red: 1.000, green: 0.000, blue: 0.000)",
            "android": "Color(0xFFFF0000)", "uicolor": "UIColor(red: 1.000, green: 0.000, blue: 0.000, alpha: 1.000)",
            "nscolor": "NSColor(srgbRed: 1.000, green: 0.000, blue: 0.000, alpha: 1.000)", "threejs": "new THREE.Color(0xff0000)",
        ]
        suite.expect(redWant.count == 24, "the table names all 24 families")
        for (family, want) in redWant { suite.expect(red[family] == want, "red as \(family) is \(want), got \(red[family] ?? "nothing")") }

        let blue = all("#336699")
        let blueWant: [String: String] = [
            "rgb": "rgb(51, 102, 153)", "hsl": "hsl(210, 50%, 40%)", "hsb": "hsb(210, 67%, 60%)", "hwb": "hwb(210 20% 40%)", "cmyk": "cmyk(67%, 33%, 0%, 40%)",
            "srgb-linear": "color(srgb-linear 0.0331 0.1329 0.3185)", "display-p3": "color(display-p3 0.2499 0.3952 0.584)", "prophoto-rgb": "color(prophoto-rgb 0.2877 0.3196 0.5045)",
            "xyz-d50": "color(xyz-d50 0.1112 0.1219 0.2408)", "android": "Color(0xFF336699)", "threejs": "new THREE.Color(0x336699)",
            "swiftui": "Color(red: 0.200, green: 0.400, blue: 0.600)",
        ]
        for (family, want) in blueWant { suite.expect(blue[family] == want, "#336699 as \(family) is \(want), got \(blue[family] ?? "nothing")") }

        // Alpha: written where the family has one, left out where it has none.
        let half = all("#FF000080")
        suite.expect(half["hex"] == "#FF000080", "hex keeps alpha, got \(half["hex"] ?? "")")
        suite.expect(half["rgb"] == "rgba(255, 0, 0, 0.502)", "rgb keeps alpha, got \(half["rgb"] ?? "")")
        suite.expect(half["android"] == "Color(0x80FF0000)", "ARGB puts alpha first, got \(half["android"] ?? "")")
        suite.expect(half["display-p3"] == "color(display-p3 0.9175 0.2003 0.1386 / 0.502)", "css colour spaces use the slash, got \(half["display-p3"] ?? "")")
        suite.expect(half["threejs"] == "new THREE.Color(0xff0000)", "three.js has no alpha, got \(half["threejs"] ?? "")")
        suite.expect(half["uicolor"] == "UIColor(red: 1.000, green: 0.000, blue: 0.000, alpha: 0.502)", "UIColor keeps alpha, got \(half["uicolor"] ?? "")")
    }

    private static func roundTrip(_ suite: TestSuite) {
        let sources = ["#336699", "#FF0000", "#808080", "#FFFFFF", "#000000", "#E8A33D", "#FF000080"]
        let coarse: Set<LuskoClipColorFamily> = [.hsl, .hsb, .hwb, .cmyk]
        let noAlpha: Set<LuskoClipColorFamily> = [.cmyk, .threeJS]
        var checked = 0
        for source in sources {
            guard let color = LuskoClipColorParser.parse(source), let original = Optional(color.swatch) else { suite.expect(false, "\(source) parses"); continue }
            for family in LuskoClipColorFamily.allCases {
                let text = LuskoClipColorConvert.string(color, as: family)
                guard let back = LuskoClipColorParser.parse(text) else { suite.expect(false, "\(source) written as \(family.rawValue) reads back: \(text)"); continue }
                checked += 1
                suite.expect(back.family == family, "\(text) reads as \(family.rawValue), got \(back.family.rawValue)")
                let limit = coarse.contains(family) ? 3.0 : 1.0
                let s = back.swatch
                let off = max(abs(s.red - original.red), abs(s.green - original.green), abs(s.blue - original.blue)) * 255
                suite.expect(off <= limit, "\(text) comes back within \(limit) levels of \(source), off by \(off)")
                if !noAlpha.contains(family) { suite.expect(abs(s.alpha - original.alpha) <= 0.003, "\(text) keeps alpha \(original.alpha), got \(s.alpha)") }
            }
        }
        suite.expect(checked == sources.count * 24, "every family was round-tripped for every source (\(checked))")
    }

    private static func wideGamut(_ suite: TestSuite) {
        // Display P3 green is outside sRGB: the swatch clips to the nearest sRGB, and writing it as P3 gives P3 back.
        guard let green = LuskoClipColorParser.parse("color(display-p3 0 1 0)") else { suite.expect(false, "p3 green parses"); return }
        suite.expect(hex(green.swatch) == "#00FF00", "p3 green swatches as the sRGB green, got \(hex(green.swatch))")
        suite.expect(LuskoClipColorConvert.string(green, as: .displayP3) == "color(display-p3 0 1 0)", "p3 green written as p3 is itself, got \(LuskoClipColorConvert.string(green, as: .displayP3))")
        suite.expect(LuskoClipColorConvert.string(green, as: .srgb) == "color(srgb -0.5116 1.0183 -0.3107)", "p3 green in sRGB is out of range, got \(LuskoClipColorConvert.string(green, as: .srgb))")
        suite.expect(LuskoClipColorConvert.string(green, as: .hex) == "#00FF00", "hex has to clip, got \(LuskoClipColorConvert.string(green, as: .hex))")
        for family in [LuskoClipColorFamily.lab, .lch, .oklab, .oklch, .rec2020, .a98, .prophoto, .xyz, .xyzD50, .xyzD65, .srgbLinear] {
            let text = LuskoClipColorConvert.string(green, as: family)
            let back = LuskoClipColorParser.parse(text)
            let drift = back.map { max(abs($0.x - green.x), abs($0.y - green.y), abs($0.z - green.z)) } ?? 1
            suite.expect(drift < 0.002, "p3 green written as \(family.rawValue) keeps its gamut: \(text), drift \(drift)")
        }
    }

    // MARK: The stored list and the menu

    private static func formatList(_ suite: TestSuite) {
        suite.expect(LuskoClipColorFormats.key == "mixer.clip.colorFormats", "the setting's key")
        suite.expect(LuskoClipColorFormats.defaultRaw == "hex,rgb,hsl,hsb,lab,oklab,oklch,cmyk,swiftui,uicolor,nscolor", "the default order, got \(LuskoClipColorFormats.defaultRaw)")
        suite.expect(LuskoClipColorFormats.defaultOrder.count == 11, "eleven defaults, one per key")
        suite.expect(LuskoClipColorFormats.shortcutKeys == ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "-"], "⌘1 to ⌘9, ⌘0, ⌘−")
        suite.expect(LuskoClipColorFormats.shortcut(at: 10) == "-" && LuskoClipColorFormats.shortcut(at: 11) == nil, "the eleventh format has ⌘−, the twelfth has no key")
        suite.expect(LuskoClipColorFormats.decode(nil) == LuskoClipColorFormats.defaultOrder, "no stored value means the default order")
        suite.expect(LuskoClipColorFormats.decode("").isEmpty, "an empty string means every format is off")
        suite.expect(LuskoClipColorFormats.decode("oklch,hex,hex,nonsense, rgb ,swiftui") == [.oklch, .hex, .rgb, .swiftUI], "order kept, repeats and unknown ids dropped")
        suite.expect(LuskoClipColorFormats.encode([.srgbLinear, .displayP3, .threeJS]) == "srgb-linear,display-p3,threejs", "ids are the family names")

        let name = "com.vorssaint.tests.mixer-clip-color-formats-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: name) else { suite.expect(false, "a private defaults domain"); return }
        defer { defaults.removePersistentDomain(forName: name) }
        suite.expect(LuskoClipColorFormats.enabled(defaults) == LuskoClipColorFormats.defaultOrder, "a fresh defaults gives the default order")
        LuskoClipColorFormats.save([.oklch, .hex], defaults)
        suite.expect(defaults.string(forKey: "mixer.clip.colorFormats") == "oklch,hex", "saved under the key")
        suite.expect(LuskoClipColorFormats.enabled(defaults) == [.oklch, .hex], "saved order comes back")
        let rows = LuskoClipColorFormats.settingsRows(defaults)
        suite.expect(LuskoClipColorFormats.setting(.hsl, on: true, in: [.hex, .rgb]) == [.hex, .rgb, .hsl], "a format turned on goes last")
        suite.expect(LuskoClipColorFormats.setting(.hex, on: false, in: [.hex, .rgb]) == [.rgb], "and one turned off leaves the list")
        suite.expect(LuskoClipColorFormats.setting(.hex, on: true, in: [.hex, .rgb]) == [.rgb, .hex], "a format is never in it twice")
        let order: [LuskoClipColorFamily] = [.hex, .rgb, .hsl, .lab]
        suite.expect(LuskoClipColorFormats.moving(.lab, to: .rgb, in: order) == [.hex, .lab, .rgb, .hsl], "a row dragged up takes the place of the row it reached")
        suite.expect(LuskoClipColorFormats.moving(.hex, to: .hsl, in: order) == [.rgb, .hsl, .hex, .lab], "and one dragged down takes that place too")
        suite.expect(LuskoClipColorFormats.moving(.hex, to: .oklch, in: order) == order && LuskoClipColorFormats.moving(.hex, to: .hex, in: order) == order, "a target not in the list moves nothing")
        suite.expect(LuskoClipStrings.colorFormatKey("1") == "⌘1" && LuskoClipStrings.colorFormatKey("-") == "⌘−", "a key reads as the menu writes it")
        suite.expect(rows.count == 24 && rows[0].family == .oklch && rows[0].enabled && rows[1].family == .hex && rows[1].enabled && rows[2...].allSatisfy { !$0.enabled }, "settings rows: enabled first in order, then the other 22 off")
    }

    private static func menu(_ suite: TestSuite) {
        let now = Date(timeIntervalSince1970: 1_793_448_000)
        func row(_ preview: String, column: String = "color", kind: LuskoClipKind = .text) -> LuskoClipRow {
            LuskoClipRow(id: "r", kind: kind, column: column, preview: preview, lastCopiedAt: now, inHistory: true, inUpstream: false, hasRich: false, copyCount: 1)
        }
        let formats: [LuskoClipColorFamily] = [.hex, .oklch, .nsColor]
        let entries = LuskoClipItemMenu.entries(LuskoClipItemMenu.Facts(row: row("#336699"), colorFormats: formats))
        let colorEntries = entries.filter { if case .pasteColor = $0 { return true } else { return false } }
        suite.expect(colorEntries == [.pasteColor(index: 0, family: .hex, text: "#336699"), .pasteColor(index: 1, family: .oklch, text: "oklch(0.4993 0.0987 250.43)"),
                                      .pasteColor(index: 2, family: .nsColor, text: "NSColor(srgbRed: 0.200, green: 0.400, blue: 0.600, alpha: 1.000)")], "a colour row offers each enabled format with its value, in order, got \(colorEntries)")
        suite.expect(entries.contains(.customizeFormats), "a colour row offers Customize Formats")
        let customize = entries.firstIndex(of: .customizeFormats) ?? -1, last = entries.lastIndex { if case .pasteColor = $0 { return true } else { return false } } ?? -2
        suite.expect(customize == last + 1, "Customize Formats follows the last format")
        suite.expect(LuskoClipItemMenu.entries(LuskoClipItemMenu.Facts(row: row("#336699"), colorFormats: [])).contains(.customizeFormats), "with every format off the way back to Settings is still there")
        suite.expect(!LuskoClipItemMenu.entries(LuskoClipItemMenu.Facts(row: row("#336699", column: "text"), colorFormats: formats)).contains(.customizeFormats), "a row not in Colors has no colour rows")
        suite.expect(!LuskoClipItemMenu.entries(LuskoClipItemMenu.Facts(row: row("not a colour"), colorFormats: formats)).contains(.customizeFormats), "a row filed under Colors that is not one has nothing to convert")
        suite.expect(!LuskoClipItemMenu.entries(LuskoClipItemMenu.Facts(row: row("#336699"), batchCount: 3, colorFormats: formats)).contains(.customizeFormats), "a batch gets no colour rows")
    }

    private static func classifier(_ suite: TestSuite) {
        func column(_ text: String) -> LuskoClipColumn { LuskoClipClassifier.classify(LuskoClipClassifyInput(kind: .text, text: text)).column }
        for text in ["lab(50% 40 59.5)", "oklch(60% 0.15 50)", "color(display-p3 1 0 0)", "hsb(210, 50%, 60%)", "cmyk(0%, 100%, 100%, 0%)", "UIColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1)",
                     "new THREE.Color(0x336699)", "Color(0xFF336699)", "hwb(194 0% 0%)"] {
            suite.expect(column(text) == .color, "\(text) files under Colors")
        }
        for text in ["336699", "background: lab(50% 40 59.5)", "lab(50% 40 59.5) and more", "labs(1 2 3)"] {
            suite.expect(column(text) != .color, "\(text) does not")
        }
        suite.expect(LuskoClipClassifier.version == 2, "the classifier is at version 2")
    }

    // MARK: RM28: the relabel

    private static func withStore(_ suite: TestSuite, _ body: (LuskoClipStore) -> Void) {
        let root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("lusko-clip-relabel-\(UUID().uuidString)", isDirectory: true)
        let directory = root.appendingPathComponent("clipboard-organizer", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        guard let store = try? LuskoClipStore(directory: directory) else { suite.expect(false, "a store opens in a new folder"); return }
        body(store)
        store.close()
    }

    private static func item(_ body: String, column: String, version: Int) -> LuskoClipNewItem {
        LuskoClipNewItem(origin: .capture, kind: .text, column: column, classifierVersion: version, contentHash: LuskoClipStore.contentHash(text: body), body: body, preview: body,
                         copiedAt: Date(timeIntervalSince1970: 1_700_000_000), upstreamID: UUID().uuidString)
    }

    private static func relabelKeepsUserColumn(_ suite: TestSuite) {
        withStore(suite) { store in
            let plain = (try? store.upsert(item("oklch(0.628 0.2577 29.23)", column: "text", version: 1)))?.id ?? ""
            let moved = (try? store.upsert(item("lab(54.29% 80.8 69.89)", column: "text", version: 1)))?.id ?? ""
            let current = (try? store.upsert(item("hwb(120 0% 0%)", column: "text", version: 2)))?.id ?? ""
            let words = (try? store.upsert(item("just some words", column: "text", version: 1)))?.id ?? ""
            try? store.setUserColumn(moved, "code")

            let outcome = try? LuskoClipRelabel.step(store: store, after: 0)
            suite.expect(outcome?.scanned == 3 && outcome?.written == 3 && outcome?.next == nil, "three rows were behind, all are written, nothing is left, got \(String(describing: outcome))")

            let a = store.item(id: plain), b = store.item(id: moved), c = store.item(id: current), d = store.item(id: words)
            suite.expect(a?.row.column == "color" && a?.columnUser == nil && a?.classifierVersion == 2, "an automatic row takes the new answer and the new version, got \(String(describing: a?.row.column)), version \(String(describing: a?.classifierVersion))")
            suite.expect(a?.row.colorRGBA == "1.0000,0.0000,0.0003,1.0000", "a relabelled colour gets its swatch value, got \(a?.row.colorRGBA ?? "nil")")
            suite.expect(b?.columnUser == "code" && b?.row.column == "code", "a row the person moved stays where they put it, got user \(b?.columnUser ?? "nil"), shown \(b?.row.column ?? "nil")")
            suite.expect(b?.classifierVersion == 2, "the moved row's automatic answer is still brought up to date")
            suite.expect(c?.row.column == "text" && c?.classifierVersion == 2, "a row already at the current version is not touched, got \(c?.row.column ?? "nil")")
            suite.expect(d?.row.column == "text" && d?.classifierVersion == 2, "a row that is still text is stamped and stays text")
            // Taking the choice back shows what the classifier now says.
            try? store.setUserColumn(moved, nil)
            suite.expect(store.item(id: moved)?.row.column == "color", "choosing Automatic again shows the relabelled answer, got \(store.item(id: moved)?.row.column ?? "nil")")
            let again = try? LuskoClipRelabel.step(store: store, after: 0)
            suite.expect(again?.scanned == 0 && again?.next == nil, "a second pass finds nothing behind")
        }
    }

    private static func relabelYields(_ suite: TestSuite) {
        suite.expect(LuskoClipRelabel.batchSize == 500, "a job is 500 rows")
        withStore(suite) { store in
            try? store.transaction {
                for i in 0..<1_200 { _ = try store.upsert(item(i % 2 == 0 ? "oklch(0.\(100 + i % 800) 0.1 \(i % 360))" : "plain words number \(i)", column: "text", version: 1)) }
            }
            suite.expect((try? store.scalar("SELECT count(*) FROM items")) == 1_200, "1200 rows are in the store")
            let queue = DispatchQueue(label: "lusko-clip-relabel-test")
            let done = DispatchSemaphore(value: 0)
            let lock = NSLock()
            var latest = LuskoClipRelabelTotals()
            var seenByCapture: LuskoClipRelabelTotals?
            var final: LuskoClipRelabelTotals?
            LuskoClipRelabel.start(store: store, queue: queue, progress: { lock.lock(); latest = $0; lock.unlock() }, finished: { final = $0; done.signal() })
            // A capture lands on the same queue just after the relabel began: it has to run between two jobs, not after the last one.
            queue.async { lock.lock(); seenByCapture = latest; lock.unlock() }
            suite.expect(done.wait(timeout: .now() + 60) == .success, "the relabel finished")
            suite.expect(seenByCapture?.jobs == 1 && seenByCapture?.scanned == 500, "the capture ran after one job of 500 rows, not after the whole library: \(String(describing: seenByCapture))")
            suite.expect(final?.jobs == 3 && final?.scanned == 1_200, "1200 rows took three jobs, got \(String(describing: final))")
            suite.expect((try? store.scalar("SELECT count(*) FROM items WHERE classifier_version < 2")) == 0, "no row is left behind")
            suite.expect((try? store.scalar("SELECT count(*) FROM items WHERE column_auto = 'color'")) == 600, "the 600 colour rows now sit in Colors")
        }
    }
}
