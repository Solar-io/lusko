// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// German for the words of the tool pages: Filer, Flash and Web Portal, their
// windows and settings pages, and the on-device rows of AI Models. Those words
// were English in every language (Astra kzdss, build 4395: choosing Deutsch
// left the Filer first run, the Flash window and the settings pages in
// English).
//
// A table keyed by the English the view shows, so a view writes its English
// once and `text` gives the German when the app speaks German. A key missing
// from the table shows English, and `LuskoLocaleTests` fails on it for the
// words of these pages. Formats keep the `%@` and `%d` of their English, in
// the same order, and the caller fills them with `String(format:)`.
// TEST-LINKED.

import Foundation

enum LuskoToolWords {
    /// The English as shown in English, its German in German, else the English.
    static func text(_ english: String, language: AppLanguage = LuskoLocale.language) -> String {
        guard language == .de else { return english }
        return german[english] ?? english
    }

    /// One English word with two Germans: the table holds `english#sense`; English shows `english`.
    /// The locale for a date or a relative time written into a sentence: German in German, otherwise what the call used before.
    static func locale(_ english: Locale = .current) -> Locale { LuskoLocale.language == .de ? Locale(identifier: "de_DE") : english }

    /// The names Lusko itself gave and stores in English ("Default prompt", "Default", "Restored version 3"), as the app's language shows them.
    /// Any other name is the person's own and is shown as it is.
    static func shownName(_ name: String) -> String {
        if name == "Default prompt" || name == "Default" { return text(name) }
        let restored = "Restored version "
        if name.hasPrefix(restored), let n = Int(name.dropFirst(restored.count)) { return String(format: text("Restored version %@"), "\(n)") }
        return name
    }

    /// The shapes of a stored read note that has a name or a number in it, as `FilerSpeech` and `FilerDeepReadSettings` write them.
    static let storedShapes = ["This Mac has no speech reader for the language %@, so only the pictures and properties are used.",
                               "The speech reader stopped (%@), so only the pictures and properties are used.",
                               "This Mac has no on-device speech reader for %@, so only the pictures and properties are used.",
                               "%@ (found in the %@)"]

    /// A read note as the app's language shows it. It is stored in English, because it also goes to the model.
    static func stored(_ english: String, shapes: [String] = storedShapes) -> String {
        let fixed = text(english)
        guard fixed == english, LuskoLocale.language == .de else { return fixed }
        let whole = NSRange(english.startIndex..., in: english)
        for shape in shapes {
            let pattern = "^" + shape.components(separatedBy: "%@").map(NSRegularExpression.escapedPattern(for:)).joined(separator: "(.*)") + "$"
            guard let match = (try? NSRegularExpression(pattern: pattern))?.firstMatch(in: english, range: whole) else { continue }
            let values: [CVarArg] = (1..<match.numberOfRanges).map { group in
                stored(Range(match.range(at: group), in: english).map { String(english[$0]) } ?? "", shapes: [])
            }
            return String(format: text(shape), arguments: values)
        }
        return english
    }

    static func sense(_ english: String, _ sense: String, language: AppLanguage = LuskoLocale.language) -> String {
        guard language == .de else { return english }
        return german["\(english)#\(sense)"] ?? text(english, language: language)
    }

    /// Whether a stored sentence is this one, in whichever language it was written.
    static func isWritten(_ stored: String?, _ english: String) -> Bool {
        stored == english || (stored != nil && stored == german[english])
    }

    /// "1 folder" / "3 folders" in the language, with the count written as the Mac formats it.
    static func counted(_ count: Int, one: String, many: String, language: AppLanguage = LuskoLocale.language) -> String {
        "\(count.formatted()) \(text(count == 1 ? one : many, language: language))"
    }

    /// Every German word of the tool pages: this file's, Strike's and the rest (`LuskoToolWordsStrike`, `LuskoToolWordsMore`, `LuskoToolWordsBackup`, `LuskoToolWordsFiler`).
    /// A word in two tables keeps this file's, and `LuskoLocaleTests` fails on a word that is in two.
    static let german: [String: String] = pages
        .merging(strikeGerman) { first, _ in first }
        .merging(moreGerman) { first, _ in first }
        .merging(backupGerman) { first, _ in first }
        .merging(windowGerman) { first, _ in first }

    static let pages: [String: String] = [
        // Clipboard: paste that fits
        "Paste that fits": "Passend einfügen",
        "Tables paste into cells in Numbers and Excel. Files paste as paths in a terminal. Press Option-Return to paste the original.":
            "Tabellen werden in Numbers und Excel in Zellen eingefügt. Dateien werden in einem Terminal als Pfade eingefügt. Mit Wahltaste-Eingabe fügst du das Original ein.",
        "Paste Original": "Original einfügen",

        // Filer: First Run
        "Step %d of %d": "Schritt %d von %d",
        "Choose who reads your files": "Wähle, wer deine Dateien liest",
        "Choose a folder to try": "Wähle einen Ordner zum Ausprobieren",
        "Choose an empty place for the result": "Wähle einen leeren Ort für das Ergebnis",
        "Filer reads each file on this Mac, then sends what it read to this provider. Nothing is sent until you press Run.":
            "Filer liest jede Datei auf diesem Mac und sendet das Gelesene dann an diesen Anbieter. Nichts wird gesendet, bis du auf Ausführen drückst.",
        "Filer plans how to organize this folder when you press Run. It does not start watching it, and nothing in it moves.":
            "Filer plant, wie dieser Ordner aufgeräumt wird, wenn du auf Ausführen drückst. Er wird nicht überwacht, und nichts darin wird verschoben.",
        "Filer designs its folders here. Only the names of folders already inside are read, and nothing is written until you approve it.":
            "Filer legt hier seine Ordner an. Es werden nur die Namen der Ordner gelesen, die schon drin sind, und nichts wird geschrieben, bis du es freigibst.",
        "Empty.": "Leer.",
        "Not empty: %@ and %@. The model is told the folder names, and what Filer files goes in beside them.":
            "Nicht leer: %@ und %@. Dem Modell werden die Ordnernamen genannt, und was Filer ablegt, kommt daneben.",
        "folder": "Ordner",
        "folders": "Ordner",
        "file": "Datei",
        "files": "Dateien",
        "rule": "Regel",
        "rules": "Regeln",
        "watched folder": "überwachter Ordner",
        "watched folders": "überwachte Ordner",
        "open proposal": "offener Vorschlag",
        "open proposals": "offene Vorschläge",
        "This removes %@. Your files stay where they are, and your prompts, templates, providers and History are kept.":
            "Das entfernt %@. Deine Dateien bleiben, wo sie sind, und deine Prompts, Vorlagen, Anbieter und der Verlauf bleiben erhalten.",
        "%@ is set up. Nothing is sent until you press Run.": "%@ ist eingerichtet. Nichts wird gesendet, bis du auf Ausführen drückst.",
        "Turn on Use AI, then add a model in Lusko settings.": "Schalte KI verwenden ein und füge dann in den Lusko-Einstellungen ein Modell hinzu.",
        "Add or choose a model in Lusko settings.": "Füge in den Lusko-Einstellungen ein Modell hinzu oder wähle eins aus.",
        "This model is not ready yet.": "Dieses Modell ist noch nicht bereit.",
        "No files here, or macOS has not let Lusko look. Choose another folder, or allow it in System Settings, Privacy & Security, Files & Folders.":
            "Hier gibt es keine Dateien, oder macOS hat Lusko den Blick nicht erlaubt. Wähle einen anderen Ordner, oder erlaube es in den Systemeinstellungen unter Datenschutz & Sicherheit, Dateien & Ordner.",
        "Nothing moves until you approve it.": "Nichts wird verschoben, bis du es freigibst.",
        "Continue without AI": "Ohne KI fortfahren",
        "Watch folders and read files on this Mac without a model. You can add one later in Lusko settings, AI Models.":
            "Ordner überwachen und Dateien auf diesem Mac ohne Modell lesen. Ein Modell kannst du später in den Lusko-Einstellungen unter KI-Modelle hinzufügen.",
        "Start over?": "Neu anfangen?",
        "Start Over": "Neu anfangen",
        "Back": "Zurück",
        "Continue": "Weiter",
        "Open Workbench": "Werkbank öffnen",
        "Skip Setup": "Einrichtung überspringen",
        "Goes to Workbench with what is chosen so far. It asks for anything still missing.":
            "Öffnet die Werkbank mit dem, was bisher gewählt ist. Fehlendes wird dort abgefragt.",
        "Clears what is chosen here, every rule, every watched folder and every open proposal. Your files stay where they are.":
            "Löscht, was hier gewählt ist, jede Regel, jeden überwachten Ordner und jeden offenen Vorschlag. Deine Dateien bleiben, wo sie sind.",
        "First Run": "Ersteinrichtung",
        "Folder to read": "Zu lesender Ordner",
        "Drop a folder here, or choose another": "Ordner hierher ziehen, oder einen anderen wählen",
        "Drop a folder here, or choose one": "Ordner hierher ziehen, oder einen wählen",
        "Counting…": "Wird gezählt…",
        "Looking\u{2026}": "Wird geprüft…",
        "Up to 8": "Bis zu 8",
        "it is read, not changed": "wird gelesen, nicht verändert",
        "Change drive": "Laufwerk ändern",
        "After writing, the Linux partition is grown to fill each drive.":
            "Nach dem Schreiben wird die Linux-Partition auf die volle Größe jedes Laufwerks vergrößert.",
        "After writing, the Linux partition is grown to fill the drive.":
            "Nach dem Schreiben wird die Linux-Partition auf die volle Größe des Laufwerks vergrößert.",
        "Format": "Format",
        "Leaves out the free space inside the last ext2, ext3 or ext4 partition, so a 64 GB card with 6 GB used gives an image of about 6 GB. Any other layout (btrfs, NOOBS, encrypted) is saved whole, and the result says why.":
            "Lässt den freien Platz innerhalb der letzten ext2-, ext3- oder ext4-Partition weg, sodass eine 64-GB-Karte mit 6 GB Belegung ein Abbild von etwa 6 GB ergibt. Jedes andere Layout (btrfs, NOOBS, verschlüsselt) wird ganz gesichert, und das Ergebnis sagt, warum.",
        "Choose a folder to try. Nothing in it moves.": "Wähle einen Ordner zum Ausprobieren. Darin wird nichts verschoben.",
        "The panel can make a new folder.": "Das Fenster kann einen neuen Ordner anlegen.",
        "Choose an empty folder for the result, or make a new one.": "Wähle einen leeren Ordner für das Ergebnis, oder lege einen neuen an.",
        "Empty": "Leer",

        // Filer: settings page
        "Use AI": "KI verwenden",
        "Open Filer": "Filer öffnen",
        "Open Filer Settings": "Filer-Einstellungen öffnen",
        "AI": "KI",
        "The filer section of config.json cannot be read, so Filer is held until it is fixed.":
            "Der Abschnitt „filer“ in config.json kann nicht gelesen werden, deshalb hält Filer an, bis er repariert ist.",
        "AI is on. Files go only to a model you have agreed to.": "KI ist an. Dateien gehen nur an ein Modell, dem du zugestimmt hast.",
        "AI is off. Filer lists your files by name and reads nothing.": "KI ist aus. Filer listet deine Dateien nach Namen auf und liest nichts.",
        "Library": "Bibliothek",
        "Ask the provider why a result came up": "Den Anbieter fragen, warum ein Ergebnis gefunden wurde",
        "After results appear, your search and the descriptions of the top results go to your provider. File contents, names and paths do not. Off, a search stays on this Mac and Library shows which words matched.":
            "Nach dem Erscheinen der Ergebnisse gehen deine Suche und die Beschreibungen der obersten Ergebnisse an deinen Anbieter. Dateiinhalte, Namen und Pfade nicht. Ausgeschaltet bleibt eine Suche auf diesem Mac, und die Bibliothek zeigt, welche Wörter gepasst haben.",
        "Setting up": "Einrichtung",
        "Set Up Again": "Erneut einrichten",
        "Set Up Again goes through provider, folder and output, and changes nothing else. Start Over removes every rule, watched folder and open proposal first. Your files stay where they are.":
            "Erneut einrichten geht Anbieter, Ordner und Ausgabe durch und ändert sonst nichts. Neu anfangen entfernt zuerst jede Regel, jeden überwachten Ordner und jeden offenen Vorschlag. Deine Dateien bleiben, wo sie sind.",
        "Filer has no rules, watched folders or open proposals to remove. You go back to the first step.":
            "Filer hat keine Regeln, überwachten Ordner oder offenen Vorschläge zu entfernen. Du gehst zurück zum ersten Schritt.",
        "Notifications": "Mitteilungen",
        "Tell me when files are filed or wait for me": "Mir Bescheid geben, wenn Dateien abgelegt sind, oder auf mich warten",
        "Counts only. A notification says how many files, never which ones or from where.":
            "Nur Anzahlen. Eine Mitteilung nennt, wie viele Dateien es sind, nie welche oder woher.",
        "Reading": "Lesen",
        "Read up to %@ files an hour": "Bis zu %@ Dateien pro Stunde lesen",
        "Files read an hour": "Gelesene Dateien pro Stunde",
        "A provider on this Mac reads faster. Files you drop on Filer are always read first.":
            "Ein Anbieter auf diesem Mac liest schneller. Dateien, die du auf Filer ziehst, werden immer zuerst gelesen.",
        "Pause reading Library while this Mac is on battery": "Lesen der Bibliothek pausieren, solange dieser Mac mit Akku läuft",
        "Give up on a silent folder after %@ seconds": "Einen stillen Ordner nach %@ Sekunden aufgeben",
        "Seconds to wait for a silent folder": "Sekunden, die auf einen stillen Ordner gewartet wird",
        "A folder can stop answering while macOS waits on a permission question. A folder that keeps finding files is never cut off.":
            "Ein Ordner kann nicht mehr antworten, während macOS auf eine Berechtigungsfrage wartet. Ein Ordner, der weiter Dateien findet, wird nie abgebrochen.",
        "More than ": "Mehr als ",

        // Filer: sync and the library numbers (FilerSettingsRows)
        "Note sync": "Notizen-Synchronisation",
        "Send notes to a sync server": "Notizen an einen Sync-Server senden",
        "Off. Filer makes no notes and contacts no server. Turn it on and add your sync server's addresses to let Filer write notes to it.":
            "Aus. Filer macht keine Notizen und kontaktiert keinen Server. Schalte es ein und trage die Adressen deines Sync-Servers ein, damit Filer Notizen dorthin schreiben kann.",
        "Sync server": "Sync-Server",
        "Sync address": "Sync-Adresse",
        "Sign-in address": "Anmeldeadresse",
        "Sign-in key": "Anmeldeschlüssel",
        "Sign-in redirect": "Anmelde-Weiterleitung",
        "public client key": "öffentlicher Client-Schlüssel",
        "Signed in as %@": "Angemeldet als %@",
        "Sign Out": "Abmelden",
        "Not signed in": "Nicht angemeldet",
        "Sign in with GitHub": "Mit GitHub anmelden",
        "Signing in\u{2026}": "Anmeldung läuft…",
        "Default folder": "Standardordner",
        "Left to the server": "Dem Server überlassen",
        "Check Connection": "Verbindung prüfen",
        "Checking\u{2026}": "Wird geprüft…",
        "The sync server answered, with %@.": "Der Sync-Server hat geantwortet, mit %@.",
        "Filer has its own sign-in to the sync server, separate from your phone and Mac, and only writes notes it makes itself. A note waits for your approval unless a template says otherwise, and Undo archives it.":
            "Filer hat seine eigene Anmeldung am Sync-Server, getrennt von deinem Telefon und Mac, und schreibt nur Notizen, die er selbst macht. Eine Notiz wartet auf deine Freigabe, außer eine Vorlage sagt etwas anderes, und Rückgängig archiviert sie.",
        "Write prompt": "Schreib-Prompt",
        "Save Prompt": "Prompt sichern",
        "Use the Original": "Original verwenden",
        "Words that keep a file out of a note": "Wörter, die eine Datei aus einer Notiz heraushalten",
        "Save Words": "Wörter sichern",
        "One a line. Empty holds nothing back. Anything that looks like a password or key is always kept out.":
            "Eines pro Zeile. Leer hält nichts zurück. Alles, was wie ein Passwort oder ein Schlüssel aussieht, bleibt immer draußen.",
        "More": "Mehr",
        "Text per file, characters": "Text pro Datei, Zeichen",
        "How much of one file's text the Write step is given.": "Wie viel vom Text einer Datei der Schreibschritt bekommt.",
        "Pictures per note": "Bilder pro Notiz",
        "Pictures the Write step is shown for one note.": "Bilder, die der Schreibschritt für eine Notiz sieht.",
        "Longest picture side": "Längste Bildseite",
        "Pixels, for the pictures the Write step is shown.": "Pixel, für die Bilder, die der Schreibschritt sieht.",
        "Frames to choose from": "Einzelbilder zur Auswahl",
        "Frames of a video the Write step may choose from.": "Einzelbilder eines Videos, aus denen der Schreibschritt wählen darf.",
        "Frames kept in a note": "Einzelbilder in einer Notiz",
        "Frames of a video a note may keep.": "Einzelbilder eines Videos, die eine Notiz behalten darf.",
        "Moments compared": "Verglichene Zeitpunkte",
        "Moments of a video compared to find where the picture changes.": "Zeitpunkte eines Videos, die verglichen werden, um zu finden, wo sich das Bild ändert.",
        "Attachment limit, MB": "Anhangsgrenze, MB",
        "the sync server's own limit on one attachment. A picture over it is resized; anything else is left out and named.":
            "die eigene Grenze des Sync-Servers für einen Anhang. Ein Bild darüber wird verkleinert; alles andere wird weggelassen und benannt.",
        "Timeout, s": "Zeitlimit, s",
        "How long one call to the sync server may take.": "Wie lange ein Aufruf an den Sync-Server dauern darf.",
        "Results explained": "Erklärte Ergebnisse",
        "How many of the top results are asked about.": "Wie viele der obersten Ergebnisse abgefragt werden.",
        "Description sent, characters": "Gesendete Beschreibung, Zeichen",
        "How much of each description goes with the search.": "Wie viel von jeder Beschreibung mit der Suche gesendet wird.",
        "How long to wait before leaving the matched words in place.": "Wie lange gewartet wird, bevor die gefundenen Wörter stehen bleiben.",
        "Library numbers": "Bibliothek",

        // Shared by the tool pages: the model line (LuskoAIModelLine)
        "Model: cannot be read. The ai section of config.json needs fixing.": "Modell: kann nicht gelesen werden. Der Abschnitt „ai“ in config.json muss repariert werden.",
        "Model: none chosen": "Modell: keines gewählt",
        "Model: on-device model (stays on this Mac)": "Modell: Modell auf diesem Mac (bleibt auf diesem Mac)",
        "Model: \"%@\" is not in AI Models": "Modell: „%@“ ist nicht in KI-Modelle",
        "Model: %@, %@": "Modell: %@, %@",
        "Model: %@": "Modell: %@",
        "Change model": "Modell ändern",
        "Add a model": "Modell hinzufügen",
        "Lusko settings, AI Models": "Lusko-Einstellungen, KI-Modelle",
        "Opens %@": "Öffnet %@",
        "Models, keys and who may send to them are set in %@.": "Modelle, Schlüssel und wer an sie senden darf, werden in %@ eingestellt.",

        // Flash: the words (LuskoFlashStrings)
        "Write a disk image to a USB stick or SD card. Asks for your administrator password each time; nothing stays running afterwards.":
            "Schreibt ein Festplattenabbild auf einen USB-Stick oder eine SD-Karte. Fragt jedes Mal nach deinem Administratorpasswort; danach läuft nichts weiter.",
        "Image": "Abbild",
        "Drive": "Laufwerk",
        "Confirm": "Bestätigen",
        "Write": "Schreiben",
        "Choose image…": "Abbild wählen…",
        "Drop an image here, or choose one": "Abbild hierher ziehen, oder eins wählen",
        "Supported: .img  .iso  .bin  .raw  .dd  .gz  .bz2  .xz  .zip  .dmg  .7z  .tar.*  .rar":
            "Unterstützt:\n.i\u{2060}m\u{2060}g  .i\u{2060}s\u{2060}o  .b\u{2060}i\u{2060}n  .r\u{2060}a\u{2060}w  .d\u{2060}d  .g\u{2060}z  .b\u{2060}z\u{2060}2  .x\u{2060}z  .z\u{2060}i\u{2060}p  .d\u{2060}m\u{2060}g  .7\u{2060}z  .t\u{2060}a\u{2060}r\u{2060}.\u{2060}*  .r\u{2060}a\u{2060}r",
        "Reading the image": "Abbild wird gelesen",
        "Checking the whole image before anything is erased, so a damaged file is found now.":
            "Das ganze Abbild wird geprüft, bevor etwas gelöscht wird, damit eine beschädigte Datei jetzt auffällt.",
        "Change image": "Abbild ändern",
        "Choose a drive": "Laufwerk wählen",
        "No drive found. Plug in a USB stick or insert an SD card.": "Kein Laufwerk gefunden. Steck einen USB-Stick ein oder leg eine SD-Karte ein.",
        "Refresh": "Aktualisieren",
        "Flash!": "Flashen!",
        "Cancel": "Abbrechen",
        "Flash another": "Weiteres flashen",
        "Start over": "Neu anfangen",
        "Validate after writing": "Nach dem Schreiben prüfen",
        "Skip validation": "Prüfung überspringen",
        "Reads the drive back and compares it with the image. A drive's own cache can still answer; unplug and re-insert to be certain.":
            "Liest das Laufwerk zurück und vergleicht es mit dem Abbild. Der eigene Cache eines Laufwerks kann noch antworten; zur Sicherheit abziehen und wieder einstecken.",
        "Erase this drive?": "Dieses Laufwerk löschen?",
        "Erase and write": "Löschen und schreiben",
        "Mounted volumes that will be unmounted": "Eingehängte Datenträger, die ausgehängt werden",
        "You will be asked for your administrator password next.": "Als Nächstes wirst du nach deinem Administratorpasswort gefragt.",
        "Decompressing": "Wird entpackt",
        "Flashing": "Wird geschrieben",
        "Validating": "Wird geprüft",
        "Finishing": "Wird abgeschlossen",
        "Waiting for your administrator password…": "Warten auf dein Administratorpasswort…",
        "Preparing the drive…": "Laufwerk wird vorbereitet…",
        "Flash complete": "Flashen abgeschlossen",
        "The drive was written and ejected. You can unplug it now.": "Das Laufwerk wurde beschrieben und ausgeworfen. Du kannst es jetzt abziehen.",
        "The drive was written and ejected without validation. You can unplug it now.":
            "Das Laufwerk wurde beschrieben und ohne Prüfung ausgeworfen. Du kannst es jetzt abziehen.",
        "Flash complete, but the drive did not eject": "Flashen abgeschlossen, aber das Laufwerk ließ sich nicht auswerfen",
        "The image was written and validated. Eject the drive in Finder before you unplug it.":
            "Das Abbild wurde geschrieben und geprüft. Wirf das Laufwerk im Finder aus, bevor du es abziehst.",
        "Flash failed": "Flashen fehlgeschlagen",
        "Flash cancelled": "Flashen abgebrochen",
        "Not authorised": "Nicht autorisiert",
        "The administrator password was not provided. Nothing was written.": "Das Administratorpasswort wurde nicht eingegeben. Nichts wurde geschrieben.",
        "Nothing was written to the drive.": "Auf das Laufwerk wurde nichts geschrieben.",
        "The drive may be partly written and will not work until it is flashed again.":
            "Das Laufwerk ist womöglich teilweise beschrieben und funktioniert erst wieder, wenn es erneut geflasht wird.",
        "Growing the partition": "Partition wird vergrößert",
        "Checking the filesystem": "Dateisystem wird geprüft",
        "Growing the filesystem": "Dateisystem wird vergrößert",
        "Checking the grown filesystem": "Vergrößertes Dateisystem wird geprüft",
        "Grow the Linux partition to fill the drive": "Linux-Partition auf die volle Größe des Laufwerks vergrößern",
        "After the image is written and validated, the last ext partition and its filesystem are grown to the end of the drive.":
            "Nachdem das Abbild geschrieben und geprüft ist, wird die letzte ext-Partition mit ihrem Dateisystem bis zum Ende des Laufwerks vergrößert.",
        "On a Raspberry Pi the partition can still be grown on first boot (raspi-config, Advanced Options, Expand Filesystem).":
            "Auf einem Raspberry Pi lässt sich die Partition beim ersten Start noch vergrößern (raspi-config, Erweiterte Optionen, Dateisystem erweitern).",
        "the filesystem tools are not installed in this copy of Lusko": "die Dateisystem-Werkzeuge sind in dieser Lusko-Version nicht installiert",
        "growing the partition needs the write to be validated": "zum Vergrößern der Partition muss das Schreiben geprüft werden",
        "the drive is not larger than the image": "das Laufwerk ist nicht größer als das Abbild",
        "Flash complete, but the partition was not grown": "Flashen abgeschlossen, aber die Partition wurde nicht vergrößert",
        "The drive being copied is in use and could not be unmounted. Close anything using it and try again.":
            "Das Laufwerk, das kopiert wird, ist in Benutzung und ließ sich nicht aushängen. Schließe alles, was es benutzt, und versuche es erneut.",
        "Every drive was written and validated, and ejected. You can unplug them now.":
            "Jedes Laufwerk wurde geschrieben, geprüft und ausgeworfen. Du kannst sie jetzt abziehen.",
        "At most 8 drives can be written at once.": "Höchstens 8 Laufwerke können gleichzeitig geschrieben werden.",
        "Choose the drive to copy": "Laufwerk zum Kopieren wählen",
        "The whole drive is copied, byte for byte, onto each drive you choose next. The drive being copied is not changed.":
            "Das ganze Laufwerk wird Byte für Byte auf jedes Laufwerk kopiert, das du als Nächstes wählst. Das kopierte Laufwerk bleibt unverändert.",
        "The backup file is damaged": "Die Sicherungsdatei ist beschädigt",
        "A drive is being written": "Ein Laufwerk wird gerade geschrieben",
        "Quitting now leaves the drive partially written.": "Beenden lässt das Laufwerk nur teilweise geschrieben zurück.",
        "Keep Flashing": "Weiter flashen",
        "Quit Anyway": "Trotzdem beenden",
        "Options": "Optionen",
        "Trim unused space in ext partitions": "Ungenutzten Platz in ext-Partitionen entfernen",
        "Not offered: every byte of the image is written. To keep images small, back up with Shrink Linux partitions on.":
            "Nicht angeboten: Jedes Byte des Abbilds wird geschrieben. Für kleine Abbilder sichere mit eingeschaltetem Verkleinern der Linux-Partitionen.",
        "Decompress the image first": "Abbild zuerst entpacken",
        "Unpacks compressed images to a temporary file before writing, so the write is not slowed by decoding. Needs free disk space.":
            "Entpackt komprimierte Abbilder vor dem Schreiben in eine temporäre Datei, damit das Schreiben nicht durchs Dekodieren gebremst wird. Braucht freien Speicherplatz.",
        "Desktop notification when finished": "Mitteilung, wenn fertig",
        "Posts a notification when a flash succeeds or fails.": "Zeigt eine Mitteilung, wenn ein Flashen gelingt oder fehlschlägt.",
        "Allow unencrypted downloads": "Unverschlüsselte Downloads erlauben",
        "Lets Flash from a URL use plain http:// addresses, never with a username or password. Anyone on the network could change the image on the way.":
            "Erlaubt Flash von einer URL, einfache http://-Adressen zu nutzen, niemals mit Benutzername oder Passwort. Jeder im Netzwerk könnte das Abbild unterwegs verändern.",
        "Free space left after shrinking": "Nach dem Verkleinern freier Platz",
        "Room kept inside a shrunk Linux partition so the system can still start and write its logs.":
            "Platz, der in einer verkleinerten Linux-Partition frei bleibt, damit das System noch starten und seine Protokolle schreiben kann.",
        "Keep the unshrunk image": "Unverkleinertes Abbild behalten",
        "Leaves the full-size .raw.img beside a shrunk backup as well. Needs as much space as the drive.":
            "Lässt das vollständige .raw.img zusätzlich neben einer verkleinerten Sicherung liegen. Braucht so viel Platz wie das Laufwerk.",
        "Flash from a URL": "Flash von einer URL",
        "Download an image over HTTPS": "Abbild über HTTPS herunterladen",
        "Clone a drive": "Laufwerk klonen",
        "Copy one drive onto others": "Ein Laufwerk auf andere kopieren",
        "Download": "Herunterladen",
        "Downloading the image": "Abbild wird heruntergeladen",
        "Drop a backup here, or choose one": "Sicherung hierher ziehen, oder eine wählen",
        "Choose backup…": "Sicherung wählen…",
        "Backups made by Lusko, and .img  .zip  .gz  .xz  .bz2  .lz  .7z  .tar.*  .rar":
            "Von Lusko erstellte Sicherungen sowie\n.i\u{2060}m\u{2060}g  .z\u{2060}i\u{2060}p  .g\u{2060}z  .x\u{2060}z  .b\u{2060}z\u{2060}2  .l\u{2060}z  .7\u{2060}z  .t\u{2060}a\u{2060}r\u{2060}.\u{2060}*  .r\u{2060}a\u{2060}r",
        "Reading the backup": "Sicherung wird gelesen",
        "Checking it against its checksum file before anything is erased.":
            "Sie wird gegen ihre Prüfsummendatei geprüft, bevor etwas gelöscht wird.",
        "This build does not include Flash": "Diese Version enthält Flash nicht",
        "Flash unavailable: helper missing or out of date": "Flash nicht verfügbar: Helfer fehlt oder ist veraltet",
        "Copy to Applications and Reopen": "In „Programme“ kopieren und neu öffnen",
        "Copying Lusko to Applications…": "Lusko wird nach „Programme“ kopiert …",
        "There is already a Lusko in Applications. Quit this one and open that one.":
            "In „Programme“ liegt bereits ein Lusko. Beende dieses und öffne das dort.",
        "Lusko could not copy itself to Applications. Drag it there in Finder, then open that copy.":
            "Lusko konnte sich nicht nach „Programme“ kopieren. Ziehe es im Finder dorthin und öffne dann die Kopie.",
        "Flash only runs from an app in /Applications, where an administrator controls who can change it.":
            "Flash läuft nur aus einer App in /Applications, wo ein Administrator festlegt, wer sie ändern kann.",
        "A flash is already running.": "Ein Flashen läuft bereits.",

        // Flash: the window and its Disks page
        "Drive to copy": "Laufwerk zum Kopieren",
        "Change": "Ändern",
        "Backup": "Sicherung",
        "This backup cannot be used": "Diese Sicherung kann nicht verwendet werden",
        "The download did not work": "Der Download hat nicht funktioniert",
        "This image cannot be used": "Dieses Abbild kann nicht verwendet werden",
        "Flash read the whole image before offering a drive.": "Flash hat das ganze Abbild gelesen, bevor ein Laufwerk angeboten wurde.",
        "Read, not changed": "Gelesen, nicht verändert",
        "Choose the drive to copy first. Then the drives it can be copied onto appear here.":
            "Wähle zuerst das Laufwerk zum Kopieren. Dann erscheinen hier die Laufwerke, auf die es kopiert werden kann.",
        "a backup": "eine Sicherung",
        "an image": "ein Abbild",
        "No drives offered": "Keine Laufwerke angeboten",
        "Your Mac’s own disks are never listed. Choose up to 8.": "Die eigenen Datenträger deines Macs werden nie aufgelistet. Wähle bis zu 8.",
        "Copy": "Kopieren",
        "Restore": "Wiederherstellen",
        "Everything on it is replaced.": "Alles darauf wird ersetzt.",
        "Everything on each one is replaced.": "Alles auf jedem wird ersetzt.",
        "Choose a drive. Flash then shows exactly what it will write, and where.": "Wähle ein Laufwerk. Flash zeigt dann genau, was und wo geschrieben wird.",
        "Nothing to write yet.": "Noch nichts zu schreiben.",
        "Show the Flash log": "Flash-Protokoll anzeigen",
        "Flash log": "Flash-Protokoll",
        "Finish or cancel the current job to switch.": "Beende oder breche den laufenden Vorgang ab, um zu wechseln.",
        "Cancelling…": "Wird abgebrochen…",
        "Speed": "Geschwindigkeit",
        "Time left": "Verbleibend",
        "Then": "Danach",
        "Write speed, last minute": "Schreibgeschwindigkeit, letzte Minute",
        "Write speed over the last minute": "Schreibgeschwindigkeit der letzten Minute",
        "Will be erased": "Wird gelöscht",
        "Validated": "Geprüft",
        "Written": "Geschrieben",
        "Not grown": "Nicht vergrößert",
        "Failed": "Fehlgeschlagen",
        "No result": "Kein Ergebnis",
        "None": "Keine",
        "Mode": "Modus",
        "Address": "Adresse",
        "Username": "Benutzername",
        "Password": "Passwort",
        "Optional": "Optional",
        "Choose a file instead": "Stattdessen eine Datei wählen",
        "Checksum OK": "Prüfsumme OK",
        "No checksum file": "Keine Prüfsummendatei",
        "Shrunk": "Verkleinert",
        "Choose drives": "Laufwerke wählen",
        "Choose one or more, up to 8. Each one is erased.": "Wähle eins oder mehr, bis zu 8. Jedes wird gelöscht.",
        "Cancel is not available while the filesystem is resized: stopping it half way would damage the drive. It takes a minute or two.":
            "Abbrechen ist nicht möglich, während das Dateisystem vergrößert wird: Ein Abbruch auf halber Strecke würde das Laufwerk beschädigen. Es dauert ein oder zwei Minuten.",
        "Validate": "Prüfen",
        "Grow": "Vergrößern",
        "Eject": "Auswerfen",
        "Done": "Fertig",
        "Starting": "Startet",
        "Waits for the write": "Wartet auf das Schreiben",
        "Waits for the check": "Wartet auf die Prüfung",
        "Not started yet": "Noch nicht gestartet",
        "Keep the drive plugged in. Flash tells you when it is safe to remove.": "Lass das Laufwerk eingesteckt. Flash sagt dir, wann es sicher abgezogen werden kann.",
        "Nothing on it is mounted. Everything on it is erased.": "Nichts darauf ist eingehängt. Alles darauf wird gelöscht.",
        "Validate, grow, eject": "Prüfen, vergrößern, auswerfen",
        "Validate, then eject": "Prüfen, dann auswerfen",
        "Eject when done": "Nach dem Fertigstellen auswerfen",
        "Reads every block back, then grows the partition": "Liest jeden Block zurück, dann wird die Partition vergrößert",
        "Reads every block back": "Liest jeden Block zurück",
        "Not read back": "Wird nicht zurückgelesen",
        "Only https:// addresses. The image is downloaded first, then checked like a file. A username and password are used for this download only and are never saved.":
            "Nur https://-Adressen. Das Abbild wird zuerst heruntergeladen und dann wie eine Datei geprüft. Benutzername und Passwort gelten nur für diesen Download und werden nie gespeichert.",
        "Plain http:// is allowed in Options, but never with a username or password. The image is downloaded first, then checked like a file.":
            "Einfaches http:// ist in den Optionen erlaubt, aber niemals mit Benutzername oder Passwort. Das Abbild wird zuerst heruntergeladen und dann wie eine Datei geprüft.",
        "Writing": "Schreiben",
        "Image tools": "Abbild-Werkzeuge",
        "Mount, unmount and eject without an administrator password. Internal disks are shown read-only.":
            "Einhängen, aushängen und auswerfen ohne Administratorpasswort. Interne Datenträger werden nur lesend angezeigt.",
        "No disks shown": "Keine Datenträger angezeigt",
        "Disks": "Datenträger",
        "Not mounted": "Nicht eingehängt",
        "Shrink an .img": "Ein .img verkleinern",
        "Makes a smaller copy with the last Linux partition shrunk to what it uses. The original file is not changed.":
            "Erstellt eine kleinere Kopie, in der die letzte Linux-Partition auf die benutzte Größe verkleinert ist. Die Originaldatei bleibt unverändert.",
        "Expand an .img": "Ein .img vergrößern",
        "Makes a larger copy with the last Linux partition grown to a size you choose. The original file is not changed.":
            "Erstellt eine größere Kopie, in der die letzte Linux-Partition auf eine Größe deiner Wahl vergrößert ist. Die Originaldatei bleibt unverändert.",
        "Shrink": "Verkleinern",
        "Expand": "Vergrößern",
        "No drive and no administrator password: it works on a copy of the file.":
            "Kein Laufwerk und kein Administratorpasswort: Es arbeitet mit einer Kopie der Datei.",
        "Close": "Schließen",
        "No image chosen": "Kein Abbild gewählt",
        "Choose…": "Wählen…",
        "New size": "Neue Größe",
        "Usually the size of the card it will go on.": "Meist die Größe der Karte, auf die es kommt.",
        "Save as": "Sichern als",
        "Change…": "Ändern…",
        "Only the last partition can shrink, and only ext2, ext3 or ext4. btrfs, XFS, encrypted and NOOBS layouts are refused with the reason.":
            "Nur die letzte Partition kann verkleinert werden, und nur ext2, ext3 oder ext4. btrfs-, XFS-, verschlüsselte und NOOBS-Layouts werden mit dem Grund abgelehnt.",
        "Shrink another": "Weiteres verkleinern",
        "Expand another": "Weiteres vergrößern",
        "Cancel deletes the unfinished copy. The original file is never changed.": "Abbrechen löscht die unfertige Kopie. Die Originaldatei wird nie verändert.",
        "Show in Finder": "Im Finder zeigen",

        // Flash: the mode tabs, the confirm sheet, the outcome and the Disks page's copy
        "Write image": "Abbild schreiben",
        "Back up": "Sichern",
        "Restore…": "Wiederherstellen…",
        "Copy…": "Kopieren…",
        "Restore another": "Weitere wiederherstellen",
        "Copy another": "Weiteres kopieren",
        "Source": "Quelle",
        "Drives": "Laufwerke",
        "Erase %d drives?": "%d Laufwerke löschen?",
        "these %d drives": "diese %d Laufwerke",
        "%d drives": "%d Laufwerke",
        "erase %d drives": "%d Laufwerke löschen",
        "%d of %d drives were written": "%d von %d Laufwerken wurden geschrieben",
        "Everything on %@ will be erased and replaced with a copy of %@. This cannot be undone.":
            "Alles auf %@ wird gelöscht und durch eine Kopie von %@ ersetzt. Das lässt sich nicht rückgängig machen.",
        "the source drive": "dem Quelllaufwerk",
        "Everything on %@ will be erased and replaced with the backup %@. This cannot be undone.":
            "Alles auf %@ wird gelöscht und durch die Sicherung %@ ersetzt. Das lässt sich nicht rückgängig machen.",
        "Everything on %@ will be erased and replaced with %@. This cannot be undone.":
            "Alles auf %@ wird gelöscht und durch %@ ersetzt. Das lässt sich nicht rückgängig machen.",
        "The backup was written and validated, and its Linux partition now fills the drive. The drive was ejected; you can unplug it now.":
            "Die Sicherung wurde geschrieben und geprüft, und ihre Linux-Partition füllt jetzt das Laufwerk. Das Laufwerk wurde ausgeworfen; du kannst es jetzt abziehen.",
        "From %@": "Von %@",
        "From a %@ drive": "Von einem Laufwerk mit %@",
        "Holds %@ today.": "Enthält heute %@.",
        "Holds %@ and %@ today.": "Enthält heute %@ und %@.",
        "Holds %@ and %d other volumes today.": "Enthält heute %@ und %d weitere Datenträger.",
        "Copy %@ onto": "%@ kopieren auf",
        "Restore %@ onto": "%@ wiederherstellen auf",
        "%@ onto": "%@ auf",
        "Keep %@ plugged in. Flash tells you when it is safe to remove.":
            "Lass %@ eingesteckt. Flash sagt dir, wann es sicher abgezogen werden kann.",
        "Keep all %d drives plugged in. Flash tells you when they are safe to remove.":
            "Lass alle %d Laufwerke eingesteckt. Flash sagt dir, wann sie sicher abgezogen werden können.",
        "1 chosen": "1 gewählt",
        "%d chosen": "%d gewählt",
        "Drives · %d chosen": "Laufwerke · %d gewählt",
        "Type %@ to confirm.": "Gib %@ ein, um zu bestätigen.",
        "Type ": "Gib ",
        " to confirm.": " ein, um zu bestätigen.",
        "%@ read": "%@ gelesen",
        "Choose %@ first. Then the drives you can write to appear here.":
            "Wähle zuerst %@. Dann erscheinen hier die Laufwerke, auf die du schreiben kannst.",
        "%d volumes mounted": "%d Datenträger eingehängt",
        "1 volume mounted": "1 Datenträger eingehängt",
        "Copying %@": "Wird kopiert: %@",
        "Change backup": "Sicherung ändern",
        "SD card": "SD-Karte",
        "Unencrypted http:// downloads are off. Use an https:// address, or turn on \"Allow unencrypted downloads\".":
            "Unverschlüsselte http://-Downloads sind aus. Verwende eine https://-Adresse oder schalte „Unverschlüsselte Downloads erlauben“ ein.",
        "A username and password are never sent over unencrypted http://. Use an https:// address.":
            "Benutzername und Passwort werden nie über unverschlüsseltes http:// gesendet. Verwende eine https://-Adresse.",
        "Everything after # in an address is never sent to the server, so it was removed.":
            "Alles nach # in einer Adresse wird nie an den Server gesendet, deshalb wurde es entfernt.",
        "On": "Ein",
        "Off": "Aus",
        // Web Portal (LuskoWebStrings, its settings page)
        "Web Portal": "Webportal",
        "Websites one click away in the menu bar, each in its own panel with its own sign-in.":
            "Websites einen Klick entfernt in der Menüleiste, jede in ihrem eigenen Panel mit eigener Anmeldung.",
        "Sites": "Websites",
        "No sites yet. Add one below.": "Noch keine Websites. Füge unten eine hinzu.",
        "is open.": "ist geöffnet.",
        "are open.": "sind geöffnet.",
        " and ": " und ",
        "What’s new in Lusko": "Neu in Lusko",
        "What’s New": "Neuigkeiten",
        "New features": "Neue Funktionen",
        "Bug fixes": "Fehlerbehebungen",
        "INSTALLED": "INSTALLIERT",
        "See all releases": "Alle Versionen ansehen",
        "Show what’s new after updating": "Nach Updates Neuigkeiten anzeigen",
        "Opens once, the first time a new build starts, and covers every build since the last one you saw.": "Öffnet sich einmal beim ersten Start eines neuen Builds und umfasst alle Builds seit dem zuletzt gesehenen.",
        "No Lusko releases are listed yet.": "Noch sind keine Lusko-Versionen aufgeführt.",
        "Vorssaint’s notes": "Hinweise von Vorssaint",
        "Lusko is built on Vorssaint %@, which keeps its own release notes.": "Lusko baut auf Vorssaint %@ auf, das eigene Versionshinweise führt.",
        "You are running %@.": "Du verwendest %@.",
        "%@ %@, build %@": "%@ %@, Build %@",
        "1 new feature": "1 neue Funktion",
        "%@ new features": "%@ neue Funktionen",
        "1 bug fix": "1 Fehlerbehebung",
        "%@ bug fixes": "%@ Fehlerbehebungen",
        "%@ builds, %@ to %@": "%@ Builds, %@ bis %@",
        "%@ builds": "%@ Builds",
        "1 file is still waiting": "1 Datei wartet noch",
        "%@ files are still waiting": "%@ Dateien warten noch",
        "Nothing to approve yet": "Noch nichts freizugeben",
        "%@ described.": "%@ beschrieben.",
        "%@ listed.": "%@ aufgelistet.",
        "%@ described across %@ watched folder.": "%@ in %@ überwachten Ordner beschrieben.",
        "%@ described across %@ watched folders.": "%@ in %@ überwachten Ordnern beschrieben.",
        "%@ listed across %@ watched folder.": "%@ in %@ überwachten Ordner aufgelistet.",
        "%@ listed across %@ watched folders.": "%@ in %@ überwachten Ordnern aufgelistet.",
        "Open": "Öffnen",
        "Edit": "Bearbeiten",
        "Remove site": "Website entfernen",
        "Undo": "Rückgängig",
        "Changes save as you make them.": "Änderungen werden sofort gespeichert.",
        "Menu bar icon": "Symbol in der Menüleiste",
        "In Lusko menu": "Im Lusko-Menü",
        "Not in the menu bar": "Nicht in der Menüleiste",
        "CAN'T LOAD": "LADEN NICHT MÖGLICH",
        "Name": "Name",
        "Icon": "Symbol",
        "Menu bar": "Menüleiste",
        "When closed": "Beim Schließen",
        "Other sites": "Andere Websites",
        "Site's logo": "Logo der Website",
        "Letter": "Buchstabe",
        "Config symbol": "Konfigurationssymbol",
        "This site hasn't given Lusko a logo yet, so it shows a letter.":
            "Diese Website hat Lusko noch kein Logo gegeben, deshalb zeigt sie einen Buchstaben.",
        "Own icon": "Eigenes Symbol",
        "Open it with Open on this page.": "Öffne sie mit „Öffnen“ auf dieser Seite.",
        "Keep loaded": "Geladen halten",
        "Unload after 90 s": "Nach 90 s entladen",
        "Unload right away": "Sofort entladen",
        "A loaded site keeps its own WebKit process, usually 80 to 250 MB, and opens instantly.":
            "Eine geladene Website behält ihren eigenen WebKit-Prozess, meist 80 bis 250 MB, und öffnet sich sofort.",
        "Open in my browser": "Im eigenen Browser öffnen",
        "Open in its panel": "In ihrem Panel öffnen",
        "Ask each time": "Jedes Mal fragen",
        "Sign-in pages always stay in the site's panel, so it keeps its own login.":
            "Anmeldeseiten bleiben immer im Panel der Website, damit sie ihre eigene Anmeldung behält.",
        "Size": "Größe",
        "Compact": "Kompakt",
        "Medium": "Mittel",
        "Large": "Groß",
        "Wide": "Breit",
        "On a smaller screen the panel shrinks to fit.": "Auf einem kleineren Bildschirm wird das Panel passend verkleinert.",
        "Pin": "Anheften",
        "Keep on top": "Im Vordergrund halten",
        "Stop keeping on top": "Nicht mehr im Vordergrund halten",
        "The panel stays above other windows and doesn't close when you click away. The pin on the panel does the same.":
            "Das Panel bleibt über anderen Fenstern und schließt sich nicht, wenn du woanders hinklickst. Die Nadel im Panel macht dasselbe.",
        "Lusko opens web addresses only.": "Lusko öffnet nur Webadressen.",
        "Show config file": "Konfigurationsdatei zeigen",
        "Add a site": "Website hinzufügen",
        "Address, like abc.com": "Adresse, z. B. abc.com",
        "Name (optional)": "Name (optional)",
        "Add site": "Website hinzufügen",
        "Add anyway": "Trotzdem hinzufügen",
        "It gets its own panel, its own saved sign-in and an icon in the menu bar.":
            "Sie bekommt ein eigenes Panel, eine eigene gespeicherte Anmeldung und ein Symbol in der Menüleiste.",
        "Advanced": "Erweitert",
        "Web Inspector": "Web-Inspektor",
        "Right-click a page and choose Inspect Element.": "Klicke mit der rechten Maustaste auf eine Seite und wähle „Element untersuchen“.",
        "Unused storage": "Ungenutzter Speicher",
        "Removes sign-ins left behind by sites you removed.": "Entfernt Anmeldungen, die von entfernten Websites übrig geblieben sind.",
        "Clean up": "Aufräumen",
        "Config file": "Konfigurationsdatei",
        "Every site is also saved in Lusko's config file, with a few rare options.":
            "Jede Website wird auch in der Konfigurationsdatei von Lusko gespeichert, mit ein paar seltenen Optionen.",
        "Retry": "Erneut versuchen",
        "Copy Details": "Details kopieren",
        "Open in Browser": "Im Browser öffnen",
        "Stay Here": "Hier bleiben",
        "Switching to %@…": "Wechsel zu %@…",
        "Building a fresh session for this environment. Nothing is shared between environments, which is the point.":
            "Es wird eine neue Sitzung für diese Umgebung aufgebaut. Nichts wird zwischen Umgebungen geteilt, und genau das ist der Sinn.",
        "This link opens outside %@": "Dieser Link öffnet sich außerhalb von %@",
        "TLS verification is switched off for %@. Traffic to this site is not verified.":
            "Die TLS-Prüfung ist für %@ ausgeschaltet. Der Datenverkehr zu dieser Website wird nicht geprüft.",
        "No address set": "Keine Adresse festgelegt",
        "This site has no address to load. Add one in Settings › Web Portal, or with a \"url\" in Lusko's config file.":
            "Diese Website hat keine Adresse zum Laden. Füge eine in den Einstellungen unter Webportal hinzu oder mit einem „url“ in der Konfigurationsdatei von Lusko.",
        "Open in a browser app window": "In einem Browserfenster öffnen",
        "Copy Address": "Adresse kopieren",
        "Reload Ignoring Cache": "Ohne Cache neu laden",
        "Open %@": "%@ öffnen",
        "Reload": "Neu laden",
        "Edit %@ in Settings…": "%@ in den Einstellungen bearbeiten…",
        "Closes its settings": "Schließt die Einstellungen",
        "Shows its settings": "Zeigt die Einstellungen",

        // The on-device model cards (Strike's model rows, LuskoWriterStrings)
        "Language model": "Sprachmodell",
        "Strike works without the model, using rules only. The model makes the fixes smarter. Downloading it is the only time Strike uses the network.":
            "Strike funktioniert auch ohne das Modell, nur mit Regeln. Das Modell macht die Korrekturen klüger. Das Herunterladen ist das einzige Mal, dass Strike das Netzwerk nutzt.",
        "%@ · %@ licence": "%@ · Lizenz %@",
        "Not downloaded": "Nicht heruntergeladen",
        "Partly downloaded (%d%%)": "Teilweise heruntergeladen (%d %%)",
        "Downloaded": "Heruntergeladen",
        "The model file is damaged. Remove it and download again.": "Die Modelldatei ist beschädigt. Entferne sie und lade sie erneut herunter.",
        "Downloading... %d%%": "Wird heruntergeladen … %d %%",
        "%@, downloaded": "%@, heruntergeladen",
        "%@, downloading %d%%": "%@, wird heruntergeladen, %d %%",
        "%@, partly downloaded (%d%%)": "%@, teilweise heruntergeladen (%d %%)",
        "%@, not downloaded": "%@, nicht heruntergeladen",
        "%@, damaged": "%@, beschädigt",
        "Default": "Standard",
        "Remove %@?": "%@ entfernen?",
        "Strike works without the model, using rules only.": "Strike funktioniert ohne das Modell, nur mit Regeln.",
        "Resume": "Fortsetzen",
        "Remove": "Entfernen",
        "Fast is the default. Best is slower and uses more memory and disk, and is better at rewording. Each model is downloaded once, on request.":
            "Schnell ist der Standard. Beste ist langsamer, braucht mehr Speicher und Platz auf der Platte und formuliert besser um. Jedes Modell wird einmal auf Wunsch heruntergeladen.",
        "%@ removed. Its panel closed and its icon left the menu bar.":
            "%@ entfernt. Sein Panel ist geschlossen und sein Symbol ist aus der Menüleiste verschwunden.",
        "Loaded": "Geladen",
        "Loaded, %@ MB": "Geladen, %@ MB",
        "Also set in the config file: %@.": "Außerdem in der Konfigurationsdatei eingestellt: %@.",
        "%@ didn't answer. Check the address, or add it anyway.": "%@ hat nicht geantwortet. Prüfe die Adresse oder füge sie trotzdem hinzu.",
        "Checking %@…": "Prüfe %@…",
        "%@ added. Its icon is in the menu bar.": "%@ hinzugefügt. Sein Symbol ist in der Menüleiste.",
        "%@, %@ unread": "%@, %@ ungelesen",
        // Flash: the Back up page
        "Choose the drive to back up": "Laufwerk zum Sichern wählen",
        "Every byte of the drive is read into an image file on this Mac. The drive itself is never changed, so a locked SD card works too.":
            "Jedes Byte des Laufwerks wird in eine Abbilddatei auf diesem Mac gelesen. Das Laufwerk selbst wird nie verändert, deshalb funktioniert auch eine gesperrte SD-Karte.",
        "Save in": "Speichern in",
        "Name of the backup": "Name der Sicherung",
        "Saved as": "Gespeichert als",
        "Deep": "Tief",
        "Full": "Voll",
        "Speech, minutes": "Gesprochenes, Minuten",
        "1 to 8.": "1 bis 8.",
        "Shrink Linux partitions": "Linux-Partitionen verkleinern",
        "Afterwards": "Danach",
        "Mount the drive again": "Laufwerk wieder einhängen",
        "Eject the drive": "Laufwerk auswerfen",
        "Leave it unmounted": "Ausgehängt lassen",
        "Checking the space…": "Speicherplatz wird geprüft…",
        "Back Up…": "Sichern…",
        "Back Up": "Sichern",
        "No folder chosen": "Kein Ordner gewählt",
        "The drive": "Das Laufwerk",
        "Restore this backup…": "Diese Sicherung wiederherstellen…",
        "Force unmount and retry": "Zwangsweise aushängen und erneut versuchen",
        "Back up without shrinking": "Ohne Verkleinern sichern",
        "Back up another": "Weitere sichern",
        "Back up %@?": "%@ sichern?",
        "this drive": "dieses Laufwerk",
        "Lusko reads the whole drive into %@. Nothing on the drive is changed.": "Lusko liest das ganze Laufwerk in %@. Auf dem Laufwerk wird nichts verändert.",
        "Unmounted while it is read": "Während des Lesens ausgehängt",
        "Disk image, uncompressed (.img)": "Abbild ohne Komprimierung (.img)",
        "Compressed image, xz (.img.xz)": "Komprimiertes Abbild, xz (.img.xz)",
        "Compressed image, gzip (.img.gz)": "Komprimiertes Abbild, gzip (.img.gz)",
        "Compressed image, bzip2 (.img.bz2)": "Komprimiertes Abbild, bzip2 (.img.bz2)",
        "Compressed image, lzip (.img.lz)": "Komprimiertes Abbild, lzip (.img.lz)",
        "Zip archive (.zip)": "ZIP-Archiv (.zip)",
        "7-Zip archive (.7z)": "7-Zip-Archiv (.7z)",
        "Unsupported protocol %@:// \u{2014} use an https:// address.":
            "Nicht unterstütztes Protokoll %@:// \u{2014} verwende eine https://-Adresse.",
    ]
}
