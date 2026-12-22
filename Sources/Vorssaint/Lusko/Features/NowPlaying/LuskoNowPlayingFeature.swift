// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Now Playing: see and control Apple Music and Spotify from the menu bar or a small floating player. The descriptor and
// the persisted preferences. TEST-LINKED (build.sh's `Features/*/*.swift`); the running side is `Live/`, the views `Surface/`.
//
// Ships UNINSTALLED, like the Player: the person who adds it is the one macOS asks about controlling a music app. It is
// NOT the Player (YouTube audio) and claims neither the media keys nor the system's Now Playing.

import Foundation

enum LuskoNowPlayingFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "nowPlaying",
        group: .sound,
        symbolName: "music.quarternote.3",
        title: LuskoNowPlayingStrings.english.title,
        summary: LuskoNowPlayingStrings.english.summary,
        enabledKeys: [LuskoNowPlayingDefaults.enabledKey],
        permissions: [.automationPlayback],
        energy: .periodic,
        availableByDefault: false,
        settingsPageID: "nowPlaying",
        panelSectionID: nil,
        isInstanced: false)

    /// One menu bar item, there while the tool is on and shown in the menu bar.
    static func instances() -> [LuskoFeatureInstance] { instances(options: LuskoNowPlayingDefaults.load()) }

    static func instances(options: LuskoNowPlayingOptions) -> [LuskoFeatureInstance] {
        [LuskoFeatureInstance.sole(descriptor, wantsStatusItem: options.enabled && options.showInMenuBar)]
    }
}

/// How the menu bar item looks. The floating mini player is the fifth style; it is a window, so it has a switch of its
/// own and can be on beside any of these.
enum LuskoNowPlayingStyle: String, CaseIterable, Equatable, Sendable {
    case card, text, art, buttons
}

/// What the text style writes.
enum LuskoNowPlayingTextFields: String, CaseIterable, Equatable, Sendable {
    case artistTitle, title, artistTitleAlbum
}

enum LuskoNowPlayingTextLength: String, CaseIterable, Equatable, Sendable {
    case short, medium, long

    /// The most room the words may take, in points.
    var points: Double {
        switch self {
        case .short: return 120
        case .medium: return 210
        case .long: return 300
        }
    }
}

/// Which player shows when both are playing.
enum LuskoNowPlayingPreference: String, CaseIterable, Equatable, Sendable {
    case latest, music, spotify

    var app: LuskoNowPlayingApp? {
        switch self {
        case .latest: return nil
        case .music: return .music
        case .spotify: return .spotify
        }
    }
}

struct LuskoNowPlayingOptions: Equatable, Sendable {
    var enabled = true
    var showInMenuBar = true
    var style = LuskoNowPlayingStyle.card
    var miniPlayer = false
    var miniSize = LuskoNowPlayingMiniSize.medium
    var textFields = LuskoNowPlayingTextFields.artistTitle
    var textLength = LuskoNowPlayingTextLength.medium
    /// The song's title beside the buttons in the Buttons style.
    var buttonsTitle = false
    var music = true
    var spotify = true
    var preference = LuskoNowPlayingPreference.latest
    /// Off: no cover is read or downloaded anywhere.
    var covers = true

    /// The players this tool may read and control, in a fixed order.
    var apps: [LuskoNowPlayingApp] {
        LuskoNowPlayingApp.allCases.filter { $0 == .music ? music : spotify }
    }
}

enum LuskoNowPlayingDefaults {
    static let enabledKey = "mixer.nowPlaying.enabled"
    static let showInMenuBarKey = "mixer.nowPlaying.showInMenuBar"
    static let styleKey = "mixer.nowPlaying.style"
    static let miniPlayerKey = "mixer.nowPlaying.miniPlayer"
    static let miniSizeKey = "mixer.nowPlaying.miniSize"
    static let textFieldsKey = "mixer.nowPlaying.textFields"
    static let textLengthKey = "mixer.nowPlaying.textLength"
    static let buttonsTitleKey = "mixer.nowPlaying.buttonsTitle"
    static let musicKey = "mixer.nowPlaying.appleMusic"
    static let spotifyKey = "mixer.nowPlaying.spotify"
    static let preferenceKey = "mixer.nowPlaying.whenBothPlay"
    static let coversKey = "mixer.nowPlaying.covers"

    /// Where the mini player was left, "x,y". About this Mac's screens, so it stays out of the settings backup.
    static let miniOriginKey = "mixer.nowPlaying.miniOrigin"

    /// Registered through `LuskoRegistry.preferenceDefaults`, which is what puts every key in the settings backup.
    static var registered: [String: Any] { values(LuskoNowPlayingOptions()) }

    static func load(_ defaults: UserDefaults = .standard) -> LuskoNowPlayingOptions {
        var options = LuskoNowPlayingOptions()
        func flag(_ key: String, _ fallback: Bool) -> Bool { defaults.object(forKey: key) as? Bool ?? fallback }
        func choice<T: RawRepresentable>(_ key: String, _ fallback: T) -> T where T.RawValue == String {
            defaults.string(forKey: key).flatMap(T.init(rawValue:)) ?? fallback
        }
        options.enabled = flag(enabledKey, options.enabled)
        options.showInMenuBar = flag(showInMenuBarKey, options.showInMenuBar)
        options.style = choice(styleKey, options.style)
        options.miniPlayer = flag(miniPlayerKey, options.miniPlayer)
        options.miniSize = choice(miniSizeKey, options.miniSize)
        options.textFields = choice(textFieldsKey, options.textFields)
        options.textLength = choice(textLengthKey, options.textLength)
        options.buttonsTitle = flag(buttonsTitleKey, options.buttonsTitle)
        options.music = flag(musicKey, options.music)
        options.spotify = flag(spotifyKey, options.spotify)
        options.preference = choice(preferenceKey, options.preference)
        options.covers = flag(coversKey, options.covers)
        return options
    }

    /// Writes only what changed, so a setting nobody touched keeps following its default.
    static func save(_ options: LuskoNowPlayingOptions, _ defaults: UserDefaults = .standard) {
        let before = values(load(defaults))
        for (key, value) in values(options) where !(before[key] as? NSObject)!.isEqual(value) { defaults.set(value, forKey: key) }
    }

    private static func values(_ options: LuskoNowPlayingOptions) -> [String: Any] {
        [enabledKey: options.enabled, showInMenuBarKey: options.showInMenuBar, styleKey: options.style.rawValue,
         miniPlayerKey: options.miniPlayer, miniSizeKey: options.miniSize.rawValue,
         textFieldsKey: options.textFields.rawValue, textLengthKey: options.textLength.rawValue,
         buttonsTitleKey: options.buttonsTitle, musicKey: options.music, spotifyKey: options.spotify,
         preferenceKey: options.preference.rawValue, coversKey: options.covers]
    }

    static func miniOrigin(_ defaults: UserDefaults = .standard) -> CGPoint? {
        let parts = (defaults.string(forKey: miniOriginKey) ?? "").split(separator: ",").compactMap { Double($0) }
        guard parts.count == 2, parts.allSatisfy({ $0.isFinite && abs($0) < 100_000 }) else { return nil }
        return CGPoint(x: parts[0], y: parts[1])
    }

    static func setMiniOrigin(_ origin: CGPoint, _ defaults: UserDefaults = .standard) {
        defaults.set("\(Int(origin.x.rounded())),\(Int(origin.y.rounded()))", forKey: miniOriginKey)
    }
}
