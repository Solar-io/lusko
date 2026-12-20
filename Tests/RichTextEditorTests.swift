// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import AppKit
import Darwin
import Foundation

/// The rich scratchpad editor's rules: what the editor holds is exactly the
/// model, what a load or a paste lets in is filtered, what leaves is readable
/// anywhere, and the typing behaviour keeps every character.
enum RichTextEditorTests {
    typealias Rich = ScratchpadRichText

    private static let cream = NSColor(srgbRed: 0xF2 / 255, green: 0xE9 / 255, blue: 0xD8 / 255, alpha: 1)

    private static func style(_ surface: ScratchpadRichSurface) -> RichEditorStyle {
        RichEditorStyle(typeface: ScratchpadFont(family: ScratchpadFont.systemFamily, weight: .regular),
                        fontSize: 13, ink: surface == .dark ? cream : .black, surface: surface)
    }

    /// An editor in a window, as the pad has it, so undo exists.
    private static func newView(_ surface: ScratchpadRichSurface = .dark) -> (RichPadTextView, NSWindow) {
        let (scroll, view) = RichPadTextView.makeScrollView(style: style(surface))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: true)
        scroll.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        window.contentView = scroll
        window.makeFirstResponder(view)
        return (view, window)
    }

    private static func span(_ start: Int, _ length: Int, _ edit: (inout Rich.Inline) -> Void) -> Rich.Span {
        var inline = Rich.Inline()
        edit(&inline)
        return Rich.Span(start: start, length: length, inline: inline)
    }

    private static func block(_ start: Int, _ length: Int, _ style: Rich.BlockStyle) -> Rich.Block {
        Rich.Block(start: start, length: length, style: style)
    }

    private static func rtfData(_ source: NSAttributedString) -> Data {
        (try? source.data(from: NSRange(location: 0, length: source.length),
                          documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])) ?? Data()
    }

    private static func pasteboard(_ build: (NSPasteboard) -> Void) -> NSPasteboard {
        let board = NSPasteboard(name: NSPasteboard.Name("cloud.noet.lusko.test.\(UUID().uuidString)"))
        board.clearContents()
        build(board)
        return board
    }

    /// A TCP listener on loopback that counts connections, to prove an import
    /// never calls out.
    private final class Probe {
        private var descriptor: Int32 = -1
        private let lock = NSLock()
        private var count = 0
        private(set) var port: UInt16 = 0

        init?() {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else { return nil }
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = 0
            address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
            let bound = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
            }
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let named = withUnsafeMutablePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
            }
            guard bound == 0, named == 0, listen(fd, 16) == 0 else { close(fd); return nil }
            descriptor = fd
            port = UInt16(bigEndian: address.sin_port)
            let listener = fd
            Thread.detachNewThread { [weak self] in
                while true {
                    let client = accept(listener, nil, nil)
                    if client < 0 { return }
                    self?.lock.lock(); self?.count += 1; self?.lock.unlock()
                    close(client)
                }
            }
        }

        var connections: Int { lock.lock(); defer { lock.unlock() }; return count }
        func stop() { if descriptor >= 0 { shutdown(descriptor, SHUT_RDWR); close(descriptor); descriptor = -1 } }
    }

    static func run(_ expect: @escaping (Bool, String) -> Void) {
        loading(expect)
        scrubbedHTML(expect)
        networkFree(expect)
        pasting(expect)
        copyingOut(expect)
        typing(expect)
        linkColour(expect)
    }

    // MARK: Loading

    private static func loading(_ expect: (Bool, String) -> Void) {
        let (view, _) = newView()
        // A fixture that touches every kind of line and run, with emoji and CJK
        // so UTF-16 offsets are exercised.
        let text = "Title\nfirst item\nsecond 🙂 item\n三 numbered\nnext\ndone task\nquoted\ncode a\ncode b\nbold red mark link\n"
        let units = Array(text.utf16)
        func offset(of word: String) -> Int { (text as NSString).range(of: word).location }
        let fixture = Rich(string: text, spans: [
            span(offset(of: "bold"), 4) { $0.bold = true },
            span(offset(of: "red"), 3) { $0.color = .red },
            span(offset(of: "mark"), 4) { $0.highlight = .yellow },
            span(offset(of: "link"), 4) { $0.link = "https://example.com/a" },
            span(offset(of: "second"), 6) { $0.italic = true; $0.underline = true; $0.strike = true },
        ], blocks: [
            block(0, 5, .init(kind: .h2)),
            block(offset(of: "first"), 10, .init(kind: .bullet, depth: 0)),
            block(offset(of: "second"), 13, .init(kind: .bullet, depth: 1)),
            block(offset(of: "三"), 10, .init(kind: .numbered, depth: 0, ordinal: 3)),
            block(offset(of: "next"), 4, .init(kind: .numbered, depth: 0)),
            block(offset(of: "done"), 9, .init(kind: .task, depth: 0, checked: true)),
            block(offset(of: "quoted"), 6, .init(kind: .quote, depth: 1)),
            block(offset(of: "code a"), 13, .init(kind: .code)),
        ], literal: false).sanitized()
        view.load(fixture)
        expect(view.string == text, "load: every character is shown")
        expect(view.richContent == fixture, "load: reading the editor back gives the note it was given, byte for byte")
        expect(units.count == (view.string as NSString).length, "load: the fixture is longer in UTF-16 than in characters")

        // Editing a style and undoing it returns the exact note.
        view.setSelectedRange(NSRange(location: offset(of: "next"), length: 4))
        view.apply(.bold)
        expect(view.richContent != fixture && view.richContent.string == text, "load: a bold edit changes the note and no character")
        view.undoManager?.undo()
        expect(view.richContent == fixture, "load: undo returns the exact note")

        // Hostile links in a stored note never reach the screen or the content.
        let hostile = Rich(string: "pwned local script safe\n",
                           spans: [span(0, 5) { $0.link = "file:///etc/passwd" },
                                   span(6, 5) { $0.link = "file:///Users/someone/secret.txt" },
                                   span(12, 6) { $0.link = "javascript:alert(1)" },
                                   span(19, 4) { $0.link = "https://example.com" }])
        let (view2, _) = newView()
        view2.load(hostile)
        var linked: [(String, URL)] = []
        view2.textStorage?.enumerateAttribute(.link, in: NSRange(location: 0, length: view2.textStorage?.length ?? 0)) { value, range, _ in
            if let url = value as? URL { linked.append(((view2.string as NSString).substring(with: range), url)) }
        }
        expect(linked.count == 1 && linked.first?.0 == "safe" && linked.first?.1.absoluteString == "https://example.com",
               "load: only the https link is drawn as a link (\(linked))")
        expect(view2.richContent.spans.compactMap(\.inline.link) == ["https://example.com"],
               "load: only the https link is published")
        expect(view2.string == "pwned local script safe\n", "load: dropping the links keeps every character")

        // A link planted straight into the storage cannot be drawn either.
        let (view3, _) = newView()
        view3.load(Rich(string: "plant"))
        if let storage = view3.textStorage {
            var inline = Rich.Inline()
            inline.link = "javascript:alert(1)"
            storage.addAttribute(.scratchpadInline, value: ScratchpadInlineBox(inline), range: NSRange(location: 0, length: 5))
        }
        view3.applyStyle()
        var drawn = 0
        view3.textStorage?.enumerateAttribute(.link, in: NSRange(location: 0, length: 5)) { value, _, _ in if value != nil { drawn += 1 } }
        expect(drawn == 0, "load: a javascript: link in the storage is not drawn as a link")
        expect(view3.richContent.spans.isEmpty, "load: and does not survive into the published note")

        // No attachment can be on screen: a stray object character is only a character.
        let (view4, _) = newView()
        view4.load(Rich(string: "a\u{FFFC}b"))
        var attachments = 0
        view4.textStorage?.enumerateAttribute(.attachment, in: NSRange(location: 0, length: view4.textStorage?.length ?? 0)) { value, _, _ in
            if value != nil { attachments += 1 }
        }
        expect(attachments == 0, "load: no attachment is ever in the editor")
    }

    // MARK: HTML scrubbing

    private static func scrubbedHTML(_ expect: (Bool, String) -> Void) {
        let hostile = """
        <html><head><title>t</title><link rel="stylesheet" href="http://evil.example/a.css">
        <style>@import url(http://evil.example/b.css); p { background: url(http://evil.example/c.png) }</style>
        <script>fetch('http://evil.example/d')</script></head>
        <body background="http://evil.example/e.png">
        <p style="color: #ff0000; background: url('http://evil.example/f.png'); font-weight: bold">Red <b>bold</b></p>
        <IMG
          SRC="http://evil.example/g.png"/>
        <img srcset="http://evil.example/h.png 2x" src=http://evil.example/i.png>
        <iframe src="http://evil.example/j"></iframe><object data="http://evil.example/k"></object><embed src="http://evil.example/l">
        <svg><image href="http://evil.example/m.png"/></svg><video poster="http://evil.example/n.png"><source src="http://evil.example/o.mp4"></video>
        <a href="https://example.com/ok" onclick="evil()">good</a> <a href="javascript:alert(1)">bad</a> <a href="file:///etc/passwd">file</a>
        <div style="background-image: url(http://evil.example/p.png); color: rgb(0, 0, 255)">blue</div>
        <span style="color: expression(alert(1)); font-style: italic">odd</span>
        <!-- <img src="http://evil.example/q.png"> --> tail < 3
        </body></html>
        """
        let clean = RichHTMLSanitizer.sanitize(hostile) ?? ""
        let lowered = clean.lowercased()
        for banned in ["<img", "<link", "<script", "<iframe", "<object", "<embed", "<svg", "<video", "<source", "<style",
                       "src", "srcset", "url(", "url (", "evil.example", "javascript:", "file:", "onclick", "expression",
                       "@import", "background-image", "poster", "<head", "<title"] {
            expect(!lowered.contains(banned), "html: the scrubbed markup has no \(banned) (\(lowered.prefix(300)))")
        }
        expect(clean.contains("https://example.com/ok") && clean.contains("good"), "html: a safe link survives (\(clean.suffix(700)))")
        expect(clean.contains("<b>bold</b>") && clean.contains("color: #ff0000") && clean.contains("font-weight: bold"),
               "html: bold and a colour survive")
        expect(clean.contains("color: rgb(0, 0, 255)") && clean.contains("font-style: italic"),
               "html: a colour function and italic survive, the bad declaration beside them goes")
        expect(clean.contains("tail &lt; 3"), "html: a stray < becomes text")
        expect(RichHTMLSanitizer.sanitize(String(repeating: "a", count: RichHTMLSanitizer.maximumBytes + 1)) == nil,
               "html: an enormous paste is refused, not processed")
        expect(RichHTMLSanitizer.sanitize("<script>never closed") == "", "html: an unclosed script swallows the rest")
        expect(RichHTMLSanitizer.sanitize("<b attr=\"unfinished") == "", "html: an unfinished tag ends the markup")
        expect(RichHTMLSanitizer.safeValue("red") == "red" && RichHTMLSanitizer.safeValue("url(x)") == nil
               && RichHTMLSanitizer.safeValue("a\\75rl(x)") == nil && RichHTMLSanitizer.safeValue("expression(1)") == nil
               && RichHTMLSanitizer.safeValue("rgb(1, 2, 3)") == "rgb(1, 2, 3)" && RichHTMLSanitizer.safeValue("calc(1px)") == nil,
               "html: css values")
    }

    private static func networkFree(_ expect: (Bool, String) -> Void) {
        guard let probe = Probe() else { expect(false, "network: a loopback probe could be started"); return }
        defer { probe.stop() }
        let base = "http://127.0.0.1:\(probe.port)"
        let markup = """
        <html><head><link rel="stylesheet" href="\(base)/a.css"><style>p { background: url(\(base)/b.png) }</style></head>
        <body><p>Before <img src="\(base)/c.png" width="40" height="40"> after <b>bold</b></p>
        <p style="background-image: url(\(base)/d.png)">second</p><iframe src="\(base)/e"></iframe></body></html>
        """
        // The paste path: scrubbed, then imported.
        let imported = RichPasteSanitizer.attributedString(fromHTML: markup)
        Thread.sleep(forTimeInterval: 0.3)
        var attachments = 0
        if let imported {
            imported.enumerateAttribute(.attachment, in: NSRange(location: 0, length: imported.length)) { value, _, _ in
                if value != nil { attachments += 1 }
            }
        }
        expect(imported != nil, "network: the scrubbed HTML imports")
        expect(attachments == 0 && !(imported?.string.contains("\u{FFFC}") ?? true), "network: the import has no image")
        expect(imported?.string.contains("Before") == true && imported?.string.contains("after") == true,
               "network: the text around the image survives")
        expect(probe.connections == 0, "network: importing pasted HTML opens no connection (\(probe.connections))")
        // Through the pasteboard and the view as well.
        let (view, _) = newView()
        let board = pasteboard { $0.setData(Data(markup.utf8), forType: .html) }
        _ = view.pasteRich(from: board)
        board.releaseGlobally()
        Thread.sleep(forTimeInterval: 0.3)
        expect(view.string.contains("Before") && !view.string.contains("\u{FFFC}"), "network: the view got the text and no image")
        expect(probe.connections == 0, "network: pasting HTML into the editor opens no connection (\(probe.connections))")
    }

    // MARK: Pasting

    private static func pasting(_ expect: (Bool, String) -> Void) {
        let body = NSFont(name: "Helvetica", size: 12)!
        let heading = NSFontManager.shared.convert(NSFont(name: "Helvetica", size: 24)!, toHaveTrait: .boldFontMask)
        let bold = NSFontManager.shared.convert(body, toHaveTrait: .boldFontMask)
        let red = NSColor(srgbRed: 0.85, green: 0.1, blue: 0.1, alpha: 1)
        let source = NSMutableAttributedString()
        func add(_ text: String, _ attributes: [NSAttributedString.Key: Any]) {
            source.append(NSAttributedString(string: text, attributes: attributes))
        }
        add("Big title\n", [.font: heading, .foregroundColor: red])
        add("Plain black text, ", [.font: body, .foregroundColor: NSColor.black, .backgroundColor: NSColor.white])
        add("bold words", [.font: bold])
        add(" and ", [.font: body])
        add("a link", [.font: body, .link: URL(string: "https://example.com/page")!])
        add(" and ", [.font: body])
        add("script link", [.font: body, .link: "javascript:alert(1)"])
        add(" and ", [.font: body])
        add("file link", [.font: body, .link: URL(string: "file:///etc/passwd")!])
        add(".", [.font: body])

        let (view, _) = newView()
        view.load(Rich(string: "ab"))
        view.setSelectedRange(NSRange(location: 1, length: 0))
        let board = pasteboard { $0.setData(rtfData(source), forType: .rtf); $0.setString("PLAIN FALLBACK", forType: .string) }
        expect(view.pasteRich(from: board), "paste: RTF is accepted")
        board.releaseGlobally()
        let rich = view.richContent
        let text = rich.string as NSString
        func inline(_ word: String) -> Rich.Inline {
            let at = text.range(of: word).location
            return rich.inline(over: NSRange(location: at, length: (word as NSString).length))
        }
        expect(rich.string.hasPrefix("aBig title\nPlain black text, bold words and a link and script link and file link.") && rich.string.hasSuffix("b"),
               "paste: the text arrives in place, without the plain fallback (\(rich.string.debugDescription))")
        expect(rich.lineStyles.first?.kind == .h1, "paste: a large bold line becomes a heading (\(rich.lineStyles))")
        expect(inline("bold words").bold, "paste: bold is kept")
        expect(inline("a link").link == "https://example.com/page", "paste: an https link is kept")
        expect(inline("script link").link == nil && inline("file link").link == nil, "paste: javascript: and file: links are dropped")
        expect(rich.spans.compactMap(\.inline.link) == ["https://example.com/page"], "paste: exactly one link in the pasted note")
        expect(inline("Plain black text").color == nil && inline("Plain black text").highlight == nil,
               "paste: black on white is the pad's own ink, with no highlight")
        expect(rich.spans.contains { $0.inline.color == .red }, "paste: a red run snaps to the palette's red")

        // Undo takes back the whole paste in one step.
        view.undoManager?.undo()
        expect(view.string == "ab", "paste: one undo removes the whole paste (\(view.string.debugDescription))")

        // Plain text pastes literally, Markdown and all.
        let (plain, _) = newView()
        let literal = pasteboard { $0.setString("# not a heading\n- not a list **nor bold**", forType: .string) }
        expect(plain.pasteRich(from: literal), "paste: plain text is accepted")
        literal.releaseGlobally()
        expect(plain.string == "# not a heading\n- not a list **nor bold**" && !plain.richContent.hasFormatting,
               "paste: plain text that looks like Markdown stays literal")

        // Images and attachments never enter.
        let attachment = NSTextAttachment()
        attachment.image = NSImage(size: NSSize(width: 4, height: 4))
        let withImage = NSMutableAttributedString(string: "before ")
        withImage.append(NSAttributedString(attachment: attachment))
        withImage.append(NSAttributedString(string: " after"))
        let (images, _) = newView()
        let imageBoard = pasteboard { $0.setData(rtfData(withImage), forType: .rtf) }
        _ = images.pasteRich(from: imageBoard)
        imageBoard.releaseGlobally()
        expect(!images.string.contains("\u{FFFC}") && images.string.contains("before") && images.string.contains("after"),
               "paste: an image in the paste is dropped and the words stay")
    }

    // MARK: Copying out

    private static func copyingOut(_ expect: (Bool, String) -> Void) {
        let text = "Heading\nitem one\nitem two\nplain red mark\n"
        let rich = Rich(string: text, spans: [
            span((text as NSString).range(of: "red").location, 3) { $0.color = .red },
            span((text as NSString).range(of: "mark").location, 4) { $0.highlight = .yellow; $0.bold = true },
        ], blocks: [
            block(0, 7, .init(kind: .h1)),
            block(8, 8, .init(kind: .bullet)),
            block(17, 8, .init(kind: .bullet)),
        ])
        let out = RichCopyExport.attributed(rich)
        var cream = false
        var sawRed = false
        out.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: out.length)) { value, range, _ in
            guard let color = (value as? NSColor)?.usingColorSpace(.sRGB) else { return }
            if abs(color.redComponent - 0xF3 / 255) < 0.02 && abs(color.greenComponent - 0xEE / 255) < 0.02 { cream = true }
            if (out.string as NSString).substring(with: range).contains("red") { sawRed = abs(color.redComponent - CGFloat(0xA6) / 255) < 0.02 }
        }
        expect(!cream, "copy: the pad's cream ink is never written")
        expect(sawRed, "copy: a colour token is written in its light-surface shade")
        let plain = RichCopyExport.plain(rich)
        expect(plain == "Heading\n\u{2022} item one\n\u{2022} item two\nplain red mark\n", "copy: plain text has markers and no Markdown (\(plain.debugDescription))")
        expect(!plain.contains("**") && !plain.contains("#") && !plain.contains("- "), "copy: no Markdown syntax in the plain string")
        let data = RichCopyExport.rtf(rich)
        expect((data?.count ?? 0) > 100, "copy: RTF is produced")
        if let data, let back = NSAttributedString(rtf: data, documentAttributes: nil) {
            let again = ScratchpadRichText(normalizing: back)
            expect(again.string.contains("item one") && again.spans.contains { $0.inline.color == .red && $0.inline.bold == false }
                   && again.spans.contains { $0.inline.highlight == .yellow && $0.inline.bold },
                   "copy: the RTF reads back with its colour, highlight and bold")
            expect(again.lineStyles.first?.kind == .h1, "copy: and the heading is still a heading")
        } else {
            expect(false, "copy: the RTF reads back")
        }
        // The pasteboard gets RTF and a plain string.
        let board = pasteboard { _ in }
        RichCopyExport.write(rich, to: board)
        expect(board.types?.contains(.rtf) == true && board.string(forType: .string) == plain, "copy: RTF and plain text are written")
        board.releaseGlobally()
        // Cmd-C in the editor on a dark pad.
        let (view, _) = newView(.dark)
        view.load(rich)
        view.setSelectedRange(NSRange(location: 0, length: view.string.utf16.count))
        let copyBoard = pasteboard { _ in }
        expect(view.writeSelection(to: copyBoard, types: [.rtf]), "copy: the editor writes its selection")
        expect(copyBoard.string(forType: .string)?.contains("\u{2022} item one") == true, "copy: the selection carries its markers")
        copyBoard.releaseGlobally()
    }

    // MARK: Typing

    private static func typing(_ expect: (Bool, String) -> Void) {
        func type(_ view: RichPadTextView, _ text: String) {
            for character in text {
                if character == "\n" { view.insertNewline(nil) }
                else { view.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0)) }
            }
        }
        // Markdown shortcuts at the start of a line.
        let shortcuts: [(String, Rich.Kind, Int?)] = [
            ("# ", .h1, nil), ("## ", .h2, nil), ("### ", .h3, nil), ("- ", .bullet, nil), ("* ", .bullet, nil),
            ("1. ", .numbered, nil), ("[] ", .task, nil), ("> ", .quote, nil),
        ]
        for (prefix, kind, _) in shortcuts {
            let (view, _) = newView()
            type(view, prefix + "word")
            let rich = view.richContent
            expect(view.string == "word" && rich.lineStyles.first?.kind == kind,
                   "typing: \(prefix.debugDescription) at the start of a line becomes \(kind) (\(view.string.debugDescription), \(rich.lineStyles))")
        }
        let (mid, _) = newView()
        type(mid, "say - hello")
        expect(mid.string == "say - hello" && !mid.richContent.hasFormatting, "typing: a dash inside a line is just a dash")
        let (heading, _) = newView()
        type(heading, "# title ")
        type(heading, "- ")
        expect(heading.string == "title - " && heading.richContent.lineStyles.first?.kind == .h1,
               "typing: the shortcut only fires on a plain line")

        // QA: "# " typed on a new bullet line, then more text, must keep every typed character.
        for (typed, label) in [("# ", "heading"), ("- ", "bullet"), ("> ", "quote"), ("[] ", "task")] {
            let (afterBullet, _) = newView()
            type(afterBullet, "- one\ntwo\n")
            type(afterBullet, typed + "typed text")
            let kinds = afterBullet.richContent.lineStyles.map(\.kind)
            expect(afterBullet.string.hasSuffix("typed text") && afterBullet.string.hasPrefix("one\ntwo\n"),
                   "typing: \(typed.debugDescription) on a new bullet line keeps what is typed after it (\(label): \(afterBullet.string.debugDescription), \(kinds))")
        }
        // The same at the end of a bullet that has text: the characters are text there.
        let (endOfBullet, _) = newView()
        type(endOfBullet, "- one")
        type(endOfBullet, " # more")
        expect(endOfBullet.string == "one # more", "typing: '# ' inside a bullet line is just text (\(endOfBullet.string.debugDescription))")

        // What the editor publishes must already be what the model keeps, or the
        // host sees a "different" value on every update and reloads it over live typing.
        for source in ["- one\ntwo\n", "- one\n", "- one\n# ", "# T\n", "[] a\n", "1. a\n", "> q\n"] {
            let (published, _) = newView()
            type(published, source)
            let content = published.richContent
            expect(content == content.sanitized(),
                   "typing: the published content is already what the model keeps for \(source.debugDescription) (\(content) vs \(content.sanitized()))")
        }
        // QA 17/17b: a loaded pad, caret at the end of a bullet, Return (twice), "# ", text.
        for returns in [1, 2] {
            let (loadedPad, _) = newView()
            loadedPad.load(Rich(markdown: "Untouched pad line one\n- keep me\n- and me too"))
            loadedPad.setSelectedRange(NSRange(location: (loadedPad.string as NSString).length, length: 0))
            for _ in 0..<returns { loadedPad.insertNewline(nil) }
            type(loadedPad, "# ")
            let beforeText = loadedPad.richContent.lineStyles.last?.kind
            type(loadedPad, "heading text")
            // One Return leaves an empty bullet: "# " is text there. Two leave a plain line: it is a shortcut.
            let kept = returns == 1 ? loadedPad.string.hasSuffix("\n# heading text") : loadedPad.string.hasSuffix("\nheading text")
            let lastKind = loadedPad.richContent.lineStyles.last?.kind
            expect(kept && lastKind == (returns == 1 ? .bullet : .h1),
                   "typing: a loaded pad, \(returns) Return(s), '# ' and text keeps every typed character (\(loadedPad.string.debugDescription), \(String(describing: lastKind)))")
        }
        // One undo puts the typed characters back.
        let (undo, _) = newView()
        type(undo, "- ")
        undo.undoManager?.undo()
        expect(undo.string.isEmpty || undo.string == "- " || undo.richContent.lineStyles.first?.kind != .bullet,
               "typing: undo of a shortcut does not leave a bullet over the dash")

        // Lists continue on Return and end on a second Return.
        let (list, _) = newView()
        type(list, "- one\ntwo\n\nplain")
        var kinds = list.richContent.lineStyles.map(\.kind)
        expect(list.string == "one\ntwo\nplain" && kinds == [.bullet, .bullet, .paragraph],
               "typing: a list continues, an empty item ends it (\(kinds), \(list.string.debugDescription))")

        // After a heading the next line is body text.
        let (afterHeading, _) = newView()
        type(afterHeading, "# Title\nbody")
        kinds = afterHeading.richContent.lineStyles.map(\.kind)
        expect(kinds == [.h1, .paragraph], "typing: Return at the end of a heading starts a plain line (\(kinds))")

        // Tasks continue unchecked.
        let (tasks, _) = newView()
        type(tasks, "[] a\nb")
        tasks.setLineBlock(.init(kind: .task, checked: true), at: 0)
        type(tasks, "\nc")
        let taskStyles = tasks.richContent.lineStyles
        expect(taskStyles.map(\.kind) == [.task, .task, .task] && taskStyles.map(\.checked) == [true, false, false],
               "typing: a new task is unchecked, checking one leaves the others (\(taskStyles))")

        // Backspace at the start of a styled line removes the style, not the line.
        let (back, _) = newView()
        type(back, "- item")
        back.setSelectedRange(NSRange(location: 0, length: 0))
        back.deleteBackward(nil)
        expect(back.string == "item" && back.richContent.lineStyles.first?.kind == .paragraph,
               "typing: backspace at the start of a bullet removes the bullet first")

        // Tab and shift-tab nest a list item.
        let (nest, _) = newView()
        type(nest, "- a\nb")
        nest.insertTab(nil)
        expect(nest.richContent.lineStyles.map(\.depth) == [0, 1], "typing: Tab nests a list item")
        nest.insertBacktab(nil)
        expect(nest.richContent.lineStyles.map(\.depth) == [0, 0], "typing: Shift-Tab brings it back")

        // Marks: selection, typing style, and state.
        let (marks, _) = newView()
        type(marks, "plain bold plain")
        marks.setSelectedRange(NSRange(location: 6, length: 4))
        marks.apply(.bold)
        marks.apply(.color(.green))
        marks.apply(.highlight(.pink))
        var rich = marks.richContent
        expect(rich.spans == [span(6, 4) { $0.bold = true; $0.color = .green; $0.highlight = .pink }],
               "marks: bold, colour and highlight on a selection (\(rich.spans))")
        expect(marks.string == "plain bold plain", "marks: no character changed")
        marks.setSelectedRange(NSRange(location: 6, length: 4))
        marks.apply(.bold)
        expect(marks.richContent.spans.first?.inline.bold == false, "marks: a second press turns bold off")
        marks.setSelectedRange(NSRange(location: 16, length: 0))
        marks.apply(.italic)
        type(marks, " end")
        rich = marks.richContent
        expect(rich.string.hasSuffix("plain end") && rich.spans.contains { $0.inline.italic && $0.start == 16 && $0.length == 4 },
               "marks: with nothing selected a mark sets the typing style (\(rich.spans))")
        marks.setSelectedRange(NSRange(location: 0, length: marks.string.utf16.count))
        marks.apply(.clear)
        expect(!marks.richContent.hasFormatting, "marks: clear formatting removes every mark")

        // A link on a selection; a pasted-over mark; link stops at its end.
        let (link, _) = newView()
        type(link, "see docs now")
        link.setSelectedRange(NSRange(location: 4, length: 4))
        link.apply(.link("https://example.com/d"))
        link.apply(.link("javascript:alert(1)"))
        expect(link.richContent.spans.compactMap(\.inline.link) == ["https://example.com/d"],
               "marks: a good link is set and a javascript: link is refused")
        link.setSelectedRange(NSRange(location: 8, length: 0))
        type(link, "X")
        expect(link.richContent.spans.compactMap(\.inline.link) == ["https://example.com/d"]
               && link.richContent.spans.first.map { $0.length } == 4,
               "marks: text typed right after a link is not part of it")

        // The format state the bar shows.
        let (state, _) = newView()
        type(state, "- item")
        state.setSelectedRange(NSRange(location: 0, length: 4))
        state.apply(.bold)
        let shown = ScratchpadRichFormatState(rich: state.richContent, selection: state.selectedRange(), typing: state.typingInline)
        expect(shown.bold && shown.bullet && !shown.italic && !shown.heading, "state: bold and bullet show pressed")

        // Task checkboxes toggle as one undo step.
        let (task, _) = newView()
        type(task, "[] do it")
        // No event loop here, so close the typing step the way one pass of it would.
        task.undoManager?.groupsByEvent = false
        task.undoManager?.endUndoGrouping()
        task.undoManager?.beginUndoGrouping()
        task.setLineBlock(.init(kind: .task, checked: true), at: 0)
        task.undoManager?.endUndoGrouping()
        expect(task.richContent.lineStyles.first?.checked == true, "task: checked")
        task.undoManager?.undo()
        expect(task.richContent.lineStyles.first?.checked == false && task.string == "do it", "task: one undo unchecks it (\(task.richContent.lineStyles), \(task.string.debugDescription), undo=\(task.undoManager?.canUndo as Any))")

        // Pad switching reloads without publishing or keeping undo.
        let (swap, _) = newView()
        type(swap, "first")
        swap.load(Rich(string: "second pad", spans: [span(0, 6) { $0.bold = true }]))
        expect(swap.string == "second pad" && swap.richContent.spans.first?.inline.bold == true, "load: switching pads shows the other pad")
        expect(swap.undoManager?.canUndo != true, "load: undo does not reach into the previous pad")

        // A trailing empty list item survives the round trip.
        let (trail, _) = newView()
        type(trail, "- a\n")
        expect(trail.richContent.lineStyles.map(\.kind) == [.bullet, .bullet] && trail.string == "a\n",
               "typing: the new empty bullet is part of the note (\(trail.richContent.lineStyles))")
        let reloaded = trail.richContent
        let (again, _) = newView()
        again.load(reloaded)
        expect(again.richContent == reloaded, "typing: and survives a reload")
    }

    // MARK: Link colour

    private static func linkColour(_ expect: (Bool, String) -> Void) {
        var fills: [(String, LuskoPadRGB)] = LuskoPadColor.allCases.compactMap { color in color.fill.map { (color.rawValue, $0) } }
        fills += [("system light", LuskoPadRGB(hex: 0xFFFFFF)), ("system dark", LuskoPadRGB(hex: 0x1E1E1E)),
                  ("system dark raised", LuskoPadRGB(hex: 0x3A3A3C)), ("island", LuskoPadRGB(hex: 0x000000))]
        for (name, fill) in fills {
            let surface = ScratchpadRichSurface.surface(forFill: fill)
            let ratio = surface.link.contrast(with: fill)
            expect(ratio >= 4.5, "link colour: \(name) is \(ratio), needs 4.5")
        }
        let (view, _) = newView(.dark)
        view.load(Rich(string: "a link", spans: [span(2, 4) { $0.link = "https://example.com" }]))
        let color = (view.textStorage?.attribute(.foregroundColor, at: 3, effectiveRange: nil) as? NSColor)?.usingColorSpace(.sRGB)
        let palette = ScratchpadRichSurface.dark.link
        expect(color.map { abs($0.redComponent - CGFloat(palette.r) / 255) < 0.01 && abs($0.blueComponent - CGFloat(palette.b) / 255) < 0.01 } == true,
               "link colour: a link on a dark pad is drawn in the palette's blue, not the system accent")
        expect(view.linkTextAttributes?[.foregroundColor] as? NSColor == view.style.linkColor,
               "link colour: the text view's own link colour is the palette's too")
    }
}
