// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The pure half of the app windows (IA track B): which window each app gets, its size and saved-frame
// name, how a frame is kept on a screen, which service (if any) a window starts and stops, and how every
// app item in the catalog opens. Foundation-only so the test binary drives the shipped tables;
// `Lusko/Bridge/LuskoAppWindow.swift` and `LuskoAppSurface.swift` carry them out.
//
// A WINDOW NEVER OWNS A SESSION. Closing or reopening an app window changes what is on screen and
// nothing else. Flash writes disks, so its write lives in `LuskoFlashLive`, whose lifetime is the app's.
// `serviceHooks` is the one place a window's begin/end can reach a service, and it hands out nothing to an
// id whose rule says the window does not own one. Every app today is such an id.

import Foundation

/// Which half of an app's page a view draws. The app's page splits into the app itself (which goes to its
/// window) and its real settings (which stay on the Settings page).
enum LuskoAppPart: Equatable {
    case whole, app, settings

    var showsApp: Bool { self != .settings }
    var showsSettings: Bool { self != .app }
}

struct LuskoAppWindowRule: Equatable {
    let id: String
    let title: String
    let defaultSize: CGSize
    let minimumSize: CGSize
    /// Saved-frame name. Stable per app, so size and position persist across launches.
    let frameName: String
    /// True when opening the window starts a service and closing it stops it. False for every app now.
    var ownsService = false
}

enum LuskoAppWindowRules {
    static func frameName(for id: String) -> String { "MixerApp.\(id)" }

    private static func rule(_ id: String, _ title: String, _ width: CGFloat, _ height: CGFloat,
                             minimum: CGSize) -> LuskoAppWindowRule {
        LuskoAppWindowRule(id: id, title: title, defaultSize: CGSize(width: width, height: height),
                           minimumSize: minimum, frameName: frameName(for: id))
    }

    /// Every app that gets a `LuskoAppWindow`. Filer, Strike, Scratchpad and the Clipboard panels keep
    /// the windows and frame names they already have, so they are not here.
    static let all: [LuskoAppWindowRule] = [
        rule("flash", "Flash", 940, 600, minimum: CGSize(width: 780, height: 520)),
        rule("renamer", "Renamer", 980, 620, minimum: CGSize(width: 760, height: 480)),
        rule("diskUsage", "Disk Usage", 1080, 680, minimum: CGSize(width: 720, height: 460)),
        rule("downloader", "Downloader", 580, 800, minimum: CGSize(width: 440, height: 480)),
        rule("player", "Player", 960, 600, minimum: CGSize(width: 320, height: 480)),  // the mini player below 520 pt
        rule("mediaTools", "Media tools", 760, 640, minimum: CGSize(width: 560, height: 460)),
        rule("editFile", "Edit File", 560, 460, minimum: CGSize(width: 440, height: 400)),
        rule("convert", "Converter", 700, 700, minimum: CGSize(width: 520, height: 520)),
        rule("jotCalc", "JotCalc", 1040, 700, minimum: CGSize(width: 560, height: 440)),
        rule("cleaner", "Cleaner", 1100, 780, minimum: CGSize(width: 900, height: 600)),
        rule("uninstaller", "Uninstaller", 640, 680, minimum: CGSize(width: 520, height: 460)),
        rule("homebrew", "Homebrew", 700, 680, minimum: CGSize(width: 560, height: 480)),
        rule("appUpdates", "App updates", 640, 640, minimum: CGSize(width: 520, height: 440)),
        rule("colorPicker", "Color picker", 520, 560, minimum: CGSize(width: 380, height: 420)),
    ]

    private static let byID: [String: LuskoAppWindowRule] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    static func rule(for id: String) -> LuskoAppWindowRule? { byID[id] }

    // MARK: Frames

    /// A frame no smaller than `minimum`, however it was asked for. A frame that grows keeps its top-left
    /// corner (AppKit frames grow upward from the origin).
    static func clamped(_ rect: CGRect, minimum: CGSize) -> CGRect {
        var rect = rect
        let height = max(rect.height, minimum.height)
        rect.origin.y -= height - rect.height
        rect.size.height = height
        rect.size.width = max(rect.width, minimum.width)
        return rect
    }

    /// Keeps a restored frame on a screen that still exists.
    static func fitted(_ frame: CGRect, into visible: CGRect) -> CGRect {
        var rect = frame
        rect.size.width = min(rect.width, visible.width)
        rect.size.height = min(rect.height, visible.height)
        rect.origin.x = min(max(rect.minX, visible.minX), visible.maxX - rect.width)
        rect.origin.y = min(max(rect.minY, visible.minY), visible.maxY - rect.height)
        return rect
    }

    // MARK: Services

    /// The begin/end a window may run. Both are dropped for an id whose window does not own a service.
    static func serviceHooks(for id: String, begin: (() -> Void)?, end: (() -> Void)?)
        -> (begin: (() -> Void)?, end: (() -> Void)?) {
        serviceHooks(for: rule(for: id), begin: begin, end: end)
    }

    static func serviceHooks(for rule: LuskoAppWindowRule?, begin: (() -> Void)?, end: (() -> Void)?)
        -> (begin: (() -> Void)?, end: (() -> Void)?) {
        guard rule?.ownsService == true else { return (nil, nil) }
        return (begin, end)
    }
}

/// An app window's open/close bookkeeping: the activation hold is taken once on open and given back once
/// on close, and the service hooks run on those same two edges and no others.
struct LuskoAppWindowLifecycle {
    private var hold = LuskoProcessesWindowHold()
    private let begin: (() -> Void)?
    private let end: (() -> Void)?

    init(id: String, begin: (() -> Void)? = nil, end: (() -> Void)? = nil) {
        let hooks = LuskoAppWindowRules.serviceHooks(for: id, begin: begin, end: end)
        self.begin = hooks.begin
        self.end = hooks.end
    }

    var isOpen: Bool { hold.holding }

    /// True when this call opened the window (the caller takes its activation hold).
    mutating func opened() -> Bool {
        guard hold.windowOpened() else { return false }
        begin?()
        return true
    }

    /// True when this call closed an open window (the caller gives its activation hold back).
    mutating func closed() -> Bool {
        guard hold.windowClosed() else { return false }
        end?()
        return true
    }
}

/// How each app item in the catalog opens. `LuskoAppWindows.registerAll` registers one handler per entry;
/// the test asserts every app in `LuskoNavCatalog` has one, so no app can be left that nothing opens.
enum LuskoAppOpenPlan {
    enum Kind: Equatable {
        /// A `LuskoAppWindow` with a rule in `LuskoAppWindowRules`.
        case ownWindow
        /// A window or panel the app already had; opening brings it forward.
        case existingWindow
        /// No window: starts an overlay, a picker or a capture.
        case action
    }

    static let kinds: [String: Kind] = [
        "flash": .ownWindow, "downloader": .ownWindow, "player": .ownWindow,
        "mediaTools": .ownWindow, "cleaner": .ownWindow, "uninstaller": .ownWindow, "homebrew": .ownWindow,
        "appUpdates": .ownWindow,
        "colorPicker": .ownWindow,
        "renamer": .ownWindow,
        "editFile": .ownWindow,
        "convert": .ownWindow,
        "jotCalc": .ownWindow,
        "diskUsage": .ownWindow,
        "folderRules": .existingWindow, "writer": .existingWindow, "scratchpad": .existingWindow,
        "clipboardOrganizer": .existingWindow, "clipboardHistory": .existingWindow,
        "measure": .action, "float": .action, "capturePlus": .action, "dictation": .action, "askAI": .action, "meetingNotes": .action,
    ]

    static func kind(for id: String) -> Kind? { kinds[id] }
}
