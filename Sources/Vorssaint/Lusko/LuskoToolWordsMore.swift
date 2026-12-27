// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// German for more sets of words: the "How it works" text of the Renamer
// and Disk Usage pages, the sync server failures Filer shows in its settings
// and its History, and the lines the Flash log writes for the app's own steps
// (what a finished write says, why an image was refused, the backup steps,
// the log sheet itself). Merged into `LuskoToolWords.german`.
//
// The Flash log keeps the language it was written in: a line stored while the
// app spoke German stays German, and the helper's and the download's own
// technical lines (HTTP codes, checksums, the Disks commands) stay English.
// TEST-LINKED.

import Foundation

extension LuskoToolWords {
    static let moreGerman: [String: String] = [
        // Renamer and Disk Usage: How it works. The Renamer names its controls by their German labels (`LuskoToolWordsBackup`).
        "Renamer keeps extensions unless you turn on \"Include the extension\" in the window. Nothing changes on disk until you press Rename, and each batch can be undone, newest first.":
            "Umbenennen behält Dateiendungen, außer du schaltest im Fenster „Dateiendung einbeziehen“ ein. Auf dem Datenträger ändert sich nichts, bis du auf „Umbenennen“ drückst, und jeder Stapel lässt sich rückgängig machen, der neueste zuerst.",
        "Disk Usage only reads file sizes. Scanning Home leaves out Desktop, Documents, Downloads and other protected folders so macOS does not ask for access; scan one of them directly to include it. Moving an item to the Trash always asks first and can be undone from the Trash.":
            "Speicherbelegung liest nur Dateigrößen. Beim Scannen des Home-Ordners werden Schreibtisch, Dokumente, Downloads und andere geschützte Ordner ausgelassen, damit macOS nicht nach Zugriff fragt; scanne einen davon direkt, um ihn einzubeziehen. Ein Objekt in den Papierkorb zu legen, fragt immer zuerst nach und lässt sich aus dem Papierkorb wieder zurücklegen.",

        // Filer: why the sync server could not do something
        "Note sync is off or has no server address. Turn it on and add the address in Filer's settings.":
            "Die Notizen-Synchronisation ist aus oder hat keine Serveradresse. Schalte sie ein und trage die Adresse in den Filer-Einstellungen ein.",
        "Sign in to the sync server in Filer's settings first.": "Melde dich zuerst in den Filer-Einstellungen am Sync-Server an.",
        "Sign in to the sync server again in Filer's settings.": "Melde dich in den Filer-Einstellungen erneut am Sync-Server an.",
        "The sync server did not answer, so nothing was made.": "Der Sync-Server hat nicht geantwortet, daher wurde nichts erstellt.",
        "so nothing was made": "daher wurde nichts erstellt",
        "so it was not archived": "daher wurde die Notiz nicht archiviert",
        "The sync server refused it: %@": "Der Sync-Server hat es abgelehnt: %@",
        "The note was deleted in the sync server, so nothing was written to it.": "Die Notiz wurde im Sync-Server gelöscht, daher wurde nichts hineingeschrieben.",
        "the sign-in address cannot be used. %@": "Die Anmeldeadresse kann nicht verwendet werden. %@",
        "The sign-in did not finish: %@ (%@ %d)": "Die Anmeldung wurde nicht abgeschlossen: %@ (%@ %d)",
        "sign-in failed: %@": "Anmeldung fehlgeschlagen: %@",
        "sign-in service, HTTP %d": "Anmeldedienst, HTTP %d",
        "the sign-in service said no (HTTP %d)": "Der Anmeldedienst hat abgelehnt (HTTP %d)",
        "the file is over the sync server's %d MB limit": "Die Datei überschreitet die Grenze des Sync-Servers von %d MB",
        "the sync server's address cannot be used. %@": "Die Adresse des Sync-Servers kann nicht verwendet werden. %@",
        "the sign-in could not be saved": "Die Anmeldung konnte nicht gesichert werden",
        "the sign-in could not be saved in the Keychain": "Die Anmeldung konnte nicht im Schlüsselbund gesichert werden",
        "the sign-in address is not valid": "Die Anmeldeadresse ist ungültig",
        "the sign-in came back without a code": "Die Anmeldung kam ohne Code zurück",
        "the sign-in service gave no session": "Der Anmeldedienst hat keine Sitzung geliefert",
        "this account has no such note": "Dieses Konto hat keine solche Notiz",
        "the note kept changing in the sync server, so it was left as it is": "Die Notiz hat sich im Sync-Server ständig geändert und blieb deshalb, wie sie ist",
        "its answer had no revision": "Seine Antwort enthielt keine Revision",
        "Filer only writes notes it made": "Filer schreibt nur Notizen, die er selbst gemacht hat",
        "the sync address has no host.": "Die Sync-Adresse hat keinen Host.",
        "the sync server's address is not valid.": "Die Adresse des Sync-Servers ist ungültig.",
        "the file is too large for the sync server": "Die Datei ist zu groß für den Sync-Server",
        "set the sign-in redirect (scheme://host) first": "Lege zuerst die Anmelde-Weiterleitung (scheme://host) fest",
        "the sign-in did not finish": "Die Anmeldung wurde nicht abgeschlossen",
        "the sign-in could not start": "Die Anmeldung konnte nicht gestartet werden",

        // Flash: the lines the log writes for the app's own steps
        "Clone": "Klonen",
        "%@: backup ready, %@, %@, SHA-256 %@": "%@: Sicherung bereit, %@, %@, SHA-256 %@",
        "%@: image ready, %@, %@, SHA-256 %@": "%@: Abbild bereit, %@, %@, SHA-256 %@",
        "%@: not usable: %@": "%@: nicht verwendbar: %@",
        "Clone: copying %@ (%@)": "Klonen: %@ (%@) wird kopiert",
        "%@: started on %@%@%@": "%@: gestartet auf %@%@%@",
        ", without validation": ", ohne Prüfung",
        ", growing the partition": ", Partition wird vergrößert",
        "Backup: %@ (%@) to %@, shrink %@%@": "Sicherung: %@ (%@) nach %@, Verkleinern %@%@",
        "on": "ein",
        "off": "aus",
        ", force unmount": ", Aushängen erzwingen",
        "Shrink .img: %@ to %@": ".img verkleinern: %@ nach %@",
        "Expand .img: %@ to %@": ".img vergrößern: %@ nach %@",
        "Shrink .img: %@. %@": ".img verkleinern: %@. %@",
        "Expand .img: %@. %@": ".img vergrößern: %@. %@",

        // Flash: what a finished write says, and why a drive was not grown
        "The drive was written, but its partition was not grown because the write was not validated.":
            "Das Laufwerk wurde geschrieben, aber seine Partition wurde nicht vergrößert, weil das Schreiben nicht geprüft wurde.",
        "The drive was written and validated, but it changed afterwards (it was unplugged or swapped), so its partition was not grown. Check the drive before you use it.":
            "Das Laufwerk wurde geschrieben und geprüft, hat sich danach aber verändert (es wurde abgezogen oder getauscht), daher wurde seine Partition nicht vergrößert. Prüfe das Laufwerk, bevor du es benutzt.",
        "The drive was written and validated, but it could not be opened again to grow its partition.":
            "Das Laufwerk wurde geschrieben und geprüft, konnte zum Vergrößern seiner Partition aber nicht erneut geöffnet werden.",
        "The drive was written and validated, but it does not use 512-byte blocks, so its partition was not grown.":
            "Das Laufwerk wurde geschrieben und geprüft, verwendet aber keine 512-Byte-Blöcke, daher wurde seine Partition nicht vergrößert.",
        "The drive was written and validated, but its block device could not be checked, so its partition was not grown.":
            "Das Laufwerk wurde geschrieben und geprüft, aber sein Blockgerät ließ sich nicht prüfen, daher wurde seine Partition nicht vergrößert.",
        "The drive was written and validated, but the filesystem tools are not installed in this copy of Lusko, so its partition was not grown.":
            "Das Laufwerk wurde geschrieben und geprüft, aber die Dateisystem-Werkzeuge sind in dieser Lusko-Version nicht installiert, daher wurde seine Partition nicht vergrößert.",
        "The drive was written and validated, but the filesystem tools do not match this build of Lusko, so its partition was not grown. Reinstall Lusko.":
            "Das Laufwerk wurde geschrieben und geprüft, aber die Dateisystem-Werkzeuge passen nicht zu dieser Lusko-Version, daher wurde seine Partition nicht vergrößert. Installiere Lusko neu.",
        "The drive was written and validated, but the filesystem tools are not safe to run (wrong owner or permissions), so its partition was not grown. Reinstall Lusko.":
            "Das Laufwerk wurde geschrieben und geprüft, aber die Dateisystem-Werkzeuge sind nicht sicher ausführbar (falscher Besitzer oder falsche Rechte), daher wurde seine Partition nicht vergrößert. Installiere Lusko neu.",
        "The drive was written and validated, but the image is not a whole number of sectors, so its partition was not grown.":
            "Das Laufwerk wurde geschrieben und geprüft, aber das Abbild besteht nicht aus ganzen Sektoren, daher wurde seine Partition nicht vergrößert.",
        "The drive was written and validated, but the image has no partition table, so there was nothing to grow.":
            "Das Laufwerk wurde geschrieben und geprüft, aber das Abbild hat keine Partitionstabelle, daher gab es nichts zu vergrößern.",
        "The drive was written and validated, but its partition layout (hybrid, extended or damaged table) cannot be grown safely.":
            "Das Laufwerk wurde geschrieben und geprüft, aber sein Partitionslayout (Hybrid-, erweiterte oder beschädigte Tabelle) lässt sich nicht sicher vergrößern.",
        "The drive was written and validated, but its last partition is not ext2, ext3 or ext4, so it was not grown.":
            "Das Laufwerk wurde geschrieben und geprüft, aber seine letzte Partition ist weder ext2, ext3 noch ext4, daher wurde sie nicht vergrößert.",
        "The drive was written and validated, but the ext partition is not the last one, so it was not grown.":
            "Das Laufwerk wurde geschrieben und geprüft, aber die ext-Partition ist nicht die letzte, daher wurde sie nicht vergrößert.",
        "The drive was written and validated, but the filesystem check before growing did not pass, so nothing was changed.":
            "Das Laufwerk wurde geschrieben und geprüft, aber die Dateisystemprüfung vor dem Vergrößern ist fehlgeschlagen, daher wurde nichts verändert.",
        "The drive was written and validated, but the larger partition table could not be written. The drive still holds the image; check it before you use it.":
            "Das Laufwerk wurde geschrieben und geprüft, aber die größere Partitionstabelle ließ sich nicht schreiben. Das Laufwerk enthält das Abbild trotzdem; prüfe es, bevor du es benutzt.",
        "The drive was written and validated, but the larger partition table did not read back correctly. Write the image again before you rely on this drive.":
            "Das Laufwerk wurde geschrieben und geprüft, aber die größere Partitionstabelle wurde nicht korrekt zurückgelesen. Schreibe das Abbild erneut, bevor du dich auf dieses Laufwerk verlässt.",
        "The drive was written and validated and its partition was made larger, but the filesystem could not be grown. It still starts, at its old size. ":
            "Das Laufwerk wurde geschrieben und geprüft und seine Partition wurde vergrößert, aber das Dateisystem ließ sich nicht vergrößern. Es startet noch in seiner alten Größe. ",
        "The drive was written and validated and grown, but the filesystem check afterwards failed. Run a filesystem check before you rely on this drive.":
            "Das Laufwerk wurde geschrieben, geprüft und vergrößert, aber die anschließende Dateisystemprüfung ist fehlgeschlagen. Führe eine Dateisystemprüfung aus, bevor du dich auf dieses Laufwerk verlässt.",
        "The drive was written and validated and grown, but flushing it to the drive failed. Eject it properly and check it before you rely on it.":
            "Das Laufwerk wurde geschrieben, geprüft und vergrößert, aber das Schreiben der Daten auf das Laufwerk ist fehlgeschlagen. Wirf es ordnungsgemäß aus und prüfe es, bevor du dich darauf verlässt.",
        "The drive was written and validated. Growing its partition was cancelled.":
            "Das Laufwerk wurde geschrieben und geprüft. Das Vergrößern seiner Partition wurde abgebrochen.",
        "The drive was written and validated, but growing its partition failed (%@). ":
            "Das Laufwerk wurde geschrieben und geprüft, aber das Vergrößern seiner Partition ist fehlgeschlagen (%@). ",
        "the drive stopped responding": "das Laufwerk hat nicht mehr reagiert",
        "Failed (%@). ": "Fehlgeschlagen (%@). ",
        "Written and validated.": "Geschrieben und geprüft.",
        "Written, without validation.": "Geschrieben, ohne Prüfung.",
        "No result was reported for this drive.": "Für dieses Laufwerk wurde kein Ergebnis gemeldet.",
        "%@ failed and is partly written: it will not work until flashed again. ":
            "%@ ist fehlgeschlagen und nur teilweise geschrieben: Es funktioniert nicht mehr, bis es erneut geschrieben wird. ",
        "%@ failed and are partly written: they will not work until flashed again. ":
            "%@ sind fehlgeschlagen und nur teilweise geschrieben: Sie funktionieren nicht mehr, bis sie erneut geschrieben werden. ",
        "The other drives were written and validated.": "Die anderen Laufwerke wurden geschrieben und geprüft.",
        "%d drives were written and validated but not grown. ": "%d Laufwerke wurden geschrieben und geprüft, aber nicht vergrößert. ",
        " The drive could not be ejected: eject it in Finder before you unplug it.":
            " Das Laufwerk ließ sich nicht auswerfen: Wirf es im Finder aus, bevor du es abziehst.",
        "This is the drive the Mac is running from.": "Das ist das Laufwerk, von dem der Mac gerade startet.",
        "The drive is locked.": "Das Laufwerk ist gesperrt.",
        "The image does not fit on the drive.": "Das Abbild passt nicht auf das Laufwerk.",
        "This is an internal drive.": "Das ist ein internes Laufwerk.",
        "This is not a removable drive.": "Das ist kein Wechseldatenträger.",
        "This is a disk image, not a drive.": "Das ist ein Datenträgerabbild, kein Laufwerk.",
        "The drive was refused.": "Das Laufwerk wurde abgelehnt.",
        "%@ was refused. %@ ": "%@ wurde abgelehnt. %@ ",
        "The drive changed after you confirmed it (it was unplugged or swapped). ":
            "Das Laufwerk hat sich geändert, nachdem du es bestätigt hast (es wurde abgezogen oder getauscht). ",
        " Plug it in again and choose it again.": " Stecke es wieder ein und wähle es erneut aus.",
        "The drive stopped responding or was removed. ": "Das Laufwerk hat nicht mehr reagiert oder wurde entfernt. ",
        "The drive stopped responding or was removed (%@). ": "Das Laufwerk hat nicht mehr reagiert oder wurde entfernt (%@). ",
        "The write helper stopped unexpectedly (exit %d). ": "Der Schreib-Helfer wurde unerwartet beendet (Exit-Code %d). ",
        "The helper rejected its instructions (an internal error). ": "Der Helfer hat seine Anweisungen abgelehnt (interner Fehler). ",
        "This account is not an administrator, so it cannot write drives. ":
            "Dieses Konto ist kein Administrator und kann deshalb keine Laufwerke schreiben. ",
        "The image could not be read: %@. ": "Das Abbild ließ sich nicht lesen: %@. ",
        "The write helper could not be started (exit %d). ": "Der Schreib-Helfer ließ sich nicht starten (Exit-Code %d). ",
        "The image could not be read while writing: %@. ": "Das Abbild ließ sich beim Schreiben nicht lesen: %@. ",
        "The write stopped early. ": "Der Schreibvorgang wurde vorzeitig beendet. ",
        "The write stopped early (%@). ": "Der Schreibvorgang wurde vorzeitig beendet (%@). ",
        "Validation failed: the drive does not hold the image. The drive may be faulty or counterfeit. ":
            "Die Prüfung ist fehlgeschlagen: Das Laufwerk enthält das Abbild nicht. Es kann defekt oder gefälscht sein. ",
        "The image was written. Validation was skipped and the drive did not eject: eject it in Finder before you unplug it.":
            "Das Abbild wurde geschrieben. Die Prüfung wurde übersprungen, und das Laufwerk wurde nicht ausgeworfen: Wirf es im Finder aus, bevor du es abziehst.",

        // Flash: why an image cannot be used
        "This file type is not supported (%@).": "Dieser Dateityp wird nicht unterstützt (%@).",
        "Encrypted disk images are not supported.": "Verschlüsselte Datenträgerabbilder werden nicht unterstützt.",
        "Sparse bundles and folders are not supported.": "Sparse-Bundles und Ordner werden nicht unterstützt.",
        "The zip archive contains no .img, .iso, .raw or .bin file.": "Das ZIP-Archiv enthält keine .img-, .iso-, .raw- oder .bin-Datei.",
        "The zip archive contains several images (%@). Unzip it and choose one.":
            "Das ZIP-Archiv enthält mehrere Abbilder (%@). Entpacke es und wähle eines aus.",
        "The archive contains no .img, .iso, .raw, .bin, .dd or .dump file.":
            "Das Archiv enthält keine .img-, .iso-, .raw-, .bin-, .dd- oder .dump-Datei.",
        "The archive contains several images (%@). Extract it and choose one.":
            "Das Archiv enthält mehrere Abbilder (%@). Entpacke es und wähle eines aus.",
        "Encrypted archives are not supported.": "Verschlüsselte Archive werden nicht unterstützt.",
        "This archive type is not supported on this macOS.": "Dieser Archivtyp wird auf diesem macOS nicht unterstützt.",
        "The backup file is damaged (%@).": "Die Sicherungsdatei ist beschädigt (%@).",
        "The file could not be read (%@).": "Die Datei ließ sich nicht lesen (%@).",
        "The image is damaged or truncated (%@).": "Das Abbild ist beschädigt oder abgeschnitten (%@).",
        "The image is empty.": "Das Abbild ist leer.",
        "Cancelled.": "Abgebrochen.",

        // Flash and Backup: the steps the log names
        "Checking the destination": "Ziel wird geprüft",
        "Reading the drive": "Laufwerk wird gelesen",
        "Shrinking the Linux partition": "Linux-Partition wird verkleinert",
        "Compressing": "Wird komprimiert",
        "Checking the backup": "Sicherung wird geprüft",
        "Writing the checksum files": "Prüfsummendateien werden geschrieben",
        "preflight": "Prüfung des Ziels",
        "reading": "Lesen des Laufwerks",
        "shrinking": "Verkleinern der Linux-Partition",
        "compressing": "Komprimieren",
        "verifying": "Prüfen der Sicherung",
        "finishing": "Schreiben der Prüfsummendateien",
        "true": "ja",
        "false": "nein",
        "complete, %@, shrunk %@, repaired %@": "fertig, %@, verkleinert %@, repariert %@",
        "cancelled during %@, kept %d image(s)": "abgebrochen bei %@, %d Abbild(er) behalten",
        "failed during %@: %@": "fehlgeschlagen bei %@: %@",

        // The Flash log sheet
        "Nothing logged yet": "Noch nichts protokolliert",
        "1 line": "1 Zeile",
        "%d lines": "%d Zeilen",
        "Passwords and secret parts of addresses are removed before a line is kept. Also saved to %@.":
            "Passwörter und geheime Teile von Adressen werden entfernt, bevor eine Zeile gespeichert wird. Außerdem gespeichert unter %@.",
        "Save…": "Sichern…",
        "Clear": "Leeren",
        "Each write, backup, restore and image tool adds its steps here.":
            "Jedes Schreiben, jede Sicherung, Wiederherstellung und jedes Abbild-Werkzeug trägt hier seine Schritte ein.",

        // Settings > Scratchpad: where the pad opens, and the docked pad itself
        "Where it opens": "Öffnet sich",
        "Dynamic Island": "Dynamic Island",
        "Window": "Fenster",
        "Left edge": "Linker Rand",
        "Right edge": "Rechter Rand",
        // The icon on the pad itself, and the line under its choices
        "Dock at the side of the screen": "Am Bildschirmrand andocken",
        "Undock or change sides": "Lösen oder Seite wechseln",
        "At an edge, %@ slides the pad out and puts it away.":
            "Am Rand holt %@ den Schmierzettel hervor und räumt ihn wieder weg.",
        "Opens in the Dynamic Island. Double-click it in the sidebar.":
            "Öffnet sich in der Dynamic Island. Doppelklicke es in der Seitenleiste, um es zu öffnen.",
        "Opens at the left edge. Double-click it in the sidebar to open it.":
            "Öffnet sich am linken Rand. Doppelklicke es in der Seitenleiste, um es zu öffnen.",
        "Opens at the right edge. Double-click it in the sidebar to open it.":
            "Öffnet sich am rechten Rand. Doppelklicke es in der Seitenleiste, um es zu öffnen.",
        "The pad stays hidden at the side of the screen. The shortcut below slides it out and puts it away.":
            "Der Schmierzettel bleibt am Bildschirmrand verborgen. Der Kurzbefehl unten holt ihn hervor und räumt ihn wieder weg.",
        "Pointer at the screen edge": "Mauszeiger am Bildschirmrand",
        "With Command held": "Mit gedrückter Befehlstaste",
        "On its own, after a pause": "Von allein, nach kurzer Pause",
        "Hold Command and push the pointer against the left edge of the screen. Do it again to put the pad away.":
            "Befehlstaste halten und den Mauszeiger an den linken Bildschirmrand schieben. Noch einmal, und der Schmierzettel verschwindet wieder.",
        "Hold Command and push the pointer against the right edge of the screen. Do it again to put the pad away.":
            "Befehlstaste halten und den Mauszeiger an den rechten Bildschirmrand schieben. Noch einmal, und der Schmierzettel verschwindet wieder.",
        "Rest the pointer against the edge for a moment. With Command held the pad opens at once.":
            "Den Mauszeiger kurz am Rand ruhen lassen. Mit gedrückter Befehlstaste öffnet sich der Schmierzettel sofort.",
        "Only the shortcut, the menu and the Open button bring the pad out.":
            "Nur Kurzbefehl, Menü und Öffnen-Taste holen den Schmierzettel hervor.",
        "Width": "Breite",
        "You can also drag the inner edge of the pad.": "Auch der innere Rand des Schmierzettels lässt sich ziehen.",
        "Hide": "Ausblenden",

        // Words the same in German: a product name, technical words, and "Standard", which German uses too
        "Strike": "Strike",
        "AX": "AX",
        "Engine": "Engine",
        "Standard": "Standard",
    ]
}
