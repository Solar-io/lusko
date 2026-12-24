// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io

import Foundation

/// Release-note names for Lusko's own features. Upstream's alias table
/// (ReleaseChangeAliases) is an exhaustive switch over `AppFeature`, so each
/// feature we add needs a name there or "What's new" cannot tell a bullet
/// about it from an app-wide one; its test also demands every feature has one.
/// The hook is a single `default:` arm in that switch, so a new upstream
/// feature does not fail to compile: it silently gets no names until the
/// ReleaseDigest test that checks every feature has one fails by name.
enum LuskoReleaseAliases {
    static func aliases(for feature: AppFeature) -> [ReleaseChangeAliases.Alias] {
        switch feature {
        case .luskoConfig: return ["mixer config", "settings backup"]
        case .webPortal: return ["web portal"]
        case .cameraMic: return ["camera and mic", "camera and microphone"]
        case .float: return ["mixer float", "floating windows", "float windows"]
        case .capturePlus: return ["capture plus", "capture+"]
        case .cloudMount: return ["cloud mount", "cloud mounts"]
        case .flash: return ["mixer flash", "disk image writer"]
        case .renamer: return ["mixer renamer", "batch rename", "file renamer"]
        case .diskUsage: return ["disk usage", "mixer disk usage", "disk space", "space analyzer"]
        case .downloader: return ["mixer downloader", "video downloader"]
        case .measure: return ["mixer measure", "measure tool"]
        case .folderRules: return ["folder rules", "mixer organizer"]
        case .writer: return ["mixer strike", "strike", "text fixer"]
        case .player: return ["mixer player", "audio player", "youtube player", "player pill"]
        case .clipboardOrganizer: return ["clipboard organizer", "clipboard panel"]
        case .processes: return ["mixer processes", "processes window"]
        case .dictation: return ["dictation", "voice typing", "speech to text"]
        case .jiggler: return ["jiggler", "mouse jiggler", "keyboard jiggler"]
        case .deskSetups: return ["desk setups", "desk setup", "window arrangement"]
        case .askAI: return ["ask ai", "translate selection", "explain selection", "shorten selection", "selected text"]
        case .timeZones: return ["time zones", "world clock", "meeting finder"]
        case .nowPlaying: return ["now playing", "spotify", "apple music", "music control"]
        case .editFile: return ["edit file", "image editor", "photo editor", "picture editor"]
        case .convert: return ["converter", "convert file", "file converter", "compress video", "convert video"]
        case .meetingNotes: return ["meeting notes", "meeting recorder", "transcribe a call"]
        case .shareFiles: return ["share files", "share file"]
        case .jotCalc: return ["jotcalc", "calculator", "notepad calculator"]
        case .shareShield: return ["share shield", "screen share shield"]
        case .noticed: return ["lusko noticed", "snippet suggestions"]
        case .otp: return ["otp", "2fa", "two-factor", "authenticator", "one-time code", "totp"]
        default: return []
        }
    }
}
