// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Scratchpad rich text, Track A: the model, the Markdown conversions and their
// no-lost-character rule, the colour table, pasted-text normalisation, the
// format-bar edit rules and the document operations that must carry `rich`.
// Expected values are written out by hand. Store migration and the backup are
// in `ScratchpadStoreContractTests.swift`; the settings bundle is in
// `LuskoSettingsBundleTests.swift`.
// Run with `./build.sh --test-suite=scratchpad-rich`.

import AppKit
import Foundation

enum ScratchpadRichTextTests {
    typealias Rich = ScratchpadRichText

    static func run(_ suite: TestSuite) {
        suite.run("ScratchpadRich.testCodableRoundTripAndSanitizing") { codable(suite) }
        suite.run("ScratchpadRich.testOldBuildReadsNewFile") { downgrade(suite) }
        suite.run("ScratchpadRich.testDocumentOperationsCarryRich") { carryThrough(suite) }
        suite.run("ScratchpadRich.testMarkdownCorpus") { corpus(suite) }
        suite.run("ScratchpadRich.testUnsupportedMarkdownStaysLiteral") { literalFallback(suite) }
        suite.run("ScratchpadRich.testNoCharacterIsLost") { noLoss(suite) }
        suite.run("ScratchpadRich.testRoundTripIsStable") { stable(suite) }
        suite.run("ScratchpadRich.testCorruptRichFallsBackToText") { corrupt(suite) }
        suite.run("ScratchpadRich.testPalette") { palette(suite) }
        suite.run("ScratchpadRich.testPasteNormalisation") { paste(suite) }
        suite.run("ScratchpadRich.testBridgeRoundTrip") { bridge(suite) }
        suite.run("ScratchpadRich.testFormatBarRules") { marks(suite) }
        suite.run("ScratchpadRich.testTextFormatSetting") { setting(suite) }
    }

    // MARK: Helpers

    /// "bi@5+4" for a span, "bullet1@2+3" for a block, in one hand-checkable line.
    static func describe(_ rich: Rich) -> String {
        let spans = rich.spans.map { span -> String in
            let i = span.inline
            var flags = (i.bold ? "b" : "") + (i.italic ? "i" : "") + (i.underline ? "u" : "")
                + (i.strike ? "s" : "") + (i.code ? "c" : "")
            if let link = i.link { flags += "<\(link)>" }
            if let color = i.color { flags += "{\(color.rawValue)}" }
            if let highlight = i.highlight { flags += "[\(highlight.rawValue)]" }
            return "\(flags)@\(span.start)+\(span.length)"
        }
        let blocks = rich.blocks.map { block -> String in
            var text = "\(block.kind.rawValue)\(block.style.depth)"
            if block.style.checked { text += "x" }
            if let ordinal = block.style.ordinal { text += "#\(ordinal)" }
            return "\(text)@\(block.start)+\(block.length)"
        }
        return "S[\(spans.joined(separator: ", "))] B[\(blocks.joined(separator: ", "))]"
    }

    static func jsonObject(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// An independent check of the no-lost-character rule: every character of the
    /// source that is not Markdown punctuation or a space is in the result string
    /// or in a link address, counted.
    static func keepsEveryCharacter(source: String, rich: Rich) -> Bool {
        let syntax = Set("#*_~`>[]()!\\-+.: \t\r\n".unicodeScalars)
        // The box of a task is syntax too.
        let source = source.replacingOccurrences(of: "[x]", with: "").replacingOccurrences(of: "[X]", with: "")
        var available = [Unicode.Scalar: Int]()
        for scalar in rich.string.unicodeScalars { available[scalar, default: 0] += 1 }
        for span in rich.spans {
            if let link = span.inline.link { for scalar in link.unicodeScalars { available[scalar, default: 0] += 1 } }
        }
        for scalar in source.unicodeScalars where !syntax.contains(scalar) && !(0x30...0x39).contains(scalar.value) {
            guard let have = available[scalar], have > 0 else { return false }
            available[scalar] = have - 1
        }
        return true
    }

    // MARK: 1. Codable and sanitizing

    private static func codable(_ suite: TestSuite) {
        let rich = Rich(string: "Hello bold world\nitem",
                        spans: [.init(start: 6, length: 4, inline: .init(bold: true, color: .red, highlight: .yellow))],
                        blocks: [.init(start: 17, length: 4, style: .init(kind: .bullet, depth: 1))])
        let document = ScratchpadDocument(pads: [ScratchpadPad(id: UUID(), name: "A", text: rich.markdown,
                                                                modifiedAt: nil, rich: rich)],
                                          selectedID: UUID())
        let data = document.encoded()!
        let text = String(decoding: data, as: UTF8.self)
        suite.expect(text.contains("\"color\":\"red\"") && text.contains("\"highlight\":\"yellow\"")
                     && text.contains("\"kind\":\"bullet\"") && text.contains("\"v\":1"),
                     "rich: the stored JSON uses color, highlight and kind members")
        suite.expect(!text.contains("Token") && !text.contains("token"),
                     "rich: no stored key ends in token, so the settings backup keeps it")
        let decoded = try? JSONDecoder().decode(ScratchpadDocument.self, from: data)
        suite.expect(decoded?.pads[0].rich == rich, "rich: encodes and decodes to the same content")
        suite.expect(describe(rich) == "S[b{red}[yellow]@6+4] B[bullet1@17+4]", "rich: describe fixture")
        suite.expect(rich.markdown == "Hello **bold** world\n  - item", "rich: Markdown mirror of the fixture")

        // Hostile input: ranges, colours, link schemes, kinds.
        let hostile = """
        {"v":1,"string":"abcdef\\nghi\\njkl",
         "spans":[{"start":-5,"length":100,"bold":true},
                  {"start":2,"length":2,"color":"chartreuse","highlight":"lime"},
                  {"start":4,"length":3,"link":"javascript:alert(1)","italic":true},
                  {"start":5,"length":2,"link":"https://example.com/a"},
                  {"start":9223372036854775807,"length":5,"bold":true},
                  {"start":1,"length":9223372036854775807,"underline":true}],
         "blocks":[{"start":11,"length":99,"kind":"table"},
                   {"start":8,"length":1,"kind":"bullet","depth":99},
                   {"start":-4,"length":2,"kind":"h2","depth":3,"checked":true}]}
        """
        guard let sanitized = try? JSONDecoder().decode(Rich.self, from: Data(hostile.utf8)) else {
            suite.expect(false, "rich: hostile but well-formed JSON still decodes")
            return
        }
        suite.expect(sanitized.string == "abcdef\nghi\njkl", "rich: sanitizing never touches the string")
        let allInRange = sanitized.spans.allSatisfy { $0.start >= 0 && $0.length > 0 && $0.end <= 14 }
        suite.expect(allInRange, "rich: every span is clamped inside the string")
        suite.expect(sanitized.spans.allSatisfy { $0.inline.link == nil || $0.inline.link == "https://example.com/a" },
                     "rich: a javascript: link is dropped")
        suite.expect(!sanitized.spans.contains { $0.inline.link == "javascript:alert(1)" },
                     "rich: the javascript: address is not kept anywhere")
        suite.expect(sanitized.spans.allSatisfy { $0.inline.color == nil && $0.inline.highlight == nil },
                     "rich: unknown colour names become default")
        suite.expect(sanitized.blocks.map(\.kind) == [.h2, .bullet],
                     "rich: an unknown kind becomes a plain paragraph (dropped), the rest stay in line order")
        suite.expect(sanitized.blocks.first?.style == .init(kind: .h2, depth: 0, checked: false, ordinal: nil)
                     && sanitized.blocks.last?.style.depth == ScratchpadRichText.maximumDepth
                     && sanitized.blocks.first?.start == 0 && sanitized.blocks.first?.length == 6
                     && sanitized.blocks.last?.start == 7 && sanitized.blocks.last?.length == 3,
                     "rich: block fields are cleaned and snapped to whole lines")
        // The full coverage: the bold span from -5 covers every character.
        suite.expect(sanitized.spans.first?.start == 0 && sanitized.spans.last?.end == 14,
                     "rich: an oversized span is clamped to the whole string, not dropped")

        let version2 = #"{"v":2,"string":"x"}"#
        suite.expect((try? JSONDecoder().decode(Rich.self, from: Data(version2.utf8))) == nil,
                     "rich: a version from the future is not read (the pad loads its text)")
        let noString = #"{"v":1,"spans":[]}"#
        suite.expect((try? JSONDecoder().decode(Rich.self, from: Data(noString.utf8))) == nil,
                     "rich: a rich field without a string cannot be decoded")

        // Surrogate pairs and combining marks are never cut in half.
        let emoji = Rich(string: "a😀b", spans: [.init(start: 2, length: 1, inline: .init(bold: true))]).sanitized()
        suite.expect(describe(emoji) == "S[b@1+2] B[]", "rich: a span edge inside an emoji moves outside it")
    }

    // MARK: 2. Older builds

    /// What builds before rich text decode: only these four members.
    private struct FrozenPadV1: Codable, Equatable {
        let id: UUID
        var name: String
        var text: String
        var modifiedAt: Date?
    }

    private struct FrozenDocumentV1: Codable, Equatable {
        var pads: [FrozenPadV1]
        var selectedID: UUID
    }

    private static func downgrade(_ suite: TestSuite) {
        let rich = Rich(string: "Plan\nbold item",
                        spans: [.init(start: 5, length: 4, inline: .init(bold: true, color: .green))],
                        blocks: [.init(start: 0, length: 4, style: .init(kind: .h1))])
        let id = UUID()
        let second = UUID()
        let document = ScratchpadDocument(
            pads: [ScratchpadPad(id: id, name: "One", text: rich.markdown, modifiedAt: Date(timeIntervalSince1970: 1_784_000_000), rich: rich),
                   ScratchpadPad(id: second, name: "Two", text: "plain **note**", modifiedAt: nil)],
            selectedID: id)
        let newFile = document.encoded()!
        guard let old = try? JSONDecoder().decode(FrozenDocumentV1.self, from: newFile) else {
            suite.expect(false, "downgrade: a build that predates rich text cannot read the new file")
            return
        }
        suite.expect(old.pads.count == 2 && old.pads[0].text == "# Plan\n**bold** item"
                     && old.pads[1].text == "plain **note**" && old.pads[0].name == "One"
                     && old.selectedID == id,
                     "downgrade: an old build reads every pad's Markdown text from a rich file")
        // The old build saves (dropping the field it does not know) and the new one loads that.
        let oldSave = try! JSONEncoder().encode(old)
        suite.expect(!String(decoding: oldSave, as: UTF8.self).contains("rich"), "downgrade: an old save carries no rich member")
        let reloaded = ScratchpadDocument.decoded(oldSave, defaultName: "Scratchpad")
        suite.expect(reloaded?.pads.map(\.text) == ["# Plan\n**bold** item", "plain **note**"]
                     && reloaded?.pads.allSatisfy { $0.rich == nil } == true,
                     "downgrade: after an old build saved, the new build loads every note's text")
        let converted = reloaded?.pads[0].richContent
        suite.expect(converted?.string == "Plan\nbold item" && describe(converted ?? Rich()) == "S[b@5+4] B[h10@0+4]",
                     "downgrade: the text converts back to the same words and formatting (colour is the only loss)")
    }

    // MARK: 3. Carry-through

    private static func carryThrough(_ suite: TestSuite) {
        let now = Date(timeIntervalSince1970: 1_784_000_000)
        let rich = Rich(string: "one two", spans: [.init(start: 4, length: 3, inline: .init(bold: true))])
        let a = UUID(), b = UUID()
        let base = ScratchpadDocument(pads: [ScratchpadPad(id: a, name: "A", text: "one **two**", modifiedAt: now, rich: rich),
                                             ScratchpadPad(id: b, name: "B", text: "x", modifiedAt: now)],
                                      selectedID: a)

        suite.expect(base.sanitized(defaultName: "Scratchpad").pads[0].rich == rich,
                     "carry: sanitized keeps rich")
        let uglyRich = Rich(string: "one two", spans: [.init(start: 4, length: 99, inline: .init(bold: true))])
        var ugly = base
        ugly.pads[0].rich = uglyRich
        suite.expect(ugly.sanitized(defaultName: "Scratchpad").pads[0].rich == rich,
                     "carry: sanitized also cleans rich")
        suite.expect(base.addingPad(defaultName: "Scratchpad")?.pads[0].rich == rich
                     && base.addingPad(defaultName: "Scratchpad")?.pads.last?.rich == nil,
                     "carry: addingPad keeps other pads' rich and starts the new pad without any")
        suite.expect(base.renaming(a, to: "Renamed")?.pads[0].rich == rich, "carry: renaming keeps rich")
        suite.expect(base.removing(b)?.pads[0].rich == rich, "carry: removing another pad keeps rich")
        suite.expect(base.selecting(b)?.pads[0].rich == rich, "carry: selecting keeps rich")
        var retained = base
        retained.applyRetention(.day, now: now.addingTimeInterval(200_000))
        suite.expect(retained.pads[0].rich == nil && retained.pads[0].text.isEmpty,
                     "carry: retention clears the rich content together with the text")
        var fresh = base
        fresh.applyRetention(.day, now: now.addingTimeInterval(10))
        suite.expect(fresh.pads[0].rich == rich, "carry: retention leaves a recent pad's rich alone")

        // A formatting-only edit is a change.
        var edited = base
        let italicOnly = Rich(string: "one two", spans: [.init(start: 0, length: 3, inline: .init(italic: true))])
        suite.expect(edited.updateSelectedRich(italicOnly, modifiedAt: now.addingTimeInterval(60)),
                     "carry: an attribute-only edit counts as a change")
        suite.expect(edited.pads[0].rich == italicOnly && edited.pads[0].text == "*one* two"
                     && edited.pads[0].modifiedAt == now.addingTimeInterval(60),
                     "carry: the edit stores the new rich, regenerates the Markdown mirror and bumps modifiedAt")
        var colourOnly = base
        let coloured = Rich(string: "one two", spans: [.init(start: 4, length: 3, inline: .init(bold: true, color: .blue))])
        suite.expect(colourOnly.updateSelectedRich(coloured, modifiedAt: now.addingTimeInterval(5))
                     && colourOnly.pads[0].text == "one **two**" && colourOnly.pads[0].rich == coloured,
                     "carry: a colour-only edit changes rich although the Markdown text is the same")
        var same = base
        suite.expect(!same.updateSelectedRich(rich, modifiedAt: now.addingTimeInterval(5)) && same == base,
                     "carry: storing identical content changes nothing")
        var untouched = ScratchpadDocument(pads: [ScratchpadPad(id: a, name: "A", text: "# Title\n- item", modifiedAt: now)],
                                           selectedID: a)
        let shown = untouched.pads[0].richContent
        suite.expect(!untouched.updateSelectedRich(shown, modifiedAt: now.addingTimeInterval(5))
                     && untouched.pads[0].rich == nil && untouched.pads[0].text == "# Title\n- item",
                     "carry: showing a pad in rich mode converts in memory and writes nothing")
        // A Markdown-mode edit clears rich.
        var markdownEdit = base
        markdownEdit.updateSelectedText("changed", modifiedAt: now.addingTimeInterval(9))
        suite.expect(markdownEdit.pads[0].rich == nil && markdownEdit.pads[0].text == "changed",
                     "carry: editing in Markdown mode drops the rich content")
        var sameMarkdown = base
        sameMarkdown.updateSelectedText("one **two**", modifiedAt: now.addingTimeInterval(9))
        suite.expect(sameMarkdown == base, "carry: an unchanged Markdown text keeps rich")
    }

    // MARK: 4. Markdown corpus

    private static func corpus(_ suite: TestSuite) {
        struct Case { let source: String; let string: String; let shape: String }
        let cases: [Case] = [
            Case(source: "# One\n## Two\n### Three", string: "One\nTwo\nThree",
                 shape: "S[] B[h10@0+3, h20@4+3, h30@8+5]"),
            Case(source: "- a\n  - b\n- c", string: "a\nb\nc",
                 shape: "S[] B[bullet0@0+1, bullet1@2+1, bullet0@4+1]"),
            Case(source: "* star\n+ plus", string: "star\nplus", shape: "S[] B[bullet0@0+4, bullet0@5+4]"),
            Case(source: "- [ ] open\n- [x] done\n- [X] caps", string: "open\ndone\ncaps",
                 shape: "S[] B[task0@0+4, task0x@5+4, task0x@10+4]"),
            Case(source: "3. three\n4. four\n5) five", string: "three\nfour\nfive",
                 shape: "S[] B[numbered0#3@0+5, numbered0@6+4, numbered0@11+4]"),
            Case(source: "1. a\n   - nested\n2. b", string: "a\nnested\nb",
                 shape: "S[] B[numbered0@0+1, bullet1@2+6, numbered0@9+1]"),
            Case(source: "> a\n> > b\n>c", string: "a\nb\nc",
                 shape: "S[] B[quote1@0+1, quote2@2+1, quote1@4+1]"),
            Case(source: "use `x` and ``a`b`` now", string: "use x and a`b now",
                 shape: "S[c@4+1, c@10+3] B[]"),
            Case(source: "```\nlet a = 1\n\nlet b = 2\n```\nafter", string: "let a = 1\n\nlet b = 2\nafter",
                 shape: "S[] B[code0@0+20]"),
            Case(source: "**bold** *it* _also_ ~~gone~~ [site](https://example.com/p_(1))",
                 string: "bold it also gone site",
                 shape: "S[b@0+4, i@5+2, i@8+4, s@13+4, <https://example.com/p_(1)>@18+4] B[]"),
            Case(source: "**bold *both* bold** and ***all***", string: "bold both bold and all",
                 shape: "S[b@0+5, bi@5+4, b@9+5, bi@19+3] B[]"),
            Case(source: "a\n\n---\n\nb", string: "a\n\n---\n\nb", shape: "S[] B[]"),
            Case(source: "# **Big** title\n- [site](mailto:me@example.com) link",
                 string: "Big title\nsite link",
                 shape: "S[b@0+3, <mailto:me@example.com>@10+4] B[h10@0+9, bullet0@10+9]"),
            Case(source: "\\*not bold\\* and 2 * 3 and snake_case_name", string: "*not bold* and 2 * 3 and snake_case_name",
                 shape: "S[] B[]"),
            // UTF-16 offsets: an emoji is two units, a combining mark is its own unit.
            Case(source: "😀 **b** 日本 *語*", string: "😀 b 日本 語", shape: "S[b@3+1, i@8+1] B[]"),
            Case(source: "e\u{301} **x**\n- 🎉 **y**", string: "e\u{301} x\n🎉 y", shape: "S[b@3+1, b@8+1] B[bullet0@5+4]"),
            // CRLF and lone CR read as lines.
            Case(source: "a\r\n- b\r\n", string: "a\nb\n", shape: "S[] B[bullet0@2+1]"),
            Case(source: "a\rb", string: "a\nb", shape: "S[] B[]"),
            Case(source: "", string: "", shape: "S[] B[]"),
            Case(source: "- ", string: "", shape: "S[] B[bullet0@0+0]"),
            Case(source: "no markup at all", string: "no markup at all", shape: "S[] B[]"),
            Case(source: "[x](javascript:alert(1)) and [y](file:///etc/passwd)",
                 string: "[x](javascript:alert(1)) and [y](file:///etc/passwd)", shape: "S[] B[]"),
        ]
        for item in cases {
            let rich = Rich(markdown: item.source)
            suite.expect(!rich.literal && rich.string == item.string && describe(rich) == item.shape,
                         "corpus: \(item.source.debugDescription) -> \(rich.string.debugDescription) \(describe(rich)), expected \(item.string.debugDescription) \(item.shape)")
            suite.expect(keepsEveryCharacter(source: Rich.normalizedForTest(item.source), rich: rich),
                         "corpus: no character lost in \(item.source.debugDescription)")
        }
    }

    // MARK: Unsupported constructs

    private static func literalFallback(_ suite: TestSuite) {
        let sources = [
            "| a | b |\n|---|---|\n| 1 | 2 |",
            "text before\n\n| a |\n|---|\n| 1 |",
            "![alt](https://example.com/p.png)",
            "<b>bold</b> html",
            "<div>\nblock\n</div>",
            "Title\n=====",
            "Title\n-----",
            "#### too deep",
            "##### deeper",
            "```swift\nlet x = 1\n```",
            "[ref]: https://example.com",
            "> - quoted list",
            "> # quoted heading",
        ]
        for source in sources {
            let rich = Rich(markdown: source)
            suite.expect(rich.string == source && rich.spans.isEmpty && rich.blocks.isEmpty
                         && rich.markdown == source,
                         "literal: \(source.debugDescription) stays exactly as typed (\(rich.string.debugDescription), \(rich.markdown.debugDescription))")
        }
        // A literal pad survives a save and reload unchanged.
        let rich = Rich(string: "| a |\n|---|\n| 1 |", literal: true)
        let encoded = try! JSONEncoder().encode(rich)
        let decoded = try! JSONDecoder().decode(Rich.self, from: encoded)
        suite.expect(decoded == rich && decoded.literal && decoded.markdown == "| a |\n|---|\n| 1 |",
                     "literal: the literal flag is stored and read back")
        // A table in a pad of otherwise rich Markdown stays literal by itself;
        // the rest of the pad converts, and the mirror is the original text.
        let mixed = "# Title\n\n- item **bold** [link](https://example.com)\n\n| a | b |\n|---|---|\n##### deep\nafter"
        let converted = Rich(markdown: mixed)
        suite.expect(!converted.literal && converted.markdown == mixed
                     && converted.blocks.map(\.kind) == [.h1, .bullet]
                     && converted.spans.contains { $0.inline.bold } && converted.spans.contains { $0.inline.link != nil }
                     && converted.string.contains("| a | b |") && converted.string.contains("##### deep"),
                     "literal: one unsupported line keeps only itself literal (\(converted.markdown.debugDescription))")
        // The QA seed's pads: the mirror of an unedited pad is its original text, and a round trip is stable.
        let notes = "# Shopping\n\n## Groceries\n- milk\n- eggs\n- [ ] call the bank\n- [x] renew passport\n\n**Bold words** and a [link](https://example.com/docs) here.\n\n| Item | Qty |\n| --- | --- |\n| apples | 3 |\n| pears | 2 |\n\n##### Five literal"
        let padTwo = "##### Pad two heading five\n\nplain line with *emphasis* and `code`\n- one\n- two"
        for seed in [notes, padTwo] {
            let first = Rich(markdown: seed)
            suite.expect(!first.literal && first.markdown == seed, "seed: the mirror equals the original text \(first.markdown.debugDescription)")
            let again = Rich(markdown: first.markdown)
            suite.expect(again == first, "seed: a second round trip changes nothing")
        }
        let seedRich = Rich(markdown: notes)
        suite.expect(seedRich.blocks.contains { $0.kind == .h1 } && seedRich.blocks.filter { $0.kind == .task }.count == 2
                     && seedRich.spans.contains { $0.inline.bold } && seedRich.spans.contains { $0.inline.link != nil },
                     "seed: Notes keeps its heading, tasks, bold and link despite the table")
    }

    // MARK: No lost characters

    private static func noLoss(_ suite: TestSuite) {
        // Messy but ordinary notes. Whatever they convert to (rich or literal),
        // every non-syntax character must still be there.
        let notes = [
            "Groceries:\n- milk (2%)\n- eggs\n  - free-range\n\nTODO: call **Dr. Smith** re: 3.5mm cable",
            "Meeting 12/3 @ 10:30\n1. agenda\n2. notes\n10. misc\n\n> quote: \"to be\"\n--\n=\nend",
            "snake_case and __init__ and *args **kwargs and ~/path/to/file and a~~b",
            "price: $5 * 3 = $15; 5 > 3; 2 < 4; a & b; x_1 + y_2; (see [1]); [link]( http://x ) [a](b c)",
            "[ ] not a task\n- [x]no space\n- [ ]\n-\n1.\n#tag #1\n#",
            "  indented\n\ttabbed\n    code-ish\n  - nested\n\t- tab nested",
            "`unclosed code and *unclosed bold and [unclosed link](http://a.b and **mixed *nest** here*",
            "ünïcödé 日本語 العربية 😀 👨‍👩‍👧 **bold 😀** é\u{301}",
            "```\nunclosed fence\n- not a list\n**not bold**",
            "***\n___\n- - -\n* * *\nbefore\n***\nafter",
        ]
        for note in notes {
            let rich = Rich(markdown: note)
            suite.expect(keepsEveryCharacter(source: Rich.normalizedForTest(note), rich: rich),
                         "noLoss: \(note.debugDescription.prefix(60)) keeps every character")
            // And the proof the app relies on agrees: either literal or proven.
            if !rich.literal {
                suite.expect(ScratchpadMarkdownImport.convert(Rich.normalizedForTest(note)).map {
                    ScratchpadMarkdownImport.provesNoLoss(source: Rich.normalizedForTest(note), imported: $0)
                } == true, "noLoss: a converted note passes the converter's own proof: \(note.debugDescription.prefix(40))")
            }
        }
        // The proof must be able to fail: an import that dropped a word is refused.
        let source = "keep **this** word"
        let imported = ScratchpadMarkdownImport.convert(source)!
        suite.expect(ScratchpadMarkdownImport.provesNoLoss(source: source, imported: imported),
                     "noLoss: the real import of a simple note passes the proof")
        var lossy = imported
        lossy.rich.string = "keep this wor"
        lossy.rich.spans = []
        suite.expect(!ScratchpadMarkdownImport.provesNoLoss(source: source, imported: lossy),
                     "noLoss: an import that lost a character fails the proof")
        var invented = imported
        invented.rich.string = "keep this wordX"
        suite.expect(!ScratchpadMarkdownImport.provesNoLoss(source: source, imported: invented),
                     "noLoss: an import that added a character fails the proof")
    }

    // MARK: 5. Stability

    private static func stable(_ suite: TestSuite) {
        let sources = [
            "# Title\n\nSome **bold**, *italic*, ~~strike~~ and `code`.\n- one\n  - two\n- [ ] task\n- [x] done\n3. three\n4. four\n> quote\n> > deeper\n```\ncode\n  block\n```\nend [link](https://example.com)",
            "  * star list\n+ plus list\n__bold__ _it_ ***both***\n1) paren\n1. a\n1. b",
            "plain\n\n\n\nlines with trailing spaces   \n- \n> \n",
            "\\# not a heading\n\\- not a list\n1\\. not numbered\n\\> not a quote\na \\* star \\_ under \\` tick",
            "[ ] box\n- \\[ ] escaped box\n--\n===\ntext\n\\---",
            "| table | here |\n|---|---|",
            "😀 **é\u{301}** 日本語 *x*",
        ]
        for source in sources {
            let first = Rich(markdown: source)
            let mirror = first.markdown
            let second = Rich(markdown: mirror)
            suite.expect(second == first, "stable: \(source.debugDescription.prefix(50)) reads back identically from its mirror")
            suite.expect(second.markdown == mirror, "stable: the mirror of the mirror is the mirror (\(source.debugDescription.prefix(50)))")
        }
        // Rich built by hand (as the editor would hand it over) is stable too.
        let hand = Rich(string: "Title\nbold italic *star* _under_ `tick`\n1. not a list\n- not a bullet\n# not heading\nlast",
                        spans: [.init(start: 6, length: 4, inline: .init(bold: true)),
                                .init(start: 11, length: 6, inline: .init(bold: true, italic: true)),
                                .init(start: 18, length: 4, inline: .init(strike: true))],
                        blocks: [.init(start: 0, length: 5, style: .init(kind: .h2))])
        let again = Rich(markdown: hand.markdown)
        suite.expect(again == hand.sanitized(), "stable: hand-built rich text with markup characters survives \(hand.markdown.debugDescription) -> \(describe(again))")
        // Markers hug their text.
        let spaced = Rich(string: "a bold b", spans: [.init(start: 1, length: 6, inline: .init(bold: true))])
        suite.expect(spaced.markdown == "a **bold** b", "stable: white space at a mark's edges moves outside the markers")
        // A longer fence when the code holds one.
        let fenced = Rich(string: "```\ninner\n```", blocks: [.init(start: 0, length: 13, style: .init(kind: .code))])
        suite.expect(fenced.markdown == "````\n```\ninner\n```\n````", "stable: a code block holding a fence uses a longer fence")
        suite.expect(Rich(markdown: fenced.markdown) == fenced.sanitized(), "stable: and reads back")
        // Underline, colour and highlight are not Markdown and are not in it.
        let colourful = Rich(string: "x", spans: [.init(start: 0, length: 1, inline: .init(underline: true, color: .red, highlight: .pink))])
        suite.expect(colourful.markdown == "x", "stable: underline, colour and highlight are left out of the mirror")
    }

    // MARK: 7. Corrupt rich

    private static func corrupt(_ suite: TestSuite) {
        let ids = [UUID(), UUID(), UUID(), UUID()]
        func pad(_ id: UUID, _ name: String, _ text: String, _ rich: String?) -> String {
            #"{"id":"\#(id.uuidString)","name":"\#(name)","text":\#(String(decoding: try! JSONEncoder().encode(text), as: UTF8.self))"# +
                (rich.map { #","rich":\#($0)"# } ?? "") + "}"
        }
        let json = "{\"pads\":[" + [
            pad(ids[0], "Good", "# Heading", #"{"v":1,"string":"Heading","blocks":[{"start":0,"length":7,"kind":"h1"}]}"#),
            pad(ids[1], "Wrong type", "second **text**", #"{"v":1,"string":42}"#),
            pad(ids[2], "Junk", "third", #""just a string""#),
            pad(ids[3], "Plain", "fourth", nil),
        ].joined(separator: ",") + "],\"selectedID\":\"\(ids[0].uuidString)\"}"
        guard let document = ScratchpadDocument.decoded(Data(json.utf8), defaultName: "Scratchpad") else {
            suite.expect(false, "corrupt: a document with damaged rich fields still loads")
            return
        }
        suite.expect(document.pads.map(\.name) == ["Good", "Wrong type", "Junk", "Plain"],
                     "corrupt: every pad is still there")
        suite.expect(document.pads.map(\.text) == ["# Heading", "second **text**", "third", "fourth"],
                     "corrupt: every pad's text is intact")
        suite.expect(document.pads[0].rich != nil && describe(document.pads[0].rich!) == "S[] B[h10@0+7]",
                     "corrupt: the healthy pad keeps its rich content")
        suite.expect(document.pads[1].rich == nil && document.pads[2].rich == nil && document.pads[3].rich == nil,
                     "corrupt: damaged pads load from their text")
        suite.expect(document.pads[1].richContent.string == "second text",
                     "corrupt: a damaged pad shows its Markdown converted")
    }

    // MARK: 9. Palette

    private static func palette(_ suite: TestSuite) {
        suite.expect(ScratchpadTextColor.allCases.map(\.rawValue) == ["red", "orange", "yellow", "green", "blue", "purple", "pink", "gray"],
                     "palette: eight text colours, in order")
        suite.expect(ScratchpadHighlight.allCases.map(\.rawValue) == ["yellow", "green", "blue", "pink", "purple", "orange"],
                     "palette: six highlights, in order")
        suite.expect(ScratchpadTextColor.red.rgb(on: .light).hex == 0xA6231C && ScratchpadTextColor.red.rgb(on: .dark).hex == 0xFF9A94
                     && ScratchpadHighlight.yellow.rgb(on: .light).hex == 0xFFE98A && ScratchpadHighlight.yellow.rgb(on: .dark).hex == 0x7A6200,
                     "palette: documented shades")
        suite.expect(ScratchpadTextColor.allCases.allSatisfy { $0.rgb(on: .light) != $0.rgb(on: .dark) },
                     "palette: every colour has distinct light and dark shades")

        // Every pad fill that exists, whatever presets are added later, plus the
        // system look in both appearances and the island.
        var fills: [(String, LuskoPadRGB)] = LuskoPadColor.allCases.compactMap { color in color.fill.map { (color.rawValue, $0) } }
        fills += [("system light", LuskoPadRGB(hex: 0xFFFFFF)), ("system light grey", LuskoPadRGB(hex: 0xE8E8E8)),
                  ("system dark", LuskoPadRGB(hex: 0x1E1E1E)), ("system dark raised", LuskoPadRGB(hex: 0x3A3A3C)),
                  ("island", LuskoPadRGB(hex: 0x000000))]
        suite.expect(fills.count >= 15, "palette: the fill list covers the presets")
        for (name, fill) in fills {
            let surface = ScratchpadRichSurface.surface(forFill: fill)
            for color in ScratchpadTextColor.allCases {
                let ratio = color.rgb(on: surface).contrast(with: fill)
                suite.expect(ratio >= 4.5, "palette: \(color.rawValue) text on \(name) is \(ratio), needs 4.5")
            }
            for highlight in ScratchpadHighlight.allCases {
                let ratio = highlight.rgb(on: surface).contrast(with: surface.ink)
                suite.expect(ratio >= 4.5, "palette: \(highlight.rawValue) highlight under the ink on \(name) is \(ratio), needs 4.5")
            }
        }
        suite.expect(ScratchpadRichSurface.island == .dark, "palette: the island always uses the dark shades")
        suite.expect(ScratchpadRichSurface.surface(forFill: LuskoPadColor.charcoal.fill!) == .dark
                     && ScratchpadRichSurface.surface(forFill: LuskoPadColor.paper.fill!) == .light,
                     "palette: surface follows the fill")

        // Pasted colours snap to a name, or to nothing.
        typealias T = ScratchpadTextColor
        suite.expect(T.nearest(red: 0, green: 0, blue: 0) == nil && T.nearest(red: 1, green: 1, blue: 1) == nil
                     && T.nearest(red: 0.5, green: 0.5, blue: 0.5) == nil && T.nearest(red: 0.1, green: 0.1, blue: 0.12) == nil,
                     "palette: black, white and grey text become the default ink")
        suite.expect(T.nearest(red: 1, green: 0, blue: 0) == .red && T.nearest(red: 0.9, green: 0.4, blue: 0.0) == .orange
                     && T.nearest(red: 0.9, green: 0.8, blue: 0.1) == .yellow && T.nearest(red: 0.1, green: 0.7, blue: 0.2) == .green
                     && T.nearest(red: 0.1, green: 0.3, blue: 0.9) == .blue && T.nearest(red: 0.55, green: 0.2, blue: 0.8) == .purple
                     && T.nearest(red: 0.9, green: 0.2, blue: 0.5) == .pink,
                     "palette: saturated pasted colours snap to the nearest name")
        suite.expect(ScratchpadHighlight.nearest(red: 1, green: 1, blue: 1) == nil
                     && ScratchpadHighlight.nearest(red: 0.95, green: 0.95, blue: 0.95) == nil
                     && ScratchpadHighlight.nearest(red: 1, green: 0.95, blue: 0.4) == .yellow
                     && ScratchpadHighlight.nearest(red: 0.7, green: 0.9, blue: 0.75) == .green,
                     "palette: white and grey backgrounds are no highlight")
        suite.expect(T.nearest(red: .nan, green: 0, blue: 0) == nil, "palette: a non-finite colour is ignored")
    }

    // MARK: 10. Paste

    private static func attributed(_ pieces: [(String, [NSAttributedString.Key: Any])]) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for (text, attributes) in pieces { result.append(NSAttributedString(string: text, attributes: attributes)) }
        return result
    }

    private static func paste(_ suite: TestSuite) {
        let body = NSFont(name: "Helvetica", size: 12)!
        let heading = NSFontManager.shared.convert(NSFont(name: "Helvetica", size: 24)!, toHaveTrait: .boldFontMask)
        let red = NSColor(srgbRed: 0.85, green: 0.1, blue: 0.1, alpha: 1)
        let fixture = attributed([
            ("Big red title\n", [.font: heading, .foregroundColor: red]),
            ("Plain black body text and ", [.font: body, .foregroundColor: NSColor.black, .backgroundColor: NSColor.white]),
            ("a link", [.font: body, .link: URL(string: "https://example.com/page")!,
                        .foregroundColor: NSColor.blue, .underlineStyle: NSUnderlineStyle.single.rawValue]),
            (" and ", [.font: body]),
            ("bad link", [.font: body, .link: "javascript:alert(1)"]),
            (" end.", [.font: body, .strikethroughStyle: NSUnderlineStyle.single.rawValue]),
        ])
        // Through real RTF, as a paste from another app arrives.
        guard let rtf = try? fixture.data(from: NSRange(location: 0, length: fixture.length),
                                          documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]),
              let fromRTF = NSAttributedString(rtf: rtf, documentAttributes: nil) else {
            suite.expect(false, "paste: the RTF fixture builds")
            return
        }
        for (label, source) in [("direct", fixture), ("RTF", fromRTF)] {
            let rich = Rich(normalizing: source, bodySize: 12)
            suite.expect(rich.string == "Big red title\nPlain black body text and a link and bad link end.",
                         "paste (\(label)): the words are all there: \(rich.string.debugDescription)")
            suite.expect(rich.blocks.first?.kind == .h1 && rich.blocks.count == 1,
                         "paste (\(label)): 24 pt text over 12 pt body becomes h1: \(describe(rich))")
            suite.expect(rich.spans.first?.start == 0 && rich.spans.first?.length == 13
                         && rich.spans.first?.inline.bold == true && rich.spans.first?.inline.color == .red,
                         "paste (\(label)): the title is bold and red: \(describe(rich))")
            let tail = rich.spans.dropFirst()
            suite.expect(tail.allSatisfy { $0.inline.color == nil && $0.inline.highlight == nil && !$0.inline.bold },
                         "paste (\(label)): black on white becomes default ink and no highlight: \(describe(rich))")
            let links = rich.spans.compactMap(\.inline.link)
            suite.expect(links == ["https://example.com/page"],
                         "paste (\(label)): the https link stays and the javascript: link is dropped: \(links)")
            suite.expect(rich.spans.contains { $0.inline.strike }
                         && !rich.spans.contains { $0.inline.underline },
                         "paste (\(label)): strike kept, a link's underline is not stored as underline")
        }

        // Fonts, sizes and families are not kept: two different fonts give the same note.
        let twoFonts = attributed([("one ", [.font: NSFont(name: "Times New Roman", size: 18)!]),
                                   ("two", [.font: NSFont(name: "Courier New", size: 9)!])])
        let fontless = Rich(normalizing: twoFonts)
        suite.expect(fontless.string == "one two" && describe(fontless) == "S[c@4+3] B[]",
                     "paste: font families and sizes are dropped, monospace becomes code: \(describe(fontless))")

        // An image attachment is dropped.
        let withImage = NSMutableAttributedString(string: "before ")
        withImage.append(NSAttributedString(attachment: NSTextAttachment()))
        withImage.append(NSAttributedString(string: " after"))
        suite.expect(Rich(normalizing: withImage).string == "before  after", "paste: an image attachment is dropped")

        // A list with marker text, as RTF and HTML import produce it.
        let bulletStyle = NSMutableParagraphStyle()
        bulletStyle.textLists = [NSTextList(markerFormat: .disc, options: 0)]
        let nestedStyle = NSMutableParagraphStyle()
        nestedStyle.textLists = [NSTextList(markerFormat: .disc, options: 0), NSTextList(markerFormat: .circle, options: 0)]
        let numberStyle = NSMutableParagraphStyle()
        numberStyle.textLists = [NSTextList(markerFormat: .decimal, options: 0)]
        let list = attributed([("\t\u{2022}\tOne\n", [.paragraphStyle: bulletStyle]),
                               ("\t\u{25E6}\tNested\n", [.paragraphStyle: nestedStyle]),
                               ("\t1.\tFirst\n", [.paragraphStyle: numberStyle]),
                               ("\t2.\tSecond", [.paragraphStyle: numberStyle])])
        let listed = Rich(normalizing: list)
        suite.expect(listed.string == "One\nNested\nFirst\nSecond"
                     && describe(listed) == "S[] B[bullet0@0+3, bullet1@4+6, numbered0@11+5, numbered0@17+6]",
                     "paste: list items lose their marker text and become bullets and numbers: \(describe(listed)) \(listed.string.debugDescription)")

        // A real HTML list through the system importer.
        let html = "<html><body><p>Intro</p><ul><li>Alpha</li><li>Beta <b>bold</b></li></ul></body></html>"
        if let imported = try? NSAttributedString(data: Data(html.utf8),
                                                  options: [.documentType: NSAttributedString.DocumentType.html,
                                                            .characterEncoding: String.Encoding.utf8.rawValue],
                                                  documentAttributes: nil) {
            let rich = Rich(normalizing: imported)
            suite.expect(rich.string.hasPrefix("Intro\nAlpha\nBeta bold") && rich.blocks.map(\.kind) == [.bullet, .bullet]
                         && rich.spans.contains { $0.inline.bold },
                         "paste: an HTML list becomes bullets: \(rich.string.debugDescription) \(describe(rich))")
        } else {
            suite.expect(false, "paste: the system HTML importer ran")
        }

        // Tables become tab-separated text.
        let table = NSTextTable()
        table.numberOfColumns = 2
        func cell(_ row: Int, _ column: Int) -> NSMutableParagraphStyle {
            let block = NSTextTableBlock(table: table, startingRow: row, rowSpan: 1, startingColumn: column, columnSpan: 1)
            let style = NSMutableParagraphStyle()
            style.textBlocks = [block]
            return style
        }
        let grid = attributed([("A1\n", [.paragraphStyle: cell(0, 0)]), ("B1\n", [.paragraphStyle: cell(0, 1)]),
                               ("A2\n", [.paragraphStyle: cell(1, 0)]), ("B2\n", [.paragraphStyle: cell(1, 1)])])
        suite.expect(Rich(normalizing: grid).string == "A1\tB1\nA2\tB2", "paste: a table becomes tab-separated text: \(Rich(normalizing: grid).string.debugDescription)")

        // Soft breaks and odd separators become lines, nothing else changes.
        suite.expect(Rich(normalizing: NSAttributedString(string: "a\u{2028}b\u{0B}c\r\nd")).string == "a\nb\nc\nd",
                     "paste: line and paragraph separators become line breaks")
    }

    // MARK: Bridge

    private static func bridge(_ suite: TestSuite) {
        let rich = Rich(string: "Title\nbold link\n- item\ncode\nlast",
                        spans: [.init(start: 6, length: 4, inline: .init(bold: true, color: .purple)),
                                .init(start: 11, length: 4, inline: .init(italic: true, link: "https://example.com", highlight: .green))],
                        blocks: [.init(start: 0, length: 5, style: .init(kind: .h1)),
                                 .init(start: 16, length: 6, style: .init(kind: .bullet, depth: 1)),
                                 .init(start: 23, length: 4, style: .init(kind: .code))]).sanitized()
        let style = ScratchpadRichStyle(font: NSFont.systemFont(ofSize: 14), surface: .dark)
        let rendered = rich.attributedString(style: style)
        suite.expect(rendered.string == rich.string, "bridge: the rendering has the same string")
        let boldColour = rendered.attribute(.foregroundColor, at: 7, effectiveRange: nil) as? NSColor
        suite.expect(boldColour?.usingColorSpace(.sRGB).map { Int(($0.redComponent * 255).rounded()) } == 0xC9,
                     "bridge: a purple run draws in the dark-surface shade")
        suite.expect(rendered.attribute(.link, at: 12, effectiveRange: nil) as? URL == URL(string: "https://example.com"),
                     "bridge: links render as links")
        suite.expect(Rich(reading: rendered) == rich, "bridge: reading the rendering back gives the same note: \(describe(Rich(reading: rendered)))")
        // Display attributes never leak back: restyle with another font and surface.
        let other = rich.attributedString(style: ScratchpadRichStyle(font: NSFont.monospacedSystemFont(ofSize: 20, weight: .bold), surface: .light))
        suite.expect(Rich(reading: other) == rich, "bridge: fonts and colours are never read back")
        // An editor's plain text reads as plain.
        suite.expect(Rich(reading: NSAttributedString(string: "just text")) == Rich(string: "just text"),
                     "bridge: unmarked text reads as plain")
        suite.expect(Rich(reading: NSAttributedString(string: "a\n"), lastLine: .init(kind: .bullet)).blocks.map(\.kind) == [.bullet],
                     "bridge: an empty last line takes the style the editor reports for it")
    }

    // MARK: Format bar rules

    private static func marks(_ suite: TestSuite) {
        let base = Rich(string: "alpha beta\ngamma")
        func after(_ rich: Rich, _ mark: ScratchpadRichMark, _ location: Int, _ length: Int) -> ScratchpadRichEdit {
            rich.applying(mark, selection: NSRange(location: location, length: length))
        }
        let bold = after(base, .bold, 0, 5)
        suite.expect(describe(bold.rich) == "S[b@0+5] B[]" && bold.selection == NSRange(location: 0, length: 5),
                     "marks: bold over a selection")
        suite.expect(describe(after(bold.rich, .bold, 0, 5).rich) == "S[] B[]", "marks: bold again toggles it off")
        suite.expect(describe(after(bold.rich, .bold, 0, 10).rich) == "S[b@0+10] B[]",
                     "marks: a selection only partly bold turns bold on for all of it")
        suite.expect(describe(after(bold.rich, .italic, 2, 6).rich) == "S[b@0+2, bi@2+3, i@5+3] B[]",
                     "marks: a second mark merges with the first where they overlap")
        suite.expect(describe(after(base, .underline, 11, 5).rich) == "S[u@11+5] B[]", "marks: underline on the second line")
        let coloured = after(base, .color(.red), 0, 5)
        suite.expect(describe(coloured.rich) == "S[{red}@0+5] B[]", "marks: text colour")
        suite.expect(describe(after(coloured.rich, .color(nil), 0, 5).rich) == "S[] B[]", "marks: Default colour clears it")
        suite.expect(describe(after(coloured.rich, .highlight(.pink), 0, 5).rich) == "S[{red}[pink]@0+5] B[]",
                     "marks: highlight joins the colour")
        // A collapsed caret changes the typing attributes, not the note.
        let caret = after(base, .bold, 5, 0)
        suite.expect(caret.rich == base && caret.typing?.bold == true, "marks: no selection sets the typing attributes")
        suite.expect(after(base, .color(.green), 5, 0).typing?.color == .green && after(base, .highlight(.blue), 5, 0).typing?.highlight == .blue,
                     "marks: colour and highlight with no selection set the typing attributes")
        // Links.
        suite.expect(describe(after(base, .link("https://example.com"), 0, 5).rich) == "S[<https://example.com>@0+5] B[]", "marks: link")
        suite.expect(after(base, .link("javascript:alert(1)"), 0, 5).rich == base, "marks: a javascript: link is refused")
        suite.expect(after(base, .link("file:///etc/passwd"), 0, 5).rich == base, "marks: a file: link is refused")
        suite.expect(after(after(base, .link("https://a.example"), 0, 5).rich, .link(nil), 0, 5).rich == base, "marks: removing a link")
        // Blocks.
        suite.expect(describe(after(base, .heading, 0, 0).rich) == "S[] B[h10@0+10]", "marks: heading starts at h1")
        let h1 = after(base, .heading, 0, 0).rich
        suite.expect(describe(after(h1, .heading, 0, 0).rich) == "S[] B[h20@0+10]"
                     && describe(after(after(h1, .heading, 0, 0).rich, .heading, 0, 0).rich) == "S[] B[h30@0+10]"
                     && after(after(after(h1, .heading, 0, 0).rich, .heading, 0, 0).rich, .heading, 0, 0).rich == base,
                     "marks: heading cycles h1, h2, h3, plain")
        suite.expect(describe(after(base, .bullet, 0, 16).rich) == "S[] B[bullet0@0+10, bullet0@11+5]", "marks: bullets over two lines")
        suite.expect(after(after(base, .bullet, 0, 16).rich, .bullet, 0, 16).rich == base, "marks: bullets toggle off")
        suite.expect(describe(after(after(base, .bullet, 0, 0).rich, .numbered, 0, 0).rich) == "S[] B[numbered0@0+10]",
                     "marks: numbered replaces bullet")
        suite.expect(describe(after(base, .task, 11, 0).rich) == "S[] B[task0@11+5]", "marks: task")
        suite.expect(describe(after(base, .quote, 0, 0).rich) == "S[] B[quote1@0+10]", "marks: quote starts at depth 1")
        suite.expect(describe(after(base, .codeBlock, 0, 16).rich) == "S[] B[code0@0+16]", "marks: a code block merges the selected lines")
        suite.expect(after(after(base, .codeBlock, 0, 16).rich, .codeBlock, 0, 16).rich == base, "marks: code block toggles off")
        suite.expect(describe(after(base, .bullet, 0, 11).rich) == "S[] B[bullet0@0+10]",
                     "marks: a selection ending right after a newline does not touch the next line")
        // Task click.
        let task = after(base, .task, 11, 0).rich
        suite.expect(describe(task.togglingTask(atLineStart: 11)!) == "S[] B[task0x@11+5]"
                     && task.togglingTask(atLineStart: 11)!.togglingTask(atLineStart: 11) == task
                     && task.togglingTask(atLineStart: 0) == nil,
                     "marks: clicking a task box toggles it, and only a task")
        // Clear formatting.
        let busy = after(after(after(base, .bold, 0, 10).rich, .color(.red), 0, 10).rich, .heading, 0, 0).rich
        let cleared = after(busy, .clear, 0, 10)
        suite.expect(cleared.rich == base, "marks: clear formatting removes inline marks and the block style: \(describe(cleared.rich))")
        // State for the bar.
        suite.expect(bold.rich.isActive(.bold, selection: NSRange(location: 0, length: 5))
                     && !bold.rich.isActive(.bold, selection: NSRange(location: 0, length: 10))
                     && !bold.rich.isActive(.italic, selection: NSRange(location: 0, length: 5))
                     && h1.isActive(.heading, selection: NSRange(location: 0, length: 0))
                     && coloured.rich.isActive(.color(.red), selection: NSRange(location: 1, length: 2)),
                     "marks: isActive reflects the selection")
        // A selection past the end is clamped, never a crash.
        suite.expect(after(base, .bold, 500, 20).rich == base && after(base, .bold, -4, 500).rich.spans.first?.length == base.utf16Count,
                     "marks: an out-of-range selection is clamped")
        suite.expect(Rich().applying(.bullet, selection: NSRange(location: 0, length: 0)).rich.blocks.count == 1,
                     "marks: a bullet on an empty note makes an empty bullet")
    }

    // MARK: Setting

    private static func setting(_ suite: TestSuite) {
        suite.expect(DefaultsKey.luskoScratchpadTextFormat == "mixerScratchpadTextFormat",
                     "setting: the key name")
        suite.expect((Defaults.registeredDefaults[DefaultsKey.luskoScratchpadTextFormat] as? String) == "rich",
                     "setting: rich is the registered default")
        suite.expect(ScratchpadTextFormat.sanitized(nil) == .rich && ScratchpadTextFormat.sanitized("bogus") == .rich
                     && ScratchpadTextFormat.sanitized("markdown") == .markdown && ScratchpadTextFormat.sanitized("rich") == .rich,
                     "setting: unknown values read as rich")
        suite.expect(SettingsBackupSupport.exportKeys().contains(DefaultsKey.luskoScratchpadTextFormat)
                     && !LuskoSettingsBundle.includesDefaultsKey(DefaultsKey.luskoScratchpadTextFormat),
                     "setting: the choice travels with a settings backup (through the registered-defaults path, once)")
        let suiteName = "com.vorssaint.tests.scratchpad.format.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        // Deliberately no `register(defaults:)`: the registration domain is process-wide and would leak into other suites.
        suite.expect(defaults.string(forKey: DefaultsKey.luskoScratchpadTextFormat) == nil
                     && ScratchpadTextFormat.sanitized(defaults.string(forKey: DefaultsKey.luskoScratchpadTextFormat)) == .rich,
                     "setting: an install that never chose reads rich")
    }
}

extension ScratchpadRichText {
    /// The source as the converter sees it (line endings normalised).
    static func normalizedForTest(_ source: String) -> String {
        ScratchpadMarkdownImport.normalizedLineEndings(source)
    }
}
