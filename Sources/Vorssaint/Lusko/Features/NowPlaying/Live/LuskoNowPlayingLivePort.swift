// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Now Playing's boundary to the real players, and to the pictures of their covers. APP-ONLY.

import AppKit
import ImageIO

extension NotchMusicAutomation.Target {
    init?(running app: NSRunningApplication) {
        guard !app.isTerminated, let bundleIdentifier = app.bundleIdentifier, let bundleURL = app.bundleURL else { return nil }
        pid = app.processIdentifier
        self.bundleIdentifier = bundleIdentifier
        self.bundleURL = bundleURL
        launched = app.launchDate
    }
}

/// Used from the service's own queue, never from the main thread: an event waits for the player's answer.
final class LuskoNowPlayingLivePort: LuskoNowPlayingPort, @unchecked Sendable {
    /// Seconds. A player that hangs is not asked again before the next look.
    private static let patience = 1.5

    /// Each installed app's dictionary, read once per copy of the app.
    private var dictionaries: [URL: (launched: Date?, capabilities: NotchMusicAutomationCapabilities?)] = [:]

    private func target(_ app: LuskoNowPlayingApp) -> NotchMusicAutomation.Target? {
        NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleIdentifier)
            .first { !$0.isTerminated }.flatMap(NotchMusicAutomation.Target.init(running:))
    }

    func isInstalled(_ app: LuskoNowPlayingApp) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleIdentifier) != nil
    }

    func isRunning(_ app: LuskoNowPlayingApp) -> Bool { target(app) != nil }

    func access(to app: LuskoNowPlayingApp) -> LuskoNowPlayingAccess {
        guard let target = target(app) else { return .unknown }
        switch NotchMusicAutomation.access(to: target) {
        case .granted: return .granted
        case .consent: return .ask
        case .denied: return .denied
        case .unavailable: return .unknown
        }
    }

    func capabilities(of app: LuskoNowPlayingApp) -> NotchMusicAutomationCapabilities? {
        guard let target = target(app) else { return nil }
        // A new launch may be a new version of the app at the same address.
        if let known = dictionaries[target.bundleURL], known.launched == target.launched { return known.capabilities }
        let capabilities = NotchMusicAutomationCapabilities.load(bundleURL: target.bundleURL)
        dictionaries[target.bundleURL] = (target.launched, capabilities)
        return capabilities
    }

    func send(_ request: LuskoNowPlayingRequest, to app: LuskoNowPlayingApp) -> LuskoNowPlayingReply {
        guard let target = target(app), let event = request.event(pid: target.pid) else { return .failed(-600) }
        do {
            return LuskoNowPlayingReply(try event.sendEvent(options: [.waitForReply, .neverInteract, .dontRecord],
                                                            timeout: Self.patience))
        } catch {
            return .failed((error as NSError).code)
        }
    }
}

/// The cover on screen, with the colour the card takes from it.
struct LuskoNowPlayingCover: Equatable {
    /// The song it belongs to (`LuskoNowPlayingService.coverID`).
    let id: String
    let image: NSImage
    let average: LuskoPlayerTint.RGB?

    /// Decodes a picture no larger than it is ever drawn. The header is read first, so a picture that claims an absurd
    /// size is never opened.
    init?(id: String, data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
              let header = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = header[kCGImagePropertyPixelWidth] as? Int, let height = header[kCGImagePropertyPixelHeight] as? Int,
              LuskoNowPlayingCovers.accepts(width: width, height: height),
              let bitmap = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceThumbnailMaxPixelSize: LuskoNowPlayingCovers.keptSide,
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceShouldCache: false,
              ] as [CFString: Any] as CFDictionary) else { return nil }
        self.id = id
        image = NSImage(cgImage: bitmap, size: NSSize(width: bitmap.width, height: bitmap.height))
        average = LuskoPlayerArtworkColour.average(of: image)
    }

    private init(id: String, image: NSImage, average: LuskoPlayerTint.RGB?) {
        self.id = id
        self.image = image
        self.average = average
    }

    /// The same picture for another song of the album.
    func reused(for id: String) -> LuskoNowPlayingCover { LuskoNowPlayingCover(id: id, image: image, average: average) }

    static func == (a: LuskoNowPlayingCover, b: LuskoNowPlayingCover) -> Bool { a.id == b.id && a.image === b.image }
}

/// Spotify's covers. The Player's guarded download with Spotify's image hosts: https only, no cookies, no redirect to
/// anywhere else, and no more bytes than its limit.
enum LuskoNowPlayingCoverDownload {
    private static let session = LuskoPlayerArtwork.guardedSession(hosts: LuskoNowPlayingCovers.spotifyHosts)

    static func data(from url: URL) async -> Data? {
        await LuskoPlayerArtwork.fetchBounded(url, session: session)?.data
    }
}
