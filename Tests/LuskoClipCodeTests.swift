// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R11 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.9, §6.2 RM30, S13): the native code tokenizer, the language guess, the eight themes, rows carrying
// tokens, and Treat as text. Called from `LuskoClipBrowserTests.run`, so `./build.sh --test-suite=lusko-clip-browser` runs it. Every expectation is a hand-worked
// value, never derived from the table it pins. The mutation record is `Tests/LuskoClipBrowserMutations.sh` (RM30).

import AppKit
import Foundation

enum LuskoClipCodeTests {
    typealias Browser = LuskoClipBrowserTests

    /// Starts every case and returns how many it started, so the browser suite can count them.
    static func run(_ suite: TestSuite) -> Int {
        var ran = 0
        func named(_ name: String, _ body: @escaping () -> Void) { ran += 1; suite.run(name, body) }

        named("ClipCode.seventeenLanguagesAreGuessed") { seventeenLanguagesAreGuessed(suite) }
        named("ClipCode.proseAndNoiseAreNoLanguage") { proseAndNoiseAreNoLanguage(suite) }
        named("ClipCode.everyKindIsFound") { everyKindIsFound(suite) }
        named("ClipCode.eachLanguageColoursItsOwnShapes") { eachLanguageColoursItsOwnShapes(suite) }
        named("ClipCode.openFormsCarryToTheNextLine") { openFormsCarryToTheNextLine(suite) }
        named("ClipCode.onlyTheFirstFiveHundredCharactersAreRead") { onlyTheFirstFiveHundredCharactersAreRead(suite) }
        named("ClipCode.themesHoldContrast") { themesHoldContrast(suite) }
        named("ClipCode.themesAreEightAndDistinct") { themesAreEightAndDistinct(suite) }
        named("ClipCode.rowsCarryTokensFromTheStore") { rowsCarryTokensFromTheStore(suite) }
        named("ClipCode.optionsDefaultAndFallBack") { optionsDefaultAndFallBack(suite) }
        named("ClipCode.treatAsTextIsOnlyForOneCodeRow") { treatAsTextIsOnlyForOneCodeRow(suite) }
        named("ClipCode.cardFaceCarriesTheRuns") { cardFaceCarriesTheRuns(suite) }
        named("ClipCode.sixtyRowsTokenizeUnderFiveMilliseconds") { sixtyRowsTokenizeUnderFiveMilliseconds(suite) }
        return ran
    }

    // MARK: Fixtures

    /// One snippet per language the page shows, each the kind of thing a person copies.
    static let samples: [(id: String, text: String)] = [
        ("css", ".card:hover {\n  color: #fff;\n  margin: 0 auto;\n  padding: 12px 16px; /* inner */\n}\n@media (max-width: 600px) { .card { display: none } }"),
        ("swift", "import SwiftUI\n\nstruct ContentView: View {\n    @State private var count = 0\n    var body: some View {\n        Button(\"Tap \\(count)\") { count += 1 }\n    }\n}"),
        ("html", "<!DOCTYPE html>\n<html lang=\"en\">\n<body>\n  <div class=\"box\"><a href=\"/x\">Hi</a></div>\n</body>\n</html>"),
        ("python", "def greet(name):\n    \"\"\"Say hi.\"\"\"\n    if name is None:\n        return None  # nothing\n    print(f\"hello {name}\")\n    return len(name) + 42"),
        ("typescript", "export interface User {\n  id: number;\n  name: string;\n}\nconst load = async (id: number): Promise<User> => {\n  return fetch(`/u/${id}`).then(r => r.json());\n};"),
        ("go", "package main\n\nimport \"fmt\"\n\nfunc main() {\n\tx := 42\n\tif err != nil {\n\t\tfmt.Println(\"hi\", x)\n\t}\n}"),
        ("rust", "use std::collections::HashMap;\n\npub fn count(words: &[&str]) -> HashMap<String, u32> {\n    let mut m = HashMap::new();\n    for w in words { *m.entry(w.to_string()).or_insert(0) += 1; }\n    println!(\"done\");\n    m\n}"),
        ("java", "import java.util.List;\n\npublic class Main {\n    @Override\n    public static void main(String[] args) {\n        System.out.println(\"hi\");\n    }\n}"),
        ("csharp", "using System;\n\nnamespace Demo {\n    public class Point {\n        public int X { get; set; }\n        static void Main() { Console.WriteLine(\"hi\"); }\n    }\n}"),
        ("cpp", "#include <iostream>\n#include <vector>\n\nint main() {\n    std::vector<int> v{1, 2, 3};\n    for (auto x : v) std::cout << x << std::endl;\n    return 0;\n}"),
        ("ruby", "class Greeter\n  attr_accessor :name\n  def initialize(name)\n    @name = name\n  end\n  def hi\n    puts \"hello #{@name}\"\n  end\nend"),
        ("php", "<?php\nnamespace App;\n\nclass User {\n    public function name() {\n        return $this->name;\n    }\n}\necho \"hi\";"),
        ("kotlin", "data class User(val id: Int, val name: String)\n\nfun main() {\n    val u = User(1, \"Max\")\n    println(u.name ?: \"none\")\n}"),
        ("sql", "SELECT u.id, COUNT(*) AS n\nFROM users u\nJOIN orders o ON o.user_id = u.id\nWHERE u.active = 1\nGROUP BY u.id\nORDER BY n DESC;"),
        ("bash", "#!/bin/bash\nset -e\nfor f in *.txt; do\n  if [[ -f \"$f\" ]]; then echo \"$f\" | grep -c foo; fi\ndone"),
        ("yaml", "name: build\non:\n  push:\n    branches: [main]\njobs:\n  test:\n    runs-on: ubuntu-latest\n    timeout-minutes: 30\n    steps:\n      - run: \"make test\" # go\n      - uses: actions/checkout@v4"),
        ("json", "{\n  \"name\": \"mixer\",\n  \"version\": \"1.2.0\",\n  \"private\": true,\n  \"deps\": [\"a\", \"b\"]\n}"),
    ]

    private typealias Kind = LuskoClipCodeKind

    /// The text of each run in `line`, with its kind, so a case reads as the colouring it expects.
    private static func runs(_ line: String, _ language: String?) -> [String] {
        let units = Array(line.utf16)
        return (LuskoClipCodeTokens.lines(excerpt: line, language: language).first ?? []).map { "\(String(decoding: units[$0.start..<($0.start + $0.length)], as: UTF16.self)):\($0.kind)" }
    }

    // MARK: S13: the 17 languages

    private static func seventeenLanguagesAreGuessed(_ suite: TestSuite) {
        suite.expect(LuskoClipCodeLanguages.ids == ["swift", "python", "typescript", "go", "rust", "java", "csharp", "cpp", "ruby", "php", "kotlin", "sql", "bash", "yaml", "json", "css", "html"],
                     "the page's 17 languages have a table, got \(LuskoClipCodeLanguages.ids)")
        suite.expect(samples.count == 17 && Set(samples.map(\.id)).count == 17, "a sample for each")
        for sample in samples {
            suite.expect(LuskoClipCodeTokens.guess(sample.text) == sample.id, "the \(sample.id) snippet is guessed as \(sample.id), got \(LuskoClipCodeTokens.guess(sample.text) ?? "nil")")
            let tokens = LuskoClipCodeTokens.lines(excerpt: sample.text, language: sample.id)
            suite.expect(tokens.count == sample.text.split(separator: "\n", omittingEmptySubsequences: false).count, "\(sample.id): one entry per line")
            let kinds = Set(tokens.flatMap { $0.map(\.kind) })
            suite.expect(kinds.count >= 3, "\(sample.id) renders in at least three colours, got \(kinds)")
        }
    }

    private static func proseAndNoiseAreNoLanguage(_ suite: TestSuite) {
        suite.expect(LuskoClipCodeTokens.guess("Please send me the invoice when you get a chance, thanks so much for your help.") == nil, "prose names no language")
        suite.expect(LuskoClipCodeTokens.guess("") == nil, "empty names no language")
        suite.expect(LuskoClipCodeTokens.guess("x = 1") == nil, "one assignment is not enough to name a language")
        // Nil still scans, with the generic table.
        suite.expect(runs("if x { return 1 } // done", nil) == ["if:keyword", "return:keyword", "1:number", "// done:comment"], "no language scans generically, got \(runs("if x { return 1 } // done", nil))")
    }

    // MARK: The scanner

    private static func everyKindIsFound(_ suite: TestSuite) {
        suite.expect(runs("let n = 42 // count", "swift") == ["let:keyword", "42:number", "// count:comment"], "swift keyword, number, comment, got \(runs("let n = 42 // count", "swift"))")
        suite.expect(runs("print(\"a\\\"b\", 3.5)", "python") == ["print:call", "\"a\\\"b\":string", "3.5:number"], "an escaped quote does not end the string, got \(runs("print(\"a\\\"b\", 3.5)", "python"))")
        suite.expect(runs("let x: String = foo()", "swift") == ["let:keyword", "String:type", "foo:call"], "a type and a call, got \(runs("let x: String = foo()", "swift"))")
        suite.expect(runs("x = 0xFF + 1_000", "python") == ["0xFF:number", "1_000:number"], "hex and grouped numbers, got \(runs("x = 0xFF + 1_000", "python"))")
        suite.expect(runs("name2 = value", "python").isEmpty, "a word with a digit in it is one word, not a number")
        suite.expect(runs("日本語 = 'é'", "python") == ["'é':string"], "non-ASCII offsets are UTF-16 units, got \(runs("日本語 = 'é'", "python"))")
    }

    private static func eachLanguageColoursItsOwnShapes(_ suite: TestSuite) {
        suite.expect(runs("# not a comment: #fff", "css").contains("#fff:number"), "css reads #fff as a colour")
        suite.expect(runs("a#b", "bash") == ["a:call"], "a hash inside a word is not a comment, got \(runs("a#b", "bash"))")
        suite.expect(runs("echo hi # tail", "bash") == ["echo:call", "# tail:comment"], "bash command word and trailing comment, got \(runs("echo hi # tail", "bash"))")
        suite.expect(runs("ls -la | wc -l", "bash") == ["ls:call", "-la:type", "wc:call", "-l:type"], "a command after a pipe, and its flags, got \(runs("ls -la | wc -l", "bash"))")
        suite.expect(runs("fn f<'a>(x: &'a str)", "rust") == ["fn:keyword", "'a:type", "'a:type", "str:type"], "a Rust lifetime is not a string, got \(runs("fn f<'a>(x: &'a str)", "rust"))")
        suite.expect(runs("println!(\"x\")", "rust") == ["println:call", "\"x\":string"], "a Rust macro is a call, got \(runs("println!(\"x\")", "rust"))")
        suite.expect(runs("select Name from T -- why", "sql") == ["select:keyword", "from:keyword", "-- why:comment"], "sql keywords in any case, got \(runs("select Name from T -- why", "sql"))")
        suite.expect(runs("  \"id\": 7,", "json") == ["\"id\":type", "7:number"], "a json key is a type and its value is a number, got \(runs("  \"id\": 7,", "json"))")
        suite.expect(runs("- name: don't # note", "yaml") == ["name:type", "# note:comment"], "yaml key, an apostrophe that opens nothing, a comment, got \(runs("- name: don't # note", "yaml"))")
        suite.expect(runs("<a href=\"/x\">", "html") == ["a:keyword", "href:type", "\"/x\":string"], "html tag, attribute, value, got \(runs("<a href=\"/x\">", "html"))")
        suite.expect(runs("color: red; margin: 4px", "css") == ["color:call", "margin:call", "4px:number"], "css properties and a unit, got \(runs("color: red; margin: 4px", "css"))")
        suite.expect(runs("@Override void f()", "java") == ["@Override:keyword", "void:keyword", "f:call"], "an annotation is one keyword, got \(runs("@Override void f()", "java"))")
        suite.expect(runs("#include <x>", "cpp") == ["#include:keyword"], "a directive is one keyword, got \(runs("#include <x>", "cpp"))")
        suite.expect(runs("echo $name", "php") == ["echo:keyword"], "a php variable stays plain, got \(runs("echo $name", "php"))")
    }

    private static func openFormsCarryToTheNextLine(_ suite: TestSuite) {
        let block = LuskoClipCodeTokens.lines(excerpt: "a /* one\ntwo\nthree */ b\nc", language: "typescript")
        suite.expect(block[0] == [LuskoClipCodeToken(kind: .comment, start: 2, length: 6)] && block[1] == [LuskoClipCodeToken(kind: .comment, start: 0, length: 3)]
                     && block[2] == [LuskoClipCodeToken(kind: .comment, start: 0, length: 8)] && block[3].isEmpty, "a block comment runs across lines and stops where it closes, got \(block)")
        let triple = LuskoClipCodeTokens.lines(excerpt: "x = \"\"\"a\nb\"\"\"\ny", language: "python")
        suite.expect(triple[0] == [LuskoClipCodeToken(kind: .string, start: 4, length: 4)] && triple[1] == [LuskoClipCodeToken(kind: .string, start: 0, length: 4)] && triple[2].isEmpty,
                     "a triple-quoted string runs across lines, got \(triple)")
        let tag = LuskoClipCodeTokens.lines(excerpt: "<p\n  id=\"a\">\ntext", language: "html")
        suite.expect(tag[1].map(\.kind) == [.type, .string] && tag[2].isEmpty, "an html tag stays open across a line, got \(tag)")
        let gap = LuskoClipCodeTokens.lines(excerpt: "a /* one\n…\ntwo\nz", language: "typescript")
        suite.expect(gap.count == 4 && gap[1].isEmpty && gap[2].isEmpty, "a gap line has no tokens and ends an open comment, got \(gap)")
    }

    private static func onlyTheFirstFiveHundredCharactersAreRead(_ suite: TestSuite) {
        let line = "let aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa = 1"
        let excerpt = Array(repeating: line, count: 10).joined(separator: "\n")
        suite.expect(excerpt.count > 500, "the fixture is longer than 500")
        let tokens = LuskoClipCodeTokens.lines(excerpt: excerpt, language: "swift")
        let perLine = line.count + 1
        let covered = 500 / perLine + 1
        suite.expect(tokens.count == covered, "lines past the 500th character are not scanned: \(tokens.count) lines for \(covered) expected")
        suite.expect(tokens.prefix(covered - 1).allSatisfy { !$0.isEmpty }, "the lines before the cut are coloured")
        suite.expect(LuskoClipCodeTokens.maxCharacters == 500, "the cap is 500")
    }

    // MARK: RM30, G49: the themes

    private static func themesHoldContrast(_ suite: TestSuite) {
        suite.expect(LuskoClipCodeThemes.grounds.count == 12, "three panel grounds, each plain and lifted, each with and without the card's own fill, got \(LuskoClipCodeThemes.grounds.count)")
        for theme in LuskoClipCodeThemes.all {
            for kind in Kind.allCases {
                for ground in LuskoClipCodeThemes.grounds {
                    let ratio = theme.color(kind).contrast(with: ground)
                    suite.expect(ratio >= 4.5, "\(theme.name) \(kind) is \(String(format: "%.2f", ratio)):1 on a ground, under 4.5:1")
                }
            }
            suite.expect(LuskoClipCodeThemes.leastContrast(theme) >= 4.5, "\(theme.name)'s least contrast, plain ink included, holds 4.5:1")
        }
        // The check can fail: a dark token, and the panel's worst ground read back from the palette's own figures.
        let dim = LuskoClipCodeTheme(id: "dim", name: "Dim", keyword: LuskoClipPalette.RGB(0x777777), type: LuskoClipPalette.RGB(0xFFFFFF), call: LuskoClipPalette.RGB(0xFFFFFF),
                                     string: LuskoClipPalette.RGB(0xFFFFFF), number: LuskoClipPalette.RGB(0xFFFFFF), comment: LuskoClipPalette.RGB(0xFFFFFF))
        suite.expect(LuskoClipCodeThemes.leastContrast(dim) < 4.5, "a mid-grey keyword fails the check")
        let worst = LuskoClipCodeThemes.grounds.map(\.luminance).max() ?? 0
        suite.expect(worst > 0.09 && worst < 0.10, "the worst ground is the lifted frost over white, about 0.093, got \(worst)")
    }

    private static func themesAreEightAndDistinct(_ suite: TestSuite) {
        suite.expect(LuskoClipCodeThemes.all.map(\.id) == ["aurora", "ember", "lagoon", "orchid", "meadow", "citrus", "slate", "rose"], "eight themes, got \(LuskoClipCodeThemes.all.map(\.id))")
        suite.expect(LuskoClipCodeThemes.defaultID == "aurora" && LuskoClipCodeThemes.theme(id: nil).id == "aurora" && LuskoClipCodeThemes.theme(id: "nope").id == "aurora", "an unknown theme is Aurora")
        suite.expect(LuskoClipCodeThemes.theme(id: "rose").name == "Rose", "a theme is found by id")
        for theme in LuskoClipCodeThemes.all {
            let tokens = Kind.allCases.map { theme.color($0) }
            suite.expect(tokens.count == 6 && Set(tokens.map { "\($0.red),\($0.green),\($0.blue)" }).count == 6, "\(theme.name): six token kinds, six different colours")
        }
        suite.expect(Set(LuskoClipCodeThemes.all.map { "\($0.keyword.red),\($0.keyword.green),\($0.keyword.blue)" }).count == 8, "no two themes share a keyword colour")
    }

    // MARK: Rows carry tokens

    private static func rowsCarryTokensFromTheStore(_ suite: TestSuite) {
        Browser.withRig { rig in
            let python = samples[3].text
            let id = (try? rig.store.upsert(Browser.item(python, at: 0, column: "code")).id) ?? ""
            _ = try? rig.store.upsert(Browser.item("just words in a note", at: 1, column: "text"))
            _ = try? rig.store.upsert(Browser.item(String(repeating: "let value = 42 // padded line\n", count: 40), at: 2, column: "code"))
            let code = (try? rig.store.page(column: "code")) ?? []
            let text = (try? rig.store.page(column: "text")) ?? []
            suite.expect(code.count == 2 && text.count == 1, "the fixture landed, \(code.count) code and \(text.count) text rows")
            guard let row = code.first(where: { $0.id == id }) else { suite.expect(false, "the python row came back"); return }
            suite.expect(row.codeLanguage == "python", "the language was guessed once at insert, got \(row.codeLanguage ?? "nil")")
            let lines = row.excerpt?.split(separator: "\n", omittingEmptySubsequences: false).count ?? 0
            suite.expect(row.codeTokens?.count == lines && lines == 6, "a token array per excerpt line, \(row.codeTokens?.count ?? -1) for \(lines)")
            suite.expect(row.codeTokens?.first?.first == LuskoClipCodeToken(kind: .keyword, start: 0, length: 3), "def is the first run, got \(String(describing: row.codeTokens?.first))")
            suite.expect(text.first?.codeTokens == nil, "a text row carries no tokens")
            let long = code.first { $0.id != id }
            suite.expect((long?.codeTokens?.count ?? 0) == 6 && long?.codeTokens?[3].isEmpty == true, "a long body carries its excerpt's six lines, the gap line empty, got \(String(describing: long?.codeTokens))")
            let stored = try? rig.store.item(id: id)?.row.codeLanguage
            suite.expect(stored == "python", "the stored column holds the guess")
        }
    }

    private static func optionsDefaultAndFallBack(_ suite: TestSuite) {
        let name = "com.vorssaint.tests.mixer.clip.code.test.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: name) else { suite.expect(false, "a scratch defaults suite"); return }
        defer { defaults.removePersistentDomain(forName: name) }
        suite.expect(LuskoClipCodeOptions.themeKey == "mixer.clip.code.theme" && LuskoClipCodeOptions.fontKey == "mixer.clip.code.font" && LuskoClipCodeOptions.autoDetectKey == "mixer.clip.code.autoDetect",
                     "the keys a settings page binds to")
        suite.expect(LuskoClipCodeOptions.themeID(defaults) == "aurora" && LuskoClipCodeOptions.autoDetect(defaults), "nothing set: Aurora, detection on")
        defaults.set("ember", forKey: LuskoClipCodeOptions.themeKey)
        defaults.set(false, forKey: LuskoClipCodeOptions.autoDetectKey)
        suite.expect(LuskoClipCodeOptions.themeID(defaults) == "ember" && !LuskoClipCodeOptions.autoDetect(defaults), "set values are read")
        defaults.set("gone", forKey: LuskoClipCodeOptions.themeKey)
        suite.expect(LuskoClipCodeOptions.themeID(defaults) == "aurora", "a theme that no longer exists reads as Aurora")
        suite.expect(LuskoClipCodeOptions.font(size: 13, defaults).isFixedPitch, "the default font is monospaced")
        defaults.set("menlo", forKey: LuskoClipCodeOptions.fontKey)
        suite.expect(LuskoClipCodeOptions.font(size: 13, defaults).fontName == "Menlo-Regular", "Menlo is Menlo")
        defaults.set("not-a-font", forKey: LuskoClipCodeOptions.fontKey)
        suite.expect(LuskoClipCodeOptions.font(size: 13, defaults).isFixedPitch, "an unknown font falls back to a monospaced one")
        suite.expect(LuskoClipCodeOptions.fonts.map(\.id) == ["", "menlo", "monaco", "courier", "andale"], "five fonts offered")
    }

    // MARK: Treat as text, the card

    private static func treatAsTextIsOnlyForOneCodeRow(_ suite: TestSuite) {
        typealias Menu = LuskoClipItemMenu
        func row(_ column: String) -> LuskoClipRow {
            LuskoClipRow(id: "r", kind: .text, column: column, preview: "p", imageName: nil, imageWidth: nil, imageHeight: nil, sourceBundleID: nil, lastCopiedAt: Browser.base, pinnedAt: nil,
                         inHistory: true, inUpstream: false, hasRich: false, copyCount: 1, cleanURL: nil, colorRGBA: nil, excerpt: "p", pinLabel: nil, codeLanguage: nil)
        }
        suite.expect(Menu.entries(Menu.Facts(row: row("code"))) == [.paste, .copy, .preview, .separator, .pin, .addToCollection, .moveToColumn, .treatAsText, .separator, .delete],
                     "a code row offers Treat as text after Move to column, got \(Menu.entries(Menu.Facts(row: row("code"))))")
        suite.expect(!Menu.entries(Menu.Facts(row: row("text"))).contains(.treatAsText), "a text row has nothing to treat")
        suite.expect(!Menu.entries(Menu.Facts(row: row("code"), batchCount: 3)).contains(.treatAsText), "a batch is moved with Move to column")
        suite.expect(LuskoClipStrings.treatAsText == "Treat as text", "the action reads as the page's")
    }

    private static func cardFaceCarriesTheRuns(_ suite: TestSuite) {
        let excerpt = "def a():\n    pass\n…\n    return 1"
        var row = LuskoClipRow(id: "r", kind: .text, column: "code", preview: "def a():", imageName: nil, imageWidth: nil, imageHeight: nil, sourceBundleID: nil, lastCopiedAt: Browser.base,
                               pinnedAt: nil, inHistory: true, inUpstream: false, hasRich: false, copyCount: 1, cleanURL: nil, colorRGBA: nil, excerpt: excerpt, pinLabel: nil, codeLanguage: "python")
        row.codeTokens = LuskoClipCodeTokens.lines(excerpt: excerpt, language: "python")
        let entry = LuskoClipBrowserEntry(row: row)
        let face = LuskoClipCardFace.make(entry, firstPath: nil, isMissing: false, proposal: nil, address: nil)
        suite.expect(face.codeTokens.count == 4 && face.codeTokens[0].first?.kind == .keyword && face.codeTokens[2].isEmpty, "the face holds a run array per line, got \(face.codeTokens)")
        if case .code(let lines) = face.content { suite.expect(lines[2] == "...", "the gap line reads as three dots") } else { suite.expect(false, "a code row has code content") }
        row.codeTokens = nil
        suite.expect(LuskoClipCardFace.make(LuskoClipBrowserEntry(row: row), firstPath: nil, isMissing: false, proposal: nil, address: nil).codeTokens.isEmpty, "a row with no tokens draws plain")
    }

    // MARK: Timing

    private static func sixtyRowsTokenizeUnderFiveMilliseconds(_ suite: TestSuite) {
        let excerpts = (0..<60).map { index in
            LuskoClipExcerpt.make(body: String((samples[index % 17].text + "\n" + samples[(index + 5) % 17].text + "\n" + samples[(index + 9) % 17].text).prefix(500)))
        }
        suite.expect(excerpts.count == 60 && excerpts.allSatisfy { $0.contains("\n") }, "sixty multi-line excerpts")
        func time(_ body: () -> Int) -> (ms: Double, runs: Int) {
            var best = Double.infinity, runs = 0
            for _ in 0..<5 {
                let start = DispatchTime.now().uptimeNanoseconds
                runs = body()
                best = min(best, Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
            }
            return (best, runs)
        }
        let languages = excerpts.map { LuskoClipCodeTokens.guess($0) }
        // What a page read costs once rows hold their language (the guess is stored when a row is added).
        let stored = time { zip(excerpts, languages).reduce(0) { $0 + LuskoClipCodeTokens.lines(excerpt: $1.0, language: $1.1).reduce(0) { $0 + $1.count } } }
        // The worst case: a row stored before R11 has no language, so every read guesses it again.
        let cold = time { excerpts.reduce(0) { $0 + LuskoClipCodeTokens.lines(excerpt: $1, language: LuskoClipCodeTokens.guess($1)).reduce(0) { $0 + $1.count } } }
        print("ClipCode.timing: 60 code rows tokenize in \(String(format: "%.2f", stored.ms)) ms with a stored language, \(String(format: "%.2f", cold.ms)) ms guessing it too (\(stored.runs) runs)")
        suite.expect(stored.runs > 300 && cold.runs == stored.runs, "the timed work really tokenized, \(stored.runs) runs and \(cold.runs) cold")
        suite.expect(stored.ms < 5, "60 code rows tokenize in under 5 ms, took \(stored.ms) ms")
        suite.expect(cold.ms < 10, "even guessing every row's language stays under 10 ms, took \(cold.ms) ms")
    }
}
