// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike RW3 (the Strike design notes section 6.2, section 7 decision 4c). The one place that answers "which profile
// does this app use" for the automatic rewrite, the manual rewrite and the panel. The profiles are the store's JSON files, the per-app
// bindings sit beside them (`profile-bindings.json`, never inside a profile, so an export never carries them), and the built-ins are
// seeded on first use. Nothing here logs.
//
// The folder is the writer folder: `<container>/writer`. `profiles/` holds the profiles.

import Foundation

enum LuskoWriterProfileResolution {
    static func profilesDirectory(in writerDirectory: URL) -> URL {
        writerDirectory.appendingPathComponent("profiles", isDirectory: true)
    }

    static func bindingsURL(in writerDirectory: URL) -> URL {
        writerDirectory.appendingPathComponent("profile-bindings.json")
    }

    /// Every usable profile, seeding the built-ins the first time and adding Custom when it is missing.
    static func profiles(in writerDirectory: URL) -> [LuskoWriterProfile] {
        let store = LuskoWriterProfileStore(directory: profilesDirectory(in: writerDirectory))
        _ = store.seedIfNeeded()
        _ = store.ensureSpellingProfiles()
        _ = store.ensureCustom()
        return store.load().profiles
    }

    /// The order a person reads them in: the shipped profiles as shipped (Improve, then the two spelling profiles), Improve first, then their own (Custom) by name.
    static func displayOrder(_ profiles: [LuskoWriterProfile]) -> [LuskoWriterProfile] {
        let shipped = LuskoWriterProfile.builtInProfiles().map(\.id)
        func rank(_ profile: LuskoWriterProfile) -> Int { shipped.firstIndex(of: profile.id) ?? shipped.count }
        return profiles.sorted { lhs, rhs in
            if rank(lhs) != rank(rhs) { return rank(lhs) < rank(rhs) }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    /// Saves Custom's wording. Returns what is wrong, or nothing when it saved.
    @discardableResult
    static func saveCustom(instruction: String, strength: LuskoWriterProfileStrength, in writerDirectory: URL) -> [LuskoWriterProfile.Problem] {
        LuskoWriterProfileStore(directory: profilesDirectory(in: writerDirectory)).saveCustom(instruction: instruction, strength: strength)
    }

    static func bindings(in writerDirectory: URL) -> LuskoWriterProfileBindings {
        LuskoWriterProfileBindings.load(from: bindingsURL(in: writerDirectory))
    }

    /// The profile an app's rewrites aim at: its binding when that exists and is enabled, else the default, else Improve.
    static func resolve(forApp bundleID: String?, in writerDirectory: URL) -> LuskoWriterProfile? {
        bindings(in: writerDirectory).resolve(forApp: bundleID, in: profiles(in: writerDirectory))
    }

    /// How the automatic sentence review treats an app: the style of the profile it resolves to, or nil for Improve (today's review).
    static func reviewStyle(forApp bundleID: String?, in writerDirectory: URL) -> LuskoWriterReviewStyle? {
        LuskoWriterReviewStyle(profile: resolve(forApp: bundleID, in: writerDirectory))
    }

    /// Binds an app to a profile (nil removes the binding, so the app uses the default again).
    @discardableResult
    static func setBinding(_ profileID: String?, forApp bundleID: String, in writerDirectory: URL) -> Bool {
        var next = bindings(in: writerDirectory)
        next.perApp[bundleID] = profileID
        return next.save(to: bindingsURL(in: writerDirectory))
    }

    /// Sets the profile apps use when they have no binding of their own.
    @discardableResult
    static func setDefault(_ profileID: String, in writerDirectory: URL) -> Bool {
        var next = bindings(in: writerDirectory)
        next.defaultProfileID = profileID
        return next.save(to: bindingsURL(in: writerDirectory))
    }
}
