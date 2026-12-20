// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike plan item 11, the architect's Addendum 2026-10-26 PM and the maintainer's decisions of 2026-10-27 ("accessibility can be turned on for this
// app", the VoiceOver flag included, per app, reverted on exit; the red line must work in Brave): the per-app "Chromium accessibility" for
// Chromium browsers and Electron apps. PURE and TEST-LINKED; the live side is `Live/LuskoWriterAXOptInController`.
//
// THE NAMED SITE. Strike's AX guard (`LuskoWriterAXPolicy.forbiddenPrefixes`) refuses every role and accessibility-mode attribute, so a
// field read can never switch a renderer into accessibility mode by accident. This file is the one place that names the attribute Strike
// SETS (`attribute`) and the role it READS to wake the tree (`wakeAttribute`); only the opt-in controller uses them, on an app's own
// application element. (`AXManualAccessibility`, the Electron switch, is not used: Brave 154 answers -25205 to it and it wakes nothing.)
//
// MEASURED (2026-10-27, Brave 154 copy, own profile, local page; the Strike design notes): the role read
// builds the text tree (text, selection) but not word geometry; every AXBoundsForRange is a zero-size placeholder. Setting
// `AXEnhancedUserInterface` = true on the application element answers -25208 yet works: word rects become correct 1.4-4.4 s later and stay
// until the browser quits; reading it back then gives 1. Turning it off on blur would tear the geometry down and cost those seconds again on
// return, so it STAYS on while Strike is on and the app runs, and is reverted only when Strike is turned off or quits, the app is excluded or
// its toggle is switched off, and (via the flag file) after a crash. Never on Agent Brave; never claimed when the app already had it on
// (VoiceOver, another assistive app): Strike reverts only what it set.

import Foundation

enum LuskoWriterAXOptIn {
    /// The one name of the attribute Strike sets. Nothing else in Writer's sources sets an accessibility-mode attribute (a test scans for that).
    static let attribute = "AXEnhancedUserInterface"

    /// THE WAKE: a READ, not a flag. Measured 2026-10-27 on a Brave 154 copy (own profile, local page, no attribute ever set): until some
    /// client reads the role of the browser's APPLICATION element, the web content has no accessibility tree (focused element: none; window
    /// tree 62 nodes; reading the focused element, the window's children or a hit test does not build it). One read of this attribute on the
    /// application element builds it at once (focused element: the textarea, its value and selection readable; window tree 69 nodes) while
    /// `AXEnhancedUserInterface` still reads 0 and nothing is set. Brave keeps the tree for that process's life (the cost the role ban, issue
    /// #953, exists to avoid; measured with the tree on: typing latency unchanged, +14-21 MB). So it is read once per pid, on the frontmost
    /// Chromium/Electron app's own application element, only while Strike is on for it, never on Agent Brave, and never when the person
    /// switched "Enable accessibility in this app" off. Field reads still never ask a role (`LuskoWriterAXPolicy.forbiddenPrefixes`).
    static let wakeAttribute = "AXRole"

    /// The pid to wake now, if any: `keyWritten` is "the app is a Chromium browser or an Electron app" (the writer's key route).
    static func wake(front: Frontmost?, strikeOn: Bool, optIns: [String: Bool], keyWritten: Bool, woken: Set<Int32>) -> Int32? {
        guard let front, strikeOn, keyWritten, !front.excluded, !woken.contains(front.pid), optIns[front.bundleID] != false,
              !isAgentBrave(executablePath: front.executablePath, bundleID: front.bundleID) else { return nil }
        return front.pid
    }

    /// Chromium-based browsers (their PWA windows belong to the browser process or a shim carrying `.app.` in the bundle id).
    /// Matched by bundle-id prefix; an Electron app is offered once the person has switched it on.
    static let chromiumPrefixes = ["com.brave.Browser", "com.google.Chrome", "org.chromium.Chromium", "com.microsoft.edgemac",
                                   "com.operasoftware.Opera", "com.vivaldi.Vivaldi", "company.thebrowser.Browser"]

    static func isChromiumBrowser(_ bundleID: String) -> Bool { chromiumPrefixes.contains { bundleID.hasPrefix($0) } }

    /// Native apps that render their UI in a WebView2 / Chromium view without bundling the Electron framework, so `isElectron` cannot see
    /// them. Matched by prefix: new Teams (`com.microsoft.teams2`) and classic Teams (`com.microsoft.teams`).
    static let webViewHostPrefixes = ["com.microsoft.teams"]

    /// A Chromium browser, or a WebView2 host: the apps whose accessibility tree is woken and whose spans are written with keys.
    static func isChromiumFamilyBundle(_ bundleID: String) -> Bool {
        isChromiumBrowser(bundleID) || webViewHostPrefixes.contains { bundleID.hasPrefix($0) }
    }

    /// Never: a Brave copy used for browser automation. It is told apart by its executable path (its bundle ID is the normal Brave one).
    static func isAgentBrave(executablePath: String?, bundleID: String) -> Bool {
        guard let executablePath else { return false }
        return executablePath.contains("/agent-brave.app/") || executablePath.contains("/.claude/agent-brave")
    }

    /// A Chromium PWA shim: `com.brave.Browser.app.<id>` and its relatives.
    static func isBrowserAppShim(_ bundleID: String) -> Bool { isChromiumBrowser(bundleID) && bundleID.contains(".app.") }

    /// The per-app "Chromium accessibility" toggle: ON unless the person switched it off (Brave, Chrome, Edge, Arc, PWAs, Electron apps).
    static func isOn(bundleID: String, optIns: [String: Bool]) -> Bool { optIns[bundleID] ?? true }

    struct Frontmost: Equatable {
        var pid: Int32
        var bundleID: String
        var appName: String?
        var executablePath: String?
        /// The person's rule for the app is "off" (excluded).
        var excluded: Bool
    }

    struct Plan: Equatable {
        /// Pids to set back to false (Strike set them, and they must not stay on).
        var revert: [Int32]
        /// A pid to switch on, if any.
        var enable: Int32?
    }

    /// What to do when the frontmost app changed or a setting did. `flagged`: pid -> bundle id of every RUNNING app Strike switched on
    /// (the controller drops pids that have quit). `frontIsChromiumFamily`: the frontmost app is a Chromium browser or an Electron app.
    /// `excluded`: bundle ids whose rule is Off. An app stays on when it is no longer frontmost.
    static func plan(front: Frontmost?, frontIsChromiumFamily: Bool, strikeOn: Bool, optIns: [String: Bool], excluded: Set<String>,
                     unsupported: Set<String>, flagged: [Int32: String]) -> Plan {
        let revert = flagged.filter { !strikeOn || excluded.contains($0.value) || !isOn(bundleID: $0.value, optIns: optIns) }.keys.sorted()
        var enable: Int32?
        if let front, strikeOn, frontIsChromiumFamily, !front.excluded, !excluded.contains(front.bundleID),
           !isAgentBrave(executablePath: front.executablePath, bundleID: front.bundleID), !unsupported.contains(front.bundleID),
           isOn(bundleID: front.bundleID, optIns: optIns), flagged[front.pid] == nil {
            enable = front.pid
        }
        return Plan(revert: revert, enable: enable)
    }

    /// The result of a set. Chromium answers -25208 (not implemented) to the set and applies it anyway, so that counts as accepted; the
    /// geometry check decides later whether it took. -25205 (the attribute is unsupported) is remembered and not retried this run.
    enum SetOutcome: Equatable { case accepted, unsupported, failed }

    static func outcome(forAXError code: Int32) -> SetOutcome {
        switch code {
        case 0, -25208: return .accepted
        case -25205, -25206: return .unsupported
        default: return .failed
        }
    }

    // MARK: the crash flag file (pids Strike set to true; reverted on the next launch)

    static func encodeFlags(_ pids: Set<Int32>) -> Data { (try? JSONEncoder().encode(pids.sorted())) ?? Data("[]".utf8) }
    static func decodeFlags(_ data: Data?) -> [Int32] { data.flatMap { try? JSONDecoder().decode([Int32].self, from: $0) } ?? [] }
}

/// How a span is written. `.ax`: the AX selected-text write. `.keys`: select the span by AX, TYPE the replacement (Chromium and Electron
/// composers: an AX text write is an editing command the editor may reconcile, revert or duplicate, so an app earns AX writes only by a
/// read-back that passes). `.paste`: select the span by AX, PROVE the selection and the focus, PASTE the replacement with the clipboard saved
/// whole and put back (B2: Safari, Messages, Word and the like, which read but ignore the AX write).
enum LuskoWriterWriteRoute: Equatable {
    case ax
    case keys
    case paste

    /// Apps whose AX text write is known to land in the wrong place (Gecko: Firefox and its relatives), so the paste is the first attempt
    /// there and the AX write is never tried. (Idea from Meboki's notes; nothing of its code.)
    static let pastesFirstPrefixes = ["org.mozilla."]

    static func pastesFirst(_ bundleID: String) -> Bool { pastesFirstPrefixes.contains { bundleID.hasPrefix($0) } }

    /// An app whose AX write the book has learned is bad (axWrite == .no), or that pastes first, is written by paste, so each automatic fix
    /// doesn't fail again and trip the Manual downgrade; a paste that read back wrong (pasteWrite == .no) falls back to typed keys. A
    /// Chromium-family app keeps its own route (typed keys, or paste by the measured setting) until it earns AX writes.
    static func route(chromiumOptedIn: Bool, axWriteEarned: Bool, axWriteKnownBad: Bool = false,
                      pasteWrite: LuskoWriterTriState = .unknown, pastesFirst: Bool = false) -> LuskoWriterWriteRoute {
        if axWriteEarned { return .ax }
        if chromiumOptedIn { return .keys }
        if axWriteKnownBad || pastesFirst || pasteWrite == .yes { return pasteWrite == .no ? .keys : .paste }
        return .ax
    }
}
