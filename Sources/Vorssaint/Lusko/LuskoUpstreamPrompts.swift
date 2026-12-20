// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Part of the same combined work as the rest of this tree, and therefore under
// the same licence. See LICENSE.

import Foundation

/// Upstream's invitations to support the Vorssaint project — buy a coffee,
/// star it on GitHub, join its Discord, follow it on X — are hidden in Lusko
/// (2026-10-11; docs/lusko/BRANDING.md §7). They invite people to support
/// someone else's project from an app that is not theirs.
///
/// Hidden, not deleted: upstream's strings, views and URLs stay exactly as
/// they ship, so a merge from upstream never conflicts on them. Each surface
/// that presents one asks this type at a single `LUSKO:` site:
///
/// | Surface | Site |
/// |---|---|
/// | Settings > Support page (sidebar row, search, Command Bar, history) | `FeatureVisibilitySupport.isPageVisible` |
/// | The one-time "support" window after an update, and its manual review | `AppDelegate.showSupportUpdateIntro` |
/// | The support step after the update showcase | `UpdateShowcaseIntroView` Continue button |
///
/// Not listed because nothing presents them: the `homebrewOfficialIntro*`
/// strings have no view at all, `AppInfo.websiteURL` is never opened, and
/// `updateNotifyTitle` ("Vorssaint update") is posted only by the upstream
/// updater, which `LuskoBuild.selfUpdateDisabled` already stops before either
/// of its two `Notifier.post` calls.
///
/// The decisions are compile-time constants, like `LuskoBuild`, so no
/// preference or stale defaults domain can bring a prompt back.
enum LuskoUpstreamPrompts {

    /// What `showSupportUpdateIntro` does instead of opening the window.
    enum SupportIntroAction: Equatable {
        /// Upstream behaviour: open the window.
        case present
        /// Manual review from About ("Review highlights"): the review simply
        /// ends after the tour. Nothing is recorded.
        case skip
        /// Automatic launch: record the intro as seen (otherwise
        /// `showSupportUpdateIntroIfNeeded` keeps answering "shown" and every
        /// later intro on this release is blocked behind it) and carry on with
        /// the next one, exactly as closing the window would have done.
        case markSeenAndContinue
    }

    static func supportIntroAction(isReview: Bool) -> SupportIntroAction {
        isReview ? .skip : .markSeenAndContinue
    }

    /// Whether the support step may follow the update showcase. When it may
    /// not, the showcase's Continue button closes the showcase instead.
    static let showcaseSupportStepShown = false

    /// Settings pages that are upstream-project prompts in their entirety.
    static let hiddenSettingsPages: Set<SettingsPage> = [.support]

    static func isSettingsPageShown(_ page: SettingsPage) -> Bool {
        !hiddenSettingsPages.contains(page)
    }
}
