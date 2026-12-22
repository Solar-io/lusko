// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// A run that ended early, at the top of Preview and Workbench (docs/lusko/WPN-FILER-REBUILD.md §0.9). APP-ONLY. What happened, how far it got, what is left, and Continue. It shows the same
// two meters a run shows while it runs, so a stopped run reads as a run paused partway, not a failure. Run Again in the page's header is the way to start over.

import SwiftUI

struct FilerStoppedBand: View {
    let run: FilerPlanRunInfo
    let stopped: FilerStoppedRun?
    let headlineID: String
    let noticeID: String
    let continueID: String
    let action: () -> Void

    private var headline: String {
        if let stopped { return stopped.headline }
        return run.state == "stopped" ? String(format: LuskoToolWords.text("Run %@ was stopped."), "\(run.id)") : String(format: LuskoToolWords.text("Run %@ did not finish."), "\(run.id)")
    }

    /// A stop a person pressed is told by the meters. A failure, or a run that can't be carried on, keeps its stored reason.
    private var reason: String? {
        guard !run.notes.stopped.isEmpty else { return nil }
        guard let stopped else { return run.notes.stopped }
        return stopped.state == "stopped" ? nil : run.notes.stopped
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(headline)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .accessibilityIdentifier(headlineID)
                Spacer(minLength: 0)
                Text(FilerBenchWords.stats(run)).font(.system(size: 12)).monospacedDigit().foregroundStyle(FilerTheme.t3).lineLimit(1).fixedSize()
            }
            if let stopped {
                HStack(spacing: 20) {
                    meter(LuskoToolWords.sense("Read", "done"), done: stopped.read, total: stopped.total)
                    meter(LuskoToolWords.text("Placed"), done: stopped.placed, total: stopped.total)
                }
            }
            if let reason {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    FilerInlineNotice(text: reason, identifier: noticeID)
                    // A failure is most often the provider, and its settings are the way on (Slice 10, acceptance 5).
                    if run.state != "stopped" {
                        Button(LuskoToolWords.text("Open AI Models")) { LuskoAIModelsRoute.open() }
                            .buttonStyle(FilerLinkButtonStyle())
                            .accessibilityIdentifier("\(continueID).settings")
                    }
                }
            }
            if let stopped {
                HStack(alignment: .center, spacing: 10) {
                    Text(stopped.left)
                        .font(.system(size: 12))
                        .foregroundStyle(FilerTheme.t2)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("\(continueID).left")
                    Spacer(minLength: 0)
                    Button(LuskoToolWords.text("Continue Run"), action: action)
                        .buttonStyle(FilerPillButtonStyle(prominent: true))
                        .keyboardShortcut(.return, modifiers: .command)
                        .help(LuskoToolWords.text("Carries on this run, set up as it was. Nothing moves."))
                        .accessibilityIdentifier(continueID)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func meter(_ word: String, done: Int, total: Int) -> some View {
        let fraction = total > 0 ? Double(done) / Double(total) : 0
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(word).font(.system(size: 12)).foregroundStyle(FilerTheme.t2)
                Spacer(minLength: 0)
                Text(String(format: LuskoToolWords.text("%@ of %@"), "\(done.formatted())", "\(total.formatted())")).font(.system(size: 12)).monospacedDigit().foregroundStyle(FilerTheme.t3)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(FilerTheme.ctl)
                    if done > 0 { Capsule().fill(FilerTheme.acc).frame(width: max(4, proxy.size.width * fraction)) }
                }
            }
            .frame(height: 3)
        }
        .frame(maxWidth: 220)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(format: LuskoToolWords.text("%@: %@ of %@"), "\(word)", "\(done)", "\(total)"))
    }
}
