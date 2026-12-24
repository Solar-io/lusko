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
    var saveStalled: String {
        t("Saving stopped responding and was given up. The original is safe; try saving again.",
          "Das Sichern reagierte nicht mehr und wurde abgebrochen. Das Original ist unversehrt; bitte erneut sichern.")
    }
    var summary: String {
        t("Crop, retouch, resize, mark up or cut out a picture, or trim a video, and save it as a copy.",
          "Bilder zuschneiden, retuschieren, verkleinern, beschriften oder freistellen, Videos kürzen und als Kopie sichern.")
    }

    // MARK: The way in

    var dropTitle: String { t("Drop a picture or video here", "Bild oder Video hier ablegen") }
    var dropPictures: String {
        t("Crop, straighten, resize, fix light and color, use filters, erase things, change the background, add arrows or text.",
          "Zuschneiden, begradigen, verkleinern, Licht und Farbe anpassen, Filter nutzen, Dinge wegradieren, Hintergrund ändern, Pfeile oder Text hinzufügen.")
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
            return t("“\(name)” is not a file Edit File opens. Use a JPG, PNG, HEIC, WebP, GIF, TIFF, BMP or camera RAW picture, or an MP4 or MOV video.",
                     "„\(name)“ kann hier nicht bearbeitet werden. Möglich sind Bilder als JPG, PNG, HEIC, WebP, GIF, TIFF, BMP oder Kamera-RAW und Videos als MP4 oder MOV.")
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
        case .crop: return t("Crop and straighten", "Zuschneiden und begradigen")
        case .turn: return t("Rotate and flip", "Drehen und spiegeln")
        case .resize: return t("Resize", "Größe ändern")
        case .improve: return t("Improve light and color", "Licht und Farbe verbessern")
        case .light: return t("Light and color", "Licht und Farbe")
        case .filters: return t("Filters", "Filter")
        case .retouch: return t("Retouch", "Retuschieren")
        case .background: return t("Background", "Hintergrund")
        case .marks: return t("Draw, text and add", "Zeichnen, Text, Einfügen")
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

    var straighten: String { t("Straighten", "Begradigen") }
    var tiltUpDown: String { t("Tilt up or down", "Nach oben oder unten kippen") }
    var tiltSideways: String { t("Tilt sideways", "Seitlich kippen") }
    /// "+3.5°", in German "+3,5°".
    func degrees(_ value: Double) -> String {
        let figures = String(format: "%.1f", locale: Locale(identifier: language == .de ? "de_DE" : "en_US"), abs(value))
        return (value > 0 ? "+" : value < 0 ? "−" : "") + figures + "°"
    }

    var brightness: String { t("Brightness", "Helligkeit") }
    var contrast: String { t("Contrast", "Kontrast") }
    var saturation: String { t("Color", "Farbe") }
    var warmth: String { t("Warmth", "Wärme") }
    var highlights: String { t("Highlights", "Helle Stellen") }
    var shadows: String { t("Shadows", "Dunkle Stellen") }
    var tint: String { t("Tint", "Farbstich") }
    var sharpness: String { t("Sharpness", "Schärfe") }
    var smoothing: String { t("Smooth noise", "Rauschen glätten") }
    var vignette: String { t("Vignette", "Vignette") }
    var more: String { t("More", "Mehr") }
    var less: String { t("Less", "Weniger") }
    var reset: String { t("Back to normal", "Zurücksetzen") }

    func name(_ look: LuskoEditFileLook) -> String {
        switch look {
        case .none: return t("None", "Ohne")
        case .vivid: return t("Vivid", "Kräftig")
        case .warm: return t("Warm", "Warm")
        case .cool: return t("Cool", "Kühl")
        case .faded: return t("Faded", "Blass")
        case .mono: return t("Black & white", "Schwarzweiß")
        case .boldMono: return t("Bold B & W", "SW kräftig")
        case .sepia: return t("Sepia", "Sepia")
        case .film: return t("Film", "Film")
        }
    }

    var erase: String { t("Erase something", "Etwas wegradieren") }
    var eraseNote: String {
        t("Paint over it and let go. Hold Shift to paint several strokes first.",
          "Übermale es und lass los. Mit gedrückter Umschalttaste kannst du erst mehrere Striche malen.")
    }
    var brushSize: String { t("Brush size", "Pinselgröße") }
    var eraseHint: String {
        t("Cover all of it, but paint closely: a tight area gives a better result.",
          "Übermale alles, aber knapp: Je kleiner die Fläche, desto besser das Ergebnis.")
    }
    var erasing: String { t("Erasing…", "Wird entfernt …") }
    var redEyes: String { t("Fix red eyes", "Rote Augen korrigieren") }

    func name(_ kind: LuskoEditFileBackground.Kind) -> String {
        switch kind {
        case .remove: return t("Remove", "Entfernen")
        case .blur: return t("Blur", "Unscharf")
        case .color: return t("Color", "Farbe")
        case .picture: return t("Picture", "Bild")
        }
    }
    var otherColor: String { t("Another color…", "Andere Farbe …") }
    var otherPicture: String { t("Another picture…", "Anderes Bild …") }
    var backdropMessage: String { t("Choose a picture to go behind.", "Wähle ein Bild für den Hintergrund.") }
    var useBackdrop: String { t("Use", "Verwenden") }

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
    var delete: String { t("Delete", "Löschen") }

    var pen: String { t("Pen", "Stift") }
    var highlighter: String { t("Highlighter", "Textmarker") }
    var number: String { t("Number", "Nummer") }
    var sticker: String { t("Sticker", "Sticker") }
    var spotlight: String { t("Spotlight", "Spotlicht") }
    var cover: String { t("Cover up", "Abdecken") }
    var penHint: String { t("Draw on the picture.", "Male auf das Bild.") }
    var numberHint: String { t("Click to place 1, 2, 3 …", "Klicke, um 1, 2, 3 … zu setzen.") }
    var stickerHint: String { t("Click the picture to place the sticker.", "Klicke ins Bild, um den Sticker zu setzen.") }
    var spotlightHint: String { t("Drag around what should stay bright.", "Ziehe einen Rahmen um das, was hell bleiben soll.") }
    var coverHint: String { t("Drag over what should be hidden.", "Ziehe über das, was verdeckt werden soll.") }
    var darkness: String { t("Darkness", "Abdunkelung") }
    var fill: String { t("Fill", "Füllung") }
    var noFill: String { t("No fill", "Ohne Füllung") }
    var anyColor: String { t("Any color…", "Beliebige Farbe …") }
    var font: String { t("Font", "Schrift") }
    var allFonts: String { t("All fonts", "Alle Schriften") }
    func fontName(_ font: String?) -> String {
        switch font {
        case nil: return t("Standard", "Standard")
        case LuskoMarkText.rounded?: return t("Rounded", "Rund")
        case LuskoMarkText.serif?: return t("Serif", "Serifen")
        case "American Typewriter"?: return t("Typewriter", "Schreibmaschine")
        case "Noteworthy"?: return t("Handwritten", "Handschrift")
        case "Marker Felt"?: return t("Marker", "Filzstift")
        default: return font ?? ""
        }
    }
    var bold: String { t("Bold", "Fett") }
    var italic: String { t("Italic", "Kursiv") }
    func name(_ alignment: LuskoMarkLook.Alignment) -> String {
        switch alignment {
        case .left: return t("Align left", "Linksbündig")
        case .center: return t("Center", "Zentriert")
        case .right: return t("Align right", "Rechtsbündig")
        }
    }
    var behindText: String { t("Make it readable", "Besser lesbar") }
    func name(_ backing: LuskoMarkLook.Backing) -> String {
        switch backing {
        case .none: return t("Plain", "Ohne")
        case .box: return t("Background", "Hintergrund")
        case .outline: return t("Outline", "Umriss")
        }
    }
    var strengthOfMark: String { t("Opacity", "Deckkraft") }
    var forward: String { t("Bring forward", "Nach vorne") }
    var backward: String { t("Send backward", "Nach hinten") }
    var duplicate: String { t("Duplicate", "Duplizieren") }
    var addPicture: String { t("Add a picture…", "Bild einfügen …") }
    var addPictureNote: String { t("Or drag one onto the picture, or paste with ⌘V.", "Oder zieh eins aufs Bild oder füge es mit ⌘V ein.") }
    var addPictureMessage: String { t("Choose a picture to put on top.", "Wähle ein Bild, das obenauf liegen soll.") }
    var add: String { t("Add", "Einfügen") }
    var nothingToPaste: String { t("There is no picture to paste.", "Es gibt kein Bild zum Einfügen.") }
    var signature: String { t("Signature", "Unterschrift") }
    var drawSignature: String { t("Draw a signature…", "Unterschrift zeichnen …") }
    var drawHere: String { t("Draw here with the mouse or trackpad.", "Hier mit Maus oder Trackpad unterschreiben.") }
    var placeSignature: String { t("Place the signature", "Unterschrift einsetzen") }
    var deleteSignature: String { t("Delete the signature", "Unterschrift löschen") }
    var keep: String { t("Keep", "Behalten") }
    var clear: String { t("Clear", "Leeren") }
    var signatureNote: String { t("Kept on this Mac only.", "Bleibt nur auf diesem Mac.") }

    var savedWithMarks: String { t("This copy was saved with marks you can still move.", "Die Markierungen dieser Kopie lassen sich noch verschieben.") }
    var keepEditing: String { t("Keep editing", "Weiter bearbeiten") }
    var startFromThis: String { t("Start from this picture", "Mit diesem Bild beginnen") }
    var continueSection: String { t("Continue later", "Später weitermachen") }
    var rememberEdits: String { t("Keep marks of saved copies editable", "Markierungen gesicherter Kopien bearbeitbar halten") }
    var savedEdits: String { t("Saved edits", "Gemerkte Bearbeitungen") }
    var forgetEdits: String { t("Forget saved edits", "Bearbeitungen vergessen") }
    var forgotten: String { t("Forgotten", "Vergessen") }
    var rememberNote: String {
        t("When on, this Mac keeps each marked-up picture without its marks, up to 1 GB, oldest dropped first. A copy with something blurred or covered up is not kept, so it cannot be edited again. Text, shapes and pictures can be moved off what is under them by anyone using this Mac. Turning it off forgets them all.",
          "Wenn aktiv, behält dieser Mac jedes beschriftete Bild ohne die Markierungen, bis 1 GB, die ältesten zuerst gelöscht. Eine Kopie mit Unkenntlichem oder Abgedecktem wird nicht behalten und lässt sich nicht weiter bearbeiten. Text, Formen und Bilder kann jeder, der diesen Mac benutzt, von dem wegschieben, was darunter liegt. Ausschalten löscht alles.")
    }

    // MARK: What happened

    var nothingToImprove: String { t("Nothing to improve: the light and color are already fine.", "Nichts zu verbessern: Licht und Farbe passen schon.") }
    var noSubject: String { t("No person or thing stands out from the background in this picture.", "In diesem Bild hebt sich keine Person und kein Gegenstand vom Hintergrund ab.") }
    var cutoutFailed: String { t("The background could not be changed on this Mac. The picture is unchanged.", "Der Hintergrund konnte auf diesem Mac nicht geändert werden. Das Bild ist unverändert.") }
    var alreadyClear: String { t("The background is already see-through.", "Der Hintergrund ist schon durchsichtig.") }
    var nothingToBlur: String { t("The background is see-through, so there is nothing to blur.", "Der Hintergrund ist durchsichtig, es gibt also nichts zum Weichzeichnen.") }
    var noRedEyes: String { t("No red eyes were found in this picture.", "In diesem Bild wurden keine roten Augen gefunden.") }
    var eraseFailed: String { t("Too much is painted over to fill it in. Paint a smaller area.", "Es ist zu viel übermalt, um es zu füllen. Male eine kleinere Fläche.") }

    /// Why the background is as it was.
    func unchanged(_ reason: LuskoEditFilePicture.CutoutError, _ wanted: LuskoEditFileBackground) -> String {
        switch reason {
        case .noSubject: return noSubject
        case .alreadyClear: return wanted == .removed ? alreadyClear : nothingToBlur
        case .failed: return wanted == .kept ? editFailed : cutoutFailed
        }
    }
    var editFailed: String { t("That did not work. The picture is unchanged.", "Das hat nicht geklappt. Das Bild ist unverändert.") }
    var copied: String { t("Picture copied", "Bild kopiert") }

    // MARK: Saving

    var undo: String { t("Undo", "Widerrufen") }
    var redo: String { t("Redo", "Wiederholen") }
    var startOver: String { t("Start over", "Neu beginnen") }
    var startOverHelp: String { t("Go back to the picture as you opened it. Undo brings your edits back.", "Zurück zum Bild, wie du es geöffnet hast. „Widerrufen“ holt deine Änderungen zurück.") }
    var holdOriginal: String { t("Hold to see the original", "Halten zeigt das Original") }
    var showOriginal: String { t("Show the original", "Original zeigen") }
    var originalShown: String { t("This is the picture as you opened it.", "So sah das Bild beim Öffnen aus.") }
    var fileType: String { t("File type", "Dateityp") }
    var quality: String { t("Quality", "Qualität") }
    var smallerFile: String { t("Smaller file", "Kleinere Datei") }
    var bestQuality: String { t("Best quality", "Beste Qualität") }
    func about(_ size: String) -> String { t("About \(size)", "Etwa \(size)") }
    /// Under the file types when see-through parts are saved white.
    func savedWhite(_ format: LuskoEditFileFormat) -> String {
        t("\(format.name) turns the see-through parts white. PNG and HEIC keep them.",
          "\(format.name) füllt durchsichtige Stellen weiß. PNG und HEIC behalten sie.")
    }
    /// For the file types with no quality to choose.
    func note(_ format: LuskoEditFileFormat) -> String {
        switch format {
        case .tiff: return t("TIFF keeps every pixel, so photos become large files.", "TIFF behält jedes Pixel, Fotos werden dadurch große Dateien.")
        case .gif: return t("GIF has only 256 colors. Photos look grainy.", "GIF kennt nur 256 Farben. Fotos wirken körnig.")
        default: return t("PNG keeps every pixel, so photos become large files.", "PNG behält jedes Pixel, Fotos werden dadurch große Dateien.")
        }
    }
    var moreTypes: String { t("More types and size limit", "Mehr Formate und Größenlimit") }
    var fewerTypes: String { t("Fewer", "Weniger") }
    var sizeLimit: String { t("Make it fit", "Passend machen") }
    func name(_ limit: LuskoEditFileLimit) -> String {
        guard let bytes = limit.bytes else { return t("Any size", "Beliebige Größe") }
        let figure = bytes < 1_000_000 ? "\(bytes / 1_000) KB" : "\(bytes / 1_000_000) MB"
        return t("Under \(figure)", "Unter \(figure)")
    }
    /// What had to be done to fit. Nil when nothing had to.
    func fitted(quality: Double?, size: LuskoPixelSize?) -> String? {
        switch (quality.map { Int(($0 * 100).rounded()) }, size) {
        case (nil, nil): return nil
        case (let quality?, nil):
            return t("To fit, quality is lowered to \(quality)%.", "Damit es passt, sinkt die Qualität auf \(quality) %.")
        case (nil, let size?):
            return t("To fit, the picture is made smaller: \(size.width) × \(size.height).",
                     "Damit es passt, wird das Bild verkleinert: \(size.width) × \(size.height).")
        case (let quality?, let size?):
            return t("To fit: quality \(quality)%, and smaller: \(size.width) × \(size.height).",
                     "Damit es passt: Qualität \(quality) %, verkleinert auf \(size.width) × \(size.height).")
        }
    }
    var cannotFit: String { t("It cannot be made that small. Choose a larger limit.", "So klein geht es nicht. Wähle ein größeres Limit.") }
    var saveCopy: String { t("Save a copy", "Kopie sichern") }
    var saving: String { t("Saving…", "Wird gesichert …") }
    var chooseWhere: String { t("Choose where…", "Ort auswählen …") }
    func saved(_ name: String) -> String { t("Saved “\(name)”", "„\(name)“ gesichert") }
    var showInFinder: String { t("Show in Finder", "Im Finder zeigen") }
    /// Between the original's name and the extension: "Beach edited.jpg".
    var printIt: String { t("Print", "Drucken") }
    var shareIt: String { t("Share", "Teilen") }
    var uploadWithLusko: String { t("Upload with Lusko and copy link", "Mit Lusko hochladen und Link kopieren") }
    // MARK: The same edits on other pictures

    var sameOnOthers: String { t("Same edits on other pictures…", "Gleiche Änderungen für andere Bilder …") }
    var choosePictures: String { t("Choose", "Auswählen") }
    func pictureCount(_ count: Int) -> String { count == 1 ? t("1 picture", "1 Bild") : t("\(count) pictures", "\(count) Bilder") }
    func saveCopies(_ count: Int) -> String {
        count == 1 ? t("Save 1 copy", "1 Kopie sichern") : t("Save \(count) copies", "\(count) Kopien sichern")
    }
    /// What each picture gets.
    func applies(_ batch: LuskoEditFileBatch) -> String {
        var parts: [String] = []
        if !batch.steps.turns.isEmpty { parts.append(t("turn and flip", "Drehen und Spiegeln")) }
        switch batch.steps.size {
        case .share(let share): parts.append(t("size \(Int((share * 100).rounded()))%", "Größe \(Int((share * 100).rounded())) %"))
        case .longest(let side): parts.append(t("longest side \(side) pixels", "längste Seite \(side) Pixel"))
        case nil: break
        }
        if !batch.light.isNeutral || !batch.steps.baked.isEmpty { parts.append(t("light, color and filter", "Licht, Farbe und Filter")) }
        parts.append(t("saved as \(batch.format.name)", "gesichert als \(batch.format.name)"))
        if batch.limit != .none { parts.append(name(batch.limit).lowercasedFirst) }
        return t("Each gets: ", "Jedes bekommt: ") + parts.joined(separator: ", ") + "."
    }
    var batchLeavesOut: String {
        t("Marks, erasing, crop, straightening and background stay on this picture. Originals are not changed.",
          "Beschriftungen, Radieren, Zuschnitt, Begradigen und Hintergrund bleiben bei diesem Bild. Originale bleiben unverändert.")
    }
    func progress(_ done: Int, _ total: Int) -> String { t("\(done) of \(total) done", "\(done) von \(total) fertig") }
    func finished(_ report: LuskoEditFileBatch.Report) -> String {
        let saved = report.saved.count, failed = report.failed.count
        var text = saved == 1 ? t("1 copy saved", "1 Kopie gesichert") : t("\(saved) copies saved", "\(saved) Kopien gesichert")
        if failed > 0 { text += t(", \(failed) failed", ", \(failed) fehlgeschlagen") }
        if report.cancelled { text += t(", then stopped", ", dann abgebrochen") }
        return text
    }
    func name(_ problem: LuskoEditFileBatch.Problem) -> String {
        switch problem {
        case .notAPicture: return t("Not a picture Edit File opens.", "Kein Bild, das hier geöffnet werden kann.")
        case .unreadable: return t("Could not be read.", "Konnte nicht gelesen werden.")
        case .tooLarge: return t("Too large to edit.", "Zum Bearbeiten zu groß.")
        case .tooBigForLimit: return t("Could not be made small enough.", "Ließ sich nicht klein genug machen.")
        case .notSaved: return t("The copy could not be saved.", "Die Kopie konnte nicht gesichert werden.")
        }
    }
    var done: String { t("Done", "Fertig") }
    var stopBatchTitle: String { t("Stop saving copies?", "Sichern der Kopien abbrechen?") }
    var stopBatchMessage: String { t("Copies already saved are kept.", "Bereits gesicherte Kopien bleiben erhalten.") }
    var keepGoing: String { t("Keep going", "Weitermachen") }
    var stopAndClose: String { t("Stop and close", "Abbrechen und schließen") }

    // MARK: Several pictures in one

    var combine: String { t("Combine pictures…", "Bilder zusammensetzen …") }
    var combineMessage: String { t("Choose the pictures to put into one.", "Wähle die Bilder, die zu einem werden sollen.") }
    func combineCount(_ most: Int) -> String {
        t("Choose between 2 and \(most) pictures to combine.", "Wähle zum Zusammensetzen 2 bis \(most) Bilder.")
    }
    var combinedName: String { t("Combined", "Zusammengesetzt") }
    func name(_ arrangement: LuskoEditFileCombine.Arrangement) -> String {
        switch arrangement {
        case .sideBySide: return t("Side by side", "Nebeneinander")
        case .stacked: return t("Stacked", "Untereinander")
        case .grid: return t("Grid", "Raster")
        }
    }
    var spacing: String { t("Spacing", "Abstand") }
    func name(_ spacing: LuskoEditFileCombine.Spacing) -> String {
        switch spacing {
        case .none: return t("None", "Ohne")
        case .small: return t("Small", "Klein")
        case .medium: return t("Medium", "Mittel")
        case .large: return t("Large", "Groß")
        }
    }
    var backgroundColor: String { t("Background", "Hintergrund") }
    var white: String { t("White", "Weiß") }
    var black: String { t("Black", "Schwarz") }
    var seeThroughColor: String { t("Clear", "Transparent") }
    var makePicture: String { t("Make picture", "Bild erstellen") }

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
    case crop, turn, resize, improve, light, filters, retouch, background, marks

    /// Done with one click, with nothing to change after it.
    var isOneClick: Bool { self == .improve }
}

private extension String {
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}
