// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

extension MenuBarIndicatorReading {
    var styleDefaultsKey: String {
        switch self {
        case .cpu: return DefaultsKey.menuBarStyleCPU
        case .gpu: return DefaultsKey.menuBarStyleGPU
        case .memory: return DefaultsKey.menuBarStyleMemory
        case .diskUsage: return DefaultsKey.menuBarStyleDiskUsage
        case .diskActivity: return DefaultsKey.menuBarStyleDiskActivity
        case .network: return DefaultsKey.menuBarStyleNetwork
        }
    }

    /// The key that pins this reading to the menu bar.
    var pinnedDefaultsKey: String {
        switch self {
        case .cpu: return DefaultsKey.menuBarCPU
        case .gpu: return DefaultsKey.menuBarGPU
        case .memory: return DefaultsKey.menuBarMemory
        case .diskUsage: return DefaultsKey.menuBarDiskUsage
        case .diskActivity: return DefaultsKey.menuBarDiskActivity
        case .network: return DefaultsKey.menuBarNetwork
        }
    }
}

/// Reads the per-reading styles and the shared indicator color from
/// preferences, sanitized, for the renderer, Settings and the monitor.
enum MenuBarIndicatorSupport {
    static func style(for reading: MenuBarIndicatorReading,
                      in defaults: UserDefaults = .standard) -> MenuBarIndicatorStyle {
        let raw = defaults.string(forKey: reading.styleDefaultsKey) ?? ""
        return MenuBarIndicatorStyle(rawValue: Defaults.sanitizedMenuBarIndicatorStyle(raw, reading: reading))
            ?? .automatic
    }

    static func color(in defaults: UserDefaults = .standard) -> MenuBarIndicatorColor {
        let raw = defaults.string(forKey: DefaultsKey.menuBarIndicatorColor) ?? ""
        return MenuBarIndicatorColor(rawValue: Defaults.sanitizedMenuBarIndicatorColor(raw)) ?? .defaultValue
    }

    /// The Bars threshold colors and limits, as By load uses them.
    static func loadPalette(in defaults: UserDefaults = .standard) -> MenuBarLoadPalette {
        let thresholds = MenuBarUsageBarSupport.thresholds(
            medium: defaults.integer(forKey: DefaultsKey.menuBarUsageBarMediumThreshold),
            high: defaults.integer(forKey: DefaultsKey.menuBarUsageBarHighThreshold))
        return MenuBarLoadPalette(normal: MenuBarUsageBarSupport.currentColorHex(for: .normal, defaults: defaults),
                                  elevated: MenuBarUsageBarSupport.currentColorHex(for: .elevated, defaults: defaults),
                                  critical: MenuBarUsageBarSupport.currentColorHex(for: .critical, defaults: defaults),
                                  mediumPercent: thresholds.medium,
                                  highPercent: thresholds.high)
    }

    static func context(in defaults: UserDefaults = .standard) -> MenuBarIndicatorContext {
        MenuBarIndicatorContext(color: color(in: defaults),
                                load: loadPalette(in: defaults),
                                showsLabels: defaults.object(forKey: DefaultsKey.menuBarIndicatorLabels) == nil
                                    || defaults.bool(forKey: DefaultsKey.menuBarIndicatorLabels))
    }

    /// What a reading's style draws once Default has followed the shared
    /// Values/Bars choice.
    static func resolved(_ style: MenuBarIndicatorStyle, usesBars: Bool) -> MenuBarIndicatorStyle {
        style == .automatic ? (usesBars ? .bar : .value) : style
    }

    /// The fill of a classic Bars gauge under the shared color. By load is
    /// exactly what Bars always drew.
    static func barTint(for fraction: Double, in defaults: UserDefaults = .standard) -> MenuBarIndicatorTint {
        MenuBarIndicatorModel.fillTint(color(in: defaults), fraction: fraction, load: loadPalette(in: defaults))
    }

    /// Pinned readings whose style graphs history. The monitor keeps
    /// publishing their history while the panel is closed, which it otherwise
    /// skips because nothing would draw it.
    static func historyReadings(in defaults: UserDefaults = .standard) -> Set<MenuBarIndicatorReading> {
        Set(MenuBarIndicatorReading.allCases.filter {
            defaults.bool(forKey: $0.pinnedDefaultsKey) && style(for: $0, in: defaults).drawsHistory
        })
    }
}
