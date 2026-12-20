// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E's user-visible strings, in a file of ours.
//
// Same rule as `LuskoWebStrings` and `Lusko/LuskoStrings.swift` (plan §2.4):
// English only, never in upstream's 13 localisation files.

import Foundation

enum LuskoCameraMicStrings {
    static let title = "Camera & Mic"
    static let summary =
        "Keeps your webcam's white balance and other settings after a replug or "
        + "a wake, pins the mic your calls use, and checks whether it is ready "
        + "for a call."

    // MARK: Shared

    /// The Q6 enable key's switch. Same key, same meaning as upstream's
    /// Command Bar row "Turn on/off Camera & Mic" (`toggle.cameraMic`).
    static let captureToggle = "Camera & mic access"
    static let captureToggleDetail =
        "Lets Fix my color use the camera, and the level meter and mic check use the "
        + "microphone. Camera presets and the mic pin work with this off: they need no "
        + "camera or microphone permission."
    static let captureOffHint = "Turn on Camera & mic access to use this."
    static let openSettings = "Open Settings"

    static func ago(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        if s < 60 { return "just now" }
        if s < 3600 { return "\(s / 60) min ago" }
        if s < 86_400 { return "\(s / 3600) h ago" }
        return "\(s / 86_400) d ago"
    }

    // MARK: Camera

    enum Camera {
        static let section = "Camera"
        static let notConnected = "Camera not connected"
        static let noCamera = "No UVC camera is connected."
        static let noPreset = "No preset"
        static let presetLabel = "Preset"
        static let reapply = "Reapply"
        static let useDesk = "Use Desk 6200K"
        static let notApplied = "Not applied yet"
        static let controls = "Controls"
        static let presets = "Presets"
        static let saveCurrent = "Save current as preset…"
        static let presetNamePlaceholder = "Preset name"
        static let setActive = "Use"
        static let active = "Active"
        static let delete = "Delete"
        static let rename = "Rename"
        static let reapplyHeader = "Re-apply the active preset"
        static let onConnect = "When the camera is plugged in"
        static let onWake = "When the Mac wakes"
        static let onStreamStart = "When an app starts the camera"
        static let history = "Recent re-applies"
        static let noHistory = "Nothing re-applied yet."
        static let auto = "Auto"
        static let readFailed = "Could not read"
        static let tccNote =
            "Presets and re-apply talk to the camera directly and need no camera permission. "
            + "Only Fix my color looks at the picture."
        static let framingNote =
            "Zoom and pan/tilt are remembered and restored with the same triggers as the preset."
        static let forgetFraming = "Forget zoom and pan/tilt"
        static let iContactNote =
            "If the camera vendor's own app (iContact Control) is running, it may change these "
            + "settings too. Quit it if a preset keeps drifting."

        static func status(_ result: LuskoCameraApplyResult, now: TimeInterval) -> String {
            let when = ago(now - result.finishedAt)
            switch result.outcome {
            case .verified:
                if let kelvin = result.applied.first(where: { $0.control.name == "white-balance-temp" })?.value {
                    return "Verified \(kelvin) K · \(when)"
                }
                return "Verified · \(when)"
            case let .drifted(names): return "Drifted: \(names.joined(separator: ", ")) · \(when)"
            case let .failed(detail): return "Failed: \(detail) · \(when)"
            case let .skipped(reason):
                switch reason {
                case .noPreset: return "No preset chosen"
                case .noCamera: return notConnected
                case .nothingToApply: return "The preset has nothing this camera supports"
                }
            }
        }
    }

    // MARK: Fix my color

    enum FixColor {
        static let title = "Fix my color"
        static let detail =
            "Looks at the picture, then moves white balance (and, if it helps, a small hue "
            + "correction) toward neutral. Nothing leaves this Mac."
        static let modeNeutral = "Neutral surfaces"
        static let modeFace = "My face"
        static let skinHue = "Skin hue target"
        static let skinHueDetail = "55° is a starting point; calibrate it to how you look on a good day."
        static let run = "Fix my color"
        static let cancel = "Cancel"
        static let save = "Save as preset"
        static let savedName = "Fixed color"
        static let measuring = "Measuring the picture…"
        static let probing = "Checking how the camera responds…"
        static func searching(_ kelvin: Int) -> String { "Trying \(kelvin) K…" }
        static func hue(_ hue: Int) -> String { "Trying hue \(hue)…" }
        static let unresponsive = "The camera did not respond to white-balance temperature."
        static let cancelled = "Cancelled. The camera is back where it was."
        static let restoredNote = "The camera's previous values were restored."
        static let restoreFailed = "Could not restore the previous values; check the camera's controls."
        static let fellBack = "No face was found, so neutral surfaces were used."
        static let before = "Before"
        static let after = "After"
        static let noCamera = "Connect a UVC camera to use Fix my color."
        static let busy = "Another app may be using the camera; macOS lets both use it."
    }

    // MARK: Mic

    enum Mic {
        static let section = "Microphone"
        static let pinOn = "Keep this mic selected"
        static let pinOffNote = "Off until you turn it on. Camera & Mic does not change your input."
        static let pinLabel = "Calls use"
        static let notPinned = "Not pinned"
        static let pinNone = "Don't pin"
        static let virtualTag = "virtual"
        static let unavailable = "not connected"
        static let ownerPriority = "Audio device priority is choosing your mic. Camera & Mic writes nothing."
        static let ownerUpstream = "The volume mixer keeps this mic selected."
        static let ownerLusko = "Camera & Mic keeps this mic selected."
        static let otherEnforcer =
            "Another app keeps switching the input away (often another app with its own volume mixer). Camera & Mic "
            + "stopped switching it back. Pick the same mic there, or turn its preferred mic off."
        static let levelPin = "Level pin"
        static let levelPinDetail =
            "Puts your chosen input level back when the mic reconnects, the Mac wakes or the app "
            + "starts. Off until you set it."
        static let levelPinOn = "Pin the input level"
        static let modeLabel = "When"
        static let modeReconnect = "On reconnect"
        static let modeHold = "Always hold"
        static let holdWarning =
            "Always hold fights automatic gain. If Teams adjusts your level, use On reconnect."
        static let fight =
            "Another app keeps changing the input level (Teams: Settings → Devices → Automatically "
            + "adjust mic sensitivity). Turn that off or use 'on reconnect' mode."
        static let mutedNote = "While the mic is muted, the level pin writes nothing."
        static func levelState(_ pin: LuskoMicLevelPinConfig) -> String {
            guard pin.enabled, let scalar = pin.scalar else { return "Level pin off" }
            let when = pin.mode == .hold ? "held" : "on reconnect"
            return "Level \(MicCheck.percent(scalar)) \(when)"
        }
        static let meter = "Show level"
        static let meterNote = "macOS shows the orange mic indicator while the meter runs. It stops after 60 s."
        static let micModes = "Mic Modes…"
        static let micModesHint = "Start the check or the meter to change mode."
        static let modeIsPerApp =
            "Mic modes are per app: pick Voice Isolation for Lusko once, even if Teams already uses it."
        static func currentMode(_ name: String, active: Bool) -> String {
            active ? "Mode: \(name)" : "Mode for Lusko: \(name)"
        }
        static let check = "Mic check…"
        static let permissionDenied = "Microphone access is off for Lusko."
    }

    // MARK: Mic check run

    enum CheckRun {
        static let title = "Mic check"
        static let detail =
            "10 seconds: stay quiet, read a sentence, stay quiet. It measures your level, "
            + "background noise and echo against your target (−18 to −16 LUFS, peaks below −1 dBFS)."
        static let headphones = "I'm on headphones"
        static let start = "Start check"
        static let stop = "Stop"
        static let warmup = "Getting ready…"
        static let quiet = "Stay quiet"
        static let read = "Read this aloud: \"The quick brown fox jumps over the lazy dog, then naps in the sun.\""
        static let quietAgain = "Stay quiet"
        static let burst = "Listening for echo…"
        static let analysing = "Analysing…"
        static let notPinned = "Your pinned mic isn't the current input."
        static let noPin = "Pin a mic first."
        static let apply = "Apply suggested level"
        static let applied = "Level pinned. It is put back on reconnect."
        static let duckingNote = "Other audio is briefly quieter while the check runs."
        static let wavNote = "The recording is kept as mic-check.wav in Lusko's temp folder until the next check."
        static let speech = "Speech loudness"
        static let peak = "Peak"
        static let noise = "Noise floor"
        static let snr = "Voice above noise"
        static let echo = "Echo residual"
        static let tail = "Room tail"
        static let withVI = "measured with Voice Isolation"
        static let withoutVI = "measured without Voice Isolation"
        static let viUnverified = "Voice Isolation selected; whether it applies to this check is not yet verified (S2)"
    }

    // MARK: Mic check verdicts (docs/lusko/WPE-CAMERA-MIC.md §4.8)

    enum MicCheck {
        static let onTarget = "On target for Teams"
        static let tooQuiet = "Too quiet"
        static let loud = "Loud"
        static let noSpeech = "No speech was heard. Check that the pinned mic is the one in front of you."
        static let clipping = "Clipping — lower the level"
        static let peaksHot = "Peaks are hot; lower slightly"
        static let peaksOK = "Peaks have headroom"
        static let quietRoom = "Quiet background"
        static let someNoise = "Some background noise"
        static let noisy = "Noisy; is Voice Isolation on for Lusko?"
        static let snrGood = "Your voice stands well clear of the background"
        static let snrWarn = "Your voice is only moderately clear of the background"
        static let snrBad = "The background is close to your voice level"
        static let noEcho = "No echo will reach the call"
        static let slightEcho = "Slight echo; lower speaker volume or use headphones"
        static let badEcho = "The other side will hear themselves"
        static let tailGood = "The room is dry"
        static let tailWarn = "The room rings a little"
        static let tailBad = "The room is echoey; soft furnishings or a closer mic help"

        static let levelIsRight = "Level is right"
        static let atMaximum = "Already at maximum; Teams' automatic gain will have to do the rest"
        static let approximateNote = " (approximate — run the check again)"
        /// §16.11: the guard trimmed a big move.
        static let guardedNote = " That's a big change, so check the mic's own gain and placement too."
        /// §16.11: the slider has no room left inside 15–90 %.
        static let checkGainLouder =
            "The input level would leave its usable range (15–90 %). Move closer to the mic or raise the mic's own gain."
        static let checkGainQuieter =
            "The input level would leave its usable range (15–90 %). Move back from the mic or lower the mic's own gain."
        /// §16.11: the check reports the mode it ran under.
        static func modeLine(_ name: String) -> String { "Mic mode during the check: \(name)" }
        static let voiceIsolationHint =
            "Choose Voice Isolation for Lusko in Control Center → Mic Mode, so the check hears what your calls hear."
        static let levelSource = "Level measured on the mic itself, before voice processing."
        static let rawUnavailable =
            "No level suggestion this time: Lusko couldn't read the mic before voice processing."
        static let ungraded = "not graded (no echo cancelling)"

        static func percent(_ scalar: Double) -> String { "\(Int((scalar * 100).rounded())) %" }

        /// English-only strings (plan §2.4), so the decimal point is fixed too.
        static func decibels(_ value: Double) -> String {
            String(format: "%.1f dB", locale: Locale(identifier: "en_US_POSIX"), abs(value))
        }

        /// The suggestion sentence. `remainingDB` is what still separates the
        /// predicted loudness from the bottom of the target band.
        static func suggestion(kind: LuskoMicCheckAnalysis.Suggestion.Kind, deltaDB: Double,
                               current: Double, new: Double, limitedByPeak: Bool,
                               approximate: Bool, guarded: Bool, remainingDB: Double) -> String {
            switch kind {
            case .levelIsRight:
                return levelIsRight
            case .atMaximum:
                return atMaximum
            case .checkGain:
                return deltaDB > 0 ? checkGainLouder : checkGainQuieter
            case .change:
                let verb = deltaDB > 0 ? "Raise" : "Lower"
                var text = "\(verb) input level \(decibels(deltaDB)) "
                    + "(\(percent(current)) → \(percent(new)))."
                if limitedByPeak && deltaDB > 0 {
                    text += " Peaks stop it going higher"
                    let remaining = Int(remainingDB.rounded())
                    text += remaining > 0
                        ? "; Teams' automatic gain will close the remaining ~\(remaining) dB."
                        : "."
                }
                return text + (approximate ? approximateNote : "") + (guarded ? guardedNote : "")
            }
        }
    }
}
