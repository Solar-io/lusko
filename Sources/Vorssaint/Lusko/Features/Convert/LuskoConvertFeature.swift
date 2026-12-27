// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Converter: drop pictures, videos, sound files and PDFs, pick what each kind becomes, get new files. The descriptor and
// the remembered choices. TEST-LINKED; the running side is `Live/`, the views `Surface/`, the work `LuskoConvertEngine`.
//
// Ships UNINSTALLED, like Edit File.

import Foundation

enum LuskoConvertFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "convert",
        group: .tools,
        symbolName: "arrow.triangle.2.circlepath",
        title: LuskoConvertStrings.english.title,
        summary: LuskoConvertStrings.english.summary,
        enabledKeys: [],
        permissions: [],
        energy: .idle,
        availableByDefault: false,
        settingsPageID: "convert",
        panelSectionID: nil,
        isInstanced: false)
}

struct LuskoConvertOptions: Equatable, Sendable {
    var formats: [LuskoConvertKind: LuskoConvertFormat] = [:]
    /// The size limit in MB; zero for none.
    var megabytes = 0.0
    /// For videos: the size to make them, nil for Lusko to choose, and the shape to cut out.
    var resolution: MediaResolution?
    var crop = MediaCrop.original
    var place = LuskoEditFilePlace.beside
    var folder = ""
    var onePDF = false
    /// What the pages on the PDF board become.
    var pages = LuskoConvertPDFFormat.pdf

    func format(for kind: LuskoConvertKind) -> LuskoConvertFormat { formats[kind] ?? .starting(for: kind) }
    var limit: Int? { LuskoConvertLimit.bytes(megabytes: megabytes) }
    /// Nil for beside each source.
    var target: URL? { place == .folder && folder.hasPrefix("/") ? URL(fileURLWithPath: folder, isDirectory: true) : nil }
}

enum LuskoConvertDefaults {
    static let megabytesKey = "mixer.convert.limitMB"
    static let resolutionKey = "mixer.convert.videoResolution"
    static let cropKey = "mixer.convert.videoCrop"
    static let placeKey = "mixer.convert.saveTo"
    static let folderKey = "mixer.convert.folder"
    static let onePDFKey = "mixer.convert.onePDF"
    static let pagesKey = "mixer.convert.format.pages"
    static let placedKey = "mixer.convert.menuPlaced"
    static func formatKey(_ kind: LuskoConvertKind) -> String { "mixer.convert.format.\(kind.rawValue)" }

    static var allKeys: [String] {
        [megabytesKey, resolutionKey, cropKey, placeKey, folderKey, onePDFKey, pagesKey, placedKey] + LuskoConvertKind.allCases.map(formatKey)
    }

    static var registered: [String: Any] {
        var values: [String: Any] = [megabytesKey: 0.0, resolutionKey: "", cropKey: MediaCrop.original.rawValue, placeKey: LuskoEditFilePlace.beside.rawValue, folderKey: "",
                                     onePDFKey: false, pagesKey: LuskoConvertPDFFormat.pdf.rawValue, placedKey: false]
        for kind in LuskoConvertKind.allCases { values[formatKey(kind)] = LuskoConvertFormat.starting(for: kind).rawValue }
        return values
    }

    /// Anything unreadable falls back to how the tool starts.
    static func load(_ defaults: UserDefaults = .standard) -> LuskoConvertOptions {
        var options = LuskoConvertOptions()
        for kind in LuskoConvertKind.allCases {
            let stored = defaults.string(forKey: formatKey(kind)).flatMap(LuskoConvertFormat.init)
            if let stored, LuskoConvertFormat.choices(for: kind).contains(stored) { options.formats[kind] = stored }
        }
        let megabytes = defaults.double(forKey: megabytesKey)
        options.megabytes = LuskoConvertLimit.bytes(megabytes: megabytes) == nil ? 0 : megabytes
        options.resolution = defaults.string(forKey: resolutionKey).flatMap(MediaResolution.init)
        options.crop = defaults.string(forKey: cropKey).flatMap(MediaCrop.init) ?? options.crop
        options.place = defaults.string(forKey: placeKey).flatMap(LuskoEditFilePlace.init) ?? options.place
        options.folder = defaults.string(forKey: folderKey) ?? options.folder
        options.onePDF = defaults.bool(forKey: onePDFKey)
        options.pages = defaults.string(forKey: pagesKey).flatMap(LuskoConvertPDFFormat.init) ?? options.pages
        if !options.folder.hasPrefix("/") { options.place = .beside }
        return options
    }

    static func save(_ options: LuskoConvertOptions, _ defaults: UserDefaults = .standard) {
        for kind in LuskoConvertKind.allCases { defaults.set(options.format(for: kind).rawValue, forKey: formatKey(kind)) }
        defaults.set(options.megabytes, forKey: megabytesKey)
        defaults.set(options.resolution?.rawValue ?? "", forKey: resolutionKey)
        defaults.set(options.crop.rawValue, forKey: cropKey)
        defaults.set(options.place.rawValue, forKey: placeKey)
        defaults.set(options.folder, forKey: folderKey)
        defaults.set(options.onePDF, forKey: onePDFKey)
        defaults.set(options.pages.rawValue, forKey: pagesKey)
    }
}

/// What a caller (the Shelf, the command bar) has already chosen when it opens the Converter.
struct LuskoConvertPreset: Equatable, Sendable {
    var formats: [LuskoConvertKind: LuskoConvertFormat] = [:]
    /// Nil leaves the remembered limit; zero takes it off.
    var megabytes: Double?

    func applied(to options: LuskoConvertOptions) -> LuskoConvertOptions {
        var options = options
        for (kind, format) in formats where LuskoConvertFormat.choices(for: kind).contains(format) { options.formats[kind] = format }
        if let megabytes { options.megabytes = LuskoConvertLimit.bytes(megabytes: megabytes) == nil ? 0 : megabytes }
        return options
    }
}

/// The row in the Lusko menu is the way in, so the first time the tool is added it gets one, once (as Edit File).
enum LuskoConvertPlacement {
    @discardableResult
    static func placeOnFirstInstall(isInstalled: Bool, in defaults: UserDefaults = .standard,
                                    persistentDomain: String? = Bundle.main.bundleIdentifier) -> Bool {
        guard isInstalled, !defaults.bool(forKey: LuskoConvertDefaults.placedKey) else { return false }
        defer { defaults.set(true, forKey: LuskoConvertDefaults.placedKey) }
        guard LuskoMenuPlacement.mode(for: LuskoConvertFeature.descriptor.id, in: defaults) == .off else { return false }
        return LuskoMenuPlacement.set(.inMenu, for: LuskoConvertFeature.descriptor.id, in: defaults,
                                      persistentDomain: persistentDomain)
    }
}
