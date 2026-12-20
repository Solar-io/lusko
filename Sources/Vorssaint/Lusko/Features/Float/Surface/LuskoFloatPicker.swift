// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F. The window chooser (docs/lusko/WPF-FLOAT.md §1.1.1). APP-ONLY.
// An icon, the app, the title, a small thumbnail, on-screen windows first.
// Windows the policy declines are shown greyed with the reason rather than
// hidden, so "why isn't my password manager here" has an answer on screen.

import AppKit
import ScreenCaptureKit
import SwiftUI

@MainActor
enum LuskoFloatPickerWindow {
    private static var window: NSWindow?

    static func show(replacing id: String? = nil) {
        close()
        let view = LuskoFloatPickerView(replacing: id) { close() }
        let hosting = NSHostingController(rootView: view)
        let panel = NSWindow(contentViewController: hosting)
        panel.title = LuskoFloatStrings.pickerTitle
        panel.styleMask = [.titled, .closable, .resizable]
        panel.setContentSize(CGSize(width: 520, height: 520))
        panel.isReleasedWhenClosed = false
        panel.center()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        window = panel
    }

    static func close() {
        window?.orderOut(nil)
        window = nil
    }
}

private struct LuskoFloatPickerView: View {
    let replacing: String?
    let dismiss: () -> Void

    @ObservedObject private var service = LuskoFloatService.shared
    @State private var windows: [LuskoFloatWindowInfo] = []
    @State private var loaded = false
    @State private var failure: String?
    @State private var permission = LuskoFloatProbe.screenRecordingGranted

    init(replacing: String?, dismiss: @escaping () -> Void) {
        self.replacing = replacing
        self.dismiss = dismiss
    }

    var body: some View {
        Group {
            if !LuskoFloatProbe.isSupported {
                message(LuskoFloatStrings.requiresMacOS14)
            } else if !permission {
                VStack(spacing: 10) {
                    Image(systemName: "rectangle.dashed.badge.record").font(.largeTitle)
                    Text(LuskoFloatStrings.stateTitle(.permissionRequired)).font(.headline)
                    Text(LuskoFloatStrings.stateDetail(.permissionRequired))
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button(LuskoFloatStrings.openScreenRecordingSettings) {
                        LuskoFloatProbe.openScreenRecordingSettings()
                    }
                    Button("Check again") { reload() }
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let failure {
                message(failure)
            } else if loaded && windows.isEmpty {
                message(LuskoFloatStrings.pickerEmpty)
            } else if !loaded {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(windows.filter { LuskoFloatPolicy.pickerPresentation(for: service.decision(for: $0)).listed }) { info in
                    row(info)
                }
            }
        }
        .frame(minWidth: 420, minHeight: 360)
        .onAppear { reload() }
    }

    private func message(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center)
            .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func row(_ info: LuskoFloatWindowInfo) -> some View {
        let decision = service.decision(for: info)
        let presentation = LuskoFloatPolicy.pickerPresentation(for: decision)
        Button {
            guard decision.isAllowed else { return }
            service.apply(pick: info, replacing: replacing)
            dismiss()
        } label: {
            HStack(spacing: 10) {
                LuskoFloatThumbnail(info: info, capture: presentation.showsThumbnail)
                    .frame(width: 96, height: 60)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        if let icon = LuskoFloatController.icon(forBundleID: info.candidate.bundleID) {
                            Image(nsImage: icon).resizable().frame(width: 16, height: 16)
                        }
                        Text(info.appName).font(.system(size: 12, weight: .semibold))
                        if !info.isOnScreen {
                            Text("other Space").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    Text(!presentation.showsTitle ? "—" : (info.candidate.title.isEmpty ? "—" : info.candidate.title))
                        .font(.system(size: 12)).lineLimit(2)
                    if case .refused(let reason) = decision {
                        Text(LuskoFloatStrings.refusalReason(reason))
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
                Spacer(minLength: 0)
            }
            .opacity(decision.isAllowed ? 1 : 0.45)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!decision.isAllowed)
    }

    private func reload() {
        permission = LuskoFloatProbe.screenRecordingGranted
        guard permission, LuskoFloatProbe.isSupported else { return }
        loaded = false
        failure = nil
        Task { @MainActor in
            do {
                windows = try await LuskoFloatCapture.windows(backingScale: LuskoFloatService.placement(of:))
                loaded = true
            } catch {
                failure = "Could not list windows: \(error.localizedDescription)"
                loaded = true
            }
        }
    }
}

/// A small live-ish thumbnail, taken once when the row appears. In memory only.
private struct LuskoFloatThumbnail: View {
    let info: LuskoFloatWindowInfo
    /// False for a refused window: the capture itself would be the exposure.
    let capture: Bool
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4).fill(LuskoTheme.well)
            if let image {
                Image(decorative: image, scale: 2).resizable().aspectRatio(contentMode: .fit)
            }
        }
        .task {
            guard capture, #available(macOS 14, *), info.isOnScreen else { return }
            image = try? await LuskoFloatCapture.still(of: info.scWindow, width: 192, height: 120)
        }
    }
}
