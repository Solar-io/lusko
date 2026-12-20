// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Which microphone dictation listens to. TEST-LINKED, Foundation only: the choice is stored by the device's stable
// identifier (its UID, which survives a restart and a re-plug; an index does not), and "" means the System default,
// which follows whatever macOS has as the input at the moment each recording starts. A saved device that is not
// connected means this recording uses the System default. The CoreAudio side lives in `Live/LuskoDictationInputDevices`.

import Foundation

struct LuskoDictationInputDevice: Equatable, Sendable, Identifiable {
    let uid: String
    let name: String
    var id: String { uid }
}

enum LuskoDictationInputChoice {
    /// What a recording does for the saved choice and the inputs connected right now.
    struct Resolution: Equatable {
        /// The device to record from; nil is the System default.
        var device: LuskoDictationInputDevice?
        /// The saved device is not connected, so the System default is used instead.
        var fellBack: Bool
    }

    static func resolve(saved uid: String, available: [LuskoDictationInputDevice]) -> Resolution {
        guard !uid.isEmpty else { return Resolution(device: nil, fellBack: false) }
        if let found = available.first(where: { $0.uid == uid }) { return Resolution(device: found, fellBack: false) }
        return Resolution(device: nil, fellBack: true)
    }

    /// The picker's lines: the System default, every connected input, and, when the saved one is unplugged, a line
    /// saying so (so the picker still shows what is chosen).
    static func pickerRows(saved uid: String, savedName: String, available: [LuskoDictationInputDevice]) -> [(uid: String, title: String)] {
        var rows: [(uid: String, title: String)] = [("", LuskoDictationStrings.microphoneSystemDefault)]
        rows += available.map { ($0.uid, $0.name) }
        if !uid.isEmpty, !available.contains(where: { $0.uid == uid }) {
            rows.append((uid, LuskoDictationStrings.microphoneNotConnected(savedName)))
        }
        return rows
    }
}
