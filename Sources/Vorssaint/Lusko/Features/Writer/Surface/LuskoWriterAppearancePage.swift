// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-8 (2026-10-25 18:50; docs/design/STRIKE_UPDATE_VISUALS.md). The Strike window's Appearance page: a stage that plays the fix as
// it looks over real text, the bubble and the red line's switches, and the line's tuning. The stage draws from the same pure timing as the
// real overlay (`LuskoWriterStrikeLine.frame`), so what it shows is what the line does. "Preview on screen" plays the real overlay at the
// pointer. Defaults are the named constants in `LuskoWriterStrikeLine`.

import SwiftUI

struct LuskoWriterAppearancePage: View {
    @ObservedObject private var service = LuskoWriterService.shared
    @AppStorage(LuskoWriterDefaults.hudKey) private var hud = true
    @AppStorage(LuskoWriterDefaults.lineKey) private var line = true
    @AppStorage(LuskoWriterDefaults.lineThicknessKey) private var lineThickness = Double(LuskoWriterStrikeLine.defaultThickness)
    @AppStorage(LuskoWriterDefaults.lineSweepKey) private var lineSweep = LuskoWriterStrikeLine.defaultSweepSeconds
    @AppStorage(LuskoWriterDefaults.lineHoldKey) private var lineHold = LuskoWriterStrikeLine.defaultHoldSeconds
    @AppStorage(LuskoWriterDefaults.lineFadeKey) private var lineFade = LuskoWriterStrikeLine.defaultFadeSeconds
    @AppStorage(LuskoWriterDefaults.noteSecondsKey) private var noteSeconds = LuskoWriterHUDSpec.defaultNoteSeconds
    @AppStorage(LuskoWriterDefaults.lineEaseOutKey) private var lineEaseOut = LuskoWriterStrikeLine.defaultEaseOut
    @AppStorage(LuskoWriterDefaults.lineOpacityLightKey) private var lineOpacityLight = LuskoWriterStrikeLine.opacityLight
    @AppStorage(LuskoWriterDefaults.lineOpacityDarkKey) private var lineOpacityDark = LuskoWriterStrikeLine.opacityDark
    @Environment(\.colorScheme) private var colorScheme
    /// The prototype's "Slow motion ×8": the stage and Preview only, never the live line, and not kept.
    @State private var slowMotion = false
    /// When the stage's run started; nil at rest.
    @State private var runStart: Date?
    /// Bumped by every change that should replay, so a drag on a slider plays once, after it settles.
    @State private var replayToken = 0

    private var tuning: LuskoWriterStrikeLine.Tuning {
        LuskoWriterStrikeLine.Tuning(thickness: CGFloat(lineThickness), sweep: lineSweep, hold: lineHold, fade: lineFade, easeOut: lineEaseOut,
                                     opacityLight: lineOpacityLight, opacityDark: lineOpacityDark).clamped()
    }

    private var currentOpacity: Double { colorScheme == .dark ? lineOpacityDark : lineOpacityLight }

    var body: some View {
        LuskoWriterPageColumn {
            LuskoWriterGroup {
                LuskoWriterStrikeStage(tuning: tuning, opacity: currentOpacity, slowMotion: slowMotion, showsLine: line,
                                       showsNote: hud, noteSeconds: noteSeconds, runStart: runStart)
                Divider()
                timeline
            }
            LuskoWriterSection(title: LuskoWriterStrings.appearanceNoteHeader) {
                LuskoWriterGroup {
                    LuskoWriterRow(title: LuskoWriterStrings.hudToggle, detail: LuskoWriterStrings.hudDetail) {
                        LuskoWriterSwitch(title: LuskoWriterStrings.hudToggle, isOn: $hud)
                    }
                    LuskoWriterRowDivider()
                    LuskoWriterSliderRow(title: LuskoWriterStrings.appearanceNoteStays, value: $noteSeconds, range: LuskoWriterHUDSpec.noteSecondsRange,
                                         step: 1, text: { "\(Int($0.rounded())) s" })
                }
            }
            lineSection
        }
        .onAppear { replay() }
        .onChange(of: tuning) { _, _ in scheduleReplay() }
        // A finished run stops asking for frames, so the page costs nothing while it sits open.
        .task(id: runStart) {
            guard runStart != nil else { return }
            let seconds = LuskoWriterStage.duration(LuskoWriterStage.tuning(tuning, slowMotion: slowMotion), noteSeconds: noteSeconds)
            try? await Task.sleep(for: .seconds(seconds + 0.1))
            guard !Task.isCancelled else { return }
            runStart = nil
        }
        .task(id: replayToken) {
            guard replayToken > 0 else { return }
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled else { return }
            replay()
        }
    }

    // MARK: the stage's strip

    private var timeline: some View {
        VStack(alignment: .leading, spacing: 6) {
            LuskoWriterStrikeTimeline(tuning: tuning, slowMotion: slowMotion, runStart: runStart)
            let timing = Text(LuskoWriterStrings.appearanceTiming(tuning, opacity: currentOpacity)).font(.strikeCaption).foregroundStyle(.secondary)
            // One line where the timing fits beside the controls, two where it does not.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    timing.fixedSize()
                    Spacer(minLength: 8)
                    stageControls
                }
                VStack(alignment: .leading, spacing: 6) {
                    timing
                    HStack(spacing: 10) {
                        Spacer(minLength: 0)
                        stageControls
                    }
                }
            }
        }
        .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 12)
    }

    private var stageControls: some View {
        HStack(spacing: 10) {
            Toggle(LuskoWriterStrings.appearanceSlowMotion, isOn: $slowMotion).toggleStyle(.checkbox).font(.system(size: 12)).fixedSize()
            Button(LuskoWriterStrings.appearanceReplay, action: replay).controlSize(.small)
            Button(LuskoWriterStrings.appearancePreview) { service.flow.previewStrikeLine(slowMotion: slowMotion) }.controlSize(.small)
        }
    }

    // MARK: the line

    private var lineSection: some View {
        LuskoWriterSection(title: LuskoWriterStrings.appearanceLineHeader) {
            Spacer(minLength: 0)
            Button(LuskoWriterStrings.appearanceReset, action: resetLine).controlSize(.small)
        } content: {
            LuskoWriterGroup {
                LuskoWriterRow(title: LuskoWriterStrings.lineToggle, detail: LuskoWriterStrings.lineDetail) {
                    LuskoWriterSwitch(title: LuskoWriterStrings.lineToggle, isOn: $line)
                }
                LuskoWriterRowDivider()
                LuskoWriterSliderRow(title: LuskoWriterStrings.appearanceThickness, value: $lineThickness,
                                     range: Double(LuskoWriterStrikeLine.Tuning.thicknessRange.lowerBound)...Double(LuskoWriterStrikeLine.Tuning.thicknessRange.upperBound),
                                     step: 0.5, text: { String(format: "%.1f pt", locale: Locale.current, $0) })
                LuskoWriterRowDivider()
                LuskoWriterSliderRow(title: LuskoWriterStrings.appearanceSweep, value: $lineSweep, range: LuskoWriterStrikeLine.Tuning.sweepRange,
                                     step: 0.01, text: { "\(Int(($0 * 1000).rounded())) ms" })
                LuskoWriterRowDivider()
                LuskoWriterSliderRow(title: LuskoWriterStrings.appearanceHold, value: $lineHold, range: LuskoWriterStrikeLine.Tuning.holdRange,
                                     step: 0.01, text: { "\(Int(($0 * 1000).rounded())) ms" })
                LuskoWriterRowDivider()
                LuskoWriterSliderRow(title: LuskoWriterStrings.appearanceFade, value: $lineFade, range: LuskoWriterStrikeLine.Tuning.fadeRange,
                                     step: 0.01, text: { "\(Int(($0 * 1000).rounded())) ms" })
                LuskoWriterRowDivider()
                LuskoWriterSliderRow(title: LuskoWriterStrings.appearanceOpacityLight, value: $lineOpacityLight, range: LuskoWriterStrikeLine.opacityRange,
                                     step: 0.05, text: { String(format: "%.2f", locale: Locale.current, $0) })
                LuskoWriterRowDivider()
                LuskoWriterSliderRow(title: LuskoWriterStrings.appearanceOpacityDark, value: $lineOpacityDark, range: LuskoWriterStrikeLine.opacityRange,
                                     step: 0.05, text: { String(format: "%.2f", locale: Locale.current, $0) })
                LuskoWriterRowDivider()
                LuskoWriterRow(title: LuskoWriterStrings.appearanceEaseOut) {
                    LuskoWriterSwitch(title: LuskoWriterStrings.appearanceEaseOut, isOn: $lineEaseOut)
                }
            }
        }
    }

    // MARK: actions

    private func replay() { runStart = Date() }

    private func scheduleReplay() { replayToken += 1 }

    private func resetLine() {
        lineThickness = Double(LuskoWriterStrikeLine.defaultThickness)
        lineSweep = LuskoWriterStrikeLine.defaultSweepSeconds
        lineHold = LuskoWriterStrikeLine.defaultHoldSeconds
        lineFade = LuskoWriterStrikeLine.defaultFadeSeconds
        lineEaseOut = LuskoWriterStrikeLine.defaultEaseOut
        noteSeconds = LuskoWriterHUDSpec.defaultNoteSeconds
        lineOpacityLight = LuskoWriterStrikeLine.opacityLight
        lineOpacityDark = LuskoWriterStrikeLine.opacityDark
    }
}

/// How long the stage waits on the typo before the fix lands, so the word visibly changes.
private enum LuskoWriterStage {
    static let typoSeconds: TimeInterval = 0.42
    static let noteInSeconds: TimeInterval = 0.14
    static let noteOutSeconds: TimeInterval = 0.18

    static func tuning(_ tuning: LuskoWriterStrikeLine.Tuning, slowMotion: Bool) -> LuskoWriterStrikeLine.Tuning {
        LuskoWriterStrikeLine.previewTuning(tuning, slowMotion: slowMotion)
    }

    /// Long enough for the line and the note to finish; the views stop asking for frames after this.
    static func duration(_ tuning: LuskoWriterStrikeLine.Tuning, noteSeconds: TimeInterval) -> TimeInterval {
        typoSeconds + max(tuning.total, noteInSeconds + noteSeconds + noteOutSeconds)
    }

    static func noteAlpha(at elapsed: TimeInterval, noteSeconds: TimeInterval) -> Double {
        guard elapsed >= 0 else { return 0 }
        if elapsed < noteInSeconds { return elapsed / noteInSeconds }
        let out = elapsed - noteInSeconds - noteSeconds
        if out < 0 { return 1 }
        return max(0, 1 - out / noteOutSeconds)
    }
}

/// "Did you recieve the new mix", then the fix: the word changes, the line sweeps over it and the bubble comes up.
private struct LuskoWriterStrikeStage: View {
    let tuning: LuskoWriterStrikeLine.Tuning
    let opacity: Double
    let slowMotion: Bool
    let showsLine: Bool
    let showsNote: Bool
    let noteSeconds: TimeInterval
    let runStart: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var played: LuskoWriterStrikeLine.Tuning { LuskoWriterStage.tuning(tuning, slowMotion: slowMotion) }

    var body: some View {
        let duration = LuskoWriterStage.duration(played, noteSeconds: noteSeconds)
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: runStart == nil)) { context in
            let since = runStart.map { context.date.timeIntervalSince($0) } ?? .infinity
            let running = since < duration
            let elapsed = running ? since - LuskoWriterStage.typoSeconds : .infinity
            frameView(elapsed: elapsed, showTypo: running && elapsed < 0)
        }
    }

    private func frameView(elapsed: TimeInterval, showTypo: Bool) -> some View {
        let frame = elapsed.isFinite ? LuskoWriterStrikeLine.frame(at: max(elapsed, 0), opacity: opacity, reduceMotion: reduceMotion, tuning: played) : nil
        let noteAlpha = elapsed.isFinite ? LuskoWriterStage.noteAlpha(at: elapsed, noteSeconds: noteSeconds) : 0
        return HStack(spacing: 0) {
            Text(LuskoWriterStrings.appearanceSampleLead)
            Text(showTypo ? LuskoWriterStrings.appearanceSampleTypo : LuskoWriterStrings.appearanceSampleFixed)
                .overlay {
                    GeometryReader { proxy in
                        if showsLine, !showTypo, let frame {
                            Capsule()
                                .fill(LuskoWriterInk.strike)
                                .frame(width: proxy.size.width * frame.progress, height: played.thickness)
                                .position(x: proxy.size.width * frame.progress / 2, y: proxy.size.height * LuskoWriterStrikeLine.yFractionFromTop)
                                .opacity(frame.alpha)
                        }
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if showsNote, noteAlpha > 0 {
                        note.fixedSize().offset(x: -6, y: -32).opacity(noteAlpha).allowsHitTesting(false)
                    }
                }
            Text(LuskoWriterStrings.appearanceSampleTail)
        }
        .font(.system(size: 17))
        .padding(.leading, 20)
        .padding(.top, 76)
        .frame(maxWidth: .infinity, minHeight: 124, alignment: .topLeading)
        .background(LuskoTheme.surface)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 10, topTrailingRadius: 10, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(LuskoWriterStrings.appearanceSampleLead + LuskoWriterStrings.appearanceSampleFixed + LuskoWriterStrings.appearanceSampleTail)
    }

    /// The real bubble's words and its dash, on its dark fill (`LuskoWriterHUDSpec`).
    private var note: some View {
        let line = LuskoWriterStrings.appearanceSampleLead + LuskoWriterStrings.appearanceSampleFixed + LuskoWriterStrings.appearanceSampleTail
        return HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 1).fill(Color(red: 1, green: 0.412, blue: 0.38)).frame(width: 12, height: 2)
            VStack(alignment: .leading, spacing: 0) {
                Text(LuskoWriterStrings.hudFixed(line)).font(.system(size: 13, weight: .semibold))
                Text(LuskoWriterStrings.hudRevertDetail).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.68))
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 1).fill(Color(white: 0.09)).frame(width: 9, height: 9).rotationEffect(.degrees(45)).offset(x: 22, y: 4)
        }
        .background(Color(white: 0.09), in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.16), lineWidth: 1))
    }
}

/// The run as a bar: sweep, hold and fade in proportion, with a playhead.
private struct LuskoWriterStrikeTimeline: View {
    let tuning: LuskoWriterStrikeLine.Tuning
    let slowMotion: Bool
    let runStart: Date?

    private var played: LuskoWriterStrikeLine.Tuning { LuskoWriterStage.tuning(tuning, slowMotion: slowMotion) }

    var body: some View {
        let total = played.total
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: runStart == nil)) { context in
            let since = (runStart.map { context.date.timeIntervalSince($0) } ?? .infinity) - LuskoWriterStage.typoSeconds
            GeometryReader { proxy in
                let width = proxy.size.width
                HStack(spacing: 2) {
                    segment(tuning.sweep / tuning.total, width: width, opacity: 0.8)
                    segment(tuning.hold / tuning.total, width: width, opacity: 0.45)
                    segment(tuning.fade / tuning.total, width: width, opacity: 0.2)
                }
                .frame(height: 6)
                .padding(.top, 3)
                if since >= 0, since < total {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Color.primary)
                        .frame(width: 2, height: 12)
                        .offset(x: width * (since / total))
                }
            }
            .frame(height: 12)
        }
        .accessibilityHidden(true)
    }

    private func segment(_ share: Double, width: CGFloat, opacity: Double) -> some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(LuskoWriterInk.strike.opacity(opacity))
            .frame(width: max(0, (width - 4) * share))
    }
}
