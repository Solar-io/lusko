// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-6 (docs/lusko/WPW-WRITER.md §5.3 Manual, §4.1 layers 2 and 3). PURE and TEST-LINKED: no system calls. The
// hotkey, the Raycast command and the AppleScript `writer fix` all end up in `LuskoWriterManualController.run`, which
// is driven here against a scripted field and a scripted clipboard layer and in the app against the real ones.
//
//   gate      may Strike touch this app at all (paused, off, secure input, password manager, terminal)?
//   scope     the selection if there is one, else the whole field where the app allows it, else the caret's line.
//   fix       the full pipeline, body pass included, one line at a time, serially, inside a 3 s budget. Models are
//             used while the model budget lasts; the remaining lines run on rules only; past the hard deadline the
//             whole pass is abandoned and NOTHING is written.
//   verify    the field is read again; a different process, text or selection means NOTHING is written.
//   write     AX range write with read-back, else the clipboard layer (copy/paste with the user's clipboard put back).
//
// Typed text is never logged: outcomes carry counts and codes only.

import Foundation

enum LuskoWriterManualLimits {
    /// §5.3: the longest text Manual works on.
    static let maxUnits = 20_000
    /// The whole press, read to write.
    static let totalBudget: TimeInterval = 3
    /// Model jobs are only started inside this window; afterwards each remaining line runs on rules alone.
    static let modelBudget: TimeInterval = 1.8
    /// The fix phase ends here; the rest of the budget belongs to the write.
    static let writeReserve: TimeInterval = 0.5
    /// A HUD spinner appears if the pass is still running after this long.
    static let hudDelay: TimeInterval = 0.3
}

// MARK: - gate

enum LuskoWriterManualRefusal: Equatable {
    case masterOff, paused, secureInput, ownWindow, lockedApp, terminal, appOff

    var message: String {
        switch self {
        case .masterOff: return "Strike is turned off."
        case .paused: return "Strike is paused. Resume it to fix text."
        case .secureInput: return "A password field is active, so Strike did nothing."
        case .ownWindow: return "Strike does not fix text in its own windows."
        case .lockedApp: return "Strike never works in password managers."
        case .terminal: return "Strike does not rewrite text in terminals."
        case .appOff: return "Strike is off for this app. Turn it on in Strike's app list."
        }
    }
}

enum LuskoWriterManualGate {
    /// Lusko itself is in front: Off and Paused are still the answer that matters (the live check pauses Strike while the app
    /// it just launched holds focus), and only then is it "its own windows".
    static func ownProcessRefusal(enabled: Bool, paused: Bool) -> LuskoWriterManualRefusal {
        if !enabled { return .masterOff }
        return paused ? .paused : .ownWindow
    }

    /// Manual is an explicit request, so it works in every mode except Off; the hard refusals match §7.
    static func check(bundleID: String, settings: LuskoWriterSettings, paused: Bool, secureInput: Bool, ownWindowKey: Bool,
                      autoDowngraded: Bool, ownBundleID: String) -> LuskoWriterManualRefusal? {
        if !settings.enabled { return .masterOff }
        if paused { return .paused }
        let resolution = settings.resolve(bundleID: bundleID, secureInput: secureInput, ownWindowKey: ownWindowKey,
                                          autoDowngraded: autoDowngraded, ownBundleID: ownBundleID)
        switch resolution.source {
        case .secureInput: return .secureInput
        case .ownWindow: return .ownWindow
        case .lockedPasswordManager: return .lockedApp
        default: break
        }
        if LuskoWriterAppRules.isTerminal(bundleID) { return .terminal }
        if resolution.mode == .off { return .appOff }
        if resolution.mode == .endingOnly { return .terminal }
        return nil
    }
}

// MARK: - scope

enum LuskoWriterManualScopeKind: String, Equatable { case selection, wholeField, paragraph }

struct LuskoWriterManualTarget: Equatable {
    /// UTF-16 range in the field.
    var range: NSRange
    var text: String
    var kind: LuskoWriterManualScopeKind
    /// The selection began inside a protected token (a mention, a `#channel`) and `range` was widened back to its start.
    var widened = false
}

enum LuskoWriterManualTargetResult: Equatable {
    case target(LuskoWriterManualTarget)
    /// Nothing but whitespace, or no text at all.
    case empty
    case tooLong(Int)
}

enum LuskoWriterManualScope {
    /// Select-all in a spreadsheet selects every cell, so the whole-field scope is never offered there.
    static func wholeFieldAllowed(bundleID: String) -> Bool {
        let id = bundleID.lowercased()
        return !LuskoWriterAppRules.spreadsheets.contains { $0.lowercased() == id }
    }

    static func isBlank(_ text: String) -> Bool { text.allSatisfy { $0.isWhitespace } }

    /// §5.3: the selection if non-empty, else the whole field if the app allows it, else the current paragraph.
    static func target(value: String, selection: NSRange, wholeFieldAllowed: Bool) -> LuskoWriterManualTargetResult {
        let ns = value as NSString
        var range: NSRange
        var widened = false
        let kind: LuskoWriterManualScopeKind
        if selection.length > 0 {
            range = selection
            kind = .selection
        } else if wholeFieldAllowed {
            range = NSRange(location: 0, length: ns.length)
            kind = .wholeField
        } else {
            guard let paragraph = paragraphRange(in: ns, caret: selection.location) else { return .empty }
            range = paragraph
            kind = .paragraph
        }
        guard range.length > 0, NSMaxRange(range) <= ns.length else { return .empty }
        if range.length > LuskoWriterManualLimits.maxUnits { return .tooLong(range.length) }
        var text = ns.substring(with: range)
        if isBlank(text) { return .empty }
        // A selection that starts inside a mention is judged with its `@`, which keeps the mention protected.
        let prefix = ns.substring(to: range.location)
        if kind == .selection, text.first?.isWhitespace == false, LuskoWriterText.continuesProtectedToken(after: prefix, into: text) {
            let back = prefix.unicodeScalars.reversed().prefix(while: { !$0.properties.isWhitespace }).reduce(0) { $0 + $1.utf16.count }
            range = NSRange(location: range.location - back, length: range.length + back)
            text = ns.substring(with: range)
            widened = true
        }
        return .target(LuskoWriterManualTarget(range: range, text: text, kind: kind, widened: widened))
    }

    /// The caret's paragraph without its line break; a caret on an empty line falls back to the paragraph just above.
    static func paragraphRange(in ns: NSString, caret: Int) -> NSRange? {
        guard ns.length > 0, caret >= 0, caret <= ns.length else { return nil }
        func isBreak(at index: Int) -> Bool {
            guard let scalar = Unicode.Scalar(ns.character(at: index)) else { return false }
            return scalar == "\n" || scalar == "\r"
        }
        func trimmed(_ r: NSRange) -> NSRange {
            var length = r.length
            while length > 0, isBreak(at: r.location + length - 1) { length -= 1 }
            return NSRange(location: r.location, length: length)
        }
        func usable(_ r: NSRange) -> Bool { r.length > 0 && !isBlank(ns.substring(with: r)) }

        // A caret at the very end, right after a line break, is clamped onto that break and so lands on the line above.
        let here = trimmed(ns.paragraphRange(for: NSRange(location: min(caret, ns.length - 1), length: 0)))
        if usable(here) { return here }
        guard here.location > 0 else { return nil }
        let above = trimmed(ns.paragraphRange(for: NSRange(location: here.location - 1, length: 0)))
        return usable(above) ? above : nil
    }
}

// MARK: - the fix

struct LuskoWriterManualFixResult: Equatable {
    var text: String
    /// Word, capital and end-mark edits that were applied, over all lines.
    var edits: Int
    var lines: Int
    /// Lines that ran without the model because its budget was spent (or it was not wanted).
    var rulesOnlyLines: Int
    var timedOut: Bool
    var cancelled: Bool
    /// WPW-7 delta (spec 1): the result lost too much text or dropped words, so it was thrown away and the field is untouched.
    var unsafe = false
    /// Sentences whose model answer is a LARGE change (more than a quarter of the words, or several words that were not typed): they are
    /// not applied behind the writer's back. `text` leaves them as typed; `proposalText` has them applied, for a preview.
    var heldBack = 0
    var proposalText: String?
    /// Sentences the model was asked about and its answer was refused by a guard (counts and codes, never text).
    var refusedSentences = 0
    var refusalCodes: [String] = []
    /// Manual rewrite only: sentences the model returned unchanged. Feeds `writer status` ("the model answered with the same text").
    var modelReturnedSame = 0
}

enum LuskoWriterManualSafety {
    /// A fix may not make the text shrink by more than this share (Charm's guard: a selection fix aborts if the text shrinks).
    static let maxShrink = 0.15

    /// True when `fixed` is not a safe replacement for `original`: it shrank past `maxShrink` (for text over 20 characters), or it lost
    /// words. Strike swaps one word for another, adds a capital, an end mark or a comma, and the model path also collapses a doubled word
    /// ("the the") or joins a split one ("week day"); those deletions are expected and never count as a loss. The fixer asks this of
    /// ONE SENTENCE (or line) at a time, so an unsafe sentence stays as typed and the others still land (guard audit G2).
    static func isUnsafe(original: String, fixed: String) -> Bool {
        let explained = explainedWordLoss(original: original, fixed: fixed)
        let lost = LuskoWriterText.words(in: original).count - LuskoWriterText.words(in: fixed).count
        if lost > explained { return true }
        // The shrink test judges text whose words all survive or whose loss is not explained; a collapsed or joined word shrinks it by design.
        let before = original.utf16.count, after = fixed.utf16.count
        if explained == 0, before > 20, Double(after) < Double(before) * (1 - maxShrink) { return true }
        return false
    }

    /// Words that may have gone: a word typed twice in a row, and two neighbours that now stand as one word.
    static func explainedWordLoss(original: String, fixed: String) -> Int {
        let typed = LuskoWriterText.words(in: original).map { LuskoWriterDictionary.key($0.text) }
        let now = Set(LuskoWriterText.words(in: fixed).map { LuskoWriterDictionary.key($0.text) })
        var explained = 0
        var index = 1
        while index < typed.count {
            if typed[index] == typed[index - 1] { explained += 1 }
            else if now.contains(typed[index - 1] + typed[index]) { explained += 1; index += 1 }
            index += 1
        }
        return explained
    }
}

enum LuskoWriterManualFixer {
    /// Runs the pipeline over `original` one line at a time, in order. Line breaks and each line's own leading and
    /// trailing whitespace are carried over untouched. `started` is when the press began, so time spent reading the
    /// field counts against the same budget.
    static func fix(_ original: String, base: LuskoWriterPipelineOptions, spell: LuskoWriterSpellChecking,
                    engine: LuskoWriterCompleting?, started: TimeInterval, now: () -> TimeInterval,
                    isCancelled: () -> Bool) -> LuskoWriterManualFixResult {
        let modelEnd = started + LuskoWriterManualLimits.modelBudget
        let hardEnd = started + LuskoWriterManualLimits.totalBudget - LuskoWriterManualLimits.writeReserve
        // Not `split(separator: "\n")`: a Swift Character "\r\n" is one grapheme and would never equal "\n", so a CRLF
        // document would be a single line. NSString components work on UTF-16 and keep the CR with its line.
        let lines = original.components(separatedBy: "\n")
        var out = [String]()
        var edits = 0
        var rulesOnly = 0
        var done = 0
        var heldBack = 0, refusedSentences = 0, unsafeUnits = 0
        var refusalCodes = [String]()
        var proposals = [String]()
        func abandoned(timedOut: Bool) -> LuskoWriterManualFixResult {
            LuskoWriterManualFixResult(text: original, edits: 0, lines: done, rulesOnlyLines: rulesOnly, timedOut: timedOut,
                                       cancelled: !timedOut)
        }
        for line in lines {
            if isCancelled() { return abandoned(timedOut: false) }
            if now() >= hardEnd { return abandoned(timedOut: true) }
            let (lead, core, trail) = split(line)
            if core.isEmpty { out.append(line); proposals.append(line); continue }
            var options = base
            let remainingModel = modelEnd - now()
            options.useModel = base.useModel && engine != nil && remainingModel > 0.05
            options.budget = max(0, remainingModel)
            options.bodyTimeout = min(base.bodyTimeout, max(0.05, remainingModel))
            options.pickTimeout = min(base.pickTimeout, max(0.05, remainingModel))
            options.labelTimeout = min(base.labelTimeout, max(0.05, remainingModel))
            if !options.useModel { rulesOnly += 1 }
            if options.useModel, let engine {
                // The model path reviews one sentence at a time (never the whole line as one target): a refusal or a bad
                // answer for one sentence leaves only that sentence as typed. A large change is NOT applied by itself, as on the
                // live path: it is held back as a proposal, and shown first when the preview is on.
                var fixedLine = "", proposalLine = ""
                for piece in sentencePieces(core) {
                    if piece.isSentence, now() < modelEnd {
                        let target = LuskoWriterReviewTarget(text: piece.text, start: 0,
                                                             preceding: String((fixedLine).suffix(LuskoWriterL2.contextCharacters)), finished: true)
                        let r = LuskoWriterSentenceReview.review(target, options: options, spell: spell, engine: engine, useRulesFallback: true,
                                                                 timeout: options.bodyTimeout, wordsOnly: false, now: now)
                        if let code = r.refusedBy, r.modelCalled {
                            refusedSentences += 1
                            if !refusalCodes.contains(code) { refusalCodes.append(code) }
                        }
                        if r.text != piece.text, LuskoWriterManualSafety.isUnsafe(original: piece.text, fixed: r.text) {
                            // This sentence would lose words: it stays as typed. The other sentences are not affected.
                            unsafeUnits += 1
                            fixedLine += piece.text
                            proposalLine += piece.text
                        } else if r.text != piece.text, r.offer || addsTooManyWords(piece.text, r.text) {
                            // Routed like the live path: a big change is a proposal, never applied unasked.
                            heldBack += 1
                            fixedLine += piece.text
                            proposalLine += r.text
                        } else {
                            if r.text != piece.text { edits += LuskoWriterAlignment.edits(from: piece.text, to: r.text)?.count ?? 1 }
                            fixedLine += r.text
                            proposalLine += r.text
                        }
                    } else {
                        fixedLine += piece.text
                        proposalLine += piece.text
                    }
                }
                proposals.append(lead + proposalLine + trail)
                out.append(lead + fixedLine + trail)
                done += 1
                continue
            }
            let result = LuskoWriterPipeline.run(core, options: options, spell: spell, engine: engine, now: now)
            // The rules path judges one line at a time too: an unsafe line stays as typed, the others still land.
            let lineSafe = result.text == core || !LuskoWriterManualSafety.isUnsafe(original: core, fixed: result.text)
            if !lineSafe { unsafeUnits += 1 }
            proposals.append(lead + (lineSafe ? result.text : core) + trail)
            out.append(lead + (lineSafe ? result.text : core) + trail)
            if lineSafe { edits += result.edits.count }
            done += 1
        }
        if isCancelled() { return abandoned(timedOut: false) }
        if now() >= hardEnd + LuskoWriterManualLimits.writeReserve { return abandoned(timedOut: true) }
        var result = finish(original: original, joined: out.joined(separator: "\n"), edits: edits, lines: done, rulesOnly: rulesOnly,
                            unsafeUnits: unsafeUnits)
        result.heldBack = heldBack
        result.refusedSentences = refusedSentences
        result.refusalCodes = refusalCodes
        if heldBack > 0 { result.proposalText = proposals.joined(separator: "\n") }
        return result
    }

    /// Words in the answer that were not typed, beyond a quarter of the sentence (at least three): treated as a proposal, not applied.
    static func addsTooManyWords(_ typed: String, _ answer: String) -> Bool {
        var pool = [String: Int]()
        for w in LuskoWriterText.words(in: typed).map({ LuskoWriterDictionary.key($0.text) }) { pool[w, default: 0] += 1 }
        var fresh = 0, total = 0
        for w in LuskoWriterText.words(in: answer).map({ LuskoWriterDictionary.key($0.text) }) {
            total += 1
            if pool[w, default: 0] > 0 { pool[w]! -= 1 } else { fresh += 1 }
        }
        return fresh > max(3, Int((0.25 * Double(total)).rounded(.up)))
    }

    /// The last step of a fix. The word-count and shrink check ran on each sentence (or line) already, so a sentence that would have lost
    /// words stayed as typed and the rest of the field is fixed. When that left NOTHING changed, the result is flagged `unsafe` so the
    /// person is told why ("Strike's fix would have removed text") and not that there was nothing to fix.
    static func finish(original: String, joined: String, edits: Int, lines: Int, rulesOnly: Int, unsafeUnits: Int = 0) -> LuskoWriterManualFixResult {
        if unsafeUnits > 0, joined == original {
            return LuskoWriterManualFixResult(text: original, edits: 0, lines: lines, rulesOnlyLines: rulesOnly,
                                              timedOut: false, cancelled: false, unsafe: true)
        }
        return LuskoWriterManualFixResult(text: joined, edits: edits, lines: lines, rulesOnlyLines: rulesOnly,
                                          timedOut: false, cancelled: false)
    }

    /// A line cut into sentences and the whitespace between them. A mark ends a sentence only when whitespace follows it ("3.5" and
    /// "e.g.x" do not); a run of marks ("Hmmm...", "?!") is one boundary.
    static func sentencePieces(_ line: String) -> [(text: String, isSentence: Bool)] {
        let chars = Array(line)
        var pieces = [(text: String, isSentence: Bool)]()
        var current = ""
        var i = 0
        while i < chars.count {
            let c = chars[i]
            current.append(c)
            if ".?!".contains(c) {
                var j = i + 1
                while j < chars.count, ".?!".contains(chars[j]) { current.append(chars[j]); j += 1 }
                if j >= chars.count || chars[j].isWhitespace {
                    pieces.append((current, true)); current = ""
                    var ws = ""
                    while j < chars.count, chars[j].isWhitespace { ws.append(chars[j]); j += 1 }
                    if !ws.isEmpty { pieces.append((ws, false)) }
                    i = j; continue
                }
                i = j; continue
            }
            i += 1
        }
        if !current.isEmpty { pieces.append((current, current.unicodeScalars.contains { LuskoWriterText.isLetter($0) })) }
        return pieces
    }

    /// (leading whitespace, the line, trailing whitespace), where only horizontal whitespace and a stray `\r` count.
    static func split(_ line: String) -> (String, String, String) {
        var scalars = Array(line.unicodeScalars)
        var lead = String.UnicodeScalarView()
        var trail = [Unicode.Scalar]()
        while let first = scalars.first, first.properties.isWhitespace { lead.append(first); scalars.removeFirst() }
        while let last = scalars.last, last.properties.isWhitespace { trail.insert(last, at: 0); scalars.removeLast() }
        var core = String.UnicodeScalarView(); core.append(contentsOf: scalars)
        var tail = String.UnicodeScalarView(); tail.append(contentsOf: trail)
        return (String(lead), String(core), String(tail))
    }
}

// MARK: - outcome

enum LuskoWriterManualMethod: String, Equatable { case ax, paste }

enum LuskoWriterManualFailure: String, Equatable {
    case axRejected, axReadback, copyFailed, pasteFailed, clipboardBusy, noAccess
    /// WPW-7 delta: the fix would have removed text, so Strike changed nothing.
    case unsafeResult

    var message: String {
        switch self {
        case .axRejected: return "The app would not accept the change."
        case .axReadback: return "Strike could not confirm the change. Press \u{2318}Z if the text looks wrong."
        case .copyFailed: return "Strike could not copy the text from this app."
        case .pasteFailed: return "Strike could not paste the fixed text."
        case .clipboardBusy: return "The clipboard is in use, so Strike did nothing."
        case .noAccess: return "Strike cannot read text in this app. Select the text, then try again."
        case .unsafeResult: return "Strike's fix would have removed text, so it changed nothing."
        }
    }
}

enum LuskoWriterManualOutcome: Equatable {
    case fixed(method: LuskoWriterManualMethod, scope: LuskoWriterManualScopeKind, edits: Int)
    case unchanged(scope: LuskoWriterManualScopeKind)
    /// The model proposed bigger changes than Strike applies by itself; nothing was written (turn the preview on to see them).
    case heldBack(count: Int)
    /// The model's answer was refused by a guard on every sentence it was asked about: this is NOT "nothing to change".
    case couldNotReview(reason: String)
    case refused(LuskoWriterManualRefusal)
    case nothingToFix
    case tooLong(Int)
    /// The field, its text or its selection, or the frontmost app, changed while Strike worked. Nothing was written.
    case fieldChanged
    case cancelled
    case timedOut
    /// Another Manual pass is still running.
    case busy
    case failed(LuskoWriterManualFailure)

    var isFixed: Bool { if case .fixed = self { return true }; return false }

    /// A plain sentence for the HUD and for an AppleScript error; nil when the press worked.
    var errorMessage: String? {
        switch self {
        case .fixed, .unchanged: return nil
        case .heldBack(let n): return "Strike has bigger changes to suggest in \(n) sentence\(n == 1 ? "" : "s"). Turn on the preview to review them."
        case .couldNotReview(let reason): return "Strike could not review this text: \(reason)."
        case .refused(let why): return why.message
        case .nothingToFix: return "There is no text to fix. Select some text or click in a field with text."
        case .tooLong(let n): return "That is \(n) characters; Strike fixes at most \(LuskoWriterManualLimits.maxUnits) at a time."
        case .fieldChanged: return "The text changed while Strike was working, so nothing was written."
        case .cancelled: return "Cancelled. Nothing was written."
        case .timedOut: return "That took too long, so Strike stopped and wrote nothing."
        case .busy: return "Strike is already fixing text. Wait for it to finish."
        case .failed(let why): return why.message
        }
    }

    /// The reply of `writer fix`. Counts and codes only, never text.
    var json: String? {
        let object: [String: Any]
        switch self {
        case .fixed(let method, let scope, let edits):
            object = ["result": "fixed", "method": method.rawValue, "scope": scope.rawValue, "edits": edits]
        case .unchanged(let scope):
            object = ["result": "unchanged", "scope": scope.rawValue, "edits": 0]
        case .heldBack(let n):
            object = ["result": "held-back", "sentences": n]
        case .couldNotReview(let reason):
            object = ["result": "could-not-review", "reason": reason]
        default:
            return nil
        }
        return LuskoWriterJSON.string(object)
    }
}

enum LuskoWriterJSON {
    /// Sorted keys, no escaped slashes: stable output that tests and shell scripts can match literally.
    static func string(_ object: Any) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: - the two layers, as the controller sees them

protocol LuskoWriterManualField: AnyObject {
    /// The focused app right now; nil when it cannot be told.
    func frontmostPID() -> Int32?
    func read(pid: Int32, budget: TimeInterval) -> LuskoWriterFieldRead
    func replace(range: NSRange, with text: String, in reading: LuskoWriterFieldReading, budget: TimeInterval) -> LuskoWriterAXWriteResult
    /// The app is known to refuse AX range writes (learned), so the clipboard layer is used instead.
    func axWriteKnownBad() -> Bool
}

enum LuskoWriterManualCopy: Equatable {
    /// `selectedAll` is true when nothing was selected and the field was select-all'd first.
    case text(String, selectedAll: Bool)
    case nothingSelected
    case failed
}

/// The clipboard layer (Charm-style, but our own): copy with the user's clipboard saved, paste the fix, put it back.
protocol LuskoWriterManualPaste: AnyObject {
    /// Saves the user's clipboard. False when it cannot be saved whole (then nothing is touched).
    func begin() -> Bool
    func copy(selectAll: Bool) -> LuskoWriterManualCopy
    /// The pasteboard change count, to notice a copy made by someone else meanwhile.
    func changeCount() -> Int
    /// Puts the saved clipboard back, once; does nothing when it is already back or someone else has copied since.
    func restore()
    /// Pastes `text` over the selection. Waits for the shortcut to be sent; the paste helper restores the clipboard.
    func paste(_ text: String) -> Bool
}

// MARK: - the controller

struct LuskoWriterManualEnvironment {
    var settings: LuskoWriterSettings
    var spell: LuskoWriterSpellChecking
    var engine: LuskoWriterCompleting?
    var dictionary = LuskoWriterDictionary()
    var revertedWords: Set<String> = []
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    var isCancelled: () -> Bool = { false }
    /// RW3: the manual rewrite replaces the fix as the text transform (see `LuskoWriterManualRewrite`). Nil for a fix.
    var rewrite: ((String) -> LuskoWriterManualFixResult)?
    /// RW3: asked with the result before anything is written when the person chose "preview first". False cancels, nothing written.
    var confirm: ((String) -> Bool)?
}

final class LuskoWriterManualController {
    private let field: LuskoWriterManualField
    private let paste: LuskoWriterManualPaste?
    private let env: LuskoWriterManualEnvironment
    /// What the last `run` did besides its outcome: which route read the text and whether the model took part. No text.
    private(set) var trace = LuskoWriterManualTrace()

    init(field: LuskoWriterManualField, paste: LuskoWriterManualPaste?, env: LuskoWriterManualEnvironment) {
        self.field = field
        self.paste = paste
        self.env = env
    }

    /// One Manual press against the app `pid`/`bundleID` that was frontmost when it began. `started` is the press time.
    func run(bundleID: String, pid: Int32, started: TimeInterval) -> LuskoWriterManualOutcome {
        let remaining = { max(0.05, started + LuskoWriterManualLimits.totalBudget - self.env.now()) }
        switch field.read(pid: pid, budget: min(LuskoWriterDeadline.manual, remaining())) {
        case .timedOut: return .timedOut
        case .tooLong(let n): return .tooLong(n)
        case .unavailable:
            trace.read = "paste"
            return viaPaste(bundleID: bundleID, pid: pid, started: started, known: nil)
        case .ok(let first):
            trace.read = "ax"
            return viaAX(first, bundleID: bundleID, pid: pid, started: started)
        }
    }

    // MARK: AX

    private func viaAX(_ first: LuskoWriterFieldReading, bundleID: String, pid: Int32, started: TimeInterval) -> LuskoWriterManualOutcome {
        let target: LuskoWriterManualTarget
        switch LuskoWriterManualScope.target(value: first.value, selection: first.selection,
                                             wholeFieldAllowed: LuskoWriterManualScope.wholeFieldAllowed(bundleID: bundleID)) {
        case .empty: return .nothingToFix
        case .tooLong(let n): return .tooLong(n)
        case .target(let found): target = found
        }
        let fixed = fix(target.text, protectQuotes: target.kind != .selection, started: started)
        if let stopped = stopped(fixed) { return stopped }
        guard fixed.text != target.text else { return unchangedOutcome(fixed, scope: target.kind) }

        // The field has to be exactly as it was when it was read (§5.3), and still be in front.
        if let front = field.frontmostPID(), front != pid { return .fieldChanged }
        let second: LuskoWriterFieldReading
        switch field.read(pid: pid, budget: LuskoWriterDeadline.manual) {
        case .ok(let again) where again.isSameField(as: first): second = again
        case .timedOut: return .timedOut
        default: return .fieldChanged
        }
        if env.isCancelled() { return .cancelled }
        if env.now() >= started + LuskoWriterManualLimits.totalBudget { return .timedOut }

        // RW3 preview: the person may take seconds, so the field is checked again AFTER the answer, and the write uses that fresh reading.
        var writing = second
        if let confirm = env.confirm {
            guard confirm(fixed.text) else { return .cancelled }
            if let front = field.frontmostPID(), front != pid { return .fieldChanged }
            switch field.read(pid: pid, budget: LuskoWriterDeadline.manual) {
            case .ok(let again) where again.isSameField(as: first) && again.value == second.value && again.selection == second.selection:
                writing = again
            case .timedOut: return .timedOut
            default: return .fieldChanged
            }
        }
        let pasteable = paste != nil && target.kind != .paragraph && !target.widened
        if field.axWriteKnownBad(), pasteable {
            return viaPaste(bundleID: bundleID, pid: pid, started: started, known: (target.text, fixed))
        }
        let budget = min(LuskoWriterDeadline.manualWrite, max(0.2, started + LuskoWriterManualLimits.totalBudget - env.now()))
        switch field.replace(range: target.range, with: fixed.text, in: writing, budget: budget) {
        case .verified:
            return .fixed(method: .ax, scope: target.kind, edits: fixed.edits)
        case .rejected:
            // Nothing was written. Where the clipboard layer can do this scope, it gets the same fix.
            if pasteable {
                return viaPaste(bundleID: bundleID, pid: pid, started: started, known: (target.text, fixed))
            }
            return .failed(.axRejected)
        case .readbackMismatch: return .failed(.axReadback)
        case .focusMoved, .restored: return .failed(.axRejected)
        case .timedOut: return .timedOut
        }
    }

    // MARK: clipboard

    private func viaPaste(bundleID: String, pid: Int32, started: TimeInterval,
                          known: (original: String, fixed: LuskoWriterManualFixResult)?) -> LuskoWriterManualOutcome {
        guard let paste else { return .failed(.noAccess) }
        guard paste.begin() else { return .failed(.clipboardBusy) }
        defer { paste.restore() }

        let frontBefore = field.frontmostPID()
        let copied = paste.copy(selectAll: LuskoWriterManualScope.wholeFieldAllowed(bundleID: bundleID))
        let text: String
        let selectedAll: Bool
        switch copied {
        case .nothingSelected: return .nothingToFix
        case .failed: return .failed(.copyFailed)
        case .text(let got, let all): text = got; selectedAll = all
        }
        guard !LuskoWriterManualScope.isBlank(text) else { return .nothingToFix }
        guard text.utf16.count <= LuskoWriterManualLimits.maxUnits else { return .tooLong(text.utf16.count) }
        let scope: LuskoWriterManualScopeKind = selectedAll ? .wholeField : .selection
        let countAfterCopy = paste.changeCount()
        // The AX path already asked the person about exactly this text (the same captured fix): no second question.
        let alreadyConfirmed = known?.original == text

        let fixed: LuskoWriterManualFixResult
        if let known, known.original == text {
            fixed = known.fixed
        } else {
            fixed = fix(text, protectQuotes: selectedAll, started: started)
        }
        if let stopped = stopped(fixed) { return stopped }
        guard fixed.text != text else { return unchangedOutcome(fixed, scope: scope) }

        // Someone else copied, or another app came to the front: the selection is no longer ours to replace.
        if let before = frontBefore, let now = field.frontmostPID(), before != now || now != pid { return .fieldChanged }
        guard paste.changeCount() == countAfterCopy else { return .fieldChanged }
        if env.isCancelled() { return .cancelled }
        if env.now() >= started + LuskoWriterManualLimits.totalBudget { return .timedOut }

        // RW3 preview: the clipboard and the front app are checked again after the answer, before anything is restored or pasted.
        // A reply that took longer than the clipboard stayed unchanged (or the app stayed in front) is refused, and the defer restores.
        if !alreadyConfirmed, let confirm = env.confirm {
            guard confirm(fixed.text) else { return .cancelled }
            if let front = field.frontmostPID(), front != pid { return .fieldChanged }
            guard paste.changeCount() == countAfterCopy else { return .fieldChanged }
        }
        paste.restore()
        guard paste.paste(fixed.text) else { return .failed(.pasteFailed) }
        return .fixed(method: .paste, scope: scope, edits: fixed.edits)
    }

    // MARK: shared

    private func fix(_ text: String, protectQuotes: Bool, started: TimeInterval) -> LuskoWriterManualFixResult {
        let fixed = rulesFix(text, protectQuotes: protectQuotes, started: started)
        guard let rewrite = env.rewrite else { return noted(fixed) }
        // A rewrite runs the spelling and rules fixer FIRST, then the model rewrite on the fixed text: a sentence that already fits the
        // profile (the model is never asked) still gets its typos fixed. A fixer that stopped (unsafe, cancelled, out of time) stops all.
        if stopped(fixed) != nil { return noted(fixed) }
        var result = rewrite(fixed.text)
        result.edits += fixed.edits
        result.heldBack = fixed.heldBack
        return noted(result)
    }

    private func rulesFix(_ text: String, protectQuotes: Bool, started: TimeInterval) -> LuskoWriterManualFixResult {
        var options = LuskoWriterPipelineOptions()
        options.dialect = env.settings.dialect
        options.dictionary = env.dictionary
        options.revertedWords = env.revertedWords
        options.useModel = env.engine != nil
        options.bodyPass = true
        options.commas = env.settings.commas
        options.minModelWords = LuskoWriterModelPolicy.minSentenceWords
        options.protectQuotes = protectQuotes
        options.finalSentenceOnly = false
        var result = LuskoWriterManualFixer.fix(text, base: options, spell: env.spell, engine: env.engine, started: started,
                                                now: env.now, isCancelled: env.isCancelled)
        // Big changes are proposals. With the preview on, the writer sees them (and the field is re-checked after the answer) before
        // anything is written; without it they are left as typed and reported.
        if env.confirm != nil, result.heldBack > 0, let proposal = result.proposalText,
           !LuskoWriterManualSafety.isUnsafe(original: text, fixed: proposal) {
            result.text = proposal
        }
        return result
    }

    private func noted(_ result: LuskoWriterManualFixResult) -> LuskoWriterManualFixResult {
        trace.modelUsed = result.lines > result.rulesOnlyLines
        trace.modelReturnedSame = result.modelReturnedSame > 0
        return result
    }

    /// Why nothing was written, in terms the HUD can tell apart: nothing to change, bigger changes held back, or a review that failed.
    private func unchangedOutcome(_ fixed: LuskoWriterManualFixResult, scope: LuskoWriterManualScopeKind) -> LuskoWriterManualOutcome {
        if fixed.heldBack > 0 { return .heldBack(count: fixed.heldBack) }
        if fixed.refusedSentences > 0 { return .couldNotReview(reason: Self.reasonClass(fixed.refusalCodes.first ?? "")) }
        return .unchanged(scope: scope)
    }

    /// The class of a guard code, for a message: the code itself is for logs and `writer status`.
    static func reasonClass(_ code: String) -> String {
        switch code {
        case "engine-failed", "reply-frame", "not-sent": return "the model did not answer"
        case "L2-protected": return "it holds a link, code or name Strike will not touch"
        default: return "the model's answer failed a safety check"
        }
    }

    private func stopped(_ result: LuskoWriterManualFixResult) -> LuskoWriterManualOutcome? {
        if result.unsafe { return .failed(.unsafeResult) }
        if result.cancelled { return .cancelled }
        if result.timedOut { return .timedOut }
        return nil
    }
}

// MARK: - the AX layer, as the controller sees it

/// Adapts `LuskoWriterAX` to the controller and keeps the capability book up to date with what each attempt showed.
final class LuskoWriterAXManualField: LuskoWriterManualField {
    private let ax: LuskoWriterAX
    private let book: LuskoWriterCapabilityBook
    private let bundleID: () -> String
    private let frontmost: () -> Int32?

    init(ax: LuskoWriterAX, book: LuskoWriterCapabilityBook, bundleID: @escaping () -> String, frontmost: @escaping () -> Int32?) {
        self.ax = ax
        self.book = book
        self.bundleID = bundleID
        self.frontmost = frontmost
    }

    func frontmostPID() -> Int32? { frontmost() }

    func read(pid: Int32, budget: TimeInterval) -> LuskoWriterFieldRead {
        let result = ax.readField(pid: pid, budget: budget)
        switch result {
        case .ok, .tooLong: book.recordAXRead(bundleID(), works: true)
        case .unavailable: book.recordAXRead(bundleID(), works: false)
        case .timedOut: book.recordFailure(bundleID(), .axTimeout)
        }
        return result
    }

    func replace(range: NSRange, with text: String, in reading: LuskoWriterFieldReading, budget: TimeInterval) -> LuskoWriterAXWriteResult {
        let result = ax.replaceExact(range: range, with: text, in: reading, budget: budget)
        let id = bundleID()
        switch result {
        case .verified: book.recordAXWrite(id, works: true); book.recordSuccess(id)
        case .rejected: book.recordAXWrite(id, works: false); book.recordFailure(id, .axWriteRejected)
        case .readbackMismatch: book.recordAXWrite(id, works: false); book.recordFailure(id, .axReadbackMismatch)
        case .timedOut: book.recordFailure(id, .axTimeout)
        case .focusMoved, .restored: break
        }
        return result
    }

    func axWriteKnownBad() -> Bool { book.capability(for: bundleID()).axWrite == .no }
}
