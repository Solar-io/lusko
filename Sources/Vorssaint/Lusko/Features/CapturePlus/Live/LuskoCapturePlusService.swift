// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G. The single owner of Capture+'s runtime state. APP-ONLY. `sync()` is
// upstream's binding contract verbatim: idempotent, lazy, main thread.
//
// This file is also `LuskoCapturePlusFeature`'s `sync()` witness, so
// `LuskoRegistry.bindings` reaches it with no upstream FeatureRuntime edit.
// Uninstalling the feature calls `sync()` with `isInstalled == false`, which
// releases the share gate and so puts upstream's share switches back.

import AppKit

extension LuskoCapturePlusFeature {
    static func sync() {
        MainActor.assumeIsolated { LuskoCapturePlusService.shared.sync() }
    }
}

/// The capture a Send hands over: the finished pixels and their scale.
struct LuskoSendSource {
    let image: CGImage
    let scale: CGFloat
}

@MainActor
final class LuskoCapturePlusService: ObservableObject {
    static let shared = LuskoCapturePlusService()

    /// Bumped on any change the Settings page should redraw.
    @Published private(set) var revision = 0

    private let gate = LuskoShareGate(store: LuskoConfigShareGateStore())
    private let resolver = LuskoFolderResolver.live

    private init() {}

    var isInstalled: Bool { AppFeature.capturePlus.isAvailable }

    var config: LuskoCapturePlusConfig {
        LuskoCapturePlusConfig(document: LuskoConfigStore.shared.document)
    }

    // MARK: sync (idempotent, lazy, main thread)

    /// The install state seen by the previous `sync()`, to notice an uninstall
    /// that happens while the app runs.
    private var wasInstalled: Bool?

    func sync() {
        gate.setActive(isInstalled && config.hideUpstreamShare)
        LuskoRulerHotkeyDriver.shared.sync(active: isInstalled)
        LuskoCaptureHotkeyDriver.shared.sync(active: isInstalled)
        LuskoCaptureAutomation.shared.sync()
        revision += 1
        let installedNow = isInstalled
        if wasInstalled == true, !installedNow { LuskoMegaService.shared.offerSessionRemovalAfterUninstall() }
        wasInstalled = installedNow
        // Nothing here touches the Keychain or the SDK: the session is first read
        // 30 s after launch (warm-up) or at the first MEGA action.
        if isInstalled, config.destinations.contains(where: { $0.kind == .mega }) {
            LuskoMegaService.shared.scheduleWarmUp()
        }
    }

    /// Asks the Settings page to redraw.
    func touch() { revision += 1 }

    // MARK: Settings

    func update(_ body: (inout LuskoCapturePlusConfig) -> Void) {
        LuskoConfigStore.shared.mutate { document in
            var config = LuskoCapturePlusConfig(document: document)
            body(&config)
            config.store(into: &document)
        }
        revision += 1
    }

    func setHideUpstreamShare(_ hide: Bool) {
        update { $0.hideUpstreamShare = hide }
        sync()
    }

    func addFolder(_ url: URL) {
        update { config in
            let ids = Set(config.destinations.map(\.id))
            let destination = LuskoLocalDestination.chosen(url, existingIDs: ids)
            config.destinations.append(.local(destination))
            if config.destinations.count == 1 { config.defaultDestination = destination.id }
        }
    }

    /// The user picked the folder again for a destination that went missing.
    func replaceFolder(id: String, with url: URL) {
        update { config in
            guard let index = config.destinations.firstIndex(where: { $0.id == id }),
                  case .local(var local) = config.destinations[index] else { return }
            local.path = url.path
            local.bookmark = try? url.bookmarkData()
            config.destinations[index] = .local(local)
        }
    }

    /// Adds a MEGA destination for a signed-in account. `folder` nil means the
    /// default folder, created on first use.
    func addMega(account: String, folder: LuskoMegaFolder?, exportLink: Bool) {
        update { config in
            let ids = Set(config.destinations.map(\.id))
            var number = 1
            while ids.contains("mega-\(number)") { number += 1 }
            let path = folder?.path ?? LuskoMegaDestination.defaultFolderPath
            let destination = LuskoMegaDestination(
                id: "mega-\(number)", label: "MEGA \(path)", account: LuskoMegaKeychainSpec.account(forEmail: account),
                folderHandle: folder?.handle, folderPath: path, exportLink: exportLink)
            config.destinations.append(.mega(destination))
            if config.destinations.count == 1 { config.defaultDestination = destination.id }
        }
    }

    func setMegaExport(id: String, enabled: Bool) {
        update { config in
            guard let index = config.destinations.firstIndex(where: { $0.id == id }),
                  case .mega(var mega) = config.destinations[index] else { return }
            mega.exportLink = enabled
            config.destinations[index] = .mega(mega)
        }
    }

    /// The user picked the MEGA folder again (the old one is gone).
    func replaceMegaFolder(id: String, with folder: LuskoMegaFolder) {
        update { config in
            guard let index = config.destinations.firstIndex(where: { $0.id == id }),
                  case .mega(var mega) = config.destinations[index] else { return }
            mega.folderHandle = folder.handle
            mega.folderPath = folder.path
            mega.label = "MEGA \(folder.path)"
            config.destinations[index] = .mega(mega)
        }
    }

    func remove(id: String) {
        var removedAccount: String?
        var stillUsed = false
        update { config in
            if case .mega(let mega)? = config.destinations.first(where: { $0.id == id }) { removedAccount = mega.account }
            config.destinations.removeAll { $0.id == id }
            if config.defaultDestination == id { config.defaultDestination = nil }
            if let removedAccount {
                stillUsed = config.destinations.contains { destination in
                    if case .mega(let other) = destination { return other.account == removedAccount }
                    return false
                }
            }
        }
        // The last destination for an account takes its stored session with it.
        if let removedAccount, !stillUsed {
            Task { await LuskoMegaService.shared.signOut(account: removedAccount) }
        }
    }

    func setAutomationEnabled(_ on: Bool) {
        update { $0.automation.enabled = on }
        sync()
    }

    func setAutomationAllowSend(_ on: Bool) {
        update { $0.automation.allowSend = on }
    }

    func setOutputFormat(_ format: LuskoOutputFormat) {
        update { $0.output.format = format }
    }

    func setJPEGQuality(_ quality: Double) {
        update { $0.output.jpegQuality = LuskoOutputFormat.clampedQuality(quality) }
    }

    func setOCRJoinLines(_ on: Bool) {
        update { $0.output.ocrJoinLines = on }
    }

    func setWindowShadow(_ mode: LuskoWindowShadow) {
        update { $0.windowShadow = mode }
    }

    func setAutoScroll(_ on: Bool) {
        update { $0.scrolling.automatic = on }
    }

    func setScrollReverse(_ on: Bool) {
        update { $0.scrolling.reverse = on }
    }

    func setScrollHeightCap(_ pixels: Int) {
        update { $0.scrolling.heightCap = LuskoScrollLimits.clampedHeightCap(pixels) }
    }

    func setDefault(id: String) {
        update { $0.defaultDestination = id }
    }

    func resolution(of local: LuskoLocalDestination) -> LuskoFolderResolution {
        resolver.resolve(local)
    }

    // MARK: Send

    /// Sends the capture to `destination`. The picture is encoded (PNG or JPEG, per the output setting) and written off
    /// the main thread; the result is reported on the main thread. Nothing is
    /// ever written anywhere but the destination's own folder.
    /// `completion` (G4: scripted sends) hears the outcome once, on the main thread,
    /// after the HUD and any config update. The menu callers pass none.
    func send(_ source: LuskoSendSource, to destination: LuskoDestination,
              completion: ((LuskoSendOutcome) -> Void)? = nil) {
        guard isInstalled else {
            completion?(.failed(.noImage))
            return
        }
        let strings = FeatureStrings.screenshot(L10n.shared.language)
        let defaults = UserDefaults.standard
        let pattern = defaults.string(forKey: DefaultsKey.screenshotFileNamePattern) ?? ""
        var consumedNumber: Int?
        var number = 0
        if ScreenshotSupport.fileNamePatternUsesNumber(pattern.trimmingCharacters(in: .whitespacesAndNewlines)) {
            number = defaults.integer(forKey: DefaultsKey.screenshotFileNumberNext)
            consumedNumber = number
            defaults.set(number + 1, forKey: DefaultsKey.screenshotFileNumberNext)
        }
        let now = Date()
        // G5: the file's format is the output setting (PNG unless changed).
        let output = config.output
        let name = LuskoSendNaming.fileName(
            pattern: pattern,
            defaultName: ScreenshotSupport.fileName(prefix: strings.fileNamePrefix, date: now,
                                                    fileExtension: output.format.fileExtension),
            date: now, number: number, fileExtension: output.format.fileExtension)
        let resolver = self.resolver

        if case .mega(let mega) = destination {
            sendToMega(source, mega: mega, name: name, output: output,
                       consumedNumber: consumedNumber, completion: completion)
            return
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result: (outcome: LuskoSendOutcome, refreshed: LuskoLocalDestination?)
            if let data = LuskoImageEncoder.data(from: source.image, scale: source.scale,
                                                 format: output.format, quality: output.jpegQuality) {
                result = LuskoSendFlow.send(
                    to: destination, data: data, preferredName: name, resolver: resolver,
                    makeSink: { LuskoFolderSink(folder: $0) })
            } else {
                result = (.failed(.noImage), nil)
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.finish(result.outcome, destination: destination,
                                refreshed: result.refreshed, consumedNumber: consumedNumber)
                    completion?(result.outcome)
                }
            }
        }
    }

    private func sendToMega(_ source: LuskoSendSource, mega: LuskoMegaDestination, name: String,
                            output: LuskoOutputSettings, consumedNumber: Int?, completion: ((LuskoSendOutcome) -> Void)?) {
        guard LuskoMegaClientFactory.sdkLinked else {
            finish(.failed(.mega(.sdkNotLinked)), destination: .mega(mega), refreshed: nil, consumedNumber: consumedNumber)
            completion?(.failed(.mega(.sdkNotLinked)))
            return
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let encoded = LuskoImageEncoder.data(from: source.image, scale: source.scale,
                                                 format: output.format, quality: output.jpegQuality)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    guard let encoded else {
                        self.finish(.failed(.noImage), destination: .mega(mega), refreshed: nil, consumedNumber: consumedNumber)
                        completion?(.failed(.noImage))
                        return
                    }
                    LuskoMegaService.shared.send(imageData: encoded, name: name, to: mega) { outcome, updated in
                        MainActor.assumeIsolated {
                            self.finishMega(outcome, updated: updated, consumedNumber: consumedNumber)
                            completion?(outcome)
                        }
                    }
                }
            }
        }
    }

    private func finishMega(_ outcome: LuskoSendOutcome, updated: LuskoMegaDestination?, consumedNumber: Int?) {
        if let updated {
            update { config in
                if let index = config.destinations.firstIndex(where: { $0.id == updated.id }) {
                    config.destinations[index] = .mega(updated)
                }
            }
        }
        switch outcome {
        case .uploaded(let folderPath, let link):
            if let link {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(link, forType: .string)
                QuickToolHUD.show(icon: "link", message: LuskoCapturePlusStrings.megaCopied)
            } else {
                QuickToolHUD.show(icon: "icloud.and.arrow.up",
                                  message: String(format: LuskoCapturePlusStrings.megaUploadedFormat, folderPath))
            }
        case .failed(.mega(.cancelled)):
            if let consumedNumber { ScreenshotService.rewindNumberSequence(toReuse: consumedNumber) }
        case .failed(let failure):
            if let consumedNumber { ScreenshotService.rewindNumberSequence(toReuse: consumedNumber) }
            NSSound.beep()
            QuickToolHUD.show(icon: "exclamationmark.triangle",
                              message: String(format: LuskoCapturePlusStrings.sendFailedFormat,
                                              LuskoCapturePlusStrings.reason(failure)))
        case .saved:
            break
        }
    }

    private func finish(_ outcome: LuskoSendOutcome, destination: LuskoDestination,
                        refreshed: LuskoLocalDestination?, consumedNumber: Int?) {
        if let refreshed {
            update { config in
                if let index = config.destinations.firstIndex(where: { $0.id == refreshed.id }) {
                    config.destinations[index] = .local(refreshed)
                }
            }
        }
        switch outcome {
        case .saved(let url):
            QuickToolHUD.show(icon: "folder",
                              message: String(format: LuskoCapturePlusStrings.sentFormat,
                                              url.deletingLastPathComponent().lastPathComponent))
        case .failed(let failure):
            if let consumedNumber { ScreenshotService.rewindNumberSequence(toReuse: consumedNumber) }
            NSSound.beep()
            QuickToolHUD.show(icon: "exclamationmark.triangle",
                              message: String(format: LuskoCapturePlusStrings.sendFailedFormat,
                                              LuskoCapturePlusStrings.reason(failure)))
        case .uploaded:
            break   // only MEGA produces this; see finishMega
        }
    }
}

// MARK: - History seam

extension RecentCaptureService {
    /// The full-resolution capture behind a history entry, for Send. Reads the
    /// cached PNG; nil for a recording or a file that no longer reads.
    func luskoSendSource(for entry: RecentCaptureEntry) -> LuskoSendSource? {
        guard let capture = loadScreenshot(entry) else { return nil }
        return LuskoSendSource(image: capture.image, scale: capture.scale)
    }
}
