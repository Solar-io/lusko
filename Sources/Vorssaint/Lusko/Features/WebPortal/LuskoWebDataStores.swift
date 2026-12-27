// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-C. The orphan storage sweep, and the WebKit initialisation ordering it
// depends on.
//
// Ported from `WebModuleFactory`'s sweep half in the pre-fork repository
// (ARCH §7.2). Identifiers on disk with no config entry are LEAKED STORAGE: an
// environment the user deleted, or a config restored from a backup. They cost
// real disk and hold real cookies, so they are swept at launch and reported
// rather than left to accumulate invisibly.

import Foundation
import WebKit

/// Which browsers can be asked to open a web app in their own window
/// (ARCH §8.2). Firefox has no `--app` switch, so it is deliberately absent
/// rather than offered and broken.
enum LuskoBrowserChoice: String, CaseIterable, Identifiable, Sendable {
    case chrome = "Google Chrome"
    case brave = "Brave Browser"
    case bravePersonal = "Brave Browser Beta"
    case edge = "Microsoft Edge"

    var id: String { rawValue }
    var applicationName: String { rawValue }

    var isInstalled: Bool {
        FileManager.default.fileExists(atPath: "/Applications/\(rawValue).app")
    }
}

/// Forces WebKit's one-time initialisation.
///
/// WebKit must be INITIALISED before its class methods are safe. Measured in
/// the pre-fork repository on macOS 26.5: if `fetchAllDataStoreIdentifiers` is
/// the first WebKit call a process ever makes, it segfaults on the
/// `com.apple.WebKit.WebsiteDataStoreIO` queue inside `WTF::RunLoop::dispatch`
/// — WebKit's main RunLoop has not been set up, so the dispatch takes a lock at
/// address 0x40. Instantiating a `WKWebView` runs WebKit's real
/// initialisation; the view is discarded immediately and never loads anything.
///
/// This is an ORDERING requirement, not a timing one: delaying the sweep three
/// seconds crashed in exactly the same place.
@MainActor
enum LuskoWebKitBootstrap {
    private(set) static var isInitialised = false

    /// How many times `ensureInitialised()` has been ASKED to run, including
    /// the times it was already done.
    ///
    /// Exposed so a regression test can assert the MECHANISM — "the sweep path
    /// calls the bootstrap" — rather than the vacuous `count >= 0` that an
    /// earlier version of that test asserted.
    private(set) static var requestCount = 0

    static func ensureInitialised() {
        requestCount += 1
        guard !isInitialised else { return }
        isInitialised = true
        _ = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
    }
}

enum LuskoWebDataStores {

    struct SweepResult: Sendable, Equatable {
        var removed: [UUID] = []
        var failed: [UUID] = []
        var keptInUse: Int = 0
    }

    /// The LISTING half of the sweep, without the deleting half.
    ///
    /// Separated so the crash above has a regression test that destroys
    /// nothing: a test may safely LIST data stores, and must not delete stores
    /// belonging to whatever ran before it.
    @MainActor
    static func listIdentifiers() async -> [UUID] {
        LuskoWebKitBootstrap.ensureInitialised()
        return await withCheckedContinuation { continuation in
            WKWebsiteDataStore.fetchAllDataStoreIdentifiers { identifiers in
                continuation.resume(returning: identifiers)
            }
        }
    }

    /// Which of `onDisk` are orphans, given the records that exist.
    ///
    /// Pure, and separate from the deletion, because "what would be deleted" is
    /// the question a test can ask without a WebKit store to destroy — and it
    /// is the question that actually matters: deleting the wrong jar signs the
    /// user out with nothing to say why.
    static func orphans(onDisk: [UUID], records: [LuskoWebAppRecord], kept: Set<UUID> = []) -> [UUID] {
        let known = Set(records.flatMap { $0.environments.compactMap(\.dataStoreIdentifier) }).union(kept)
        return onDisk.filter { !known.contains($0) }
    }

    /// Jars named in a settings file Lusko could not read. A site lost to a broken file was not removed by
    /// the person, so its sign-in stays.
    static func namedInUnreadableFiles(beside config: URL) -> Set<UUID> {
        let folder = config.deletingLastPathComponent()
        let prefix = "\(config.lastPathComponent).unreadable-"
        var found = Set<UUID>()
        let pattern = try? NSRegularExpression(pattern: "[0-9A-Fa-f]{8}-(?:[0-9A-Fa-f]{4}-){3}[0-9A-Fa-f]{12}")
        var files = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.hasPrefix(prefix) }
        files.append(config.lastPathComponent)  // broken while running, and not moved
        for name in files {
            guard let text = try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8) else { continue }
            if name == config.lastPathComponent, (try? LuskoConfigDocument(serialized: Data(text.utf8))) != nil { continue }
            for match in pattern?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? [] {
                if let range = Range(match.range, in: text), let id = UUID(uuidString: String(text[range])) { found.insert(id) }
            }
        }
        return found
    }

    /// How many jars the configured records are using right now.
    static func inUseCount(records: [LuskoWebAppRecord]) -> Int {
        Set(records.flatMap { $0.environments.compactMap(\.dataStoreIdentifier) }).count
    }

    @MainActor
    static func sweep(records: [LuskoWebAppRecord]) async -> SweepResult {
        var result = SweepResult()
        result.keptInUse = inUseCount(records: records)

        let onDisk = await listIdentifiers()
        let kept = namedInUnreadableFiles(beside: LuskoConfigStore.shared.fileURL)
        for identifier in orphans(onDisk: onDisk, records: records, kept: kept) {
            do {
                // Per the WebKit announcement this FAILS if a live WKWebView
                // still uses the store, so the caller must have torn views down
                // first — and a failure is surfaced, not swallowed.
                try await WKWebsiteDataStore.remove(forIdentifier: identifier)
                result.removed.append(identifier)
            } catch {
                result.failed.append(identifier)
            }
        }
        return result
    }

    /// One line for a person. Never blank: "no text at all" is what a missing
    /// case looks like on screen.
    static func summary(of result: SweepResult) -> String {
        if !result.failed.isEmpty {
            return String(format: LuskoToolWords.text("%@ store(s) still in use and could not be removed"), "\(result.failed.count)")
        }
        if result.removed.isEmpty {
            return String(format: LuskoToolWords.text("No unused storage. %@ in use."), "\(result.keptInUse)")
        }
        return String(format: LuskoToolWords.text("Removed %@ unused store(s)."), "\(result.removed.count)")
    }
}
