// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Width and Height for the command bar, on its Settings page: the way to set
// the size without dragging, and the way back to 650 by 650. Rows for the
// page's first section, so they sit in its card with the other bar settings.

import AppKit
import SwiftUI

struct LuskoCommandBarSizeSettings: View {
    private typealias S = LuskoCommandBarSize

    @AppStorage(DefaultsKey.luskoCommandBarWidth) private var width = Double(S.defaultSize.width)
    @AppStorage(DefaultsKey.luskoCommandBarHeight) private var height = Double(S.defaultSize.height)

    private var size: CGSize { S.stored(width: width, height: height) }

    /// Whole points, no grouping: "1200", not "1,200", in a field 64 pt wide.
    private static let formatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .none
        formatter.usesGroupingSeparator = false
        formatter.maximumFractionDigits = 0
        return formatter
    }()

    var body: some View {
        sideRow(LuskoStrings.commandBarWidth, value: $width, shown: size.width, minimum: S.minimumSize.width)
        sideRow(LuskoStrings.commandBarHeight, value: $height, shown: size.height, minimum: S.minimumSize.height)
        // One row for the caption and the way back, so the form draws no
        // divider between a sentence and the button it explains.
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(LuskoStrings.commandBarSizeCaption(minimum: S.minimumSize))
                if let fitted = fittedHere {
                    Text(LuskoStrings.commandBarSizeFitted(fitted))
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(LuskoStrings.commandBarSizeReset) {
                CommandBarService.shared.resetPanelSize()
            }
            .controlSize(.small)
            .disabled(size == S.defaultSize)
        }
    }

    /// Only said when it is true: the screen this page is on is too small for
    /// the size picked, so the bar opens smaller here.
    private var fittedHere: CGSize? {
        guard let screen = NSApp.keyWindow?.screen ?? NSScreen.main else { return nil }
        let fitted = S.fitted(size, in: screen.visibleFrame)
        return fitted == size ? nil : fitted
    }

    private func sideRow(_ title: String, value: Binding<Double>, shown: CGFloat,
                         minimum: CGFloat) -> some View {
        // Typed or stepped, the number lands inside the allowed range, and an
        // open bar takes it at once.
        let side = Binding<Double>(
            get: { Double(shown) },
            set: { newValue in
                value.wrappedValue = S.clampedSide(newValue, minimum: minimum)
                CommandBarService.shared.panelSizeDidChange()
            })
        return LabeledContent(title) {
            HStack(spacing: 6) {
                TextField(title, value: side, formatter: Self.formatter)
                    .labelsHidden()
                    .frame(width: 64)
                Stepper(title, value: side, in: Double(minimum)...Double(S.maximumSide), step: Double(S.step))
                    .labelsHidden()
                Text(verbatim: LuskoStrings.commandBarSizeUnit)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
