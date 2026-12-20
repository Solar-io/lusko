// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Processes window: the memory header (docs/lusko/PROCESSES_MODULE_PLAN.md §3). APP-ONLY. One stacked bar for
// App, Wired and Compressed (Activity Monitor's Memory Used), with the file cache, swap and the process total
// beside it. It never subtracts the process total from the used figure: a footprint counts compressed pages at
// full size, so the two legitimately differ. Drawn as a card of System Monitor's wall, in the chart colours the
// Memory tab uses for the same split (docs/design/apps).

import SwiftUI

struct LuskoProcessesHeader: View {
    let snapshot: LuskoProcessesSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let ledger = snapshot.ledger {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(LuskoProcessesStrings.memoryUsed)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(LuskoTheme.muted)
                    Text(LuskoProcessesStrings.ofTotal(MetricFormat.bytes(ledger.usedBytes), MetricFormat.bytes(ledger.totalBytes)))
                        .font(.system(size: 20, weight: .light).monospacedDigit())
                        .foregroundStyle(LuskoTheme.ink)
                        .accessibilityIdentifier("processes.header.used")
                    Spacer(minLength: 0)
                    if let swap = ledger.swapUsedBytes {
                        stat(LuskoProcessesStrings.swapUsed, MetricFormat.bytes(swap))
                    }
                    stat(LuskoProcessesStrings.processesTotal, MetricFormat.bytes(snapshot.totals.footprintBytes))
                        .help(LuskoProcessesStrings.processCountLine(snapshot.totals.processCount,
                                                                     unreadable: snapshot.totals.unreadableCount,
                                                                     approximate: snapshot.totals.approximateCount))
                }
                MemoryBar(ledger: ledger)
                HStack(spacing: 16) {
                    legend(LuskoTheme.seriesBlue, LuskoProcessesStrings.appMemory, ledger.appBytes)
                    legend(LuskoTheme.seriesAmber, LuskoProcessesStrings.wiredMemory, ledger.wiredBytes)
                        .help(LuskoProcessesStrings.wiredNote)
                    legend(LuskoTheme.seriesCoral, LuskoProcessesStrings.compressedMemory, ledger.compressedBytes)
                    if ledger.tagStorageBytes > 0 {
                        legend(LuskoTheme.seriesCoral.opacity(0.45), LuskoProcessesStrings.tagStorage, ledger.tagStorageBytes)
                            .help(LuskoProcessesStrings.tagStorageNote)
                    }
                    legend(nil, LuskoProcessesStrings.cachedFiles, ledger.cachedBytes)
                        .help(LuskoProcessesStrings.cachedNote)
                    Spacer(minLength: 0)
                }
                Text(LuskoProcessesStrings.wiredNote)
                    .font(.system(size: 11.5))
                    .foregroundStyle(LuskoTheme.muted)
                    .lineLimit(1)
                if snapshot.heldByNoProcessBytes > 0 {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "questionmark.circle").font(.system(size: 11))
                        Text("\(LuskoProcessesStrings.heldByNoProcess) ≥ \(MetricFormat.bytes(snapshot.heldByNoProcessBytes))")
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        Text(LuskoProcessesStrings.heldByNoProcessNote(MetricFormat.bytes(snapshot.heldByNoProcessBytes)))
                            .font(.system(size: 11))
                            .lineLimit(2)
                    }
                    .foregroundStyle(LuskoTheme.ink2)
                    .help(LuskoProcessesStrings.heldByNoProcessNote(MetricFormat.bytes(snapshot.heldByNoProcessBytes)))
                    .accessibilityIdentifier("processes.header.heldByNoProcess")
                }
            } else {
                Text(LuskoProcessesStrings.loading)
                    .font(.system(size: 13))
                    .foregroundStyle(LuskoTheme.ink2)
            }
            if snapshot.usedFallbackMemory {
                note(LuskoProcessesStrings.approximateNote, id: "processes.note.approximate")
            }
            if snapshot.launchdUnavailable {
                note(LuskoProcessesStrings.launchdNote, id: "processes.note.launchd")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .luskoCardBackground()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("processes.header")
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(label).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted)
            Text(value).font(.system(size: 13, weight: .medium).monospacedDigit()).foregroundStyle(LuskoTheme.ink)
        }
    }

    private func legend(_ color: Color?, _ label: String, _ bytes: UInt64) -> some View {
        HStack(spacing: 6) {
            Group {
                if let color {
                    RoundedRectangle(cornerRadius: 2, style: .continuous).fill(color)
                } else {
                    RoundedRectangle(cornerRadius: 2, style: .continuous).strokeBorder(LuskoTheme.line, lineWidth: 1)
                }
            }
            .frame(width: 9, height: 9)
            Text(label).font(.system(size: 12)).foregroundStyle(LuskoTheme.ink2)
            Text(MetricFormat.bytes(bytes)).font(.system(size: 12, weight: .medium).monospacedDigit()).foregroundStyle(LuskoTheme.ink)
        }
    }

    private func note(_ text: String, id: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(LuskoTheme.warn)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(id)
    }
}

private struct MemoryBar: View {
    let ledger: LuskoMemoryLedger

    var body: some View {
        GeometryReader { geometry in
            let total = max(Double(ledger.totalBytes), 1)
            let width = geometry.size.width
            HStack(spacing: 1) {
                segment(LuskoTheme.seriesBlue, ledger.appBytes, total, width)
                segment(LuskoTheme.seriesAmber, ledger.wiredBytes, total, width)
                segment(LuskoTheme.seriesCoral, ledger.compressedBytes, total, width)
                segment(LuskoTheme.seriesCoral.opacity(0.45), ledger.tagStorageBytes, total, width)
                Spacer(minLength: 0)
            }
            .frame(width: width, height: 10, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(LuskoTheme.chartTrackStrong))
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .frame(height: 10)
        .accessibilityElement()
        .accessibilityLabel("\(LuskoProcessesStrings.memoryUsed) \(MetricFormat.bytes(ledger.usedBytes))")
    }

    private func segment(_ color: Color, _ bytes: UInt64, _ total: Double, _ width: CGFloat) -> some View {
        Rectangle().fill(color).frame(width: max(0, width * CGFloat(Double(bytes) / total)))
    }
}
