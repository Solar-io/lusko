// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Static identity of the app, shared by UI, notifications and tooling.
enum AppInfo {
    static let name = LuskoBranding.name // LUSKO: user-facing rename, docs/lusko/BRANDING.md
    // LUSKO: the line under About replaces upstream's "© 2026 Vorssaint" (solar.io, 2026-12-12).
    static let licenseName = "GPL-3.0"
    static let licenseURL = URL(string: "https://www.gnu.org/licenses/gpl-3.0.html")!

    /// The line under About, in solar.io's words: the project Lusko includes source code from (whose
    /// copyright stays in the source headers and NOTICE) and the licence, whose name the view links
    /// to its text. The no-warranty notice is the Disclaimer beside it.
    static func legalNotice(_ language: AppLanguage) -> String {
        [FeatureStrings.luskoNav(language).includesSource(from: LuskoBranding.upstreamName), licenseName]
            .joined(separator: " · ")
    }

    static let websiteURL = URL(string: "https://lusko.io")!
    /// Where "Source code" points. Set once at build time with the `LuskoRepositoryURL` Info.plist key (https only);
    /// until the public repository is decided it falls back to the website.
    static let repositoryURL: URL = {
        if let text = Bundle.main.object(forInfoDictionaryKey: "LuskoRepositoryURL") as? String,
           let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), url.scheme == "https", url.host?.isEmpty == false {
            return url
        }
        return websiteURL
    }()

    /// The bundle version. The fallback only applies to the bare binary
    /// (e.g. `--selftest`), never the shipped app, which reads its Info.plist.
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    /// True for the local "Lusko (Developer)" build (bundle id ends in `.dev`).  LUSKO: renamed, docs/lusko/BRANDING.md §1
    /// It is never published and never auto-updates; all work is tested here first.
    static var isDeveloperBuild: Bool {
        (Bundle.main.bundleIdentifier ?? "").hasSuffix(".dev")
    }

    /// True when the current version is a pre-release (e.g. 3.3.4-beta.1 or 3.3.4-rc.1).
    static var isBeta: Bool {
        if isDeveloperBuild && UserDefaults.standard.bool(forKey: DefaultsKey.simulateBetaUI) {
            return true
        }
        let v = version.lowercased()
        return v.contains("-beta") || v.contains("-rc") || v.contains("-alpha")
    }

    /// The git commit a Developer build was compiled from, e.g. "ed2ebba · 2026-06-15 21:30"
    /// (or with a "-dirty" suffix on the SHA for uncommitted changes). build.sh stamps
    /// this into the Developer bundle only, so you can confirm at a glance that the
    /// running dev app matches the source you are about to change. nil in the official app.
    static var buildCommit: String? {
        Bundle.main.object(forInfoDictionaryKey: "VorssaintBuildCommit") as? String
    }
}
