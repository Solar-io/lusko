// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Converter's words, in English and German. TEST-LINKED.

import Foundation

struct LuskoConvertStrings: Equatable, Sendable {
    let language: AppLanguage

    static let english = LuskoConvertStrings(language: .enUS)
    static var current: LuskoConvertStrings { LuskoConvertStrings(language: LuskoLocale.language) }

    private func t(_ english: String, _ german: String) -> String { language == .de ? german : english }

    var title: String { t("Converter", "Konverter") }
    var summary: String {
        t("Turn pictures, videos, sound files and PDFs into other formats, or make them fit under a size.",
          "Bilder, Videos, Audiodateien und PDFs in andere Formate umwandeln oder unter eine Größe bringen.")
    }

    var dropTitle: String {
        t("Drop pictures, videos, sound files or PDFs here", "Bilder, Videos, Audiodateien oder PDFs hier ablegen")
    }
    var neverChanged: String { t("Your files are never changed. You get new ones.", "Deine Dateien werden nie verändert. Du bekommst neue.") }
    var chooseFiles: String { t("Choose files…", "Dateien auswählen …") }
    var addFiles: String { t("Add files…", "Dateien hinzufügen …") }
    var clear: String { t("Clear the list", "Liste leeren") }
    var convert: String { t("Convert", "Umwandeln") }
    var cancel: String { t("Cancel", "Abbrechen") }
    var remove: String { t("Remove from the list", "Aus der Liste entfernen") }
    var showInFinder: String { t("Show in Finder", "Im Finder zeigen") }
    var waiting: String { t("Ready", "Bereit") }
    var working: String { t("Converting…", "Wird umgewandelt …") }

    func kind(_ kind: LuskoConvertKind) -> String {
        switch kind {
        case .picture: return t("Pictures become", "Bilder werden zu")
        case .video: return t("Videos become", "Videos werden zu")
        case .audio: return t("Sound files become", "Audiodateien werden zu")
        }
    }

    func format(_ format: LuskoConvertFormat, for kind: LuskoConvertKind) -> String {
        kind == .video && format.isSound ? t("\(format.name) (sound only)", "\(format.name) (nur Ton)") : format.name
    }

    var onePDF: String { t("All pictures in one PDF", "Alle Bilder in ein PDF") }

    var sizeLimit: String { t("Fit under", "Höchstens") }
    var anySize: String { t("Any size", "Beliebig groß") }
    var customSize: String { t("Other…", "Andere …") }
    var megabytes: String { "MB" }
    var notASize: String { t("Type a size in MB, such as 2.5.", "Gib eine Größe in MB ein, z. B. 2,5.") }
    var limitLossless: String {
        t("WAV, AIFF and FLAC keep every bit of the sound, so they cannot be squeezed to a size. M4A, MP3 and Opus can.",
          "WAV, AIFF und FLAC behalten den Ton vollständig und lassen sich nicht auf eine Größe bringen. M4A, MP3 und Opus schon.")
    }

    var resolution: String { t("Resolution", "Auflösung") }
    var automatic: String { t("Automatic", "Automatisch") }
    var currentSize: String { t("Current", "Aktuell") }
    var crop: String { t("Crop", "Zuschneiden") }

    func cropName(_ crop: MediaCrop) -> String {
        switch crop {
        case .original: return t("None", "Nicht")
        case .wide: return "16:9"
        case .classic: return "4:3"
        case .square: return "1:1"
        case .tall: return "9:16"
        }
    }

    /// The line under a video that has not been converted: what it is, then what it will be.
    func expectation(_ picture: LuskoConvertMedia.Picture, _ expected: LuskoConvertExpectation?) -> String {
        let now = "\(Int(picture.size.width)) × \(Int(picture.size.height)) · \(size(picture.bytes))"
        switch expected {
        case nil: return now
        case .exact(let width, let height, nil): return "\(now) → \(width) × \(height)"
        case .exact(let width, let height, let limit?):
            return "\(now) → \(width) × \(height), " + t("up to \(size(limit))", "höchstens \(size(limit))")
        case .atLeast(let width, let height, let limit):
            return "\(now) → "
                + t("\(width) × \(height) or sharper, up to \(size(limit))",
                    "\(width) × \(height) oder schärfer, höchstens \(size(limit))")
        case .cannotFit:
            return "\(now) → " + t("too long to fit that size", "zu lang für diese Größe")
        }
    }

    var saveTo: String { t("Save to", "Sichern in") }
    var beside: String { t("Next to the original", "Neben dem Original") }
    var oneFolder: String { t("One folder", "Ein Ordner") }
    var choose: String { t("Choose…", "Auswählen …") }
    var copiesSection: String { t("New files", "Neue Dateien") }
    var copiesNote: String {
        t("A new file never replaces one that is already there.", "Eine neue Datei ersetzt nie eine vorhandene.")
    }

    var noFFmpeg: String {
        t("This build has no ffmpeg, so WebP, WebM, MP3, Opus and formats such as MKV cannot be converted.",
          "Diese Version enthält kein ffmpeg. WebP, WebM, MP3, Opus und Formate wie MKV können nicht umgewandelt werden.")
    }

    func notTaken(_ name: String) -> String {
        t("“\(name)” is not a picture, video, sound file or PDF the Converter takes.",
          "„\(name)“ ist kein Bild, Video, Audio oder PDF, das der Konverter annimmt.")
    }

    var notAdded: String { t("Add the Converter in Lusko to convert files.", "Füge den Konverter in Lusko hinzu, um Dateien umzuwandeln.") }

    func note(_ note: LuskoConvertNote) -> String {
        switch note {
        case .lowerQuality: return t("lower quality", "geringere Qualität")
        case .smaller(let width, let height): return t("made smaller: \(width) × \(height)", "verkleinert: \(width) × \(height)")
        case .bitRate(let kilobits): return t("\(kilobits) kbit/s", "\(kilobits) kbit/s")
        case .firstFrameOnly: return t("first frame only", "nur das erste Bild")
        case .stereo: return t("surround mixed to stereo", "Surround auf Stereo gemischt")
        case .firstSoundOnly: return t("first audio track only", "nur die erste Tonspur")
        }
    }

    func failure(_ failure: LuskoConvertFailure) -> String {
        switch failure {
        case .unsupported: return t("This file cannot become that format.", "Diese Datei lässt sich nicht in dieses Format umwandeln.")
        case .missing: return t("The file is no longer there.", "Die Datei ist nicht mehr da.")
        case .unreadable:
            return t("The file could not be read. It may be damaged.", "Die Datei konnte nicht gelesen werden. Sie ist vielleicht beschädigt.")
        case .tooLarge: return t("Too large to convert.", "Zu groß zum Umwandeln.")
        case .needsFFmpeg:
            return t("This needs ffmpeg, which this build of Lusko does not include.",
                     "Dafür wird ffmpeg benötigt, das in dieser Lusko-Version fehlt.")
        case .cannotFit: return t("Could not be made that small. Nothing was saved.", "Lässt sich nicht so klein machen. Nichts wurde gesichert.")
        case .noSound: return t("There is no sound in this file.", "Diese Datei enthält keinen Ton.")
        case .noPicture: return t("There is no video in this file.", "Diese Datei enthält kein Video.")
        case .gifTooLong(let seconds):
            return t("Too long for a GIF: \(seconds) seconds at most.", "Zu lang für ein GIF: höchstens \(seconds) Sekunden.")
        case .folder: return t("The folder could not be written to.", "In den Ordner konnte nicht geschrieben werden.")
        case .cancelled: return t("Cancelled.", "Abgebrochen.")
        case .failed(let message): return t("Could not be converted: \(message)", "Umwandlung fehlgeschlagen: \(message)")
        }
    }

    /// Added to a new file's name when its plain name is taken.
    var copyWord: String { t("converted", "umgewandelt") }

    /// Before the page number in the name of a picture of a page ("Scan page 3.jpg").
    var pageWord: String { t("page", "Seite") }

    /// Said of a new file that is not beside the original.
    func inFolder(_ name: String) -> String { t("in “\(name)”", "in „\(name)“") }

    // MARK: The Shelf and the command bar

    var convertItem: String { t("Convert…", "Umwandeln …") }
    var shelfHelp: String {
        t("Convert. Opens the Converter with these files; they stay as they are.",
          "Umwandeln. Öffnet den Konverter mit diesen Dateien; sie bleiben, wie sie sind.")
    }
    var barTitle: String { t("Convert Files…", "Dateien umwandeln …") }
    var barSubtitle: String { t("Takes what is selected in Finder", "Nimmt, was im Finder ausgewählt ist") }

    // MARK: PDF pages

    func filesTab(_ count: Int) -> String { t("Files (\(count))", "Dateien (\(count))") }
    func pagesTab(_ count: Int) -> String { t("PDF pages (\(count))", "PDF-Seiten (\(count))") }

    func pageCount(_ count: Int) -> String {
        count == 1 ? t("1 page", "1 Seite") : t("\(count) pages", "\(count) Seiten")
    }

    func pages(_ count: Int, files: Int) -> String {
        files < 2 ? pageCount(count) : t("\(pageCount(count)) from \(files) PDFs", "\(pageCount(count)) aus \(files) PDFs")
    }

    func picked(_ count: Int, of all: Int) -> String {
        t("\(count) of \(pageCount(all)) picked", "\(count) von \(pageCount(all)) ausgewählt")
    }

    var pagesHint: String { t("Click pages to pick them, drag to move them.", "Zum Auswählen klicken, zum Verschieben ziehen.") }
    var pickedHint: String { t("Only these are saved.", "Nur diese werden gesichert.") }
    var pickAll: String { t("Pick all", "Alle auswählen") }
    var pickNone: String { t("Pick none", "Auswahl aufheben") }

    func turnLeft(all: Bool) -> String {
        all ? t("Turn all pages left", "Alle Seiten nach links drehen") : t("Turn the picked pages left", "Ausgewählte Seiten nach links drehen")
    }
    func turnRight(all: Bool) -> String {
        all ? t("Turn all pages right", "Alle Seiten nach rechts drehen") : t("Turn the picked pages right", "Ausgewählte Seiten nach rechts drehen")
    }
    var removePages: String {
        t("Take the picked pages out. Your PDF keeps them.", "Ausgewählte Seiten herausnehmen. Dein PDF behält sie.")
    }
    var noPagesLeft: String { t("No pages left. Undo, or add a PDF.", "Keine Seiten übrig. Widerrufe oder füge ein PDF hinzu.") }
    var undo: String { t("Undo", "Widerrufen") }

    var menuTurnLeft: String { t("Turn Left", "Nach links drehen") }
    var menuTurnRight: String { t("Turn Right", "Nach rechts drehen") }
    var menuEarlier: String { t("Move Earlier", "Weiter nach vorn") }
    var menuLater: String { t("Move Later", "Weiter nach hinten") }
    var menuFirst: String { t("Move to the Start", "An den Anfang") }
    var menuLast: String { t("Move to the End", "Ans Ende") }
    var menuRemove: String { t("Take Out", "Herausnehmen") }

    func pageOf(_ file: String, _ number: Int) -> String { t("\(file), page \(number)", "\(file), Seite \(number)") }

    var pagesBecome: String { t("Pages become", "Seiten werden zu") }

    func savePages(_ count: Int, as format: LuskoConvertPDFFormat) -> String {
        t("Save \(pageCount(count)) as \(format.name)", "\(pageCount(count)) als \(format.name) sichern")
    }

    var openingPDF: String { t("Opening…", "Wird geöffnet …") }
    var savingPages: String { t("Saving…", "Wird gesichert …") }

    func size(_ bytes: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }

    func saved(_ urls: [URL], format: LuskoConvertPDFFormat, bytes: Int, rasterized: Bool) -> String {
        guard let first = urls.first else { return "" }
        let folders = Set(urls.map { $0.deletingLastPathComponent().path })
        let place = folders.count == 1 ? " " + inFolder(first.deletingLastPathComponent().lastPathComponent) : ""
        let what = urls.count == 1 ? t("“\(first.lastPathComponent)”", "„\(first.lastPathComponent)“")
            : t("\(urls.count) \(format.name) pictures", "\(urls.count) \(format.name)-Bilder")
        let line = t("Saved \(what)\(place), \(size(bytes)).", "\(what)\(place) gesichert, \(size(bytes)).")
        return rasterized ? line + " " + t("Its pages are pictures now.", "Die Seiten sind jetzt Bilder.") : line
    }

    func alreadyFits(_ name: String, bytes: Int) -> String {
        t("“\(name)” is only \(size(bytes)) already, so there was nothing to shrink.",
          "„\(name)“ ist schon nur \(size(bytes)) groß, es gab nichts zu verkleinern.")
    }

    func cannotFit(smallest: Int) -> String {
        t("Could not be made that small. \(size(smallest)) is the least it can be. Nothing was saved.",
          "Lässt sich nicht so klein machen. Kleiner als \(size(smallest)) geht es nicht. Nichts wurde gesichert.")
    }

    // Asked before text is lost.
    var askTitle: String { t("The pages would have to become pictures", "Die Seiten müssten zu Bildern werden") }
    func askBody(limit: Int, bytes: Int, hasText: Bool) -> String {
        let why = t("That is the only way to get under \(size(limit)); it would be \(size(bytes)).",
                    "Nur so wird das PDF kleiner als \(size(limit)). Es hätte dann \(size(bytes)).")
        let loss = hasText
            ? t("In the new PDF you could no longer select or search the text, and links, notes and form fields would stop working.",
                "Im neuen PDF ließe sich Text nicht mehr auswählen oder durchsuchen. Links, Notizen und Formularfelder gingen verloren.")
            : t("In the new PDF, links, notes and form fields would stop working.",
                "Im neuen PDF gingen Links, Notizen und Formularfelder verloren.")
        return "\(why) \(loss)"
    }
    var askYes: String { t("Save as pictures", "Als Bilder sichern") }
    var askNo: String { t("Don’t save", "Nicht sichern") }

    func pdfFailure(_ error: LuskoConvertPDFError) -> String {
        switch error {
        case .unreadable(let url):
            return t("“\(url.lastPathComponent)” could not be read. It may be damaged or no longer there.",
                     "„\(url.lastPathComponent)“ konnte nicht gelesen werden. Die Datei ist vielleicht beschädigt oder nicht mehr da.")
        case .locked(let url):
            return t("“\(url.lastPathComponent)” is protected with a password, so its pages cannot be used.",
                     "„\(url.lastPathComponent)“ ist mit einem Passwort geschützt, die Seiten lassen sich nicht verwenden.")
        case .noPages: return t("There are no pages in this PDF.", "Dieses PDF hat keine Seiten.")
        case .badPage(let url, let index):
            return t("Page \(index + 1) of “\(url.lastPathComponent)” is no longer there.",
                     "Seite \(index + 1) von „\(url.lastPathComponent)“ ist nicht mehr da.")
        case .changed(let url):
            return t("“\(url.lastPathComponent)” changed on disk, so its pages were read again. Check them, then save.",
                     "„\(url.lastPathComponent)“ wurde geändert, die Seiten wurden neu eingelesen. Prüfe sie und sichere dann.")
        case .cancelled: return failure(.cancelled)
        case .badRotation, .failed: return t("The pages could not be saved.", "Die Seiten konnten nicht gesichert werden.")
        }
    }
}
