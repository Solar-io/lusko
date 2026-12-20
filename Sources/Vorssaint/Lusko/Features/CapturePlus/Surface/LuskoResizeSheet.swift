// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G5. The resize sheet (matrix row E21, docs/lusko/WPG-SHOTTR.md
// section 22). APP-ONLY. Every number it shows comes from `LuskoImageOps.resized`,
// so the sheet and the tested maths cannot disagree.

import SwiftUI

struct LuskoResizeSheet: View {
    let original: LuskoPixelSize
    let scale: CGFloat
    let apply: (LuskoPixelSize, Bool) -> Void
    let cancel: () -> Void

    @State private var width: Int
    @State private var height: Int
    @State private var percent = 100.0
    @State private var lockAspect = true
    @State private var keepOnScreen = false

    init(original: LuskoPixelSize, scale: CGFloat,
         apply: @escaping (LuskoPixelSize, Bool) -> Void, cancel: @escaping () -> Void) {
        self.original = original
        self.scale = scale
        self.apply = apply
        self.cancel = cancel
        _width = State(initialValue: original.width)
        _height = State(initialValue: original.height)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(LuskoCapturePlusStrings.resizeTitle).font(.headline)
            Text(LuskoCapturePlusStrings.pixelsFormat(original.width, original.height))
                .font(.caption).foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text(LuskoCapturePlusStrings.resizeWidth)
                    TextField("", value: Binding(get: { width }, set: { edit(.width($0)) }), format: .number)
                        .frame(width: 90)
                }
                GridRow {
                    Text(LuskoCapturePlusStrings.resizeHeight)
                    TextField("", value: Binding(get: { height }, set: { edit(.height($0)) }), format: .number)
                        .frame(width: 90)
                }
                GridRow {
                    Text(LuskoCapturePlusStrings.resizePercent)
                    TextField("", value: Binding(get: { percent.rounded() }, set: { edit(.percent($0)) }),
                              format: .number)
                        .frame(width: 90)
                }
            }
            Toggle(LuskoCapturePlusStrings.resizeLock, isOn: $lockAspect)
            Toggle(LuskoCapturePlusStrings.resizeKeepOnScreen, isOn: $keepOnScreen)
            Text(LuskoCapturePlusStrings.resizeFlattenNote)
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(LuskoCapturePlusStrings.resizeCancel, role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button(LuskoCapturePlusStrings.resizeApply) {
                    apply(LuskoPixelSize(width: width, height: height), keepOnScreen)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(width == original.width && height == original.height)
            }
        }
        .padding(20)
        .frame(width: 340)
    }

    private func edit(_ change: LuskoResizeEdit) {
        let result = LuskoImageOps.resized(original, edit: change, lockAspect: lockAspect,
                                           other: other(for: change))
        width = result.width
        height = result.height
        switch change {
        case .percent(let value): percent = value
        default: percent = Double(result.width) / Double(max(original.width, 1)) * 100
        }
    }

    private func other(for change: LuskoResizeEdit) -> Int? {
        switch change {
        case .width: return height
        case .height: return width
        case .percent: return nil
        }
    }
}
