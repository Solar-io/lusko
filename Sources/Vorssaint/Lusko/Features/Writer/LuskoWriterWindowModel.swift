// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The Strike window (docs/lusko/WPW-WRITER.md §8). PURE and TEST-LINKED: Foundation only. What the Apps page and the Language Model page
// say and offer, decided from plain inputs so the SwiftUI views only draw it:
//
//   * `LuskoWriterAppsEntry` / `LuskoWriterAppsModel`: one row of the Apps table and its inspector, built on `LuskoWriterAppRules.rows`.
//     App names come in through a closure, because the installed-app lookup is app-only.
//   * `LuskoWriterModelCard` / `LuskoWriterModelStatus`: one card per language model, and the one-line state on the Overview.

import Foundation

// MARK: - the Apps table

struct LuskoWriterAppsEntry: Identifiable, Equatable {
    /// What stands in the Mode column.
    enum ModeControl: Equatable {
        /// A password manager: a lock and "Always off", nothing to change.
        case locked
        /// Strike switched the app to Manual on its own: the word, and Reset in the inspector.
        case switchedManual
        case picker([LuskoWriterMode])
    }

    var pattern: String
    var name: String
    var mode: LuskoWriterMode
    var origin: LuskoWriterAppRules.Row.Origin
    var badge: LuskoWriterCapabilityBadge?
    /// "Manual (auto-switched): ..." when Strike switched the app.
    var autoSwitchReason: String?
    /// A browser or Electron app, whose accessibility mode Strike can turn on.
    var chromium: Bool

    var id: String { pattern }
    /// `com.jetbrains.*`: stands for many apps, so nothing is known about one.
    var isPattern: Bool { pattern.hasSuffix("*") }
    var isLocked: Bool { origin == .locked }
    var isAutoSwitched: Bool { autoSwitchReason != nil }

    /// The modes the menu of an auto-switched row offers beside Reset: the ones this app may have.
    var switchedModes: [LuskoWriterMode] { LuskoWriterAppRules.allowedModes(forPattern: pattern) }

    var modeControl: ModeControl {
        if isLocked { return .locked }
        if isAutoSwitched { return .switchedManual }
        return .picker(LuskoWriterAppRules.allowedModes(forPattern: pattern))
    }

    var originText: String {
        if isAutoSwitched { return LuskoWriterStrings.appsAutoSwitchedLabel }
        switch origin {
        case .locked: return LuskoWriterStrings.appsLocked
        case .shipped: return LuskoWriterStrings.appsShipped
        case .shippedChanged: return LuskoWriterStrings.appsChanged
        case .custom: return LuskoWriterStrings.appsCustom
        case .autoSwitched: return LuskoWriterStrings.appsAutoSwitchedLabel
        case .installed: return LuskoWriterStrings.appsInstalled
        }
    }

    /// A profile is per app, so a prefix rule has none; a password manager never gets a rewrite.
    var canChooseProfile: Bool { !isLocked && !isPattern }
    /// The table's Profile column stays empty while the app is off: there is nothing for a profile to do.
    var showsProfileInTable: Bool { canChooseProfile && mode != .off }
    var canExclude: Bool { !isLocked && !isPattern && !isAutoSwitched && mode != .off }
    var canReset: Bool { origin == .shippedChanged }
    var canRemove: Bool { origin == .custom }
    var hasActions: Bool { canExclude || canReset || canRemove }
}

enum LuskoWriterAppsModel {
    /// The table's rows: by name as a person reads them, then the apps with no name to show because they are not on this Mac, then the
    /// prefix rules.
    static func entries(rows: [LuskoWriterAppRules.Row], name: (String) -> String, status: (LuskoWriterAppRules.Row) -> LuskoWriterAppStatus,
                        chromium: (String) -> Bool) -> [LuskoWriterAppsEntry] {
        let entries = rows.map { row -> LuskoWriterAppsEntry in
            let learned = status(row)
            let pattern = row.pattern.hasSuffix("*")
            return LuskoWriterAppsEntry(pattern: row.pattern, name: pattern ? row.pattern : name(row.pattern), mode: row.mode, origin: row.origin,
                                        badge: learned.badge, autoSwitchReason: learned.autoSwitchReason,
                                        chromium: !pattern && !row.isLocked && chromium(row.pattern))
        }
        func rank(_ entry: LuskoWriterAppsEntry) -> Int { entry.isPattern ? 2 : entry.name == entry.pattern ? 1 : 0 }
        return entries.sorted { lhs, rhs in
            if rank(lhs) != rank(rhs) { return rank(lhs) < rank(rhs) }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    /// The search field: a piece of the name or of the bundle id, any case.
    static func filtered(_ entries: [LuskoWriterAppsEntry], query: String) -> [LuskoWriterAppsEntry] {
        let wanted = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !wanted.isEmpty else { return entries }
        return entries.filter { $0.name.lowercased().contains(wanted) || $0.pattern.lowercased().contains(wanted) }
    }
}

// MARK: - the language models

struct LuskoWriterModelCard: Identifiable, Equatable {
    var id: String
    var name: String
    var tier: String
    var isDefault: Bool
    var meta: String
    var status: String
    var isSelected: Bool
    var isDownloading: Bool
    /// 0...1 while this model downloads.
    var fraction: Double
    var showsDownload: Bool
    var showsResume: Bool
    var showsRemove: Bool
}

enum LuskoWriterModelStatus {
    private static func percent(_ fraction: Double) -> Int { Int((fraction * 100).rounded()) }

    private static func partialFraction(_ bytes: Int64, of manifest: LuskoWriterModelManifest) -> Double {
        Double(bytes) / Double(max(manifest.totalBytes, 1))
    }

    /// The status line of a card. `downloading` is the fraction when this model is the one downloading.
    static func statusText(_ state: LuskoWriterModelState, manifest: LuskoWriterModelManifest, downloading: Double?) -> String {
        if let downloading { return LuskoWriterStrings.modelDownloading(percent(downloading)) }
        switch state {
        case .absent: return LuskoWriterStrings.modelNotDownloaded
        case .partial(let bytes): return LuskoWriterStrings.modelPartial(percent(partialFraction(bytes, of: manifest)))
        case .ready: return LuskoWriterStrings.modelDownloaded
        case .wrongSize: return LuskoWriterStrings.modelWrongSize
        }
    }

    /// One card per model the build knows. A model missing from `states` is absent. While `downloadingID` is set no card offers another
    /// download or a removal, the same one-at-a-time rule the service keeps.
    static func cards(selectedID: String, states: [String: LuskoWriterModelState], downloadingID: String?, fraction: Double,
                      models: [LuskoWriterModelManifest] = LuskoWriterModelManifest.all) -> [LuskoWriterModelCard] {
        models.map { manifest in
            let state = states[manifest.id] ?? .absent
            let downloading = downloadingID == manifest.id
            let idle = downloadingID == nil
            var absent = false
            if case .absent = state { absent = true }
            var partial = false
            if case .partial = state { partial = true }
            return LuskoWriterModelCard(id: manifest.id, name: manifest.shortName, tier: manifest.tier,
                                        isDefault: manifest.id == LuskoWriterModelManifest.defaultID,
                                        meta: LuskoWriterStrings.modelMeta(manifest),
                                        status: statusText(state, manifest: manifest, downloading: downloading ? fraction : nil),
                                        isSelected: manifest.id == selectedID, isDownloading: downloading, fraction: downloading ? fraction : 0,
                                        showsDownload: idle && absent, showsResume: idle && partial, showsRemove: idle && !absent)
        }
    }

    /// The Language model row of the Overview's Health group.
    static func overviewLine(_ manifest: LuskoWriterModelManifest, state: LuskoWriterModelState, downloading: Double?) -> String {
        if let downloading { return LuskoWriterStrings.modelLineDownloading(manifest.shortName, percent(downloading)) }
        switch state {
        case .absent: return LuskoWriterStrings.modelLineAbsent(manifest.shortName)
        case .partial(let bytes): return LuskoWriterStrings.modelLinePartial(manifest.shortName, percent(partialFraction(bytes, of: manifest)))
        case .ready: return LuskoWriterStrings.modelLineDownloaded(manifest.shortName)
        case .wrongSize: return LuskoWriterStrings.modelLineDamaged(manifest.shortName)
        }
    }
}
