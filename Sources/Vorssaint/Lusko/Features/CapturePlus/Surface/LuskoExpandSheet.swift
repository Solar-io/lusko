// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G6. The Expand canvas sheet (matrix row C15, docs/lusko/WPG-SHOTTR.md
// section 23). APP-ONLY. The numbers it accepts are checked by
// `LuskoCanvasOps.expanded` when Apply runs, so the sheet and the tested maths
// cannot disagree; the sheet only keeps the fields to digits.

import SwiftUI

struct LuskoExpandSheet: View {
    let original: LuskoPixelSize
    let apply: (LuskoCanvasOps.Padding, LuskoCanvasOps.Fill) -> Void
    let cancel: () -> Void

    @State private var top = 0
    @State private var left = 0
    @State private var bottom = 0
    @State private var right = 0
    @State private var fill = LuskoCanvasOps.Fill.edge

    private var padding: LuskoCanvasOps.Padding {
        LuskoCanvasOps.Padding(top: top, left: left, bottom: bottom, right: right)
    }

    private var result: LuskoPixelSize? {
        if case .success(let layout) = LuskoCanvasOps.expanded(original, padding: padding) { return layout.canvas }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(LuskoCapturePlusStrings.expandTitle).font(.headline)
            Text(LuskoCapturePlusStrings.pixelsFormat(original.width, original.height))
                .font(.caption).foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text(LuskoCapturePlusStrings.expandAllSides)
                    TextField("", value: Binding(get: { top == bottom && bottom == left && left == right ? top : 0 },
                                                 set: { let v = max(0, $0); top = v; bottom = v; left = v; right = v }),
                              format: .number)
                        .frame(width: 90)
                }
                GridRow {
                    Text(LuskoCapturePlusStrings.expandTop)
                    TextField("", value: Binding(get: { top }, set: { top = max(0, $0) }), format: .number).frame(width: 90)
                }
                GridRow {
                    Text(LuskoCapturePlusStrings.expandLeft)
                    TextField("", value: Binding(get: { left }, set: { left = max(0, $0) }), format: .number).frame(width: 90)
                }
                GridRow {
                    Text(LuskoCapturePlusStrings.expandBottom)
                    TextField("", value: Binding(get: { bottom }, set: { bottom = max(0, $0) }), format: .number).frame(width: 90)
                }
                GridRow {
                    Text(LuskoCapturePlusStrings.expandRight)
                    TextField("", value: Binding(get: { right }, set: { right = max(0, $0) }), format: .number).frame(width: 90)
                }
            }
            Picker(LuskoCapturePlusStrings.expandFill, selection: $fill) {
                Text(LuskoCapturePlusStrings.fillEdge).tag(LuskoCanvasOps.Fill.edge)
                Text(LuskoCapturePlusStrings.fillWhite).tag(LuskoCanvasOps.Fill.white)
                Text(LuskoCapturePlusStrings.fillBlack).tag(LuskoCanvasOps.Fill.black)
                Text(LuskoCapturePlusStrings.fillTransparent).tag(LuskoCanvasOps.Fill.transparent)
            }
            if let result {
                Text(LuskoCapturePlusStrings.expandResultFormat(result.width, result.height))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text(LuskoCapturePlusStrings.expandInvalid).font(.caption).foregroundStyle(.secondary)
            }
            Text(LuskoCapturePlusStrings.resizeFlattenNote).font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(LuskoCapturePlusStrings.resizeCancel, action: cancel).keyboardShortcut(.cancelAction)
                Button(LuskoCapturePlusStrings.expandApply) { apply(padding, fill) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(result == nil)
            }
        }
        .padding(18)
        .frame(width: 320)
    }
}
