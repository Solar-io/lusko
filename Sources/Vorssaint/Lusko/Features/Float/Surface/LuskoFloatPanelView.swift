// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F. The overlay drawn over a float's picture (docs/lusko/WPF-FLOAT.md
// §4.4). APP-ONLY. The renderer's contract: NO state draws a live-looking
// picture it cannot back up. Every non-live state names itself on the float.

import SwiftUI

struct LuskoFloatOverlayView: View {
    @ObservedObject var model: LuskoFloatModel

    var body: some View {
        ZStack {
            switch model.state {
            case .live:
                Color.clear
            case .frozen:
                Color.clear
            case .resolving:
                banner(title: LuskoFloatStrings.stateTitle(.resolving), detail: "", dim: 0.0, showIcon: true, actions: [])
            case .protected:
                banner(title: LuskoFloatStrings.stateTitle(.protected),
                       detail: LuskoFloatStrings.stateDetail(.protected), dim: 0.55, showIcon: false, actions: [])
            case .offSpace:
                badge(LuskoFloatStrings.stateTitle(.offSpace), detail: LuskoFloatStrings.stateDetail(.offSpace))
            case .suspended:
                badge(LuskoFloatStrings.stateTitle(.suspended), detail: "")
            case .permissionRequired:
                banner(title: LuskoFloatStrings.stateTitle(.permissionRequired),
                       detail: LuskoFloatStrings.stateDetail(.permissionRequired), dim: 0.7, showIcon: true,
                       actions: [(LuskoFloatStrings.openScreenRecordingSettings, model.onGrant),
                                 (LuskoFloatStrings.closeFloat, model.onClose)])
            case .sourceGone:
                banner(title: LuskoFloatStrings.stateTitle(.sourceGone), detail: "", dim: 0.7, showIcon: true,
                       actions: [(LuskoFloatStrings.repick, model.onRepick),
                                 (LuskoFloatStrings.closeFloat, model.onClose)])
            case .sourceMinimized:
                banner(title: LuskoFloatStrings.stateTitle(.sourceMinimized),
                       detail: LuskoFloatStrings.stateDetail(.sourceMinimized), dim: 0.7, showIcon: true,
                       actions: (model.canRaise ? [(LuskoFloatStrings.raiseSource, model.onRaise)] : [])
                                + [(LuskoFloatStrings.closeFloat, model.onClose)])
            case .unresolved:
                banner(title: LuskoFloatStrings.stateTitle(.unresolved),
                       detail: LuskoFloatStrings.stateDetail(.unresolved), dim: 0.7, showIcon: true,
                       actions: [(LuskoFloatStrings.repick, model.onRepick),
                                 (LuskoFloatStrings.closeFloat, model.onClose)])
            }

            VStack(spacing: 0) {
                if model.hovering { strip }
                Spacer(minLength: 0)
                if model.state == .frozen { frozenStrip }
                if let note = model.glueNote {
                    chip(note)
                } else if model.hovering, model.canEngage, !model.engaged, model.state == .live {
                    chip(LuskoFloatStrings.clickToUse)
                }
                if let notice = model.notice {
                    Text(notice)
                        .font(.system(size: 10))
                        .padding(4)
                        .frame(maxWidth: .infinity)
                        .background(.black.opacity(0.7))
                        .foregroundStyle(.white)
                }
            }
        }
        .coordinateSpace(name: LuskoFloatButtonFrames.space)
        .onPreferenceChange(LuskoFloatButtonFrames.self) { frames in
            MainActor.assumeIsolated { model.buttonFrames = frames }
        }
    }

    // MARK: Pieces

    private var strip: some View {
        HStack(spacing: 6) {
            if let icon = model.icon {
                Image(nsImage: icon).resizable().frame(width: 14, height: 14)
            }
            Text(model.windowTitle.isEmpty ? model.appName : model.windowTitle)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
            Spacer(minLength: 4)
            if model.state == .live {
                Circle().fill(.green).frame(width: 6, height: 6)
            }
            Button(action: model.onClose) {
                Image(systemName: "xmark.circle.fill")
            }
            .buttonStyle(.plain)
            .reportsButtonFrame()
            .help(LuskoFloatStrings.closeFloat)
        }
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(.black.opacity(0.6))
        .foregroundStyle(.white)
    }

    /// A one-line standing hint. Not a button, so clicks fall through to the
    /// root view's click-or-drag handling.
    private func chip(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(.black.opacity(0.65), in: Capsule())
            .foregroundStyle(.white)
            .padding(.bottom, 6)
    }

    private var frozenStrip: some View {
        HStack(spacing: 4) {
            Image(systemName: "pause.fill").font(.system(size: 9))
            Text(LuskoFloatStrings.frozenStrip(at: model.frozenAt.map(Self.timeText) ?? "—"))
                .font(.system(size: 10, weight: .medium))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.black.opacity(0.65))
        .foregroundStyle(.white)
    }

    /// A dimmed last frame with a named badge: the only tell that a static
    /// window which looks right is in fact not updating (§4.10).
    private func badge(_ title: String, detail: String) -> some View {
        ZStack {
            Color.black.opacity(0.45)
            VStack(spacing: 3) {
                Text(title).font(.system(size: 12, weight: .semibold))
                if !detail.isEmpty {
                    Text(detail).font(.system(size: 10)).multilineTextAlignment(.center)
                }
            }
            .padding(8)
            .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
            .foregroundStyle(.white)
        }
    }

    private func banner(title: String, detail: String, dim: Double, showIcon: Bool,
                        actions: [(String, () -> Void)]) -> some View {
        ZStack {
            Color.black.opacity(dim)
            VStack(spacing: 6) {
                if showIcon, let icon = model.icon {
                    Image(nsImage: icon).resizable().frame(width: 28, height: 28)
                }
                Text(title).font(.system(size: 12, weight: .semibold)).multilineTextAlignment(.center)
                if !model.windowTitle.isEmpty {
                    Text(model.windowTitle).font(.system(size: 10)).lineLimit(1).opacity(0.8)
                }
                if !detail.isEmpty {
                    Text(detail).font(.system(size: 10)).multilineTextAlignment(.center).opacity(0.85)
                }
                if !actions.isEmpty {
                    HStack {
                        ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
                            Button(action.0, action: action.1).controlSize(.small).reportsButtonFrame()
                        }
                    }
                }
            }
            .padding(10)
            .foregroundStyle(.white)
        }
    }

    private static func timeText(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}

/// Where the overlay's buttons are, in the overlay's own top-left space, so the
/// root view can tell a button press from a drag (docs/lusko/WPF-FLOAT-V2.md §1).
struct LuskoFloatButtonFrames: PreferenceKey {
    static let space = "mixerFloatOverlay"
    static var defaultValue: [CGRect] { [] }
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) { value += nextValue() }
}

private extension View {
    func reportsButtonFrame() -> some View {
        background(GeometryReader { proxy in
            Color.clear.preference(key: LuskoFloatButtonFrames.self,
                                   value: [proxy.frame(in: .named(LuskoFloatButtonFrames.space))])
        })
    }
}
