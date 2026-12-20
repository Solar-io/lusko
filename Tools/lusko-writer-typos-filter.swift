// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-8: the filter behind Strike's built-in typo table (docs/lusko/WPW-WRITER.md WPW-8, spec 9). Run through
// `Tools/lusko-writer-typos.sh build`, which fetches the pinned word-frequency list, checks its SHA-256, runs
// Tools/lusko-writer-typos-generate.swift over it and then compiles and runs this file on the `misspelling->correction`
// candidates that wrote. This file writes the table Strike ships.
//
//   lusko-writer-typos-filter <candidates.txt> <words-list> <out.tsv> <source-commit> <source-sha256> [keep-list]
//
// An entry survives only when ALL of these hold:
//   1. it is `misspelling->correction` with exactly ONE correction (a comma anywhere in the correction would mean several
//      candidates; those stay with NSSpellChecker and the model);
//   2. the misspelling is lower-case letters and apostrophes, 2...32 units (no digits, underscores, dots or hyphens:
//      those are code identifiers, which Strike never edits);
//   3. the correction is one word of letters, apostrophes and hyphens, and differs from the misspelling;
//   4. the macOS spell checker does NOT accept the misspelling in en_US or en_GB (a real word is never rewritten), and it
//      is not in /usr/share/dict/words either, unless the keep list names it (archaic spellings the checker flags);
//   5. the macOS spell checker accepts the correction in en_US or en_GB (a correction it rejects is not a safe rewrite);
//   6. the correction is not itself a misspelling in the table (no chains, no loops), checked after the rules above.

import AppKit
import Foundation

let args = CommandLine.arguments
guard args.count == 6 || args.count == 7 else {
    FileHandle.standardError.write(Data("usage: lusko-writer-typos-filter <candidates.txt> <words> <out.tsv> <commit> <sha256>\n".utf8))
    exit(64)
}
let (dictionaryPath, wordsPath, outPath, commit, sourceHash) = (args[1], args[2], args[3], args[4], args[5])

guard let raw = try? String(contentsOfFile: dictionaryPath, encoding: .utf8) else { FileHandle.standardError.write(Data("cannot read dictionary\n".utf8)); exit(66) }
let systemWords: Set<String> = Set(((try? String(contentsOfFile: wordsPath, encoding: .utf8)) ?? "")
    .split(separator: "\n").map { $0.lowercased() })
guard systemWords.count > 100_000 else { FileHandle.standardError.write(Data("words list missing or short\n".utf8)); exit(66) }

let checker = NSSpellChecker.shared
let tag = NSSpellChecker.uniqueSpellDocumentTag()
func accepts(_ word: String, _ language: String) -> Bool {
    checker.checkSpelling(of: word, startingAt: 0, language: language, wrap: false, inSpellDocumentWithTag: tag, wordCount: nil).location == NSNotFound
}
func acceptedAnywhere(_ word: String) -> Bool { accepts(word, "en_US") || accepts(word, "en_GB") }

func isKey(_ s: String) -> Bool {
    guard (2...32).contains(s.utf16.count) else { return false }
    return s.unicodeScalars.allSatisfy { ($0.value >= 97 && $0.value <= 122) || $0 == "'" }
}
func isCorrection(_ s: String) -> Bool {
    guard !s.isEmpty, s.utf16.count <= 40, s.unicodeScalars.contains(where: { $0.properties.isAlphabetic }) else { return false }
    return s.unicodeScalars.allSatisfy { ($0.value >= 97 && $0.value <= 122) || $0 == "'" || $0 == "-" }
}

let keepList: Set<String> = Set(((try? String(contentsOfFile: (args.count > 6 ? args[6] : ""), encoding: .utf8)) ?? "")
    .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("#") })
var listOnly: [String] = []
var counts: [String: Int] = ["lines": 0, "multi": 0, "badKey": 0, "badCorrection": 0, "realWord": 0, "badTarget": 0, "duplicate": 0, "chain": 0]
var kept: [(String, String)] = []
var seen = Set<String>()
for line in raw.split(separator: "\n", omittingEmptySubsequences: true) {
    counts["lines", default: 0] += 1
    guard let arrow = line.range(of: "->") else { continue }
    let key = String(line[line.startIndex..<arrow.lowerBound]).trimmingCharacters(in: .whitespaces)
    let value = String(line[arrow.upperBound...]).trimmingCharacters(in: .whitespaces)
    if value.contains(",") { counts["multi", default: 0] += 1; continue }
    guard isKey(key) else { counts["badKey", default: 0] += 1; continue }
    guard isCorrection(value), key != value else { counts["badCorrection", default: 0] += 1; continue }
    let inList = systemWords.contains(key)
    let checkerAccepts = acceptedAnywhere(key)
    if checkerAccepts { counts["realWord", default: 0] += 1; continue }
    // A key only the old word list knows (archaic spellings such as `untill`) is dropped UNLESS it is on the keep list:
    // the macOS spell checker, which is what Strike actually asks, flags it, and in practice it is a typo.
    if inList && !keepList.contains(key) { counts["listOnly", default: 0] += 1; listOnly.append(key); continue }
    if !acceptedAnywhere(value) { counts["badTarget", default: 0] += 1; continue }
    guard seen.insert(key).inserted else { counts["duplicate", default: 0] += 1; continue }
    kept.append((key, value))
}
let keys = Set(kept.map { $0.0 })
let final = kept.filter { pair in
    if keys.contains(pair.1) { counts["chain", default: 0] += 1; return false }
    return true
}.sorted { $0.0 < $1.0 }

var out = """
# Strike's built-in typo table (WPW-8). One `misspelling<TAB>correction` per line, sorted, lower case.
# DATA ONLY. Generated from SymSpell's `frequency_dictionary_en_82_765.txt` (MIT; commit \(commit), sha256 \(sourceHash)), itself
# the intersection of Google Books Ngram counts (CC BY 3.0) and the SCOWL word lists. The misspellings are made by Lusko's own
# generator (Tools/lusko-writer-typos-generate.swift); no list of real misspellings is used. See typo-corrections-NOTICE.txt.
# Regenerate with Tools/lusko-writer-typos.sh build.
# entries: \(final.count)
"""
out += "\n"
for (k, v) in final { out += "\(k)\t\(v)\n" }
if let log = ProcessInfo.processInfo.environment["LUSKO_TYPOS_LISTONLY_LOG"] { try? listOnly.sorted().joined(separator: "\n").write(toFile: log, atomically: true, encoding: .utf8) }
do { try out.write(toFile: outPath, atomically: true, encoding: .utf8) } catch { FileHandle.standardError.write(Data("cannot write \(outPath)\n".utf8)); exit(73) }
FileHandle.standardError.write(Data("typos: kept \(final.count) of \(counts["lines"]!) lines; dropped \(counts.filter { $0.key != "lines" }.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))\n".utf8))
