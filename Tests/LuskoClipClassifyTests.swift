// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-Q, slice Q3: the Clipboard Organizer's classifier (docs/lusko/WPQ-CLIPBOARD.md §7, mutations Q42 to Q44).
// Part of `./build.sh --test-suite=lusko-clip-classify`.
//
// Every expectation is a hardcoded value, never derived from the constant it pins. The corpus floor in
// particular is two literals (85 and 15), not a function of the scorer, so weakening the scorer cannot move it.
//
// THE CORPUS (Tests/Fixtures/clip-classify-corpus.jsonl). Real text from third-party open-source packages that
// were already on the maintainer's machine: Python, Go and Ruby standard libraries, npm and Cargo packages,
// Homebrew documentation and scripts, the upstream app's own Swift, man pages, Perl and Python reference
// text. One JSON object per line: label ("code" or "text"), lines ("multi" = three or more, "single"), lang,
// split ("dev" or "holdout"), src (package-relative path, never an absolute one), text. The split is by
// SOURCE FILE, a stable hash of its path, so no file feeds both halves; only "dev" was ever used to set the
// scorer's threshold and weights. There is no clipboard content in it.
//
// BIAS, stated so nobody reads the figures as a promise: the prose is technical English documentation and is
// therefore more code-like than chat or email would be (false positives likely pessimistic); the code is
// whole-file windows, not what a person chooses to copy; windows that were mostly comment or docstring were
// excluded at mining time because that is prose living in a code file; non-English prose is absent; and the
// "single" stratum holds some shell-example output lines labelled code because they sat in a shell fence.

import Foundation

enum LuskoClipClassifyTests {
    private struct Row: Decodable {
        let id: Int
        let label: String
        let lines: String
        let lang: String
        let split: String
        let src: String
        let text: String
    }

    private static let corpusURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Fixtures/clip-classify-corpus.jsonl")

    private static let corpus: [Row] = {
        guard let data = try? String(contentsOf: corpusURL, encoding: .utf8) else { return [] }
        let decoder = JSONDecoder()
        return data.split(separator: "\n").compactMap { try? decoder.decode(Row.self, from: Data($0.utf8)) }
    }()

    private static func text(_ s: String) -> LuskoClipClassifyInput { LuskoClipClassifyInput(kind: .text, text: s) }
    private static func files(_ paths: [String]) -> LuskoClipClassifyInput { LuskoClipClassifyInput(kind: .files, filePaths: paths) }
    private static func column(_ s: String) -> LuskoClipColumn { LuskoClipClassifier.classify(text(s)).column }

    static func run(_ suite: TestSuite) {
        var cases = 0
        func check(_ name: String, _ body: () -> Void) { cases += 1; suite.run("ClipClassify.\(name)", body) }

        check("order_imageBeforeEverything") { orderImage(suite) }
        check("order_mediaFilesBeforeFiles") { orderMediaFiles(suite) }
        check("order_colorBeforeScore") { orderColor(suite) }
        check("order_linkBeforeScore") { orderLink(suite) }
        check("order_jsonBeforeScore") { orderJSON(suite) }
        check("textKinds") { plainText(suite) }
        check("readsOnlyTheFirst16KB") { readLimit(suite) }
        check("userColumnSticks") { userColumnSticks(suite) }
        check("versionBumpRelabelsOnlyOlderRows") { versionRelabel(suite) }
        check("corpusShape") { corpusShape(suite) }
        check("corpusIsPublicAndPrivateFree") { corpusIsClean(suite) }
        check("corpusFloor") { corpusFloor(suite, split: nil) }
        check("corpusFloorHoldout") { corpusFloor(suite, split: "holdout") }
        check("corpusSingleLineReport") { singleLineReport(suite) }
        check("sqlStatementIsCode") { sqlStatement(suite) }
        // A runner that silently dropped a case would still print TESTS OK.
        suite.expect(cases == 15, "ClipClassify ran 15 cases (ran \(cases))")
        suite.expect(corpus.count == 2_068, "the corpus loaded all 2068 rows (loaded \(corpus.count))")
        // R10: the 24 colour families, the converter, the format list and the relabel (RM28, RM29) are LuskoClipColorTests'.
        LuskoClipColorTests.run(suite)
    }

    /// R9: a four-line query had landed in Text because its first line read as prose. Capitalised statements are code; a lower-case sentence that happens to hold the same words is not.
    private static func sqlStatement(_ suite: TestSuite) {
        suite.expect(column("SELECT id, title FROM notes\nWHERE archived = 0\nORDER BY updated_at DESC\nLIMIT 20;") == .code, "the four-line SELECT is Code")
        suite.expect(column("UPDATE users SET name = 'b'\nWHERE id = 1;") == .code, "a two-line UPDATE is Code")
        suite.expect(column("Please select the title from the notes where the date is today, and order them by name.") == .text, "a sentence with the same words is Text")
        suite.expect(column("I will select one from the list.\nThen we can talk about it over lunch.") == .text, "two lines of prose stay Text")
    }

    // MARK: Q42: the order is the contract

    private static func orderImage(_ suite: TestSuite) {
        // An image entry never reaches the text rules, even if it carries text that looks like code or a link.
        let image = LuskoClipClassifyInput(kind: .image, text: "https://example.com", filePaths: ["/x/readme.txt"])
        suite.expect(LuskoClipClassifier.classify(image).column == .media, "an image is Media whatever else the entry holds")
        let codey = LuskoClipClassifyInput(kind: .image, text: "let x = 1;")
        suite.expect(LuskoClipClassifier.classify(codey).column == .media, "an image with code-looking text is still Media")
    }

    private static func orderMediaFiles(_ suite: TestSuite) {
        suite.expect(LuskoClipClassifier.classify(files(["/a/photo.png", "/a/clip.mov"])).column == .media, "image and video files are Media")
        suite.expect(LuskoClipClassifier.classify(files(["/a/song.mp3"])).column == .media, "an audio file is Media")
        suite.expect(LuskoClipClassifier.classify(files(["/a/photo.HEIC"])).column == .media, "an image extension is read case-blind")
        suite.expect(LuskoClipClassifier.classify(files(["/a/photo.png", "/a/notes.txt"])).column == .file, "one non-media file makes the copy Files")
        suite.expect(LuskoClipClassifier.classify(files(["/a/report.pdf"])).column == .file, "a PDF is Files")
        suite.expect(LuskoClipClassifier.classify(files(["/a/folder"])).column == .file, "a path with no extension is Files")
        suite.expect(LuskoClipClassifier.classify(files([])).column == .file, "a files entry with no paths is Files, never Media")
        // The classifier names a file by its path only; a file that does not exist is judged by its extension.
        suite.expect(LuskoClipClassifier.classify(files(["/no/such/dir/ghost.jpg"])).column == .media, "no file read: a missing .jpg is Media")
    }

    private static func orderColor(_ suite: TestSuite) {
        // These also score as code (call or assignment shapes), so a color step placed after the score loses.
        for s in ["#ff8800", "#FFF", "rgb(12, 34, 56)", "hsl(200, 50%, 40%)", "Color(red: 0.1, green: 0.2, blue: 0.3)", "  #00ff00\n"] {
            suite.expect(column(s) == .color, "color: \(s.debugDescription)")
        }
        suite.expect(column("ff8800") != .color, "a bare RRGGBB is not a color (upstream rejects it on purpose)")
        suite.expect(column("oklch(0.7 0.1 200)") == .color, "OKLCH is read since classifier version 2 (R10)")
        suite.expect(column("paint it #ff8800 please") != .color, "a color inside a sentence is not a color item")
        suite.expect(LuskoClipClassifier.classify(text("#ff8800")).cleanURL == nil, "a color has no clean_url")
    }

    private static func orderLink(_ suite: TestSuite) {
        // The first scores as code on its own (trailing `;`), so a link step after the score loses.
        suite.expect(column("https://example.com/a?x=1&y=2;") == .link, "a URL ending in a semicolon is still one URL")
        suite.expect(column("https://example.com/path/to/a_b?x=1&y=(2)") == .link, "a URL with an underscore and parentheses is a link")
        suite.expect(column("https://example.com/api/v1/items?id=3&sort=asc") == .link, "a plain URL is a link")
        suite.expect(column("http://example.com") == .link, "http is a link")
        suite.expect(column("https://example.com\nhttps://example.org/a_b.html") == .link, "every line a URL is a link")
        suite.expect(column("https://example.com\n\n  https://example.org  \n") == .link, "blank lines and padding are ignored")
        suite.expect(column("https://example.com\nand then some words") == .text, "one non-URL line spoils it")
        suite.expect(column("see https://example.com for details") == .text, "a URL inside a sentence is text")
        suite.expect(column("ftp://example.com/file") != .link, "only http and https are links")
        suite.expect(column("example.com") != .link, "a bare host is not a link")
        let single = LuskoClipClassifier.classify(text("https://example.com/a?b=1"))
        suite.expect(single.cleanURL == "https://example.com/a?b=1", "clean_url holds the link as shown")
        let several = LuskoClipClassifier.classify(text("https://example.com/first\nhttps://example.org/second"))
        suite.expect(several.cleanURL == "https://example.com/first", "clean_url of a list is its first link")
    }

    private static func orderJSON(_ suite: TestSuite) {
        // The last three score as plain words, so a JSON step placed after the score loses.
        suite.expect(column("{\"a\": 1}") == .code, "an object is Code")
        suite.expect(column("[1, 2, 3]") == .code, "an array is Code")
        suite.expect(column("[ \"the quick brown fox jumps over the lazy dog\" ]") == .code, "an array of one sentence is Code")
        suite.expect(column("{\"note\": \"the quick brown fox jumps over the lazy dog\"}") == .code, "an object holding a sentence is Code")
        suite.expect(column("  {\n  \"k\": [true, null]\n}\n") == .code, "pretty-printed JSON is Code")
        suite.expect(column("42") == .text, "a bare number is not JSON the classifier claims")
        suite.expect(column("\"just a string\"") == .text, "a bare JSON string is text")
    }

    // MARK: Text and the 16 KB read

    private static func plainText(_ suite: TestSuite) {
        suite.expect(column("") == .text, "empty is Text")
        suite.expect(column("   \n\n  ") == .text, "whitespace is Text")
        suite.expect(column("Meet me at the station at noon, and bring the tickets.") == .text, "a sentence is Text")
        suite.expect(column("Dear team,\n\nThanks for the update. I will review the plan tomorrow\nand send my notes before the meeting.\n\nBest wishes") == .text, "a short note is Text")
        suite.expect(column("let x = 1;") == .code, "a statement is Code")
        suite.expect(column("func add(_ a: Int, _ b: Int) -> Int {\n    return a + b\n}") == .code, "a Swift function is Code")
        suite.expect(column("def add(a, b):\n    return a + b\n") == .code, "a Python function is Code")
        suite.expect(column("git commit -m \"fix\" && git push origin main") == .code, "a shell command is Code")
        suite.expect(column("<div class=\"a\">\n  <p>hello</p>\n</div>") == .code, "markup is Code")
        suite.expect(LuskoClipClassifier.classify(text("let x = 1;")).cleanURL == nil, "only links carry a clean_url")
        // Every pasteboard shape the classifier can be handed produces an answer, never a crash.
        for s in ["\u{0}", "\u{FFFD}", String(repeating: "{", count: 5_000), String(repeating: "😀", count: 9_000), "\r\n\r\n", "}"] {
            _ = LuskoClipClassifier.classify(text(s))
        }
        suite.expect(true, "odd inputs did not crash")
    }

    private static func readLimit(_ suite: TestSuite) {
        // 20 000 bytes of URLs followed by a line that is not one. Reading the whole text would say Text; the
        // 16 KB read never gets there.
        let urls = String(repeating: "https://example.com/a\n", count: 1_000)
        suite.expect(urls.utf8.count > 16_384 + 2_000, "the fixture is well past 16 KB")
        suite.expect(column(urls + "and then some words\n") == .link, "text past the first 16 KB is not read")
        // The same line inside the first 16 KB does decide it.
        suite.expect(column("and then some words\n" + urls) == .text, "text inside the first 16 KB is read")
        // A scalar cut in half at the boundary does not crash or change the answer for plain code.
        let euros = String(repeating: "€", count: 9_000)
        suite.expect(euros.utf8.count == 27_000 && 16_384 % 3 != 0, "the cut lands inside a 3-byte scalar")
        suite.expect(column(euros) == .text, "a boundary inside a multi-byte scalar still classifies")
        let code = String(repeating: "let value = compute(1, 2);\n", count: 2_000)
        suite.expect(column(code) == .code, "a large block of code is Code")
    }

    // MARK: Q43

    private static func userColumnSticks(_ suite: TestSuite) {
        let code = text("func add(_ a: Int, _ b: Int) -> Int {\n    return a + b\n}")
        suite.expect(LuskoClipClassifier.classify(code).column == .code, "baseline: the rules call it Code")
        suite.expect(LuskoClipClassifier.column(for: code, userColumn: nil) == .code, "no override: the rules decide")
        for chosen in LuskoClipColumn.allCases {
            suite.expect(LuskoClipClassifier.column(for: code, userColumn: chosen) == chosen, "an item moved to \(chosen.rawValue) stays there")
        }
        let link = text("https://example.com")
        suite.expect(LuskoClipClassifier.column(for: link, userColumn: .text) == .text, "a link moved to Text stays Text after reclassification")
        let image = LuskoClipClassifyInput(kind: .image)
        suite.expect(LuskoClipClassifier.column(for: image, userColumn: .file) == .file, "an image moved to Files stays there")
    }

    private static func versionRelabel(_ suite: TestSuite) {
        suite.expect(LuskoClipClassifier.version == 2, "the classifier version is 2: R10 widened the colour step")
        suite.expect(LuskoClipClassifier.needsRelabel(storedVersion: 0), "a row from an older version is relabelled")
        suite.expect(LuskoClipClassifier.needsRelabel(storedVersion: 1), "a version 1 row is relabelled for the colour families")
        suite.expect(!LuskoClipClassifier.needsRelabel(storedVersion: 2), "a row at the current version is left alone")
        suite.expect(!LuskoClipClassifier.needsRelabel(storedVersion: 3), "a row from a newer build is left alone")
        suite.expect(LuskoClipColumn.allCases.map(\.rawValue) == ["text", "code", "link", "file", "media", "color"], "the six stored column names")
    }

    // MARK: Q44: the corpus floor

    private static func corpusShape(_ suite: TestSuite) {
        func count(_ label: String, _ lines: String, _ split: String? = nil) -> Int {
            corpus.filter { $0.label == label && $0.lines == lines && (split == nil || $0.split == split) }.count
        }
        suite.expect(count("code", "multi") >= 700, "at least 700 multi-line code samples (have \(count("code", "multi")))")
        suite.expect(count("text", "multi") >= 450, "at least 450 multi-line prose samples (have \(count("text", "multi")))")
        suite.expect(count("code", "multi", "holdout") >= 140, "at least 140 multi-line code samples held out")
        suite.expect(count("text", "multi", "holdout") >= 90, "at least 90 multi-line prose samples held out")
        suite.expect(count("code", "single") >= 350 && count("text", "single") >= 350, "at least 350 single-line samples of each label")
        let langs = Set(corpus.filter { $0.label == "code" && $0.lines == "multi" }.map { $0.lang.hasPrefix("doc-fence") ? "doc-fence" : $0.lang })
        suite.expect(langs.count >= 14, "at least 14 languages or formats among multi-line code (have \(langs.count))")
        // Multi-line really means three or more non-blank lines; single means one.
        let badMulti = corpus.filter { $0.lines == "multi" && $0.text.split(separator: "\n").filter { !$0.allSatisfy(\.isWhitespace) }.count < 3 }
        suite.expect(badMulti.isEmpty, "every multi-line sample has at least three non-blank lines (\(badMulti.count) do not)")
        let badSingle = corpus.filter { $0.lines == "single" && $0.text.contains("\n") }
        suite.expect(badSingle.isEmpty, "every single-line sample is one line")
        suite.expect(Set(corpus.map(\.id)).count == corpus.count, "ids are unique")
        suite.expect(Set(corpus.map(\.text)).count == corpus.count, "no sample is repeated")
        // No source file feeds both halves.
        let devSources = Set(corpus.filter { $0.split == "dev" }.map(\.src))
        let holdSources = Set(corpus.filter { $0.split == "holdout" }.map(\.src))
        suite.expect(devSources.isDisjoint(with: holdSources), "dev and holdout draw on disjoint source files")
    }

    /// The fixture is public third-party text: no addresses, home paths, credentials or copyright lines.
    private static func corpusIsClean(_ suite: TestSuite) {
        // Built from parts so this file does not hold the name; NSUserName() adds whoever runs the suite.
        let maintainerNames = [["sgal", "lant"].joined(), ["gal", "lant"].joined(), NSUserName()].filter { $0.count >= 4 }
        let patterns: [(String, String)] = [
            ("an email address", #"[\w.+-]+@[\w-]+\.[\w.-]+"#),
            ("a home path", #"/Users/|/home/[a-z]"#),
            ("the maintainer's name or the local account name", "(?i)" + maintainerNames.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")),
            ("an AWS key", #"AKIA[0-9A-Z]{16}"#),
            ("a GitHub token", #"gh[pousr]_[A-Za-z0-9]{20,}"#),
            ("a Slack token", #"xox[bpas]-"#),
            ("a secret key prefix", #"sk-[A-Za-z0-9]{16,}"#),
            ("a private key block", #"-----BEGIN"#),
            ("a long opaque token", #"[A-Za-z0-9+/=_-]{40,}"#),
            ("credentials in a URL", #"://[^/\s]*:[^/\s@]*@"#),
            ("an IPv4 address", #"\b\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}\b"#),
            ("a copyright line", #"(?i)copyright|\(c\)|©"#),
        ]
        for (what, pattern) in patterns {
            let regex = try! NSRegularExpression(pattern: pattern)
            let hits = corpus.filter { regex.firstMatch(in: $0.text, range: NSRange(location: 0, length: ($0.text as NSString).length)) != nil }
            suite.expect(hits.isEmpty, "the corpus holds \(what) in \(hits.count) sample(s), first id \(hits.first?.id ?? 0)")
        }
        let absolute = corpus.filter { row in row.src.hasPrefix("/") || maintainerNames.contains(where: { row.src.contains($0) }) }
        suite.expect(absolute.isEmpty, "source labels are package-relative")
    }

    private static func measure(_ rows: [Row]) -> (hits: Int, codeTotal: Int, falsePositives: Int, proseTotal: Int) {
        var hits = 0, codeTotal = 0, fp = 0, proseTotal = 0
        for row in rows {
            let isCode = LuskoClipClassifier.classify(LuskoClipClassifyInput(kind: .text, text: row.text)).column == .code
            if row.label == "code" { codeTotal += 1; if isCode { hits += 1 } }
            else { proseTotal += 1; if isCode { fp += 1 } }
        }
        return (hits, codeTotal, fp, proseTotal)
    }

    /// Multi-line recall at least 85% and prose false positives at most 15%. The two numbers are literals: the
    /// comparison is in integers (hits * 100 >= 85 * total) so no rounding and nothing taken from the scorer.
    private static func corpusFloor(_ suite: TestSuite, split: String?) {
        let rows = corpus.filter { $0.lines == "multi" && (split == nil || $0.split == split) }
        let m = measure(rows)
        let label = split ?? "all"
        suite.expect(m.codeTotal >= 140 && m.proseTotal >= 90, "\(label): enough multi-line samples to mean something (\(m.codeTotal) code, \(m.proseTotal) prose)")
        suite.expect(m.hits * 100 >= 85 * m.codeTotal, "\(label): multi-line code recall \(m.hits)/\(m.codeTotal) is below 85%")
        suite.expect(m.falsePositives * 100 <= 15 * m.proseTotal, "\(label): prose called code \(m.falsePositives)/\(m.proseTotal) is above 15%")
        print(String(format: "  [corpus %@] multi-line: code recall %d/%d = %.1f%%, prose false positives %d/%d = %.1f%%",
                     label, m.hits, m.codeTotal, 100 * Double(m.hits) / Double(max(1, m.codeTotal)),
                     m.falsePositives, m.proseTotal, 100 * Double(m.falsePositives) / Double(max(1, m.proseTotal))))
    }

    /// Not a gate: the design (§7.2) expects 75 to 80% on one-liners, and this reports where we are. The two
    /// assertions are wide guard rails against a collapse, not targets.
    private static func singleLineReport(_ suite: TestSuite) {
        let m = measure(corpus.filter { $0.lines == "single" })
        suite.expect(m.hits * 100 >= 60 * m.codeTotal, "single-line code recall \(m.hits)/\(m.codeTotal) collapsed below 60%")
        suite.expect(m.falsePositives * 100 <= 25 * m.proseTotal, "single-line prose false positives \(m.falsePositives)/\(m.proseTotal) rose above 25%")
        print(String(format: "  [corpus single-line] code recall %d/%d = %.1f%%, prose false positives %d/%d = %.1f%%",
                     m.hits, m.codeTotal, 100 * Double(m.hits) / Double(max(1, m.codeTotal)),
                     m.falsePositives, m.proseTotal, 100 * Double(m.falsePositives) / Double(max(1, m.proseTotal))))
    }
}
