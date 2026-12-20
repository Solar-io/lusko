// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R11 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.9, S13). Which of the 17 languages a snippet is, guessed from the same kind of signals
// `LuskoClipCodeScore` uses to tell code from writing: line shapes and words that are only legal in one language. Each language owns a short list of weighted
// needles; the highest total wins, and nothing under `threshold` points is named, so a snippet that fits nowhere is scanned generically instead of wrongly.
// Searching is `memmem` over the UTF-8 bytes (and over an upper-cased copy for SQL), so a 500-character excerpt costs microseconds. Pure, TEST-LINKED.

import Foundation

enum LuskoClipCodeGuess {
    static let threshold = 3

    /// A needle's bytes live in memory that is never freed (the table is static), so a search is one `memmem` call and no closure.
    private struct Needle: @unchecked Sendable {
        let bytes: UnsafeMutablePointer<UInt8>
        let count: Int
        let weight: Int
        init(_ text: String, _ weight: Int) {
            let utf8 = Array(text.utf8)
            bytes = UnsafeMutablePointer<UInt8>.allocate(capacity: utf8.count)
            bytes.initialize(from: utf8, count: utf8.count)
            count = utf8.count
            self.weight = weight
        }
    }

    /// Needles are matched case-sensitively, except the SQL list, which meets an upper-cased copy.
    private static let signals: [(id: String, upper: Bool, needles: [Needle])] = [
        ("swift", false, [Needle("import SwiftUI", 6), Needle("import Foundation", 4), Needle("import UIKit", 5), Needle("import AppKit", 5), Needle("guard ", 3), Needle("@State", 4),
                          Needle("some View", 5), Needle("func ", 2), Needle("if let ", 3), Needle("let ", 1), Needle("var ", 1), Needle("-> ", 1), Needle("extension ", 2),
                          Needle("struct ", 1), Needle("@objc", 4), Needle(": String", 1), Needle("fileprivate", 4), Needle("DispatchQueue", 4), Needle("override func", 4)]),
        ("python", false, [Needle("def ", 3), Needle("elif ", 4), Needle("import ", 1), Needle("from ", 1), Needle("self.", 2), Needle("self,", 3), Needle("None", 2), Needle("True", 1),
                           Needle("print(", 1), Needle("):\n", 3), Needle("__init__", 5), Needle("__name__", 5), Needle("lambda ", 2), Needle("f\"", 1), Needle("    return ", 1),
                           Needle(" in range(", 3), Needle("async def", 4), Needle("except ", 2), Needle("with open", 3)]),
        ("typescript", false, [Needle("interface ", 4), Needle(": string", 4), Needle(": number", 4), Needle(": boolean", 4), Needle("const ", 2), Needle("=> ", 2), Needle("export ", 2),
                               Needle("import {", 2), Needle("} from '", 3), Needle("} from \"", 3), Needle("<T>", 3), Needle("type ", 1), Needle("Promise<", 4), Needle(" as const", 4),
                               Needle("readonly ", 3), Needle("undefined", 2), Needle("console.log", 2), Needle("async ", 1), Needle("=== ", 2), Needle("function ", 1)]),
        ("go", false, [Needle("package ", 4), Needle(":= ", 4), Needle("fmt.", 5), Needle("func (", 4), Needle("func main", 5), Needle("defer ", 4), Needle("import (", 3), Needle("go func", 5),
                       Needle("err != nil", 6), Needle("chan ", 3), Needle("make(", 2), Needle("[]string", 4), Needle("[]byte", 4), Needle("interface{}", 4), Needle("func ", 1), Needle(":= range", 5)]),
        ("rust", false, [Needle("fn ", 3), Needle("let mut", 5), Needle("impl ", 4), Needle("pub fn", 5), Needle("println!", 5), Needle("use std", 5), Needle("&mut ", 4), Needle("::new(", 2),
                         Needle("match ", 2), Needle("Vec<", 3), Needle("Option<", 3), Needle("Result<", 3), Needle("-> ", 1), Needle("#[derive", 6), Needle("&self", 4), Needle("unwrap()", 4),
                         Needle("mod ", 2), Needle("pub struct", 5), Needle("'static", 4), Needle("let ", 1)]),
        ("java", false, [Needle("public class", 4), Needle("System.out", 6), Needle("public static void", 6), Needle("private ", 1), Needle("@Override", 3), Needle("import java.", 6),
                         Needle("new ", 1), Needle("String[]", 3), Needle("extends ", 1), Needle("implements ", 3), Needle("throws ", 3), Needle("final ", 1), Needle("ArrayList<", 4),
                         Needle("public void", 3), Needle("List<String>", 3), Needle("package ", 1)]),
        ("csharp", false, [Needle("using System", 6), Needle("namespace ", 3), Needle("Console.Write", 6), Needle("public class", 2), Needle("{ get; set; }", 6), Needle("{ get; }", 4),
                           Needle("async Task", 5), Needle("string[]", 3), Needle("var ", 1), Needle("foreach (", 4), Needle("public static void Main", 6), Needle("readonly ", 2), Needle("using (", 2),
                           Needle("List<", 1), Needle("[HttpGet", 5), Needle("internal ", 3), Needle("static void", 2)]),
        ("cpp", false, [Needle("#include", 6), Needle("std::", 5), Needle("cout", 3), Needle("int main", 4), Needle("template<", 5), Needle("template <", 5), Needle("nullptr", 4), Needle("::", 1),
                        Needle("->", 1), Needle("namespace ", 2), Needle("unsigned ", 2), Needle("#define", 4), Needle("const auto", 3), Needle("vector<", 4), Needle("class ", 1),
                        Needle("delete ", 2), Needle("sizeof(", 3), Needle("printf(", 3), Needle("virtual ", 3), Needle("endl", 3)]),
        ("ruby", false, [Needle("def ", 2), Needle("\nend", 4), Needle("puts ", 4), Needle(" do |", 5), Needle("attr_accessor", 6), Needle("require '", 4), Needle("elsif", 5), Needle(".each", 2),
                         Needle("@", 1), Needle("class ", 1), Needle(" < ", 1), Needle("end\n", 2), Needle("unless ", 4), Needle(".map", 1), Needle(":symbol", 1), Needle("=> ", 1),
                         Needle("module ", 2), Needle("nil", 1), Needle("each do", 4)]),
        ("php", false, [Needle("<?php", 8), Needle("$this->", 6), Needle("function ", 1), Needle("echo ", 2), Needle("->", 1), Needle("namespace ", 1), Needle("$", 1), Needle("=> ", 1), Needle("array(", 3),
                        Needle("public function", 3), Needle("foreach (", 2), Needle("isset(", 4), Needle("::class", 3), Needle("use App", 5), Needle("$_GET", 5), Needle("$_POST", 5)]),
        ("kotlin", false, [Needle("fun ", 5), Needle("val ", 3), Needle("data class", 6), Needle("println(", 3), Needle("override fun", 6), Needle("?.", 2), Needle("when (", 4), Needle("when {", 4),
                           Needle("companion object", 6), Needle("lateinit", 5), Needle("var ", 1), Needle("suspend ", 5), Needle("import kotlin", 6), Needle("it.", 1), Needle("object ", 1),
                           Needle("listOf(", 4), Needle(": Int", 2), Needle(": String", 2), Needle("?:", 3)]),
        ("sql", true, [Needle("SELECT ", 5), Needle("FROM ", 2), Needle("WHERE ", 3), Needle("INSERT INTO", 6), Needle("CREATE TABLE", 6), Needle("JOIN ", 3), Needle("GROUP BY", 5), Needle("ORDER BY", 4),
                       Needle("UPDATE ", 2), Needle("DELETE FROM", 6), Needle("VALUES", 2), Needle("ALTER TABLE", 6), Needle("PRIMARY KEY", 5), Needle("LIMIT ", 2), Needle("COUNT(", 3), Needle("VARCHAR", 3)]),
        ("bash", false, [Needle("#!/bin/", 8), Needle("#!/usr/bin/env", 6), Needle("echo ", 2), Needle("$(", 2), Needle("\nfi", 4), Needle("; then", 5), Needle("export ", 3), Needle("sudo ", 3), Needle(" || ", 2),
                         Needle(" && ", 2), Needle("${", 3), Needle("grep ", 2), Needle(" | ", 1), Needle("done", 1), Needle("$1", 3), Needle("$@", 3), Needle("brew ", 3), Needle("chmod ", 3),
                         Needle("cd ", 2), Needle("apt ", 3), Needle("npm ", 2), Needle("set -e", 6), Needle("[[ ", 4), Needle("local ", 2)]),
        ("html", false, [Needle("<!DOCTYPE", 8), Needle("<html", 6), Needle("<div", 4), Needle("</div>", 4), Needle("<p>", 3), Needle("<a href", 5), Needle("<span", 3), Needle("<head", 4), Needle("<body", 4),
                         Needle("<script", 3), Needle("<ul>", 3), Needle("<li>", 3), Needle("class=\"", 3), Needle("</", 2), Needle("<img ", 4), Needle("<button", 3), Needle("<h1", 3), Needle("<!--", 2)]),
        ("css", false, [Needle("{\n", 1), Needle("px;", 4), Needle("color:", 3), Needle("margin", 2), Needle("padding", 2), Needle("@media", 5), Needle("display:", 4), Needle("font-", 3), Needle("background", 2),
                        Needle("border", 1), Needle("rem", 1), Needle(": 0;", 3), Needle("flex", 1), Needle(":hover", 4), Needle("!important", 4), Needle("var(--", 4), Needle("::before", 4), Needle("}\n", 1)]),
    ]

    private static let jsonKey = Needle("\":", 0), jsonSpacedKey = Needle("\" :", 0), jsonTrue = Needle("true", 0), jsonNull = Needle("null", 0), jsonFalse = Needle("false", 0)

    private static func contains(_ hay: UnsafeBufferPointer<UInt8>, _ needle: Needle) -> Bool { memmem(hay.baseAddress, hay.count, needle.bytes, needle.count) != nil }

    /// JSON and YAML have no keywords to look for: they are told by their shape. Works on the bytes, so it costs one pass.
    private static func structural(_ bytes: UnsafeBufferPointer<UInt8>) -> (json: Int, yaml: Int) {
        let newline: UInt8 = 0x0A, space: UInt8 = 0x20
        var json = 0
        var first = 0
        while first < bytes.count, bytes[first] == space || bytes[first] == newline || bytes[first] == 0x09 { first += 1 }
        if first < bytes.count, bytes[first] == 0x7B || bytes[first] == 0x5B {
            json += 2
            if contains(bytes, jsonKey) || contains(bytes, jsonSpacedKey) { json += 4 }
            if contains(bytes, jsonTrue) || contains(bytes, jsonNull) || contains(bytes, jsonFalse) { json += 1 }
        }
        var keyLines = 0, dashLines = 0, lines = 0, punctuated = false
        var i = 0
        while i < bytes.count {
            var end = i
            while end < bytes.count, bytes[end] != newline { end += 1 }
            if end > i {
                lines += 1
                var j = i
                while j < end, bytes[j] == space { j += 1 }
                if j + 1 < end, bytes[j] == 0x2D, bytes[j + 1] == space { dashLines += 1 }
                var k = j
                while k < end {
                    let c = bytes[k]
                    if (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F || c == 0x2D || c == 0x2E { k += 1 } else { break }
                }
                if k > j, k < end, bytes[k] == 0x3A, k + 1 == end || bytes[k + 1] == space { keyLines += 1 }
                for c in bytes[i..<end] where c == 0x3B || c == 0x7B { punctuated = true }
            }
            i = end + 1
        }
        var yaml = 0
        if lines > 0, keyLines + dashLines >= 2, keyLines + dashLines >= lines - 1 { yaml = 4 + min(keyLines, 3) }
        if bytes.count >= 4, bytes[0] == 0x2D, bytes[1] == 0x2D, bytes[2] == 0x2D, bytes[3] == newline { yaml += 3 }
        if punctuated { yaml = max(yaml - 6, 0) }
        return (json, yaml)
    }

    static func language(of text: String) -> String? {
        let prefix = String(text.prefix(LuskoClipCodeTokens.maxCharacters))
        let bytes = Array(prefix.utf8)
        guard !bytes.isEmpty else { return nil }
        var upper = bytes
        for index in 0..<upper.count where upper[index] >= 0x61 && upper[index] <= 0x7A { upper[index] -= 32 }
        var best: (id: String, score: Int)?
        func consider(_ id: String, _ score: Int) { if score > (best?.score ?? 0) { best = (id, score) } }
        bytes.withUnsafeBufferPointer { plain in
            upper.withUnsafeBufferPointer { capitals in
                for entry in signals {
                    let hay = entry.upper ? capitals : plain
                    var score = 0
                    for needle in entry.needles where memmem(hay.baseAddress, hay.count, needle.bytes, needle.count) != nil { score += needle.weight }
                    consider(entry.id, score)
                }
            }
        }
        let shape = bytes.withUnsafeBufferPointer { structural($0) }
        consider("json", shape.json)
        consider("yaml", shape.yaml)
        guard let best, best.score >= threshold else { return nil }
        return best.id
    }
}
