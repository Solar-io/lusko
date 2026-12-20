// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

/// The weights the font setting offers. Stored by name so a saved choice
/// survives a reordering, and an unknown name reads as the default.
enum ScratchpadFontWeight: String, CaseIterable {
    case light, regular, medium, semibold, bold

    var nsWeight: NSFont.Weight {
        switch self {
        case .light: return .light
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        }
    }
}

/// The font Lusko's text-editing areas draw in: the floating and notch
/// scratchpads (editor, placeholder, Markdown reading) and the snippet
/// replacement editor. Size is a separate setting and is passed in.
///
/// An empty family is the system font. A family that is no longer installed
/// draws as the system font in Light, which is the default, so a missing font
/// never leaves the pad drawing in something unexpected.
struct ScratchpadFont: Equatable {
    static let systemFamily = ""
    static let defaultWeight = ScratchpadFontWeight.light

    var family: String
    var weight: ScratchpadFontWeight

    init(family: String = ScratchpadFont.systemFamily,
         weight: ScratchpadFontWeight = ScratchpadFont.defaultWeight) {
        self.family = family
        self.weight = weight
    }

    /// From the two stored preferences, which can hold anything.
    init(storedFamily: String, storedWeight: String) {
        self.init(family: storedFamily.trimmingCharacters(in: .whitespacesAndNewlines),
                  weight: ScratchpadFontWeight(rawValue: storedWeight) ?? ScratchpadFont.defaultWeight)
    }

    static func installedFamilies() -> [String] {
        NSFontManager.shared.availableFontFamilies.filter { !$0.hasPrefix(".") }.sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
    }

    var isSystem: Bool { family.isEmpty }

    /// The font at `size`. `weight` replaces the chosen weight for text that
    /// has its own, such as headings.
    func nsFont(size: CGFloat, weight override: NSFont.Weight? = nil) -> NSFont {
        let wanted = override ?? weight.nsWeight
        let fallback = NSFont.systemFont(ofSize: size, weight: override ?? ScratchpadFont.defaultWeight.nsWeight)
        guard !family.isEmpty else { return NSFont.systemFont(ofSize: size, weight: wanted) }
        let descriptor = NSFontDescriptor(fontAttributes: [
            .family: family,
            .traits: [NSFontDescriptor.TraitKey.weight: wanted.rawValue]
        ])
        guard let font = NSFont(descriptor: descriptor, size: size),
              font.familyName?.caseInsensitiveCompare(family) == .orderedSame else { return fallback }
        return font
    }

    func swiftUIFont(size: CGFloat) -> Font {
        Font(nsFont(size: size) as CTFont)
    }
}
