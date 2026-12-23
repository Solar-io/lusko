// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Edit File's sliders and filters: what each one does to real pixels, that moving one again never adds to itself, that a
// straightened picture has no empty corner and its marks stay on what they point at, and that the small version shown while a
// slider moves is what the full picture becomes. Expected values are HARDCODED, worked out by hand from what each is meant
// to do. What no test here can do: the window, the sliders themselves and the button that shows the original.

import CoreGraphics
import Foundation

enum LuskoEditFileSliderTests {
    private typealias Fixtures = LuskoEditFileTests
    private typealias Pixels = LuskoEditFileTests.Pixels
    private typealias Mark = ScreenshotSupport.Annotation

    @discardableResult
    static func run(_ suite: TestSuite) -> Int {
        let cases: [(String, (TestSuite) -> Void)] = [
            ("testHighlightsAndShadows", tones),
            ("testWarmthTintAndColor", colors),
            ("testSharpness", sharpness),
            ("testSmoothNoiseKeepsEdges", smoothing),
            ("testVignette", vignette),
            ("testEveryFilter", filters),
            ("testStrength", strength),
            ("testSeeThroughAndWideColorAreKept", kept),
            ("testTheSmallVersionIsWhatThePictureBecomes", preview),
            ("testMovingASliderAgainStartsFromTheUntouchedPicture", again),
            ("testLightGoesOnAfterACrop", goingOn),
            ("testStraightenedSizes", sizes),
            ("testStraighteningMovesThePicture", straightened),
            ("testTilting", tilted),
            ("testNoEmptyCorners", emptyCorners),
            ("testTheStraightenSlider", slider),
            ("testMarksStayOnAStraightenedPicture", marks),
            ("testMarksDoNotGrowWithEveryMove", marksAgain),
            ("testTheStandInBringsItsMarks", standIn),
            ("testStartOverIsOneStep", startOver),
        ]
        for (name, body) in cases { suite.run("LuskoEditFileSliderTests.\(name)") { body(suite) } }
        return cases.count
    }

    // MARK: Light and colour

    private static func light(_ change: (inout LuskoEditFileLight) -> Void) -> LuskoEditFileLight {
        var light = LuskoEditFileLight()
        change(&light)
        return light
    }

    /// One colour, 0 to 255, after `light`.
    private static func after(_ light: LuskoEditFileLight, _ red: Int, _ green: Int, _ blue: Int) -> [Int] {
        let plain = Fixtures.picture(24, 24) {
            $0.setFillColor(CGColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1))
            $0.fill(CGRect(x: 0, y: 0, width: 24, height: 24))
        }
        return LuskoEditFilePicture.lit(plain, light).map { Array(Pixels($0)[12, 12].prefix(3)) } ?? []
    }

    private static func near(_ a: [Int], _ b: [Int], _ most: Int = 1) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) <= most }
    }

    private static func tones(_ s: TestSuite) {
        // Shadows add 1.4·x·(1-x)² (1 when darkening), highlights 1·x²·(1-x) (1.4 when darkening): 51 is 20%, 204 is 80%.
        let expected: [(String, LuskoEditFileLight, dark: Int, bright: Int)] = [
            ("lighter shadows", light { $0.shadows = 1 }, 97, 215), ("darker shadows", light { $0.shadows = -1 }, 18, 196),
            ("lighter highlights", light { $0.highlights = 1 }, 59, 237), ("darker highlights", light { $0.highlights = -1 }, 40, 158),
        ]
        for (name, light, dark, bright) in expected {
            let got = [after(light, 51, 51, 51), after(light, 204, 204, 204)].map { $0.first ?? -1 }
            s.expect(near(got, [dark, bright]), "\(name): \(got), expected \([dark, bright])")
            s.expect(after(light, 0, 0, 0) == [0, 0, 0] && after(light, 255, 255, 255) == [255, 255, 255], "\(name) leave black and white")
        }
        // Both ends at once are the steepest the curve gets; no tone may overtake a brighter one.
        for (shadows, highlights) in [(1.0, -1.0), (-1, 1), (1, 1), (-1, -1)] {
            let steps = stride(from: 0, through: 255, by: 15).map { level in
                after(light { ($0.shadows, $0.highlights) = (shadows, highlights) }, level, level, level).first ?? -1
            }
            s.expect(steps == steps.sorted() && steps.last == 255, "tones keep their order at \(shadows), \(highlights): \(steps)")
        }
    }

    private static func colors(_ s: TestSuite) {
        s.expect(near(after(light { $0.warmth = 1 }, 128, 128, 128), [148, 131, 97]), "warm: \(after(light { $0.warmth = 1 }, 128, 128, 128))")
        s.expect(near(after(light { $0.warmth = -1 }, 128, 128, 128), [108, 125, 159]), "cold: \(after(light { $0.warmth = -1 }, 128, 128, 128))")
        s.expect(near(after(light { $0.tint = 1 }, 128, 128, 128), [134, 113, 134]), "pink: \(after(light { $0.tint = 1 }, 128, 128, 128))")
        s.expect(near(after(light { $0.tint = -1 }, 128, 128, 128), [122, 143, 122]), "green: \(after(light { $0.tint = -1 }, 128, 128, 128))")
        // The eye's balance: 0.2126 · 200 + 0.7152 · 100 + 0.0722 · 50 is 118.
        s.expect(near(after(light { $0.color = -1 }, 200, 100, 50), [118, 118, 118], 2), "no color is grey: \(after(light { $0.color = -1 }, 200, 100, 50))")
        let more = after(light { $0.color = 1 }, 160, 120, 100)
        s.expect(near(more, [190, 114, 76], 4), "more color moves the channels apart: \(more)")
        s.expect(near(after(light { $0.color = 1 }, 90, 90, 90), [90, 90, 90]), "and leaves grey alone")
    }

    /// Dark on the left half, bright on the right.
    private static func edge(_ dark: CGFloat, _ bright: CGFloat, _ width: Int = 200, _ height: Int = 60) -> CGImage {
        Fixtures.picture(width, height) { context in
            for (x, level) in [(0, dark), (width / 2, bright)] {
                context.setFillColor(CGColor(srgbRed: level, green: level, blue: level, alpha: 1))
                context.fill(CGRect(x: x, y: 0, width: width / 2, height: height))
            }
        }
    }

    private static func sharpness(_ s: TestSuite) {
        guard let sharp = LuskoEditFilePicture.lit(edge(0.4, 0.6), light { $0.sharpness = 1 }).map(Pixels.init) else { return s.expect(false, "it sharpens") }
        s.expect(sharp[99, 30][0] <= 97 && sharp[100, 30][0] >= 158, "an edge is crisper: \(sharp[99, 30][0]) and \(sharp[100, 30][0])")
        s.expect(near([sharp[20, 30][0], sharp[180, 30][0]], [102, 153]), "a plain area stays: \(sharp[20, 30][0]) and \(sharp[180, 30][0])")
        s.expect(near([sharp[0, 0][0], sharp[199, 59][0]], [102, 153]), "so do the picture's own edges: \(sharp[0, 0][0]) and \(sharp[199, 59][0])")
    }

    /// Grey with grain of up to `spread` either way, the same every time.
    private static func grain(_ width: Int, _ height: Int, block: Int = 1, middle: Double = 0.5, spread: Double) -> CGImage {
        var state: UInt32 = 7
        return Fixtures.picture(width, height) { context in
            for y in stride(from: 0, to: height, by: block) { for x in stride(from: 0, to: width, by: block) {
                state = state &* 1_664_525 &+ 1_013_904_223
                let level = middle + (Double(state >> 16) / 65535 * 2 - 1) * spread
                context.setFillColor(CGColor(srgbRed: level, green: level, blue: level, alpha: 1))
                context.fill(CGRect(x: x, y: y, width: block, height: block))
            } }
        }
    }

    /// How far the pixels in the middle are from their average.
    private static func roughness(_ image: CGImage) -> Double {
        let pixels = Pixels(image)
        let values = (10..<image.height - 10).flatMap { y in (10..<image.width - 10).map { Double(pixels[$0, y][0]) } }
        let average = values.reduce(0, +) / Double(values.count)
        return (values.map { ($0 - average) * ($0 - average) }.reduce(0, +) / Double(values.count)).squareRoot()
    }

    private static func smoothing(_ s: TestSuite) {
        let noisy = grain(80, 80, spread: 0.06)
        let levels = [0.5, 1].compactMap { amount in LuskoEditFilePicture.lit(noisy, light { $0.smoothing = amount }).map(roughness) }
        let before = roughness(noisy)
        s.expect(before > 8 && before < 9.5, "grain to begin with: \(before)")
        s.expect(levels.count == 2 && levels[0] < before * 0.6 && levels[1] < before * 0.35 && levels[1] < levels[0], "it goes: \(before), \(levels)")
        guard let edge = LuskoEditFilePicture.lit(edge(0.2, 0.8), light { $0.smoothing = 1 }).map(Pixels.init) else { return s.expect(false, "it smooths") }
        s.expect(near([edge[98, 30][0], edge[101, 30][0]], [51, 204], 6), "an edge stays: \(edge[98, 30][0]) and \(edge[101, 30][0])")
    }

    private static func vignette(_ s: TestSuite) {
        let start = Fixtures.grey(0.8, 300, 100)
        guard let full = LuskoEditFilePicture.lit(start, light { $0.vignette = 1 }).map(Pixels.init),
              let half = LuskoEditFilePicture.lit(start, light { $0.vignette = 0.5 }).map(Pixels.init) else { return s.expect(false, "it darkens") }
        s.expect(full[150, 50][0] == 204, "the middle stays: \(full[150, 50][0])")
        let corners = [(0, 0), (299, 0), (0, 99), (299, 99)].map { full[$0.0, $0.1][0] }
        s.expect(corners.allSatisfy { abs($0 - corners[0]) <= 2 } && corners[0] < 50, "all four corners are dark alike: \(corners)")
        s.expect(half[0, 0][0] > corners[0] + 40 && half[0, 0][0] < 160, "half of it is less: \(half[0, 0][0])")
        // The same share of the way out, across and down.
        s.expect(abs(full[285, 50][0] - full[150, 95][0]) <= 3, "in the picture's own shape: \(full[285, 50][0]) and \(full[150, 95][0])")
    }

    // MARK: Filters

    private static func filters(_ s: TestSuite) {
        /// A warm mid tone, a dark one and a bright one: enough to tell every look from every other.
        func three(_ look: LuskoEditFileLook) -> [[Int]] {
            [after(LuskoEditFileLight().with(look), 180, 120, 90), after(LuskoEditFileLight().with(look), 40, 40, 40),
             after(LuskoEditFileLight().with(look), 220, 220, 220)]
        }
        let all = LuskoEditFileLook.allCases.map { (look: $0, colors: three($0)) }
        s.expect(all.count == 9 && Set(all.map { "\($0.colors)" }).count == 9, "nine looks, no two alike")
        func colors(_ look: LuskoEditFileLook) -> [[Int]] { all.first { $0.look == look }?.colors ?? [] }
        func spread(_ color: [Int]) -> Int { (color.max() ?? 0) - (color.min() ?? 0) }
        s.expect(colors(.none) == [[180, 120, 90], [40, 40, 40], [220, 220, 220]], "none is the picture")
        s.expect(spread(colors(.vivid)[0]) >= 105, "vivid has more color than 90: \(colors(.vivid)[0])")
        s.expect(colors(.warm)[2][0] > colors(.warm)[2][2] + 20, "warm turns white to amber: \(colors(.warm)[2])")
        s.expect(colors(.cool)[1][2] > colors(.cool)[1][0] + 5 && colors(.cool)[2][2] > colors(.cool)[2][0] + 5, "cool turns it to blue: \(colors(.cool))")
        s.expect(colors(.faded)[1].allSatisfy { $0 > 58 } && spread(colors(.faded)[0]) < 70, "faded lifts the dark and calms the color: \(colors(.faded))")
        // 0.38 · 180 + 0.52 · 120 + 0.10 · 90.
        s.expect(near(colors(.mono)[0], [140, 140, 140]) && near(colors(.mono)[1], [40, 40, 40]), "black and white: \(colors(.mono))")
        s.expect(colors(.boldMono).allSatisfy { spread($0) <= 1 } && colors(.boldMono)[1][0] < 28 && colors(.boldMono)[2][0] > 232,
                 "its bold one has a deeper dark and a brighter bright: \(colors(.boldMono))")
        s.expect(colors(.sepia).allSatisfy { $0[0] > $0[1] && $0[1] > $0[2] }, "sepia is brown throughout: \(colors(.sepia))")
        s.expect(colors(.film)[1][2] > colors(.film)[1][0] && colors(.film)[2][0] > colors(.film)[2][2] + 10, "film is cold in the dark and warm in the bright: \(colors(.film))")
    }

    private static func strength(_ s: TestSuite) {
        var half = LuskoEditFileLight().with(.mono)
        s.expect(half.lookStrength == 1, "a filter starts at full strength")
        half.lookStrength = 0.5
        // Halfway from 180, 120, 90 to its grey, 140.
        s.expect(near(after(half, 180, 120, 90), [160, 130, 115]), "half of it: \(after(half, 180, 120, 90))")
        half.lookStrength = 0
        s.expect(half.isNeutral && !LuskoEditFileLight().with(.mono).isNeutral && after(half, 180, 120, 90) == [180, 120, 90], "none of it is the picture")
        // Sliders come first and the filter takes what they made: 128 brightened by half is 159.
        var both = LuskoEditFileLight(brightness: 0.5).with(.mono)
        s.expect(near(after(both, 128, 128, 128), [159, 159, 159]), "with a slider: \(after(both, 128, 128, 128))")
        both = both.withNeutralSliders
        s.expect(both == LuskoEditFileLight().with(.mono), "sliders back to normal leave the filter")
    }

    // MARK: What must not change

    /// Every slider and a filter.
    private static let everything = light {
        ($0.brightness, $0.contrast, $0.highlights, $0.shadows, $0.warmth) = (0.2, 0.2, -0.3, 0.3, 0.3)
        ($0.tint, $0.color, $0.sharpness, $0.smoothing, $0.vignette) = (0.1, 0.3, 0.5, 0.3, 0.3)
        ($0.look, $0.lookStrength) = (.film, 0.6)
    }

    private static func kept(_ s: TestSuite) {
        // Clear, half red and solid blue thirds.
        let clear = Fixtures.picture(90, 30, alpha: true) {
            $0.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 0.5))
            $0.fill(CGRect(x: 30, y: 0, width: 30, height: 30))
            $0.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
            $0.fill(CGRect(x: 60, y: 0, width: 30, height: 30))
        }
        guard let lit = LuskoEditFilePicture.lit(clear, everything), let turned = LuskoEditFilePicture.leaned(clear, .init(degrees: 2)),
              let tilted = LuskoEditFilePicture.leaned(clear, .init(upDown: 0.1)) else { return s.expect(false, "it draws") }
        for (name, image) in [("light", lit), ("straightening", turned), ("tilting", tilted)] {
            let pixels = Pixels(image), y = image.height / 2, w = image.width
            let alphas = [w / 6, w / 2, w * 5 / 6].map { pixels[$0, y][3] }
            s.expect(near(alphas, [0, 128, 255], 2), "\(name) leaves what is see-through: \(alphas)")
        }
        let warm = LuskoEditFilePicture.lit(clear, light { $0.warmth = -1 }).map { Pixels($0)[45, 15] }
        s.expect(near(warm ?? [], [107, 0, 0, 128], 2), "a see-through color is changed like a solid one: \(warm ?? [])")

        // The reddest red a Display P3 photo can hold is outside of sRGB, where it would come back duller.
        let space = CGColorSpace(name: CGColorSpace.displayP3)!
        let context = CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(colorSpace: space, components: [1, 0, 0, 1])!)
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        let wide = context.makeImage()!
        for (name, image) in [("light", LuskoEditFilePicture.lit(wide, light { $0.shadows = 0.5 })), ("straightening", LuskoEditFilePicture.leaned(wide, .init(degrees: 3))),
                              ("tilting", LuskoEditFilePicture.leaned(wide, .init(sideways: 0.3)))] {
            let middle = image.map { Array(Pixels($0, in: space)[$0.width / 2, $0.height / 2].prefix(3)) } ?? []
            s.expect(image?.colorSpace?.name == CGColorSpace.displayP3 && near(middle, [255, 0, 0]), "\(name) keeps a wide-color red: \(middle)")
            s.expect(image.map(LuskoEditFilePicture.hasAlpha) == false, "\(name) leaves a photo solid")
        }
        let dense = LuskoEditFilePicture.lit(wide, everything).flatMap { LuskoEditFilePicture.data($0, as: .jpeg, quality: 1, dpi: 300) }.flatMap(Fixtures.reopened)
        s.expect((dense?.properties["DPIWidth" as CFString] as? Double).map { abs($0 - 300) < 1 } == true, "the copy keeps its dpi")
    }

    /// The largest and the average difference between two pictures of one size, every seventh pixel.
    private static func difference(_ a: CGImage, _ b: CGImage) -> (most: Int, average: Double) {
        guard a.width == b.width, a.height == b.height else { return (255, 255) }
        let (first, second) = (Pixels(a), Pixels(b))
        var (most, sum, count) = (0, 0, 0)
        for y in stride(from: 0, to: a.height, by: 7) { for x in stride(from: 0, to: a.width, by: 7) {
            let step = abs(first[x, y][1] - second[x, y][1])
            (most, sum, count) = (max(most, step), sum + step, count + 1)
        } }
        return (most, Double(sum) / Double(max(count, 1)))
    }

    private static func preview(_ s: TestSuite) {
        // Twice the preview's size, with detail six pixels wide.
        let large = grain(3200, 480, block: 6, spread: 0.35)
        s.expect(LuskoEditFilePicture.detailUnit(of: large) == 2 && LuskoEditFilePicture.detailUnit(of: edge(0, 1)) == 1, "two of its pixels are one on screen")
        let recipe = LuskoEditFileRecipe(from: large), previewer = LuskoEditFilePreviewer()
        for (name, light) in [("sharpness", light { $0.sharpness = 1 }), ("smoothing", light { $0.smoothing = 1 }), ("everything", everything)] {
            let wanted = LuskoEditFileSettings(light: light)
            guard let shown = previewer.preview(recipe, wanted), let made = recipe.made(with: wanted)?.picture,
                  let wrong = LuskoEditFilePicture.lit(large, light, unit: 1) else { s.expect(false, "\(name) draws"); continue }
            s.expect(shown.width == 1600 && shown.height == 240, "\(name) is shown small")
            let right = difference(shown, LuskoEditFilePicture.preview(of: made)).average
            let same = difference(shown, LuskoEditFilePicture.preview(of: wrong)).average
            s.expect(right < 4 && right < same * 0.7, "\(name) looks the same on the full picture: \(right) apart, \(same) if it did not follow the size")
        }
        let leaned = LuskoEditFileSettings(lean: .init(degrees: 4, sideways: 0.3))
        guard let shown = previewer.preview(recipe, leaned), let made = recipe.made(with: leaned)?.picture else { return s.expect(false, "it straightens") }
        s.expect(abs(Double(made.width) / 2 - Double(shown.width)) <= 1 && abs(Double(made.height) / 2 - Double(shown.height)) <= 1,
                 "a straightened one has the same outline: \(shown.width) x \(shown.height), \(made.width) x \(made.height)")
    }

    // MARK: Going back to a slider

    private static func again(_ s: TestSuite) {
        let start = Fixtures.quarters(120, 90)
        var recipe = LuskoEditFileRecipe(from: start)
        // As it goes when somebody tries things out: every step from where the last one ended.
        for step in 1...6 {
            var wanted = LuskoEditFileSettings(light: everything, lean: .init(degrees: Double(step) * 5, upDown: 0.4))
            wanted.light.brightness = Double(step) / 6
            guard let next = recipe.made(with: wanted) else { return s.expect(false, "step \(step) draws") }
            recipe = next.recipe
        }
        s.expect(recipe.from === start && recipe.settings.lean.degrees == 30, "it still knows the untouched picture")
        let wanted = LuskoEditFileSettings(light: LuskoEditFileLight(brightness: 0.3).with(.sepia), lean: .init(degrees: -2))
        guard let late = recipe.made(with: wanted)?.picture, let fresh = LuskoEditFileRecipe(from: start).made(with: wanted)?.picture else {
            return s.expect(false, "it draws")
        }
        s.expect(late.width == fresh.width && difference(late, fresh).most == 0, "after six other edits it is what it would have been at once")
        s.expect(recipe.made(with: .init())?.picture === start, "everything back to normal is the very picture it started as")
    }

    private static func goingOn(_ s: TestSuite) {
        let start = grain(3200, 200, block: 10, spread: 0.3)
        guard let sharp = LuskoEditFileRecipe(from: start).made(with: .init(light: everything, lean: .init(degrees: 1)))?.recipe else { return s.expect(false, "it draws") }
        let area = CGRect(x: 100, y: 20, width: 300, height: 100)
        guard let cropped = sharp.after({ $0.cropping(to: area) }), let shown = cropped.picture() else { return s.expect(false, "it goes on after a crop") }
        s.expect(cropped.settings.light == everything && cropped.settings.lean.isNeutral && cropped.unit == 2, "the sliders stay, measured as before")
        s.expect(shown.width == 300 && shown.height == 100, "on what is left of the picture")
        s.expect(cropped.made(with: .init())?.picture === cropped.from && cropped.from.width == 300, "and go back to it without any light")
        s.expect(sharp.after(scale: 0.5) { LuskoEditFilePicture.resized($0, to: LuskoPixelSize(width: 100, height: 6)) }?.unit == 1, "half the size, half the reach")
        s.expect(LuskoEditFileRecipe(from: start).after { $0 } == nil, "a picture without light needs none of this")
    }

    // MARK: Straightening

    private static func sizes(_ s: TestSuite) {
        let landscape = CGSize(width: 800, height: 600)
        // 299 / (400 · sin 10° + 300 · cos 10°) of each side; a pixel is held back at the edge.
        let expected: [(LuskoEditFileLean, CGSize, Int, Int)] = [
            (.init(), landscape, 800, 600), (.init(degrees: 10), landscape, 655, 491), (.init(degrees: -10), landscape, 655, 491),
            (.init(degrees: 45), CGSize(width: 400, height: 400), 281, 281), (.init(upDown: 1), landscape, 582, 437), (.init(upDown: -1), landscape, 582, 437),
        ]
        for (lean, size, width, height) in expected {
            let left = LuskoEditFileLeaning(lean, of: size).size
            s.expect(left == LuskoPixelSize(width: width, height: height), "\(lean): \(left.width) x \(left.height), expected \(width) x \(height)")
        }
        let limits = LuskoEditFileLean(degrees: 90, upDown: .infinity, sideways: -4)
        s.expect(limits == LuskoEditFileLean(degrees: 45, upDown: 0, sideways: -1), "nothing past the ends")
    }

    /// Black with a white spot, 800 x 600.
    private static func spot(_ x: Int, _ y: Int) -> CGImage {
        Fixtures.picture(800, 600) {
            $0.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            $0.fill(CGRect(x: 0, y: 0, width: 800, height: 600))
            $0.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            $0.fill(CGRect(x: x - 5, y: 600 - y - 5, width: 10, height: 10))
        }
    }

    private static func straightened(_ s: TestSuite) {
        guard let right = LuskoEditFilePicture.leaned(spot(600, 300), .init(degrees: 10)).map(Pixels.init),
              let left = LuskoEditFilePicture.leaned(spot(600, 300), .init(degrees: -10)).map(Pixels.init) else { return s.expect(false, "it turns") }
        s.expect(right.width == 655 && right.height == 491, "trimmed: \(right.width) x \(right.height)")
        // 200 to the right of the middle goes 197 across and 35 down (or up), and the middle is now at 327.5, 245.5.
        s.expect(right[524, 280][0] > 240 && right[524, 211][0] < 15, "clockwise: \(right[524, 280][0]) and \(right[524, 211][0])")
        s.expect(left[524, 211][0] > 240 && left[524, 280][0] < 15, "and the other way: \(left[524, 211][0]) and \(left[524, 280][0])")
        s.expect(LuskoEditFilePicture.leaned(edge(0, 1), .init()).map { difference($0, edge(0, 1)).most } == 0, "0 degrees is the picture")
    }

    private static func tilted(_ s: TestSuite) {
        // The far edge of a building is brought nearer: what was 150 above the middle is 138 above it, 150 below is 118.
        guard let above = LuskoEditFilePicture.leaned(spot(400, 150), .init(upDown: 1)).map(Pixels.init),
              let below = LuskoEditFilePicture.leaned(spot(400, 450), .init(upDown: 1)).map(Pixels.init),
              let flipped = LuskoEditFilePicture.leaned(spot(400, 150), .init(upDown: -1)).map(Pixels.init) else { return s.expect(false, "it tilts") }
        s.expect(above[291, 80][0] > 240 && below[291, 336][0] > 240, "up and down: \(above[291, 80][0]) and \(below[291, 336][0])")
        s.expect(flipped[291, 101][0] > 240, "the other way: \(flipped[291, 101][0])")
        // Two uprights that lean together, as in a picture taken from below, stand further apart at the top afterwards.
        let leaning = LuskoEditFileLeaning(.init(upDown: 0.5), of: CGSize(width: 800, height: 600))
        let top = leaning.point(CGPoint(x: 500, y: 100)).x - leaning.point(CGPoint(x: 300, y: 100)).x
        let bottom = leaning.point(CGPoint(x: 500, y: 500)).x - leaning.point(CGPoint(x: 300, y: 500)).x
        s.expect(abs(top - 211.7) < 0.2 && abs(bottom - 189.5) < 0.2, "the top grows: \(top) and \(bottom)")
        // Sideways, on the right: 200 · cos 32° / (1 - 0.2 · sin 32°) is 190.
        let across = LuskoEditFileLeaning(.init(sideways: 1), of: CGSize(width: 800, height: 600))
        let moved = across.point(CGPoint(x: 600, y: 300)).x - across.point(CGPoint(x: 400, y: 300)).x
        s.expect(abs(moved - 189.7) < 0.2, "sideways: \(moved)")
    }

    private static func emptyCorners(_ s: TestSuite) {
        let leans: [LuskoEditFileLean] = [.init(degrees: 0.2), .init(degrees: 3.3), .init(degrees: -17), .init(degrees: 45), .init(upDown: 1), .init(sideways: -0.7),
                                          .init(degrees: 12, upDown: 0.6, sideways: -0.8), .init(degrees: -45, upDown: -1, sideways: 1)]
        for (width, height, alpha) in [(300, 200, false), (120, 260, true)] {
            let white = Fixtures.picture(width, height, alpha: alpha) {
                $0.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
                $0.fill(CGRect(x: 0, y: 0, width: width, height: height))
            }
            for lean in leans {
                guard let image = LuskoEditFilePicture.leaned(white, lean) else { s.expect(false, "\(lean) draws"); continue }
                let pixels = Pixels(image), (right, bottom) = (image.width - 1, image.height - 1)
                let rim = (0...right).flatMap { [pixels[$0, 0], pixels[$0, bottom]] } + (0...bottom).flatMap { [pixels[0, $0], pixels[right, $0]] }
                let worst = rim.map { min($0[0], $0[3]) }.min() ?? 0
                s.expect(worst >= 252, "no empty corner at \(lean) on \(width) x \(height): \(worst)")
                s.expect(abs(Double(image.width) / Double(image.height) - Double(width) / Double(height)) < 0.04, "and its shape is kept")
            }
        }
    }

    private static func slider(_ s: TestSuite) {
        let places = [-1, -0.5, 0, 0.04, 0.05, 0.5, 1].map(LuskoEditFileLean.degrees(at:))
        s.expect(places == [-45, -12.9, 0, 0, 0.2, 12.9, 45], "slow in the middle, and it finds 0: \(places)")
        let lost = (-450...450).map { Double($0) / 10 }.filter { abs($0) != 0.1 && LuskoEditFileLean.degrees(at: LuskoEditFileLean.position(of: $0)) != $0 }
        s.expect(lost.isEmpty, "the slider stands where its number says: \(lost)")
        let en = LuskoEditFileStrings.english, de = LuskoEditFileStrings(language: .de)
        s.expect([3.5, -12, 0].map(en.degrees) == ["+3.5°", "−12.0°", "0.0°"] && de.degrees(3.5) == "+3,5°", "as people write it")
    }

    // MARK: Marks on a straightened picture

    private static func about(_ a: CGPoint?, _ x: CGFloat, _ y: CGFloat, _ most: CGFloat = 0.02) -> Bool {
        a.map { abs($0.x - x) <= most && abs($0.y - y) <= most } == true
    }

    private static func marks(_ s: TestSuite) {
        let picture = spot(600, 300)
        let arrow = Mark(tool: .arrow, points: [CGPoint(x: 600, y: 300), CGPoint(x: 400, y: 60)])
        let circle = Mark(tool: .ellipse, rect: CGRect(x: 350, y: 250, width: 100, height: 100))
        let words = Mark(tool: .text, rect: CGRect(x: 560, y: 280, width: 80, height: 40), text: "Here")
        let blur = Mark(tool: .pixelate, rect: CGRect(x: 550, y: 280, width: 100, height: 40))
        let recipe = LuskoEditFileRecipe(from: picture)
        let moved = recipe.marks([arrow, circle, words, blur], at: .init(degrees: 10)).moved
        // The same two spots `straightened` finds in the pixels.
        s.expect(about(moved[0].points.first, 524.46, 280.23) && about(moved[0].points.last, 369.18, 9.15), "an arrow points at the same spot: \(moved[0].points)")
        s.expect(abs(moved[1].rect.width - 100) < 1 && abs(moved[1].rect.height - 100) < 1 && about(CGPoint(x: moved[1].rect.midX, y: moved[1].rect.midY), 327.5, 245.5),
                 "a circle stays one: \(moved[1].rect)")
        s.expect(moved[2].rect.size == words.rect.size && about(CGPoint(x: moved[2].rect.midX, y: moved[2].rect.midY), 524.46, 280.23), "words stay upright: \(moved[2].rect)")
        // 100 x 40 leaned by 10 degrees takes 105.4 x 56.8.
        s.expect(abs(moved[3].rect.width - 105.4) < 0.1 && abs(moved[3].rect.height - 56.8) < 0.1, "a blur covers all it did: \(moved[3].rect)")
        s.expect(moved[3].renderReferenceSize == CGSize(width: 800, height: 600), "as strongly as before")
        s.expect(recipe.marks([arrow], at: .init(upDown: 1)).moved[0].points.last.map { abs($0.x - 291) < 0.01 && $0.y < 0 } == true, "one that is trimmed away leaves the picture")
    }

    private static func marksAgain(_ s: TestSuite) {
        let recipe = LuskoEditFileRecipe(from: spot(600, 300))
        let start = [Mark(tool: .rect, rect: CGRect(x: 350, y: 270, width: 100, height: 60)), Mark(tool: .line, points: [CGPoint(x: 300, y: 300), CGPoint(x: 500, y: 320)])]
        /// Leans the picture and its marks as the editor does, once for each.
        func lean(_ recipe: LuskoEditFileRecipe, _ marks: [Mark], _ degrees: [Double]) -> (LuskoEditFileRecipe, [Mark]) {
            degrees.reduce((recipe, marks)) { state, step in
                let (moved, placed) = state.0.marks(state.1, at: .init(degrees: step))
                guard var next = state.0.made(with: .init(lean: .init(degrees: step)))?.recipe else { return state }
                next.marks = placed
                return (next, moved)
            }
        }
        let once = lean(recipe, start, [10]).1, often = lean(recipe, start, [3, -20, 7, 30, 10])
        s.expect(once == often.1, "five moves of the slider are the last one: \(once[0].rect) and \(often.1[0].rect)")
        s.expect(lean(often.0, often.1, [0]).1 == start, "and back at 0 every mark is as it was drawn")
        // Moved by hand while the picture leans, it goes on from there.
        var dragged = often.1
        dragged[1].points = [CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 100)]
        let after = lean(often.0, dragged, [25, 10]).1
        s.expect(about(after[1].points.first, 100, 100) && about(after[1].points.last, 200, 100) && after[0] == once[0], "one that was moved starts from its new place: \(after[1].points)")
    }

    private static func standIn(_ s: TestSuite) {
        let small = Fixtures.quarters(400, 200)
        let arrow = Mark(tool: .arrow, points: [CGPoint(x: 100, y: 50), CGPoint(x: 300, y: 80)])
        let blur = Mark(tool: .pixelate, rect: CGRect(x: 100, y: 50, width: 200, height: 100), blurLevel: 4)
        let shown = LuskoEditFileStandIn(small, marks: [arrow, blur], scale: 2, onWidth: 800, crop: .fineGrid)
        s.expect(shown.scale == 1 && shown.marks[0].points == [CGPoint(x: 50, y: 25), CGPoint(x: 150, y: 40)], "marks are as large as the picture is: \(shown.scale)")
        s.expect(shown.blurs.mosaics.keys.sorted() == [4] || shown.blurs.softBlurs.keys.sorted() == [4], "and what is hidden stays hidden")
        // On a straightened picture a blur is measured against the whole one. White stripes under it have to end up grey: black
        // would be the cover for a blur that could not be drawn, and stripes one that was not.
        let stripes = Fixtures.picture(400, 200) { context in
            context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            for x in stride(from: 0, to: 400, by: 8) { context.fill(CGRect(x: x, y: 0, width: 4, height: 200)) }
        }
        for style in [ScreenshotSupport.BlurStyleID.pixelate, .blur] {
            var measured = blur
            (measured.renderReferenceSize, measured.blurStyle) = (CGSize(width: 800, height: 400), style)
            let hiding = LuskoEditFileStandIn(stripes, marks: [measured], onWidth: 800, crop: .fineGrid)
            let drawn = Fixtures.picture(400, 200) {
                $0.draw(stripes, in: CGRect(x: 0, y: 0, width: 400, height: 200))
                $0.translateBy(x: 0, y: 200)
                $0.scaleBy(x: 1, y: -1)
                ScreenshotRenderer.drawAnnotations(hiding.marks, in: $0, blurSources: hiding.blurs, imageSize: hiding.size, scale: hiding.scale,
                                                   annotationShadowsEnabled: false)
            }
            let pixels = Pixels(drawn), row = (60..<140).map { pixels[$0, 50][0] }
            s.expect(row.allSatisfy { $0 > 50 && $0 < 205 }, "\(style) hides it in grey: \(row.min()!) to \(row.max()!)")
        }
        let bare = LuskoEditFileStandIn(small, crop: .hidden)
        s.expect(bare.marks.isEmpty && bare.scale == 1 && bare.blurs.mosaics.isEmpty && bare.size == CGSize(width: 400, height: 200), "the original comes without any")
    }

    /// The editor's own undo, taken from its source as `ScreenshotCanvasModelTests` does.
    private static func startOver(_ s: TestSuite) {
        let start = Fixtures.quarters(800, 400)
        let host = ScreenshotCanvasModelTests.Host(image: start)
        host.luskoIsFile = true
        let line = Mark(tool: .line, points: [CGPoint(x: 10, y: 20), CGPoint(x: 30, y: 40)])
        for degrees in [2.0, 5] {
            guard let picture = LuskoEditFilePicture.leaned(start, .init(degrees: degrees)) else { return s.expect(false, "it draws") }
            host.luskoReplace(with: picture, annotations: [line], scale: 2)
        }
        let edited = host.baseImage
        host.luskoReplace(with: start, annotations: [], scale: 1)
        s.expect(host.baseImage === start && host.annotations.isEmpty && host.scale == 1 && host.undoStack.count == 3, "back to the picture as opened, one step")
        host.undo()
        s.expect(host.baseImage === edited && host.annotations == [line] && host.scale == 2, "which one undo takes back")
    }
}
