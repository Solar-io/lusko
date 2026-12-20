// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The app side of the report sender: where the outbox lives, when it is retried, what the screenshot and
// the context contain. The pure parts are in the folder above and are covered by `--test-suite=lusko-report`.

import AppKit
import Foundation
import OSLog
import ScreenCaptureKit

@MainActor
final class LuskoReportCoordinator {
    static let shared = LuskoReportCoordinator()

    private var timer: Timer?
    private var flushing = false

    /// Nil in a build without the signing key: the window then offers the text fallback and nothing is uploaded.
    let sender: ReportSender? = {
        guard let config = ReportConfig.current(), let container = PrivateFileStore.containerURL else { return nil }
        let directory = container.appendingPathComponent("ReportOutbox", isDirectory: true)
        PrivateFileStore.createDirectory(at: directory)
        return ReportSender(config: config, outbox: ReportOutbox(directory: directory))
    }()

    var isConfigured: Bool { sender != nil }

    var appInfo: ReportAppInfo {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let model = FeedbackDiagnostics.current().macModel ?? "Mac"
        let commit = AppInfo.buildCommit.flatMap { $0.split(separator: " ").first.map(String.init) }
            ?? "build \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown")"
        return ReportAppInfo(app: ReportConfig.appName, appVersion: AppInfo.version, commit: commit,
                             platform: "macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion) (\(model))")
    }

    /// Error-level lines Lusko's own loggers wrote since launch (this process only), formatted for the preview.
    /// OSLogStore can take a moment, so callers run it off the main thread.
    nonisolated static func recentErrors() -> String {
        guard let store = try? OSLogStore(scope: .currentProcessIdentifier) else { return "" }
        let own = Set([Bundle.main.bundleIdentifier, "cloud.noet.lusko", LuskoConfigPaths.logSubsystem].compactMap { $0 })
        let entries = ((try? store.getEntries()) ?? AnySequence([])).compactMap { e -> ReportDiagnostics.Entry? in
            guard let log = e as? OSLogEntryLog, log.level.rawValue >= OSLogEntryLog.Level.error.rawValue,
                  own.contains(log.subsystem) else { return nil }
            return ReportDiagnostics.Entry(date: log.date, category: log.category, message: log.composedMessage)
        }
        return ReportDiagnostics.format(entries)
    }

    /// context.json: what the window lists, nothing more. `errors` is the previewed text, passed only when ticked.
    func context(errors: String?) -> [String: String] {
        let d = FeedbackDiagnostics.current()
        var c = ["appVersion": d.appVersion, "appBuild": d.appBuild, "macOS": d.macOS, "language": d.language, "updateChannel": d.updateChannel]
        if let model = d.macModel { c["macModel"] = model }
        return ReportDiagnostics.context(base: c, errors: errors ?? "", attach: errors != nil)
    }

    // MARK: Outbox retries

    /// Called at launch. Sends anything left from an offline session, then keeps checking while something waits.
    func start() {
        guard sender != nil, timer == nil else { return }
        flushSoon(after: 15)
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { _ in
            Task { @MainActor in LuskoReportCoordinator.shared.flushSoon(after: 0) }
        }
    }

    private func flushSoon(after seconds: TimeInterval) {
        guard let sender, !flushing, !sender.outbox.list().isEmpty else { return }
        flushing = true
        Task {
            if seconds > 0 { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
            _ = await sender.flush()
            self.flushing = false
        }
    }

    func submit(_ submission: ReportSubmission, errors: String?) async -> ReportSubmitOutcome? {
        guard let sender else { return nil }
        let outcome = await sender.submit(app: appInfo, submission: submission, context: context(errors: errors))
        if case .queued = outcome { start() }
        return outcome
    }
}

/// A Lusko window the person can pick as the screenshot's subject.
struct LuskoReportWindowChoice: Identifiable, Equatable {
    let id: Int // NSWindow.windowNumber
    let title: String
    /// What it is drawn from. Held weakly: a closed window just stops being offered.
    weak var window: NSWindow?

    static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.title == b.title }
}

/// The picture for a report.
///
/// WHICH WINDOW. Only Settings is ever picked for the person. Lusko's other windows (clipboard history, the Shelf,
/// Filer and its file lists, the menu panel) can show private content, so they are captured only when the person
/// chooses them in the window's picker. With no Settings window open, the subject is the report window itself.
///
/// HOW. AppKit draws the window's own views (`cacheDisplay` on the content view): no permission, and it draws SwiftUI
/// fully for a window that is on screen, but it can leave a covered or animating window partly blank, which is
/// detected and reported. ScreenCaptureKit draws exactly what the compositor shows, but needs Screen Recording; it
/// is used only after the person presses "Use Screen Recording", which is also the only place the system prompt is
/// triggered. If they decline, the AppKit picture stays and the window says so.
enum LuskoReportCapture {
    enum Quality: Equatable { case appKit, screenRecording }

    struct Result {
        var png: Data?
        var quality: Quality
        /// Shown under the preview when something is not as good as it could be.
        var note: String?
    }

    /// Visible, titled Lusko windows (not overlays, HUDs or the notch), Settings first.
    static func choices(settings: NSWindow?, report: NSWindow?) -> [LuskoReportWindowChoice] {
        var out: [LuskoReportWindowChoice] = []
        if let report { out.append(LuskoReportWindowChoice(id: report.windowNumber, title: LuskoReportStrings.thisWindow, window: report)) }
        for w in NSApp.orderedWindows where w !== report && w.isVisible && w.styleMask.contains(.titled)
            && w.frame.width > 80 && w.frame.height > 80 && w.level.rawValue < NSWindow.Level.popUpMenu.rawValue {
            let title = w === settings ? LuskoReportStrings.settingsWindow : (w.title.isEmpty ? LuskoReportStrings.otherWindow : w.title)
            out.append(LuskoReportWindowChoice(id: w.windowNumber, title: title, window: w))
        }
        // Settings, when open, goes first and is the default; the report window is the default otherwise.
        if let s = settings, let at = out.firstIndex(where: { $0.window === s }) { out.insert(out.remove(at: at), at: 0) }
        return out
    }

    @MainActor static func capture(_ window: NSWindow, useScreenRecording: Bool) async -> Result {
        guard useScreenRecording else { return appKit(window, note: nil) }
        if !CGPreflightScreenCaptureAccess() {
            _ = CGRequestScreenCaptureAccess() // the system prompt; returns at once
            return appKit(window, note: LuskoReportStrings.screenRecordingOff)
        }
        if let png = await screenCaptureKit(window) { return Result(png: png, quality: .screenRecording, note: nil) }
        return appKit(window, note: LuskoReportStrings.screenRecordingFailed)
    }

    private static func appKit(_ window: NSWindow, note: String?) -> Result {
        guard let png = png(of: window) else { return Result(png: nil, quality: .appKit, note: LuskoReportStrings.cannotDraw) }
        return Result(png: png, quality: .appKit, note: note)
    }

    @MainActor private static func screenCaptureKit(_ window: NSWindow) async -> Data? {
        let id = CGWindowID(window.windowNumber)
        let scale = window.backingScaleFactor
        let size = window.frame.size
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let target = content.windows.first(where: { $0.windowID == id }) else { return nil }
        let config = SCStreamConfiguration()
        config.width = Int(size.width * scale)
        config.height = Int(size.height * scale)
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        guard let image = try? await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(desktopIndependentWindow: target), configuration: config) else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    /// True when more than 1 in 100 sampled pixels is not near-white.
    static func hasContent(_ rep: NSBitmapImageRep) -> Bool {
        guard let data = rep.bitmapData, rep.samplesPerPixel >= 3 else { return true }
        let spp = rep.samplesPerPixel
        var sampled = 0, inked = 0
        for y in stride(from: 0, to: rep.pixelsHigh, by: 3) {
            let row = data + y * rep.bytesPerRow
            for x in stride(from: 0, to: rep.pixelsWide, by: 3) {
                let p = row + x * spp
                sampled += 1
                if p[0] < 240 || p[1] < 240 || p[2] < 240 { inked += 1 }
            }
        }
        return sampled > 0 && inked * 100 > sampled
    }

    static func png(of window: NSWindow) -> Data? {
        // The content view, not its frame view: measured in a VM, cacheDisplay on the frame view leaves SwiftUI blank,
        // on the content view it draws everything (the title bar is not part of the picture).
        guard let view = window.contentView else { return nil }
        let bounds = view.bounds
        guard bounds.width > 1, bounds.height > 1, let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        view.cacheDisplay(in: bounds, to: rep)
        // A window AppKit could not draw comes back plain white: not a screenshot.
        guard hasContent(rep) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}
