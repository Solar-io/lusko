// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Some of what Filer shows was worded when it was made (why it cannot read, what Workbench lacks), so it is made again when the app's
// language changes. PURE, TEST-LINKED.

import Combine
import Foundation

enum FilerLanguageWatch {
    /// Calls `perform` on the main queue after each change of language, once the new one is in place. Not for the one it starts with.
    static func onChange<P: Publisher>(_ language: P, perform: @escaping () -> Void) -> AnyCancellable
    where P.Output == AppLanguage, P.Failure == Never {
        language.removeDuplicates().dropFirst().receive(on: DispatchQueue.main).sink { _ in perform() }
    }
}
