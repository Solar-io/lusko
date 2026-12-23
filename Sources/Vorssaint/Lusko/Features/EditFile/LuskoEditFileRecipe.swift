// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// How a picture came out of Edit File's sliders and its new background: the untouched picture they started on, and where each
// of them stands. A slider moved again, or another background, works from there, so nothing is ever put on top of itself.
// Erasing changes what they start on, so nothing erased comes back with the next slider. TEST-LINKED; nothing here is on screen.

import CoreGraphics
import Foundation

/// Where every slider stands: light, colour, filter, straighten and tilt, and what is behind the subject.
struct LuskoEditFileSettings: Equatable, Sendable {
    var light = LuskoEditFileLight()
    var lean = LuskoEditFileLean()
    var background = LuskoEditFileBackground.kept

    var isNeutral: Bool { light.isNeutral && lean.isNeutral && background == .kept }
}

/// A mark's place as it was drawn and how the picture leaned at that moment. Every later place is worked out from this one:
/// a box around something slanted has to grow, and must not grow again with each move of the slider.
struct LuskoEditFilePlacedMark: Equatable {
    typealias Mark = ScreenshotSupport.Annotation

    struct Place: Equatable {
        var rect: CGRect
        var points: [CGPoint]
        /// What a blur's strength is measured against (`renderReferenceSize`).
        var reference: CGSize?

        init(_ mark: Mark) { (rect, points, reference) = (mark.rect, mark.points, mark.renderReferenceSize) }
    }

    let drawn: Place
    let lean: LuskoEditFileLean
    /// Where it was put, to tell whether somebody has moved it since.
    let now: Place
}

struct LuskoEditFileRecipe {
    /// Touched by none of the sliders, with its own background.
    let from: CGImage
    /// `from` without its background, once somebody has asked for another. Finding it takes a while, so it is kept.
    let subject: CGImage?
    var settings = LuskoEditFileSettings()
    /// `from` straightened, before light and colour.
    let straight: CGImage
    /// `subject` straightened the same way.
    let straightSubject: CGImage?
    /// Pixels of `from` per pixel of its preview (`LuskoEditFilePicture.detailUnit`). It stays with the picture when a crop
    /// makes it smaller, so what was sharpened looks no different.
    let unit: Double
    /// The longest side a blurred background is measured on. It stays through a crop too.
    let span: Double
    var marks: [UUID: LuskoEditFilePlacedMark] = [:]

    init(from: CGImage) {
        self.init(from: from, subject: nil, settings: LuskoEditFileSettings(), straight: from, straightSubject: nil,
                  unit: LuskoEditFilePicture.detailUnit(of: from), span: Double(max(from.width, from.height)))
    }

    private init(from: CGImage, subject: CGImage?, settings: LuskoEditFileSettings, straight: CGImage, straightSubject: CGImage?,
                 unit: Double, span: Double, marks: [UUID: LuskoEditFilePlacedMark] = [:]) {
        (self.from, self.subject, self.settings, self.straight, self.straightSubject) = (from, subject, settings, straight, straightSubject)
        (self.unit, self.span, self.marks) = (unit, span, marks)
    }

    /// Every picture kept to go on from here, for the memory undo may take.
    var layers: [CGImage] {
        var backdrop: CGImage?
        if case .picture(let chosen) = settings.background { backdrop = chosen.image }
        return [from, straight] + [subject, straightSubject, backdrop].compactMap { $0 }
    }

    // MARK: Moving the sliders

    /// The picture with the sliders at `wanted`, and how to go on from it. Nil when it cannot be drawn, and when it needs the
    /// subject (`findingSubject`) and has none.
    func made(with wanted: LuskoEditFileSettings) -> (picture: CGImage, recipe: LuskoEditFileRecipe)? {
        var (straight, straightSubject) = (straight, straightSubject)
        if wanted.lean != settings.lean {
            guard let leaned = LuskoEditFilePicture.leaned(from, wanted.lean) else { return nil }
            straight = leaned
            straightSubject = subject.flatMap { LuskoEditFilePicture.leaned($0, wanted.lean) }
        }
        let next = LuskoEditFileRecipe(from: from, subject: subject, settings: wanted, straight: straight,
                                       straightSubject: straightSubject, unit: unit, span: span, marks: marks)
        return next.picture().map { ($0, next) }
    }

    /// The picture this recipe describes, drawn again.
    func picture() -> CGImage? { composed().flatMap { LuskoEditFilePicture.lit($0, settings.light, unit: unit) } }

    /// The straightened picture in front of its new background, before light and colour.
    func composed() -> CGImage? {
        guard settings.background != .kept else { return straight }
        return straightSubject.flatMap { LuskoEditFilePicture.composed(straight, subject: $0, settings.background, span: span) }
    }

    /// The same recipe, ready for `background`. The subject is looked for once, in the untouched picture. A picture that came
    /// without a background is its own subject, and has none to remove or blur.
    func ready(for background: LuskoEditFileBackground) -> Result<LuskoEditFileRecipe, LuskoEditFilePicture.CutoutError> {
        guard background != .kept else { return .success(self) }
        let isCutOut = LuskoEditFilePicture.isCutOut(from)
        switch background {
        case .removed where isCutOut, .blurred where isCutOut: return .failure(.alreadyClear)
        default: break
        }
        guard straightSubject == nil else { return .success(self) }
        return (isCutOut ? .success(from) : LuskoEditFilePicture.withoutBackground(from)).flatMap { subject in
            guard let next = with(subject: subject) else { return .failure(.failed) }
            return .success(next)
        }
    }

    /// The recipe with `subject` cut out of `from`.
    func with(subject: CGImage) -> LuskoEditFileRecipe? {
        guard let leaned = settings.lean.isNeutral ? subject : LuskoEditFilePicture.leaned(subject, settings.lean) else { return nil }
        return LuskoEditFileRecipe(from: from, subject: subject, settings: settings, straight: straight, straightSubject: leaned,
                                   unit: unit, span: span, marks: marks)
    }

    /// Where `marks` go when the picture is leaned to `wanted`. `now` is where they are on the picture as it leans at present.
    func marks(_ marks: [ScreenshotSupport.Annotation], at wanted: LuskoEditFileLean)
        -> (moved: [ScreenshotSupport.Annotation], placed: [UUID: LuskoEditFilePlacedMark]) {
        let whole = CGSize(width: from.width, height: from.height)
        var placed: [UUID: LuskoEditFilePlacedMark] = [:]
        let moved = marks.map { mark in
            let here = LuskoEditFilePlacedMark.Place(mark)
            let known = self.marks[mark.id].flatMap { $0.now == here ? $0 : nil }
            let (drawn, lean) = known.map { ($0.drawn, $0.lean) } ?? (here, settings.lean)
            var next = mark
            (next.rect, next.points, next.renderReferenceSize) = (drawn.rect, drawn.points, drawn.reference)
            next = LuskoEditFileMarks.mark(next, from: LuskoEditFileLeaning(lean, of: whole), to: LuskoEditFileLeaning(wanted, of: whole))
            placed[mark.id] = LuskoEditFilePlacedMark(drawn: drawn, lean: lean, now: .init(next))
            return next
        }
        return (moved, placed)
    }

    // MARK: Edits that keep the light and the background

    private enum Layer { case picture, subject, backdrop }

    /// The recipe of the same picture after an edit that only moves pixels about: turned, cropped or resized. `edit` is made
    /// to the straightened picture without its light and in front of its own background, so both can still be changed on what
    /// is left. Nil when neither is.
    func after(scale: Double = 1, _ edit: (CGImage) -> CGImage?) -> LuskoEditFileRecipe? {
        settings.light.isNeutral && settings.background == .kept ? nil : edited(scale: scale) { image, _ in edit(image) }
    }

    /// The recipe after `edit` to each picture it is made of. A picture behind the subject is edited as large as it is seen.
    private func edited(scale: Double = 1, _ edit: (CGImage, Layer) -> CGImage?) -> LuskoEditFileRecipe? {
        guard let from = edit(straight, .picture) else { return nil }
        var (subject, background) = (straightSubject, settings.background)
        if let old = straightSubject {
            subject = edit(old, .subject)
            guard subject != nil else { return nil }
        }
        if case .picture(let backdrop) = background {
            guard let seen = LuskoEditFilePicture.filled(with: backdrop.image, like: straight), let new = edit(seen, .backdrop) else { return nil }
            background = new === seen ? background : .picture(LuskoEditFileBackdrop(new))
        }
        return LuskoEditFileRecipe(from: from, subject: subject, settings: LuskoEditFileSettings(light: settings.light, background: background),
                                   straight: from, straightSubject: subject, unit: unit * scale, span: span * scale)
    }

    /// The recipe with what `mask` covers filled from its surroundings. Whichever is seen there is filled for itself, the subject
    /// or what is behind it, so the edge between them stays as it is. Nil when cancelled or impossible.
    func erased(_ mask: LuskoEditFileMask, isCancelled: () -> Bool = { false }) -> LuskoEditFileRecipe? {
        let share = straightSubject.map { LuskoEditFilePicture.share(of: $0, under: mask) } ?? 0
        return edited { image, layer in
            switch layer {
            case .subject where share < 0.02, .backdrop where share > 0.5: return image
            default: return LuskoEditFileRetouch.erase(image, mask: mask, isCancelled: isCancelled)
            }
        }
    }

    /// The recipe with red eyes corrected. Nil when there are none.
    func withoutRedEyes() -> LuskoEditFileRecipe? {
        guard let corrected = LuskoEditFileRetouch.redEye(straight) else { return nil }
        return edited { image, layer in
            switch layer {
            case .picture: return corrected
            case .subject: return LuskoEditFilePicture.taking(changesFrom: straight, to: corrected, into: image)
            case .backdrop: return image
            }
        }
    }
}

/// How every picture still within reach of undo came about.
struct LuskoEditFileRecipes {
    private var known: [ObjectIdentifier: LuskoEditFileRecipe] = [:]

    /// A picture no slider has touched is where they start.
    subscript(picture: CGImage) -> LuskoEditFileRecipe {
        get { known[ObjectIdentifier(picture)] ?? LuskoEditFileRecipe(from: picture) }
        set { known[ObjectIdentifier(picture)] = newValue }
    }

    /// `picture` and every other picture kept for it.
    func held(for picture: CGImage) -> [CGImage] { [picture] + (known[ObjectIdentifier(picture)]?.layers ?? []) }

    mutating func keep(only living: [CGImage]) {
        let living = Set(living.map(ObjectIdentifier.init))
        known = known.filter { living.contains($0.key) }
    }
}

/// Draws the small version shown while a slider moves. It keeps what it can use again for the next step, so it belongs to one
/// queue at a time.
final class LuskoEditFilePreviewer {
    /// One picture small, and leaned as it was last wanted.
    private final class Layer {
        private(set) var small: (of: CGImage, image: CGImage)?
        private var straight: (of: CGImage, lean: LuskoEditFileLean, image: CGImage)?

        func image(of picture: CGImage, _ lean: LuskoEditFileLean) -> CGImage? {
            if small?.of !== picture { small = (picture, LuskoEditFilePicture.preview(of: picture)) }
            guard let small else { return nil }
            if straight?.of !== small.image || straight?.lean != lean {
                straight = LuskoEditFilePicture.leaned(small.image, lean).map { (small.image, lean, $0) }
            }
            return straight?.image
        }
    }

    private let (picture, subject) = (Layer(), Layer())
    private var composed: (of: CGImage, subject: CGImage, background: LuskoEditFileBackground, image: CGImage)?

    /// Nil also while the subject a new background needs has not been found.
    func preview(_ recipe: LuskoEditFileRecipe, _ wanted: LuskoEditFileSettings) -> CGImage? {
        guard var image = picture.image(of: recipe.from, wanted.lean), let small = picture.small?.image else { return nil }
        let factor = Double(max(small.width, small.height)) / Double(max(recipe.from.width, recipe.from.height))
        if wanted.background != .kept {
            guard let front = recipe.subject.flatMap({ subject.image(of: $0, wanted.lean) }) else { return nil }
            if composed?.of !== image || composed?.subject !== front || composed?.background != wanted.background {
                composed = LuskoEditFilePicture.composed(image, subject: front, wanted.background, span: recipe.span * factor)
                    .map { (image, front, wanted.background, $0) }
            }
            guard let composed else { return nil }
            image = composed.image
        }
        return LuskoEditFilePicture.lit(image, wanted.light, unit: recipe.unit * factor)
    }

    /// The straightened picture under every filter, small, with the sliders where they are.
    static func thumbnails(_ recipe: LuskoEditFileRecipe, side: Int) -> [LuskoEditFileLook: CGImage] {
        var small = LuskoEditFilePicture.preview(of: recipe.straight, longestSide: side)
        let factor = Double(max(small.width, small.height)) / Double(max(recipe.straight.width, recipe.straight.height))
        if let subject = recipe.straightSubject.map({ LuskoEditFilePicture.preview(of: $0, longestSide: side) }) {
            small = LuskoEditFilePicture.composed(small, subject: subject, recipe.settings.background, span: recipe.span * factor) ?? small
        }
        return Dictionary(uniqueKeysWithValues: LuskoEditFileLook.allCases.compactMap { look in
            LuskoEditFilePicture.lit(small, recipe.settings.light.with(look), unit: recipe.unit * factor).map { (look, $0) }
        })
    }
}
