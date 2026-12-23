// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// "Same edits on other pictures", in the place of the copy panel while it is going on. APP-ONLY.

import SwiftUI

struct LuskoEditFileBatchPanel: View {
    @ObservedObject var session: LuskoEditFileSession
    let phase: LuskoEditFileBatchPhase
    let words: LuskoEditFileStrings

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch phase {
            case .asking(let urls, let recipe):
                title(words.pictureCount(urls.count))
                line(words.applies(recipe))
                line(words.batchLeavesOut)
                HStack(spacing: 8) {
                    Button(words.cancel) { session.cancelBatch() }
                        .buttonStyle(LuskoEditFileButtonStyle(kind: .plain, height: 46))
                    Button(words.saveCopies(urls.count)) { session.startBatch() }
                        .buttonStyle(LuskoEditFileButtonStyle(kind: .primary, height: 46))
                }
            case .running(let done, let total, let cancel):
                title(words.progress(done, total))
                ProgressView(value: Double(done), total: Double(max(total, 1)))
                    .accessibilityLabel(words.progress(done, total))
                Button(words.cancel) { cancel.cancel() }
                    .buttonStyle(LuskoEditFileButtonStyle(kind: .plain, height: 46))
            case .finished(let report):
                title(words.finished(report))
                if !report.failed.isEmpty { failures(report.failed) }
                HStack(spacing: 8) {
                    if !report.saved.isEmpty {
                        Button(words.showInFinder) { NSWorkspace.shared.activateFileViewerSelecting(report.saved) }
                            .buttonStyle(LuskoEditFileButtonStyle(kind: .plain, height: 46))
                    }
                    Button(words.done) { session.cancelBatch() }
                        .buttonStyle(LuskoEditFileButtonStyle(kind: .strong, height: 46))
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LuskoTheme.surface, ignoresSafeAreaEdges: [])
        .overlay(alignment: .top) { Rectangle().fill(LuskoTheme.hairline).frame(height: 1) }
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(LuskoTheme.ink)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func line(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(LuskoTheme.ink2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func failures(_ failed: [LuskoEditFileBatch.Failure]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(failed.enumerated()), id: \.offset) { _, failure in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: failure.name)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(LuskoTheme.ink)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        line(words.name(failure.problem))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: min(CGFloat(failed.count) * 40, 120))
    }
}
