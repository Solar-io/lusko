// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Edit File's backgrounds and its brush: what goes behind a subject, that soft edges bring none of the old colour along, that
// one background never shows under the next, and that nothing erased comes back when a slider moves afterwards. Expected
// values are HARDCODED, worked out by hand. The subject is given here; finding one is Vision's own work, and
// `LuskoEditFileTests.realCutout` asks it. What no test here can do: painting with a real mouse, and the window.

import CoreGraphics
import CoreImage
import Foundation

enum LuskoEditFileBackgroundTests {
    private typealias Fixtures = LuskoEditFileTests
    private typealias Pixels = LuskoEditFileTests.Pixels
    private typealias Settings = LuskoEditFileSettings

    @discardableResult
    static func run(_ suite: TestSuite) -> Int {
        let cases: [(String, (TestSuite) -> Void)] = [
            ("testRemoveColorAndPicture", plain),
            ("testBlur", blur),
            ("testSoftEdgesBringNoOldColor", softEdges),
            ("testAMaskThatReachesTooFar", tooFar),
            ("testOneBackgroundNeverShowsUnderTheNext", changing),
            ("testLightAndStraighteningGoOnTop", onTop),
            ("testTheSmallVersionIsWhatThePictureBecomes", preview),
            ("testACropAndATurnLeaveItOpenToChange", goingOn),
            ("testAPictureThatHasNoBackground", cutOutAlready),
            ("testNothingErasedComesBackWithASlider", eraseThenSlide),
            ("testErasingInFrontOfANewBackground", eraseInFront),
            ("testErasingInAPictureBehind", eraseBehind),
            ("testCorrectedPixelsReachTheSubject", corrected),
            ("testTheBrushIsMeasuredOnScreen", brush),
            ("testUndoCountsEveryPictureItKeeps", held),
        ]
        for (name, body) in cases { suite.run("LuskoEditFileBackgroundTests.\(name)") { body(suite) } }
        return cases.count
    }

    // MARK: Fixtures

    /// The subject is a square from 80 to 160 across and 40 to 120 down, going soft over eight pixels at each side.
    private static func solidity(_ x: Int, _ y: Int) -> Double {
        func side(_ at: Int, _ from: Double, _ to: Double) -> Double {
            let at = Double(at) + 0.5
            return min(max((at - from) / 8 + 0.5, 0), max((to - at) / 8 + 0.5, 0), 1)
        }
        return min(side(x, 80, 160), side(y, 40, 120))
    }

    private typealias RGB = (Double, Double, Double)

    private static func drawn(_ width: Int = 240, _ height: Int = 160, alpha: Bool = false, _ color: (Int, Int) -> [Double]) -> CGImage {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height { for x in 0..<width {
            for (i, value) in color(x, y).enumerated() { bytes[(y * width + x) * 4 + i] = UInt8(min(max(value.rounded(), 0), 255)) }
        } }
        return bytes.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: (alpha ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue)!.makeImage()!
        }
    }

    /// A red square in front of `ground`, as a camera sees it, and its cut-out.
    private static func scene(_ ground: @escaping (Int, Int) -> RGB = { _, _ in (0, 0, 255) }) -> LuskoEditFileRecipe? {
        let picture = drawn { x, y in
            let a = solidity(x, y), back = ground(x, y)
            return [255 * a + back.0 * (1 - a), back.1 * (1 - a), back.2 * (1 - a)]
        }
        let mask = drawn { x, y in [255 * solidity(x, y), 0, 0] }
        guard let cut = LuskoEditFilePicture.cutOut(picture, mask: CIImage(cgImage: mask, options: [.colorSpace: NSNull()])) else { return nil }
        return LuskoEditFileRecipe(from: picture).with(subject: cut)
    }

    private static func near(_ a: [Int], _ b: [Int], _ most: Int = 2) -> Bool { zip(a, b).allSatisfy { abs($0 - $1) <= most } }

    private static let green = LuskoEditFileColor(.green)
    private static let greenPixel = [51, 199, 89, 255]

    /// Red, green over blue, yellow, square.
    private static let backdrop = LuskoEditFileBackdrop(Fixtures.quarters(100, 100))

    /// How much of the red square's colour is in a pixel, over its green and blue.
    private static func redness(_ pixel: [Int]) -> Int { pixel[0] - max(pixel[1], pixel[2]) }

    // MARK: The four

    private static func plain(_ s: TestSuite) {
        guard let recipe = scene(), let removed = recipe.made(with: Settings(background: .removed))?.picture,
              let colored = recipe.made(with: Settings(background: .color(green)))?.picture,
              let placed = recipe.made(with: Settings(background: .picture(backdrop)))?.picture else { return s.expect(false, "each draws") }
        let (r, c, p) = (Pixels(removed), Pixels(colored), Pixels(placed))
        s.expect(r[5, 5] == [0, 0, 0, 0] && r[120, 80] == [255, 0, 0, 255], "removed: see-through around a solid square: \(r[5, 5]) \(r[120, 80])")
        s.expect(LuskoEditFilePicture.hasAlpha(removed) && LuskoEditFilePicture.isSeeThrough(removed), "and known to be")
        s.expect(near(c[5, 5], greenPixel, 0) && near(c[235, 155], greenPixel, 0) && c[120, 80] == [255, 0, 0, 255], "a color: \(c[5, 5]) behind the square")
        s.expect(!LuskoEditFilePicture.hasAlpha(colored) && !LuskoEditFilePicture.hasAlpha(placed), "with nothing see-through left")
        // 100 by 100 covers 240 by 160 at 240 by 240, its middle in the middle.
        s.expect(LuskoEditFilePicture.filling(CGSize(width: 240, height: 160), with: backdrop.image) == CGRect(x: 0, y: -40, width: 240, height: 240),
                 "a square picture is trimmed above and below")
        let corners = [p[5, 5], p[235, 5], p[5, 155], p[235, 155]].map { Array($0.prefix(3)) }
        s.expect(corners == [[255, 0, 0], [0, 255, 0], [0, 0, 255], [255, 255, 0]], "and lies the right way up behind the square: \(corners)")
        s.expect(p[120, 80] == [255, 0, 0, 255], "which is in front of it")
        s.expect(LuskoEditFileRecipe(from: recipe.from).made(with: Settings(background: .color(green))) == nil, "without a subject there is nothing to put it behind")
    }

    private static func blur(_ s: TestSuite) {
        // Stripes four pixels wide, 80 dark and 180 bright, no red in them.
        guard let recipe = scene({ x, _ in x / 4 % 2 == 0 ? (0, 80, 80) : (0, 180, 180) }) else { return s.expect(false, "it cuts out") }
        func stripes(_ strength: Double) -> (contrast: Int, glow: Int, square: [Int]) {
            guard let picture = recipe.made(with: Settings(background: .blurred(strength)))?.picture else { return (-1, 255, []) }
            let pixels = Pixels(picture), row = (28..<50).map { pixels[$0, 80][1] }
            // Six pixels beside the square's soft side: its own red must not shine there.
            return (row.max()! - row.min()!, pixels[70, 80][0], pixels[120, 80])
        }
        let (none, half, full) = (stripes(0), stripes(0.5), stripes(1))
        s.expect(none.contrast == 100, "strength 0 leaves the background as it is: \(none.contrast)")
        s.expect(half.contrast < 45 && half.contrast > full.contrast && full.contrast <= 3, "it goes further with strength: \(half.contrast), \(full.contrast)")
        s.expect(half.square == [255, 0, 0, 255] && full.square == [255, 0, 0, 255], "the subject stays sharp")
        s.expect(half.glow <= 1 && full.glow <= 1, "and does not glow into its background: \(half.glow), \(full.glow)")
        s.expect(LuskoEditFilePicture.blurSigma(1, span: 1000) == 32 && LuskoEditFilePicture.blurSigma(0, span: 1000) == 0
                 && LuskoEditFilePicture.blurSigma(.nan, span: 1000) == 0, "at most 3.2% of the picture")
    }

    private static func softEdges(_ s: TestSuite) {
        guard let recipe = scene(), let picture = recipe.made(with: Settings(background: .color(green)))?.picture else { return s.expect(false, "it draws") }
        let pixels = Pixels(picture)
        // 80 across is 9/16 subject and 79 is 7/16, the rest of each blue ground. Left in, that blue would be 63 too much in
        // both, and the red as much too little.
        for (x, solid) in [(79, 0.4375), (80, 0.5625), (77, 0.1875), (82, 0.8125)] {
            let got = pixels[x, 80], wanted = [255 * solid + 51 * (1 - solid), 199 * (1 - solid), 89 * (1 - solid)].map { Int($0.rounded()) }
            s.expect(near(Array(got.prefix(3)), wanted, 10), "no blue at the edge, \(solid) solid: \(got), expected \(wanted)")
        }
        let glow = (60..<76).map { pixels[$0, 80] }.filter { !near($0, greenPixel, 2) }
        s.expect(glow.isEmpty, "and no rim outside it: \(glow)")
    }

    /// Around hair the mask takes in some of the old background. Here it is three pixels too wide on every side.
    private static func tooFar(_ s: TestSuite) {
        func cut(_ subject: @escaping (Int) -> RGB) -> Pixels? {
            func inside(_ x: Int, _ y: Int, _ more: Int) -> Bool { (160 - more..<320 + more).contains(x) && (80 - more..<240 + more).contains(y) }
            let picture = drawn(480, 320) { x, y in
                let color = inside(x, y, 0) ? subject(x) : (0, 0, 255)
                return [color.0, color.1, color.2]
            }
            let mask = drawn(480, 320) { x, y in [inside(x, y, 3) ? 255 : 4, 0, 0] }
            return LuskoEditFilePicture.cutOut(picture, mask: CIImage(cgImage: mask, options: [.colorSpace: NSNull()])).map { Pixels($0) }
        }
        guard let plain = cut({ _ in (255, 0, 0) }), let striped = cut({ $0 / 6 % 2 == 0 ? (255, 0, 0) : (0, 0, 255) }) else {
            return s.expect(false, "it cuts out")
        }
        let rim = [plain[158, 160], plain[321, 160], plain[240, 78], plain[240, 241]]
        s.expect(rim.allSatisfy { $0[3] <= 3 }, "the background it took in is taken out again: \(rim)")
        s.expect(plain[161, 160] == [255, 0, 0, 255] && plain[240, 160] == [255, 0, 0, 255], "the subject stays whole: \(plain[161, 160])")
        s.expect(plain[20, 20] == [0, 0, 0, 0], "a trace of white far away is nothing: \(plain[20, 20])")
        s.expect(near(striped[163, 160], [0, 0, 255, 255]) && near(striped[158, 160], [0, 0, 255, 255]),
                 "a subject with the background's own color in it is left as the mask has it: \(striped[163, 160]), \(striped[158, 160])")
    }

    private static func changing(_ s: TestSuite) {
        guard let start = scene() else { return s.expect(false, "it cuts out") }
        var recipe = start
        for background in [.blurred(1), .color(green), .picture(backdrop), .removed, .blurred(0.3), .color(.white)] as [LuskoEditFileBackground] {
            guard let next = recipe.made(with: Settings(background: background)), let fresh = start.made(with: Settings(background: background))?.picture else {
                return s.expect(false, "\(background) draws")
            }
            recipe = next.recipe
            s.expect(same(next.picture, fresh), "\(background.kind.map { "\($0)" } ?? "") is what it would have been at once")
        }
        s.expect(recipe.made(with: Settings())?.picture === start.from, "and back to normal is the very picture it started as")
        s.expect(Settings().isNeutral && !Settings(background: .removed).isNeutral, "a changed background counts as a change")
        s.expect(LuskoEditFileBackground.picture(backdrop) != .picture(LuskoEditFileBackdrop(Fixtures.quarters(100, 100))), "another picture is another background")
    }

    private static func same(_ a: CGImage, _ b: CGImage, _ most: Int = 0) -> Bool {
        guard a.width == b.width, a.height == b.height else { return false }
        let (first, second) = (Pixels(a), Pixels(b))
        return (0..<a.height).allSatisfy { y in (0..<a.width).allSatisfy { x in zip(first[x, y], second[x, y]).allSatisfy { abs($0 - $1) <= most } } }
    }

    // MARK: With the rest

    private static func onTop(_ s: TestSuite) {
        guard let recipe = scene() else { return s.expect(false, "it cuts out") }
        var settings = Settings(background: .color(.white))
        settings.light = settings.light.with(.mono)
        guard let grey = recipe.made(with: settings)?.picture else { return s.expect(false, "it draws") }
        let pixels = Pixels(grey)
        s.expect(pixels[5, 5] == [255, 255, 255, 255] && redness(pixels[120, 80]) == 0 && pixels[120, 80][0] < 150, "a filter covers subject and background: \(pixels[120, 80])")
        settings = Settings(lean: .init(degrees: 20), background: .color(green))
        guard let leaned = recipe.made(with: settings) else { return s.expect(false, "it straightens") }
        let slanted = Pixels(leaned.picture)
        let corners = [slanted[0, 0], slanted[slanted.width - 1, 0], slanted[0, slanted.height - 1], slanted[slanted.width - 1, slanted.height - 1]]
        s.expect(corners.allSatisfy { near($0, greenPixel, 2) }, "straightened, the color still fills every corner: \(corners)")
        s.expect(slanted[slanted.width / 2, slanted.height / 2] == [255, 0, 0, 255], "behind the subject")
        s.expect(leaned.recipe.made(with: Settings())?.picture === recipe.from, "and both go back")
    }

    private static func preview(_ s: TestSuite) {
        let large = drawn(3200, 800) { x, y in (1200..<2000).contains(x) && (200..<600).contains(y) ? [200, 40, 40] : [40, Double(x / 40 % 2) * 120 + 60, 160] }
        let mask = drawn(3200, 800) { x, y in [(1200..<2000).contains(x) && (200..<600).contains(y) ? 255 : 0, 0, 0] }
        guard let cut = LuskoEditFilePicture.cutOut(large, mask: CIImage(cgImage: mask, options: [.colorSpace: NSNull()])),
              let recipe = LuskoEditFileRecipe(from: large).with(subject: cut) else { return s.expect(false, "it cuts out") }
        let previewer = LuskoEditFilePreviewer()
        for (name, background) in [("a color", .color(green)), ("a picture", .picture(backdrop)), ("a blur", .blurred(0.6))] as [(String, LuskoEditFileBackground)] {
            let settings = Settings(light: LuskoEditFileLight(brightness: 0.3), lean: .init(degrees: 2), background: background)
            guard let small = previewer.preview(recipe, settings), let full = recipe.made(with: settings)?.picture else { return s.expect(false, "\(name) draws") }
            guard let shrunk = LuskoEditFilePicture.resized(full, to: LuskoPixelSize(width: small.width, height: small.height)) else { return s.expect(false, "\(name) shrinks") }
            let (a, b) = (Pixels(small), Pixels(shrunk))
            var (sum, count) = (0, 0)
            for y in stride(from: 4, to: small.height - 4, by: 7) { for x in stride(from: 4, to: small.width - 4, by: 7) {
                (sum, count) = (sum + zip(a[x, y], b[x, y]).reduce(0) { $0 + abs($1.0 - $1.1) }, count + 3)
            } }
            s.expect(count > 1000 && Double(sum) / Double(count) < 2, "\(name) looks the same small: \(Double(sum) / Double(max(count, 1))) apart")
        }
        s.expect(previewer.preview(LuskoEditFileRecipe(from: large), Settings(background: .removed)) == nil, "nothing is shown before the subject is found")
    }

    private static func goingOn(_ s: TestSuite) {
        guard let recipe = scene(), let placed = recipe.made(with: Settings(background: .picture(backdrop)))?.recipe,
              let turned = placed.after({ LuskoEditFilePicture.turned($0, .right) }), let shown = turned.picture() else { return s.expect(false, "it turns") }
        let pixels = Pixels(shown), corners = [pixels[5, 5], pixels[155, 5], pixels[5, 235], pixels[155, 235]].map { Array($0.prefix(3)) }
        s.expect(shown.width == 160 && corners == [[0, 0, 255], [255, 0, 0], [255, 255, 0], [0, 255, 0]], "the picture behind turns too: \(corners)")
        let area = CGRect(x: 100, y: 60, width: 60, height: 100)
        guard let cropped = turned.after({ $0.cropping(to: area) }), let other = cropped.made(with: Settings(background: .color(green)))?.picture else {
            return s.expect(false, "and crops")
        }
        s.expect(cropped.span == 240, "a blur is measured as before")
        let left = Pixels(other)
        // The square lies from 40 to 120 across and 80 to 160 down after the turn.
        s.expect(left[10, 60] == [255, 0, 0, 255] && near(left[40, 60], greenPixel, 0), "another background still goes behind the subject: \(left[10, 60]) \(left[40, 60])")
        s.expect(Pixels(cropped.from)[40, 60] == [0, 0, 255, 255], "and the picture's own is still there")
        s.expect(cropped.made(with: Settings())?.picture === cropped.from, "to go back to")
    }

    private static func cutOutAlready(_ s: TestSuite) {
        // A logo: a disc on nothing.
        let logo = Fixtures.picture(200, 200, alpha: true) {
            $0.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            $0.fillEllipse(in: CGRect(x: 40, y: 40, width: 120, height: 120))
        }
        // A window's screenshot: only its corners are round.
        let window = Fixtures.picture(200, 200, alpha: true) {
            $0.setFillColor(CGColor(gray: 0.9, alpha: 1))
            $0.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: 200, height: 200), cornerWidth: 12, cornerHeight: 12, transform: nil))
            $0.fillPath()
        }
        s.expect(LuskoEditFilePicture.isCutOut(logo) && !LuskoEditFilePicture.isCutOut(window) && !LuskoEditFilePicture.isCutOut(Fixtures.quarters()),
                 "a logo has no background, a window and a photo do")
        let recipe = LuskoEditFileRecipe(from: logo)
        for background in [.removed, .blurred(0.5)] as [LuskoEditFileBackground] {
            guard case .failure(.alreadyClear) = recipe.ready(for: background) else { return s.expect(false, "there is nothing to take away or blur") }
        }
        guard case .success(let ready) = recipe.ready(for: .color(green)), let colored = ready.made(with: Settings(background: .color(green)))?.picture else {
            return s.expect(false, "a color goes behind it")
        }
        s.expect(near(Pixels(colored)[5, 5], greenPixel, 0) && Pixels(colored)[100, 100] == [255, 0, 0, 255], "a color goes behind it: \(Pixels(colored)[5, 5])")
        guard case .success(let same) = recipe.ready(for: .kept) else { return s.expect(false, "its own needs nothing") }
        s.expect(same.subject == nil, "and its own background needs no subject")
    }

    // MARK: Retouching

    /// Grain with a red disc to get rid of, 12 pixels around (60, 50).
    private static func disc() -> CGImage {
        var seed: UInt64 = 7
        let grain = (0..<(200 * 120)).map { _ -> Double in
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return 120 + Double(seed >> 59) - 16
        }
        return drawn(200, 120) { x, y in
            let (dx, dy) = (Double(x) + 0.5 - 60, Double(y) + 0.5 - 50), g = grain[y * 200 + x]
            return dx * dx + dy * dy < 144 ? [230, 20, 20] : [g, g, g]
        }
    }

    private static func redPixels(_ image: CGImage) -> Int {
        let pixels = Pixels(image)
        return (0..<image.height).reduce(0) { sum, y in sum + (0..<image.width).filter { redness(pixels[$0, y]) > 40 }.count }
    }

    /// Exactly what the window does with each step (`LuskoEditFileSession.settle` and `erasePainted`).
    private static func eraseThenSlide(_ s: TestSuite) {
        let start = disc()
        s.expect(redPixels(start) > 430, "the disc is there: \(redPixels(start)) pixels")
        let host = ScreenshotCanvasModelTests.Host(image: start)
        host.luskoIsFile = true
        var recipes = LuskoEditFileRecipes()
        host.luskoHeld = { recipes.held(for: $0) }
        var shown = [start], settings = [Settings()]
        func put(_ made: (picture: CGImage, recipe: LuskoEditFileRecipe)?) -> Bool {
            guard let made else { return false }
            recipes[made.picture] = made.recipe
            host.luskoReplace(with: made.picture, annotations: [], scale: 1)
            shown.append(made.picture)
            settings.append(made.recipe.settings)
            return true
        }
        func slide(_ brightness: Double) -> Bool {
            var wanted = recipes[host.baseImage].settings
            wanted.light.brightness = brightness
            return put(recipes[host.baseImage].made(with: wanted))
        }
        let mask = LuskoEditFileMask(strokes: [.init(points: [CGPoint(x: 60, y: 50)], radius: 14)])
        s.expect(slide(0.2), "a slider first")
        s.expect(put(recipes[host.baseImage].erased(mask).flatMap { recipe in recipe.picture().map { ($0, recipe) } }), "then the disc is erased")
        s.expect(slide(0.5) && slide(-0.3) && slide(0), "then the slider moves, again, and back to the middle")

        s.expect(shown.map { redPixels($0) > 0 } == [true, true, false, false, false, false], "nothing erased comes back: \(shown.map(redPixels))")
        s.expect(settings.map(\.light.brightness) == [0, 0.2, 0.2, 0.5, -0.3, 0], "erasing leaves the slider where it was")
        // The grain is 104 to 135, on average 119.5. Brightness is a curve through black and white, so only its direction is asked.
        let bright = shown.map { image in Pixels(image)[150, 100][1] }
        s.expect(bright[5] == bright[0] && bright[1] == bright[2] && bright[3] > bright[2] && bright[4] < bright[0], "and the light is only ever put on once: \(bright)")
        let edges = Pixels(shown[2]), before = Pixels(shown[1])
        s.expect(edges[10, 10] == before[10, 10] && edges[190, 110] == before[190, 110], "what was not painted over is as it was")

        for step in (0..<5).reversed() {
            host.undo()
            s.expect(host.baseImage === shown[step] && recipes[host.baseImage].settings == settings[step], "undo is back at step \(step)")
        }
        s.expect(!host.canUndo && host.baseImage === start, "and in the end at the very picture that was opened")
        for step in 1...5 { host.redo(); s.expect(host.baseImage === shown[step], "redo goes to step \(step)") }
    }

    private static func eraseInFront(_ s: TestSuite) {
        // The red square again, with a blue spot on it, in front of stripes.
        guard let bare = scene({ x, _ in (0, x / 4 % 2 == 0 ? 80 : 180, 0) }), let base = bare.subject else { return s.expect(false, "it cuts out") }
        func spotted(_ image: CGImage) -> CGImage? {
            guard let context = LuskoEditFilePicture.canvas(240, 160, like: image) else { return nil }
            context.draw(image, in: CGRect(x: 0, y: 0, width: 240, height: 160))
            context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
            // From the bottom: 80 down is 80 up.
            context.fillEllipse(in: CGRect(x: 114, y: 74, width: 12, height: 12))
            return context.makeImage()
        }
        guard let picture = spotted(bare.from), let subject = spotted(base), let recipe = LuskoEditFileRecipe(from: picture).with(subject: subject),
              let green = recipe.made(with: Settings(background: .color(green)))?.recipe else { return s.expect(false, "it draws") }
        let onIt = LuskoEditFileMask(strokes: [.init(points: [CGPoint(x: 120, y: 80)], radius: 9)])
        guard let clean = green.erased(onIt), let shown = clean.picture() else { return s.expect(false, "it erases") }
        s.expect(near(Pixels(shown)[120, 80], [255, 0, 0, 255], 4), "the spot on the subject is gone: \(Pixels(shown)[120, 80])")
        s.expect(near(Pixels(shown)[5, 5], greenPixel, 0) && clean.settings.background == green.settings.background, "the color behind it stays")
        s.expect(clean.made(with: Settings()).map { near(Pixels($0.picture)[120, 80], [255, 0, 0, 255], 4) } == true, "and it is gone from the picture's own background too")

        let beside = LuskoEditFileMask(strokes: [.init(points: [CGPoint(x: 30, y: 80)], radius: 10)])
        guard let next = green.erased(beside), let after = next.picture(), let before = green.picture() else { return s.expect(false, "it erases beside it") }
        s.expect(next.straightSubject === green.straightSubject && same(after, before), "painting on the plain color changes nothing that is seen")
        let cancelled = green.erased(onIt, isCancelled: { true })
        s.expect(cancelled == nil, "a cancelled one gives nothing back")
        s.expect(LuskoEditFilePicture.share(of: subject, under: onIt) == 1 && LuskoEditFilePicture.share(of: subject, under: beside) == 0, "it is known what lies under the brush")
    }

    private static func eraseBehind(_ s: TestSuite) {
        // Grey, with a red disc where nothing of the subject is.
        let behind = LuskoEditFileBackdrop(Fixtures.picture(240, 160) {
            $0.setFillColor(CGColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1))
            $0.fill(CGRect(x: 0, y: 0, width: 240, height: 160))
            $0.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            $0.fillEllipse(in: CGRect(x: 20, y: 70, width: 20, height: 20))
        })
        guard let recipe = scene()?.made(with: Settings(background: .picture(behind)))?.recipe, let before = recipe.picture() else { return s.expect(false, "it draws") }
        s.expect(Pixels(before)[30, 80] == [255, 0, 0, 255], "the disc shows behind the subject")
        guard let next = recipe.erased(LuskoEditFileMask(strokes: [.init(points: [CGPoint(x: 30, y: 80)], radius: 13)])), let after = next.picture() else {
            return s.expect(false, "it erases")
        }
        s.expect(near(Pixels(after)[30, 80], [128, 128, 128, 255], 3), "it is gone: \(Pixels(after)[30, 80])")
        s.expect(Pixels(after)[120, 80] == [255, 0, 0, 255], "the subject is not")
        guard let lighter = next.made(with: Settings(light: LuskoEditFileLight(brightness: 0.2), background: next.settings.background))?.picture else {
            return s.expect(false, "a slider moves after it")
        }
        s.expect(abs(redness(Pixels(lighter)[30, 80])) <= 3, "and it stays gone")
    }

    private static func corrected(_ s: TestSuite) {
        let before = drawn(20, 10) { _, _ in [200, 20, 20] }, after = drawn(20, 10) { x, _ in x < 10 ? [60, 40, 20] : [200, 20, 20] }
        // Half solid, premultiplied, and of another colour, to tell what was kept.
        let subject = drawn(20, 10, alpha: true) { _, _ in [10, 90, 10, 128] }
        guard let next = LuskoEditFilePicture.taking(changesFrom: before, to: after, into: subject) else { return s.expect(false, "it draws") }
        s.expect(Pixels(next)[3, 5] == [30, 20, 10, 128], "a corrected pixel as solid as it was: \(Pixels(next)[3, 5])")
        s.expect(Pixels(next)[15, 5] == [10, 90, 10, 128], "and the others untouched: \(Pixels(next)[15, 5])")
        s.expect(LuskoEditFilePicture.taking(changesFrom: before, to: after, into: Fixtures.quarters()) == nil, "only for pictures of one size")
        s.expect(LuskoEditFileRecipe(from: Fixtures.grey(0.5, 200, 200)).withoutRedEyes() == nil, "plain grey has no red eyes")
    }

    // MARK: The brush

    private static func brush(_ s: TestSuite) {
        let brush = LuskoEditFileBrush()
        var lifted = 0
        brush.lifted = { lifted += 1 }
        s.expect(brush.size == 24, "small to begin with")
        // A picture shown at half its size: 24 points cover 48 of its pixels.
        for x in [100.0, 100.4, 110, 120] { brush.paint(at: CGPoint(x: x, y: 50), zoom: 0.5) }
        s.expect(brush.strokes == [.init(points: [CGPoint(x: 200, y: 100), CGPoint(x: 220, y: 100), CGPoint(x: 240, y: 100)], radius: 24)],
                 "a drag is one stroke, in the picture's pixels: \(brush.strokes)")
        s.expect(brush.isDown && lifted == 0, "not finished while the mouse is down")
        brush.lift()
        brush.lift()
        s.expect(!brush.isDown && lifted == 1, "let go once")
        // Zoomed in to four times, the same brush is finer, and lands on the same place.
        brush.paint(at: CGPoint(x: 800, y: 400), zoom: 4)
        brush.lift()
        s.expect(brush.strokes.count == 2 && brush.strokes.last == .init(points: [CGPoint(x: 200, y: 100)], radius: 3), "a click is a dot: \(brush.strokes.last.map { "\($0)" } ?? "")")
        s.expect(brush.dropLast() && brush.strokes.count == 1, "undo takes the last stroke back")
        brush.clear()
        s.expect(brush.strokes.isEmpty && !brush.dropLast(), "and there is none after clearing")
        brush.paint(at: CGPoint(x: 1, y: 1), zoom: 0)
        s.expect(brush.strokes.isEmpty, "no zoom, no stroke")
        s.expect(LuskoEditFileBrush.size(at: 0) == 6 && LuskoEditFileBrush.size(at: 1) == 120 && LuskoEditFileBrush.size(at: 0.5) == 35, "from 6 to 120 points, slowly at first")
        s.expect([6.0, 24, 60, 120].allSatisfy { LuskoEditFileBrush.size(at: LuskoEditFileBrush.position(of: $0)) == $0 }, "and the slider stands where the size is")
        let cancel = LuskoEditFileCancel()
        s.expect(!cancel.isCancelled, "wanted until it is not")
        cancel.cancel()
        s.expect(cancel.isCancelled, "then no more")
    }

    private static func held(_ s: TestSuite) {
        guard let recipe = scene(), let made = recipe.made(with: Settings(lean: .init(degrees: 3), background: .picture(backdrop))) else { return s.expect(false, "it draws") }
        var recipes = LuskoEditFileRecipes()
        recipes[made.picture] = made.recipe
        let kept = Set(recipes.held(for: made.picture).map(ObjectIdentifier.init))
        s.expect(kept.count == 6 && kept.contains(ObjectIdentifier(recipe.from)) && kept.contains(ObjectIdentifier(backdrop.image)),
                 "the picture, the untouched one, its subject, both straightened and what is behind: \(kept.count)")
        s.expect(recipes.held(for: recipe.from).count == 1, "a picture nothing was done to keeps only itself")
        recipes.keep(only: [recipe.from])
        s.expect(recipes.held(for: made.picture).count == 1 && recipes[made.picture].settings.isNeutral, "forgotten once undo cannot reach it")
    }
}
