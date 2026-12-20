// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The SIMULATED HOST (STRIKE_INPUT_LAYER_REVIEW.md section 4). A fake text field (text, caret, selection) behind the real
// `LuskoWriterAXBackend`, plus the real tap brain (`LuskoWriterTapCore`), the real flow (`LuskoWriterFlowCore`), the real writer and the
// real hold machine, all on ONE virtual clock and a deterministic executor. A scripted typist feeds keys through the tap exactly as the
// window server would; whatever the tap lets through (and everything Strike posts or replays) reaches the field after the host's own lag.
//
// What the host can do (all seeded, all scripted): autocapitalise, autocorrect from a map, lag, silently swap its document with no event,
// hand out a stale AX answer, answer slowly, refuse AX, and (oracle self-tests only) drop or reorder events.
//
// Pass rule (the oracle): the final field text equals the same keys typed with Strike OFF, plus only the edits Strike logged. Nothing
// typed is ever logged outside a test failure message.

import CoreGraphics
import Foundation

// MARK: - the deterministic executor

final class SimExecutor {
    struct Event {
        let time: TimeInterval
        let seq: Int
        let queue: SimQueue?
        let work: () -> Void
    }

    private(set) var now: TimeInterval = 1000
    private var events = [Event]()
    private var seq = 0
    private(set) var ran = 0
    var clock: () -> TimeInterval { { [unowned self] in self.now } }

    func schedule(after seconds: TimeInterval, queue: SimQueue? = nil, _ work: @escaping () -> Void) {
        seq += 1
        events.append(Event(time: now + max(0, seconds), seq: seq, queue: queue, work: work))
    }

    func schedule(at time: TimeInterval, queue: SimQueue? = nil, _ work: @escaping () -> Void) {
        seq += 1
        events.append(Event(time: max(now, time), seq: seq, queue: queue, work: work))
    }

    /// The next runnable event at or before `limit` (events of a busy serial queue wait). Nil when none.
    private func next(upTo limit: TimeInterval) -> Int? {
        var best: Int?
        for (i, e) in events.enumerated() where e.time <= limit && !(e.queue?.busy ?? false) {
            if let b = best, (events[b].time, events[b].seq) <= (e.time, e.seq) { continue }
            best = i
        }
        return best
    }

    @discardableResult
    private func runOne(upTo limit: TimeInterval) -> Bool {
        guard let i = next(upTo: limit) else { return false }
        let e = events.remove(at: i)
        now = max(now, e.time)
        ran += 1
        if let q = e.queue, q.serial { q.busy = true }
        e.work()
        if let q = e.queue, q.serial { q.busy = false }
        return true
    }

    /// Lets `seconds` of virtual time pass, running every event that falls due (a blocked worker calls this; so does the top level).
    func idle(for seconds: TimeInterval) {
        let end = now + max(0, seconds)
        while runOne(upTo: end) {}
        now = max(now, end)
    }

    /// Runs until nothing is left (bounded).
    /// A runaway loop of follow-up events fails loudly rather than hanging the suite.
    private(set) var runaway = false

    func drain(limit: TimeInterval = 120, maxEvents: Int = 20_000) {
        let end = now + limit
        var count = 0
        while next(upTo: end) != nil {
            runOne(upTo: end)
            count += 1
            if count > maxEvents {
                runaway = true
                var tally = [String: Int]()
                for e in events { tally[e.queue?.name ?? "free", default: 0] += 1 }
                print("  sim runaway: pending by queue \(tally), now \(now)")
                events.removeAll()
                return
            }
        }
    }
}

final class SimQueue: LuskoWriterWorkQueue {
    let exec: SimExecutor
    let serial: Bool
    /// Runs the work at once on the caller (a concurrent probe queue that has nothing to wait for).
    let inline: Bool
    var busy = false
    var name: String

    init(_ exec: SimExecutor, name: String = "q", serial: Bool = true, inline: Bool = false) {
        self.exec = exec; self.name = name; self.serial = serial; self.inline = inline
    }

    func async(_ work: @escaping () -> Void) {
        if inline { work(); return }
        exec.schedule(after: 0, queue: self, work)
    }

    func asyncAfter(_ seconds: TimeInterval, _ work: @escaping () -> Void) { exec.schedule(after: max(seconds, 1e-6), queue: self, work) }
}

// MARK: - the host

final class SimElement: NSObject {
    let serial: Int
    init(serial: Int) { self.serial = serial }
}

enum SimAXMode: Equatable {
    case full
    /// Reads work, writes are refused.
    case readOnly
    /// Chromium (Brave): reads work and the SELECTION can be set, but a text write (AXSelectedText) is refused.
    case chromiumLike
    /// The app exposes no focused element at all.
    case none
    /// Every read answers with the field as it was this many seconds ago.
    case stale(TimeInterval)
}

struct SimChromiumGeometry {
    var awakeAt: TimeInterval = 0
    var richEditor = false
    var markerLag = 2
}

/// An opaque text-marker range: what the app hands out and takes back.
final class SimMarker { let range: NSRange; init(_ range: NSRange) { self.range = range } }

final class SimHost: LuskoWriterAXBackend {
    struct HostEvent {
        enum Kind { case text(String), backspace, newline, caretToEnd, caretRight }
        var kind: Kind
        var posted: Bool
    }

    struct Config {
        var autocapitalise = false
        /// Lower-case word -> replacement, applied by the HOST when a boundary key arrives.
        var autocorrect: [String: String] = [:]
        /// Seconds the host takes to apply an event, and the jitter on top (seeded).
        var lag: TimeInterval = 0.002
        var lagJitter: TimeInterval = 0
        /// A WebKit-like host: an AX selection write is acknowledged at once but reaches the editor this many seconds later, on its own
        /// route, so it is NOT ordered against the keys (a key posted after it can land first, and the other way round).
        var axSelectionLag: TimeInterval = 0
        var axMode = SimAXMode.full
        /// Seconds one AX call takes (the other app answers on its main thread).
        var axLatency: TimeInterval = 0.002
        /// macOS "Add period with double-space": a space typed after a space becomes ". ".
        var periodSubstitution = false
        /// macOS smart quotes: ' and " become curly.
        var smartQuotes = false
        /// A chat composer: Return sends the message and the field is emptied.
        var returnSends = false
        /// The app reports where text is on screen (AXBoundsForRange). Many do not.
        var boundsAvailable = true
        /// A Chromium app's word geometry (Brave, measured 2026-10-27): placeholders until `awakeAt` (the accessibility switch plus its
        /// 1.4-4.4 s), then real rects. A rich editor (`richEditor`) never answers AXBoundsForRange (a zero rect at the screen's
        /// bottom-left) and gives geometry only through the selection's text markers, which trail a selection write by `markerLag` looks.
        var chromiumGeometry: SimChromiumGeometry?
    }

    let exec: SimExecutor
    var cfg: Config
    var rng: SimRandom
    private(set) var element = SimElement(serial: 1)
    /// Old documents stay alive so a new element can never reuse an old one's address (and so its hash).
    private var retired = [SimElement]()
    private var elementSerial = 1
    private(set) var text = NSMutableString()
    private(set) var selection = NSRange(location: 0, length: 0)
    private var lastReady: TimeInterval = 0
    private var history = [(time: TimeInterval, text: String, selection: NSRange)]()
    /// Test hooks.
    var dropNext = false
    var reorderNext = false
    private var held: (HostEvent, TimeInterval)?
    private(set) var axRequests = 0
    private(set) var axWrites = 0
    /// AXSelectedText writes attempted (the refused ones included): zero when the fix was typed.
    private(set) var selectedTextWrites = 0
    /// AXSelectedTextRange writes (the red line's measuring selects the word, then puts the selection back).
    private(set) var selectionWrites = 0
    private var markerShown: NSRange?
    private var markerPending = 0
    /// The fake screen: the field's frame, and 7 x 14 points per character on lines of 60 characters, 16 points apart.
    static let fieldFrame = CGRect(x: 100, y: 190, width: 600, height: 200)
    static func wordRect(_ range: NSRange) -> CGRect {
        let line = range.location / 60
        return CGRect(x: 100 + Double(range.location % 60) * 7, y: 200 + Double(line) * 16, width: Double(range.length) * 7, height: 14)
    }
    private(set) var appliedKeyCount = 0
    /// Opt-in trace (LUSKO_SIM_TRACE=<seed>): what reached the field and when. Test text only.
    var trace: [String]?

    init(exec: SimExecutor, cfg: Config = Config(), rng: SimRandom) {
        self.exec = exec; self.cfg = cfg; self.rng = rng
        remember()
    }

    var string: String { text as String }

    private func remember() {
        history.append((exec.now, text as String, selection))
        if history.count > 400 { history.removeFirst(100) }
    }

    /// A key reaches the host's input queue now; it is applied after the host's lag, in order.
    func receive(_ event: HostEvent) {
        if dropNext { dropNext = false; return }
        let jitter = (cfg.lagJitter > 0 && !event.posted) ? rng.unit() * cfg.lagJitter : 0
        var ready = max(exec.now + cfg.lag + jitter, lastReady)
        if reorderNext {
            // Hold this one back until the next event has gone by (a fault for the oracle's own self-test).
            reorderNext = false
            held = (event, ready)
            return
        }
        lastReady = ready
        exec.schedule(at: ready) { [self] in apply(event) }
        if let (late, _) = held {
            held = nil
            ready = lastReady + 0.0005
            lastReady = ready
            exec.schedule(at: ready) { [self] in apply(late) }
        }
    }

    /// The host rewrites text on its own, with no event (autocorrect after the fact, a sync, a collaborator): `old` becomes `new` where it stands.
    func rewrite(_ old: String, with new: String) {
        let r = text.range(of: old)
        guard r.location != NSNotFound else { return }
        let delta = (new as NSString).length - r.length
        text.replaceCharacters(in: r, with: new)
        if selection.location >= r.location + r.length { selection = NSRange(location: selection.location + delta, length: 0) }
        remember()
    }

    /// A click inside the text: the caret moves, no key is involved.
    func moveCaret(to location: Int) {
        selection = NSRange(location: min(max(0, location), text.length), length: 0)
        remember()
    }

    /// File > New, a script or the app itself: a new empty document, a new element, and (usually) no event at all.
    func swapDocument(announce: (() -> Void)? = nil) {
        elementSerial += 1
        retired.append(element)
        element = SimElement(serial: elementSerial)
        text = NSMutableString()
        selection = NSRange(location: 0, length: 0)
        remember()
        announce?()
    }

    private func sentenceStart(at location: Int) -> Bool {
        var i = location
        let ns = text
        while i > 0, ns.character(at: i - 1) == 32 { i -= 1 }
        if i == 0 { return true }
        guard i != location else { return ns.character(at: i - 1) == 10 }
        let c = ns.character(at: i - 1)
        return c == 46 || c == 63 || c == 33 || c == 10
    }

    private func replaceSelection(with s: String) {
        text.replaceCharacters(in: selection, with: s)
        selection = NSRange(location: selection.location + (s as NSString).length, length: 0)
    }

    private func isBoundary(_ s: String) -> Bool { s == " " || s == "." || s == "," || s == "!" || s == "?" || s == "\n" }

    private func autocorrectWordBeforeCaret() {
        guard !cfg.autocorrect.isEmpty, selection.length == 0, selection.location >= 2 else { return }
        // The boundary key is already in; the word sits before it.
        let end = selection.location - 1
        var start = end
        while start > 0, let u = Unicode.Scalar(text.character(at: start - 1)), CharacterSet.letters.contains(u) { start -= 1 }
        guard end > start else { return }
        let word = text.substring(with: NSRange(location: start, length: end - start))
        guard let replacement = cfg.autocorrect[word.lowercased()] else { return }
        let cased = (word.first?.isUppercase == true) ? replacement.prefix(1).uppercased() + replacement.dropFirst() : replacement
        text.replaceCharacters(in: NSRange(location: start, length: end - start), with: cased)
        selection = NSRange(location: selection.location + (cased as NSString).length - (end - start), length: 0)
    }

    func apply(_ event: HostEvent) {
        appliedKeyCount += 1
        trace?.append(String(format: "%.3f apply %@%@", exec.now - 1000, "\(event.kind)", event.posted ? " (posted)" : ""))
        switch event.kind {
        case .backspace:
            if selection.length > 0 { replaceSelection(with: "") }
            else if selection.location > 0 {
                let r = text.rangeOfComposedCharacterSequence(at: selection.location - 1)
                text.replaceCharacters(in: r, with: "")
                selection = NSRange(location: r.location, length: 0)
            }
        case .caretToEnd:
            selection = NSRange(location: text.length, length: 0)
        case .caretRight:
            let at = selection.length > 0 ? NSMaxRange(selection) : selection.location
            selection = NSRange(location: at < text.length ? NSMaxRange(text.rangeOfComposedCharacterSequence(at: at)) : at, length: 0)
        case .newline:
            if cfg.returnSends {
                text.setString("")
                selection = NSRange(location: 0, length: 0)
                remember()
                return
            }
            replaceSelection(with: "\n")
            autocorrectWordBeforeCaret()
        case .text(let s):
            if cfg.periodSubstitution, s == " ", selection.length == 0, selection.location >= 2,
               text.character(at: selection.location - 1) == 32, text.character(at: selection.location - 2) != 32,
               let before = Unicode.Scalar(text.character(at: selection.location - 2)), CharacterSet.alphanumerics.contains(before) {
                // The first space becomes the period; the second is the space after it.
                text.replaceCharacters(in: NSRange(location: selection.location - 1, length: 1), with: ". ")
                selection = NSRange(location: selection.location + 1, length: 0)
                remember()
                return
            }
            var typed = s
            if cfg.smartQuotes, s == "'" || s == "\"" {
                let prev = selection.location > 0 ? Unicode.Scalar(text.character(at: selection.location - 1)) : nil
                let opening = prev == nil || CharacterSet.whitespacesAndNewlines.contains(prev!)
                typed = s == "'" ? (opening ? "\u{2018}" : "\u{2019}") : (opening ? "\u{201C}" : "\u{201D}")
            }
            if cfg.autocapitalise, s.count == 1, let c = s.first, c.isLowercase, c.isLetter,
               sentenceStart(at: selection.location - (selection.length > 0 ? 0 : 0)) {
                typed = s.uppercased()
            }
            replaceSelection(with: typed)
            if isBoundary(s) { autocorrectWordBeforeCaret() }
        }
        remember()
    }

    // MARK: AX backend

    private func visible() -> (text: String, selection: NSRange) {
        if case .stale(let age) = cfg.axMode {
            let cutoff = exec.now - age
            if let h = history.last(where: { $0.time <= cutoff }) { return (h.text, h.selection) }
            return ("", NSRange(location: 0, length: 0))
        }
        return (text as String, selection)
    }

    func copy(attribute: String, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> LuskoWriterAXValue? {
        axRequests += 1
        exec.idle(for: cfg.axLatency)
        if cfg.axMode == .none { return nil }
        let v = visible()
        switch (attribute, target) {
        case ("AXFocusedUIElement", .application): return .element(element)
        case ("AXSelectedTextRange", .element): return .range(location: v.selection.location, length: v.selection.length)
        case ("AXNumberOfCharacters", .element): return .integer((v.text as NSString).length)
        case ("AXValue", .element): return .string(v.text)
        case ("AXPosition", .element): return .point(Self.fieldFrame.origin)
        case ("AXSize", .element): return .size(Self.fieldFrame.size)
        default: return nil
        }
    }

    func copy(parameterized attribute: String, range: NSRange, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> LuskoWriterAXValue? {
        axRequests += 1
        exec.idle(for: cfg.axLatency)
        if cfg.axMode == .none { return nil }
        let v = visible()
        guard NSMaxRange(range) <= (v.text as NSString).length else { return nil }
        if attribute == "AXBoundsForRange" {
            if let g = cfg.chromiumGeometry {
                if g.richEditor { return .rect(CGRect(x: 0, y: 1440, width: 0, height: 0)) }
                if exec.now < g.awakeAt { return .rect(CGRect(x: 100, y: 237, width: 0, height: 0)) }
            }
            // A fake screen: 7 points per character on one line (10 characters short of a wrap at 60 characters), 14 points tall.
            guard cfg.boundsAvailable, range.length > 0 else { return nil }
            return .rect(Self.wordRect(range))
        }
        guard attribute == "AXStringForRange" else { return nil }
        return .string((v.text as NSString).substring(with: range))
    }

    func copyMarker(attribute: String, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> AnyObject? {
        axRequests += 1
        exec.idle(for: cfg.axLatency)
        guard cfg.chromiumGeometry != nil, attribute == "AXSelectedTextMarkerRange" else { return nil }
        if markerPending > 0, let shown = markerShown {
            markerPending -= 1
            return SimMarker(shown)
        }
        markerShown = selection
        return SimMarker(selection)
    }

    func copy(parameterized attribute: String, marker: AnyObject, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> LuskoWriterAXValue? {
        axRequests += 1
        exec.idle(for: cfg.axLatency)
        guard let g = cfg.chromiumGeometry, let m = marker as? SimMarker, NSMaxRange(m.range) <= text.length else { return nil }
        switch attribute {
        case "AXStringForTextMarkerRange": return .string(text.substring(with: m.range))
        case "AXBoundsForTextMarkerRange":
            return .rect(exec.now < g.awakeAt ? CGRect(x: 100, y: 237, width: 900, height: 563) : Self.wordRect(m.range))
        default: return nil
        }
    }

    func set(attribute: String, to value: LuskoWriterAXValue, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> Bool {
        axRequests += 1
        axWrites += 1
        exec.idle(for: cfg.axLatency)
        trace?.append(String(format: "%.3f ax set %@ %@ (field now \"%@\" sel %@)", exec.now - 1000, attribute, "\(value)", text as String, NSStringFromRange(selection)))
        if attribute == "AXSelectedText" { selectedTextWrites += 1 }
        switch cfg.axMode {
        case .none, .readOnly: return false
        case .chromiumLike: if attribute == "AXSelectedText" { return false }
        default: break
        }
        // A write to an element that is no longer the focused document goes to that document, which is gone: it changes nothing here.
        if case .element(let e) = target, e !== element { return false }
        switch (attribute, value) {
        case ("AXSelectedTextRange", .range(let location, let length)):
            guard location >= 0, length >= 0, location + length <= text.length else { return false }
            if markerShown == nil { markerShown = selection }
            markerPending = cfg.chromiumGeometry?.markerLag ?? 0
            selectionWrites += 1
            if cfg.axSelectionLag > 0 {
                exec.schedule(after: cfg.axSelectionLag) { [self] in
                    selection = NSRange(location: min(location, text.length), length: min(length, max(0, text.length - location)))
                    remember()
                }
                return true
            }
            selection = NSRange(location: location, length: length)
            remember()
            return true
        case ("AXSelectedText", .string(let replacement)):
            replaceSelection(with: replacement)
            remember()
            return true
        default:
            return false
        }
    }
}

// MARK: - seeded randomness

struct SimRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }

    mutating func next() -> UInt64 {
        state = state &+ 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    mutating func int(_ n: Int) -> Int { n <= 0 ? 0 : Int(next() % UInt64(n)) }
    mutating func chance(_ p: Double) -> Bool { unit() < p }
    mutating func pick<T>(_ items: [T]) -> T { items[int(items.count)] }
}

// MARK: - what Strike posts

final class SimInjector: LuskoWriterKeyReplaying, LuskoWriterKeyPoster {
    unowned let rig: SimRig
    /// Seconds from posting to the tap and the host seeing a key (the window server hop).
    var hop: TimeInterval = 0.0007
    private(set) var postedCount = 0

    init(rig: SimRig) { self.rig = rig }

    /// The window server delivers what one process posts in the order it was posted: a later key never overtakes an earlier one.
    private var lastDelivery: TimeInterval = 0

    private func deliver(_ kind: SimHost.HostEvent.Kind, keyCode: Int, characters: String, flags: UInt64, after: TimeInterval) {
        postedCount += 1
        let at = max(rig.exec.now + after, lastDelivery + 0.0005)
        lastDelivery = at
        rig.exec.schedule(at: at) { [rig] in
            var key = LuskoWriterKeyEvent()
            key.keyCode = keyCode
            key.characters = characters
            key.postedByUs = true
            let raw = LuskoWriterRawInput(kind: .keyDown, key: key, flags: flags)
            if !rig.tap.process(raw, secure: false) { rig.host.receive(SimHost.HostEvent(kind: kind, posted: true)) }
        }
    }

    /// The typed path of `TextSnippetService.postExpansion`: backspaces, then the text in chunks of at most 20 UTF-16 units.
    func post(_ plan: LuskoWriterKeyPlan) -> Bool {
        rig.tap.openSelfPostWindow()
        rig.tap.hold.noteWillPost(plan.keyDownCount)
        rig.host.trace?.append(String(format: "%.3f strike key plan delete %d insert \"%@\" removed \"%@\" shadow \"%@\" field \"%@\"", rig.exec.now - 1000, plan.deleteCount, plan.insert, plan.removed, rig.tap.currentLine(), rig.host.string))
        var step = 0
        func nextDelay() -> TimeInterval { step += 1; return hop * Double(step) }
        for _ in 0..<plan.deleteCount { deliver(.backspace, keyCode: LuskoWriterKeyCode.delete, characters: "\u{7F}", flags: 0, after: nextDelay()) }
        let units = Array(plan.insert.utf16)
        var index = 0
        while index < units.count {
            var end = min(index + 20, units.count)
            if end < units.count, UTF16.isLeadSurrogate(units[end - 1]) { end -= 1 }
            let chunk = String(decoding: units[index..<end], as: UTF16.self)
            deliver(.text(chunk), keyCode: 0, characters: chunk, flags: 0, after: nextDelay())
            index = end
        }
        return true
    }

    /// One Cmd+Down, in the same order as the plan's keys.
    func postCaretToEnd() -> Bool {
        rig.tap.openSelfPostWindow()
        rig.tap.hold.noteWillPost(1)
        deliver(.caretToEnd, keyCode: 125, characters: "", flags: CGEventFlags.maskCommand.rawValue, after: hop)
        return true
    }

    /// `count` Right arrows, in the same order as the plan's keys.
    func postCaretRight(count: Int) -> Bool {
        rig.tap.openSelfPostWindow()
        rig.tap.hold.noteWillPost(count)
        for _ in 0..<count { deliver(.caretRight, keyCode: 124, characters: "", flags: 0, after: hop) }
        return true
    }

    /// The replayer: a held Return and the keys typed meanwhile, by key code and by the text they carried.
    func post(keyCode: Int, flags: UInt64, characters: String?) {
        let shortcut = flags & (CGEventFlags.maskCommand.rawValue | CGEventFlags.maskControl.rawValue) != 0
        let text = shortcut ? "" : (characters ?? "")
        if LuskoWriterKeyCode.isReturn(keyCode) {
            deliver(.newline, keyCode: keyCode, characters: "\r", flags: flags, after: hop)
        } else if keyCode == LuskoWriterKeyCode.delete {
            deliver(.backspace, keyCode: keyCode, characters: "\u{7F}", flags: flags, after: hop)
        } else if !text.isEmpty {
            deliver(.text(text), keyCode: keyCode, characters: text, flags: flags, after: hop)
        } else {
            // A code with no text: the host types what that code makes on its layout. The sim's layout makes nothing: lost, like a
            // replayed key whose text was thrown away.
            deliver(.text(""), keyCode: keyCode, characters: "", flags: flags, after: hop)
        }
    }
}

// MARK: - the whole rig

final class SimRig {
    let exec = SimExecutor()
    let host: SimHost
    let book: LuskoWriterCapabilityBook
    let tap: LuskoWriterTapCore
    let writer: LuskoWriterWriter
    let flow: LuskoWriterFlowCore
    var injector: SimInjector!
    let bundle = "com.apple.TextEdit"
    let pid: Int32 = 4242
    /// Every fix the flow reported (before line, after line), in order. Memory only.
    private(set) var fixLog = [(before: String, after: String, words: [String])]()
    private(set) var mainQueue: SimQueue!
    /// A scripted model on this rig's clock. Install it with `flow.setEngine`.
    func makeEngine(fixes: [String: String], delay: TimeInterval = 0.4) -> SimEngine {
        SimEngine(fixes: fixes, delay: delay, idle: { [exec] in exec.idle(for: $0) })
    }

    init(seed: UInt64, host cfg: SimHost.Config = SimHost.Config(), settings: LuskoWriterSettings? = nil,
         spell innerSpell: LuskoWriterSpellChecking = SimAcceptsAll(), spellDelay: TimeInterval = 0, enabled: Bool = true,
         mode: LuskoWriterAutomaticMode = .word, engine: LuskoWriterEngineProcessing? = nil, statusURL: URL? = nil) {
        var rng = SimRandom(seed: seed)
        host = SimHost(exec: exec, cfg: cfg, rng: SimRandom(seed: rng.next()))
        let clock = exec.clock
        book = LuskoWriterCapabilityBook(clock: clock)
        tap = LuskoWriterTapCore(book: book, replayer: NoReplay(), clock: clock)
        var s = settings ?? { var d = LuskoWriterSettings(); d.t2Enabled = false; return d }()
        s.defaultMode = .automatic
        s.automaticMode = mode
        s.enabled = enabled
        tap.configure(LuskoWriterTapCore.Config(settings: s, paused: false, ownBundleID: "cloud.noet.lusko"))
        tap.secureInputProbe = { false }
        let ax = LuskoWriterAX(backend: host, clock: clock)
        let poster = PosterBox()
        writer = LuskoWriterWriter(ax: ax, poster: poster, book: book)
        writer.sleep = { [exec] in exec.idle(for: $0) }
        mainQueue = SimQueue(exec)
        let spell: LuskoWriterSpellChecking = spellDelay > 0
            ? SimDelayedSpell(inner: innerSpell, delay: spellDelay, idle: { [exec] in exec.idle(for: $0) }) : innerSpell
        let queues = LuskoWriterFlowQueues(hold: SimQueue(exec, name: "hold"), probe: SimQueue(exec, name: "probe", serial: false, inline: true),
                                           flow: SimQueue(exec, name: "flow"), watchdog: SimQueue(exec, name: "watchdog", serial: false),
                                           t3: SimQueue(exec, name: "t3"), model: SimQueue(exec, name: "model"))
        flow = LuskoWriterFlowCore(tap: tap, writer: writer, dictionary: LuskoWriterDictionaryStore(url: nil), statusURL: statusURL,
                                   spell: spell, queues: queues, clock: clock)
        injector = SimInjector(rig: self)
        poster.target = injector
        tap.replayer = injector
        // The real replay waits on a condition the tap signals the moment it sees the posted key (about a millisecond), not for the whole fail-open: idle in 1 ms steps so a replay pass costs what it costs, not 100 ms.
        tap.hold.idle = { [exec] in exec.idle(for: min($0, 0.001)) }
        tap.mainAsync = { [exec, mainQueue] work in exec.schedule(after: 0, queue: mainQueue!, work) }
        flow.onLastFix = { [weak self] fix in
            if let fix { self?.fixLog.append((fix.before, fix.line, fix.changedWords)) }
        }
        if let engine { flow.setEngine(engine) }
        flow.debugNote = { [weak self] note in self?.host.trace?.append(String(format: "%.3f ", self!.exec.now - 1000) + note) }
        writer.debug = { [weak self] note in self?.host.trace?.append(String(format: "%.3f ", self!.exec.now - 1000) + note) }
        flow.attachCore()
        tap.setFrontmost(bundleID: bundle, pid: pid)
    }

    private final class NoReplay: LuskoWriterKeyReplaying { func post(keyCode: Int, flags: UInt64, characters: String?) {} }
    private final class PosterBox: LuskoWriterKeyPoster {
        weak var target: SimInjector?
        func post(_ plan: LuskoWriterKeyPlan) -> Bool { target?.post(plan) ?? false }
        func postCaretToEnd() -> Bool { target?.postCaretToEnd() ?? false }
        func postCaretRight(count: Int) -> Bool { target?.postCaretRight(count: count) ?? false }
    }

    // MARK: typing

    struct Key {
        var characters: String
        var keyCode: Int
        /// Seconds after the previous key.
        var gap: TimeInterval
        var command = false
    }

    private static let codes: [Character: Int] = {
        var map = [Character: Int]()
        for (i, c) in "asdfghjklqwertyuiopzxcvbnm".enumerated() { map[c] = 200 + i }
        map[" "] = 49
        map["."] = 47; map[","] = 43; map["?"] = 44; map["!"] = 18
        return map
    }()

    /// Hardware-like keys for a string: the layout's own key codes, or (injector style) code 0 carrying the text.
    static func keys(for string: String, gaps: [TimeInterval], injectorStyle: Bool) -> [Key] {
        var out = [Key]()
        for (i, ch) in string.enumerated() {
            let gap = gaps[i % max(1, gaps.count)]
            if ch == "\n" { out.append(Key(characters: "\r", keyCode: LuskoWriterKeyCode.returnKey, gap: gap)); continue }
            if ch == "\u{8}" { out.append(Key(characters: "\u{7F}", keyCode: LuskoWriterKeyCode.delete, gap: gap)); continue }
            let code = injectorStyle ? 0 : (codes[Character(ch.lowercased())] ?? 90)
            out.append(Key(characters: String(ch), keyCode: code, gap: gap))
        }
        return out
    }

    /// Schedules every key of the script onto the executor, each through the real tap and, if the tap lets it pass, into the host.
    func type(_ keys: [Key], startAfter: TimeInterval = 0.05, tapEnabled: Bool = true) {
        var t = startAfter
        for key in keys {
            t += key.gap
            exec.schedule(after: t) { [self] in userKey(key, tapEnabled: tapEnabled) }
        }
    }

    private func userKey(_ key: Key, tapEnabled: Bool) {
        var event = LuskoWriterKeyEvent()
        event.keyCode = key.keyCode
        event.characters = key.characters
        event.command = key.command
        let swallow = tapEnabled ? tap.process(LuskoWriterRawInput(kind: .keyDown, key: event, flags: key.command ? CGEventFlags.maskCommand.rawValue : 0), secure: false) : false
        if key.command, !swallow { host.receive(SimHost.HostEvent(kind: .text(""), posted: false)); return }
        host.trace?.append(String(format: "%.3f user key %@ %@ (hold %@)", exec.now - 1000, key.characters, swallow ? "SWALLOWED" : "passed", "\(tap.hold.phase)"))
        if swallow { _ = tap.processKeyUp(keyCode: key.keyCode, postedByUs: false); return }
        let kind: SimHost.HostEvent.Kind
        if LuskoWriterKeyCode.isReturn(key.keyCode) { kind = .newline }
        else if key.keyCode == LuskoWriterKeyCode.delete { kind = .backspace }
        else { kind = .text(key.characters) }
        host.receive(SimHost.HostEvent(kind: kind, posted: false))
        exec.schedule(after: 0.008) { [tap] in _ = tap.processKeyUp(keyCode: key.keyCode, postedByUs: false) }
    }

    /// A mouse click: the tap sees it (it resets the shadow) and the host moves its caret.
    func click(atCaret location: Int) {
        _ = tap.process(LuskoWriterRawInput(kind: .mouseDown), secure: false)
        host.moveCaret(to: location)
    }

    /// Runs the script to its end and past every follow-up (watchdogs, replays, the host's backlog).
    func finish() { exec.drain() }
}

/// A spell checker that takes `delay` seconds of virtual time per call (a machine under load: the 2026-10-26 live findings).
final class SimDelayedSpell: LuskoWriterSpellChecking {
    let inner: LuskoWriterSpellChecking
    let delay: TimeInterval
    let idle: (TimeInterval) -> Void
    init(inner: LuskoWriterSpellChecking, delay: TimeInterval, idle: @escaping (TimeInterval) -> Void) {
        self.inner = inner; self.delay = delay; self.idle = idle
    }
    func misspelledRanges(in text: String, dialect: LuskoWriterDialect) -> [Range<Int>] { idle(delay); return inner.misspelledRanges(in: text, dialect: dialect) }
    func guesses(forRange range: Range<Int>, in text: String, dialect: LuskoWriterDialect) -> [String] { idle(delay); return inner.guesses(forRange: range, in: text, dialect: dialect) }
    func isCorrect(_ word: String, dialect: LuskoWriterDialect) -> Bool { idle(delay); return inner.isCorrect(word, dialect: dialect) }
}

/// The language model, scripted: it corrects a sentence from a fixed map, takes `delay` seconds of virtual time, and can be taken down.
final class SimEngine: LuskoWriterEngineProcessing {
    var fixes: [String: String]
    var delay: TimeInterval
    var ready = true
    var fails = false
    private(set) var calls = 0
    /// The system prompt of every request, in order (what the model was told for each sentence).
    private(set) var systems = [String]()
    private let idle: (TimeInterval) -> Void
    init(fixes: [String: String], delay: TimeInterval = 0.4, idle: @escaping (TimeInterval) -> Void) {
        self.fixes = fixes; self.delay = delay; self.idle = idle
    }
    var isReady: Bool { ready }
    func complete(_ request: LuskoWriterCompletionRequest, timeout: TimeInterval) -> LuskoWriterCompletionResult {
        calls += 1
        systems.append(request.system)
        idle(delay)
        if fails { return .failed(.unavailable) }
        guard let open = request.user.range(of: "<text>"), let close = request.user.range(of: "</text>", options: .backwards) else {
            return .text("<text></text>")
        }
        var body = String(request.user[open.upperBound..<close.lowerBound])
        for (wrong, right) in fixes { body = body.replacingOccurrences(of: wrong, with: right) }
        return .text("<text>" + body + "</text>")
    }
}

/// A checker that flags a few words and offers guesses for them (lower-cased keys).
final class SimFlagging: LuskoWriterSpellChecking {
    let flagged: Set<String>
    let guessTable: [String: [String]]
    init(flagged: Set<String>, guesses: [String: [String]]) { self.flagged = flagged; guessTable = guesses }
    func misspelledRanges(in text: String, dialect: LuskoWriterDialect) -> [Range<Int>] {
        LuskoWriterText.words(in: text).filter { flagged.contains($0.text.lowercased()) }.map { $0.range }
    }
    func guesses(forRange range: Range<Int>, in text: String, dialect: LuskoWriterDialect) -> [String] {
        guessTable[LuskoWriterText.substring(text, range).lowercased()] ?? []
    }
    func isCorrect(_ word: String, dialect: LuskoWriterDialect) -> Bool { !flagged.contains(word.lowercased()) }
}

final class SimAcceptsAll: LuskoWriterSpellChecking {
    func misspelledRanges(in text: String, dialect: LuskoWriterDialect) -> [Range<Int>] { [] }
    func guesses(forRange range: Range<Int>, in text: String, dialect: LuskoWriterDialect) -> [String] { [] }
    func isCorrect(_ word: String, dialect: LuskoWriterDialect) -> Bool { true }
}

// MARK: - the oracle

enum SimOracle {
    struct Verdict {
        var ok: Bool
        var detail: String
    }

    /// Words and the runs between them: `"a  teh, b"` -> `["a", "  ", "teh", ", ", "b"]`.
    static func tokens(_ text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: "[\\p{L}']+|[^\\p{L}']+") else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
    }

    /// F (Strike on) must equal B (the same keys, Strike off) with only logged word edits applied. Aligned token by token: every
    /// separator run and every word must match, case aside (the host capitalises), except a word that a logged edit turned into
    /// another (old -> new). A lost, duplicated or reordered key moves a token or changes the count, and no logged edit explains it.
    static func judge(strikeOff b: String, strikeOn f: String, fixes: [(before: String, after: String, words: [String])]) -> Verdict {
        var pairs = Set<String>()
        for fix in fixes {
            for edit in (LuskoWriterAlignment.edits(from: fix.before, to: fix.after) ?? []) where edit.kind.changesWords {
                pairs.insert(edit.old.lowercased() + "\u{1}" + edit.new.lowercased())
            }
        }
        let tb = tokens(b.lowercased()), tf = tokens(f.lowercased())
        func fail(_ why: String) -> Verdict {
            Verdict(ok: false, detail: "\(why): the field holds \"\(f.lowercased())\" but Strike off gave \"\(b.lowercased())\"")
        }
        guard tb.count == tf.count else { return fail("token count \(tf.count) vs \(tb.count)") }
        for (x, y) in zip(tb, tf) where x != y {
            if !pairs.contains(x + "\u{1}" + y) { return fail("\"\(y)\" where \"\(x)\" belongs and no logged edit explains it") }
        }
        return Verdict(ok: true, detail: "")
    }
}
