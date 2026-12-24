// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-4 (docs/lusko/WPW-WRITER.md §4.1 layers 1 and 2, §4.2, §6.4). PURE and TEST-LINKED: Foundation
// only. The system Accessibility calls live in `Live/LuskoWriterAX.swift` behind `LuskoWriterAXBackend`; this
// file is everything that decides WHICH calls may be made and what their answers mean.
//
//   * `LuskoWriterAXPolicy`: the allow-list. A role query (`AXRole*`, `AXSubrole`) switches a Chromium app's
//     renderers into full accessibility mode for the rest of its life (issue #953), and `AXManualAccessibility`
//     / `AXEnhancedUserInterface` do the same on purpose. Strike never sends any of them; the guard refuses them
//     BEFORE the backend, so a mistake elsewhere cannot reach an app.
//   * `LuskoWriterAX`: snapshot (caret, text before it), verify a shadow buffer against it, write by range with
//     read-back. Every call shares one deadline.
//   * `LuskoWriterWriter`: every write observes the field first (`LuskoWriterAX.observe`, the one place that decides whether the field and
//     the keys agree), takes its coordinates from the field, reads the result back, and reports to the capability book ONLY the failures
//     of a write it actually made (the app refused it, or it did not read back). A disagreement found BEFORE any write is the shadow's
//     stale belief, never the app's fault: it is a benign skip.

import Foundation

// MARK: - policy

enum LuskoWriterAXPolicy {
    static let focusedElement = "AXFocusedUIElement"
    static let value = "AXValue"
    static let selectedTextRange = "AXSelectedTextRange"
    static let selectedText = "AXSelectedText"
    static let numberOfCharacters = "AXNumberOfCharacters"
    /// WebKit and Chromium name for the input-method composition range (marked text).
    static let markedTextRange = "AXTextInputMarkedRange"
    static let stringForRange = "AXStringForRange"
    /// WPW-8: where a range of text is on screen, for the red line over a replaced word. Not a role query.
    static let boundsForRange = "AXBoundsForRange"
    /// Which visual line a character index is on (parameter: a number, not a range). Only the span-crosses-a-line guard asks it.
    static let lineForIndex = "AXLineForIndex"

    /// The red line's plausibility check: the focused field's frame on screen.
    static let position = "AXPosition"
    static let size = "AXSize"
    /// Chromium rich editors answer word geometry only through text markers: the selection's marker range, its text and its bounds.
    static let selectedTextMarkerRange = "AXSelectedTextMarkerRange"
    static let stringForTextMarkerRange = "AXStringForTextMarkerRange"
    static let boundsForTextMarkerRange = "AXBoundsForTextMarkerRange"

    static let readable: Set<String> = [focusedElement, value, selectedTextRange, selectedText, numberOfCharacters, markedTextRange, position, size]
    static let parameterizedReadable: Set<String> = [stringForRange, boundsForRange]
    static let markerReadable: Set<String> = [selectedTextMarkerRange]
    static let indexParameterized: Set<String> = [lineForIndex]
    static let markerParameterized: Set<String> = [stringForTextMarkerRange, boundsForTextMarkerRange]
    static let writable: Set<String> = [selectedTextRange, selectedText]

    /// Never requested, never set, whatever else is allowed. Prefix match: `AXRole` also covers
    /// `AXRoleDescription`.
    static let forbiddenPrefixes = ["AXRole", "AXSubrole", "AXManualAccessibility", "AXEnhancedUserInterface"]

    static func isForbidden(_ attribute: String) -> Bool {
        forbiddenPrefixes.contains { attribute.hasPrefix($0) }
    }
}

/// WPW-8: an identity for an AX element that survives a fresh reference to it (`CFHash` of an `AXUIElement` is equal for
/// elements that are `CFEqual`). Only ever compared for equality with another value from the same function.
enum LuskoWriterAXIdentity {
    static func of(_ element: AnyObject) -> Int { Int(truncatingIfNeeded: CFHash(element)) }
    /// The same element, by `CFEqual`. A hash is a bucket, not an identity: two different elements can share one. Whenever the answer decides
    /// where keys go, this is the comparison.
    static func same(_ a: AnyObject, _ b: AnyObject) -> Bool { CFEqual(a, b) }
}

// MARK: - backend seam

enum LuskoWriterAXTarget {
    case application(pid: Int32)
    case element(AnyObject)
}

enum LuskoWriterAXValue {
    case string(String)
    case integer(Int)
    case range(location: Int, length: Int)
    case element(AnyObject)
    /// WPW-8: a screen rectangle (Accessibility coordinates: top-left origin, y down, primary display).
    case rect(CGRect)
    /// An element's position and size (the field frame), Accessibility coordinates.
    case point(CGPoint)
    case size(CGSize)
}

/// A ranged read where "no such text" must be told from "no answer".
enum LuskoWriterAXRangeAnswer: Equatable {
    case text(String)
    /// The app answered, with an error: there is nothing to read there.
    case refused
    /// The app did not answer in time.
    case unanswered
}

/// The real implementation answers from Accessibility; tests answer from a script and record every request.
protocol LuskoWriterAXBackend: AnyObject {
    func copy(attribute: String, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> LuskoWriterAXValue?
    func copy(parameterized attribute: String, range: NSRange, of target: LuskoWriterAXTarget,
              timeout: TimeInterval) -> LuskoWriterAXValue?
    func set(attribute: String, to value: LuskoWriterAXValue, of target: LuskoWriterAXTarget,
             timeout: TimeInterval) -> Bool
    /// A text-marker range (an opaque value only the same app understands), and a question asked with one.
    func copyMarker(attribute: String, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> AnyObject?
    func copy(parameterized attribute: String, marker: AnyObject, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> LuskoWriterAXValue?
    /// A question asked with a character index (`AXLineForIndex`).
    func copy(parameterized attribute: String, index: Int, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> LuskoWriterAXValue?
    func answer(parameterized attribute: String, range: NSRange, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> LuskoWriterAXRangeAnswer
}

extension LuskoWriterAXBackend {
    func answer(parameterized attribute: String, range: NSRange, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> LuskoWriterAXRangeAnswer {
        if case .string(let text)? = copy(parameterized: attribute, range: range, of: target, timeout: timeout) { return .text(text) }
        return .refused
    }
    func copyMarker(attribute: String, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> AnyObject? { nil }
    func copy(parameterized attribute: String, marker: AnyObject, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> LuskoWriterAXValue? { nil }
    func copy(parameterized attribute: String, index: Int, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> LuskoWriterAXValue? { nil }
}

// MARK: - deadline

/// One shared time limit for a series of AX questions, the way `SelectedTextReader.focusedTextSelection` does it.
struct LuskoWriterDeadline {
    /// §4.1: the budget on the Return path, and for Manual.
    static let returnPath: TimeInterval = 0.150
    static let manual: TimeInterval = 0.350
    /// WPW-6: the write half of a Manual fix, which may replace several thousand units.
    static let manualWrite: TimeInterval = 1.0

    private let end: TimeInterval
    private let clock: () -> TimeInterval

    init(budget: TimeInterval, clock: @escaping () -> TimeInterval) {
        self.clock = clock
        self.end = clock() + budget
    }

    var remaining: TimeInterval { end - clock() }
    var expired: Bool { remaining <= 0 }
}

// MARK: - hidden line breaks

/// Chromium's contenteditable gives the text before the caret, and every selection offset, with the lines of its `<div>`s GLUED
/// ("fineand"), while AXValue holds the "\n" between them. This puts those breaks back ("logical" offsets) and takes a range back to
/// the field's own ("glued") offsets. It answers nil rather than guess, both when aligning and when mapping a range.
struct LuskoWriterLineMap: Equatable {
    /// All the text before the caret, with the hidden breaks in it.
    let before: String
    /// What AXValue holds after the caret's place. A leading "\n" means the caret may be on either side of that break.
    let after: String
    /// The glued offset of each hidden break, ascending.
    let hidden: [Int]
    /// The caret as the field counts it.
    let caret: Int

    var logicalCaret: Int { caret + hidden.count }

    /// The end of `before`, as long as the writer's ordinary window.
    var window: String {
        let ns = before as NSString
        return ns.substring(from: max(0, ns.length - LuskoWriterShadow.capacity))
    }

    /// `glued` must be ALL the field's text before the caret. Nil unless `value` is exactly that text with "\n"s added, and nil when a
    /// hidden break touches a shown one (which of the two the field shows cannot be told).
    static func align(glued: String, value: String) -> LuskoWriterLineMap? {
        let g = Array(glued.utf16), v = Array(value.utf16)
        let newline = UInt16(10)
        var i = 0, j = 0
        var hidden = [Int]()
        while j < g.count {
            guard i < v.count else { return nil }
            if v[i] == g[j] { j += 1 }
            else if v[i] == newline { hidden.append(j) }
            else { return nil }
            i += 1
        }
        guard !hidden.isEmpty,
              !hidden.contains(where: { ($0 < g.count && g[$0] == newline) || ($0 > 0 && g[$0 - 1] == newline) }) else { return nil }
        return LuskoWriterLineMap(before: String(decoding: v[..<i], as: UTF16.self), after: String(decoding: v[i...], as: UTF16.self),
                                  hidden: hidden, caret: g.count)
    }

    /// The field's own range for a logical one. Nil when it holds a break; ends at one (Chromium resolves that end to the next line, so
    /// typing over it deletes the break); starts at more than one (an empty line: which line the start lands on is not known); or
    /// reaches past the caret, where nothing was aligned.
    func axRange(_ logical: NSRange) -> NSRange? {
        guard logical.location >= 0, logical.length >= 0, NSMaxRange(logical) <= logicalCaret else { return nil }
        let breaks = hidden.enumerated().map { $0.element + $0.offset }
        guard !breaks.contains(where: { $0 >= logical.location && $0 < NSMaxRange(logical) }) else { return nil }
        let start = logical.location - breaks.filter { $0 < logical.location }.count
        let end = start + logical.length
        guard !hidden.contains(end), !(end == caret && after.hasPrefix("\n")), hidden.filter({ $0 == start }).count < 2 else { return nil }
        return NSRange(location: start, length: logical.length)
    }

    /// Whether a hidden break lies between the glued offset `offset` and the caret.
    func hasBreak(after offset: Int) -> Bool { hidden.contains { $0 > offset } }
}

// MARK: - the guarded reader/writer

struct LuskoWriterAXSnapshot {
    let element: AnyObject
    /// UTF-16 selection; `length == 0` is a caret.
    let selection: NSRange
    let characterCount: Int
    /// Up to `LuskoWriterShadow.capacity` units of text ending at the selection's start, nil if the app would not
    /// give it.
    let beforeCaret: String?
    /// True only when `beforeCaret` came from the ranged read (AXStringForRange), not from the whole-value fallback. Only then can it be
    /// compared with AXValue to prove the two agree on where the text is (`LuskoWriterAX.beforeAgreement`).
    var beforeFromRange: Bool = false
    /// The field's reported length is a cut one (`LuskoWriterAX.valueCap`): `characterCount` is -1, there is no length to compare with.
    var countCut: Bool = false
}

/// One look at the focused element: which element it is, and whether it holds marked (composing) text.
struct LuskoWriterAXPass {
    let element: AnyObject
    /// Nil when the app does not say (§5.6: only a true answer passes the Return on).
    let composing: Bool?
}

enum LuskoWriterAXSnapshotResult {
    case ok(LuskoWriterAXSnapshot)
    /// The app exposes no text for the focused element (Chromium without accessibility, a custom view).
    case unavailable
    case timedOut
}

/// WPW-6: the whole text of the focused field as Manual reads it, for the scope choice and for the "did the field change
/// while I worked" comparison. The element is kept so the write goes to the field that was read.
struct LuskoWriterFieldReading {
    var pid: Int32
    var value: String
    /// UTF-16 selection; `length == 0` is a caret.
    var selection: NSRange
    var element: AnyObject?

    /// The field is as it was: same process, same text, same selection. Elements are not compared (a fresh AX
    /// reference is a new object each time).
    func isSameField(as other: LuskoWriterFieldReading) -> Bool {
        pid == other.pid && value == other.value && selection == other.selection
    }
}

enum LuskoWriterFieldRead {
    case ok(LuskoWriterFieldReading)
    /// The app exposes no readable text for the focused element (Chromium without accessibility): the paste layer.
    case unavailable
    /// The field holds more than the Manual limit (the count is reported so the HUD can say so).
    case tooLong(Int)
    case timedOut
}

/// STEP 3: the field's own account of the region a write is about to touch, in the field's coordinates.
struct LuskoWriterAlignedField: Equatable {
    /// Characters of the region the field has not taken in yet (the keys are in flight).
    var lag: Int
    /// UTF-16 offset in the field where the region begins, and its length there.
    var start: Int
    var length: Int
    /// The field's own text over that range (as the host holds it).
    var text: String
    /// The caret, UTF-16 offset in the field.
    var caret: Int
}

enum LuskoWriterObservation: Equatable {
    /// The field ends with what the shadow says (up to host typography and keys still in flight).
    case aligned(LuskoWriterAlignedField)
    /// The host changed the word the keys typed (autocorrect): this is what it holds there now.
    case hostRewrote(String)
    /// The field holds the start of the region but trails it by more than the allowance.
    case lagging
    /// The field does not hold what the keys say: another document, lost keys, an edit Strike did not see.
    case foreign
    /// A selection, not a caret.
    case selection
    /// The app gave no text before the caret.
    case unavailable
}

enum LuskoWriterAXVerification: Equatable {
    case match
    case mismatch(Reason)
    case unavailable

    enum Reason: Equatable { case selectionNotCollapsed, textDiffers }
}

enum LuskoWriterAXWriteResult: Equatable {
    case verified
    case rejected
    case readbackMismatch
    case timedOut
    /// Keys: the focus (the app, the field or the selection) was not where the write was aimed when the keys were about to go, or had moved
    /// when they had gone. Nobody's fault and never retried.
    case focusMoved
    /// Keys: no longer produced (a mangled span is a `readbackMismatch` and is never fixed with an AX text write); kept for the switches over it.
    case restored
}

final class LuskoWriterAX {
    /// Diagnostics only (strike-events `note`): why the last `snapshot` that did not come back `.ok` did not, and which stage of the last
    /// write ran out of time. Short codes, never text from the field. They change no decision.
    var snapshotWhy: String?
    var writeStage: String?
    private func miss(_ result: LuskoWriterAXSnapshotResult, _ why: String) -> LuskoWriterAXSnapshotResult {
        snapshotWhy = why
        return result
    }

    /// Test and development seam: why a key write refused (no text, only reasons). Set by the writer for the span it is writing.
    var debug: ((String) -> Void)?
    /// Past this many units the whole value is not read; the range question or nothing.
    static let wholeValueLimit = 4096

    private let backend: LuskoWriterAXBackend
    private let clock: () -> TimeInterval
    /// MEASURED (2026-12-23, Brave in a VM): a Chromium <textarea> gives only the first 10,000 units as AXValue and counts 10,000 in
    /// AXNumberOfCharacters, while the selection offsets and AXStringForRange go on to the real end (16,000 of 16,000). A contenteditable
    /// is not cut, so a cut value is a plain text control, with no hidden line breaks.
    static let valueCap = 10_000

    /// Whether the field's `count` is that cut length: the caret is past it, or the ranged read gives text past it. A field that really
    /// ends there answers that read with nothing or an error. Nil: the app did not answer, so it cannot be told.
    private func isCut(count: Int, selection: NSRange?, of target: LuskoWriterAXTarget, _ deadline: LuskoWriterDeadline) -> Bool? {
        guard count == Self.valueCap, let selection else { return false }
        if NSMaxRange(selection) > count { return true }
        let attribute = LuskoWriterAXPolicy.stringForRange
        guard !LuskoWriterAXPolicy.isForbidden(attribute), LuskoWriterAXPolicy.parameterizedReadable.contains(attribute) else {
            refusedRequests += 1
            return nil
        }
        guard !deadline.expired else { return nil }
        let began = clock()
        defer { noteAppWait(clock() - began) }
        switch backend.answer(parameterized: attribute, range: NSRange(location: count, length: 1), of: target, timeout: deadline.remaining) {
        case .text(let text): return !text.isEmpty
        case .refused: return false
        case .unanswered: return nil
        }
    }

    /// Requests refused by the policy. Anything above zero in production is a bug in the caller.
    private(set) var refusedRequests = 0

    init(backend: LuskoWriterAXBackend, clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.backend = backend
        self.clock = clock
    }

    // MARK: waiting on the other app (I-L)

    /// An Accessibility call is answered by the OTHER app's main thread, so while that app is still working through a burst
    /// of keys the call simply waits. That wait is the app catching up, not Strike's own work, and the Return-hold timing keeps
    /// it apart. Kept per thread: the hold runs start to finish on one worker, and other workers' AX calls must not leak in.
    private static let appWaitKey = "cloud.noet.lusko.writer.appWait"

    static func resetAppWait() { Thread.current.threadDictionary[appWaitKey] = 0.0 }

    /// Seconds the calling thread has waited on other apps since `resetAppWait()`.
    static func takeAppWait() -> TimeInterval { Thread.current.threadDictionary[appWaitKey] as? TimeInterval ?? 0 }

    func noteAppWait(_ seconds: TimeInterval) {
        guard seconds > 0 else { return }
        let key = Self.appWaitKey
        Thread.current.threadDictionary[key] = (Thread.current.threadDictionary[key] as? TimeInterval ?? 0) + seconds
    }

    var now: TimeInterval { clock() }

    /// Own budget for putting the caret back after an edit, so a spent write deadline cannot leave it mid-sentence.
    static let caretParkBudget: TimeInterval = 0.3

    /// How long after the replacement keys are posted the field has to show them. MEASURED (2026-12-22, Brave 154 in a VM): every AX call
    /// answers in milliseconds even then; what is slow is the page taking the keys in (an input handler of 700 ms: the fix landed, but the
    /// write's 0.5 s had ended first, and three of those switched Brave to Manual "too slow to answer"). Spent only while the field does
    /// not show the text; the person's keys are queued behind the replacement anyway.
    static let keyLandingBudget: TimeInterval = 1.5

    func deadline(_ budget: TimeInterval) -> LuskoWriterDeadline { LuskoWriterDeadline(budget: budget, clock: clock) }

    // MARK: guarded primitives (the ONLY way anything reaches the backend)

    private enum Reply { case value(LuskoWriterAXValue), none, timedOut }

    private func read(_ attribute: String, of target: LuskoWriterAXTarget, _ deadline: LuskoWriterDeadline) -> Reply {
        guard !LuskoWriterAXPolicy.isForbidden(attribute), LuskoWriterAXPolicy.readable.contains(attribute) else {
            refusedRequests += 1
            return .none
        }
        guard !deadline.expired else { return .timedOut }
        let began = clock()
        defer { noteAppWait(clock() - began) }
        return backend.copy(attribute: attribute, of: target, timeout: deadline.remaining).map(Reply.value) ?? .none
    }

    private func readRange(_ range: NSRange, of target: LuskoWriterAXTarget, _ deadline: LuskoWriterDeadline,
                           attribute: String = LuskoWriterAXPolicy.stringForRange) -> Reply {
        guard !LuskoWriterAXPolicy.isForbidden(attribute), LuskoWriterAXPolicy.parameterizedReadable.contains(attribute) else {
            refusedRequests += 1
            return .none
        }
        guard !deadline.expired else { return .timedOut }
        let began = clock()
        defer { noteAppWait(clock() - began) }
        return backend.copy(parameterized: attribute, range: range, of: target, timeout: deadline.remaining)
            .map(Reply.value) ?? .none
    }

    private func readIndex(_ index: Int, of target: LuskoWriterAXTarget, _ deadline: LuskoWriterDeadline,
                           attribute: String = LuskoWriterAXPolicy.lineForIndex) -> LuskoWriterAXValue? {
        guard !LuskoWriterAXPolicy.isForbidden(attribute), LuskoWriterAXPolicy.indexParameterized.contains(attribute) else {
            refusedRequests += 1
            return nil
        }
        guard !deadline.expired else { return nil }
        let began = clock()
        defer { noteAppWait(clock() - began) }
        return backend.copy(parameterized: attribute, index: index, of: target, timeout: deadline.remaining)
    }

    private func write(_ attribute: String, _ value: LuskoWriterAXValue, of target: LuskoWriterAXTarget,
                       _ deadline: LuskoWriterDeadline) -> Bool? {
        guard !LuskoWriterAXPolicy.isForbidden(attribute), LuskoWriterAXPolicy.writable.contains(attribute) else {
            refusedRequests += 1
            return false
        }
        guard !deadline.expired else { return nil }
        let began = clock()
        defer { noteAppWait(clock() - began) }
        return backend.set(attribute: attribute, to: value, of: target, timeout: deadline.remaining)
    }

    private func readMarker(_ attribute: String, of target: LuskoWriterAXTarget, _ deadline: LuskoWriterDeadline) -> AnyObject? {
        guard !LuskoWriterAXPolicy.isForbidden(attribute), LuskoWriterAXPolicy.markerReadable.contains(attribute) else {
            refusedRequests += 1
            return nil
        }
        guard !deadline.expired else { return nil }
        let began = clock()
        defer { noteAppWait(clock() - began) }
        return backend.copyMarker(attribute: attribute, of: target, timeout: deadline.remaining)
    }

    private func readWithMarker(_ attribute: String, _ marker: AnyObject, of target: LuskoWriterAXTarget,
                                _ deadline: LuskoWriterDeadline) -> LuskoWriterAXValue? {
        guard !LuskoWriterAXPolicy.isForbidden(attribute), LuskoWriterAXPolicy.markerParameterized.contains(attribute) else {
            refusedRequests += 1
            return nil
        }
        guard !deadline.expired else { return nil }
        let began = clock()
        defer { noteAppWait(clock() - began) }
        return backend.copy(parameterized: attribute, marker: marker, of: target, timeout: deadline.remaining)
    }

    /// Exposed for the guard's own test: any attribute name goes through the same checks as the real calls.
    func probeRead(_ attribute: String, pid: Int32, budget: TimeInterval = 0.15) -> Bool {
        if case .value = read(attribute, of: .application(pid: pid), deadline(budget)) { return true }
        return false
    }

    // MARK: operations

    func snapshot(pid: Int32, budget: TimeInterval, needCount: Bool = true) -> LuskoWriterAXSnapshotResult {
        let deadline = deadline(budget)
        switch read(LuskoWriterAXPolicy.focusedElement, of: .application(pid: pid), deadline) {
        case .timedOut: return miss(.timedOut, "focusedElement")
        case .none: return miss(.unavailable, "noFocusedElement")
        case .value(let raw):
            guard case .element(let element) = raw else { return miss(.unavailable, "focusedNotElement") }
            return snapshot(of: element, deadline, needCount: needCount)
        }
    }

    /// I-L: the focused element and whether it is composing, in one pass (two IPC calls). The hold keeps the element so the
    /// verified write reuses it instead of asking for the focus a second time. Nil when the app names no focused element.
    func beginPass(pid: Int32, budget: TimeInterval) -> LuskoWriterAXPass? {
        let deadline = deadline(budget)
        guard case .value(.element(let element)) = read(LuskoWriterAXPolicy.focusedElement, of: .application(pid: pid), deadline)
        else { return nil }
        var composing: Bool?
        if case .value(.range(_, let length)) = read(LuskoWriterAXPolicy.markedTextRange, of: .element(element), deadline) {
            composing = length > 0
        }
        return LuskoWriterAXPass(element: element, composing: composing)
    }

    /// The snapshot of an element already in hand (I-L: the hold asks for the focused element once and reuses it).
    func snapshot(of element: AnyObject, budget: TimeInterval, needCount: Bool = true) -> LuskoWriterAXSnapshotResult {
        snapshot(of: element, deadline(budget), needCount: needCount)
    }

    /// `needCount: false` is the key-plan question: it skips AXNumberOfCharacters (a whole IPC call) unless the ranged read
    /// fails and the whole value has to be read, and then `characterCount` is -1 when never asked. Nothing on that path uses
    /// the count; the write-back paths (`replace`) ask with the default.
    private func snapshot(of element: AnyObject, _ deadline: LuskoWriterDeadline, needCount: Bool = true) -> LuskoWriterAXSnapshotResult {
        let target = LuskoWriterAXTarget.element(element)
        var selection: NSRange?
        switch read(LuskoWriterAXPolicy.selectedTextRange, of: target, deadline) {
        case .timedOut: return miss(.timedOut, "selectionRange")
        case .value(.range(let location, let length)): selection = NSRange(location: location, length: length)
        default: break
        }
        var count: Int?
        var cut = false
        if needCount {
            switch read(LuskoWriterAXPolicy.numberOfCharacters, of: target, deadline) {
            case .timedOut: return miss(.timedOut, "charCount")
            case .value(.integer(let n)): count = n
            default: break
            }
            // Not known is treated as cut: the length is then not relied on.
            if let count { cut = isCut(count: count, selection: selection, of: target, deadline) ?? true }
            guard let selection, let count, selection.location >= 0, selection.length >= 0,
                  cut || NSMaxRange(selection) <= count else { return miss(.unavailable, "selectionOrCountBad") }
        }
        guard let selection, selection.location >= 0, selection.length >= 0 else { return miss(.unavailable, "noSelection") }

        // The text before the caret: a ranged question first, the whole value only for a short field.
        let start = max(0, selection.location - LuskoWriterShadow.capacity)
        let window = NSRange(location: start, length: selection.location - start)
        var before: String?
        var fromRange = false
        if window.length == 0 {
            before = ""
            fromRange = true
        } else {
            switch readRange(window, of: target, deadline) {
            case .timedOut: return miss(.timedOut, "textBefore")
            case .value(.string(let text)): before = text; fromRange = true
            default: break
            }
        }
        if before == nil {
            if count == nil {
                switch read(LuskoWriterAXPolicy.numberOfCharacters, of: target, deadline) {
                case .timedOut: return miss(.timedOut, "charCountForValue")
                case .value(.integer(let n)): count = n
                default: break
                }
                guard let known = count, NSMaxRange(selection) <= known else { return miss(.unavailable, "countOutOfRange") }
            }
            if let count, count <= Self.wholeValueLimit {
                switch read(LuskoWriterAXPolicy.value, of: target, deadline) {
                case .timedOut: return miss(.timedOut, "wholeValue")
                case .value(.string(let value)):
                    let ns = value as NSString
                    if NSMaxRange(window) <= ns.length { before = ns.substring(with: window) }
                default: break
                }
            }
        }
        return .ok(LuskoWriterAXSnapshot(element: element, selection: selection, characterCount: cut ? -1 : count ?? -1,
                                              beforeCaret: before, beforeFromRange: fromRange, countCut: cut))
    }

    /// WPW-8: the on-screen rectangle of a range of the focused field, nil when the app does not report one (no line then).
    func boundsOfRange(pid: Int32, range: NSRange, budget: TimeInterval) -> CGRect? {
        let deadline = deadline(budget)
        guard case .value(.element(let element)) = read(LuskoWriterAXPolicy.focusedElement, of: .application(pid: pid), deadline),
              case .value(.rect(let rect)) = readRange(range, of: .element(element), deadline, attribute: LuskoWriterAXPolicy.boundsForRange) else { return nil }
        return rect
    }

    /// The focused field's frame on screen, nil when the app does not say.
    func fieldFrame(pid: Int32, budget: TimeInterval) -> CGRect? {
        let deadline = deadline(budget)
        guard case .value(.element(let element)) = read(LuskoWriterAXPolicy.focusedElement, of: .application(pid: pid), deadline) else { return nil }
        return fieldFrame(of: element, deadline)
    }

    private func fieldFrame(of element: AnyObject, _ deadline: LuskoWriterDeadline) -> CGRect? {
        guard case .value(.point(let origin)) = read(LuskoWriterAXPolicy.position, of: .element(element), deadline),
              case .value(.size(let size)) = read(LuskoWriterAXPolicy.size, of: .element(element), deadline) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    /// CHROMIUM RED LINE: where each span sits on screen, VALIDATED (`LuskoWriterStrikeLine.plausibleWordRect`), nil where it cannot be said.
    /// First the field's own `AXBoundsForRange`; when that is a placeholder (a Chromium rich editor answers a zero rect even with geometry on)
    /// and `selectToMeasure`, the span is SELECTED, the selection's text-marker range is polled until its text is the span's (the renderer
    /// applies a selection a moment later), and its `AXBoundsForTextMarkerRange` is taken. The person's selection is then put back where it
    /// was and read back. The CALLER HOLDS INPUT for all of it: a key typed onto a selected word would replace it. Returns the rects and
    /// whether the selection is where it was (false only when it was moved and could not be confirmed back).
    func validatedWordRects(pid: Int32, spans: [(range: NSRange, text: String)], selectToMeasure: Bool, budget: TimeInterval,
                            wait: () -> Void) -> (rects: [CGRect?], selectionRestored: Bool) {
        let first = deadline(budget)
        let overall = deadline(budget * 3)  // holds input: several slow words cannot stretch the hold without end
        guard case .value(.element(let element)) = read(LuskoWriterAXPolicy.focusedElement, of: .application(pid: pid), first) else {
            return (spans.map { _ in nil }, true)
        }
        let target = LuskoWriterAXTarget.element(element)
        let frame = fieldFrame(of: element, first)
        var original: NSRange?
        var rects = [CGRect?]()
        for (index, span) in spans.enumerated() {
            // Each word gets its own budget: a renderer that takes a few hundred ms to apply a selection would otherwise spend the whole
            // allowance on the first word and leave every later one without a line.
            let deadline = index == 0 ? first : self.deadline(budget)
            let length = (span.text as NSString).length
            if case .value(.rect(let rect)) = readRange(span.range, of: target, deadline, attribute: LuskoWriterAXPolicy.boundsForRange),
               LuskoWriterStrikeLine.plausibleWordRect(rect, field: frame, length: length, maxHeight: LuskoWriterStrikeLine.chromiumMaxWordHeight) {
                rects.append(rect)
                continue
            }
            guard selectToMeasure, !deadline.expired, !overall.expired else { rects.append(nil); continue }
            if original == nil {
                guard case .value(.range(let location, let count)) = read(LuskoWriterAXPolicy.selectedTextRange, of: target, deadline) else {
                    rects.append(nil); continue
                }
                original = NSRange(location: location, length: count)
            }
            guard write(LuskoWriterAXPolicy.selectedTextRange, .range(location: span.range.location, length: span.range.length), of: target,
                        deadline) == true else { rects.append(nil); continue }
            var found: CGRect?
            while !deadline.expired {
                if let marker = readMarker(LuskoWriterAXPolicy.selectedTextMarkerRange, of: target, deadline),
                   case .string(let text)? = readWithMarker(LuskoWriterAXPolicy.stringForTextMarkerRange, marker, of: target, deadline),
                   text == span.text {
                    if case .rect(let rect)? = readWithMarker(LuskoWriterAXPolicy.boundsForTextMarkerRange, marker, of: target, deadline),
                       LuskoWriterStrikeLine.plausibleWordRect(rect, field: frame, length: length, maxHeight: LuskoWriterStrikeLine.chromiumMaxWordHeight) { found = rect }
                    break
                }
                wait()
            }
            rects.append(found)
        }
        guard let original else { return (rects, true) }
        // Put the selection back, on its own short budget (the measuring one may be spent), and read it back.
        let restore = self.deadline(0.3)
        for _ in 0..<2 {
            guard write(LuskoWriterAXPolicy.selectedTextRange, .range(location: original.location, length: original.length), of: target,
                        restore) == true else { continue }
            while !restore.expired {
                if case .value(.range(let location, let count)) = read(LuskoWriterAXPolicy.selectedTextRange, of: target, restore),
                   location == original.location, count == original.length { return (rects, true) }
                wait()
            }
        }
        return (rects, false)
    }

    /// The longest AXValue the agreement check reads. A longer value is "cannot prove", not a mismatch.
    static let agreementValueCap = 32768

    enum Agreement { case agrees, disagrees, unknown }

    /// Whether the text before the caret, as the ranged read gave it, sits in AXValue at the offsets the selection uses. Chromium's
    /// contenteditable with `<div>` lines glues the lines in the ranged read (no "\n") while AXValue holds them, so the two disagree and
    /// every offset taken from the glued text lands in the wrong place of the real text. `.disagrees` only on that positive evidence;
    /// `.unknown` when the text came from the whole-value fallback, AXValue is unreadable, or it is over `agreementValueCap`.
    func beforeAgreement(of snapshot: LuskoWriterAXSnapshot, budget: TimeInterval) -> Agreement {
        guard snapshot.beforeFromRange, let before = snapshot.beforeCaret else { return .unknown }
        let deadline = deadline(budget)
        guard case .value(.string(let value)) = read(LuskoWriterAXPolicy.value, of: .element(snapshot.element), deadline) else { return .unknown }
        let ns = value as NSString
        guard ns.length <= Self.agreementValueCap else { return .unknown }
        let caret = snapshot.selection.location
        if ns.length == Self.valueCap, caret > ns.length {
            // Cut: only the part of the window that AXValue still holds can be compared.
            let window = before as NSString
            let start = max(0, caret - window.length)
            let overlap = max(0, ns.length - start)
            return overlap == 0 || ns.substring(from: start) == window.substring(to: overlap) ? .agrees : .disagrees
        }
        return Self.textAgrees(value: ns, before: before, endingAt: snapshot.selection.location) ? .agrees : .disagrees
    }

    /// The hidden line breaks before this snapshot's caret; nil when the field hides none, or when they cannot be placed for certain.
    func lineMap(of snapshot: LuskoWriterAXSnapshot, budget: TimeInterval) -> LuskoWriterLineMap? {
        guard snapshot.beforeFromRange, let before = snapshot.beforeCaret else { return nil }
        let caret = snapshot.selection.location
        let deadline = deadline(budget)
        let target = LuskoWriterAXTarget.element(snapshot.element)
        guard case .value(.string(let value)) = read(LuskoWriterAXPolicy.value, of: target, deadline),
              (value as NSString).length <= Self.agreementValueCap,
              !((value as NSString).length == Self.valueCap && caret > Self.valueCap),
              !Self.textAgrees(value: value as NSString, before: before, endingAt: caret) else { return nil }
        // Every offset counts from the start of the field, so the alignment needs the text from there, not just the window.
        var all = before
        if (before as NSString).length < caret {
            guard case .value(.string(let text)) = readRange(NSRange(location: 0, length: caret), of: target, deadline) else { return nil }
            all = text
        }
        guard (all as NSString).length == caret, all.hasSuffix(before) else { return nil }
        return LuskoWriterLineMap.align(glued: all, value: value)
    }

    static func textAgrees(value: NSString, before: String, endingAt end: Int) -> Bool {
        let length = (before as NSString).length
        let window = NSRange(location: end - length, length: length)
        return window.location >= 0 && NSMaxRange(window) <= value.length && value.substring(with: window) == before
    }

    /// Whether `range` runs across a visual line boundary in the focused field. True only on POSITIVE evidence, nil when the field does not say.
    /// This answers for apps that report line geometry (AXLineForIndex, AXBoundsForRange); Chromium's contenteditable does NOT (it answers
    /// integer(0) for every index and a zero rect), so there `beforeAgreement` is the guard. First `AXLineForIndex` of the span's first and last unit (different lines: crosses). Else
    /// `AXBoundsForRange` of those two units, when both are real rects (a zero or placeholder rect says nothing): their vertical centres more
    /// than half a line height apart means different lines.
    func spanCrossesLine(pid: Int32, range: NSRange, budget: TimeInterval) -> Bool? {
        guard range.length > 1 else { return false }
        let deadline = deadline(budget)
        guard case .value(.element(let element)) = read(LuskoWriterAXPolicy.focusedElement, of: .application(pid: pid), deadline) else { return nil }
        let target = LuskoWriterAXTarget.element(element)
        let first = range.location, last = NSMaxRange(range) - 1
        if case .integer(let a)? = readIndex(first, of: target, deadline), case .integer(let b)? = readIndex(last, of: target, deadline) {
            return a != b
        }
        guard case .value(.rect(let r1)) = readRange(NSRange(location: first, length: 1), of: target, deadline, attribute: LuskoWriterAXPolicy.boundsForRange),
              case .value(.rect(let r2)) = readRange(NSRange(location: last, length: 1), of: target, deadline, attribute: LuskoWriterAXPolicy.boundsForRange),
              LuskoWriterStrikeLine.sane(r1), LuskoWriterStrikeLine.sane(r2), r1.height >= 6, r2.height >= 6 else { return nil }
        return abs(r1.midY - r2.midY) > max(r1.height, r2.height) / 2
    }

    /// The red line's place check: the text the focused field holds over `range`, nil when the app does not say.
    func stringOfRange(pid: Int32, range: NSRange, budget: TimeInterval) -> String? {
        let deadline = deadline(budget)
        guard case .value(.element(let element)) = read(LuskoWriterAXPolicy.focusedElement, of: .application(pid: pid), deadline),
              case .value(.string(let text)) = readRange(range, of: .element(element), deadline) else { return nil }
        return text
    }

    /// B2's last look before Cmd-V: the text over `range`, but only when the pid's focused element is still `element` (CFEqual).
    /// Nil when another element has focus or the app does not answer: the caller then posts nothing.
    func stringOfRange(pid: Int32, inFocused element: AnyObject, range: NSRange, budget: TimeInterval) -> String? {
        let deadline = deadline(budget)
        guard case .value(.element(let focused)) = read(LuskoWriterAXPolicy.focusedElement, of: .application(pid: pid), deadline),
              LuskoWriterAXIdentity.same(focused, element) else { return nil }
        return stringOfRange(of: element, range: range, deadline)
    }

    /// The text of `range` in a known element (the destination check after keys were typed).
    private func stringOfRange(of element: AnyObject, range: NSRange, _ deadline: LuskoWriterDeadline) -> String? {
        guard case .value(.string(let text)) = readRange(range, of: .element(element), deadline) else { return nil }
        return text
    }

    /// WPW-8 (§5.5): which element has focus, as a hash that is equal for two references to the same element. Reads only
    /// the focused-element attribute (on the allow-list); nil when the app does not say or the answer is late.
    func focusedElementID(pid: Int32, budget: TimeInterval) -> Int? {
        guard case .value(.element(let element)) = read(LuskoWriterAXPolicy.focusedElement, of: .application(pid: pid),
                                                          deadline(budget)) else { return nil }
        return LuskoWriterAXIdentity.of(element)
    }

    /// Whether an input-method composition (marked text) is in progress in the focused field. Nil when the app
    /// does not say; §5.6 treats unknown as "pass the Return through" at the caller.
    func isComposing(pid: Int32, budget: TimeInterval) -> Bool? {
        let deadline = deadline(budget)
        guard case .value(.element(let element)) = read(LuskoWriterAXPolicy.focusedElement, of: .application(pid: pid), deadline)
        else { return nil }
        switch read(LuskoWriterAXPolicy.markedTextRange, of: .element(element), deadline) {
        case .value(.range(_, let length)): return length > 0
        default: return nil
        }
    }

    // MARK: Manual (WPW-6)

    /// Longest field Manual reads whole (§5.3).
    static let manualLimit = 20_000

    /// Reads the focused field whole: selection, count, value. Only allow-listed attributes, one shared deadline.
    func readField(pid: Int32, budget: TimeInterval) -> LuskoWriterFieldRead {
        let deadline = deadline(budget)
        let element: AnyObject
        switch read(LuskoWriterAXPolicy.focusedElement, of: .application(pid: pid), deadline) {
        case .timedOut: return .timedOut
        case .none: return .unavailable
        case .value(let raw):
            guard case .element(let found) = raw else { return .unavailable }
            element = found
        }
        let target = LuskoWriterAXTarget.element(element)
        var selection: NSRange?
        switch read(LuskoWriterAXPolicy.selectedTextRange, of: target, deadline) {
        case .timedOut: return .timedOut
        case .value(.range(let location, let length)): selection = NSRange(location: location, length: length)
        default: break
        }
        var count: Int?
        switch read(LuskoWriterAXPolicy.numberOfCharacters, of: target, deadline) {
        case .timedOut: return .timedOut
        case .value(.integer(let n)): count = n
        default: break
        }
        // A cut value is not the whole field: read and written through the paste layer instead.
        guard let selection, let count, selection.location >= 0, selection.length >= 0 else { return .unavailable }
        switch isCut(count: count, selection: selection, of: target, deadline) {
        case nil: return .timedOut
        case true?: return .unavailable
        case false?: guard NSMaxRange(selection) <= count else { return .unavailable }
        }
        if count > Self.manualLimit { return .tooLong(count) }
        var value = ""
        if count > 0 {
            switch read(LuskoWriterAXPolicy.value, of: target, deadline) {
            case .timedOut: return .timedOut
            case .value(.string(let text)): value = text
            default: return .unavailable
            }
        }
        // A value whose length disagrees with the count cannot be addressed by range safely.
        guard (value as NSString).length == count else { return .unavailable }
        // Ranges are applied through the selection, which a glued field (Chromium `<div>` lines) numbers without its breaks: when the
        // ranged read of the text before the caret is not what AXValue holds there, the ranges would land in the wrong place.
        if selection.location > 0 {
            let start = max(0, selection.location - LuskoWriterShadow.capacity)
            let window = NSRange(location: start, length: selection.location - start)
            if case .value(.string(let before)) = readRange(window, of: target, deadline),
               !Self.textAgrees(value: value as NSString, before: before, endingAt: selection.location) {
                return .unavailable
            }
        }
        return .ok(LuskoWriterFieldReading(pid: pid, value: value, selection: selection, element: element))
    }

    /// Replaces `range` of the field `reading` came from and checks the result against the field itself: the
    /// character count moved by exactly the difference and the replaced range now holds the replacement. Unlike
    /// `replace` it does not look at the caret, and the text check is by range, so a replacement longer than the
    /// text-before-caret window can still be verified. On a rejected edit the original selection is put back.
    func replaceExact(range: NSRange, with replacement: String, in reading: LuskoWriterFieldReading,
                      budget: TimeInterval) -> LuskoWriterAXWriteResult {
        guard let element = reading.element else { return .rejected }
        let deadline = deadline(budget)
        let target = LuskoWriterAXTarget.element(element)
        func restore() {
            _ = write(LuskoWriterAXPolicy.selectedTextRange,
                      .range(location: reading.selection.location, length: reading.selection.length), of: target, deadline)
        }
        guard let rangeSet = write(LuskoWriterAXPolicy.selectedTextRange, .range(location: range.location, length: range.length),
                                   of: target, deadline) else { return .timedOut }
        guard rangeSet else { return .rejected }
        guard let textSet = write(LuskoWriterAXPolicy.selectedText, .string(replacement), of: target, deadline) else {
            restore()
            return .timedOut
        }
        guard textSet else { restore(); return .rejected }

        let newLength = (replacement as NSString).length
        let expectedCount = (reading.value as NSString).length - range.length + newLength
        switch read(LuskoWriterAXPolicy.numberOfCharacters, of: target, deadline) {
        case .timedOut: return .timedOut
        case .value(.integer(let count)) where count == expectedCount: break
        default: return .readbackMismatch
        }
        let written = NSRange(location: range.location, length: newLength)
        switch readRange(written, of: target, deadline) {
        case .timedOut: return .timedOut
        case .value(.string(let text)): return text == replacement ? .verified : .readbackMismatch
        default:
            // The app would not answer a ranged question: the whole value, if it is short enough.
            switch read(LuskoWriterAXPolicy.value, of: target, deadline) {
            case .timedOut: return .timedOut
            case .value(.string(let value)):
                let ns = value as NSString
                guard NSMaxRange(written) <= ns.length else { return .readbackMismatch }
                return ns.substring(with: written) == replacement ? .verified : .readbackMismatch
            default: return .readbackMismatch
            }
        }
    }

    /// The host's own typography: case, curly quotes, dashes, an ellipsis, a non-breaking space. Nothing that changes a letter.
    static func hostFolded(_ text: String) -> String {
        var out = text.lowercased()
        for (from, to) in [("\u{2019}", "'"), ("\u{2018}", "'"), ("\u{201C}", "\""), ("\u{201D}", "\""), ("\u{2013}", "-"),
                           ("\u{2014}", "-"), ("\u{2026}", "..."), ("\u{00A0}", " ")] {
            out = out.replacingOccurrences(of: from, with: to)
        }
        return out
    }

    /// The keys the host may not have taken in yet when the field is read: it can trail the shadow by up to this many characters.
    static let maxLag = 8

    /// STEP 3, the ONE place that decides whether the field and the keys agree (invariant I2). The shadow says what was typed; the field says
    /// what is there. Aligning them gives the write its coordinates from the FIELD (invariant I4), never from the shadow's lengths.
    ///
    /// `regionStart` is a UTF-16 offset in `shadowText`: the text from there to the end is what the write will touch (and what comes after it
    /// that must survive). The field must end with that region, case, quotes, dashes and the like folded (the host capitalises and curls
    /// quotes on its own), but may trail it by up to `maxLag` characters (keys in flight). `wordRange` names the word at the start of the
    /// region when the write is a word fix: then a field that holds ANOTHER word there reports what the host made of it. `requireLineStart`
    /// (a capital fix reaches the shadow's first letter): the region must start a line in the field.
    static func observe(shadowText: String, regionStart: Int, wordRange: Range<Int>? = nil, snapshot: LuskoWriterAXSnapshot,
                        requireLineStart: Bool = false) -> LuskoWriterObservation {
        guard snapshot.selection.length == 0 else { return .selection }
        guard let before = snapshot.beforeCaret else { return .unavailable }
        let units = Array(shadowText.utf16)
        guard regionStart >= 0, regionStart < units.count else { return .foreign }
        let region = Array(String(decoding: units[regionStart...], as: UTF16.self))
        guard !region.isEmpty else { return .foreign }
        let fieldChars = Array(before)
        let foldedField = hostFolded(before)

        /// UTF-16 length and Character count of the field's last characters whose folded form is exactly `foldedUnits` long.
        func fieldSuffix(foldedUnits: Int) -> (units: Int, chars: Int)? {
            var folded = 0, actual = 0, chars = 0
            while folded < foldedUnits, chars < fieldChars.count {
                let c = fieldChars[fieldChars.count - 1 - chars]
                folded += hostFolded(String(c)).utf16.count
                actual += String(c).utf16.count
                chars += 1
            }
            return folded == foldedUnits ? (actual, chars) : nil
        }

        for lag in 0...min(maxLag, region.count - 1) {
            let body = String(region.dropLast(lag))
            let folded = hostFolded(body)
            guard foldedField.hasSuffix(folded), let suffix = fieldSuffix(foldedUnits: folded.utf16.count) else { continue }
            let start = snapshot.selection.location - suffix.units
            guard start >= 0 else { continue }
            if requireLineStart {
                let precedingChars = fieldChars.count - suffix.chars
                if precedingChars > 0 {
                    guard fieldChars[precedingChars - 1].isNewline else { return .foreign }
                } else if start > 0 {
                    return .foreign           // the window we read ended; the line's start is not in it
                }
            }
            let text = String(fieldChars.suffix(suffix.chars))
            return .aligned(LuskoWriterAlignedField(lag: lag, start: start, length: suffix.units, text: text, caret: snapshot.selection.location))
        }

        if let word = wordRange, word.lowerBound == regionStart, word.upperBound <= units.count {
            let wordText = String(decoding: units[word], as: UTF16.self)
            let after = Array(String(decoding: units[word.upperBound...], as: UTF16.self))
            for lag in 0...min(maxLag, after.count) {
                let tail = String(after.dropLast(lag))
                let foldedTail = hostFolded(tail)
                guard foldedField.hasSuffix(foldedTail), let suffix = fieldSuffix(foldedUnits: foldedTail.utf16.count) else { continue }
                var j = fieldChars.count - suffix.chars
                let end = j
                while j > 0, fieldChars[j - 1].isLetter || fieldChars[j - 1] == "'" || fieldChars[j - 1] == "\u{2019}" { j -= 1 }
                let hostWord = String(fieldChars[j..<end])
                if !hostWord.isEmpty, hostFolded(hostWord) != hostFolded(wordText) { return .hostRewrote(hostWord) }
            }
        }

        // The field holds the START of the region but not all of it: the host is more than `maxLag` keys behind.
        // Nothing at all before the caret: a fresh field the keys have not reached yet (or a very slow host). Waiting is harmless.
        if before.isEmpty { return .lagging }
        // (A lone space is not the start of anything; any other leading character that the field ends with is.)
        if region.count >= 2 {
            for j in 1..<region.count {
                let prefix = String(region.prefix(j))
                if prefix.contains(where: { !$0.isWhitespace }), foldedField.hasSuffix(hostFolded(prefix)) { return .lagging }
            }
        }
        return .foreign
    }

    /// Replaces `range` with `replacement` through AX and reads it back. On a failed edit the original selection
    /// is put back, best effort.
    ///
    /// `restoreCaret` (UTF-16 offset in the field AFTER the edit): the replacement leaves the caret right behind the new text. When
    /// the person was typing further on (the caret was past the word), that is the wrong place for the next key, so the caret is put
    /// back where it belongs and read back. A caret that cannot be put back is a failed write (`readbackMismatch`), not a quiet one.
    ///
    /// `wait` (the AX route in an app that applies an accessibility write a moment after it returns: Outlook, web views): the read-back of
    /// the text and of the restored caret is repeated, with a pause, until the field shows it. The caller holds the person's keys until this
    /// returns, so the keys can only be released once the caret is where it belongs (solar.io: typing landed mid-text while the caret was away).
    func replace(range: NSRange, with replacement: String, in snapshot: LuskoWriterAXSnapshot,
                 budget: TimeInterval, restoreCaret: Int? = nil, wait: (() -> Void)? = nil) -> LuskoWriterAXWriteResult {
        let deadline = deadline(budget)
        let target = LuskoWriterAXTarget.element(snapshot.element)
        func restore() {
            _ = write(LuskoWriterAXPolicy.selectedTextRange,
                      .range(location: snapshot.selection.location, length: snapshot.selection.length),
                      of: target, deadline)
        }
        guard let rangeSet = write(LuskoWriterAXPolicy.selectedTextRange, .range(location: range.location, length: range.length),
                                   of: target, deadline) else { writeStage = "axSelectionWrite"; return .timedOut }
        guard rangeSet else { return .rejected }
        guard let textSet = write(LuskoWriterAXPolicy.selectedText, .string(replacement), of: target, deadline) else {
            restore()
            writeStage = "axTextWrite"
            return .timedOut
        }
        guard textSet else { restore(); return .rejected }
        return confirmReplace(range: range, replacement: replacement, in: snapshot, restoreCaret: restoreCaret, deadline: deadline, wait: wait)
    }

    /// Selects `range` (a selection write only), lets the caller type `replacement` over it with KEYS (an app whose editor treats an AX text write as an
    /// editing command it may reconcile, revert or duplicate: Chromium and Electron composers), waits for the field to take the keys, and
    /// verifies exactly as `replace` does.
    ///
    /// KEYS GO TO WHATEVER HAS FOCUS AT THAT INSTANT, so before they are sent `preflight` (the target app is frontmost, secure input is off, the
    /// app is not excluded) must hold and a fresh look must show the SAME element focused with the selection still on `range`; after they are
    /// sent the same element must still be focused. Either failing is `.focusMoved`: before the keys the selection is put back, after them
    /// nothing is retried.
    ///
    /// `parkByKey`: posts Cmd+Down as one of Strike's own keys (the caret was at the end of the text, so the end is where it belongs). Every exit
    /// after the replacement keys went out sends it, except a genuinely different element in focus: it queues behind the replacement keys,
    /// wherever they are on their way, and ahead of the person's keys replayed afterwards. An AX selection write cannot promise that order.
    /// Nil (the caret was not at the end): the caret is parked through AX, as on the AX route.
    func replaceByKeys(pid: Int32, range: NSRange, with replacement: String, in snapshot: LuskoWriterAXSnapshot,
                       budget: TimeInterval, restoreCaret: Int? = nil, parkByKey: (() -> Bool)? = nil, foldQuotes: Bool = false,
                       preflight: @escaping () -> Bool, type: () -> Bool, wait: @escaping () -> Void) -> LuskoWriterAXWriteResult {
        // THE PRE-CHECK IS THE CONTROL; THE POST-CHECK IS DETECTION. Keys are events posted to the system: once sent they go to whatever has
        // focus at that instant, and nothing here can call them back. So everything that can be known is checked immediately BEFORE they are
        // posted, with nothing slow between the last check and the post. What happens after is only a look at where they landed: the
        // destination is read back, and one that is not the replacement is a failed write: it is never fixed with an AX text write, which is
        // the write these apps get wrong. A key that went to another field cannot be recalled by this code.
        let deadline = deadline(budget)
        let target = LuskoWriterAXTarget.element(snapshot.element)
        func restoreSelection() {
            _ = write(LuskoWriterAXPolicy.selectedTextRange, .range(location: snapshot.selection.location, length: snapshot.selection.length),
                      of: target, deadline)
        }
        /// The focused element of the pid is THIS element (`CFEqual`, not a hash), and its selection is returned.
        func sameField(budget: TimeInterval? = nil) -> NSRange? {
            guard case .ok(let now) = self.snapshot(pid: pid, budget: budget ?? min(deadline.remaining, 0.15), needCount: false) else { debug?("keys: no look"); return nil }
            guard LuskoWriterAXIdentity.same(now.element, snapshot.element) else { debug?("keys: another element is focused (CFEqual false)"); return nil }
            return now.selection
        }
        // The caret key is a key like the others: it goes to whatever has focus at that instant, long after the checks above. So right before
        // it is posted the app is checked again and the SAME element must be positively seen (one retry for a look that got no answer);
        // otherwise no key goes and the caret stays where it is.
        let guardedPark: (() -> Bool)? = parkByKey.map { park in
            {
                guard preflight(), sameField(budget: 0.15) != nil || sameField(budget: 0.15) != nil else {
                    self.debug?("keys: caret key not posted (focus not confirmed)")
                    return false
                }
                return park()
            }
        }
        debug?("keys: begin range \(range.location)+\(range.length) budget \(deadline.remaining)")
        guard let rangeSet = write(LuskoWriterAXPolicy.selectedTextRange, .range(location: range.location, length: range.length),
                                   of: target, deadline) else { debug?("keys: selection write timed out"); writeStage = "keysSelectionWrite"; return .timedOut }
        debug?("keys: selection write accepted \(rangeSet)")
        guard rangeSet else { return .rejected }
        // A Chromium renderer applies a selection set through accessibility a moment later: look again until the SAME element shows the span
        // selected (a different element at any look ends it), for at most the deadline.
        var selected = sameField()
        while let current = selected, current != range, !deadline.expired {
            wait()
            selected = sameField()
        }
        // The last look (the slow one) first, then the cheap gate, then the keys: nothing slow sits between the gate and the post.
        guard let selected, selected == range, preflight() else {
            debug?("keys: refused, selection \(selected.map { "\($0.location)+\($0.length)" } ?? "nil") wanted \(range.location)+\(range.length)")
            restoreSelection()
            return .focusMoved
        }
        guard type() else {
            restoreSelection()
            return .rejected
        }
        // After the keys: detection. The same field must still be the focused one.
        // On its own short budget: the keys are already posted, and a shared deadline that a slow editor (Safari / WebKit) has spent would
        // read as "focus moved" and leave the caret mid-sentence. A look with no answer is retried by the caret key's own check; the key goes
        // only when the same element is positively seen.
        // The one exit after the keys with NO caret key: the app is no longer frontmost, secure input came on, or the app was excluded. A key
        // posted now would go to the wrong place or into a protected field, so the caret is left where Strike's keys put it (deliberate).
        guard preflight() else { return .focusMoved }
        guard sameField(budget: 0.15) != nil else {
            _ = guardedPark?()
            return .focusMoved
        }
        // The keys reach the app after this call returns: poll until the field shows the replacement (or the landing time passes: then judge).
        let landing = self.deadline(max(Self.keyLandingBudget, deadline.remaining))
        let expectedCaret = range.location + (replacement as NSString).length
        while !landing.expired {
            wait()
            if case .ok(let now) = self.snapshot(of: snapshot.element, landing), now.selection.location == expectedCaret, now.selection.length == 0 { break }
        }
        return confirmReplace(range: range, replacement: replacement, in: snapshot, restoreCaret: restoreCaret, deadline: landing, wait: wait,
                              parkByKey: guardedPark, foldQuotes: foldQuotes)
    }

    /// A pasted text is compared with curly and straight quotes treated alike: some editors (Slack) curl them as they take the paste, which
    /// changes no length. Only the quote marks are folded.
    static func quoteFolded(_ text: String) -> String {
        String(text.unicodeScalars.map { scalar -> Character in
            switch scalar {
            case "\u{2018}", "\u{2019}", "\u{201B}": return "'"
            case "\u{201C}", "\u{201D}", "\u{201F}": return "\""
            default: return Character(scalar)
            }
        })
    }

    /// `wait` (an app that applies keys and selection writes a moment later, such as a Chromium renderer): each read-back is repeated, with a
    /// pause, until it shows the expected state or the deadline passes. Nil (the AX write path) reads once.
    ///
    /// `parkByKey` (the key route): the caret goes to the end by a posted key, on every exit, and no AX selection write is made after the keys.
    private func confirmReplace(range: NSRange, replacement: String, in snapshot: LuskoWriterAXSnapshot, restoreCaret: Int?,
                                deadline: LuskoWriterDeadline, wait: (() -> Void)? = nil,
                                parkByKey: (() -> Bool)? = nil, foldQuotes: Bool = false) -> LuskoWriterAXWriteResult {
        let target = LuskoWriterAXTarget.element(snapshot.element)

        // The text went in (or may have). Whatever the read-back says, and however much of the shared deadline is left, the caret must not be
        // left inside the text with the selection on the span: park it where it belongs (the same distance from the end as before the edit) on
        // its OWN short budget. A slow editor (Safari / WebKit) spends the whole shared deadline before the text lands, and a write on an expired
        // deadline is a no-op, so without this the person's next key would start mid-sentence.
        func parkCaret() {
            let delta = (replacement as NSString).length - range.length
            let place = max(0, restoreCaret ?? (snapshot.selection.location + delta))
            let own = self.deadline(Self.caretParkBudget)
            guard write(LuskoWriterAXPolicy.selectedTextRange, .range(location: place, length: 0), of: target, own) == true else { return }
            while let wait, !own.expired {
                guard case .ok(let seen) = self.snapshot(of: snapshot.element, own), seen.selection != NSRange(location: place, length: 0) else { return }
                wait()
            }
        }
        func finish(_ result: LuskoWriterAXWriteResult) -> LuskoWriterAXWriteResult {
            if let parkByKey { _ = parkByKey() } else if result != .verified { parkCaret() }
            return result
        }
        // Read back: the caret sits right after the replacement and the text before it ends with it.
        let expectedCaret = range.location + (replacement as NSString).length
        func looksWritten(_ after: LuskoWriterAXSnapshot) -> Bool {
            after.selection.location == expectedCaret && after.selection.length == 0
                && (after.countCut || snapshot.countCut
                    || after.characterCount == snapshot.characterCount - range.length + (replacement as NSString).length)
                && (foldQuotes ? Self.quoteFolded(after.beforeCaret ?? "").hasSuffix(Self.quoteFolded(replacement))
                                : (after.beforeCaret?.hasSuffix(replacement) ?? false))
        }
        var look = self.snapshot(of: snapshot.element, deadline)
        while let wait, case .ok(let seen) = look, !looksWritten(seen), !deadline.expired {
            wait()
            look = self.snapshot(of: snapshot.element, deadline)
        }
        switch look {
        case .timedOut:
            writeStage = "readbackLook." + (snapshotWhy ?? "unknown")
            return finish(.timedOut)
        case .unavailable: return finish(.readbackMismatch)
        case .ok(let after):
            guard looksWritten(after) else { return finish(.readbackMismatch) }
            if parkByKey != nil { return finish(.verified) }
            if let restoreCaret, restoreCaret != expectedCaret {
                // On its OWN budget, like `parkCaret`: a slow editor has spent the shared deadline on the text, and the keys the person typed
                // meanwhile are released the moment this returns, so the caret must be seen back first (or the budget run out).
                let own = self.deadline(Self.caretParkBudget)
                guard let placed = write(LuskoWriterAXPolicy.selectedTextRange, .range(location: restoreCaret, length: 0), of: target, own) else {
                    writeStage = "caretRestoreWrite"
                    return finish(.timedOut)
                }
                guard placed else { return finish(.readbackMismatch) }
                var settledLook = self.snapshot(of: snapshot.element, own)
                while let wait, case .ok(let seen) = settledLook, seen.selection != NSRange(location: restoreCaret, length: 0), !own.expired {
                    wait()
                    settledLook = self.snapshot(of: snapshot.element, own)
                }
                guard case .ok(let settled) = settledLook else { return finish(.readbackMismatch) }
                guard settled.selection.location == restoreCaret, settled.selection.length == 0 else { return finish(.readbackMismatch) }
            }
            return .verified
        }
    }
}

// MARK: - the writer

protocol LuskoWriterKeyPoster: AnyObject {
    /// Types the plan into the frontmost app. False when it could not be sent.
    func post(_ plan: LuskoWriterKeyPlan) -> Bool
    /// Posts one Cmd+Down as one of Strike's own keys: it queues behind the keys already posted and ahead of any real key replayed later,
    /// which an accessibility selection write cannot promise (it reaches the editor by another route). False when it could not be sent.
    func postCaretToEnd() -> Bool
    /// Posts `count` Right-arrow presses, each one of Strike's own keys exactly like `postCaretToEnd` (counted for the hold, queued behind the
    /// replacement keys, ahead of the person's replayed ones). This is how the caret goes back to where it was: it does not depend on what
    /// Cmd+Down means in the app. False when any could not be sent.
    func postCaretRight(count: Int) -> Bool
}

extension LuskoWriterKeyPoster {
    func postCaretToEnd() -> Bool { false }
    func postCaretRight(count: Int) -> Bool { false }
}

/// What became of a write attempt. `sent` carries the text the shadow now holds.
enum LuskoWriterWriteOutcome: Equatable {
    case sent(shadowText: String, verifiedAgainstAX: Bool)
    case noChange
    case refused(LuskoWriterKeyPlanner.Refusal)
    /// AX exists and the buffer is not what the field holds: nothing was sent.
    case abortedMismatch
    case abortedTimeout
    case failed(LuskoWriterFailureReason)
}

final class LuskoWriterWriter {
    private let ax: LuskoWriterAX?
    private let poster: LuskoWriterKeyPoster
    /// Set by the service: the app is a Chromium or Electron app Strike reads through the accessibility opt-in (its spans are written with keys).
    var keyWriteApp: (String) -> Bool = { LuskoWriterAXOptIn.isChromiumFamilyBundle($0) }
    /// The red line of a rich editor may be measured by selecting the word for a moment. Only where the editor takes that selection and
    /// the restore in order (the Chromium family); anywhere else the selection is a write that can land late, so the line is measured by
    /// AXBoundsForRange or not at all.
    var measureBySelection: (String) -> Bool = { LuskoWriterAXOptIn.isChromiumFamilyBundle($0) }
    /// How the replacement goes over the selected span in a key-written app: "keys" (typed, the default) or "paste" (Cmd-V with the clipboard
    /// saved and put back). Chosen by measurement on a real Chromium browser; the other is the fallback.
    var insertMethod: () -> String = { "keys" }
    /// Set by the service: paste `text` over the selection with the user's clipboard saved and restored. False when it could not be done.
    var pasteInsert: ((String) -> Bool)?

    /// Puts `text` over the selection. The caller (`replaceByKeys`) has already selected the span and checked focus; this only sends it.
    func insertOverSelection(_ text: String) -> Bool {
        // A fix that only removes text (a dropped comma, a doubled word) has an empty replacement: typing or pasting "" posts nothing, the
        // span stays selected and the read-back runs out (`holdRanOut`, live run 12/07-12/08). One Backspace deletes the selected span.
        if text.isEmpty { return poster.post(LuskoWriterKeyPlan(deleteCount: 1, removed: "", insert: "")) }
        if insertMethod() == "paste", let pasteInsert { return pasteInsert(text) }
        return poster.post(LuskoWriterKeyPlan(deleteCount: 0, removed: "", insert: text))
    }
    /// Set by the service. Keys are typed only while the target app is frontmost, secure input is off and the app is not excluded. Unknown
    /// (the default) means no keys.
    var frontmostPID: (() -> Int32)?
    var secureInputActive: () -> Bool = { true }
    var appExcluded: (String) -> Bool = { _ in true }

    func keysMayBeTyped(bundleID: String, pid: Int32) -> Bool {
        guard let frontmostPID, frontmostPID() == pid, !secureInputActive(), !appExcluded(bundleID) else { return false }
        return true
    }
    /// Set by the service: the number of the app's frontmost window (CGWindowList; 0 = unknown), for the relaxed field identity.
    var windowNumber: (Int32) -> Int = { _ in 0 }
    private let book: LuskoWriterCapabilityBook
    /// WPW-7 delta: why the last verification disagreed (the cursor was not where it was expected, or the field's text was not
    /// what the keyboard saw), so the flow can log the skip reason by code. Written and read on the flow's one worker queue.
    var lastMismatch: LuskoWriterAXVerification.Reason?
    /// STEP 3: what the field said when the last write stopped before it began (hostRewrote, lagging, foreign ...). Same thread as `lastMismatch`.
    var lastObservation: LuskoWriterObservation?
    /// I-K: how long to wait between looks while the field is catching up to the keys the person typed (2 to 5 ms).
    var lagPoll: TimeInterval = 0.003
    /// Waits `lagPoll`; a seam so tests can advance a fake clock instead of sleeping.
    var sleep: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }

    init(ax: LuskoWriterAX?, poster: LuskoWriterKeyPoster, book: LuskoWriterCapabilityBook) {
        self.ax = ax
        self.poster = poster
        self.book = book
    }

    /// Fixes the end of the line by keystrokes. Where AX exposes the field, the field is re-read FIRST (waiting out a host that trails the
    /// keys, and retrying a late answer once) and the backspace count comes from what the field holds, not from the shadow's length.
    /// Disagreement aborts before a single key is sent and counts against nobody (STEP 3, invariants I2, I4, I6).
    ///
    /// `beforeSend` (WPW-5) runs after the observation and right before the first key is posted; returning false abandons the write with
    /// nothing sent. The Return hold uses it to refuse a write once its watchdog has already delivered the Return. The callers that hold
    /// real input for the whole write open the hold BEFORE calling (the observation is then of a field nobody is typing into).
    ///
    /// `readBack`: after the keys are posted, wait for the field to show them. A host that does not take its keys is a failed write
    /// (counts against the app); the shadow the caller keeps is corrected to what the field holds (I5).
    func writeKeyPlan(bundleID: String, pid: Int32, shadowText: String, fixedText: String,
                      budget: TimeInterval = LuskoWriterDeadline.returnPath,
                      beforeSend: (() -> Bool)? = nil, pass: LuskoWriterAXPass? = nil,
                      readBack: Bool = false) -> LuskoWriterWriteOutcome {
        let plan: LuskoWriterKeyPlan
        switch LuskoWriterKeyPlanner.plan(from: shadowText, to: fixedText) {
        case .failure(.noChange): return .noChange
        case .failure(let refusal): return .refused(refusal)
        case .success(let made): plan = made
        }
        lastMismatch = nil
        lastObservation = nil

        var verified = false
        var toPost = plan
        var observedCaret: Int?
        var observedUnits = 0
        if let ax {
            let deadline = ax.deadline(budget)
            let editsFirst = plan.deleteCount >= shadowText.count
            let regionStart = shadowText.utf16.count - plan.removed.utf16.count
            switch settle(ax: ax, deadline: deadline, pid: pid, bundleID: bundleID, pass: pass, shadowText: shadowText,
                          regionStart: regionStart, wordRange: nil, requireLineStart: editsFirst, needCount: false) {
            case .timedOut:
                return .abortedTimeout
            case .unavailable:
                break
            case .refused(let why):
                note(why)
                return .abortedMismatch
            case .aligned(let snapshot, let field):
                let prefix = String(decoding: Array((snapshot.beforeCaret ?? "").utf16).dropLast(field.length), as: UTF16.self)
                if LuskoWriterText.altersProtectedToken(prefix: prefix, old: field.text, new: plan.insert) { return .abortedMismatch }
                verified = true
                observedCaret = field.caret
                observedUnits = field.length
                // The coordinates come from the field: the host may hold a different number of characters than the keys typed.
                toPost = LuskoWriterKeyPlan(deleteCount: field.text.count, removed: field.text, insert: plan.insert)
            }
        }

        if let beforeSend, !beforeSend() { return .abortedTimeout }
        guard poster.post(toPost) else {
            book.recordFailure(bundleID, .keysRejected)
            return .failed(.keysRejected)
        }
        if verified { book.recordKeysVerified(bundleID) }

        var shadowAfter = plan.applied(to: shadowText) ?? fixedText
        if readBack, verified, let ax, let caret = observedCaret {
            let expected = caret - observedUnits + toPost.insert.utf16.count
            let deadline = ax.deadline(LuskoWriterDeadline.manual)
            var landed: String?
            while true {
                if case .ok(let snapshot) = ax.snapshot(pid: pid, budget: deadline.remaining, needCount: false),
                   snapshot.selection.length == 0, snapshot.selection.location == expected, let before = snapshot.beforeCaret,
                   LuskoWriterAX.hostFolded(before).hasSuffix(LuskoWriterAX.hostFolded(toPost.insert)) {
                    landed = before
                    break
                }
                guard !deadline.expired else { break }
                let napBegan = ax.now
                sleep(lagPoll)
                ax.noteAppWait(ax.now - napBegan)
                if deadline.expired { break }
            }
            guard let landed else {
                book.recordFailure(bundleID, .axReadbackMismatch)
                return .failed(.axReadbackMismatch)
            }
            // I5: the shadow IS the tail of the field as read back (the host's capitals, curly quotes and all), as long as the shadow was.
            let length = shadowText.count - plan.removed.count + plan.insert.count
            shadowAfter = String(landed.suffix(max(0, length)))
        }
        book.recordSuccess(bundleID)
        return .sent(shadowText: shadowAfter, verifiedAgainstAX: verified)
    }

    // MARK: observing the field (STEP 3)

    /// The longest a write waits for a slow host (a field that trails the keys, a late answer) before it stops WITHOUT blaming the app.
    static let patience: TimeInterval = 0.5

    /// The longest one look at the field may take before it counts as late (and is retried once).
    static let attemptBudget: TimeInterval = 0.2

    /// How long the AX answer's retry after a time-out waits.
    var timeoutRetryAfter: TimeInterval = 0.15

    /// The outcome of waiting for the field and the keys to agree.
    private enum Settled {
        case aligned(LuskoWriterAXSnapshot, LuskoWriterAlignedField)
        /// The field disagrees for a reason that will not go away by waiting (and is nobody's fault but a stale belief).
        case refused(LuskoWriterObservation)
        case timedOut
        case unavailable
    }

    private func nap(_ ax: LuskoWriterAX) {
        let began = ax.now
        sleep(lagPoll)
        ax.noteAppWait(ax.now - began)
    }

    /// Re-reads the focused field until it has taken in every key (so no key is still in flight), the deadline passes, or the answer cannot
    /// improve. A time-out is retried once after `timeoutRetryAfter`; neither it nor a field that stays behind counts against the app.
    private func settle(ax: LuskoWriterAX, deadline: LuskoWriterDeadline, pid: Int32, bundleID: String, pass: LuskoWriterAXPass?,
                        shadowText: String, regionStart: Int, wordRange: Range<Int>?, requireLineStart: Bool,
                        needCount: Bool) -> Settled {
        var retriedTimeout = false
        while true {
            // One look gets at most `attemptBudget`, so a late answer can be retried inside the overall patience.
            let attempt = min(deadline.remaining, Self.attemptBudget)
            let result = pass.map { ax.snapshot(of: $0.element, budget: attempt, needCount: needCount) }
                ?? ax.snapshot(pid: pid, budget: attempt, needCount: needCount)
            switch result {
            case .timedOut:
                guard !retriedTimeout, !deadline.expired else { return .timedOut }
                retriedTimeout = true
                let began = ax.now
                sleep(timeoutRetryAfter)
                ax.noteAppWait(ax.now - began)
                continue
            case .unavailable:
                book.recordAXRead(bundleID, works: false)
                return .unavailable
            case .ok(let snapshot):
                book.recordAXRead(bundleID, works: true)
                let observation = LuskoWriterAX.observe(shadowText: shadowText, regionStart: regionStart, wordRange: wordRange,
                                                        snapshot: snapshot, requireLineStart: requireLineStart)
                switch observation {
                case .aligned(let field) where field.lag == 0:
                    return .aligned(snapshot, field)
                case .aligned, .lagging:
                    // Keys are still on their way into the field: nothing may be written until they have landed.
                    guard !deadline.expired else { return .refused(.lagging) }
                    nap(ax)
                    if deadline.expired { return .refused(.lagging) }
                    continue
                default:
                    return .refused(observation)
                }
            }
        }
    }

    /// Records why a write stopped before it began, for the flow's skip reason. Never touches the capability book.
    private func note(_ observation: LuskoWriterObservation) {
        lastObservation = observation
        switch observation {
        case .selection: lastMismatch = .selectionNotCollapsed
        default: lastMismatch = .textDiffers
        }
    }

    // MARK: sentence review (STEP 3, retargeted: the AX range sentence write)

    /// What the field says right now, for a review: which element, the text before a collapsed caret (up to the shadow's capacity), the caret.
    struct ReviewRead {
        var identity: LuskoWriterFieldIdentity
        var before: String
        var caret: Int
    }

    enum ReviewReadResult {
        case read(ReviewRead)
        /// A selection, not a caret: the person is selecting something; a review leaves it alone.
        case selection
        case unavailable
        case timedOut
    }

    /// A first look at an app that has never been asked is often answered with nothing: measured 2026-12-02 on Safari (macOS 26 and 27)
    /// and on Brave after the opt-in wake, the first `AXFocusedUIElement` is "no value", and the same question 30 ms later (Safari) or a
    /// moment later (Brave: after 250 ms the focus is still the page, after about a second it is the field) is answered with the field.
    /// A review is not on the typing path, so it asks again a few times before it calls the field unreadable.
    static let firstContactRetryDelays: [TimeInterval] = [0.06, 0.2, 0.5]

    func readForReview(pid: Int32, budget: TimeInterval = LuskoWriterDeadline.manual,
                       retryDelays: [TimeInterval] = LuskoWriterWriter.firstContactRetryDelays) -> ReviewReadResult {
        lastSkipDetail = nil
        guard let ax else { lastSkipDetail = "read.noAX"; return .unavailable }
        var result = readForReviewOnce(ax: ax, pid: pid, budget: budget)
        for delay in retryDelays {
            guard case .unavailable = result else { break }
            sleep(delay)
            result = readForReviewOnce(ax: ax, pid: pid, budget: budget)
        }
        // Learned only when every look failed: one empty answer is the app waking up, not an app that cannot be read.
        if case .unavailable = result { book.recordAXRead(bundleIDForReads, works: false) }
        return result
    }

    private func readForReviewOnce(ax: LuskoWriterAX, pid: Int32, budget: TimeInterval) -> ReviewReadResult {
        switch ax.snapshot(pid: pid, budget: budget, needCount: false) {
        case .timedOut: return .timedOut
        case .unavailable: lastSkipDetail = "read." + (ax.snapshotWhy ?? "unknown"); return .unavailable
        case .ok(let snapshot):
            guard snapshot.selection.length == 0 else { return .selection }
            guard var before = snapshot.beforeCaret else { lastSkipDetail = "read.noTextBeforeCaret"; return .unavailable }
            var caret = snapshot.selection.location
            if keyWriteApp(bundleIDForReads), let lines = ax.lineMap(of: snapshot, budget: budget) {
                before = lines.window
                caret = lines.logicalCaret
                noteHiddenLines(pid)
            }
            return .read(ReviewRead(identity: LuskoWriterFieldIdentity(pid: pid, element: LuskoWriterAXIdentity.of(snapshot.element), window: windowNumber(pid)),
                                    before: before, caret: caret))
        }
    }

    // Apps in which a review's offsets have had hidden line breaks put back, so a place in such a review is not the field's own offset.
    private let hiddenLinesLock = NSLock()
    private var hiddenLinePIDs = Set<Int32>()

    private func noteHiddenLines(_ pid: Int32) { hiddenLinesLock.withLock { _ = hiddenLinePIDs.insert(pid) } }

    /// The field's own ranges for places given in a review's offsets (the red line). Nil for a place that cannot be mapped for certain.
    private func fieldRanges(pid: Int32, _ ranges: [NSRange], budget: TimeInterval) -> [NSRange?] {
        guard hiddenLinesLock.withLock({ hiddenLinePIDs.contains(pid) }) else { return ranges }
        guard let ax, case .ok(let snapshot) = ax.snapshot(pid: pid, budget: budget, needCount: false) else { return ranges.map { _ in nil } }
        if let lines = ax.lineMap(of: snapshot, budget: budget) { return ranges.map { lines.axRange($0) } }
        if ax.beforeAgreement(of: snapshot, budget: budget) == .disagrees { return ranges.map { _ in nil } }
        return ranges
    }

    /// Test seam: a line per look of a review write. Nil in the app.
    var debug: ((String) -> Void)?

    /// Set by the flow so a failed read is attributed to the right app. Reads are learned, never blamed.
    var bundleIDForReads = ""

    /// A sentence review's write landed: the field's text before the caret as read back, and where the sentence starts in it.
    struct Landed: Equatable {
        var fieldBefore: String
        /// UTF-16 offset of the sentence inside `fieldBefore`; nil when the read-back window no longer reaches it.
        var sentenceStart: Int?
        /// UTF-16 units the sentence had moved from where it was read (an edit before it carried it along); 0 when it was where it was read.
        var carried = 0
        /// How the write was made (for the event file only).
        var route: LuskoWriterWriteRoute?
    }

    enum SpanOutcome: Equatable {
        case landed(Landed)
        /// The sentence is not in the field any more as the review read it (typed in, deleted, sent, another field).
        case stale
        case selection
        /// Keys were still on their way into the field when the patience ran out.
        case lagging
        case unavailable
        case timedOut
        case failed(LuskoWriterFailureReason)
        /// Chromium key write: the focus moved between the selection and the keys (or after them). Not retried, nobody's fault.
        case focusMoved
        /// An automatic fix in a key-written app, and the caret is not at the end of the text with nothing selected: a key cannot put it back
        /// where it was, so nothing was written.
        case caretNotAtEnd
    }

    /// A3: the most units of blank text after the caret that still count as the end of the text.
    static let blankTailLimit = 8
    /// The most Characters between the replaced span and the caret that are walked back by Right-arrow keys; more is not (the caret goes to the end by Cmd+Down if it was there, else the fix is skipped).
    static let maxRightPresses = 200
    /// How long a landed key write waits for its caret keys to land before it returns (see `writeSpan`).
    static let caretSettleBudget: TimeInterval = 0.6

    /// Diagnostics only (strike-events `note`): a short code naming why the last `writeSpan` came back `.timedOut`, `.unavailable` or
    /// `.caretNotAtEnd`, nil for any other outcome. Codes only: no text, titles or app content, ever. It changes no decision.
    private(set) var lastSkipDetail: String?

    /// The skip code for a caret that is not at the end: how many UTF-16 units follow it (bucketed) and whether they are all blank.
    /// The text itself is read to be classified and dropped, never kept.
    static func tailCode(units: Int, blank: Bool?) -> String {
        guard units >= 0 else { return "afterUnknown" }
        let bucket: String
        switch units {
        case 0: bucket = "afterNone"
        case 1...8: bucket = "after1to8"
        case 9...32: bucket = "after9to32"
        case 33...128: bucket = "after33to128"
        default: bucket = "after129plus"
        }
        guard let blank else { return bucket + "_unread" }
        return bucket + (blank ? "_blank" : "_text")
    }

    private static let lineBreakScalars: Set<Unicode.Scalar> = ["\n", "\r", "\u{2028}", "\u{2029}"]

    /// Replaces `span` (UTF-16, inside `sentence`) with `replacement` in the focused field, by AX range. The sentence is FOUND again in the field
    /// by its text right before the write (the stale guard: anything that changed it is a benign skip, nobody's fault), keys already on their
    /// way into the field are waited for (`probe`: the shadow's last characters), the caret is put back where it was relative to the end of
    /// the text and read back, and the result is read back. Only a refused or unread-back write counts against the app.
    ///
    /// `lastKeyAt`/`quiet`: a key that passed the tap before the hold began may still be on its way into the field (the host trails the
    /// tap by its own lag), and one that lands while the selection sits on the span replaces it. The shadow cannot always tell (the host's
    /// own autocorrect changes the text the keys made), so the write also waits until `quiet` seconds have passed since the last key
    /// that reached the tap. Real keys typed from the hold on are held back, so that moment arrives.
    ///
    /// `expectedStart`: where the sentence starts in the field (UTF-16, absolute), as it was when it was read (or written). The sentence must
    /// be there, exactly, and the span's text must read back as what the caller expects before anything is replaced: a sentence that moved,
    /// was edited, was rewritten by the host, or that merely appears a second time elsewhere is NOT the sentence this write is about.
    func writeSpan(bundleID: String, pid: Int32, sentence: String, span: Range<Int>, replacement: String, probe: String,
                   expectedStart: Int, lastKeyAt: TimeInterval = 0, quiet: TimeInterval = 0.10,
                   budget: TimeInterval = LuskoWriterWriter.patience, automatic: Bool = false,
                   carry: (text: String, start: Int)? = nil) -> SpanOutcome {
        lastSkipDetail = nil
        guard let ax else { lastSkipDetail = "noAX"; return .unavailable }
        ax.writeStage = nil
        let deadline = ax.deadline(budget)
        var retriedTimeout = false
        var snapshot: LuskoWriterAXSnapshot
        var found: NSRange
        // A look is trusted only when the one before it said the same (the app can take a key in between the reads of one look).
        var previous: (selection: NSRange, count: Int, before: String)?
        // The accepted look in the review's offsets: hidden line breaks put back (`lines`), else the field's own.
        var lines: LuskoWriterLineMap?
        var readBefore = ""
        var readCaret = 0
        // How far an edit before the sentence has moved it since the review read the field (0 when it is where it was read).
        var carriedBy = 0
        while true {
            if lastKeyAt > 0, ax.now - lastKeyAt < quiet {
                guard !deadline.expired else { return .lagging }
                nap(ax)
                continue
            }
            let attempt = min(deadline.remaining, Self.attemptBudget)
            switch ax.snapshot(pid: pid, budget: attempt, needCount: true) {
            case .timedOut:
                guard !retriedTimeout, !deadline.expired else { lastSkipDetail = "refind." + (ax.snapshotWhy ?? "unknown"); return .timedOut }
                retriedTimeout = true
                let began = ax.now
                sleep(timeoutRetryAfter)
                ax.noteAppWait(ax.now - began)
                continue
            case .unavailable:
                book.recordAXRead(bundleID, works: false)
                lastSkipDetail = "refind." + (ax.snapshotWhy ?? "unknown")
                return .unavailable
            case .ok(let current):
                book.recordAXRead(bundleID, works: true)
                guard current.selection.length == 0 else { return .selection }
                guard let raw = current.beforeCaret else { lastSkipDetail = "refind.noTextBeforeCaret"; return .unavailable }
                let map = keyWriteApp(bundleID) ? ax.lineMap(of: current, budget: LuskoWriterDeadline.returnPath) : nil
                let before = map?.window ?? raw
                let caret = map?.logicalCaret ?? current.selection.location
                let ns = before as NSString
                // The sentence is where it was read, character for character (the window ends at the caret; its start is the caret minus its length).
                let windowStart = caret - ns.length
                let sentenceUnits = (sentence as NSString).length
                var at = expectedStart - windowStart
                carriedBy = 0
                guard span.upperBound <= sentenceUnits else { lastSkipDetail = "stale.spanPastSentence"; return .stale }
                let whereItWas = at >= 0 && at + sentenceUnits <= ns.length
                    && ns.substring(with: NSRange(location: at, length: sentenceUnits)) == sentence
                if !whereItWas {
                    // Not where it was read. An edit before it may only have moved it: the unchanged sentence is found again by its text,
                    // once, with the words before it as they were. Anything else (an edit inside it or next to it, a second copy) is stale.
                    guard let carry, let moved = LuskoWriterCarryOver.relocate(sentence: sentence, expectedStart: expectedStart, read: carry,
                                                                              now: (before, windowStart)) else {
                        // Why it is not where it was read, without logging text: gone from the window, or still there but moved.
                        lastSkipDetail = ns.range(of: sentence).location == NSNotFound
                            ? "stale.textChanged." + (ns.length < sentenceUnits ? "shorter" : "edited") : "stale.moved"
                        return .stale
                    }
                    at = moved - windowStart
                    carriedBy = moved - expectedStart
                }
                let range = NSRange(location: at, length: sentenceUnits)
                // Keys already in flight would land inside the selected span (or before the restored caret): wait until the field has them.
                if !probe.isEmpty {
                    let start = max(0, probe.utf16.count - min(probe.utf16.count, LuskoWriterAX.maxLag + 2))
                    var inFlight = false
                    switch LuskoWriterAX.observe(shadowText: probe, regionStart: start, snapshot: current) {
                    case .aligned(let field): inFlight = field.lag > 0
                    case .lagging: inFlight = true
                    default: break
                    }
                    if let note = debug { note("probe \"\(probe)\" in flight \(inFlight)") }
                    if inFlight {
                        guard !deadline.expired else { return .lagging }
                        nap(ax)
                        if deadline.expired { return .lagging }
                        continue
                    }
                }
                if let note = debug { note("look sel \(current.selection) count \(current.characterCount) before ...\(before.suffix(12))") }
                let signature = (current.selection, current.characterCount, raw)
                if let previous, previous.selection == signature.0, previous.count == signature.1, previous.before == signature.2 {
                    snapshot = current
                    found = range
                    (lines, readBefore, readCaret) = (map, before, caret)
                } else {
                    previous = signature
                    guard !deadline.expired else { return .lagging }
                    nap(ax)
                    if deadline.expired { return .lagging }
                    continue
                }
            }
            break
        }
        ax.debug = debug
        let ns = readBefore as NSString
        let spanPrefix = ns.substring(to: found.location + span.lowerBound)
        if LuskoWriterText.altersProtectedToken(prefix: spanPrefix, old: (sentence as NSString).substring(with: NSRange(location: span.lowerBound, length: span.count)),
                                         new: replacement) {
            lastSkipDetail = "protected token"
            return .stale
        }
        let sentenceStart = readCaret - ns.length + found.location
        var target = NSRange(location: sentenceStart + span.lowerBound, length: span.count)
        if let lines {
            // Back to the field's own offsets, or nothing. A break at the caret leaves it unknown which side the caret is on, and a break
            // between the span and a caret that is not at the end of the text leaves no sure way to walk the caret back.
            guard let own = lines.axRange(target), !lines.after.hasPrefix("\n"),
                  lines.after.isEmpty || !lines.hasBreak(after: NSMaxRange(own)) else {
                lastSkipDetail = "hiddenLineBreaks"
                return .caretNotAtEnd
            }
            target = own
        }
        // Last look before the replacement: the span reads back, on its own, as exactly what the caller expects to replace. (The sentence
        // matched above, but the span is what is overwritten, and an app that rewrites text between two reads must not be trusted.)
        let expectedSpanText = (sentence as NSString).substring(with: NSRange(location: span.lowerBound, length: span.count))
        if let current = ax.stringOfRange(pid: pid, range: target, budget: LuskoWriterDeadline.returnPath), current != expectedSpanText {
            lastSkipDetail = "stale.spanReadBack"
            return .stale
        }
        // The text read before the caret must sit in AXValue at the offsets the selection uses. Chromium's contenteditable glues its
        // `<div>` lines in the ranged read while AXValue holds the breaks, so a span in that glued text may cross a line the field never
        // shows (Noet, VM 2026-12-07): a mismatch skips in any app, and when agreement cannot be proven (AXValue unreadable or over the cap,
        // or the text came from the whole-value fallback) the apps written by posted keys skip too, because keys type over the real text.
        switch lines != nil ? .agrees : ax.beforeAgreement(of: snapshot, budget: LuskoWriterDeadline.returnPath) {
        case .agrees: break
        case .disagrees:
            lastSkipDetail = "hiddenLineBreaks"
            return .caretNotAtEnd
        case .unknown:
            if keyWriteApp(bundleID) {
                lastSkipDetail = "hiddenLineBreaks"
                return .caretNotAtEnd
            }
        }
        let distanceFromEnd = ns.length - found.location               // sentence start to the caret, before the write
        let delta = (replacement as NSString).length - span.count
        let caretAfter = snapshot.selection.location + delta
        // Chromium and Electron apps are WRITTEN with keys, by default and with no accessibility flag: an AX text write is an editing command
        // their editors may reconcile, revert or duplicate (and Brave refuses it), so only the SELECTION is set through AX. An app earns AX
        // writes (`LuskoWriterWriteRoute`) only by a read-back that passes.
        let capability = book.capability(for: bundleID)
        var route = LuskoWriterWriteRoute.route(chromiumOptedIn: keyWriteApp(bundleID), axWriteEarned: capability.axWrite == .yes,
                                                axWriteKnownBad: capability.axWrite == .no, pasteWrite: capability.pasteWrite,
                                                pastesFirst: LuskoWriterWriteRoute.pastesFirst(bundleID))
        // B2: the paste route needs the service's paste, and a replacement with blank ends (or none: a removal) is typed instead (an editor may trim what it is
        // pasted, and the read-back would then disagree with a paste that did what it should).
        let pasteable = pasteInsert != nil && !replacement.isEmpty && replacement == replacement.trimmingCharacters(in: .whitespacesAndNewlines)
        if route == .paste, !pasteable { route = .keys }
        // Offsets put back across hidden breaks have only been seen to work with a selection and posted keys.
        if lines != nil, route == .ax { route = .keys }
        // The caret was at the end of the text, nothing selected: after typed keys it goes back there with a posted Cmd+Down, which queues
        // behind the replacement keys (an AX selection write races them). The same goes for a PASTED replacement: the Cmd-V is posted and
        // delivered before `type` returns, so the Cmd+Down queues behind it, while an AX selection write reaches an editor that applies a paste
        // late (a web view, Messages) by another route and can land before it, or be undone by it, leaving the person's next keys inside the
        // sentence just fixed. An AUTOMATIC fix by typing is only made in that case; a manual one with the caret elsewhere parks through AX.
        let atEnd = lines?.after.isEmpty
            ?? (snapshot.characterCount >= 0 && snapshot.selection.length == 0 && snapshot.selection.location == snapshot.characterCount)
        // A3: a field that reports a trailing newline (a WebKit contenteditable with several paragraphs: 68 characters, the caret at 67)
        // has its caret at the end of what was typed. Only blank text may follow it. A Cmd+Down would move the caret past that newline,
        // so such a field parks the caret through AX, like a manual fix.
        let blankAfterCaret: Bool = {
            let after = snapshot.characterCount - snapshot.selection.location
            guard lines == nil, snapshot.characterCount >= 0, snapshot.selection.length == 0, after > 0, after <= Self.blankTailLimit,
                  let tail = ax.stringOfRange(pid: pid, range: NSRange(location: snapshot.selection.location, length: after),
                                              budget: LuskoWriterDeadline.returnPath) else { return false }
            return tail.unicodeScalars.allSatisfy { CharacterSet.whitespacesAndNewlines.contains($0) }
        }()
        // THE CARET GOES BACK BY RIGHT ARROWS, NOT Cmd+Down. Once the replacement is typed the caret sits right after the replaced span, and the
        // person's own text between the span end and where the caret was is k Characters (grapheme clusters: one Right moves over an emoji or
        // an accented letter), read BEFORE the write. k Right arrows put the caret back exactly, mid-text (a signature, a quoted reply) or at the
        // end, and mean the same in every app (Cmd+Down is "end of document" in one editor, "end of line" or nothing in another). Nil when k
        // is unknown (something selected, the count unreadable, more than `maxRightPresses` Characters): the at-end case falls back to Cmd+Down.
        var rightPresses: (value: Int?, read: Bool) = (nil, false)
        func rightPressCount() -> Int? {
            if rightPresses.read { return rightPresses.value }
            var k: Int?
            let spanEnd = target.location + target.length
            // A hidden break in the way is one more press than the text shows: not counted, the caret goes to the end (where it was).
            if snapshot.characterCount >= 0 || snapshot.countCut, snapshot.selection.length == 0, snapshot.selection.location >= spanEnd,
               lines?.hasBreak(after: spanEnd) != true {
                let units = snapshot.selection.location - spanEnd
                if units == 0 { k = 0 }
                else if units <= Self.maxRightPresses * 4,
                        let between = ax.stringOfRange(pid: pid, range: NSRange(location: spanEnd, length: units), budget: LuskoWriterDeadline.returnPath),
                        (between as NSString).length == units, between.count <= Self.maxRightPresses { k = between.count }
            }
            rightPresses = (k, true)
            return k
        }
        // B2 proof state of the paste attempt: the paste went out; the span stopped reading as the sentence's own text just before it.
        var pasted = false
        var spanChanged = false
        func selectAndInsert(_ how: LuskoWriterWriteRoute) -> LuskoWriterAXWriteResult {
            let byPaste = how == .paste
            return ax.replaceByKeys(pid: pid, range: target, with: replacement, in: snapshot, budget: budget,
                                    restoreCaret: caretAfter,
                                    parkByKey: rightPressCount().map { k in { [self] in let ok = poster.postCaretRight(count: k); debug?("keys: caret right by key x\(k) \(ok)"); return ok } }
                                        ?? (atEnd ? { [self] in let ok = poster.postCaretToEnd(); debug?("keys: caret to end by key \(ok)"); return ok } : nil),
                                    foldQuotes: byPaste,
                                    preflight: { [self] in let ok = keysMayBeTyped(bundleID: bundleID, pid: pid); debug?("keys preflight \(ok)"); return ok },
                                    type: { [self] in
                                        if byPaste, let pasteInsert {
                                            // PROOF BEFORE THE KEYSTROKE. `replaceByKeys` has just seen the same field focused with the selection on the
                                            // span; now the span must still read as the text the review saw, and the app still be in front and not secure.
                                            // The SAME element must still have focus (CFEqual) and answer: no answer or another field posts nothing.
                                            guard let now = ax.stringOfRange(pid: pid, inFocused: snapshot.element, range: target,
                                                                             budget: LuskoWriterDeadline.returnPath) else { return false }
                                            if now != expectedSpanText {
                                                spanChanged = true
                                                return false
                                            }
                                            guard keysMayBeTyped(bundleID: bundleID, pid: pid) else { return false }
                                            pasted = true
                                            let ok = pasteInsert(replacement)
                                            debug?("paste \(ok) (\(replacement.utf16.count) units)")
                                            return ok
                                        }
                                        let ok = insertOverSelection(replacement)
                                        debug?("keys typed \(ok) (\(replacement.utf16.count) units)")
                                        return ok
                                    },
                                    wait: { [self] in nap(ax) })
        }
        var written: LuskoWriterAXWriteResult
        if route == .ax {
            written = ax.replace(range: target, with: replacement, in: snapshot, budget: budget, restoreCaret: caretAfter, wait: { [self] in nap(ax) })
            // B2: the app refused the AX write (nothing changed, the selection is back): select and paste instead, in this very call.
            if written == .rejected, pasteable, capability.pasteWrite != .no {
                book.recordAXWrite(bundleID, works: false)
                route = .paste
                written = selectAndInsert(.paste)
            }
        } else {
            // A span that ends right at a line break is not written by keys: Chromium resolves the selection's end (the line-end offset before a
            // block boundary) to the start of the NEXT line, so the typed replacement also deletes the paragraph break and joins the lines
            // (VM repro 2026-12-07, a contenteditable with <div> lines). Fail closed for this case only; a span ending mid-line is unaffected.
            let spanEnd = target.location + target.length
            if snapshot.characterCount < 0 || spanEnd < snapshot.characterCount,
               let next = ax.stringOfRange(pid: pid, range: NSRange(location: spanEnd, length: 1), budget: LuskoWriterDeadline.returnPath),
               next.unicodeScalars.count == 1, let c = next.unicodeScalars.first, Self.lineBreakScalars.contains(c) {
                lastSkipDetail = "spanEndsAtLineBreak"
                return .caretNotAtEnd
            }
            // The same join happens across a break the text does not show (Noet: `line<div>line</div>` reads as one string, VM 2026-12-07):
            // a span the field's own line geometry puts on two lines is skipped. No answer from the field: the write goes on as before.
            if ax.spanCrossesLine(pid: pid, range: target, budget: LuskoWriterDeadline.returnPath) == true {
                lastSkipDetail = "spanCrossesLine"
                return .caretNotAtEnd
            }
            if route == .keys, automatic, !atEnd, !blankAfterCaret, rightPressCount() == nil {
                lastSkipDetail = tailDetail(ax: ax, pid: pid, snapshot: snapshot)
                return .caretNotAtEnd
            }
            written = selectAndInsert(route)
            debug?("keys write result \(written)")
        }
        if spanChanged, written == .rejected { lastSkipDetail = "stale.writeRejected"; return .stale }
        if pasted {
            switch written {
            case .verified: book.recordPasteWrite(bundleID, works: true)
            case .readbackMismatch, .rejected: book.recordPasteWrite(bundleID, works: false)
            default: break
            }
        }
        switch written {
        case .verified:
            if route == .ax { book.recordAXWrite(bundleID, works: true) }
            book.recordSuccess(bundleID)
            // THE CARET KEYS HAVE TO HAVE LANDED BEFORE ANYTHING ELSE TOUCHES THE SELECTION. The keys (replacement, Right arrows or Cmd+Down)
            // are posted: a Chromium renderer applies them a few milliseconds to a few hundred later, so `.verified` can come back while the
            // caret is still where the replacement left it. The caller then measures the red line by SELECTING the word and putting the
            // selection back to what it read first, which is that stale caret: it overwrote the park (found on a real Chrome field 2026-12-07:
            // the person's held keys were replayed into the middle of the sentence, Cmd+Down or Right arrows alike). So the field is read until
            // the caret is where the park puts it, on its own short budget, before this returns.
            if route != .ax, snapshot.selection.length == 0, atEnd || rightPressCount() != nil {
                let own = ax.deadline(Self.caretSettleBudget)
                while !own.expired {
                    if case .ok(let seen) = ax.snapshot(pid: pid, budget: min(own.remaining, 0.15), needCount: false),
                       seen.selection == NSRange(location: caretAfter, length: 0) { break }
                    nap(ax)
                }
            }
            var landed = Landed(fieldBefore: "", sentenceStart: nil, carried: carriedBy)
            if case .ok(let after) = ax.snapshot(pid: pid, budget: LuskoWriterDeadline.returnPath, needCount: false),
               let text = lines == nil ? after.beforeCaret : ax.lineMap(of: after, budget: LuskoWriterDeadline.returnPath)?.window {
                let units = (text as NSString).length
                let start = units - (distanceFromEnd + delta)
                landed = Landed(fieldBefore: text, sentenceStart: start >= 0 ? start : nil, carried: carriedBy)
            }
            landed.route = route
            return .landed(landed)
        case .focusMoved:
            return .focusMoved
        case .restored:
            // Not produced any more (see `LuskoWriterAXWriteResult.restored`).
            book.recordFailure(bundleID, .axReadbackMismatch)
            return .failed(.axReadbackMismatch)
        case .rejected:
            if route == .ax { book.recordAXWrite(bundleID, works: false) }
            book.recordFailure(bundleID, .axWriteRejected)
            return .failed(.axWriteRejected)
        case .readbackMismatch:
            if route == .ax { book.recordAXWrite(bundleID, works: false) }
            book.recordFailure(bundleID, .axReadbackMismatch)
            return .failed(.axReadbackMismatch)
        case .timedOut:
            // The write may already have landed: reported, never retried.
            book.recordFailure(bundleID, .axTimeout)
            lastSkipDetail = ax.writeStage ?? "write.unknown"
            return .timedOut
        }
    }

    /// Diagnostics for a skipped fix (it runs only after the decision, on the skip path, and writes nothing): the code for the text after the
    /// caret. Reads at most `tailProbe` units, once, on the short return-path budget; what it reads is classified and dropped.
    private func tailDetail(ax: LuskoWriterAX, pid: Int32, snapshot: LuskoWriterAXSnapshot) -> String {
        let units = snapshot.characterCount - snapshot.selection.location
        guard snapshot.characterCount >= 0, units > 0 else { return Self.tailCode(units: snapshot.characterCount < 0 ? -1 : units, blank: nil) }
        let tail = ax.stringOfRange(pid: pid, range: NSRange(location: snapshot.selection.location, length: min(units, Self.tailProbe)),
                                    budget: LuskoWriterDeadline.returnPath)
        return Self.tailCode(units: units, blank: tail.map { $0.unicodeScalars.allSatisfy { CharacterSet.whitespacesAndNewlines.contains($0) } })
    }
    /// The most units `tailDetail` looks at (the top bucket starts one past it).
    static let tailProbe = 129

    /// WPW-8: where the word a fix just wrote sits on screen. `wordStart` is its UTF-16 offset in the buffer (which ends at the
    /// caret, `bufferUTF16Count` long) and `newWord` the word itself. Nil whenever the app cannot say; never throws.
    ///
    /// The field range is worked out from the caret, and the caret is read a moment after the keys were posted: an app still taking
    /// them in (TextEdit, 2026-10-26: the boundary space not yet in) reports a caret one short, which put the line one character to
    /// the left, over the previous word's last letter. So the range is CHECKED: the field must hold exactly the new word there. While it
    /// does not (the app is catching up), it is asked again until the budget runs out; a field that never agrees, or cannot say, gets
    /// no line rather than a line in the wrong place.
    func wordBounds(pid: Int32, bufferUTF16Count: Int, wordStart: Int, newWord: String,
                    budget: TimeInterval = LuskoWriterDeadline.returnPath) -> CGRect? {
        guard let ax else { return nil }
        let newWordUTF16Count = newWord.utf16.count
        let deadline = ax.deadline(budget)
        var found: NSRange?
        while found == nil {
            guard case .ok(let snapshot) = ax.snapshot(pid: pid, budget: deadline.remaining, needCount: false),
                  let range = LuskoWriterStrikeLine.replacedWordFieldRange(caret: snapshot.selection.location, bufferUTF16Count: bufferUTF16Count,
                                                                           wordStart: wordStart, newWordUTF16Count: newWordUTF16Count) else { return nil }
            if ax.stringOfRange(pid: pid, range: range, budget: deadline.remaining) == newWord { found = range; break }
            guard !deadline.expired else { return nil }
            sleep(lagPoll)
            guard !deadline.expired else { return nil }
        }
        guard let range = found, let rect = ax.boundsOfRange(pid: pid, range: range, budget: budget) else { return nil }
        // A word that wraps across two lines has one tall rect: a line over it would sit between the lines. Only a rect taller than
        // 1.5 times its first character's is suspect, so the first character is asked about; such a word gets no line (design 1.6).
        if let first = ax.boundsOfRange(pid: pid, range: NSRange(location: range.location, length: 1), budget: budget),
           LuskoWriterStrikeLine.mayWrap(wordRect: rect, firstCharacterRect: first) { return nil }
        return rect
    }

    /// SENTENCE REVIEW red line: where a changed word sits on screen, by its ABSOLUTE place in the field (it does not depend on where the caret is
    /// now, which has moved on while the person kept typing). The field must hold exactly `text` at `range` (read back right now), and the
    /// rect must be sane and not a wrapped word's tall rect; anything else gets no line rather than a line in the wrong place.
    /// `allowUnread`: the app does not answer the text of a range (a rich editor in a Chromium app, which also does not match `AXValue`'s
    /// offsets by `AXStringForRange`), but the write has just read back through `AXValue`, so the range is known; only a DIFFERENT text
    /// refuses the line, and an unanswered question does not.
    func changedWordRect(pid: Int32, range: NSRange, text: String, budget: TimeInterval, allowUnread: Bool = false) -> CGRect? {
        guard let ax else { return nil }
        let deadline = ax.deadline(budget)
        guard let range = fieldRanges(pid: pid, [range], budget: deadline.remaining)[0] else { return nil }
        let read = ax.stringOfRange(pid: pid, range: range, budget: deadline.remaining)
        guard read == text || (allowUnread && read == nil),
              let rect = ax.boundsOfRange(pid: pid, range: range, budget: deadline.remaining),
              LuskoWriterStrikeLine.plausibleWordRect(rect, field: ax.fieldFrame(pid: pid, budget: deadline.remaining),
                                                      length: (text as NSString).length) else { return nil }
        if let first = ax.boundsOfRange(pid: pid, range: NSRange(location: range.location, length: 1), budget: deadline.remaining),
           LuskoWriterStrikeLine.mayWrap(wordRect: rect, firstCharacterRect: first) { return nil }
        return rect
    }

    /// The Chromium red line, measured while the caller holds input (see `LuskoWriterAX.validatedWordRects`).
    func validatedWordRects(pid: Int32, spans: [(range: NSRange, text: String)], selectToMeasure: Bool,
                            budget: TimeInterval = 0.6) -> (rects: [CGRect?], selectionRestored: Bool) {
        guard let ax else { return (spans.map { _ in nil }, true) }
        let ranges = fieldRanges(pid: pid, spans.map(\.range), budget: budget)
        let mapped = zip(ranges, spans).compactMap { pair in pair.0.map { (range: $0, text: pair.1.text) } }
        let got = ax.validatedWordRects(pid: pid, spans: mapped, selectToMeasure: selectToMeasure, budget: budget, wait: { [self] in nap(ax) })
        var rects = got.rects.makeIterator()
        return (ranges.map { $0 == nil ? nil : rects.next() ?? nil }, got.selectionRestored)
    }

    /// One look at the focused field for the session check (STEP 2): which element it is and the text before a collapsed caret. Nil when AX is
    /// absent, late or does not say; that is "no information", never a failure.
    struct FieldLook {
        var identity: LuskoWriterFieldIdentity
        var tail: String?
    }

    func observeField(pid: Int32, budget: TimeInterval = LuskoWriterDeadline.returnPath) -> FieldLook? {
        guard let ax, case .ok(let snapshot) = ax.snapshot(pid: pid, budget: budget, needCount: false) else { return nil }
        return FieldLook(identity: LuskoWriterFieldIdentity(pid: pid, element: LuskoWriterAXIdentity.of(snapshot.element), window: windowNumber(pid)),
                         tail: snapshot.selection.length == 0 ? snapshot.beforeCaret : nil)
    }

    /// WPW-8: the focused element's identity for the undo record; nil when AX is absent or cannot say.
    func focusedElementID(pid: Int32, budget: TimeInterval = LuskoWriterDeadline.returnPath) -> Int? {
        ax?.focusedElementID(pid: pid, budget: budget)
    }

    /// Marked text in the focused field (an input-method composition), nil when AX cannot say (§5.6).
    func isComposing(pid: Int32, budget: TimeInterval) -> Bool? { ax?.isComposing(pid: pid, budget: budget) }

    /// I-L: the focused element and its composing state in one pass, to be handed to `writeKeyPlan` / `axVerifiesBuffer`.
    func beginPass(pid: Int32, budget: TimeInterval) -> LuskoWriterAXPass? { ax?.beginPass(pid: pid, budget: budget) }

    /// Whether AX confirms that the field ends with `shadowText` (§4.1, §5.6): aligned, whatever the host did to its typography, and no more
    /// than the allowed keys behind. False when AX is absent, does not expose the field, times out, or disagrees. The Return planner asks it
    /// before it lets a mid-line word edit through.
    func axVerifiesBuffer(bundleID: String, pid: Int32, shadowText: String,
                          budget: TimeInterval = LuskoWriterDeadline.returnPath, pass: LuskoWriterAXPass? = nil) -> Bool {
        guard let ax, !shadowText.isEmpty else { return false }
        switch pass.map({ ax.snapshot(of: $0.element, budget: budget, needCount: false) }) ?? ax.snapshot(pid: pid, budget: budget, needCount: false) {
        case .timedOut, .unavailable:
            return false
        case .ok(let snapshot):
            if case .aligned = LuskoWriterAX.observe(shadowText: shadowText, regionStart: 0, snapshot: snapshot) { return true }
            return false
        }
    }

    /// WPW-7: replaces one word of the buffer when newer text was typed after it. Nothing is typed, so no backspace can reach the newer
    /// text. The field is re-read first (waiting until every key has landed: a key still in flight would land inside the selected word or
    /// before the caret that is put back), the word's field range comes from the OBSERVED field, the replacement is read back, and the
    /// caret is restored and read back. `fixedText` is the buffer afterwards.
    ///
    /// A host that changed the word on its own (autocorrect) is reported through `lastObservation` (`hostRewrote`) and nothing is written.
    /// Disagreement before the write counts against nobody; only a refused or unread-back write does (STEP 3, I6).
    func writeWordByRange(bundleID: String, pid: Int32, shadowText: String, wordRange: Range<Int>, replacement: String,
                          fixedText: String, budget: TimeInterval = LuskoWriterDeadline.manual) -> LuskoWriterWriteOutcome {
        guard let ax else { return .failed(.axWriteRejected) }
        lastMismatch = nil
        lastObservation = nil
        let deadline = ax.deadline(budget)
        let snapshot: LuskoWriterAXSnapshot
        let field: LuskoWriterAlignedField
        switch settle(ax: ax, deadline: deadline, pid: pid, bundleID: bundleID, pass: nil, shadowText: shadowText,
                      regionStart: wordRange.lowerBound, wordRange: wordRange, requireLineStart: false, needCount: true) {
        case .timedOut:
            return .abortedTimeout
        case .unavailable:
            return .failed(.axWriteRejected)
        case .refused(let why):
            note(why)
            return .abortedMismatch
        case .aligned(let found, let aligned):
            snapshot = found
            field = aligned
        }
        if ax.beforeAgreement(of: snapshot, budget: budget) == .disagrees { return .failed(.axWriteRejected) }
        // The word sits at the start of the observed region. Its length in the field is its length as typed unless the host folded it.
        let typedWord = String(decoding: Array(shadowText.utf16)[wordRange.lowerBound..<wordRange.upperBound], as: UTF16.self)
        let range = NSRange(location: field.start, length: wordRange.count)
        var replacement = replacement
        // When the host capitalised the word (the first word of a sentence), the replacement keeps that capital.
        if let fieldWord = ax.stringOfRange(pid: pid, range: range, budget: budget) {
            guard LuskoWriterAX.hostFolded(fieldWord) == LuskoWriterAX.hostFolded(typedWord) else {
                note(.foreign)
                return .abortedMismatch
            }
            if let first = fieldWord.first, first.isUppercase, let lead = replacement.first, lead.isLowercase,
               typedWord.first?.isLowercase == true {
                replacement = lead.uppercased() + replacement.dropFirst()
            }
        }
        // The shadow may have lost the symbol a token starts with: the field is asked what stands before the word.
        let prefix = String(decoding: Array((snapshot.beforeCaret ?? "").utf16).dropLast(max(0, snapshot.selection.location - field.start)),
                            as: UTF16.self)
        if LuskoWriterText.altersProtectedToken(prefix: prefix, old: typedWord, new: replacement) { return .abortedMismatch }
        // Where the caret belongs afterwards: the same distance from the end of the text as before the edit.
        let caretAfter = snapshot.selection.location + (replacement as NSString).length - range.length
        switch ax.replace(range: range, with: replacement, in: snapshot, budget: budget, restoreCaret: caretAfter, wait: { [self] in nap(ax) }) {
        case .verified:
            book.recordAXWrite(bundleID, works: true)
            book.recordSuccess(bundleID)
            // I5: the shadow holds the word as the host holds it now.
            let shadowUnits = Array(fixedText.utf16)
            let at = wordRange.lowerBound
            let corrected: String
            if replacement.utf16.count > 0, at + replacement.utf16.count <= shadowUnits.count {
                corrected = String(decoding: shadowUnits[0..<at], as: UTF16.self) + replacement
                    + String(decoding: shadowUnits[(at + replacement.utf16.count)...], as: UTF16.self)
            } else {
                corrected = fixedText
            }
            return .sent(shadowText: corrected, verifiedAgainstAX: true)
        case .rejected:
            book.recordAXWrite(bundleID, works: false)
            book.recordFailure(bundleID, .axWriteRejected)
            return .failed(.axWriteRejected)
        case .readbackMismatch:
            book.recordAXWrite(bundleID, works: false)
            book.recordFailure(bundleID, .axReadbackMismatch)
            return .failed(.axReadbackMismatch)
        case .timedOut:
            // The write may already have landed: reported, never retried (as `writeRange` does).
            book.recordFailure(bundleID, .axTimeout)
            return .abortedTimeout
        case .focusMoved, .restored:
            return .abortedMismatch
        }
    }

    /// Fixes text by AX range: no dependence on where the caret is. Learned per app (`axWrite`).
    func writeRange(bundleID: String, pid: Int32, range: NSRange, replacement: String,
                    budget: TimeInterval = LuskoWriterDeadline.manual) -> LuskoWriterWriteOutcome {
        guard let ax else { return .failed(.axWriteRejected) }
        switch ax.snapshot(pid: pid, budget: budget) {
        case .timedOut:
            book.recordFailure(bundleID, .axTimeout)
            return .abortedTimeout
        case .unavailable:
            book.recordAXRead(bundleID, works: false)
            return .failed(.axWriteRejected)
        case .ok(let snapshot):
            book.recordAXRead(bundleID, works: true)
            switch ax.replace(range: range, with: replacement, in: snapshot, budget: budget) {
            case .verified:
                book.recordAXWrite(bundleID, works: true)
                book.recordSuccess(bundleID)
                return .sent(shadowText: replacement, verifiedAgainstAX: true)
            case .rejected:
                book.recordAXWrite(bundleID, works: false)
                book.recordFailure(bundleID, .axWriteRejected)
                return .failed(.axWriteRejected)
            case .readbackMismatch:
                book.recordAXWrite(bundleID, works: false)
                book.recordFailure(bundleID, .axReadbackMismatch)
                return .failed(.axReadbackMismatch)
            case .timedOut:
                book.recordFailure(bundleID, .axTimeout)
                return .abortedTimeout
            case .focusMoved, .restored:
                return .abortedMismatch
            }
        }
    }
}

extension LuskoWriterAX {
    /// Where the caret's line is on screen (top-left origin), from the character before the caret, or the first character at a field's
    /// start. Nil when the app does not say or the rect cannot be a line of text. Used to place the Strike bubble when a fix has no rect.
    func caretLineRect(pid: Int32, budget: TimeInterval) -> CGRect? {
        guard case .ok(let snapshot) = self.snapshot(pid: pid, budget: budget, needCount: true) else { return nil }
        let at = snapshot.selection.location
        let range: NSRange
        if at > 0 { range = NSRange(location: at - 1, length: 1) }
        else if snapshot.characterCount > 0 || snapshot.countCut { range = NSRange(location: 0, length: 1) }
        else { return nil }
        guard let rect = boundsOfRange(pid: pid, range: range, budget: budget), LuskoWriterStrikeLine.sane(rect) else { return nil }
        return rect
    }
}
