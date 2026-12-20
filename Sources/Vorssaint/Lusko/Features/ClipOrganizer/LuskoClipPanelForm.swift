// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R4 and R15 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.2). The pure half of the panel form: which backdrop it gets, and where its frame is remembered.
// TEST-LINKED; the borderless panel is `Live/LuskoClipPanel.swift` and the material is `Surface/LuskoClipBackdrop.swift`.
//
//   * `mixer.clip.panelFrames` is a JSON map of frames, one per display, clamped to that display's visible frame minus 32.
//   * WHAT THE THREE-PANE WINDOW LEFT BEHIND IS NEVER READ AND IS REMOVED ON FIRST RUN (`legacyKeys`). `saveSize()` ran on every hide, so everyone who ever opened that window has
//     960x620 or their own size stored in `mixer.clip.windowSize`, and reading it would put a shipped user in Tab view with seven columns at 960.

import Foundation

/// What the panel is drawn on. S12: dark frosted in both system appearances; solid is the fallback case of the same view.
enum LuskoClipBackdropKind: Equatable, Sendable {
    case solid
    case frosted

    /// Reduce Transparency is always solid, whatever was asked for.
    static func resolve(frostedWanted: Bool, reduceTransparency: Bool) -> LuskoClipBackdropKind {
        frostedWanted && !reduceTransparency ? .frosted : .solid
    }
}

enum LuskoClipPanelFrames {
    static let key = "mixer.clip.panelFrames"
    /// What the three-pane window kept until R15: its size, the switch between it and the panel, and whether its preview pane was open. Named here only to be removed.
    static let legacyKeys = ["mixer.clip.windowSize", "mixer.clip.panelForm", "mixer.clip.previewOpen"]
    /// A frame's key in the map. The suffix is what R4 wrote, so a frame a person already has is kept.
    private static let frameSuffix = "columns"
    static let minimumSize = CGSize(width: 240, height: 320)
    /// Seven columns at 150 and the History column, and the height of the S20 recommendation.
    static let defaultSize = CGSize(width: 1320, height: 600)
    /// The panel never touches the visible frame's edge by less than this on any side, and is never larger than the frame minus twice it.
    static let margin: CGFloat = 16

    /// Removes what that window left. Run before any frame is read.
    static func dropLegacyKeys(_ defaults: UserDefaults = .standard) {
        for key in legacyKeys { defaults.removeObject(forKey: key) }
    }

    static func displayKey(_ display: UInt32) -> String { "\(display).\(frameSuffix)" }

    /// The frame to open with: the one remembered for this display, else the default size placed above the middle of the display, as upstream places its own. Always
    /// inside `visible`.
    static func frame(display: UInt32, visible: CGRect, defaults: UserDefaults = .standard) -> CGRect {
        dropLegacyKeys(defaults)
        if let remembered = load(defaults)[displayKey(display)] {
            return clamp(remembered, to: visible)
        }
        let size = fit(defaultSize, in: visible)
        let origin = CGPoint(x: visible.midX - size.width / 2, y: max(visible.minY + margin, visible.midY - size.height / 2 + 40))
        return clamp(CGRect(origin: origin, size: size), to: visible)
    }

    static func remember(_ frame: CGRect, display: UInt32, defaults: UserDefaults = .standard) {
        guard frame.width >= minimumSize.width, frame.height >= minimumSize.height else { return }
        var all = load(defaults)
        all[displayKey(display)] = frame
        let encoded = all.mapValues { [Double($0.minX), Double($0.minY), Double($0.width), Double($0.height)] }
        guard let data = try? JSONEncoder().encode(encoded), let text = String(data: data, encoding: .utf8) else { return }
        defaults.set(text, forKey: key)
    }

    static func load(_ defaults: UserDefaults = .standard) -> [String: CGRect] {
        guard let text = defaults.string(forKey: key), let data = text.data(using: .utf8),
              let raw = try? JSONDecoder().decode([String: [Double]].self, from: data) else { return [:] }
        // That window's frames sat in the same map under `.library`: they are not read, and the next write lets them go.
        return raw.filter { $0.key.hasSuffix(".\(frameSuffix)") }.compactMapValues { $0.count == 4 ? CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) : nil }
    }

    static func fit(_ size: CGSize, in visible: CGRect) -> CGSize {
        let floor = minimumSize
        let ceiling = CGSize(width: max(visible.width - 2 * margin, 1), height: max(visible.height - 2 * margin, 1))
        return CGSize(width: min(max(size.width, floor.width), max(ceiling.width, floor.width)),
                      height: min(max(size.height, floor.height), max(ceiling.height, floor.height)))
    }

    /// The frame, no larger than the visible frame minus 32 and moved to lie inside it.
    static func clamp(_ frame: CGRect, to visible: CGRect) -> CGRect {
        let size = fit(frame.size, in: visible)
        let x = min(max(frame.minX, visible.minX + margin), visible.maxX - margin - size.width)
        let y = min(max(frame.minY, visible.minY + margin), visible.maxY - margin - size.height)
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }
}
