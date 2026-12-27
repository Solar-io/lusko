// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I. English copy for the Downloader. Foundation only, so the test binary can pin the
// wording. Failure reasons are written for a person, not for a log: they say what happened and
// what to try, and never quote the tool's raw output.

import Foundation

enum LuskoDLStrings {
    static let title = "Downloader"
    static let summary =
        "Download videos and audio from web pages into a folder you choose. Powered by yt-dlp and ffmpeg, which run only while a download is active."

    static let helperMissing = "Downloader unavailable: yt-dlp or ffmpeg is missing from this build"
    static let helperReady = "Download engine ready"

    // Panel and Settings page (D3)
    static let addPlaceholder = "Paste a video link"
    static let addButton = "Download"
    static let pasteButton = "Paste link"
    static let pasteFirst = "Paste a link to a video page first."
    static let formatLabel = "Format"
    static let saveToLabel = "Save to"
    static let chooseFolder = "Choose…"
    static let chooseFolderPrompt = "Save Here"
    static let chooseFolderMessage = "Choose the folder downloads are saved into."
    static let homeFolder = "Home"
    static let emptyQueue = "Nothing downloading. Paste a link to start."
    static let engineMissingTitle = "Downloads are unavailable in this build"
    static let engineMissingDetail = "This copy of Lusko was built without yt-dlp and ffmpeg, so it cannot download. Install a full build of Lusko to use the Downloader."
    static let clearFinished = "Clear finished"
    static let clearPast = "Clear past downloads"
    static let clearPastHelp = "Takes finished and failed downloads off this list. Your downloaded files stay."
    static let openSettings = "Settings…"
    static let defaultsSection = "Defaults"
    static let queueSection = "Downloads"
    static let defaultsFootnote = "New downloads use these. Files are saved with plain ASCII names, and a paused or interrupted download picks up where it stopped."

    static func moreInSettings(_ count: Int) -> String {
        count == 1 ? "1 more download. Show all…" : "\(count) more downloads. Show all…"
    }

    // Tags (outline, upper-cased by the view)
    static let tagQueued = "Queued"
    static let tagStarting = "Starting"
    static let tagDownloading = "Downloading"
    static let tagFinishing = "Finishing"
    static let tagPaused = "Paused"
    static let tagDone = "Done"
    static let tagFailed = "Failed"
    static let tagCancelled = "Cancelled"

    // Row detail lines
    static let detailQueued = "Waiting for a free slot"
    static let detailProbing = "Reading the page"
    static let detailConnecting = "Connecting"
    static let detailMerging = "Merging video and audio"
    static let detailExtractingAudio = "Extracting the audio"
    static let detailPaused = "Paused"
    static func pausedAt(_ percent: String) -> String { "Paused at \(percent)" }
    static func savedTo(_ folder: String) -> String { "Saved to \(folder)" }

    static func actionTitle(_ action: LuskoDLRowAction) -> String {
        switch action {
        case .pause:  return "Pause"
        case .resume: return "Resume"
        case .cancel: return "Cancel"
        case .retry:  return "Try Again"
        case .reveal: return "Show in Finder"
        case .remove: return "Remove from List"
        case .grantAccess: return "Open Full Disk Access"
        }
    }

    static func formatTitle(_ choice: LuskoDLFormatChoice) -> String {
        switch choice {
        case .best:       return "Best available"
        case .height2160: return "Up to 4K (2160p)"
        case .height1440: return "Up to 1440p"
        case .height1080: return "Up to 1080p"
        case .height720:  return "Up to 720p"
        case .height480:  return "Up to 480p"
        case .audioM4A:   return "Audio only, M4A"
        case .audioMP3:   return "Audio only, MP3"
        case .audioOpus:  return "Audio only, Opus"
        }
    }

    static func formatShortTitle(_ choice: LuskoDLFormatChoice) -> String {
        switch choice {
        case .best:       return "Best"
        case .height2160: return "4K"
        case .height1440: return "1440p"
        case .height1080: return "1080p"
        case .height720:  return "720p"
        case .height480:  return "480p"
        case .audioM4A:   return "M4A audio"
        case .audioMP3:   return "MP3 audio"
        case .audioOpus:  return "Opus audio"
        }
    }

    // Failure reasons (LuskoDLFailure.reason)
    static let unsupportedURL = "This site or page is not supported."
    static let loginRequired = "This video needs you to be signed in, or it is private."
    static let geoBlocked = "This video is not available in your region."
    static let network = "The download could not reach the site. Check your connection and try again."
    static let siteRefused = "The site refused to send the video (HTTP 403). This is not your connection. Try again later."
    static let jsRuntimeMissing = "Lusko could not run the check this site requires before it sends the video."
    static let ffmpegMissing = "Lusko's ffmpeg helper could not be found, so the video could not be merged."
    static let unavailable = "This video has been removed or is no longer available."
    static let engineMissing = "The download engine is not installed in this build."
    static let drmProtected = "This is protected (DRM), so Lusko cannot download it."
    static let other = "The download failed."

    // Input rejections
    static let notHTTP = "Only http and https links can be downloaded."
    static let badURL = "That does not look like a valid link."
    static let badDestination = "Choose a folder to save into."

    static func quitMessage(running: Int) -> String {
        running == 1
            ? "1 download is still running. Quit anyway? It will continue the next time Lusko runs."
            : "\(running) downloads are still running. Quit anyway? They will continue the next time Lusko runs."
    }
}
