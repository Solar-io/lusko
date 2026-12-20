// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-J, slice M5: background mode and restoring the previous session
// (docs/lusko/MEASURE.md §2 rows 17 and 18).
// TEST-LINKED: Foundation and CoreGraphics only. Every decision `Live/` executes lives
// here: what the hotkey does in each state, what is saved or forgotten when a session
// ends, whether a saved session still fits the displays, and the bounded, validated file.
//
// What is saved is GEOMETRY ONLY: pixel rectangles, guide positions and the end points of
// hover runs, per display, plus the display layout they were made on. Never a picture.

import CoreGraphics
import Foundation

// MARK: Lifecycle

enum LuskoMeasureLifecycle {
    /// Where Measure is: nothing open, the interactive overlay, or the click-through
    /// overlay that keeps held marks on screen.
    enum State: Equatable { case idle, interactive, background }

    enum HotkeyAction: Equatable {
        /// Photograph the screen and open the interactive overlay.
        case open
        /// Leave the interactive overlay.
        case close
        /// Bring the background marks back to the interactive overlay.
        case resume
    }

    /// What the shortcut (or "Measure now") does in each state.
    static func hotkey(in state: State) -> HotkeyAction {
        switch state {
        case .idle: return .open
        case .interactive: return .close
        case .background: return .resume
        }
    }

    /// What the B key does: the held marks (and an area left on screen) move to the
    /// background, or there is nothing to keep, or the feature is switched off.
    enum BackgroundDecision: Equatable { case enter, switchedOff, nothingToKeep }

    static func backgroundDecision(enabled: Bool, heldCount: Int, areaOnScreen: Bool) -> BackgroundDecision {
        guard enabled else { return .switchedOff }
        return heldCount > 0 || areaOnScreen ? .enter : .nothingToKeep
    }
}

// MARK: What a closing session does with its marks

enum LuskoMeasurePersistAction: Equatable { case save, clear }

enum LuskoMeasureRestore {
    /// With the setting on, a session that ends holding marks is saved; one that ends
    /// with none (or with the setting off) forgets, so "the previous session" is always
    /// the last one and a turned-off setting leaves nothing behind.
    static func persistAction(restoreEnabled: Bool, markCount: Int) -> LuskoMeasurePersistAction {
        restoreEnabled && markCount > 0 ? .save : .clear
    }

    enum Source: Equatable { case none, background, restored }

    /// The marks a new interactive session starts with. Marks kept in the background win
    /// (the hotkey brings them back); otherwise, with the setting on, the saved session.
    /// Either way they come back only when the display layout is the one they were made on.
    static func startMarks(background: (displays: [LuskoMeasureDisplay], marks: [LuskoMeasureMark])?,
                           saved: LuskoMeasureSnapshot?, restoreEnabled: Bool,
                           current: [LuskoMeasureDisplay]) -> (marks: [LuskoMeasureMark], source: Source) {
        if let background {
            let fits = sameLayout(background.displays, current)
            return fits ? (background.marks, .background) : ([], .none)
        }
        if restoreEnabled, let saved, saved.fits(current) {
            let marks = saved.marks()
            return marks.isEmpty ? ([], .none) : (marks, .restored)
        }
        return ([], .none)
    }

    /// Two layouts are the same when every display has the same id, frame, scale and
    /// capture size, and there are no others.
    static func sameLayout(_ a: [LuskoMeasureDisplay], _ b: [LuskoMeasureDisplay]) -> Bool {
        guard a.count == b.count else { return false }
        for display in a {
            guard let other = b.first(where: { $0.id == display.id }),
                  abs(other.frame.minX - display.frame.minX) < 0.5,
                  abs(other.frame.minY - display.frame.minY) < 0.5,
                  abs(other.frame.width - display.frame.width) < 0.5,
                  abs(other.frame.height - display.frame.height) < 0.5,
                  abs(other.scale - display.scale) < 0.01,
                  other.pixelWidth == display.pixelWidth, other.pixelHeight == display.pixelHeight
            else { return false }
        }
        return true
    }
}

// MARK: The saved session

struct LuskoMeasureSnapshot: Codable, Equatable {
    static let currentVersion = 1
    /// More than this many marks is never written or read (the same cap as the held set).
    static let maxMarks = LuskoMeasureHeldSet.capacity
    /// A file bigger than this is not read: 200 marks are a few tens of kilobytes.
    static let maxBytes = 262_144
    /// No coordinate in a saved session is larger than this (a 16K display is 15,360 px wide).
    static let maxCoordinate = 65_536

    struct Display: Codable, Equatable {
        var id: UInt32
        var x: Double, y: Double, width: Double, height: Double
        var scale: Double
        var pixelWidth: Int, pixelHeight: Int
    }

    struct Run: Codable, Equatable {
        var originX: Int, originY: Int
        var leftStop: Int, rightStop: Int, upStop: Int, downStop: Int
        var leftEdge: Bool, rightEdge: Bool, upEdge: Bool, downEdge: Bool
    }

    struct Mark: Codable, Equatable {
        enum Kind: String, Codable { case area, object, guide, run }
        var displayID: UInt32
        var kind: Kind
        /// area and object.
        var rect: [Int]?
        /// guide: "vertical" or "horizontal", and the pixel column or row.
        var axis: String?
        var position: Int?
        var run: Run?
    }

    var version: Int
    var savedAt: Double
    var displays: [Display]
    var items: [Mark]

    // MARK: Making one

    /// The newest `maxMarks` marks, on the display layout they were made on.
    static func make(displays: [LuskoMeasureDisplay], marks: [LuskoMeasureMark], savedAt: Double) -> LuskoMeasureSnapshot {
        let kept = marks.suffix(maxMarks)
        return LuskoMeasureSnapshot(
            version: currentVersion, savedAt: savedAt,
            displays: displays.map {
                Display(id: $0.id, x: Double($0.frame.minX), y: Double($0.frame.minY),
                        width: Double($0.frame.width), height: Double($0.frame.height),
                        scale: $0.scale, pixelWidth: $0.pixelWidth, pixelHeight: $0.pixelHeight)
            },
            items: kept.map(Self.record))
    }

    private static func record(_ mark: LuskoMeasureMark) -> Mark {
        switch mark.kind {
        case .area(let r):
            return Mark(displayID: mark.displayID, kind: .area, rect: [r.x, r.y, r.width, r.height])
        case .object(let r):
            return Mark(displayID: mark.displayID, kind: .object, rect: [r.x, r.y, r.width, r.height])
        case .guide(let g):
            return Mark(displayID: mark.displayID, kind: .guide,
                        axis: g.axis == .vertical ? "vertical" : "horizontal", position: g.position)
        case .run(let m):
            return Mark(displayID: mark.displayID, kind: .run, run: Run(
                originX: m.originX, originY: m.originY,
                leftStop: m.left.stop, rightStop: m.right.stop, upStop: m.up.stop, downStop: m.down.stop,
                leftEdge: m.left.hitImageEdge, rightEdge: m.right.hitImageEdge,
                upEdge: m.up.hitImageEdge, downEdge: m.down.hitImageEdge))
        }
    }

    // MARK: Using one

    /// The saved display layout as the live type.
    var layout: [LuskoMeasureDisplay] {
        displays.map {
            LuskoMeasureDisplay(id: $0.id, frame: CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height),
                                scale: $0.scale, pixelWidth: $0.pixelWidth, pixelHeight: $0.pixelHeight)
        }
    }

    /// True when `current` is exactly the layout this session was saved on.
    func fits(_ current: [LuskoMeasureDisplay]) -> Bool {
        LuskoMeasureRestore.sameLayout(layout, current)
    }

    /// The marks, in the order they were held. Anything that does not make sense is skipped.
    func marks() -> [LuskoMeasureMark] {
        items.compactMap { item in
            guard let d = displays.first(where: { $0.id == item.displayID }) else { return nil }
            switch item.kind {
            case .area, .object:
                guard let r = item.rect, r.count == 4,
                      Self.inside(x: r[0], y: r[1], width: r[2], height: r[3], of: d) else { return nil }
                let rect = LuskoPixelRect(x: r[0], y: r[1], width: r[2], height: r[3])
                return LuskoMeasureMark(displayID: item.displayID, kind: item.kind == .area ? .area(rect) : .object(rect))
            case .guide:
                guard let position = item.position, let axis = item.axis,
                      axis == "vertical" || axis == "horizontal",
                      position >= 0, position < (axis == "vertical" ? d.pixelWidth : d.pixelHeight) else { return nil }
                return LuskoMeasureMark(displayID: item.displayID,
                                        kind: .guide(LuskoGuide(axis: axis == "vertical" ? .vertical : .horizontal,
                                                                position: position)))
            case .run:
                guard let r = item.run,
                      r.leftStop >= 0, r.leftStop <= r.originX, r.originX <= r.rightStop, r.rightStop < d.pixelWidth,
                      r.upStop >= 0, r.upStop <= r.originY, r.originY <= r.downStop, r.downStop < d.pixelHeight
                else { return nil }
                let measurement = LuskoRulerMeasurement(
                    originX: r.originX, originY: r.originY,
                    left: LuskoRulerRay(direction: .left, stop: r.leftStop, steps: r.originX - r.leftStop, hitImageEdge: r.leftEdge),
                    right: LuskoRulerRay(direction: .right, stop: r.rightStop, steps: r.rightStop - r.originX, hitImageEdge: r.rightEdge),
                    up: LuskoRulerRay(direction: .up, stop: r.upStop, steps: r.originY - r.upStop, hitImageEdge: r.upEdge),
                    down: LuskoRulerRay(direction: .down, stop: r.downStop, steps: r.downStop - r.originY, hitImageEdge: r.downEdge))
                return LuskoMeasureMark(displayID: item.displayID, kind: .run(measurement))
            }
        }
    }

    private static func inside(x: Int, y: Int, width: Int, height: Int, of d: Display) -> Bool {
        x >= 0 && y >= 0 && width > 0 && height > 0 && x + width <= d.pixelWidth && y + height <= d.pixelHeight
    }

    // MARK: Bytes

    func encoded() -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self), data.count <= Self.maxBytes else { return nil }
        return data
    }

    /// nil for anything too big, not JSON, from another version, over the mark cap, or
    /// with a display that makes no sense.
    static func decode(_ data: Data) -> LuskoMeasureSnapshot? {
        guard data.count <= maxBytes,
              let snapshot = try? JSONDecoder().decode(LuskoMeasureSnapshot.self, from: data),
              snapshot.version == currentVersion,
              snapshot.items.count <= maxMarks,
              !snapshot.displays.isEmpty, snapshot.displays.count <= 16,
              snapshot.displays.allSatisfy({
                  $0.pixelWidth > 0 && $0.pixelHeight > 0
                      && $0.pixelWidth <= maxCoordinate && $0.pixelHeight <= maxCoordinate
                      && $0.scale > 0 && $0.scale.isFinite
                      && $0.width > 0 && $0.height > 0
                      && $0.x.isFinite && $0.y.isFinite && $0.width.isFinite && $0.height.isFinite
              })
        else { return nil }
        return snapshot
    }
}

// MARK: The file

/// One small JSON file under Application Support. Written atomically, readable only by
/// the user, refused when it is oversized or garbled, removed when a session ends empty.
enum LuskoMeasureRestoreStore {
    static func defaultURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Lusko/Measure/last-session.json")
    }

    @discardableResult
    static func save(_ snapshot: LuskoMeasureSnapshot, to url: URL = defaultURL()) -> Bool {
        guard let data = snapshot.encoded() else { return false }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch {
            return false
        }
    }

    /// The saved session, or nil when there is none or it cannot be trusted. The size is
    /// checked BEFORE the file is read.
    static func load(from url: URL = defaultURL()) -> LuskoMeasureSnapshot? {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int,
              size <= LuskoMeasureSnapshot.maxBytes,
              let data = try? Data(contentsOf: url) else { return nil }
        return LuskoMeasureSnapshot.decode(data)
    }

    static func clear(at url: URL = defaultURL()) {
        try? FileManager.default.removeItem(at: url)
    }

    /// Applies what a closing session decided: save its marks or forget.
    static func apply(_ action: LuskoMeasurePersistAction, displays: [LuskoMeasureDisplay],
                      marks: [LuskoMeasureMark], now: Date = Date(), at url: URL = defaultURL()) {
        switch action {
        case .save:
            let snapshot = LuskoMeasureSnapshot.make(displays: displays, marks: marks, savedAt: now.timeIntervalSince1970)
            if !save(snapshot, to: url) { clear(at: url) }
        case .clear:
            clear(at: url)
        }
    }
}
