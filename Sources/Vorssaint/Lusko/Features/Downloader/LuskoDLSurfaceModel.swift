// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, D3. What the Downloader panel section and Settings page SHOW, decided without drawing
// anything (docs/lusko/WPI-DOWNLOADER.md §5 D3). Same split as Cloud Mount's
// `LuskoCloudSurfaceModel`: the SwiftUI in `Surface/` reads these values and never decides a
// label, a tone or which buttons a row has.
//
// Status is an outline tag in Cloud Mount's tones (`LuskoCloudTone`), so the two features look
// like one app. Colour appears only where it means something: progress in the accent, done in
// green, paused in amber, failed in red; queued and cancelled stay neutral.
//
// THUMBNAILS. Spec §4.5 allows no network access from Lusko other than the child process and the
// engine update check, so the remote thumbnail URL a probe returns is NOT fetched by the UI.
// `thumbnailFile` is set only for a local `file:` URL (a later slice can have yt-dlp write the
// thumbnail beside the video); everything else draws a glyph tile.
//
// TEST-LINKED and PURE.

import Foundation

enum LuskoDLRowAction: String, Equatable, Sendable, CaseIterable {
    case pause, resume, cancel, retry, reveal, remove, grantAccess

    var title: String { LuskoDLStrings.actionTitle(self) }
    var symbolName: String {
        switch self {
        case .pause:  return "pause.fill"
        case .resume: return "play.fill"
        case .cancel: return "xmark"
        case .retry:  return "arrow.clockwise"
        case .reveal: return "magnifyingglass"
        case .remove: return "trash"
        case .grantAccess: return "lock.open"
        }
    }
}

struct LuskoDLRow: Equatable, Identifiable, Sendable {
    let id: UUID
    let title: String
    /// True when `title` is the link because the probe has not named the video yet.
    let titleIsURL: Bool
    /// Site and format: "youtube.com · 1080p".
    let source: String
    let tag: LuskoCloudTag
    /// The line under the title: speed and ETA, what is happening, the failure, or where it went.
    let detail: String?
    let detailTone: LuskoCloudTone
    /// A bar is drawn when true. `fraction` nil draws an indeterminate bar.
    let showsProgress: Bool
    let fraction: Double?
    /// "42%", only when a fraction is known and bytes are moving or paused.
    let percentText: String?
    let actions: [LuskoDLRowAction]
    let isAudio: Bool
    let thumbnailFile: String?
    let outputPath: String?
    /// The Downloader window's split of `detail` (docs/design/apps, transfer list): "1.4 of 2.2 GB · 64%" on the
    /// left of the bar, "9.8 MB/s · about 1 min left" on the right. Nil when that half is not known.
    var amountLine: String? = nil
    var rateLine: String? = nil
    /// The window's step line while there is no byte count: "Reading the page", "Downloading", "Extracting the
    /// audio", "Done", with `stepIndex` the current one. Empty when the row shows a bar with figures instead.
    var steps: [String] = []
    var stepIndex: Int? = nil
    /// Which of the window's four groups the row sits in.
    var group: LuskoDLGroupKind = .waiting
}

/// The Downloader window's four groups, in the order they are shown.
enum LuskoDLGroupKind: String, Equatable, Sendable, CaseIterable {
    case downloading, waiting, needsYou, done

    var title: String {
        switch self {
        case .downloading: return "Downloading"
        case .waiting: return "Waiting"
        case .needsYou: return "Needs you"
        case .done: return "Done"
        }
    }

    static func of(_ state: LuskoDLJob.State) -> LuskoDLGroupKind {
        switch state {
        case .probing, .downloading, .processing: return .downloading
        case .queued, .paused: return .waiting
        case .failed: return .needsYou
        case .done, .cancelled: return .done
        }
    }
}

struct LuskoDLGroup: Equatable, Identifiable, Sendable {
    let kind: LuskoDLGroupKind
    let rows: [LuskoDLRow]
    var id: LuskoDLGroupKind { kind }
}

enum LuskoDLAvailability: Equatable, Sendable {
    case ready
    case engineMissing
}

struct LuskoDLPage: Equatable, Sendable {
    var availability: LuskoDLAvailability
    /// "2 downloading, 1 queued". Empty when the queue is empty.
    var headline: String
    var rows: [LuskoDLRow]
    var canAdd: Bool
    /// One plain line when there is nothing to list.
    var emptyMessage: String?
    /// Finished rows (done, failed or cancelled) that "Clear finished" would remove.
    var finishedCount: Int
    /// The window's groups: the same rows as `rows`, in the same order within each group; empty groups left out.
    var groups: [LuskoDLGroup] = []
    /// "14.2 MB/s": every running download's speed added up, for the window's title bar. Nil when nothing moves.
    var totalSpeed: String? = nil
    /// The links already in the list, so the window does not offer to download one twice.
    var links: Set<String> = []
}

enum LuskoDLSurface {
    static func page(jobs: [LuskoDLJob], engineAvailable: Bool, home: String) -> LuskoDLPage {
        let rows = ordered(jobs).map { row(for: $0, home: home) }
        return LuskoDLPage(
            availability: engineAvailable ? .ready : .engineMissing,
            headline: headline(jobs),
            rows: rows,
            canAdd: engineAvailable,
            emptyMessage: jobs.isEmpty ? (engineAvailable ? LuskoDLStrings.emptyQueue : nil) : nil,
            finishedCount: jobs.filter { $0.state.isFinal }.count,
            groups: groups(rows),
            totalSpeed: totalSpeed(jobs),
            links: Set(jobs.map(\.url)))
    }

    /// The window's four groups, keeping `rows`' order inside each.
    static func groups(_ rows: [LuskoDLRow]) -> [LuskoDLGroup] {
        LuskoDLGroupKind.allCases.compactMap { kind in
            let members = rows.filter { $0.group == kind }
            return members.isEmpty ? nil : LuskoDLGroup(kind: kind, rows: members)
        }
    }

    /// Every downloading job's speed added up: "14.2 MB/s". Nil when nothing reports a speed.
    static func totalSpeed(_ jobs: [LuskoDLJob]) -> String? {
        let total = jobs.filter { $0.state == .downloading }.compactMap { $0.progress?.bytesPerSecond }
            .filter { $0.isFinite && $0 > 0 }.reduce(0, +)
        guard total > 0 else { return nil }
        return ByteCountFormatter.string(fromByteCount: Int64(total), countStyle: .file) + "/s"
    }

    /// "1.4 of 2.2 GB · 64%": what has arrived, out of what, when the size is known.
    static func amountLine(_ progress: LuskoDLProgress?) -> String? {
        guard let progress, let total = progress.totalBytes, total > 0 else { return nil }
        let done = ByteCountFormatter.string(fromByteCount: progress.downloadedBytes, countStyle: .file)
        let whole = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
        let doneParts = done.split(separator: " "), wholeParts = whole.split(separator: " ")
        let left = doneParts.count == 2 && doneParts.last == wholeParts.last ? String(doneParts[0]) : done
        let percent = progress.fraction.map { " · \(Int(($0 * 100).rounded(.down)))%" } ?? ""
        return "\(left) of \(whole)\(percent)"
    }

    /// "9.8 MB/s · about 1 min left". Nil when neither is known.
    static func rateLine(_ progress: LuskoDLProgress?) -> String? {
        guard let progress else { return nil }
        var parts: [String] = []
        if let speed = progress.bytesPerSecond, speed.isFinite, speed > 0 {
            parts.append(ByteCountFormatter.string(fromByteCount: Int64(speed), countStyle: .file) + "/s")
        }
        if let eta = progress.etaSeconds, eta >= 0 {
            if eta < 60 {
                parts.append("under a minute left")
            } else if eta < 3600 {
                parts.append("about \(Int((Double(eta) / 60).rounded())) min left")
            } else {
                parts.append("about \(eta / 3600) h \((eta % 3600) / 60) min left")
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The step line for a row with no byte count yet (or none any more): which of the four steps it is on.
    static func steps(state: LuskoDLJob.State, isAudio: Bool) -> (titles: [String], index: Int)? {
        let titles = [LuskoDLStrings.detailProbing, LuskoDLStrings.tagDownloading,
                      isAudio ? LuskoDLStrings.detailExtractingAudio : LuskoDLStrings.detailMerging, LuskoDLStrings.tagDone]
        switch state {
        case .probing: return (titles, 0)
        case .processing: return (titles, 2)
        default: return nil
        }
    }

    /// Newest first. Running jobs (probing, downloading, processing) stay above everything else so
    /// they are never pushed past the panel's row limit by newer finished entries; within each group
    /// the most recently added is on top. The queue stores oldest first, so a tie on the timestamp
    /// falls back to the later position.
    static func ordered(_ jobs: [LuskoDLJob]) -> [LuskoDLJob] {
        jobs.enumerated().sorted { lhs, rhs in
            if lhs.element.state.isActive != rhs.element.state.isActive { return lhs.element.state.isActive }
            if lhs.element.addedAt != rhs.element.addedAt { return lhs.element.addedAt > rhs.element.addedAt }
            return lhs.offset > rhs.offset
        }.map(\.element)
    }

    /// Counts in the order a person cares about: what is moving, what waits, what needs them.
    static func headline(_ jobs: [LuskoDLJob]) -> String {
        let active = jobs.filter { $0.state.isActive }.count
        let queued = jobs.filter { $0.state == .queued }.count
        let paused = jobs.filter { $0.state == .paused }.count
        let failed = jobs.filter { $0.state == .failed }.count
        let done = jobs.filter { $0.state == .done }.count
        var parts: [String] = []
        if active > 0 { parts.append("\(active) downloading") }
        if queued > 0 { parts.append("\(queued) queued") }
        if paused > 0 { parts.append("\(paused) paused") }
        if failed > 0 { parts.append("\(failed) failed") }
        if parts.isEmpty, done > 0 { parts.append(done == 1 ? "1 download finished" : "\(done) downloads finished") }
        return parts.joined(separator: ", ")
    }

    static func row(for job: LuskoDLJob, home: String) -> LuskoDLRow {
        let named = job.title.map { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? false
        let choice = LuskoDLFormatChoice(mode: job.options.mode)
        let isAudio = choice?.isAudioOnly ?? false
        let site = host(of: job.url)
        let source = [site, choice?.shortTitle].compactMap { $0 }.joined(separator: " · ")
        let fraction = job.progress?.fraction
        let percent = fraction.map { "\(Int(($0 * 100).rounded(.down)))%" }

        var detail: String?
        var detailTone = LuskoCloudTone.neutral
        var showsProgress = false
        var shownFraction: Double?
        var percentText: String?
        let tag: LuskoCloudTag
        let actions: [LuskoDLRowAction]

        switch job.state {
        case .queued:
            tag = LuskoCloudTag(text: LuskoDLStrings.tagQueued, tone: .neutral)
            detail = LuskoDLStrings.detailQueued
            actions = [.pause, .cancel]
        case .probing:
            tag = LuskoCloudTag(text: LuskoDLStrings.tagStarting, tone: .progress)
            detail = LuskoDLStrings.detailProbing
            showsProgress = true
            actions = [.pause, .cancel]
        case .downloading:
            tag = LuskoCloudTag(text: LuskoDLStrings.tagDownloading, tone: .progress)
            let rate = job.progress.map(LuskoDLProgressParser.describe) ?? ""
            detail = rate.isEmpty ? LuskoDLStrings.detailConnecting : rate
            showsProgress = true
            shownFraction = fraction
            percentText = percent
            actions = [.pause, .cancel]
        case .processing:
            tag = LuskoCloudTag(text: LuskoDLStrings.tagFinishing, tone: .progress)
            detail = isAudio ? LuskoDLStrings.detailExtractingAudio : LuskoDLStrings.detailMerging
            showsProgress = true
            actions = [.pause, .cancel]
        case .paused:
            tag = LuskoCloudTag(text: LuskoDLStrings.tagPaused, tone: .caution)
            detail = percent.map(LuskoDLStrings.pausedAt) ?? LuskoDLStrings.detailPaused
            if fraction != nil {
                showsProgress = true
                shownFraction = fraction
                percentText = percent
            }
            actions = [.resume, .cancel]
        case .done:
            tag = LuskoCloudTag(text: LuskoDLStrings.tagDone, tone: .positive)
            let folder = job.outputPath.map { ($0 as NSString).deletingLastPathComponent } ?? job.options.destination
            detail = LuskoDLStrings.savedTo(LuskoDLSettings.folderName(LuskoDLSettings.storedForm(of: folder, home: home)))
            actions = job.outputPath == nil ? [.remove] : [.reveal, .remove]
        case .failed:
            let failure = job.failure ?? .other
            tag = LuskoCloudTag(text: LuskoDLStrings.tagFailed, tone: .critical)
            detail = failure.reason(browser: job.options.browser,
                                    host: URL(string: job.url).flatMap { LuskoDLRenderedHosts.baseHost(of: $0) })
            // What yt-dlp said, under the reason. Already sanitized when it was stored.
            if let more = job.failureDetail, !more.isEmpty { detail = (detail ?? "") + "\n" + more }
            detailTone = .critical
            // macOS blocks reading another app's data without a prompt; the fix is one switch in Full Disk Access.
            let grant: [LuskoDLRowAction] = failure == .cookiesUnreadable && job.options.browser != nil ? [.grantAccess] : []
            actions = grant + (failure.isRetryable ? [.retry, .remove] : [.remove])
        case .cancelled:
            tag = LuskoCloudTag(text: LuskoDLStrings.tagCancelled, tone: .neutral)
            detail = nil
            actions = [.retry, .remove]
        }

        let stepLine = steps(state: job.state, isAudio: isAudio)
        let moving = job.state == .downloading
        return LuskoDLRow(
            id: job.id,
            title: named ? job.title! : displayURL(job.url),
            titleIsURL: !named,
            source: source,
            tag: tag,
            detail: detail,
            detailTone: detailTone,
            showsProgress: showsProgress,
            fraction: shownFraction,
            percentText: percentText,
            actions: actions,
            isAudio: isAudio,
            thumbnailFile: localThumbnail(job.thumbnail),
            outputPath: job.state == .done ? job.outputPath : nil,
            amountLine: moving ? amountLine(job.progress) : nil,
            rateLine: moving ? rateLine(job.progress) : nil,
            steps: stepLine?.titles ?? [],
            stepIndex: stepLine?.index,
            group: LuskoDLGroupKind.of(job.state))
    }

    /// The link to offer at the top of the window, or nil: a link that was just copied, that Lusko would take,
    /// that is not already in the list or in the field, and that the person has not dismissed. The window reads
    /// the pasteboard only while it is open and only when the pasteboard's change count moves.
    static func clipboardOffer(text: String?, changeCount: Int, dismissedChangeCount: Int?, links: Set<String>,
                               fieldText: String) -> String? {
        guard changeCount != dismissedChangeCount, let text else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard case .success(let url) = LuskoDLInput.validate(trimmed) else { return nil }
        let link = url.absoluteString
        let field = fieldText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !links.contains(link), !links.contains(trimmed), field != trimmed, field != link else { return nil }
        return link
    }

    /// "youtube.com" from "https://www.youtube.com/watch?v=…". nil when there is no host.
    static func host(of url: String) -> String? {
        guard let host = URLComponents(string: url)?.host?.lowercased(), !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// The link without its scheme, for a row that has no title yet.
    static func displayURL(_ url: String) -> String {
        for prefix in ["https://", "http://"] where url.lowercased().hasPrefix(prefix) {
            var rest = String(url.dropFirst(prefix.count))
            if rest.lowercased().hasPrefix("www.") { rest = String(rest.dropFirst(4)) }
            return rest
        }
        return url
    }

    /// Only a local file is ever drawn (see THUMBNAILS above).
    static func localThumbnail(_ text: String?) -> String? {
        guard let text, let url = URL(string: text), url.isFileURL, url.path.hasPrefix("/") else { return nil }
        return url.path
    }

    /// The inline message under the add field, or nil when the text is a link Lusko will take.
    /// Empty text gives nil too: an empty field is not an error until Add is pressed.
    static func addMessage(for text: String, submitted: Bool) -> String? {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return submitted ? LuskoDLStrings.pasteFirst : nil
        }
        if case .failure(let reason) = LuskoDLInput.validate(text) { return reason.message }
        return nil
    }
}
