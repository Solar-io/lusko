// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// German for the Flash backup screen and the image tools (shrink and expand
// an .img): the result copy, why a backup or an image was refused, the step
// titles, the name checks and the backup format names, plus the Renamer
// window's own controls and messages. Merged into `LuskoToolWords.german`.
//
// Kept as they are: technical tokens (.img, .sha256, .lusko.json, e2fsck,
// SHA-256, exit codes, errno), and the low-level diagnostics of the shrink
// session itself ("cannot open ...", "read failed (errno ...)"), which are
// a developer's lines, not a sentence for the owner.
// TEST-LINKED.

import Foundation

extension LuskoToolWords {
    static let backupGerman: [String: String] = [
        // Backup: the name and the format menu
        "Enter a name for the backup.": "Gib einen Namen für die Sicherung ein.",
        "The name cannot start with a dot.": "Der Name darf nicht mit einem Punkt beginnen.",
        "The name cannot contain a slash.": "Der Name darf keinen Schrägstrich enthalten.",
        "Tar archive, xz (.tar.xz)": "Tar-Archiv, xz (.tar.xz)",
        "Tar archive, gzip (.tar.gz)": "Tar-Archiv, gzip (.tar.gz)",
        "Tar archive, bzip2 (.tar.bz2)": "Tar-Archiv, bzip2 (.tar.bz2)",
        "Tar archive, lzip (.tar.lz)": "Tar-Archiv, lzip (.tar.lz)",

        // Backup: the progress line, the cancel note, the space check
        "%@ of %@": "%@ von %@",
        "%@ remaining": "noch %@",
        "Cancel stops the read and deletes the partial image. The drive is not changed.":
            "Abbrechen stoppt das Lesen und löscht das unfertige Abbild. Das Laufwerk wird nicht verändert.",
        "The full image is already saved. Cancel stops this step and keeps that image.":
            "Das vollständige Abbild ist schon gesichert. Abbrechen stoppt diesen Schritt und behält das Abbild.",
        " The destination has %@ free.": " Am Ziel sind %@ frei.",
        "There is room to back up and shrink.": "Es ist Platz zum Sichern und Verkleinern.",
        "There is room for this backup.": "Es ist Platz für diese Sicherung.",
        "There is room for the backup, but not to shrink it (that needs about %@). Turn Shrink off, or choose a folder on a drive with more space.":
            "Für die Sicherung ist Platz, aber nicht zum Verkleinern (dafür sind etwa %@ nötig). Schalte „Verkleinern“ aus, oder wähle einen Ordner auf einem Laufwerk mit mehr Platz.",

        // Backup: the result
        "The filesystem was repaired before shrinking": "Das Dateisystem wurde vor dem Verkleinern repariert",
        "e2fsck fixed problems in the copy of the Linux partition. Data that was already damaged may be gone. The drive itself was not changed.":
            "e2fsck hat Probleme in der Kopie der Linux-Partition behoben. Daten, die schon beschädigt waren, können verloren sein. Das Laufwerk selbst wurde nicht verändert.",
        "Force unmounting is a last resort": "Das erzwungene Aushängen ist der letzte Ausweg",
        "Apps that are using the drive can lose changes they have not saved. Close them first if you can.":
            "Apps, die das Laufwerk benutzen, können nicht gesicherte Änderungen verlieren. Schließe sie vorher, wenn du kannst.",
        "Saved as %@ (%@), shrunk from the %@ drive.": "Gesichert als %@ (%@), verkleinert vom %@ großen Laufwerk.",
        "Saved as %@ (%@), a copy of the whole drive.": "Gesichert als %@ (%@), eine Kopie des ganzen Laufwerks.",
        "Saved as %@ (%@). The image inside is %@, shrunk from the %@ drive.":
            "Gesichert als %@ (%@). Das Abbild darin ist %@ groß, verkleinert vom %@ großen Laufwerk.",
        "Saved as %@ (%@). The image inside is a copy of the whole %@ drive.":
            "Gesichert als %@ (%@). Das Abbild darin ist eine Kopie des ganzen %@ großen Laufwerks.",
        "Backup complete": "Sicherung abgeschlossen",
        "Not shrunk": "Nicht verkleinert",
        "Folder": "Ordner",
        "Checksum files": "Prüfsummendateien",
        ".sha256 and .lusko.json, beside the backup": ".sha256 und .lusko.json, neben der Sicherung",
        "Also kept": "Außerdem behalten",
        "Backup cancelled": "Sicherung abgebrochen",
        "The partial image was deleted. The drive was not changed.": "Das unfertige Abbild wurde gelöscht. Das Laufwerk wurde nicht verändert.",
        "The full image was kept: %@. The drive was not changed.": "Das vollständige Abbild wurde behalten: %@. Das Laufwerk wurde nicht verändert.",
        "Backup failed": "Sicherung fehlgeschlagen",
        "The drive is in use": "Das Laufwerk wird benutzt",
        "It could not be unmounted, so nothing was read and nothing was changed. Close any app or Finder window that is using it, or force the unmount.":
            "Es konnte nicht ausgehängt werden, daher wurde nichts gelesen und nichts verändert. Schließe jede App und jedes Finder-Fenster, die es benutzen, oder erzwinge das Aushängen.",
        "Not enough room to shrink": "Nicht genug Platz zum Verkleinern",
        "The drive changed or disappeared after you chose it. Nothing was read.":
            "Das Laufwerk hat sich nach deiner Auswahl verändert oder ist verschwunden. Es wurde nichts gelesen.",
        "Backup: %@": "Sicherung: %@",

        // Backup: why it was refused or failed
        "Another Flash job is already running.": "Ein anderer Flash-Auftrag läuft bereits.",
        "The destination folder does not exist.": "Der Zielordner existiert nicht.",
        "Lusko cannot write to the destination folder.": "Lusko kann nicht in den Zielordner schreiben.",
        "The destination is on the drive being backed up. Choose a folder on another drive.":
            "Das Ziel liegt auf dem Laufwerk, das gesichert wird. Wähle einen Ordner auf einem anderen Laufwerk.",
        "Not enough free space for this backup: it needs about %@, the destination has %@.":
            "Nicht genug freier Platz für diese Sicherung: Sie braucht etwa %@, am Ziel sind %@ frei.",
        "Lusko could not tell how much space the destination has.": "Lusko konnte nicht feststellen, wie viel Platz am Ziel frei ist.",
        "The backup name is not valid.": "Der Name der Sicherung ist ungültig.",
        "There is not enough room to shrink while backing up (it needs about %@). Back up without shrinking, or choose a drive with more free space.":
            "Zum Verkleinern beim Sichern ist nicht genug Platz (es braucht etwa %@). Sichere ohne Verkleinern, oder wähle ein Laufwerk mit mehr freiem Platz.",
        "The image could not be shrunk: %@. The complete unshrunk image was kept.":
            "Das Abbild konnte nicht verkleinert werden: %@. Das vollständige, unverkleinerte Abbild wurde behalten.",
        "The backup could not be compressed: %@. The complete image was kept.":
            "Die Sicherung konnte nicht komprimiert werden: %@. Das vollständige Abbild wurde behalten.",
        "The finished backup did not check out: %@. The complete image was kept.":
            "Die fertige Sicherung hat die Prüfung nicht bestanden: %@. Das vollständige Abbild wurde behalten.",
        "The drive is in use and could not be unmounted. Close anything using it, or force the unmount.":
            "Das Laufwerk wird benutzt und konnte nicht ausgehängt werden. Schließe alles, was es benutzt, oder erzwinge das Aushängen.",
        "The read helper stopped without finishing (exit %@). The drive was not changed.":
            "Der Lese-Helfer hat angehalten, ohne fertig zu werden (Exit %@). Das Laufwerk wurde nicht verändert.",
        "The administrator password was not provided. The drive was not read.":
            "Das Administratorpasswort wurde nicht eingegeben. Das Laufwerk wurde nicht gelesen.",
        "The read helper could not be started: %@": "Der Lese-Helfer konnte nicht gestartet werden: %@",
        "The destination drive is full.": "Das Ziellaufwerk ist voll.",
        "The image could not be written (error %@).": "Das Abbild konnte nicht geschrieben werden (Fehler %@).",
        "The drive delivered %@ bytes, expected %@.": "Das Laufwerk hat %@ Byte geliefert, erwartet waren %@.",
        "The image received does not match what the helper read (the data was corrupted on the way). Try again.":
            "Das empfangene Abbild stimmt nicht mit dem überein, was der Helfer gelesen hat (die Daten wurden unterwegs beschädigt). Versuche es erneut.",
        "The destination ran out of space, so the backup was stopped and the partial image deleted.":
            "Am Ziel ist der Platz ausgegangen, daher wurde die Sicherung gestoppt und das unfertige Abbild gelöscht.",
        "not enough free space (about %@ needed)": "nicht genug freier Platz (etwa %@ nötig)",
        "the output is the input file": "die Ausgabe ist die Eingabedatei",
        "cannot read %@": "%@ kann nicht gelesen werden",
        "the %@ helper is missing": "der Helfer %@ fehlt",
        "the filesystem check exited %@": "die Dateisystemprüfung wurde mit Exit %@ beendet",
        "the filesystem's minimum size could not be determined": "die Mindestgröße des Dateisystems konnte nicht bestimmt werden",
        "the resize exited %@": "das Ändern der Größe wurde mit Exit %@ beendet",
        "the resized filesystem has the wrong size": "das Dateisystem hat nach dem Ändern der Größe die falsche Größe",
        "the filesystem check after resizing exited %@": "die Dateisystemprüfung nach dem Ändern der Größe wurde mit Exit %@ beendet",
        "the composed image has the wrong size": "das zusammengesetzte Abbild hat die falsche Größe",
        "the image is not smaller than the target": "das Abbild ist nicht kleiner als das Ziel",
        "the shrunk image cannot be read back": "das verkleinerte Abbild lässt sich nicht zurücklesen",
        "The image could not be renamed (errno %@).": "Das Abbild konnte nicht umbenannt werden (errno %@).",
        "the image on disk does not match the drive's contents": "das Abbild auf dem Datenträger stimmt nicht mit dem Inhalt des Laufwerks überein",
        "the image cannot be read back": "das Abbild lässt sich nicht zurücklesen",
        "The checksum files could not be written: %@": "Die Prüfsummendateien konnten nicht geschrieben werden: %@",
        "The image file could not be created in the destination folder.": "Die Abbilddatei konnte im Zielordner nicht angelegt werden.",
        "The image could not be moved into place (errno %@).": "Das Abbild konnte nicht an seinen Platz verschoben werden (errno %@).",
        "Checking the shrunk image": "Das verkleinerte Abbild wird geprüft",
        "The filesystem is already close to its minimum size, so the image was not shrunk.":
            "Das Dateisystem ist schon nahe an seiner Mindestgröße, daher wurde das Abbild nicht verkleinert.",
        "Shrinking was skipped.": "Das Verkleinern wurde übersprungen.",
        "Shrinking is not available on this Mac (the e2fsprogs helpers are not installed).":
            "Das Verkleinern ist auf diesem Mac nicht verfügbar (die e2fsprogs-Helfer sind nicht installiert).",

        // Why an image cannot be shrunk
        "The image has no MBR or GPT partition table.": "Das Abbild hat keine MBR- oder GPT-Partitionstabelle.",
        "The image has a hybrid MBR, which cannot be resized safely.": "Das Abbild hat einen Hybrid-MBR, dessen Größe sich nicht sicher ändern lässt.",
        "The GPT partition table is damaged or its backup does not match.": "Die GPT-Partitionstabelle ist beschädigt, oder ihre Sicherung passt nicht dazu.",
        "Sector size %@ is not supported for shrinking.": "Die Sektorgröße %@ wird für das Verkleinern nicht unterstützt.",
        "The image has no partitions.": "Das Abbild hat keine Partitionen.",
        "The image uses extended and logical partitions (for example NOOBS or PINN), which cannot be shrunk.":
            "Das Abbild verwendet erweiterte und logische Partitionen (zum Beispiel NOOBS oder PINN), die sich nicht verkleinern lassen.",
        "Partitions in the image overlap.": "Partitionen im Abbild überlappen sich.",
        "A partition extends past the end of the image.": "Eine Partition reicht über das Ende des Abbilds hinaus.",
        "The last partition is %@, and only ext2, ext3 and ext4 can be shrunk.":
            "Die letzte Partition ist %@, und nur ext2, ext3 und ext4 lassen sich verkleinern.",
        "The ext partition is not the last one, so the image cannot be shrunk.": "Die ext-Partition ist nicht die letzte, daher lässt sich das Abbild nicht verkleinern.",
        "The last partition is an external ext journal device.": "Die letzte Partition ist ein externes ext-Journal-Gerät.",
        "The filesystem claims to be larger than its partition.": "Das Dateisystem gibt an, größer als seine Partition zu sein.",

        // Image tools: input, size, steps and results
        "Choose an uncompressed image (.img, .raw, .dd, .bin or .dump). Decompress a .xz, .gz or .zip file first.":
            "Wähle ein unkomprimiertes Abbild (.img, .raw, .dd, .bin oder .dump). Entpacke eine .xz-, .gz- oder .zip-Datei zuerst.",
        "Enter the new size in GB.": "Gib die neue Größe in GB ein.",
        "Enter a number, for example 16 or 31.9.": "Gib eine Zahl ein, zum Beispiel 16 oder 31,9.",
        "The new size must be larger than the image (at least %@).": "Die neue Größe muss größer als das Abbild sein (mindestens %@).",
        "The new size can be at most 2 TB (the largest an MBR partition can address).":
            "Die neue Größe darf höchstens 2 TB betragen (das ist das Größte, was eine MBR-Partition adressieren kann).",
        "Copying out the Linux partition": "Die Linux-Partition wird herauskopiert",
        "Shrinking the filesystem": "Das Dateisystem wird verkleinert",
        "Checking it again": "Es wird noch einmal geprüft",
        "Writing the new image": "Das neue Abbild wird geschrieben",
        "Verifying the new image": "Das neue Abbild wird verifiziert",
        "Shrunk from %@ to %@. The original file is unchanged.": "Von %@ auf %@ verkleinert. Die Originaldatei bleibt unverändert.",
        " The filesystem needed repairs first, so data that was already damaged may be gone.":
            " Das Dateisystem musste zuerst repariert werden, daher können bereits beschädigte Daten verloren sein.",
        "Image shrunk": "Abbild verkleinert",
        "Nothing to shrink": "Nichts zu verkleinern",
        "This image cannot be shrunk": "Dieses Abbild lässt sich nicht verkleinern",
        " The original file is unchanged.": " Die Originaldatei bleibt unverändert.",
        "Shrink failed": "Verkleinern fehlgeschlagen",
        "Shrink cancelled": "Verkleinern abgebrochen",
        "Grown from %@ to %@. The last partition and its filesystem now fill the new image. The original file is unchanged.":
            "Von %@ auf %@ vergrößert. Die letzte Partition und ihr Dateisystem füllen jetzt das neue Abbild. Die Originaldatei bleibt unverändert.",
        "Image expanded": "Abbild vergrößert",
        "Nothing to grow": "Nichts zu vergrößern",
        "The image is already that size. The original file is unchanged.": "Das Abbild hat schon diese Größe. Die Originaldatei bleibt unverändert.",
        "This image cannot be expanded": "Dieses Abbild lässt sich nicht vergrößern",
        "Expand failed": "Vergrößern fehlgeschlagen",
        "The image could not be expanded: %@. The original file is unchanged.":
            "Das Abbild konnte nicht vergrößert werden: %@. Die Originaldatei bleibt unverändert.",
        "Expand cancelled": "Vergrößern abgebrochen",
        "Cancelled. The original file is unchanged.": "Abgebrochen. Die Originaldatei bleibt unverändert.",
        "Not available: the filesystem tools are not in this copy of Lusko.":
            "Nicht verfügbar: Die Dateisystem-Werkzeuge sind in dieser Kopie von Lusko nicht enthalten.",
        "Not available": "Nicht verfügbar",
        "Shrunk from %@ to %@.": "Von %@ auf %@ verkleinert.",
        " The filesystem needed repairs first, so some already-damaged data may be gone. The original file is unchanged.":
            " Das Dateisystem musste zuerst repariert werden, daher können bereits beschädigte Daten verloren sein. Die Originaldatei bleibt unverändert.",
        "The filesystem is already close to its minimum size, so nothing was shrunk.":
            "Das Dateisystem ist schon nahe an seiner Mindestgröße, daher wurde nichts verkleinert.",
        "The image could not be shrunk: %@.": "Das Abbild konnte nicht verkleinert werden: %@.",

        // Renamer: the window's own controls and messages
        "Add Files...": "Dateien hinzufügen…",
        "Add Folder Contents...": "Ordnerinhalt hinzufügen…",
        "Finder Selection": "Finder-Auswahl",
        "Rename": "Umbenennen",
        "Undo Last Rename": "Letztes Umbenennen rückgängig",
        "Drop files and folders here": "Dateien und Ordner hier ablegen",
        "Or use Add Files, Add Folder Contents or Finder Selection.":
            "Oder nutze „Dateien hinzufügen“, „Ordnerinhalt hinzufügen“ oder „Finder-Auswahl“.",
        "Choose files and folders to rename": "Wähle die Dateien und Ordner zum Umbenennen",
        "Choose a folder whose contents you want to rename": "Wähle einen Ordner, dessen Inhalt du umbenennen möchtest",
        "Nothing is selected in Finder.": "Im Finder ist nichts ausgewählt.",
        "Finder did not answer. Allow Lusko to control Finder in System Settings > Privacy & Security > Automation.":
            "Der Finder hat nicht geantwortet. Erlaube Lusko in den Systemeinstellungen unter Datenschutz & Sicherheit > Automation, den Finder zu steuern.",
        "Original name": "Originalname",
        "New name": "Neuer Name",
        "Find and replace": "Suchen und ersetzen",
        "Find": "Suchen",
        "Replace with": "Ersetzen durch",
        "Regular expression": "Regulärer Ausdruck",
        "Match case": "Groß-/Kleinschreibung beachten",
        "Change case": "Groß-/Kleinschreibung ändern",
        "Add text": "Text hinzufügen",
        "Before the name": "Vor dem Namen",
        "After the name": "Nach dem Namen",
        "Numbering": "Nummerierung",
        "Start at": "Beginnen bei",
        "Step": "Schrittweite",
        "Digits": "Stellen",
        "Numbered in the order of the list.": "Nummeriert in der Reihenfolge der Liste.",
        "Date": "Datum",
        "Separator": "Trennzeichen",
        "Extensions": "Dateiendungen",
        "Include the extension": "Dateiendung einbeziehen",
        "Off: extensions are kept exactly as they are, and folders are renamed whole.":
            "Aus: Dateiendungen bleiben genau wie sie sind, und Ordner werden als Ganzes umbenannt.",
        "Unchanged": "Unverändert",
        "lowercase": "alles klein",
        "UPPERCASE": "ALLES GROSS",
        "Title Case": "Jedes Wort Groß",
        "Created": "Erstellt",
        "Modified": "Geändert",
        "No items yet": "Noch keine Objekte",
        "1 item will be renamed": "1 Objekt wird umbenannt",
        "%d items will be renamed": "%d Objekte werden umbenannt",
        ", %d with a problem": ", %d mit einem Problem",
        "Renamed 1 item.": "1 Objekt umbenannt.",
        "Renamed %d items.": "%d Objekte umbenannt.",
        "Restored 1 name.": "1 Name wiederhergestellt.",
        "Restored %d names.": "%d Namen wiederhergestellt.",
        "Not ready.": "Nicht bereit.",
        "Strike needs a %@ download before its model can fix anything.":
            "Strike braucht einen Download von %@, bevor das Modell etwas korrigieren kann.",
        "System Monitor alerts": "Warnungen der Systemüberwachung",
        "No model is set up yet. Add one, or download the on-device model.":
            "Noch ist kein Modell eingerichtet. Füge eines hinzu oder lade das Modell für diesen Mac.",
        "The undo history could not be saved, so this will not survive a restart. %@":
            "Der Rückgängig-Verlauf ließ sich nicht sichern und übersteht keinen Neustart. %@",
        "Undo the last rename (1 item)": "Das letzte Umbenennen rückgängig machen (1 Objekt)",
        "Undo the last rename (%d items)": "Das letzte Umbenennen rückgängig machen (%d Objekte)",
        "The find pattern is not valid: %@": "Das Suchmuster ist ungültig: %@",
        "The name would be empty": "Der Name wäre leer",
        "The name would be \".\" or \"..\"": "Der Name wäre „.“ oder „..“",
        "A name cannot contain a null character": "Ein Name darf kein Nullzeichen enthalten",
        "A name cannot contain \"%@\"": "Ein Name darf „%@“ nicht enthalten",
        "The name is %@ bytes; the limit is %@": "Der Name hat %@ Byte; die Grenze liegt bei %@",
        "Another item gets the same name": "Ein anderes Objekt bekommt denselben Namen",
        "A different item with this name already exists": "Ein anderes Objekt mit diesem Namen existiert bereits",
        "The item is no longer there": "Das Objekt ist nicht mehr da",
        "The preview has problems, so nothing was renamed.": "Die Vorschau hat Probleme, daher wurde nichts umbenannt.",
        "%@ is no longer there.": "%@ ist nicht mehr da.",
        "%@ is listed twice.": "%@ ist doppelt aufgeführt.",
        "Two items would both be named %@.": "Zwei Objekte würden beide %@ heißen.",
        "%@ already exists, and nothing is replaced.": "%@ existiert bereits, und es wird nichts ersetzt.",
        "%@ Nothing was renamed.": "%@ Es wurde nichts umbenannt.",
        "%@ Everything was put back as it was.": "%@ Alles wurde so zurückgesetzt, wie es war.",
        "%@ Putting things back failed for %@ item(s); they are listed so you can fix them.":
            "%@ Das Zurücksetzen ist bei %@ Objekt(en) fehlgeschlagen; sie sind aufgelistet, damit du sie korrigieren kannst.",
        "%@ should be %@": "%@ sollte %@ sein",
        "Could not rename %@ to %@: %@": "%@ konnte nicht in %@ umbenannt werden: %@",
    ]
}
