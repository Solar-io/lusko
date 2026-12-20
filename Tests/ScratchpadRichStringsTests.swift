// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

// LUSKO: every language other than English carries its own rich-text strings.
enum ScratchpadRichStringsTests {
    static func run(_ expect: (Bool, String) -> Void) {
        let en = FeatureStrings.scratchpad(.enUS)
        expect(en.textFormatRich == "Rich text", "English keeps its own rich-text strings")
        expect(en.colorNames["red"] == "Red", "English colour names are unchanged")

        let de = FeatureStrings.scratchpad(.de)
        expect(de.markUnderline == "Unterstrichen", "German underline is translated")
        expect(de.colorNames["gray"] == "Grau", "German gray maps to its key")

        for language in AppLanguage.allCases where language != .enUS {
            let s = FeatureStrings.scratchpad(language)
            let pairs: [(String, String, String)] = [
                ("textFormatTitle", s.textFormatTitle, en.textFormatTitle),
                ("textFormatRich", s.textFormatRich, en.textFormatRich),
                ("textFormatCaption", s.textFormatCaption, en.textFormatCaption),
                ("markUnderline", s.markUnderline, en.markUnderline),
                ("markTask", s.markTask, en.markTask),
                ("markTextColor", s.markTextColor, en.markTextColor),
                ("markHighlight", s.markHighlight, en.markHighlight),
                ("markClearFormatting", s.markClearFormatting, en.markClearFormatting),
                ("colorDefault", s.colorDefault, en.colorDefault),
                ("highlightNone", s.highlightNone, en.highlightNone),
                ("copyAsMarkdown", s.copyAsMarkdown, en.copyAsMarkdown),
                ("linkPrompt", s.linkPrompt, en.linkPrompt),
                ("linkRemove", s.linkRemove, en.linkRemove),
                ("exportRTF", s.exportRTF, en.exportRTF),
                ("exportPlain", s.exportPlain, en.exportPlain),
            ]
            for (name, value, english) in pairs {
                expect(!value.isEmpty && value != english, "\(language.rawValue) translates \(name)")
            }
            expect(Set(s.colorNames.keys) == Set(en.colorNames.keys), "\(language.rawValue) names all 8 colours")
            for key in en.colorNames.keys {
                expect(s.colorNames[key] != en.colorNames[key] || key == "orange" || key == "pink",
                       "\(language.rawValue) translates colour \(key)")
            }
            for color in ScratchpadTextColor.allCases {
                expect(s.name(of: color) == s.colorNames[color.rawValue], "\(language.rawValue) menu reads colour \(color.rawValue)")
            }
        }
    }
}
