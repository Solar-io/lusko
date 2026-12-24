// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Combine
import SwiftUI

/// The floating permission guide: a small non-activating card that appears
/// when a permission request sends the person to System Settings, walks them
/// through the three steps and notices the grant by itself (the app's
/// permission refresh already observes it). The trip to System Settings and
/// back is where most people give up; this card keeps them company.
///
/// Nothing exists while the card is hidden: the window, the hosting view and
/// the Combine subscription are created on show and released on dismiss.
final class PermissionGuideOverlay {
    static let shared = PermissionGuideOverlay()

    /// Onboarding walks the person through permissions with its own UI, so
    /// the floating card stays out of its way.
    static var suppressed = false

    private var panel: NSPanel?
    private var grantWatcher: AnyCancellable?
    private var dismissWork: DispatchWorkItem?
    private var tickTimer: Timer?
    /// Where System Settings was when the card was last placed.
    private var settingsFrame: CGRect?
    private let pollingDemandID = UUID()
    private static let settingsBundleID = "com.apple.systempreferences"

    private init() {}

    func show(for kind: PermissionKind) {
        guard !Self.suppressed else { return }
        Permissions.shared.setActivePermissionSurface(pollingDemandID, visible: false)
        dismissWork?.cancel()
        dismissWork = nil
        stopTicking()
        grantWatcher = nil
        panel?.orderOut(nil)
        panel = nil

        let language = L10n.shared.language
        let guide = FeatureStrings.permissionGuide(language)
        let permissionName = kind == .accessibility
            ? L10n.shared.s.permissionAccessibility
            : L10n.shared.s.permissionScreenRecording
        let model = PermissionGuideModel()
        let view = PermissionGuideCard(guide: guide, permissionName: permissionName,
                                       kind: kind, model: model,
                                       onStartOver: { Permissions.shared.startOver(kind) },
                                       onOpenSettings: {
                                           if kind == .accessibility {
                                               Permissions.shared.openAccessibilitySettings()
                                           } else {
                                               Permissions.shared.openScreenRecordingSettings()
                                           }
                                       },
                                       onRelaunch: { appDelegate()?.relaunchApp() }) { [weak self] in
            self?.dismiss()
        }
        startTicking(model)

        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? .zero
        settingsFrame = Self.settingsWindowFrame()
        let frame = NSRect(origin: PermissionGuideSupport.cardOrigin(card: size, visible: visible, settings: settingsFrame),
                           size: size)

        // Non-activating, so System Settings keeps focus while the card
        // floats above it; joins every Space so the trip back finds it.
        let panel = OverlayPanel(contentRect: frame,
                                 styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .utilityWindow
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = host
        panel.orderFrontRegardless()
        self.panel = panel
        Permissions.shared.setActivePermissionSurface(pollingDemandID, visible: true)

        let publisher = kind == .accessibility
            ? Permissions.shared.$accessibility
            : Permissions.shared.$screenRecording
        grantWatcher = publisher
            .removeDuplicates()
            .filter { $0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                model.granted = true
                model.stale = false
                self?.stopTicking()
                // Granted is the end of the wait either way, so the fast
                // polling this card asked for stops here, whether the card
                // leaves or stays.
                if let self { Permissions.shared.setActivePermissionSurface(self.pollingDemandID, visible: false) }
                // Screen Recording applies to a fresh process only, so the
                // card stays with a Relaunch button instead of leaving.
                if kind == .accessibility { self?.scheduleDismiss() }
            }
    }

    /// The success beat stays on screen for a moment, then the card leaves.
    private func scheduleDismiss() {
        dismissWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.dismiss() }
        dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: work)
    }

    func dismiss() {
        dismissWork?.cancel()
        dismissWork = nil
        stopTicking()
        grantWatcher = nil
        panel?.orderOut(nil)
        panel = nil
        Permissions.shared.setActivePermissionSurface(pollingDemandID, visible: false)
    }

    /// Once a second: is System Settings running? The card says it was opened only when it is, shows the
    /// stale-entry advice only after a while in there, and leaves when the person never went (a Deny).
    private func startTicking(_ model: PermissionGuideModel) {
        stopTicking()
        var phase = PermissionGuideSupport.Phase.awaitingAnswer
        var since = Date()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            let running = NSWorkspace.shared.runningApplications
                .contains { $0.bundleIdentifier == Self.settingsBundleID }
            let next = PermissionGuideSupport.phase(granted: model.granted, settingsRunning: running)
            if next != phase { phase = next; since = Date() }
            let elapsed = Date().timeIntervalSince(since)
            model.settingsRunning = running
            self?.keepClearOfSettings()
            model.stale = PermissionGuideSupport.showsStaleHint(phase: phase, secondsInSettings: elapsed)
            if PermissionGuideSupport.shouldGiveUp(phase: phase, secondsAwaiting: elapsed) { self?.dismiss() }
        }
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    /// System Settings opens, and is moved, after the card is up. Only a change there moves the card, so one the person
    /// dragged stays where they put it.
    private func keepClearOfSettings() {
        let found = Self.settingsWindowFrame()
        guard found != settingsFrame, let panel, let visible = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
        settingsFrame = found
        guard found != nil else { return }
        panel.setFrameOrigin(PermissionGuideSupport.cardOrigin(card: panel.frame.size, visible: visible, settings: found))
    }

    /// The frontmost System Settings window in AppKit's coordinates. Bounds and owner need no permission.
    private static func settingsWindowFrame() -> CGRect? {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: settingsBundleID).first?.processIdentifier,
              let height = NSScreen.screens.first?.frame.height,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        for window in windows where window[kCGWindowOwnerPID as String] as? pid_t == pid && window[kCGWindowLayer as String] as? Int == 0 {
            guard let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds) else { continue }
            return CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
        }
        return nil
    }

    private func stopTicking() {
        tickTimer?.invalidate()
        tickTimer = nil
    }
}

/// The card's mutable state: `granted` flips once when the grant arrives;
/// `stale` once the wait has gone on long enough that the usual cause is an
/// entry left by an earlier copy of the app.
private final class PermissionGuideModel: ObservableObject {
    @Published var granted = false
    @Published var stale = false
    @Published var settingsRunning = false
}

private struct PermissionGuideCard: View {
    let guide: PermissionGuideStrings
    let permissionName: String
    let kind: PermissionKind
    @ObservedObject var model: PermissionGuideModel
    let onStartOver: () -> Void
    let onOpenSettings: () -> Void
    let onRelaunch: () -> Void
    let onClose: () -> Void

    private var phase: PermissionGuideSupport.Phase {
        PermissionGuideSupport.phase(granted: model.granted, settingsRunning: model.settingsRunning)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(guide.title)
                    .font(.system(size: 13, weight: .semibold))
                Text(permissionName)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 12)
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help(guide.closeHelp)
            }

            if phase == .awaitingAnswer {
                Text(guide.awaitingAnswer)
                    .font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button(guide.openSettings, action: onOpenSettings)
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                    Button(guide.notNow, action: onClose)
                        .controlSize(.small)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    stepRow(1, guide.stepOpen)
                    stepRow(2, guide.stepToggle)
                    stepRow(3, guide.stepReturn)
                }
            }

            if phase != .awaitingAnswer {
            HStack(spacing: 7) {
                if model.granted {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text(guide.granted)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.green)
                    if kind == .screenRecording {
                        Spacer(minLength: 8)
                        Button(guide.relaunch, action: onRelaunch)
                            .controlSize(.small)
                            .buttonStyle(.borderedProminent)
                    }
                } else {
                    ProgressView()
                        .controlSize(.small)
                    Text(guide.waiting)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 2)
            }

            if model.stale, !model.granted {
                VStack(alignment: .leading, spacing: 6) {
                    Text(guide.staleHint)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(guide.startOver, action: onStartOver)
                        .controlSize(.small)
                }
                .padding(.top, 2)
            }
        }
        .padding(14)
        .frame(width: 320, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.regularMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                )
        )
        .animation(.easeOut(duration: 0.2), value: model.granted)
        .animation(.easeOut(duration: 0.2), value: model.stale)
        .animation(.easeOut(duration: 0.2), value: model.settingsRunning)
    }

    private func stepRow(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(number)")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: 16, height: 16)
                .background(Circle().fill(Color.accentColor))
            Text(text)
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
