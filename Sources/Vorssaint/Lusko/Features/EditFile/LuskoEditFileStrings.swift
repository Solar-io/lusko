// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Edit File's words, in English and German. TEST-LINKED.

import Foundation

struct LuskoEditFileStrings: Equatable, Sendable {
    let language: AppLanguage

    static let english = LuskoEditFileStrings(language: .enUS)
    static var current: LuskoEditFileStrings { LuskoEditFileStrings(language: LuskoLocale.language) }

    private func t(_ english: String, _ german: String) -> String { language == .de ? german : english }

    var title: String { t("Edit File", "Datei bearbeiten") }
    var summary: String {
        t("Crop, resize, mark up or cut out a picture, or trim a video, and save it as a copy.",
          "Bilder zuschneiden, verkleinern, beschriften oder freistellen, Videos kürzen und als Kopie sichern.")
    }

    // MARK: The way in

    var dropTitle: String { t("Drop a picture or video here", "Bild oder Video hier ablegen") }
    var dropPictures: String {
        t("Crop, rotate, resize, fix the light, add arrows or text, remove the background.",
          "Zuschneiden, drehen, verkleinern, aufhellen, Pfeile oder Text hinzufügen, Hintergrund entfernen.")
    }
    var pictures: String { t("Pictures", "Bilder") }
    var videos: String { t("Videos", "Videos") }
    var dropVideos: String { t("Trim, cut out a part, crop, turn, add text, join another clip.", "Kürzen, Teile herausschneiden, zuschneiden, drehen, Text hinzufügen, Clip anhängen.") }
    var neverChanged: String { t("The original file is never changed.", "Die Originaldatei wird nie verändert.") }
    var chooseFile: String { t("Choose a file…", "Datei auswählen …") }
    var open: String { t("Open", "Öffnen") }
    var opening: String { t("Opening…", "Wird geöffnet …") }

    func refusal(_ refusal: LuskoEditFilePlan.Refusal, name: String) -> String {
        switch refusal {
        case .unsupported:
            return t("“\(name)” is not a file Edit File opens. Use a JPG, PNG, HEIC, WebP, GIF, TIFF or BMP picture, or an MP4 or MOV video.",
                     "„\(name)“ kann hier nicht bearbeitet werden. Möglich sind Bilder als JPG, PNG, HEIC, WebP, GIF, TIFF oder BMP und Videos als MP4 oder MOV.")
        case .missing: return t("“\(name)” could not be found.", "„\(name)“ wurde nicht gefunden.")
        case .tooBig: return t("“\(name)” is over 200 MB, more than Edit File opens.", "„\(name)“ ist größer als 200 MB und kann nicht geöffnet werden.")
        }
    }

    func unreadable(_ name: String) -> String {
        t("“\(name)” could not be read. The file may be damaged.", "„\(name)“ konnte nicht gelesen werden. Die Datei ist vielleicht beschädigt.")
    }

    func tooLarge(_ name: String, _ size: LuskoPixelSize) -> String {
        t("“\(name)” is too large to edit: \(size.width) × \(size.height) pixels.",
          "„\(name)“ ist zum Bearbeiten zu groß: \(size.width) × \(size.height) Pixel.")
    }

    func notAVideo(_ name: String) -> String {
        t("“\(name)” could not be opened as a video.", "„\(name)“ konnte nicht als Video geöffnet werden.")
    }

    func openedFirst(_ count: Int) -> String {
        t("Opened the first \(count) files.", "Die ersten \(count) Dateien wurden geöffnet.")
    }

    var notAdded: String {
        t("Add Edit File in Lusko to open this file.", "Füge „Datei bearbeiten“ in Lusko hinzu, um diese Datei zu öffnen.")
    }

    // MARK: What it can do

    func name(_ tool: LuskoEditFileTool) -> String {
        switch tool {
        case .crop: return t("Crop", "Zuschneiden")
        case .turn: return t("Rotate and flip", "Drehen und spiegeln")
        case .resize: return t("Resize", "Größe ändern")
        case .improve: return t("Improve light and color", "Licht und Farbe verbessern")
        case .light: return t("Brightness and contrast", "Helligkeit und Kontrast")
        case .marks: return t("Arrows, text, shapes, blur", "Pfeile, Text, Formen, Unschärfe")
        case .cutout: return t("Remove background", "Hintergrund entfernen")
        }
    }

    var cropHint: String { t("Drag the corners, or draw a new area on the picture.", "Ziehe an den Ecken oder ziehe einen neuen Bereich im Bild auf.") }
    var cropApply: String { t("Crop", "Zuschneiden") }
    var cancel: String { t("Cancel", "Abbrechen") }

    func name(_ shape: LuskoEditFileCropShape) -> String {
        switch shape {
        case .free: return t("Any shape", "Frei")
        case .square: return t("Square", "Quadrat")
        default: return shape.figures ?? ""
        }
    }

    func name(_ turn: LuskoEditFileTurn) -> String {
        switch turn {
        case .left: return t("Turn left", "Nach links")
        case .right: return t("Turn right", "Nach rechts")
        case .flipSideways: return t("Flip sideways", "Seitlich spiegeln")
        case .flipUpDown: return t("Flip up and down", "Vertikal spiegeln")
        }
    }

    func percent(_ value: Int) -> String { t("\(value)%", "\(value) %") }
    var exactSize: String { t("Exact size in pixels", "Genaue Größe in Pixeln") }
    var width: String { t("Width", "Breite") }
    var height: String { t("Height", "Höhe") }
    var resizeApply: String { t("Resize", "Ändern") }

    var brightness: String { t("Brightness", "Helligkeit") }
    var contrast: String { t("Contrast", "Kontrast") }
    var reset: String { t("Back to normal", "Zurücksetzen") }

    var arrow: String { t("Arrow", "Pfeil") }
    var line: String { t("Line", "Linie") }
    var box: String { t("Box", "Rechteck") }
    var circle: String { t("Circle", "Kreis") }
    var text: String { t("Text", "Text") }
    var blur: String { t("Blur", "Unschärfe") }

    var marksHint: String { t("Drag on the picture to draw.", "Zum Zeichnen über das Bild ziehen.") }
    var textHint: String { t("Click the picture where the text goes.", "Klicke im Bild auf die Stelle für den Text.") }
    var blurHint: String { t("Drag over what should not be readable.", "Ziehe über das, was unkenntlich werden soll.") }

    var color: String { t("Color", "Farbe") }
    var thickness: String { t("Thickness", "Stärke") }
    var thicknesses: [String] { [t("Thin", "Dünn"), t("Medium", "Mittel"), t("Thick", "Dick")] }
    var textSize: String { t("Text size", "Textgröße") }
    var textSizes: [String] { [t("Small", "Klein"), t("Medium", "Mittel"), t("Large", "Groß"), t("Huge", "Riesig")] }
    var strength: String { t("Strength", "Stärke") }
    var strengths: [String] { [t("Normal", "Normal"), t("Strong", "Stark"), t("Strongest", "Maximal")] }
    var delete: String { t("Delete this", "Löschen") }

    // MARK: What happened

    var nothingToImprove: String { t("Nothing to improve: the light and color are already fine.", "Nichts zu verbessern: Licht und Farbe passen schon.") }
    var noSubject: String { t("No person or thing stands out from the background in this picture.", "In diesem Bild hebt sich keine Person und kein Gegenstand vom Hintergrund ab.") }
    var cutoutFailed: String { t("The background could not be removed on this Mac. The picture is unchanged.", "Der Hintergrund konnte auf diesem Mac nicht entfernt werden. Das Bild ist unverändert.") }
    var editFailed: String { t("That did not work. The picture is unchanged.", "Das hat nicht geklappt. Das Bild ist unverändert.") }
    var copied: String { t("Picture copied", "Bild kopiert") }

    // MARK: Saving

    var undo: String { t("Undo", "Widerrufen") }
    var redo: String { t("Redo", "Wiederholen") }
    var fileType: String { t("File type", "Dateityp") }
    var quality: String { t("Quality", "Qualität") }
    var smallerFile: String { t("Smaller file", "Kleinere Datei") }
    var bestQuality: String { t("Best quality", "Beste Qualität") }
    func about(_ size: String) -> String { t("About \(size)", "Etwa \(size)") }
    var jpegWhite: String { t("JPEG turns the see-through parts white. PNG and HEIC keep them.", "JPEG füllt durchsichtige Stellen weiß. PNG und HEIC behalten sie.") }
    var pngNote: String { t("PNG keeps every pixel, so photos become large files.", "PNG behält jedes Pixel, Fotos werden dadurch große Dateien.") }
    var saveCopy: String { t("Save a copy", "Kopie sichern") }
    var saving: String { t("Saving…", "Wird gesichert …") }
    var chooseWhere: String { t("Choose where…", "Ort auswählen …") }
    func saved(_ name: String) -> String { t("Saved “\(name)”", "„\(name)“ gesichert") }
    var showInFinder: String { t("Show in Finder", "Im Finder zeigen") }
    /// Between the original's name and the extension: "Beach edited.jpg".
    var editedWord: String { t("edited", "bearbeitet") }
    var saveFailed: String { t("The copy could not be saved there. Choose another place.", "Die Kopie konnte dort nicht gesichert werden. Wähle einen anderen Ort.") }
    var isOriginal: String { t("That is the original file, which Lusko does not change. Give the copy another name.", "Das ist die Originaldatei, die Lusko nicht verändert. Gib der Kopie einen anderen Namen.") }

    var closeTitle: String { t("Close without saving a copy?", "Ohne Kopie schließen?") }
    var closeMessage: String { t("Your edits will be lost. The original file is not changed.", "Deine Änderungen gehen verloren. Die Originaldatei ist unverändert.") }
    var closeAnyway: String { t("Close without saving", "Ohne Sichern schließen") }

    var zoomIn: String { t("Zoom in", "Vergrößern") }
    var zoomOut: String { t("Zoom out", "Verkleinern") }
    var zoomFit: String { t("Fit the window", "An Fenster anpassen") }

    // MARK: Settings

    var copiesSection: String { t("Copies", "Kopien") }
    var saveTo: String { t("Save copies", "Kopien sichern") }
    func name(_ place: LuskoEditFilePlace) -> String {
        switch place {
        case .beside: return t("Next to the original", "Neben dem Original")
        case .folder: return t("In one folder", "In einem Ordner")
        }
    }
    var folder: String { t("Folder", "Ordner") }
    var choose: String { t("Choose…", "Auswählen …") }
    func name(_ format: LuskoEditFileStartingFormat) -> String {
        switch format {
        case .same: return t("Same as the original", "Wie das Original")
        case .jpeg: return "JPEG"
        case .png: return "PNG"
        case .heic: return "HEIC"
        }
    }
    var copiesNote: String {
        t("The original file is never changed. A copy does not carry the photo's place, date or camera.",
          "Die Originaldatei wird nie verändert. Eine Kopie enthält weder Ort noch Datum oder Kamera des Fotos.")
    }
    var finderSection: String { t("From Finder", "Aus dem Finder") }
    var finderNote: String {
        t("Right-click a picture or video, choose Open With, then Lusko.",
          "Klicke mit der rechten Maustaste auf ein Bild oder Video und wähle „Öffnen mit“ und dann Lusko.")
    }
}

/// The functions of the picture editor, in the order they are listed.
enum LuskoEditFileTool: String, CaseIterable, Equatable, Sendable {
    case crop, turn, resize, improve, light, marks, cutout

    /// Done with one click, with nothing to set.
    var isOneClick: Bool { self == .improve || self == .cutout }
}
