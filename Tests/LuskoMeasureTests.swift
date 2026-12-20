// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-J, slice M1: Measure's pure core (docs/lusko/MEASURE.md §4.6).
//
// Run with `./build.sh --test-suite=lusko-measure`. Every expectation is a
// hard-coded number worked out by hand, never read back from the constant it
// pins. The mutation record is `Tests/LuskoMeasureMutations.sh`.

import CoreGraphics
import Foundation

enum LuskoMeasureTests {
    static func run(_ suite: TestSuite) {
        suite.run("MeasureRegistrationTests.testDescriptorShapeAndUninstalledDefault") { testDescriptor(suite) }
        suite.run("MeasureRegistrationTests.testMenuBarToolAppearsInLuskoTools") { testMenuBarTool(suite) }
        LuskoMeasureGeometryTests.run(suite)
        LuskoMeasureSnapTests.run(suite)
        LuskoMeasureSessionTests.run(suite)
        LuskoMeasureHeldTests.run(suite)
        LuskoMeasureObjectTests.run(suite)
        LuskoMeasureGuideTests.run(suite)
        LuskoMeasureSaveTests.run(suite)
        LuskoMeasureRestoreTests.run(suite)
        LuskoMeasureDefaultsTests.run(suite)
        suite.run("MeasureSuite.testTheExpectedNumberOfCasesRan") { testCaseCount(suite) }
    }

    private static func testDescriptor(_ suite: TestSuite) {
        let name = "MeasureRegistrationTests.testDescriptorShapeAndUninstalledDefault"
        let d = LuskoMeasureFeature.descriptor
        suite.expect(d.id == "measure" && d.settingsPageID == "measure" && d.panelSectionID == "measure"
                        && !d.isInstanced && d.permissions == [.screenRecording]
                        && d.enabledKeys == ["mixer.measure.hotkeyEnabled"] && d.symbolName == "ruler",
                     "\(name): id, page, the measure panel section, Screen Recording, the hotkey switch as the enable key")
        suite.expect(d.title == "Measure", "\(name): users see \"Measure\": \(d.title)")
        suite.expect(!d.availableByDefault
                        && LuskoRegistry.defaults["featureAvailable.measure"] as? Bool == false
                        && !LuskoRegistry.firstRunInstalled.contains(.measure),
                     "\(name): ships uninstalled, including on a clean install")
        suite.expect(AppFeature.measure.rawValue == "measure"
                        && LuskoRegistry.kind(forID: "measure") != nil
                        && LuskoRegistry.settingsDestination(for: .measure).page == .mixer("measure"),
                     "\(name): the case is registered and its hub row opens the measure page")
    }

    private static func testMenuBarTool(_ suite: TestSuite) {
        let name = "MeasureRegistrationTests.testMenuBarToolAppearsInLuskoTools"
        let tool = LuskoMenuBarTools.catalog().first { $0.id == "measure" }
        suite.expect(tool?.title == "Measure" && tool?.symbolName == "ruler" && tool?.featureID == "measure"
                        && tool?.behavior == .openApp(itemID: "measure")
                        && tool?.panel == LuskoMenuBarTools.PanelRef(featureID: "measure", panelSectionID: "measure"),
                     "\(name): Measure is a free menu bar tool, offered with the ruler icon: \(String(describing: tool))")
        suite.expect(LuskoMenuBarTools.entry(forToolID: "measure") == "tool:measure"
                        && LuskoPanelSections.section(forSectionID: "mixer.panel/measure")?.featureID == "measure",
                     "\(name): its entry id and panel section resolve")
    }

    private static func testCaseCount(_ suite: TestSuite) {
        // The cases above run before this one, so `checks` already includes them:
        // a runner that skipped them lands far below the hand-counted floor.
        suite.expect(suite.checks >= 400,
                     "MeasureSuite.testTheExpectedNumberOfCasesRan: only \(suite.checks) checks ran")
    }
}

/// Shared synthetic pictures and scratch preferences.
enum LuskoMeasureFixtures {
    typealias Pixel = (r: UInt8, g: UInt8, b: UInt8, a: UInt8)

    static func grey(_ v: UInt8) -> Pixel { (v, v, v, 255) }

    static func grid(_ w: Int, _ h: Int, _ pixel: (Int, Int) -> Pixel) -> LuskoPixelBuffer {
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let p = pixel(x, y), i = (y * w + x) * 4
                bytes[i] = p.r; bytes[i + 1] = p.g; bytes[i + 2] = p.b; bytes[i + 3] = p.a
            }
        }
        return LuskoPixelBuffer(width: w, height: h, rgba: bytes)!
    }

    /// 40 x 30, white, with a grey 128 block at x 12...21, y 9...14 (10 x 6).
    static func blockPicture() -> LuskoPixelBuffer {
        grid(40, 30) { x, y in (12...21).contains(x) && (9...14).contains(y) ? grey(128) : grey(255) }
    }

    /// Same, with a 1 px ring of sRGB 241 around the block on a 248 backdrop.
    static func ringPicture() -> LuskoPixelBuffer {
        grid(40, 30) { x, y in
            if (12...21).contains(x) && (9...14).contains(y) { return grey(128) }
            if (11...22).contains(x) && (8...15).contains(y) { return grey(241) }
            return grey(248)
        }
    }

    /// A 1x display whose frame is (originX, 0, 40, 30) points and whose capture
    /// is 40 x 30 pixels.
    static func display(id: UInt32 = 1, originX: Double = 0) -> LuskoMeasureDisplay {
        LuskoMeasureDisplay(id: id, frame: CGRect(x: originX, y: 0, width: 40, height: 30),
                            scale: 1, pixelWidth: 40, pixelHeight: 30)
    }

    /// The global point at the centre of pixel (x, y) of a `display()` at originX.
    static func global(_ x: Int, _ y: Int, originX: Double = 0) -> CGPoint {
        CGPoint(x: originX + Double(x) + 0.5, y: 30 - Double(y) - 0.5)
    }

    static func scratchDefaults() -> (UserDefaults, String) {
        // The harness sweeps this namespace's plists after a run (build.sh).
        let domain = "com.vorssaint.tests.mixer-measure.\(UUID().uuidString)"
        return (UserDefaults(suiteName: domain)!, domain)
    }
}
