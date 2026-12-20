// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Part of the same combined work as the rest of this tree, and therefore under
// the same licence. See LICENSE and docs/plans/VORSSAINT_BASE.md §5.

import Foundation

/// Build-wide facts about *this* fork, as opposed to upstream's official app.
///
/// Everything here is a compile-time constant so that the kill cannot be
/// re-enabled at runtime by a preference, a preset or a stale defaults domain.
///
/// It is NOT a dead-code trick, and an earlier version of this comment claimed
/// it was. Measured on 2026-09-20: `build.sh`'s release path compiles in
/// primary-file (batch) mode, not whole-module — the running command line
/// carries `-primary-file <one file>` — so a `static let` in this file is
/// opaque to `UpdateService.swift` and nothing is constant-folded across the
/// two. The endpoint string literal survives in the binary either way:
/// `strings build/stage/Lusko.app/Contents/MacOS/Lusko | grep
/// api.github.com/repos` prints the same thing before and after the kill.
/// A `strings` check therefore proves nothing here, in either direction.
///
/// What proves it is the wire: `Tools/lusko-verify-no-selfupdate.sh --live`
/// runs the real app under tcpdump. Measured the same day — an unmodified
/// build opens exactly one TCP connection into GitHub's ranges about ten
/// seconds after launch, and this build opens none over 70 seconds while
/// provably still running.
///
/// This file lives under `Sources/Vorssaint/Lusko/`, which `build.sh` picks up
/// by glob (`APP_SOURCES=(Sources/Vorssaint/**/*.swift)`). No build file knows
/// about it and none needs to; a new file here costs nothing on a rebase.
enum LuskoBuild {

    /// Self-update is dead in this fork, and it is not a preference.
    ///
    /// Upstream's `UpdateService` polls
    /// the upstream project's GitHub releases feed hourly
    /// — on by default (`Core/Defaults.swift`, `autoCheckUpdates: true`) — and
    /// on finding a newer tag downloads the official DMG and swaps it over the
    /// running bundle. For upstream's users that is an update. For us it is an
    /// uninstall: our delta, our bundle identifier and every TCC grant bound to
    /// it would be replaced by Pedro Gomes's signed build, silently, in the
    /// background, on a machine the person depends on.
    ///
    /// Defaulting the preference to `false` would not be enough. It is a
    /// `UserDefaults` key the user can flip in Settings, a preset can set, and
    /// a stale value in an existing domain can already hold as `true`. The
    /// kill therefore sits in the code path, above the preference, where
    /// nothing at runtime can re-enable it.
    ///
    /// The call sites are marked `LUSKO:` in
    /// `Services/Update/UpdateService.swift`; `git grep -n "LUSKO:"` lists
    /// them. The rest of the update UI is left alone deliberately — removing
    /// it would be a large edit to files that churn, for no behavioural gain.
    /// It reports "up to date", because that is now permanently true.
    static let selfUpdateDisabled = true

    /// Cloud share (temporary screenshot and recording links) is dead in every
    /// Lusko build: Lusko runs no share server, and upstream's belongs to
    /// someone else. Like `selfUpdateDisabled` it sits in the code path, not in
    /// a preference: the share settings sections are not drawn, both share
    /// services refuse before any request is built, and `LuskoCloudShare`
    /// keeps the two preferences off whatever an import or reset writes.
    static let cloudShareDisabled = true
}
