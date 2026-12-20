// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Part of the same combined work as the rest of this tree, and therefore under
// the same licence. See LICENSE.
//
// Lusko's own What's New: the PURE half. Reads the bundled changelog.json and
// decides, at launch, what the popup shows. Compiled into the test binary
// (`Lusko/*.swift`); the window and the Settings page that use it are in
// `Lusko/Bridge/LuskoWhatsNew*.swift`, which are not. docs/lusko/WHATS-NEW.md.
//
// A release's `version` is the build number (CFBundleVersion, the commit
// count `build.sh` stamps and the update feed orders by), so "newer" is a
// numeric comparison. The marketing version (3.4.1) does not move between
// builds and is display only.

import Foundation

/// One Lusko release from changelog.json.
struct LuskoRelease: Equatable, Identifiable {
    /// The `version` string as written, e.g. "3740".
    let version: String
    /// The same, read as a build number. Nil when it is not a positive
    /// integer: such a release is still listed in Settings but can never be
    /// "newer" than anything, so the popup leaves it out.
    let build: Int?
    /// `YYYY-MM-DD`, or nil when absent or not in that shape.
    let date: String?
    let features: [String]
    let fixes: [String]

    var id: String { version }
}

enum LuskoWhatsNewSupport {

    /// `Contents/Resources/changelog.json`, copied there by build.sh.
    static let resourceName = "changelog"
    static let resourceExtension = "json"

    /// The highest build whose notes this Mac has been shown (or, on a clean
    /// install, the build it started on). Machine state, not a preference:
    /// deliberately not registered, so a settings backup restored onto
    /// another Mac does not carry it.
    static let seenBuildKey = "mixer.whatsNew.seenBuild"

    /// A changelog is a few KB. Anything far bigger is not ours.
    static let maxBytes = 4 * 1024 * 1024

    // MARK: - Reading changelog.json

    /// Never throws and never fails launch. A file that cannot be read, is not
    /// JSON, or is not `{"releases": [...]}` gives no releases. Inside a
    /// readable file each release is judged on its own: one with no usable
    /// version, or nothing to say, is dropped and the rest are kept.
    static func parse(_ data: Data?) -> [LuskoRelease] {
        guard let data, !data.isEmpty, data.count <= maxBytes,
              let object = try? JSONSerialization.jsonObject(with: data),
              let root = object as? [String: Any],
              let list = root["releases"] as? [Any] else { return [] }

        var releases: [LuskoRelease] = []
        var seen: Set<String> = []
        for item in list {
            guard let entry = item as? [String: Any],
                  let version = versionText(entry["version"]),
                  seen.insert(version).inserted else { continue }
            let features = texts(entry["features"])
            let fixes = texts(entry["fixes"])
            guard !features.isEmpty || !fixes.isEmpty else { continue }
            releases.append(LuskoRelease(version: version, build: buildNumber(version),
                                         date: isoDate(entry["date"]),
                                         features: features, fixes: fixes))
        }
        return newestFirst(releases)
    }

    /// Numbered releases by build, highest first; any without a number follow
    /// in the order the file gave them.
    static func newestFirst(_ releases: [LuskoRelease]) -> [LuskoRelease] {
        releases.enumerated().sorted { lhs, rhs in
            switch (lhs.element.build, rhs.element.build) {
            case let (l?, r?): return l != r ? l > r : lhs.offset < rhs.offset
            case (.some, nil): return true
            case (nil, .some): return false
            case (nil, nil): return lhs.offset < rhs.offset
            }
        }.map(\.element)
    }

    /// Digits only, no sign, no leading zero, greater than zero.
    static func buildNumber(_ text: String) -> Int? {
        guard !text.isEmpty, text.count <= 12, text.first != "0",
              text.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }),
              let value = Int(text), value > 0 else { return nil }
        return value
    }

    private static func versionText(_ raw: Any?) -> String? {
        if let text = raw as? String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty || trimmed.count > 40 ? nil : trimmed
        }
        // The release tool writes a string; a hand-edited file may carry a
        // bare number. Whole numbers only, and never a Bool.
        if let value = raw.flatMap(LuskoUpdateSupport.strictInt), value > 0 {
            return String(value)
        }
        return nil
    }

    private static func texts(_ raw: Any?) -> [String] {
        guard let list = raw as? [Any] else { return [] }
        return list.compactMap { item in
            guard let text = item as? String else { return nil }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
    }

    private static func isoDate(_ raw: Any?) -> String? {
        guard let text = raw as? String, parseDate(text) != nil else { return nil }
        return text
    }

    static func parseDate(_ text: String) -> Date? {
        guard text.count == 10 else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter.date(from: text)
    }

    // MARK: - What the first launch of a build does

    enum LaunchDecision: Equatable {
        /// Leave the stored build alone and show nothing: no running build
        /// number to compare (a bare binary), or this build was already seen.
        case nothing
        /// Store this build and show nothing: a clean install, an update with
        /// no notes, or the popup switched off.
        case record(build: Int)
        /// Show these releases, newest first, then store `thenRecord`.
        case show([LuskoRelease], thenRecord: Int)
    }

    /// - Parameters:
    ///   - runningBuild: this app's CFBundleVersion.
    ///   - seenBuild: `seenBuildKey`, nil when it was never written.
    ///   - hasPriorUse: the Mac ran Lusko before this feature existed (see
    ///     `hasPriorUse(_:)`). Only consulted when `seenBuild` is nil.
    ///   - popupEnabled: "Show what's new after updating".
    static func launchDecision(runningBuild: Int?, seenBuild: Int?, hasPriorUse: Bool,
                               popupEnabled: Bool, releases: [LuskoRelease]) -> LaunchDecision {
        guard let running = runningBuild, running > 0 else { return .nothing }
        let shipped = newestFirst(releases.filter { ($0.build ?? .max) <= running })

        let toShow: [LuskoRelease]
        if let seen = seenBuild {
            // Same build, or an older one after a newer was seen: nothing new,
            // and the higher mark is kept so going back up does not replay it.
            guard seen < running else { return .nothing }
            toShow = shipped.filter { ($0.build ?? 0) > seen }
        } else if hasPriorUse {
            // Lusko ran here before it kept this mark, so this is an update
            // from an unknown build: show the release this build carries.
            toShow = Array(shipped.prefix(1))
        } else {
            // A clean install: everything in the changelog predates it.
            return .record(build: running)
        }
        guard popupEnabled, !toShow.isEmpty else { return .record(build: running) }
        return .show(toShow, thenRecord: running)
    }

    /// Evidence that this Mac used Lusko before `seenBuildKey` existed:
    /// upstream's onboarding finished, or its per-launch version marker was
    /// written. Both are set only after a launch that got past onboarding.
    static func hasPriorUse(_ defaults: UserDefaults) -> Bool {
        defaults.bool(forKey: DefaultsKey.hasOnboarded)
            || defaults.string(forKey: DefaultsKey.lastUpdateIntroVersion) != nil
    }

    static func seenBuild(_ defaults: UserDefaults) -> Int? {
        guard let value = defaults.object(forKey: seenBuildKey) as? Int, value > 0 else { return nil }
        return value
    }

    /// Never lowers the mark.
    static func record(_ build: Int, in defaults: UserDefaults) {
        let next = max(build, seenBuild(defaults) ?? 0)
        defaults.set(next, forKey: seenBuildKey)
    }

    // MARK: - Words

    static func title(of release: LuskoRelease) -> String {
        release.build.map { "Build \($0)" } ?? release.version
    }

    /// "Lusko 3.4.1, build 3740".
    static func runningLine(appName: String, marketingVersion: String, build: Int?) -> String {
        guard let build else { return "\(appName) \(marketingVersion)" }
        return "\(appName) \(marketingVersion), build \(build)"
    }

    /// "5 new features and 2 bug fixes", "1 new feature", "3 bug fixes".
    static func summary(features: Int, fixes: Int) -> String {
        var parts: [String] = []
        if features > 0 { parts.append(features == 1 ? "1 new feature" : "\(features) new features") }
        if fixes > 0 { parts.append(fixes == 1 ? "1 bug fix" : "\(fixes) bug fixes") }
        return parts.joined(separator: " and ")
    }

    static func summary(of releases: [LuskoRelease]) -> String {
        summary(features: releases.reduce(0) { $0 + $1.features.count },
                fixes: releases.reduce(0) { $0 + $1.fixes.count })
    }

    /// The popup's second line: which builds it covers, then what is in them.
    /// "Build 3740 · 5 new features and 2 bug fixes",
    /// "3 builds, 3712 to 3740 · 7 new features and 4 bug fixes".
    static func coverage(of releases: [LuskoRelease]) -> String {
        guard let newest = releases.first else { return "" }
        let which: String
        if releases.count == 1 {
            which = title(of: newest)
        } else {
            let builds = releases.compactMap(\.build)
            if let low = builds.min(), let high = builds.max(), low != high {
                which = "\(releases.count) builds, \(low) to \(high)"
            } else {
                which = "\(releases.count) builds"
            }
        }
        let what = summary(of: releases)
        return what.isEmpty ? which : "\(which) · \(what)"
    }

    /// "2 Nov 2026" in the reader's locale. The date is a calendar day, so
    /// it is read and written in UTC and never shifts with the time zone.
    static func displayDate(_ iso: String, locale: Locale = .current) -> String? {
        guard let date = parseDate(iso) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }
}

/// What's New's user-visible words. English only, like the rest of Lusko's
/// strings (LuskoStrings.swift explains why they stay out of upstream's
/// thirteen localisation files).
enum LuskoWhatsNewStrings {
    static let popupTitle = "What’s new in Lusko"
    static let pageTitle = "What’s New"
    static let newFeatures = "New features"
    static let bugFixes = "Bug fixes"
    /// Outline tag on the release the running app was built as.
    static let installedTag = "INSTALLED"
    static let done = "Done"
    static let seeAll = "See all releases"
    static let showAfterUpdate = "Show what’s new after updating"
    static let showAfterUpdateCaption =
        "Opens once, the first time a new build starts, and covers every build since the last one you saw."
    static let empty = "No Lusko releases are listed yet."
    static let upstreamButton = "Vorssaint’s notes"
    static func upstreamLine(version: String) -> String {
        "Lusko is built on Vorssaint \(version), which keeps its own release notes."
    }
    static func runningSentence(_ runningLine: String) -> String {
        "You are running \(runningLine)."
    }
}
