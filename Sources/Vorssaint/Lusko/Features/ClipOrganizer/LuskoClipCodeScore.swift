// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-Q, slice Q3. The code scorer behind the Code column (docs/lusko/WPQ-CLIPBOARD.md §7.2). Pure and
// Foundation-only: it looks at text and answers one question, "is this code or is it writing". It does
// not name a language, because nothing here highlights syntax.
//
// HOW IT SCORES. Every non-blank line earns code points (line endings such as `;` `{` `}`, a leading
// keyword, operators, call and assignment shapes, JSON / YAML / tag / shell-command shapes, symbol
// density) and prose points (a run of plain words, stop-words, a sentence ending). The line's value is
// its code points, capped, minus its prose points. The text's score is the mean line value plus a small
// bonus for regular indentation. At or above `threshold` it is code.
//
// WHAT IT IS NOT. A heuristic, and the corpus test (Tests/LuskoClipClassifyTests.swift) measures how good
// a heuristic. Prose signals are language-neutral first (a run of plain words with no code symbols) and
// stop-word based second; the stop-word list is English, so non-English prose leans on the first signal.
// No `NLLanguageRecognizer`: its answers move between OS releases and a classifier that must give the same
// column on every start cannot depend on that.

import Foundation

enum LuskoClipCodeScore {
    /// Score at or above which text is code. Tuned on the development half of the checked-in corpus only;
    /// the test pins the resulting accuracy with hardcoded floors, not this number.
    static let threshold = 0.20

    /// Lines beyond this many are not read; the 16 KB cap upstream of here already bounds the bytes.
    static let maxLines = 160

    static func isCode(_ text: String) -> Bool { score(text) >= threshold }

    static func score(_ text: String) -> Double {
        var total = 0.0, lines = 0, indented = 0, even = 0
        for raw in text.split(omittingEmptySubsequences: true, whereSeparator: { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }) {
            if lines >= maxLines { break }
            let line = Substring(raw)
            let (indent, trimmed) = strip(line)
            if trimmed.isEmpty { continue }
            lines += 1
            if indent >= 2 { indented += 1; if indent % 2 == 0 { even += 1 } }
            total += value(of: trimmed)
        }
        guard lines > 0 else { return 0 }
        var result = total / Double(lines)
        // Regular indentation across several lines is a structural habit, not a writing habit.
        if lines >= 3, Double(indented) >= 0.4 * Double(lines), Double(even) >= 0.8 * Double(indented) { result += indentBonus }
        return result
    }

    // MARK: Weights (kept together so the corpus run can show which signals carry the result)

    static let indentBonus = 0.2
    static let lineCodeCap = 2.0

    // MARK: Per line

    private static func strip(_ line: Substring) -> (Int, Substring) {
        var indent = 0
        var index = line.startIndex
        while index < line.endIndex {
            let c = line[index]
            if c == " " { indent += 1 } else if c == "\t" { indent += 4 } else { break }
            index = line.index(after: index)
        }
        var rest = line[index...]
        while let last = rest.last, last == " " || last == "\t" { rest = rest.dropLast() }
        return (indent, rest)
    }

    private static let keywords: Set<String> = [
        "func", "def", "class", "import", "from", "return", "if", "else", "elif", "for", "while", "let", "var", "const",
        "function", "struct", "enum", "public", "private", "protected", "static", "fn", "impl", "use", "pub", "package",
        "using", "namespace", "try", "catch", "except", "finally", "switch", "case", "break", "continue", "async", "await",
        "export", "interface", "type", "extends", "guard", "defer", "mod", "trait", "match", "with", "raise", "throw",
        "throws", "void", "int", "char", "unsigned", "typedef", "extern", "include", "define", "module", "require",
        "begin", "end", "do", "then", "fi", "done", "esac", "elsif", "unless", "yield", "lambda", "assert", "print",
        "println", "echo", "select", "insert", "update", "delete", "create", "alter", "drop", "where", "final", "override",
        "init", "extension", "protocol", "typealias", "final", "abstract", "new", "delete", "goto", "defer", "go", "chan",
    ]
    // Words that also open English sentences and wrapped lines; they count only with a code symbol on the line.
    private static let ambiguousKeywords: Set<String> = [
        "if", "else", "for", "while", "from", "use", "with", "do", "then", "end", "select", "update", "delete", "create", "new",
        "type", "go", "match", "case", "print", "return", "import", "static", "final", "package", "module", "begin", "include",
        "assert", "init", "mod", "require", "export", "define", "class", "enum", "trait", "yield", "raise", "throw", "break",
        "continue", "try", "catch", "except", "finally", "switch", "extends", "interface", "drop", "where", "insert", "alter",
    ]
    private static let pythonBlockWords: Set<String> = [
        "def", "class", "if", "elif", "else", "for", "while", "try", "except", "finally", "with", "async", "lambda", "case", "match",
    ]
    private static let shellCommands: Set<String> = [
        "sudo", "cd", "ls", "git", "npm", "npx", "yarn", "pnpm", "pip", "pip3", "python", "python3", "brew", "curl", "wget", "docker",
        "kubectl", "make", "cargo", "go", "rm", "mv", "cp", "mkdir", "chmod", "chown", "cat", "grep", "sed", "awk", "find", "tar",
        "ssh", "scp", "rsync", "export", "source", "echo", "swift", "swiftc", "xcodebuild", "node", "bun", "deno", "ruby", "gem",
        "bundle", "rake", "apt", "apt-get", "yum", "dnf", "pacman", "systemctl", "launchctl", "defaults", "open", "kill", "pkill",
        "touch", "ln", "tail", "head", "sort", "uniq", "xargs", "tee", "env", "which", "uname", "ps", "top", "df", "du", "tmux",
        "vim", "nvim", "code", "gh", "terraform", "helm", "npm.cmd", "conda", "uv", "poetry", "rustup", "cmake", "ninja", "gcc", "clang",
    ]
    private static let stopWords: Set<String> = [
        "the", "a", "an", "of", "to", "and", "is", "in", "that", "it", "for", "on", "with", "as", "are", "this", "be", "by", "or",
        "at", "from", "not", "which", "you", "can", "if", "will", "your", "was", "has", "have", "but", "all", "their", "its",
        "when", "we", "they", "than", "these", "those", "there", "may", "any", "such", "also", "more", "into", "other", "should",
        "would", "each", "been", "were", "what", "who", "how", "one", "do", "does", "so", "no", "only", "about", "then", "some",
        "my", "i", "he", "she", "our", "us", "them", "his", "her", "if", "because", "while", "after", "before", "over", "under",
    ]
    private static let operatorTokens = [
        "=>", "->", "::", "==", "!=", "&&", "||", "+=", "-=", "*=", "/=", "<=", ">=", ":=", "<-", "++", "--", "${", "$(", "</", "/>",
        "!==", "===", "?.", "??", "<<", ">>", "|>", "..<", "...", "#!/",
    ]
    private static let symbolSet: Set<Character> = ["{", "}", "[", "]", "(", ")", "<", ">", ";", "=", "&", "|", "*", "\\", "$", "%", "^", "~", "@", "`", "+"]
    private static let codeSymbolSet: Set<Character> = ["{", "}", "[", "]", "(", ")", "<", ">", ";", "=", "&", "|", "\\", "$", "%", "^", "~", "@"]

    private static let sqlShape = try! NSRegularExpression(pattern: #"^(SELECT\s.+\sFROM\s|INSERT\s+INTO\s|UPDATE\s+\S+\s+SET\s|DELETE\s+FROM\s|(CREATE|ALTER|DROP)\s+(TABLE|INDEX|VIEW)\s)"#)
    private static let callShape = try! NSRegularExpression(pattern: #"[A-Za-z_][A-Za-z0-9_.]*\([^()]*\)?"#)
    private static let assignShape = try! NSRegularExpression(pattern: #"^[A-Za-z_@$][\w.\[\]$@-]*\s*(?:[:+\-*/|&?%^]|<<|>>|\?\?)?=(?!=)\s*\S"#)
    private static let jsonKey = try! NSRegularExpression(pattern: #"^[\{\[,\s]*"[^"\n]{1,60}"\s*:"#)
    private static let yamlKey = try! NSRegularExpression(pattern: #"^(?:- )?[a-z_][A-Za-z0-9_.-]*:(?:\s|$)"#)
    private static let tagShape = try! NSRegularExpression(pattern: #"^</?[A-Za-z][^<>]*>|^<[A-Za-z][^<>]*[^<>]/>|^<\?\w+|^<!"#)
    private static let identShape = try! NSRegularExpression(pattern: #"[a-z0-9]_[a-z0-9]|[a-z][A-Z][a-z]|::|\w->\w|\w\.\w+\("#)
    private static let bulletPrefix = try! NSRegularExpression(pattern: #"^(?:[-*+]|\d{1,3}[.)])\s+"#)

    private static func matches(_ regex: NSRegularExpression, _ s: String) -> Bool {
        regex.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil
    }

    /// One line's value: code points (capped) minus prose points.
    private static func value(of line: Substring) -> Double {
        let s = String(line)
        let first = s.first!
        let last = s.last!
        let words = s.split(whereSeparator: { $0 == " " || $0 == "\t" })
        let firstWord = words.first.map { String($0).lowercased() } ?? ""

        // Lines that are only closers or openers are structure: `}`, `);`, `})`, `],`.
        if s.count <= 3, s.allSatisfy({ "{}[]();,:".contains($0) }) { return 1.2 }

        var density = 0.0
        var symbols = 0, codeSymbols = 0
        for ch in s {
            if symbolSet.contains(ch) { symbols += 1 }
            if codeSymbolSet.contains(ch) { codeSymbols += 1 }
        }
        density = Double(symbols) / Double(s.count)

        // Comment lines carry little either way; a `//` or `/*` or ` *` marker is a code-file habit.
        if s.hasPrefix("//") || s.hasPrefix("/*") || s.hasPrefix("*/") { return 0.3 }
        if s.hasPrefix("* ") || s == "*" { return 0.0 }
        if s.hasPrefix("#") && !s.hasPrefix("#!") && !s.hasPrefix("#include") && !s.hasPrefix("#define") && !s.hasPrefix("#import")
            && !s.hasPrefix("#if") && !s.hasPrefix("#else") && !s.hasPrefix("#endif") && !s.hasPrefix("#pragma") && !s.hasPrefix("#[") && !s.hasPrefix("#!") {
            return 0.0
        }

        var code = 0.0
        var prose = 0.0

        // Line endings.
        if last == ";" { code += 1.0 }
        else if last == "{" { code += 1.0 }
        else if last == "}" { code += 0.8 }
        else if last == ":" , pythonBlockWords.contains(firstWord), words.count > 1 || firstWord == "else" || firstWord == "try" { code += 1.0 }
        else if last == "," , density > 0.05 { code += 0.3 }
        else if last == "\\", words.count > 1 { code += 0.6 }
        else if last == ")" || last == "]", s.contains("(") || s.contains("[") { code += 0.3 }

        // Leading keyword, with a code symbol somewhere else on the line so English openings do not count.
        if keywords.contains(firstWord) {
            let hasSymbol = codeSymbols > 0 || s.contains(":") || s.contains(".") && !s.hasSuffix(".")
            if !ambiguousKeywords.contains(firstWord) || codeSymbols > 0 { code += 0.8 }
            else if hasSymbol && words.count <= 6 { code += 0.4 }
        }
        if first == "@", words.count == 1 || s.dropFirst().first?.isLowercase == true, codeSymbols <= 3 { code += 0.8 }
        if s.hasPrefix("#include") || s.hasPrefix("#define") || s.hasPrefix("#import") || s.hasPrefix("#!") || s.hasPrefix("#if") || s.hasPrefix("#endif") || s.hasPrefix("#pragma") { code += 1.2 }

        // Operators, counted once each up to a cap.
        var ops = 0.0
        for op in operatorTokens where s.contains(op) { ops += 0.6; if ops >= 1.2 { break } }
        code += ops

        if matches(callShape, s) { code += 0.5 }
        if matches(assignShape, s) { code += 0.6 }
        if matches(jsonKey, s) { code += 0.9 }
        else if matches(yamlKey, s) { code += 0.4 }
        if matches(tagShape, s) { code += 0.9 }
        if matches(identShape, s) { code += 0.3 }

        // Shell: a known command with a flag, a path, a pipe or a variable; prompts; env assignments; ./scripts.
        if s.hasPrefix("$ ") || s.hasPrefix("./") || s.hasPrefix("~/") { code += 0.9 }
        else if shellCommands.contains(firstWord), words.count >= 2,
                words.dropFirst().contains(where: { $0.hasPrefix("-") || $0.contains("/") || $0 == "|" || $0 == "&&" || $0.hasPrefix("$") || $0.hasPrefix(">") }) { code += 0.9 }
        else if let eq = s.firstIndex(of: "="), eq != s.startIndex, s[s.startIndex..<eq].allSatisfy({ $0.isUppercase || $0 == "_" || $0.isNumber }) { code += 0.9 }

        if density >= 0.3 { code += 0.9 } else if density >= 0.15 { code += 0.5 }
        // A SQL statement's first line, in capitals (R9: a four-line query had landed in Text). Capitals only, so a lower-case sentence never matches.
        if matches(sqlShape, s) { code += 1.5 }
        code = min(code, lineCodeCap)

        // Prose: a run of plain words. Judged on the line without a list marker or heading hashes.
        var text = s
        if let m = bulletPrefix.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) {
            text = (s as NSString).substring(from: m.range.length)
        } else if s.hasPrefix("#") {
            text = String(s.drop(while: { $0 == "#" })).trimmingCharacters(in: .whitespaces)
        }
        let tokens = text.split(whereSeparator: { $0 == " " || $0 == "\t" })
        if tokens.count >= 3 {
            var plain = 0, stop = 0
            for token in tokens {
                var w = token.trimmingCharacters(in: CharacterSet(charactersIn: "(\"'“‘*_`").union(CharacterSet(charactersIn: ",.;:!?)\"'”’*_`")))
                if w.isEmpty { continue }
                w = w.lowercased()
                if w.unicodeScalars.allSatisfy({ CharacterSet.letters.contains($0) || $0 == "'" || $0 == "’" || $0 == "-" }) && w.unicodeScalars.contains(where: { CharacterSet.letters.contains($0) }) {
                    plain += 1
                    if stopWords.contains(w) { stop += 1 }
                }
            }
            let fraction = Double(plain) / Double(tokens.count)
            let stopFraction = Double(stop) / Double(tokens.count)
            if tokens.count >= 5, fraction >= 0.8 { prose += 1.0 + (stopFraction >= 0.2 ? 0.4 : 0) }
            else if tokens.count >= 3, fraction >= 0.99, stop >= 1 { prose += 0.6 }
            if tokens.count >= 4, fraction >= 0.7, text.first?.isUppercase == true, ".!?".contains(last) { prose += 0.4 }
            if codeSymbols > 2 { prose = max(0, prose - 0.5 * Double(codeSymbols - 2)) }
        }
        return code - prose
    }
}
