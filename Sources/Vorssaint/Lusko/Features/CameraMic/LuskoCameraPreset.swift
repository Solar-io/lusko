// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E. A named set of camera control values, and the ORDER they are written in
// (docs/lusko/WPE-CAMERA-MIC.md §4.3 step 5, §4.9).
//
// Presets are PARTIAL: only the controls they name are touched, so a white
// balance preset never moves focus or zoom.
//
// Ordering is the whole point of `plan`. A camera ignores a manual white
// balance written while auto white balance is still on, so the plan is:
//
//   (a) autos switching OFF
//   (b) manual values — clamped to GET_MIN/GET_MAX and snapped to GET_RES where
//       the camera told us a range, dropped when the same preset turns their
//       auto ON
//   (c) autos switching ON
//
// Mutation M-E4 (values before autos) is what T4 exists to catch.

import Foundation

struct LuskoCameraPreset: Equatable, Sendable {
    var id: String
    var name: String
    /// Control name (uvc-util spelling) → value. Unknown names are kept so a
    /// round trip never loses what an agent typed; `plan` skips them.
    var values: [String: LuskoUVCValue]

    /// The seeded preset (§4.9): manual white balance at 6200 K.
    static let deskID = "desk-6200k"
    static func desk6200K() -> LuskoCameraPreset {
        LuskoCameraPreset(id: deskID, name: "Desk 6200K",
                          values: ["auto-white-balance-temp": LuskoUVCValue(0),
                                   "white-balance-temp": LuskoUVCValue(6200)])
    }
}

/// One SET_CUR of a plan.
struct LuskoCameraPlanStep: Equatable, Sendable, CustomStringConvertible {
    let control: LuskoUVCControl
    let value: LuskoUVCValue
    var description: String { "\(control.name)=\(value)" }
}

struct LuskoCameraPlan: Equatable, Sendable {
    var steps: [LuskoCameraPlanStep]
    /// Names the preset carries that this camera cannot take: not in the
    /// catalog, or not supported by the camera. Reported, never sent.
    var skipped: [String]
    /// Manual values that were moved to fit the camera's range, as
    /// `name: requested → written`.
    var adjusted: [String]
}

extension LuskoCameraPreset {
    /// Builds the write order for this preset on a camera that supports
    /// `supported` (control names) and reported `ranges` (by name; absent means
    /// "no range known, write as is").
    static func plan(values: [String: LuskoUVCValue],
                     supported: Set<String>,
                     ranges: [String: LuskoUVCControlRange]) -> LuskoCameraPlan {
        var autosOff: [LuskoCameraPlanStep] = []
        var manuals: [LuskoCameraPlanStep] = []
        var autosOn: [LuskoCameraPlanStep] = []
        var skipped: [String] = []
        var adjusted: [String] = []

        // Catalog order inside each group, so a plan is deterministic.
        let known = Set(LuskoUVCControlCatalog.all.map(\.name))
        skipped += values.keys.filter { !known.contains($0) }

        for control in LuskoUVCControlCatalog.all {
            guard let value = values[control.name] else { continue }
            guard supported.contains(control.name) else {
                skipped.append(control.name)
                continue
            }
            if control.isAuto {
                let step = LuskoCameraPlanStep(control: control, value: value)
                if control.isAutoOn(value) { autosOn.append(step) } else { autosOff.append(step) }
                continue
            }
            // A manual value whose auto this preset switches ON would be
            // ignored by the camera (and then fail verification forever).
            if let autoName = control.autoControl, let autoValue = values[autoName],
               let auto = LuskoUVCControlCatalog.control(named: autoName),
               supported.contains(autoName), auto.isAutoOn(autoValue) {
                continue
            }
            let fitted = fit(value, to: ranges[control.name])
            if fitted != value { adjusted.append("\(control.name): \(value) → \(fitted)") }
            manuals.append(LuskoCameraPlanStep(control: control, value: fitted))
        }
        return LuskoCameraPlan(steps: autosOff + manuals + autosOn,
                               skipped: skipped.sorted(), adjusted: adjusted)
    }

    /// Clamps each component to [min, max] and snaps it onto the GET_RES grid
    /// that starts at min. With no range the value is returned unchanged.
    static func fit(_ value: LuskoUVCValue, to range: LuskoUVCControlRange?) -> LuskoUVCValue {
        guard let range,
              range.minimum.components.count == value.components.count,
              range.maximum.components.count == value.components.count else { return value }
        var out: [Int] = []
        for index in value.components.indices {
            let low = range.minimum.components[index]
            let high = range.maximum.components[index]
            guard low <= high else { out.append(value.components[index]); continue }
            var component = min(max(value.components[index], low), high)
            let step = index < range.resolution.components.count
                ? abs(range.resolution.components[index]) : 1
            if step > 1 {
                let steps = (Double(component - low) / Double(step)).rounded()
                component = min(low + Int(steps) * step, high)
            }
            out.append(component)
        }
        return LuskoUVCValue(out)
    }

    /// The read-back test (§4.3 step 7): every component within ±GET_RES of
    /// what was written, and never tighter than ±1… except for the autos,
    /// whose values are modes, not quantities. A boolean auto matches on
    /// truthiness (the spec allows any non-zero for "on"); a bitmap mode must
    /// match exactly.
    static func readBackMatches(_ control: LuskoUVCControl, wrote: LuskoUVCValue,
                                read: LuskoUVCValue, range: LuskoUVCControlRange?) -> Bool {
        guard wrote.components.count == read.components.count else { return false }
        if control.isAuto {
            if control.layout.fields.first?.type == .boolean {
                return (wrote.scalar != 0) == (read.scalar != 0)
            }
            return wrote == read
        }
        for index in wrote.components.indices {
            let resolution = range.flatMap {
                index < $0.resolution.components.count ? abs($0.resolution.components[index]) : nil
            } ?? 1
            if abs(wrote.components[index] - read.components[index]) > max(1, resolution) {
                return false
            }
        }
        return true
    }
}
