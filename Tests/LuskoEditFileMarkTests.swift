// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import CoreGraphics
import Foundation

/// Drawing, text and things laid on top: how they look, how they move, and what is kept for later.
enum LuskoEditFileMarkTests {
    private typealias Mark = ScreenshotSupport.Annotation
    private typealias Pixels = LuskoEditFileTests.Pixels

    static func run(_ suite: TestSuite) -> Int {
        let cases: [(String, (TestSuite) -> Void)] = [
            ("testAPlainMarkCarriesNoLook", plainLook),
            ("testThePenDoesNotDragTheLastStroke", penDraws),
            ("testAFlatBoxIsNotKept", flatBoxes),
            ("testAChosenColourAndStrengthReachThePixels", inkPixels),
            ("testWhatHidesIsNeverSeeThrough", hiding),
            ("testBoxesFillAndTextHasAPlate", fillAndPlate),
            ("testNumbersAndPicturesFollowTheTurn", turning),
            ("testCopiesNudgesAndPlacing", arranging),
            ("testASignatureIsKeptAndForgotten", signature),
            ("testSavedMarksComeBackForTheSameBytes", comingBack),
            ("testTheOldestSavedEditsGoFirst", budget),
            ("testWhatIsBlurredOrCoveredIsNeverKept", hiddenNotKept),
            ("testWhatWasErasedIsNotInTheKeptPicture", erasedNotKept),
            ("testSavedEditsStayOutOfBackups", noBackup),
            ("testKeepingIsOnUntilTurnedOff", remembering),
        ]
        for (name, body) in cases { suite.run("LuskoEditFileMarkTests.\(name)") { body(suite) } }
        return cases.count
    }

    private static func penDraws(_ s: TestSuite) {
        s.expect(!LuskoEditFileMarks.dragMovesSelected(with: .freehand, isFile: true), "the next stroke is drawn")
        s.expect(LuskoEditFileMarks.dragMovesSelected(with: .freehand, isFile: false), "screenshots are as before")
        s.expect(LuskoEditFileMarks.dragMovesSelected(with: .arrow, isFile: true), "a new arrow can still be nudged")
        s.expect(!LuskoEditFileMarks.dragMovesSelected(with: .select, isFile: true), "select has its own path")
    }

    private static func flatBoxes(_ s: TestSuite) {
        let flat = Mark(tool: .highlight, rect: CGRect(x: 10, y: 20, width: 80, height: 0))
        let thin = Mark(tool: .rect, rect: CGRect(x: 10, y: 20, width: 0, height: 40))
        let box = Mark(tool: .highlight, rect: CGRect(x: 10, y: 20, width: 80, height: 12))
        let line = Mark(tool: .line, points: [CGPoint(x: 10, y: 20), CGPoint(x: 90, y: 20)])
        s.expect(LuskoEditFileMarks.leavesNothing(flat) && LuskoEditFileMarks.leavesNothing(thin), "no area, no mark")
        s.expect(!LuskoEditFileMarks.leavesNothing(box) && !LuskoEditFileMarks.leavesNothing(line), "real marks stay")
    }

    private static func white(_ width: Int = 200, _ height: Int = 100) -> CGImage { LuskoEditFileTests.grey(1, width, height) }

    private static func drawn(_ marks: [Mark], on base: CGImage) -> Pixels? {
        ScreenshotRenderer.renderExport(
            baseImage: base, annotations: marks, blurSources: .init(mosaics: [:], image: base), scale: 1,
            annotationShadowsEnabled: false, watermark: ScreenshotSupport.WatermarkStyle(), watermarkImage: nil,
            style: ScreenshotSupport.BackdropStyle(kind: .none, cornerRadius: 0), fill: .none, downscaleTo1x: false)
            .map { Pixels($0.image) }
    }

    private static func near(_ pixel: [Int], _ wanted: [Int]) -> Bool { zip(pixel, wanted).allSatisfy { abs($0 - $1) <= 3 } }

    private static func plainLook(_ s: TestSuite) {
        for tool in [ScreenshotSupport.Tool.arrow, .line, .rect, .ellipse, .text, .freehand, .highlight, .counter, .sticker, .image] {
            s.expect(LuskoMarkLook().kept(for: tool) == nil, "nothing chosen, nothing carried: \(tool)")
        }
        let odd = LuskoMarkLook(ink: LuskoMarkColor(red: 0, green: 0, blue: 1), opacity: 7, font: "Impact")
        s.expect(odd.kept(for: .arrow) == LuskoMarkLook(ink: odd.ink), "an arrow keeps the colour and no font")
        s.expect(odd.kept(for: .text)?.font == "Impact" && odd.kept(for: .text)?.opacity == 1, "text keeps the font; strength stays in range")
        s.expect(odd.kept(for: .image) == nil, "a picture has no colour of its own")
        s.expect(LuskoMarkLook(opacity: 0).kept(for: .image)?.opacity == 0.1, "nothing is made invisible")
    }

    private static func inkPixels(_ s: TestSuite) {
        var line = Mark(tool: .line, points: [CGPoint(x: 20, y: 50), CGPoint(x: 180, y: 50)], stroke: .large)
        line.look = LuskoMarkLook(ink: LuskoMarkColor(red: 0, green: 0, blue: 1))
        guard let full = drawn([line], on: white()) else { return s.expect(false, "it draws") }
        s.expect(near(full[100, 50], [0, 0, 255, 255]), "any colour: \(full[100, 50])")
        line.look?.opacity = 0.5
        guard let half = drawn([line], on: white()) else { return s.expect(false, "it draws") }
        s.expect(near(half[100, 50], [128, 128, 255, 255]), "half as strong: \(half[100, 50])")
        s.expect(near(half[100, 10], [255, 255, 255, 255]), "and the rest is as it was")
    }

    private static func hiding(_ s: TestSuite) {
        let faint = LuskoMarkLook(opacity: 0.2, dim: 0.8)
        s.expect(faint.kept(for: .redact) == nil && faint.kept(for: .pixelate) == nil, "blur and cover keep no strength")
        s.expect(faint.kept(for: .spotlight) == LuskoMarkLook(dim: 0.8), "a spotlight keeps only its darkness")
        var cover = Mark(tool: .redact, rect: CGRect(x: 50, y: 20, width: 100, height: 60), color: .black)
        cover.look = LuskoMarkLook(opacity: 0.2)
        guard let hidden = drawn([cover], on: white()) else { return s.expect(false, "it draws") }
        s.expect(hidden[100, 50] == drawn([Mark(tool: .redact, rect: cover.rect, color: .black)], on: white())?[100, 50]
                 && hidden[100, 50][0] < 40, "even if told otherwise: \(hidden[100, 50])")
    }

    private static func fillAndPlate(_ s: TestSuite) {
        var box = Mark(tool: .rect, rect: CGRect(x: 40, y: 20, width: 120, height: 60))
        guard let empty = drawn([box], on: white()) else { return s.expect(false, "it draws") }
        s.expect(empty[100, 50] == [255, 255, 255, 255], "a box starts empty")
        box.look = LuskoMarkLook(fill: LuskoMarkColor(red: 0, green: 1, blue: 0))
        box.fillColor = .green
        box.fillOpacity = 1
        guard let filled = drawn([box], on: white()) else { return s.expect(false, "it draws") }
        s.expect(near(filled[100, 50], [0, 255, 0, 255]), "filled with any colour: \(filled[100, 50])")

        let grey = LuskoEditFileTests.grey(0.5, 200, 100)
        let look = LuskoMarkLook(ink: LuskoMarkColor(red: 1, green: 1, blue: 1), backing: .box)
        let bounds = ScreenshotRenderer.textBounds("Hi", at: CGPoint(x: 40, y: 30), textSize: 24, scale: 1, look: look)
        var text = Mark(tool: .text, rect: bounds, text: "Hi", textSize: 24)
        text.look = look
        guard let plated = drawn([text], on: grey) else { return s.expect(false, "it draws") }
        let edge = plated[Int(bounds.minX) + 1, Int(bounds.midY)]
        s.expect(edge[0] < 80, "a dark plate stands behind light words: \(edge)")
    }

    private static func turning(_ s: TestSuite) {
        let size = CGSize(width: 800, height: 400)
        let number = Mark(tool: .counter, rect: CGRect(x: 100, y: 50, width: 0, height: 0), number: 1)
        let picture = Mark(tool: .image, rect: CGRect(x: 100, y: 50, width: 200, height: 100))
        let turned = LuskoEditFileMarks.marks([number, picture], in: size, after: .right)
        s.expect(turned[0].rect.origin == CGPoint(x: 350, y: 100), "a number goes with its spot: \(turned[0].rect.origin)")
        // The picture's middle was 200, 100; turned right that is 300, 200. It stays upright.
        s.expect(turned[1].rect == CGRect(x: 200, y: 150, width: 200, height: 100), "a picture stays upright: \(turned[1].rect)")
    }

    private static func arranging(_ s: TestSuite) {
        var first = Mark(tool: .counter, rect: CGRect(x: 10, y: 10, width: 0, height: 0), number: 1)
        first.look = LuskoMarkLook(opacity: 0.5)
        guard let copy = LuskoEditFileArrange.duplicated([first], first.id, offset: 12) else { return s.expect(false, "a copy") }
        s.expect(copy.marks.count == 2 && copy.marks[1].id == copy.id && copy.id != first.id, "the copy is on top")
        s.expect(copy.marks[1].rect.origin == CGPoint(x: 22, y: 22) && copy.marks[1].look == first.look, "beside it, looking alike")
        s.expect(copy.marks.map(\.number) == [1, 2], "and numbered next")
        let line = Mark(tool: .line, points: [CGPoint(x: 1, y: 2), CGPoint(x: 3, y: 4)])
        s.expect(LuskoEditFileArrange.moved(line, by: CGPoint(x: 10, y: -1)).points == [CGPoint(x: 11, y: 1), CGPoint(x: 13, y: 3)],
                 "moved as one")
        let canvas = CGSize(width: 1000, height: 500)
        s.expect(LuskoEditFileArrange.placed(CGSize(width: 2000, height: 1000), on: canvas)
                 == CGRect(x: 200, y: 100, width: 600, height: 300), "a large picture is fitted in the middle")
        s.expect(LuskoEditFileArrange.placed(CGSize(width: 100, height: 100), on: canvas, at: CGPoint(x: 990, y: 0))
                 == CGRect(x: 900, y: 0, width: 100, height: 100), "a small one keeps its size, inside the edge")
        let start = CGRect(x: 100, y: 100, width: 200, height: 100)
        for handle in [ScreenshotSupport.Handle.right, .bottom, .bottomRight, .topLeft] {
            let next = LuskoEditFileArrange.resized(start, handle: handle, to: CGPoint(x: handle == .topLeft ? 0 : 500, y: handle == .topLeft ? 0 : 400))
            s.expect(abs(next.width / next.height - 2) < 0.02 && next.width > 200, "\(handle) keeps the shape: \(next)")
        }
    }

    private static func folder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("lusko-edit-marks-\(UUID().uuidString)", isDirectory: true)
    }

    private static func signature(_ s: TestSuite) {
        let root = folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("signature.json")
        let dot = LuskoEditFileSignature(strokes: [[CGPoint(x: 5, y: 5)]])
        s.expect(dot.isEmpty && !dot.save(to: file) && LuskoEditFileSignature.load(from: file) == nil, "a dot is not kept")
        let drawn = LuskoEditFileSignature(strokes: [[CGPoint(x: 10, y: 10), CGPoint(x: 110, y: 40)]])
        s.expect(drawn.save(to: file) && LuskoEditFileSignature.load(from: file) == drawn, "it is there the next time")
        let mode = (try? FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions]) as? Int
        s.expect(mode == 0o600, "only this person reads it: \(String(describing: mode))")
        guard let picture = drawn.picture() else { return s.expect(false, "it draws") }
        // 100 x 30 points drawn, with 3.9 around it, at 6 pixels a point.
        s.expect(picture.width == 647 && picture.height == 227, "trimmed: \(picture.width) x \(picture.height)")
        s.expect(Pixels(picture)[2, 224][3] == 0 && Pixels(picture)[324, 114][3] > 200, "ink on nothing")
        LuskoEditFileSignature.delete(file)
        s.expect(LuskoEditFileSignature.load(from: file) == nil, "deleted")
    }

    private static func kept() -> LuskoEditFileHistory.Kept {
        let red = LuskoEditFileTests.picture(20, 10) {
            $0.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            $0.fill(CGRect(x: 0, y: 0, width: 20, height: 10))
        }
        var picture = Mark(tool: .image, rect: CGRect(x: 100, y: 20, width: 40, height: 20),
                           imageAsset: ScreenshotSupport.ImageAsset(image: red))
        picture.look = LuskoMarkLook(opacity: 0.5)
        var text = Mark(tool: .text, rect: CGRect(x: 10, y: 10, width: 60, height: 30), text: "Grüße", color: .blue)
        text.look = LuskoMarkLook(ink: LuskoMarkColor(red: 0.25, green: 0.5, blue: 0.75), font: "Impact", backing: .outline)
        return LuskoEditFileHistory.Kept(picture: white(), marks: [picture, text], scale: 2)
    }

    private static func comingBack(_ s: TestSuite) {
        let root = folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let history = LuskoEditFileHistory(root: root)
        let key = LuskoEditFileHistory.key(of: Data("abc".utf8))
        s.expect(key.count == 64 && key.hasPrefix("ba7816bf") && key.hasSuffix("f20015ad"), "filed under the content")
        s.expect(history.kept(for: key) == nil && history.keep(kept(), for: key), "nothing, then kept")
        guard let back = history.kept(for: key) else { return s.expect(false, "it comes back") }
        s.expect(back.scale == 2 && back.picture.width == 200 && Pixels(back.picture)[5, 5] == [255, 255, 255, 255],
                 "the picture without its marks")
        s.expect(back.marks.map(\.tool) == [.image, .text] && back.marks[1].text == "Grüße" && back.marks[1].color == .blue,
                 "and the marks, in order")
        s.expect(back.marks[1].look == kept().marks[1].look && back.marks[0].look?.opacity == 0.5, "looking as they did")
        s.expect(back.marks[0].imageAsset.map { Pixels($0.image)[3, 3] } == [255, 0, 0, 255], "with the picture laid on top")
        s.expect(history.kept(for: LuskoEditFileHistory.key(of: Data("abd".utf8))) == nil, "another file has nothing")
        history.forgetAll()
        s.expect(!FileManager.default.fileExists(atPath: root.path) && history.kept(for: key) == nil, "forgotten means gone")
    }

    private static func budget(_ s: TestSuite) {
        s.expect(LuskoEditFileHistory.budget == 1_000_000_000, "about a gigabyte")
        let root = folder()
        defer { try? FileManager.default.removeItem(at: root) }
        var history = LuskoEditFileHistory(root: root)
        let day = Date(timeIntervalSince1970: 1_000_000)
        s.expect(history.keep(kept(), for: "one", now: day), "kept")
        let one = ((try? FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("one"),
                                                                includingPropertiesForKeys: [.fileSizeKey])) ?? [])
            .reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        s.expect(one > 0, "it takes room")
        history.budget = one * 5 / 2
        history.keep(kept(), for: "two", now: day + 10)
        _ = history.kept(for: "one", now: day + 20)
        history.keep(kept(), for: "three", now: day + 30)
        s.expect(history.holds("one") && !history.holds("two") && history.holds("three"), "the longest unused went")
        history.budget = one / 2
        s.expect(!history.keep(kept(), for: "four", now: day + 40) && !history.holds("four"), "one that never fits is not kept")
        s.expect(history.holds("one") && history.holds("three"), "and costs the others nothing")
    }

    private static func hiddenNotKept(_ s: TestSuite) {
        let root = folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let history = LuskoEditFileHistory(root: root)
        for tool in [ScreenshotSupport.Tool.pixelate, .redact] {
            let base = kept()
            let hiding = LuskoEditFileHistory.Kept(picture: base.picture,
                                                   marks: base.marks + [Mark(tool: tool, rect: CGRect(x: 1, y: 1, width: 40, height: 20))],
                                                   scale: base.scale)
            s.expect(!history.keep(hiding, for: "new") && !history.holds("new") && history.kept(for: "new") == nil,
                     "\(tool) is not kept")
            s.expect(!FileManager.default.fileExists(atPath: root.path), "\(tool): nothing is written at all")
            s.expect(history.keep(base, for: "same") && !history.keep(hiding, for: "same") && !history.holds("same"),
                     "\(tool): nothing stays under the same bytes")
            history.forgetAll()
        }
    }

    private static func erasedNotKept(_ s: TestSuite) {
        let root = folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let history = LuskoEditFileHistory(root: root)
        let dot = LuskoEditFileTests.picture(96, 96) {
            $0.setFillColor(CGColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1))
            $0.fill(CGRect(x: 0, y: 0, width: 96, height: 96))
            $0.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            $0.fillEllipse(in: CGRect(x: 42, y: 42, width: 12, height: 12))
        }
        let mask = LuskoEditFileMask(strokes: [LuskoEditFileStroke(points: [CGPoint(x: 48, y: 48)], radius: 12)])
        guard Pixels(dot)[48, 48][0] > 240, let erased = LuskoEditFileRecipe(from: dot).erased(mask)?.picture() else {
            return s.expect(false, "a dot is erased")
        }
        let text = Mark(tool: .text, rect: CGRect(x: 2, y: 2, width: 30, height: 20), text: "a")
        s.expect(history.keep(.init(picture: erased, marks: [text], scale: 1), for: "erased"), "an erased picture is kept")
        let files = (try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("erased").path)) ?? []
        s.expect(files.sorted() == ["marks.json", "picture.png"], "nothing from before the erasing: \(files)")
        guard let back = history.kept(for: "erased") else { return s.expect(false, "it comes back") }
        s.expect(near(Pixels(back.picture)[48, 48], [128, 128, 128, 255]), "and the dot is gone: \(Pixels(back.picture)[48, 48])")
    }

    private static func noBackup(_ s: TestSuite) {
        let root = folder()
        defer { try? FileManager.default.removeItem(at: root) }
        s.expect(LuskoEditFileHistory(root: root).keep(kept(), for: "one"), "kept")
        let values = try? URL(fileURLWithPath: root.path).resourceValues(forKeys: [.isExcludedFromBackupKey])
        s.expect(values?.isExcludedFromBackup == true, "left out of backups")
    }

    private static func remembering(_ s: TestSuite) {
        let name = "com.vorssaint.tests.edit-marks.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: name) else { return s.expect(false, "a defaults suite") }
        defer { defaults.removePersistentDomain(forName: name) }
        s.expect(LuskoEditFileDefaults.load(defaults).remember, "it starts on")
        var options = LuskoEditFileOptions()
        options.remember = false
        LuskoEditFileDefaults.save(options, defaults)
        s.expect(!LuskoEditFileDefaults.load(defaults).remember && defaults.object(forKey: "mixer.editFile.rememberEdits") as? Bool == false,
                 "and can be turned off")
    }
}
