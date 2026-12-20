// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Which sheets an outside quit request ends first. AppKit cancels a quit while
/// a sheet is attached, so the quit handler closes them, innermost first.
enum ExternalQuitContract {
    private final class Win {
        let name: String
        var sheet: Win?
        init(_ name: String, sheet: Win? = nil) { self.name = name; self.sheet = sheet }
    }

    private static func names(_ pairs: [(parent: Win, sheet: Win)]) -> [String] {
        pairs.map { "\($0.parent.name)>\($0.sheet.name)" }
    }

    static func run(_ suite: TestSuite) {
        let settings = Win("settings")
        let plain = Win("plain")
        suite.expect(names(ExternalQuitSupport.sheetsToEnd(in: [settings, plain], attachedSheet: { $0.sheet })).isEmpty,
                     "windows without a sheet leave nothing to end")

        settings.sheet = Win("add-account")
        suite.expect(names(ExternalQuitSupport.sheetsToEnd(in: [plain, settings], attachedSheet: { $0.sheet }))
                        == ["settings>add-account"],
                     "a sheet on Settings is ended")

        // The sheet is itself in the app's window list; it is still listed once.
        let sheet = settings.sheet!
        suite.expect(names(ExternalQuitSupport.sheetsToEnd(in: [settings, sheet, plain], attachedSheet: { $0.sheet }))
                        == ["settings>add-account"],
                     "a sheet that is also in the window list is ended once")

        // A sheet that opened a sheet: the top one closes first, in either window order.
        sheet.sheet = Win("confirm")
        let confirm = sheet.sheet!
        suite.expect(names(ExternalQuitSupport.sheetsToEnd(in: [settings, sheet, confirm], attachedSheet: { $0.sheet }))
                        == ["add-account>confirm", "settings>add-account"],
                     "nested sheets end innermost first when the parent is listed first")
        suite.expect(names(ExternalQuitSupport.sheetsToEnd(in: [confirm, sheet, settings], attachedSheet: { $0.sheet }))
                        == ["add-account>confirm", "settings>add-account"],
                     "nested sheets end innermost first when the sheets are listed first")

        let other = Win("other", sheet: Win("open-panel"))
        suite.expect(names(ExternalQuitSupport.sheetsToEnd(in: [settings, sheet, other], attachedSheet: { $0.sheet }))
                        == ["add-account>confirm", "settings>add-account", "other>open-panel"],
                     "each window's sheets are ended")
    }
}
