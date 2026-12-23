// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Edit File: drop a picture or a video, do one or two things to it, save a copy. The descriptor and the persisted
// preferences. TEST-LINKED (build.sh's `Features/*/*.swift`); the running side is `Live/`, the views `Surface/`.
//
// Pictures open in the screenshot editor's own canvas and model with a simpler set of controls around them
// (`Live/LuskoEditFileSession.swift`), so there is one editor, not two. Videos go to the recorder's editor.
//
// Ships UNINSTALLED: adding it also makes it the one that answers Finder's Open With.

import Foundation

enum LuskoEditFileFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "editFile",
        group: .tools,
        symbolName: "crop.rotate",
        title: LuskoEditFileStrings.english.title,
        summary: LuskoEditFileStrings.english.summary,
        enabledKeys: [],
        permissions: [],
        energy: .idle,
        availableByDefault: false,
        settingsPageID: "editFile",
        panelSectionID: nil,
        isInstanced: false)
}

/// Where Save a copy puts the new file.
enum LuskoEditFilePlace: String, CaseIterable, Equatable, Sendable {
    /// Beside the file it was made from.
    case beside
    /// A folder the person picked.
    case folder
}

/// The file type a new copy starts on.
enum LuskoEditFileStartingFormat: String, CaseIterable, Equatable, Sendable {
    case same, jpeg, png, heic
}

struct LuskoEditFileOptions: Equatable, Sendable {
    var place = LuskoEditFilePlace.beside
    /// The picked folder's path; empty until one is picked, and then `place` may be `.folder`.
    var folder = ""
    var format = LuskoEditFileStartingFormat.same
    /// Keep the picture and its marks on this Mac when a copy is saved, so they can be moved again (`LuskoEditFileHistory`).
    var remember = true

    /// The folder a copy of `source` goes to.
    func destination(for source: URL) -> URL {
        guard place == .folder, folder.hasPrefix("/") else { return source.deletingLastPathComponent() }
        return URL(fileURLWithPath: folder, isDirectory: true)
    }
}

enum LuskoEditFileDefaults {
    static let placeKey = "mixer.editFile.saveTo"
    static let folderKey = "mixer.editFile.folder"
    static let formatKey = "mixer.editFile.fileType"
    /// True once the tool has been given its row in the Lusko menu (`LuskoEditFilePlacement`).
    static let placedKey = "mixer.editFile.menuPlaced"

    static let rememberKey = "mixer.editFile.rememberEdits"

    static let allKeys = [placeKey, folderKey, formatKey, placedKey, rememberKey]

    static var registered: [String: Any] {
        let options = LuskoEditFileOptions()
        return [placeKey: options.place.rawValue, folderKey: options.folder, formatKey: options.format.rawValue,
                placedKey: false, rememberKey: options.remember]
    }

    /// Anything unreadable falls back to how the tool starts.
    static func load(_ defaults: UserDefaults = .standard) -> LuskoEditFileOptions {
        var options = LuskoEditFileOptions()
        options.place = defaults.string(forKey: placeKey).flatMap(LuskoEditFilePlace.init) ?? options.place
        options.folder = defaults.string(forKey: folderKey) ?? options.folder
        options.format = defaults.string(forKey: formatKey).flatMap(LuskoEditFileStartingFormat.init) ?? options.format
        options.remember = defaults.object(forKey: rememberKey) as? Bool ?? options.remember
        if !options.folder.hasPrefix("/") { options.place = .beside }
        return options
    }

    static func save(_ options: LuskoEditFileOptions, _ defaults: UserDefaults = .standard) {
        defaults.set(options.place.rawValue, forKey: placeKey)
        defaults.set(options.folder, forKey: folderKey)
        defaults.set(options.format.rawValue, forKey: formatKey)
        defaults.set(options.remember, forKey: rememberKey)
    }
}

/// The row in the Lusko menu is the way in, so the first time the tool is added it gets one, once: somebody who turns it off
/// later is not overruled. The catalog's own default only shapes a new profile (see `LuskoOTPPlacement`).
enum LuskoEditFilePlacement {
    @discardableResult
    static func placeOnFirstInstall(isInstalled: Bool, in defaults: UserDefaults = .standard,
                                    persistentDomain: String? = Bundle.main.bundleIdentifier) -> Bool {
        guard isInstalled, !defaults.bool(forKey: LuskoEditFileDefaults.placedKey) else { return false }
        defer { defaults.set(true, forKey: LuskoEditFileDefaults.placedKey) }
        guard LuskoMenuPlacement.mode(for: LuskoEditFileFeature.descriptor.id, in: defaults) == .off else { return false }
        return LuskoMenuPlacement.set(.inMenu, for: LuskoEditFileFeature.descriptor.id, in: defaults, persistentDomain: persistentDomain)
    }
}
