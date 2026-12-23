// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// How a mark looks beyond upstream's own choices: any colour, how see-through it is, and for text a font, an alignment and
// something behind the words. Upstream's `Annotation` carries it in one optional field (`look`); nil, as every screenshot
// has it, draws exactly as before. TEST-LINKED.

import AppKit

struct LuskoMarkLook: Equatable, Sendable, Codable {
    enum Alignment: String, Codable, CaseIterable, Sendable { case left, center, right }
    /// What sets text off from a busy picture: nothing, a plate behind it, or an edge around its letters.
    enum Backing: String, Codable, CaseIterable, Sendable { case none, box, outline }

    /// A colour outside the eight, for the line, the pen or the words.
    var ink: LuskoMarkColor?
    /// The same for the inside of a box or a circle.
    var fill: LuskoMarkColor?
    var opacity = 1.0
    /// Nil is the system font; `system.rounded` and `system.serif` are its other designs; anything else is a family.
    var font: String?
    var bold = true
    var italic = false
    var alignment = Alignment.left
    var backing = Backing.none
    /// How dark a spotlight turns the rest. Nil is the editor's own setting.
    var dim: Double?

    static let opacityRange = 0.1...1.0

    /// Only what a mark of this kind can show, and nil when that is nothing, so a plain mark stays a plain mark.
    func kept(for tool: ScreenshotSupport.Tool) -> LuskoMarkLook? {
        var kept = LuskoMarkLook()
        switch tool {
        case .pixelate, .redact, .spotlight:
            // What hides something is never see-through.
            if tool == .spotlight { kept.dim = dim }
            if tool == .redact { kept.ink = ink }
        default:
            kept.opacity = opacity.isFinite ? min(max(opacity, Self.opacityRange.lowerBound), Self.opacityRange.upperBound) : 1
            if tool != .image, tool != .sticker { kept.ink = ink }
            if tool.takesFill { kept.fill = fill }
            if tool == .text {
                (kept.font, kept.bold, kept.italic, kept.alignment, kept.backing) = (font, bold, italic, alignment, backing)
            }
        }
        return kept == LuskoMarkLook() ? nil : kept
    }

    /// What the whole mark is drawn at. Highlights and pictures apply theirs themselves: a layer would change how a
    /// highlight darkens, and a blur over a picture must see the picture as it is drawn.
    static func layerOpacity(of mark: ScreenshotSupport.Annotation) -> CGFloat {
        switch mark.tool {
        case .pixelate, .redact, .spotlight, .highlight, .image: return 1
        default: return CGFloat(mark.look?.opacity ?? 1)
        }
    }
}

extension LuskoMarkColor: Codable {
    var cgColor: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: 1) }
    var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: 1) }

    init(from decoder: Decoder) throws {
        let parts = try decoder.singleValueContainer().decode([Double].self)
        guard parts.count == 3 else { throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "colour")) }
        self.init(red: parts[0], green: parts[1], blue: parts[2])
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode([red, green, blue])
    }
}

/// The font and the letters of a text mark.
enum LuskoMarkText {
    static let rounded = "system.rounded", serif = "system.serif"
    /// The few clear choices; every installed family is offered besides.
    static let choices: [String?] = [nil, rounded, serif, "American Typewriter", "Noteworthy", "Marker Felt", "Impact"]
    static let sizeRange = 8...400

    static func font(_ look: LuskoMarkLook?, size: CGFloat) -> NSFont {
        let weight: NSFont.Weight = look?.bold == false ? .regular : .semibold
        let system = NSFont.systemFont(ofSize: size, weight: weight)
        guard let look else { return system }
        var font = system
        switch look.font {
        case nil: break
        case rounded?, serif?:
            let design: NSFontDescriptor.SystemDesign = look.font == rounded ? .rounded : .serif
            font = system.fontDescriptor.withDesign(design).flatMap { NSFont(descriptor: $0, size: size) } ?? system
        case let family?:
            let traits: NSFontTraitMask = look.bold ? .boldFontMask : []
            font = NSFontManager.shared.font(withFamily: family, traits: traits, weight: look.bold ? 9 : 5, size: size)
                ?? NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: size) ?? system
        }
        return look.italic ? NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) : font
    }

    /// The font, and a slant made by hand for a family that has no italic of its own.
    static func attributes(_ look: LuskoMarkLook?, size: CGFloat) -> [NSAttributedString.Key: Any] {
        let font = font(look, size: size)
        var attributes: [NSAttributedString.Key: Any] = [.font: font]
        if look?.italic == true, !NSFontManager.shared.traits(of: font).contains(.italicFontMask) { attributes[.obliqueness] = 0.18 }
        return attributes
    }

    /// Black behind light words, white behind dark ones.
    static func contrast(to ink: CGColor) -> NSColor {
        let parts = ink.components ?? [0, 0, 0]
        let light = parts.count >= 3 && LuskoMarkColor(red: parts[0], green: parts[1], blue: parts[2]).luminance > 0.3
        return light ? NSColor(srgbRed: 0.07, green: 0.07, blue: 0.08, alpha: 1) : .white
    }
}
