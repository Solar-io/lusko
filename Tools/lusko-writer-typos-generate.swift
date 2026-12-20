// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-8: the candidate generator behind Strike's built-in typo table. Run through `Tools/lusko-writer-typos.sh build`,
// which fetches the pinned word-frequency list, checks its SHA-256, runs this file and then runs the filter
// (Tools/lusko-writer-typos-filter.swift) over what it writes.
//
//   lusko-writer-typos-generate <frequency-list.txt> <out-candidates.txt> [top-n]
//
// INPUT: SymSpell's `frequency_dictionary_en_82_765.txt` (MIT): `word<space>count` per line, most frequent first. It is the
// intersection of Google Books Ngram counts (CC BY 3.0) and the SCOWL spell-checker word lists (permissive). It holds no
// misspellings of its own, so nothing here comes from Wikipedia's misspelling lists, codespell or any other typo list.
//
// OUTPUT: `misspelling->correction` lines, the shape the filter reads. The misspellings are MADE here, by four mechanical
// slips that real typists make, applied to the `top-n` most frequent words of 5 or more letters (default 6,000):
//   1. two neighbouring letters swapped      recieve -> receive
//   2. one letter left out (not the first or last)   finishs -> finishes
//   3. one letter typed twice                untill  -> until
//   4. one vowel typed for another           seperate -> separate
// A candidate is written only when
//   * it is not itself a word of the frequency list and is not two common words run together (thisis), and
//   * the word it came from is its only reading: no other word of the whole list lies one edit (insert, delete, replace or
//     swap) away from it, or every other one is at least 20 times rarer (recieve is receive, not relieve). Real ambiguity
//     stays with the macOS spell checker and the model.
// The filter then applies its own rules (the macOS spell checker must reject the misspelling and accept the correction).

import Foundation

let args = CommandLine.arguments
guard args.count == 3 || args.count == 4 else {
    FileHandle.standardError.write(Data("usage: lusko-writer-typos-generate <frequency-list.txt> <out.txt> [top-n]\n".utf8))
    exit(64)
}
let topN = args.count == 4 ? (Int(args[3]) ?? 6_000) : 6_000
guard var text = try? String(contentsOfFile: args[1], encoding: .utf8) else { FileHandle.standardError.write(Data("cannot read frequency list\n".utf8)); exit(66) }
if text.hasPrefix("\u{FEFF}") { text.removeFirst() }

func isPlain(_ s: String) -> Bool { s.utf8.allSatisfy { $0 >= 97 && $0 <= 122 } }

// The list in rank order, letters only (contractions and abbreviations with other characters are not typo targets).
var ranked: [String] = []
var counts: [Double] = []
var vocabulary = Set<String>()
for line in text.split(whereSeparator: \.isNewline) {
    let fields = line.split(separator: " ")
    guard fields.count == 2, let count = Double(fields[1]), isPlain(String(fields[0])) else { continue }
    if vocabulary.insert(String(fields[0])).inserted { ranked.append(String(fields[0])); counts.append(count) }
}
guard vocabulary.count > 50_000 else { FileHandle.standardError.write(Data("frequency list is short\n".utf8)); exit(66) }

// Symmetric-delete index: a word and each of its one-letter deletions point at the word, so every word within one edit of
// a query shares an entry with it (swaps, replacements and insertions all do). Candidates are then checked exactly.
func deletions(_ s: [UInt8]) -> [[UInt8]] { (0..<s.count).map { i in var t = s; t.remove(at: i); return t } }
var index: [[UInt8]: [Int]] = [:]
let words = ranked.map { Array($0.utf8) }
for (id, w) in words.enumerated() {
    index[w, default: []].append(id)
    for d in deletions(w) { index[d, default: []].append(id) }
}
func oneEdit(_ a: [UInt8], _ b: [UInt8]) -> Bool { // restricted Damerau-Levenshtein distance is exactly 1
    if a == b || abs(a.count - b.count) > 1 { return false }
    var i = 0
    while i < a.count && i < b.count && a[i] == b[i] { i += 1 }
    if a.count == b.count {
        if Array(a[(i + 1)...]) == Array(b[(i + 1)...]) { return true }                                              // one replacement
        return i + 1 < a.count && a[i] == b[i + 1] && a[i + 1] == b[i] && Array(a[(i + 2)...]) == Array(b[(i + 2)...]) // one swap
    }
    let (long, short) = a.count > b.count ? (a, b) : (b, a)
    return Array(long[(i + 1)...]) == Array(short[i...])                                                             // one insertion or deletion
}
func neighbours(of key: [UInt8]) -> Set<Int> {
    var ids = Set<Int>()
    for probe in [key] + deletions(key) { for id in index[probe] ?? [] where oneEdit(key, words[id]) { ids.insert(id) } }
    return ids
}

let dominance = 20.0
// Two words typed without the space (thisis, alot) are not slips of one word: leave them to the spell checker's split guess.
let common = Set(ranked.prefix(30_000).filter { $0.utf8.count >= 2 || $0 == "a" || $0 == "i" })
func isRunTogether(_ key: String) -> Bool {
    let u = Array(key.utf8)
    guard u.count >= 3 else { return false }
    for cut in 1..<u.count where common.contains(String(decoding: u[..<cut], as: UTF8.self)) && common.contains(String(decoding: u[cut...], as: UTF8.self)) { return true }
    return false
}
let vowels: [UInt8] = Array("aeiou".utf8)
var out: [String: String] = [:]
var rejectedWord = 0, rejectedAmbiguous = 0
for (rank, w) in words.enumerated() where rank < topN && w.count >= 5 {
    var keys: [[UInt8]] = []
    for i in 0..<(w.count - 1) where w[i] != w[i + 1] { var k = w; k.swapAt(i, i + 1); keys.append(k) }
    for i in 1..<(w.count - 1) { var k = w; k.remove(at: i); keys.append(k) }
    for i in 0..<w.count { var k = w; k.insert(w[i], at: i); keys.append(k) }
    for i in 0..<w.count where vowels.contains(w[i]) { for v in vowels where v != w[i] { var k = w; k[i] = v; keys.append(k) } }
    for k in keys {
        let key = String(decoding: k, as: UTF8.self)
        if vocabulary.contains(key) || isRunTogether(key) { rejectedWord += 1; continue }
        let near = neighbours(of: k)
        // One reading, or one reading that is at least `dominance` times as frequent as every other (recieve: receive, not relieve).
        guard near.contains(rank), near.allSatisfy({ $0 == rank || counts[rank] >= dominance * counts[$0] }) else { rejectedAmbiguous += 1; continue }
        out[key] = ranked[rank]
    }
}
let body = out.sorted { $0.key < $1.key }.map { "\($0.key)->\($0.value)" }.joined(separator: "\n") + "\n"
do { try body.write(toFile: args[2], atomically: true, encoding: .utf8) } catch { FileHandle.standardError.write(Data("cannot write \(args[2])\n".utf8)); exit(73) }
FileHandle.standardError.write(Data("typos-generate: \(out.count) candidates from \(min(topN, words.count)) words (\(rejectedWord) were words, \(rejectedAmbiguous) had no single reading)\n".utf8))
