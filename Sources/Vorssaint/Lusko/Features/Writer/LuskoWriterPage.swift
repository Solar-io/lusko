// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike's settings and its window (docs/lusko/WPW-WRITER.md §8). PURE and TEST-LINKED: Foundation and Combine only. What the settings'
// section strip is made of, how another surface asks for a section, and the two lifecycle rules the window controller acts on, so the
// app-only views and the AppKit controller (`Surface/LuskoWriterWindow.swift`) only draw and do what this file says.
//
// The settings live on Strike's page in Lusko's window, one click from the sidebar, as eight sections in a strip
// (`Surface/LuskoWriterSurface.swift`). The Strike window is the app itself: Today's record of fixes. It has no settings of its own; its
// gear and its links bring up the page, at the section they name.
//
//   * `LuskoWriterPage`: the eight sections, their groups, titles and symbols.
//   * `LuskoWriterNavigation`: a deep link. A surface sets a section, Strike's page takes it once.
//   * `LuskoWriterWindowHold`: the window's claim on `WindowActivationPolicy`, retained once and released once however it was closed.
//   * `LuskoWriterWindowRules`: the window's sizes, and when it may open and when it must close.

import Combine
import Foundation

enum LuskoWriterPage: String, CaseIterable, Identifiable {
    case overview, behavior, apps, dictionary, rewriting, appearance, model, rules

    enum Group: CaseIterable, Equatable {
        case top, writing, system

        /// The group's heading (the strip draws a rule between groups instead); the top group has none.
        var title: String? {
            switch self {
            case .top: return nil
            case .writing: return LuskoWriterStrings.windowGroupWriting
            case .system: return LuskoWriterStrings.windowGroupSystem
            }
        }

        var pages: [LuskoWriterPage] { LuskoWriterPage.allCases.filter { $0.group == self } }
    }

    var id: String { rawValue }

    var group: Group {
        switch self {
        case .overview: return .top
        case .behavior, .apps, .dictionary, .rewriting: return .writing
        case .appearance, .model, .rules: return .system
        }
    }

    var title: String {
        switch self {
        case .overview: return LuskoWriterStrings.pageOverview
        case .behavior: return LuskoWriterStrings.pageBehavior
        case .apps: return LuskoWriterStrings.pageApps
        case .dictionary: return LuskoWriterStrings.pageDictionary
        case .rewriting: return LuskoWriterStrings.pageRewriting
        case .appearance: return LuskoWriterStrings.pageAppearance
        case .model: return LuskoWriterStrings.pageModel
        case .rules: return LuskoWriterStrings.pageRules
        }
    }

    /// The word under the section's symbol in the strip, short enough for eight to share Lusko's narrowest page. The full `title` is
    /// the section's tooltip and what VoiceOver reads.
    var stripTitle: String {
        switch self {
        case .appearance: return LuskoWriterStrings.pageAppearanceShort
        case .model: return LuskoWriterStrings.pageModelShort
        case .rules: return LuskoWriterStrings.pageRulesShort
        default: return title
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .behavior: return "slider.horizontal.3"
        case .apps: return "macwindow"
        case .dictionary: return "character.book.closed"
        case .rewriting: return "pencil"
        case .appearance: return "strikethrough"
        case .model: return "cpu"
        case .rules: return "list.bullet.rectangle"
        }
    }

    /// The pages that act on what Strike does as you type go quiet while the master switch is off. Appearance, the language model and
    /// the prompt stay live: a download or a look can be set up before Strike is turned on.
    var followsMasterSwitch: Bool {
        switch self {
        case .behavior, .apps, .dictionary, .rewriting: return true
        case .overview, .appearance, .model, .rules: return false
        }
    }

    /// A page named from outside (a deep link). Nil for anything this build has no page for.
    static func named(_ raw: String?) -> LuskoWriterPage? {
        raw.flatMap { LuskoWriterPage(rawValue: $0) }
    }
}

/// Which section Strike's page should show. A surface sets `page` (the Strike window's gear and links, the Prompt and Rules section's
/// way to the model); the page takes it once, so coming back to Strike does not jump there again.
final class LuskoWriterNavigation: ObservableObject {
    static let shared = LuskoWriterNavigation()
    @Published var page: LuskoWriterPage?

    init() {}

    /// The waiting request, if any, and clears it.
    func take() -> LuskoWriterPage? {
        defer { if page != nil { page = nil } }
        return page
    }

    /// Each request, once, as the page subscribes. On the next turn of the run loop, because `@Published` publishes before it stores:
    /// taking the page from inside the publication would find the old value, so a request made while the page was showing would be lost.
    var requests: AnyPublisher<LuskoWriterPage, Never> {
        $page.receive(on: RunLoop.main).compactMap { [weak self] _ in self?.take() }.eraseToAnyPublisher()
    }
}

/// The window's one claim on the app's activation policy: `WindowActivationPolicy` is reference counted, so a second retain or a second
/// release would leave the Dock icon behind or pull it from under another window. Each call answers whether to act.
struct LuskoWriterWindowHold: Equatable {
    private(set) var holding = false

    /// True the first time only: retain then.
    mutating func windowOpened() -> Bool {
        guard !holding else { return false }
        holding = true
        return true
    }

    /// True once for each open: release then.
    mutating func windowClosed() -> Bool {
        guard holding else { return false }
        holding = false
        return true
    }
}

enum LuskoWriterWindowRules {
    static let frameName = "MixerWriterWindow"
    static let defaultSize = CGSize(width: 1060, height: 620)
    static let minimumSize = CGSize(width: 760, height: 520)
    /// The toolbar sits inside the window's height but outside the root view's safe area, so the view asks for that much less.
    static let toolbarHeight: CGFloat = 52
    static var rootMinimumSize: CGSize { CGSize(width: minimumSize.width, height: minimumSize.height - toolbarHeight) }

    /// The window belongs to an installed feature; opening it for one that is not does nothing.
    static func mayOpen(installed: Bool) -> Bool { installed }

    /// Uninstalled or disabled from the hub with the window up: it goes. The master switch is not an input here, on purpose: turning
    /// Strike off from its own window leaves the window open so it can be turned back on.
    static func mustClose(installed: Bool, isOpen: Bool) -> Bool { isOpen && !installed }
}
