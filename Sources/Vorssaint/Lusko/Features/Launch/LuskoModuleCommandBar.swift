// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Command Bar's "Open <module>" rows. Foundation-only decisions, so the tests drive the shipped
// code; `Live/LuskoModuleCommandBarLive.swift` turns each row into a `CommandBarEntry`.
//
// Before this, a module with a settings page and a stop/toggle row had no way to START it from the bar.
// One row per module that can be opened or started: every app item (`LuskoAppLaunch`, the same door the
// sidebar's Open button uses), System Monitor (registered the same way) and the three Lusko modules that
// are tools without an app item (Cloud Mount, Camera & Mic, Processes), opened through
// `mixer://open/tool/<id>`'s controller.
//
// Availability is the feature's own: a module that is hidden or not installed yields no row.

import Foundation

enum LuskoModuleCommandBar {
    enum Route: Equatable {
        /// `LuskoAppLaunch.open(itemID)`.
        case app(String)
        /// `LuskoOpenController.open(tool/<id>)`.
        case tool(String)
    }

    struct Row: Equatable {
        let id: String
        let title: String
        let subtitle: String
        let symbolName: String
        let keywords: String
        let route: Route
    }

    /// App items that already have their own start row in the bar (Float's picker, the clipboard window,
    /// the scratchpad, the Converter, Cleaner and its Uninstaller), so a second "Open" row would only duplicate it. Ask AI has no window at all: it runs
    /// on the selection hotkey, so an "Open" row would open nothing.
    static let coveredElsewhere: Set<String> = ["float", "clipboardHistory", "scratchpad", "dictation", "askAI", "meetingNotes", "convert",
                                               "cleaner", "uninstaller"]

    /// App-like items that are not `.app` in the nav catalog but register an open action.
    static let extraAppIDs = ["systemMonitor"]

    /// Lusko modules that are tools with no app item: (tool id, AppFeature id, nav item used for title/symbol).
    private static let tools: [(id: String, feature: String, title: String, symbol: String)] = {
        func nav(_ id: String, _ fallbackTitle: String, _ fallbackSymbol: String) -> (String, String) {
            LuskoNavCatalog.item(forID: id).map { ($0.title, $0.symbolName) } ?? (fallbackTitle, fallbackSymbol)
        }
        let cloud = nav("cloudMount", "Cloud Mount", "icloud")
        let camera = nav("cameraMic", "Camera & Mic", "camera.aperture")
        return [("cloudMount", "cloudMount", cloud.0, cloud.1),
                ("cameraMic", "cameraMic", camera.0, camera.1),
                ("processes", "processes", "Processes", "memorychip")]
    }()

    static func rowID(_ moduleID: String) -> String { "action.module.\(moduleID)" }

    /// A row's title in the bar's language: "Open Flash", "Flash öffnen", "Flashを開く". The verb comes from
    /// the bar's own string table, so it follows the app language like every other row; the module keeps the
    /// name the sidebar gives it.
    static func title(of moduleTitle: String, starts: Bool, language: AppLanguage) -> String {
        let text = FeatureStrings.commandBar(language)
        return String(format: starts ? text.moduleStartFormat : text.moduleOpenFormat, moduleTitle)
    }

    /// Every row to show now, in nav order, then the tools.
    static func rows(items: [LuskoNavItem] = LuskoNavCatalog.all,
                     language: AppLanguage,
                     canOpenApp: (String) -> Bool,
                     opening: (String) -> LuskoAppLaunch.Opening?,
                     isToolAvailable: (String) -> Bool) -> [Row] {
        var rows: [Row] = []
        for item in items where (item.isApp || extraAppIDs.contains(item.id)) && !coveredElsewhere.contains(item.id) {
            guard canOpenApp(item.id) else { continue }
            let starts = opening(item.id) == .overlay
            // English verbs stay in the keywords, so "open flash" still finds the row in any language.
            let verb = starts ? "start" : "open"
            rows.append(Row(id: rowID(item.id), title: title(of: item.title, starts: starts, language: language),
                            subtitle: item.category.title,
                            symbolName: item.symbolName,
                            keywords: "\(item.title) \(verb) launch show lusko",
                            route: .app(item.id)))
        }
        for tool in tools where isToolAvailable(tool.feature) {
            rows.append(Row(id: rowID(tool.id), title: title(of: tool.title, starts: false, language: language),
                            subtitle: "Lusko",
                            symbolName: tool.symbol, keywords: "\(tool.title) open launch show lusko",
                            route: .tool(tool.id)))
        }
        return rows
    }

    /// Runs a row's route. `openApp` returns false when the item could not open.
    @discardableResult
    static func perform(_ route: Route, openApp: (String) -> Bool, openTool: (String) -> Void) -> Bool {
        switch route {
        case .app(let id): return openApp(id)
        case .tool(let id): openTool(id); return true
        }
    }
}
