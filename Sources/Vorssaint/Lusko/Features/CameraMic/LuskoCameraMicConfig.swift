// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E. `config.json` → `extras["cameraMic"]` (docs/lusko/WPE-CAMERA-MIC.md §4.9).
//
// No edit to `LuskoConfigDocument`: it keeps unknown top-level keys verbatim,
// and this codec does the same one level down — every object it reads keeps
// the keys it does not know, so a round trip never loses what an agent typed.
//
// Decoding never throws. Config is hand- and agent-edited, so a wrong type
// degrades to the default for that field and becomes a `LuskoConfigProblem`
// (warning) that `--config-validate` and the page show.
//
// SEEDING is a one-shot preference (`mixer.cameraMic.didSeed`), the WP-C
// pattern (`LuskoWebSeed`). The first UVC camera bound that supports white
// balance gets "Desk 6200K" ONCE; deleting it afterwards sticks (T9, M-E9).
// `activePreset` stays null: the camera is never changed without a user action.

import Foundation

/// Every `UserDefaults` key Camera & Mic owns, spelled once and namespaced
/// like `LuskoWebPortalKeys`.
enum LuskoCameraMicKeys {
    static let prefix = "mixer.cameraMic"

    /// Set once "Desk 6200K" has been offered. See the file header.
    static let didSeed = "\(prefix).didSeed"

    /// The feature's one enable key (owner question Q6, option (c)). On, the
    /// camera and microphone functions — Fix my color, the level meter and the
    /// mic check — may run, and upstream's Permissions tab lists Camera & Mic
    /// as a camera and microphone user. Off, they are unavailable and the tab
    /// does not list it. UVC re-apply needs no TCC grant and ignores this key.
    /// Upstream's install path switches it on at first install, as it does
    /// every feature's main control.
    static let captureEnabled = "\(prefix).captureEnabled"

    /// The mic pin's own switch. SEEDED OFF (absent reads false), like
    /// `LuskoMicLevelPinConfig.enabled`: Camera & Mic never writes the system
    /// default input until the user turns this on on our page. Upstream's
    /// `preferredInputDevice` may hold a UID left by its volume mixer; that
    /// alone is not consent to enforce it (QA defect, §16.9).
    static let micPinEnabled = "\(prefix).micPinEnabled"

    /// Face mode's skin hue angle h_ab in degrees (owner decision Q3: a
    /// preference, calibrated on the owner in live phase L7). Absent reads as
    /// `LuskoColorCastEstimator.defaultSkinHueTarget` (55°).
    static let skinHueTarget = "\(prefix).skinHueTarget"

    /// Fix my color's last mode (`LuskoColorCastMode` raw value).
    static let colorMode = "\(prefix).colorMode"

    /// Spike S2's verdict (Q4): true when Lusko's Voice Isolation mode is
    /// proven to act on the check's capture path, false when it is proven not
    /// to. Absent until S2 runs, and the check then says so.
    static let voiceIsolationApplies = "\(prefix).voiceIsolationApplies"

    /// The skin hue target, sanitised: absent or out of 0…360 reads as 55°.
    static func skinHue(_ defaults: UserDefaults) -> Double {
        guard defaults.object(forKey: skinHueTarget) != nil else {
            return LuskoColorCastEstimator.defaultSkinHueTarget
        }
        let value = defaults.double(forKey: skinHueTarget)
        return (0...360).contains(value) ? value : LuskoColorCastEstimator.defaultSkinHueTarget
    }
}

struct LuskoCameraReapplyOptions: Equatable, Sendable {
    var onConnect = true
    var onWake = true
    var onStreamStart = true
}

struct LuskoCameraConfig: Equatable, Sendable {
    var match: LuskoCameraMatch
    var name: String
    var activePreset: String?
    var reapply = LuskoCameraReapplyOptions()
    var presets: [LuskoCameraPreset] = []
    /// The camera's last framing: the zoom and pan/tilt the person set, kept
    /// apart from presets so a colour preset never moves the camera. Only
    /// `framingControls` are ever stored here.
    var framing: [String: LuskoUVCValue] = [:]
    /// Keys of this camera object that the codec does not know.
    var extras: [String: LuskoJSONValue] = [:]

    /// The controls Lusko remembers as framing. Zoom needs its pan/tilt: on
    /// most webcams a zoom restored without them lands on the wrong part of the
    /// picture. Roll and focus stay out (focus has its own auto switch).
    static let framingControls: Set<String> = ["zoom-abs", "pan-tilt-abs"]

    /// Controls a PRESET never carries, so a colour preset cannot move the
    /// camera (§4.9 "presets are partial"). Framing is stored apart from them.
    static let positionalControls: Set<String> = framingControls.union(["roll-abs", "focus-abs", "auto-focus"])

    var activePresetValues: [String: LuskoUVCValue]? {
        guard let activePreset else { return nil }
        return presets.first { $0.id == activePreset }?.values
    }

    /// What a re-apply writes: the active preset's values plus the remembered
    /// framing (framing wins on a clash). Nil when there is neither.
    var reapplyValues: [String: LuskoUVCValue]? {
        let preset = activePresetValues
        guard preset != nil || !framing.isEmpty else { return nil }
        return (preset ?? [:]).merging(framing) { _, framed in framed }
    }
}

struct LuskoMicLevelPinConfig: Equatable, Sendable {
    enum Mode: String, Sendable { case reconnect, hold }
    /// SEEDED OFF. No code path writes the input level until the user turns
    /// this on (owner rule, T19).
    var enabled = false
    var deviceUID: String?
    var scalar: Double?
    var mode: Mode = .reconnect
}

struct LuskoCameraMicConfig: Equatable, Sendable {
    static let extrasKey = "cameraMic"

    var cameras: [LuskoCameraConfig] = []
    var levelPin = LuskoMicLevelPinConfig()
    /// Unknown keys of the `cameraMic` object itself.
    var extras: [String: LuskoJSONValue] = [:]
    /// Unknown keys of the `mic` object.
    var micExtras: [String: LuskoJSONValue] = [:]
    /// Unknown keys of `mic.levelPin`.
    var levelPinExtras: [String: LuskoJSONValue] = [:]

    /// The camera entry whose `match` accepts `identity`. A serial-specific
    /// match wins over a serial-less one.
    func cameraIndex(for identity: LuskoCameraIdentity) -> Int? {
        let candidates = cameras.indices.filter { cameras[$0].match.matches(identity) }
        return candidates.first { cameras[$0].match.serial != nil } ?? candidates.first
    }
}

// MARK: - Decode

extension LuskoCameraMicConfig {
    init(document: LuskoConfigDocument) {
        self.init(json: document.extras[Self.extrasKey])
    }

    init(json: LuskoJSONValue?) {
        self.init()
        guard let object = json?.objectValue else { return }
        extras = object.filter { !["cameras", "mic"].contains($0.key) }
        cameras = (object["cameras"]?.arrayValue ?? []).compactMap(Self.decodeCamera)
        if let mic = object["mic"]?.objectValue {
            micExtras = mic.filter { $0.key != "levelPin" }
            if let pin = mic["levelPin"]?.objectValue {
                levelPinExtras = pin.filter { !["enabled", "deviceUID", "scalar", "mode"].contains($0.key) }
                levelPin.enabled = pin["enabled"]?.boolValue ?? false
                levelPin.deviceUID = pin["deviceUID"]?.stringValue
                levelPin.scalar = pin["scalar"]?.doubleValue
                levelPin.mode = pin["mode"]?.stringValue.flatMap(LuskoMicLevelPinConfig.Mode.init) ?? .reconnect
            }
        }
    }

    private static func decodeCamera(_ json: LuskoJSONValue) -> LuskoCameraConfig? {
        guard let object = json.objectValue,
              let match = object["match"]?.objectValue,
              let vendor = LuskoCameraMatch.parseID(match["vendorID"]),
              let product = LuskoCameraMatch.parseID(match["productID"]) else { return nil }
        var camera = LuskoCameraConfig(
            match: LuskoCameraMatch(vendorID: vendor, productID: product,
                                    serial: match["serial"]?.stringValue),
            name: object["name"]?.stringValue ?? "Camera",
            activePreset: object["activePreset"]?.stringValue)
        if let reapply = object["reapply"]?.objectValue {
            camera.reapply.onConnect = reapply["onConnect"]?.boolValue ?? true
            camera.reapply.onWake = reapply["onWake"]?.boolValue ?? true
            camera.reapply.onStreamStart = reapply["onStreamStart"]?.boolValue ?? true
        }
        camera.presets = (object["presets"]?.arrayValue ?? []).compactMap(decodePreset)
        camera.framing = decodeValues(object["framing"]?.objectValue ?? [:])
            .filter { LuskoCameraConfig.framingControls.contains($0.key) }
        camera.extras = object.filter {
            !["match", "name", "activePreset", "reapply", "presets", "framing"].contains($0.key)
        }
        return camera
    }

    private static func decodePreset(_ json: LuskoJSONValue) -> LuskoCameraPreset? {
        guard let object = json.objectValue, let id = object["id"]?.stringValue else { return nil }
        return LuskoCameraPreset(id: id, name: object["name"]?.stringValue ?? id,
                                 values: decodeValues(object["values"]?.objectValue ?? [:]))
    }

    private static func decodeValues(_ raw: [String: LuskoJSONValue]) -> [String: LuskoUVCValue] {
        var values: [String: LuskoUVCValue] = [:]
        for (name, raw) in raw {
            if let scalar = raw.intValue {
                values[name] = LuskoUVCValue(scalar)
            } else if let array = raw.arrayValue {
                let components = array.compactMap(\.intValue)
                if components.count == array.count, !components.isEmpty {
                    values[name] = LuskoUVCValue(components)
                }
            } else if let flag = raw.boolValue {
                values[name] = LuskoUVCValue(flag ? 1 : 0)
            }
        }
        return values
    }

    private static func encodeValues(_ values: [String: LuskoUVCValue]) -> LuskoJSONValue {
        .object(values.mapValues { value in
            value.scalar.map(LuskoJSONValue.int) ?? .array(value.components.map(LuskoJSONValue.int))
        })
    }
}

// MARK: - Encode

extension LuskoCameraMicConfig {
    var json: LuskoJSONValue {
        var object = extras
        object["cameras"] = .array(cameras.map(Self.encodeCamera))
        var mic = micExtras
        var pin = levelPinExtras
        pin["enabled"] = .bool(levelPin.enabled)
        pin["deviceUID"] = levelPin.deviceUID.map(LuskoJSONValue.string) ?? .null
        pin["scalar"] = levelPin.scalar.map(LuskoJSONValue.double) ?? .null
        pin["mode"] = .string(levelPin.mode.rawValue)
        mic["levelPin"] = .object(pin)
        object["mic"] = .object(mic)
        return .object(object)
    }

    /// Writes this config into `document.extras["cameraMic"]`.
    func store(into document: inout LuskoConfigDocument) {
        document.extras[Self.extrasKey] = json
    }

    private static func encodeCamera(_ camera: LuskoCameraConfig) -> LuskoJSONValue {
        var object = camera.extras
        object["match"] = .object([
            "vendorID": .string(LuskoCameraMatch.hexID(camera.match.vendorID)),
            "productID": .string(LuskoCameraMatch.hexID(camera.match.productID)),
            "serial": camera.match.serial.map(LuskoJSONValue.string) ?? .null,
        ])
        object["name"] = .string(camera.name)
        object["activePreset"] = camera.activePreset.map(LuskoJSONValue.string) ?? .null
        object["reapply"] = .object(["onConnect": .bool(camera.reapply.onConnect),
                                     "onWake": .bool(camera.reapply.onWake),
                                     "onStreamStart": .bool(camera.reapply.onStreamStart)])
        object["presets"] = .array(camera.presets.map { preset in
            .object(["id": .string(preset.id), "name": .string(preset.name),
                     "values": encodeValues(preset.values)])
        })
        if camera.framing.isEmpty {
            object.removeValue(forKey: "framing")
        } else {
            object["framing"] = encodeValues(camera.framing)
        }
        return .object(object)
    }
}

// MARK: - Problems

extension LuskoCameraMicConfig {
    /// Every warning in the config. `ranges` are the connected cameras'
    /// GET_MIN/GET_MAX by camera key then control name; a camera that is not
    /// connected is checked against the catalog's wire types only.
    func problems(ranges: [String: [String: LuskoUVCControlRange]] = [:]) -> [LuskoConfigProblem] {
        var problems: [LuskoConfigProblem] = []
        func warn(_ scope: String, _ detail: String) {
            problems.append(LuskoConfigProblem(scope: scope, severity: .warning, detail: detail))
        }
        for camera in cameras {
            let cameraKey = camera.match.serial.map {
                "\(String(format: "%04x:%04x", camera.match.vendorID, camera.match.productID)):\($0)"
            } ?? String(format: "%04x:%04x", camera.match.vendorID, camera.match.productID)
            let scope = "cameraMic.cameras[\(cameraKey)]"
            var seen: Set<String> = []
            for preset in camera.presets {
                let presetScope = "\(scope).presets[\(preset.id)]"
                if !seen.insert(preset.id).inserted {
                    warn(presetScope, "Two presets share the id \"\(preset.id)\". Rename one; "
                         + "only the first is used.")
                }
                for (name, value) in preset.values.sorted(by: { $0.key < $1.key }) {
                    guard let control = LuskoUVCControlCatalog.control(named: name) else {
                        warn("\(presetScope).values.\(name)",
                             "\"\(name)\" is not a camera control Lusko knows. Use uvc-util's "
                             + "spelling, e.g. \"white-balance-temp\"; this value is ignored.")
                        continue
                    }
                    guard value.components.count == control.layout.fields.count else {
                        warn("\(presetScope).values.\(name)",
                             "\"\(name)\" takes \(control.layout.fields.count) number(s); "
                             + "this value is ignored.")
                        continue
                    }
                    if let range = ranges[cameraKey]?[name] {
                        let low = range.minimum.components, high = range.maximum.components
                        let outside = value.components.indices.contains {
                            $0 < low.count && $0 < high.count
                                && (value.components[$0] < low[$0] || value.components[$0] > high[$0])
                        }
                        if outside {
                            warn("\(presetScope).values.\(name)",
                                 "\(value) is outside this camera's range \(range.minimum)…"
                                 + "\(range.maximum); it will be clamped when applied.")
                        }
                    } else if (try? LuskoUVCCodec.encode(value, layout: control.layout)) == nil {
                        warn("\(presetScope).values.\(name)",
                             "\(value) does not fit \(name) "
                             + "(\(control.layout.typeDescription)); this value is ignored.")
                    }
                }
            }
            if let active = camera.activePreset, !camera.presets.contains(where: { $0.id == active }) {
                warn("\(scope).activePreset",
                     "\"\(active)\" names no preset of this camera. Pick one of: "
                     + camera.presets.map(\.id).joined(separator: ", ") + ".")
            }
        }
        return problems
    }
}

// MARK: - Seed

extension LuskoCameraMicConfig {
    /// Gives the first UVC camera bound with white-balance support the
    /// "Desk 6200K" preset, once per install. Returns true when it wrote
    /// something, so the caller knows to persist.
    ///
    /// The one-shot flag is set only when a seed is actually written: a first
    /// camera without white balance does not spend it.
    @discardableResult
    mutating func seedIfNeverSeeded(camera identity: LuskoCameraIdentity,
                                    name: String,
                                    supported: Set<String>,
                                    defaults: UserDefaults) -> Bool {
        guard !defaults.bool(forKey: LuskoCameraMicKeys.didSeed) else { return false }
        guard supported.contains("white-balance-temp"),
              supported.contains("auto-white-balance-temp") else { return false }
        let index: Int
        if let existing = cameraIndex(for: identity) {
            index = existing
        } else {
            cameras.append(LuskoCameraConfig(match: LuskoCameraMatch(identity), name: name,
                                             activePreset: nil))
            index = cameras.count - 1
        }
        if !cameras[index].presets.contains(where: { $0.id == LuskoCameraPreset.deskID }) {
            cameras[index].presets.append(.desk6200K())
        }
        defaults.set(true, forKey: LuskoCameraMicKeys.didSeed)
        return true
    }
}
