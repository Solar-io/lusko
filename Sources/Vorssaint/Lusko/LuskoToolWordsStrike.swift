// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// German for Strike's own pages: the overview, behavior, apps, dictionary,
// rewriting, appearance, language model and rules pages, the panel section,
// the Today record and the bubbles (LuskoWriterStrings and the words next to
// it). Merged into `LuskoToolWords.german`, so a view still writes its English
// once and `LuskoToolWords.text` gives the German when the app speaks German.
//
// Strike is the one name that stays; it is a product word. What Strike reads
// and corrects is English, so the demo sentence on the appearance page and
// the examples in a few lines stay English. The prompts sent to the model are
// never translated: this table is for what a person reads.
// TEST-LINKED.

import Foundation

extension LuskoToolWords {
    static let strikeGerman: [String: String] = [
        // Rewrite profiles, by their shipped names
        "Improve": "Verbessern",
        "Spelling only": "Nur Rechtschreibung",
        "Spelling and Grammar": "Rechtschreibung und Grammatik",
        "Professional": "Professionell",
        "Friendly": "Freundlich",
        "Concise": "Knapp",
        "Plain": "Einfach",
        "Custom": "Eigenes",

        // Checks on the model's answer (LuskoWriterRules, LuskoWriterRulesTrial)
        "Commas and apostrophes": "Kommas und Apostrophe",
        "Deleted words": "Gelöschte Wörter",
        "Added words": "Hinzugefügte Wörter",
        "Links, code and quotes": "Links, Code und Zitate",
        "Numbers": "Zahlen",
        "Rewritten sentences": "Umformulierte Sätze",
        "Drops a fix that only moves a comma, semicolon or colon, or only removes an apostrophe.":
            "Verwirft eine Korrektur, die nur ein Komma, Semikolon oder einen Doppelpunkt verschiebt oder nur einen Apostroph entfernt.",
        "Drops a fix that deletes a word, unless the word was doubled or two words were joined.":
            "Verwirft eine Korrektur, die ein Wort löscht, außer das Wort war doppelt oder zwei Wörter waren zusammengeschrieben.",
        "Drops a fix that adds words that are not a plain spelling or grammar fix.":
            "Verwirft eine Korrektur, die Wörter hinzufügt, die keine einfache Rechtschreib- oder Grammatikkorrektur sind.",
        "Drops a fix that changes a link, @mention, #tag, code, quoted text or file path.":
            "Verwirft eine Korrektur, die einen Link, eine @Erwähnung, einen #Tag, Code, zitierten Text oder einen Dateipfad ändert.",
        "Drops a fix that adds, removes or changes a number.": "Verwirft eine Korrektur, die eine Zahl hinzufügt, entfernt oder ändert.",
        "Ignores the whole answer when it is far longer or shorter than the sentence, or keeps too few of its words.":
            "Ignoriert die ganze Antwort, wenn sie viel länger oder kürzer als der Satz ist oder zu wenige seiner Wörter behält.",
        "all %d checks": "alle %d Prüfungen",
        "no checks": "keine Prüfungen",
        "%d of %d checks": "%d von %d Prüfungen",
        "your own prompt": "deinen eigenen Prompt",
        "the shipped prompt": "den mitgelieferten Prompt",
        " Fixes up to %d %% of a sentence apply by themselves.": " Korrekturen bis zu %d %% eines Satzes werden von selbst angewendet.",
        "Strike is using %@ and %@.": "Strike verwendet %@ und %@.",
        "adds \u{201C}%@\u{201D}": "fügt \u{201E}%@\u{201C} hinzu",
        "deletes \u{201C}%@\u{201D}": "löscht \u{201E}%@\u{201C}",
        "The answer was far longer or shorter than the sentence, or kept too few of its words.":
            "Die Antwort war viel länger oder kürzer als der Satz oder behielt zu wenige seiner Wörter.",
        "The answer changed a link, code or quoted text in a way Strike could not separate from the rest.":
            "Die Antwort hat einen Link, Code oder zitierten Text so geändert, dass Strike es nicht vom Rest trennen konnte.",
        "The answer repeated the text before the sentence. This safety check is always on.":
            "Die Antwort hat den Text vor dem Satz wiederholt. Diese Sicherheitsprüfung ist immer an.",
        "The answer read like a reply, not a corrected sentence. This safety check is always on.":
            "Die Antwort las sich wie eine Erwiderung, nicht wie ein korrigierter Satz. Diese Sicherheitsprüfung ist immer an.",
        "Strike could not line the answer up with the sentence. This safety check is always on.":
            "Strike konnte die Antwort nicht mit dem Satz abgleichen. Diese Sicherheitsprüfung ist immer an.",
        "A developer check refused the answer.": "Eine Entwicklerprüfung hat die Antwort abgelehnt.",
        "\u{201C}%@\u{201D} to \u{201C}%@\u{201D}": "\u{201E}%@\u{201C} zu \u{201E}%@\u{201C}",
        "removed \u{201C}%@\u{201D}": "\u{201E}%@\u{201C} entfernt",
        "added \u{201C}%@\u{201D}": "\u{201E}%@\u{201C} hinzugefügt",

        // Master switch, modes and sentence end
        "Fixes the end of your sentences and obvious spelling mistakes as you type, in any app, on this Mac. The language model runs on-device by default; nothing goes over the network except a model download you start, or a server you choose and agree to in AI Models.":
            "Korrigiert beim Tippen Satzenden und offensichtliche Rechtschreibfehler, in jeder App, auf diesem Mac. Das Sprachmodell läuft standardmäßig auf dem Gerät; ins Netzwerk geht nur ein Modell-Download, den du startest, oder ein Server, den du in KI-Modelle wählst und dem du zustimmst.",
        "Turn Strike on": "Strike einschalten",
        "Strike needs the Accessibility permission to see keys and fix text. Password fields are never touched.":
            "Strike braucht die Berechtigung für Bedienungshilfen, um Tasten zu sehen und Text zu korrigieren. Passwortfelder werden nie angerührt.",
        "How Strike behaves": "Wie sich Strike verhält",
        "Default for apps not listed in Apps": "Standard für Apps, die unter Apps nicht aufgeführt sind",
        "Automatic fixes a sentence after a pause (see Pause length) and when you finish it.":
            "Automatisch korrigiert einen Satz nach einer Pause (siehe Pausenlänge) und wenn du ihn beendest.",
        "Sentence-end fixes a sentence's final mark and spelling only when you finish it.":
            "Satzende korrigiert das Satzzeichen am Ende und die Rechtschreibung eines Satzes nur, wenn du ihn beendest.",
        "Manual only acts when you press the shortcut.": "Manuell wird nur aktiv, wenn du das Kürzel drückst.",
        "Off leaves the app alone.": "Aus lässt die App in Ruhe.",
        "Automatic": "Automatisch",
        "Sentence-end": "Satzende",
        "Manual": "Manuell",
        "Manual (auto)": "Manuell (automatisch)",
        "Ending only": "Nur Satzende",
        "Before sending with Return": "Vor dem Senden mit Return",
        "When Strike fixes a message": "Wenn Strike eine Nachricht korrigiert",
        "Always ask": "Immer fragen",
        "Ask when words change": "Fragen, wenn sich Wörter ändern",
        "Never ask": "Nie fragen",
        "Asking means Strike applies the fix and waits for a second Return before the message is sent, so a wrong guess is never sent.":
            "Fragen heißt: Strike wendet die Korrektur an und wartet auf ein zweites Return, bevor die Nachricht gesendet wird. So wird eine falsche Vermutung nie gesendet.",
        "Triggers": "Auslöser",
        "Fix a sentence when I type its end mark and a space": "Einen Satz korrigieren, wenn ich sein Satzzeichen und ein Leerzeichen tippe",
        "Looks at the sentence you just finished, for example turns \"is it done. \" into \"is it done? \".":
            "Prüft den Satz, den du gerade beendet hast, und macht zum Beispiel aus \"is it done. \" ein \"is it done? \".",
        "Pause length": "Pausenlänge",
        "Fix while you keep typing": "Korrigieren, während du weitertippst",
        "Fixes a finished sentence even when you have started the next one. Your keys wait a moment for the fix, then go on. Off: Strike waits for a pause in your typing.":
            "Korrigiert einen fertigen Satz auch dann, wenn du schon den nächsten begonnen hast. Deine Tasten warten kurz auf die Korrektur und gehen dann weiter. Aus: Strike wartet auf eine Pause beim Tippen.",
        "Automatic only. After this long without typing, Strike fixes the sentence you are on, even if it is not finished. Sentence-end ignores this and acts only when you finish a sentence (its end mark and a space, or Return).":
            "Nur bei Automatisch. Nach so langer Zeit ohne Tippen korrigiert Strike den Satz, an dem du bist, auch wenn er nicht fertig ist. Satzende ignoriert das und wird nur aktiv, wenn du einen Satz beendest (Satzzeichen und Leerzeichen oder Return).",
        "Manual shortcut": "Manuelles Kürzel",
        "Fixes the selected text, or the whole field when nothing is selected.": "Korrigiert den markierten Text oder das ganze Feld, wenn nichts markiert ist.",
        "Reset": "Zurücksetzen",
        "Shortcuts": "Kürzel",
        "Action": "Aktion",
        "Trigger": "Auslöser",
        "Keys": "Tasten",
        "Record": "Aufnehmen",
        "Spelling": "Rechtschreibung",
        "Dialect": "Dialekt",
        "English (US)": "Englisch (US)",
        "English (UK)": "Englisch (UK)",
        "Show Strike bubble": "Strike-Sprechblase zeigen",
        "A small speech bubble over the line Strike is working on: Fixed, Working, Nothing to fix and rewrite offers. A problem that needs you still shows.":
            "Eine kleine Sprechblase über der Zeile, an der Strike arbeitet: Korrigiert, Arbeitet, Nichts zu korrigieren und Umformulierungsvorschläge. Ein Problem, bei dem du gebraucht wirst, erscheint trotzdem.",

        // Engine and model
        "Engine unavailable. Strike is using rules only.": "Engine nicht verfügbar. Strike verwendet nur Regeln.",
        "Waiting for the model.": "Warten auf das Modell.",
        "Not loaded. Strike loads the model when you start typing.": "Nicht geladen. Strike lädt das Modell, sobald du zu tippen beginnst.",
        "Engine: %@": "Engine: %@",
        "Model": "Modell",
        "Strike is using the on-device model meanwhile.": "Strike verwendet in der Zwischenzeit das Modell auf dem Gerät.",
        "Strike is using its spelling rules only meanwhile.": "Strike verwendet in der Zwischenzeit nur seine Rechtschreibregeln.",
        "No model is chosen for Strike in AI Models. Strike is using its spelling rules only.":
            "Für Strike ist in den KI-Modellen kein Modell gewählt. Strike verwendet nur seine Rechtschreibregeln.",
        "Checking with %@, chosen in AI Models.": "Geprüft wird mit %@, in den KI-Modellen gewählt.",
        "%@ is not answering. %@ Strike tries again shortly.": "%@ antwortet nicht. %@ Strike versucht es gleich noch einmal.",
        "Strike has not agreed to send what you type to %@. Agree in AI Models. %@":
            "Du hast noch nicht zugestimmt, dass Strike das, was du tippst, an %@ sendet. Stimme in den KI-Modellen zu. %@",
        "The model \"%@\" chosen for Strike is not in the list. %@": "Das für Strike gewählte Modell „%@“ steht nicht in der Liste. %@",
        "%@ cannot check typing in time. Choose another model in AI Models. %@":
            "%@ kann das Getippte nicht rechtzeitig prüfen. Wähle in den KI-Modellen ein anderes Modell. %@",
        "%@ needs its key in AI Models. %@": "%@ braucht seinen Schlüssel in den KI-Modellen. %@",
        "Strike's model was refused: %@ %@": "Das Modell von Strike wurde abgelehnt: %@ %@",

        // Apps
        "Each app gets its own mode. Password managers, terminals, code editors, remote screens and Strike's own windows are off by default.":
            "Jede App bekommt ihren eigenen Modus. Passwortmanager, Terminals, Code-Editoren, Bildschirmfreigaben und die eigenen Fenster von Strike sind standardmäßig aus.",
        "Add app": "App hinzufügen",
        "Restore defaults": "Standards wiederherstellen",
        "Restore the default app list?": "Die Standard-App-Liste wiederherstellen?",
        "Your own app rules are removed and the shipped ones come back.": "Deine eigenen App-Regeln werden entfernt, und die mitgelieferten kommen zurück.",
        "Always off": "Immer aus",
        "Password managers are always off. This cannot be changed.": "Passwortmanager sind immer aus. Das lässt sich nicht ändern.",
        "Yours": "Eigene",
        "Changed": "Geändert",
        "Shipped": "Mitgeliefert",
        "Default mode": "Standardmodus",
        "Access": "Zugriff",
        "Profile": "Profil",
        "Origin": "Herkunft",
        "Search": "Suchen",
        "No app matches that search.": "Keine App passt zu dieser Suche.",
        "1 app": "1 App",
        "%d apps": "%d Apps",
        "Exclude this app": "Diese App ausschließen",
        "Default profile": "Standardprofil",
        "Rewrite hotkey": "Tastenkürzel zum Umformulieren",
        "Turn Strike on or off": "Strike ein- oder ausschalten",
        "Accept a suggested rewrite": "Eine vorgeschlagene Umformulierung annehmen",
        "Double-tap window": "Zeitfenster fürs Doppeltippen",
        "Preview manual rewrites first": "Manuelle Umformulierungen zuerst ansehen",
        "Show the rewritten text and wait for Replace before it changes the field.":
            "Den umformulierten Text zeigen und auf Ersetzen warten, bevor das Feld geändert wird.",
        "A double tap needs Input Monitoring for Strike, the same permission its typing support uses. Without it, double taps do nothing.":
            "Ein Doppeltippen braucht die Eingabeüberwachung für Strike, dieselbe Berechtigung wie seine Tippunterstützung. Ohne sie passiert beim Doppeltippen nichts.",
        "Key combination": "Tastenkombination",
        "Double-tap Shift": "Umschalttaste doppelt tippen",
        "Double-tap Control": "Control-Taste doppelt tippen",
        "Double-tap Option": "Wahltaste doppelt tippen",
        "Double-tap Command": "Befehlstaste doppelt tippen",
        "Rewrite profiles": "Profile zum Umformulieren",
        "Saved as you type. Choosing another profile keeps this one.": "Wird beim Tippen gesichert. Ein anderes Profil zu wählen, behält dieses.",
        "How far it can go": "Wie weit es gehen darf",
        "Light": "Leicht",
        "Strong": "Stark",
        "Not saved: write an instruction. Your last one is kept until then.": "Nicht gesichert: Schreibe eine Anweisung. Deine letzte bleibt bis dahin erhalten.",
        "Not saved: keep it to %d characters. Your last one is kept until then.":
            "Nicht gesichert: Beschränke sie auf %d Zeichen. Deine letzte bleibt bis dahin erhalten.",
        "Not saved: remove the < and > signs. Your last one is kept until then.":
            "Nicht gesichert: Entferne die Zeichen < und >. Deine letzte bleibt bis dahin erhalten.",
        "Not saved. Your last instruction is kept.": "Nicht gesichert. Deine letzte Anweisung bleibt erhalten.",
        "Not saved: the file could not be written. Check free disk space, then edit again.":
            "Nicht gesichert: Die Datei konnte nicht geschrieben werden. Prüfe den freien Speicherplatz und bearbeite sie erneut.",
        "Apply rewrites without a key. Off by default: larger changes (a sentence or tone rewrite) ask first. Spelling and small grammar fixes stay automatic.":
            "Umformulierungen ohne Tastendruck anwenden. Standardmäßig aus: Größere Änderungen (ein umformulierter Satz oder Ton) fragen zuerst. Rechtschreibung und kleine Grammatikkorrekturen bleiben automatisch.",
        "Strike's rewrite is ready": "Die Umformulierung von Strike ist fertig",
        "Replace": "Ersetzen",
        "Chromium accessibility": "Chromium-Bedienungshilfen",
        "Turns on the browser's full accessibility mode while Strike is on, so Strike can see where a fixed word is and draw its line. Stays on until the app quits or you turn this off. Measured cost in Brave: typing latency unchanged, about 15-20 MB more memory.":
            "Schaltet den vollen Bedienungshilfen-Modus des Browsers ein, solange Strike an ist, damit Strike sehen kann, wo ein korrigiertes Wort steht, und seine Linie zeichnen kann. Bleibt an, bis die App beendet wird oder du das ausschaltest. Gemessene Kosten in Brave: Tippverzögerung unverändert, etwa 15-20 MB mehr Speicher.",
        "Strike does nothing in this app: no fixes, no rewrites, and keys are not read.":
            "Strike tut in dieser App nichts: keine Korrekturen, keine Umformulierungen, und Tasten werden nicht gelesen.",
        "Suggested exclusions": "Vorgeschlagene Ausschlüsse",
        "Terminals and code editors often hold code, not prose. Exclude them if you do not want Strike there.":
            "Terminals und Code-Editoren enthalten oft Code, keinen Fließtext. Schließe sie aus, wenn Strike dort nicht arbeiten soll.",
        "Dismiss": "Verwerfen",
        "Excluded": "Ausgeschlossen",
        "Strike never works in password managers, so that app cannot be added.":
            "Strike arbeitet nie in Passwortmanagern, deshalb lässt sich diese App nicht hinzufügen.",
        "Paste": "Einfügen",
        "Strike edits this app's text directly through Accessibility.": "Strike bearbeitet den Text dieser App direkt über die Bedienungshilfen.",
        "Strike types its fixes as keystrokes, checked against the field first where the app allows it.":
            "Strike tippt seine Korrekturen als Tastenanschläge und prüft sie, wo die App es erlaubt, vorher am Feld.",
        "Strike switched this app to Manual: a fix is pasted over your selection when you press the shortcut.":
            "Strike hat diese App auf Manuell gestellt: Eine Korrektur wird über deine Auswahl eingefügt, wenn du das Kürzel drückst.",
        "Manual (auto-switched): %@": "Manuell (automatisch umgestellt): %@",
        "Switched to Manual": "Auf Manuell umgestellt",
        "Reset \u{2014} let Strike try again": "Zurücksetzen \u{2014} Strike erneut versuchen lassen",
        "Strike could not write to this app reliably, so it now fixes only when you press the shortcut. Reset to let it try again.":
            "Strike konnte nicht zuverlässig in diese App schreiben und korrigiert deshalb jetzt nur, wenn du das Kürzel drückst. Setze es zurück, damit Strike es erneut versucht.",
        "Unload the language model after": "Das Sprachmodell entladen nach",
        "Never": "Nie",
        "%d min idle": "%d Min. Leerlauf",
        "%d s idle": "%d s Leerlauf",
        "Frees about %@ of memory, what the model holds now, when you stop typing. The model loads again in about a second when you start.":
            "Gibt etwa %@ Speicher frei, so viel wie das Modell gerade belegt, wenn du aufhörst zu tippen. Das Modell lädt in etwa einer Sekunde wieder, wenn du anfängst.",
        "Frees the model's memory, %@ or more, when you stop typing. The model loads again in about a second when you start.":
            "Gibt den Speicher des Modells frei, %@ oder mehr, wenn du aufhörst zu tippen. Das Modell lädt in etwa einer Sekunde wieder, wenn du anfängst.",
        "Draw a thin red line across a word Strike replaces": "Eine dünne rote Linie durch ein Wort ziehen, das Strike ersetzt",
        "Sweeps left to right for a moment. It never delays the fix, and apps that do not tell Strike where a word is get no line.":
            "Streicht kurz von links nach rechts. Sie verzögert die Korrektur nie, und Apps, die Strike nicht sagen, wo ein Wort steht, bekommen keine Linie.",
        "Add missing commas": "Fehlende Kommas ergänzen",
        "Off by default. After an introductory word, between list items, in dates and before a name you address. Strike never changes how a sentence ends.":
            "Standardmäßig aus. Nach einem einleitenden Wort, zwischen Aufzählungspunkten, in Datumsangaben und vor einem Namen, den du ansprichst. Strike ändert nie, wie ein Satz endet.",

        // Dictionary
        "Never change": "Nie ändern",
        "Always fix": "Immer korrigieren",
        "Undone three times": "Dreimal rückgängig gemacht",
        "Words Strike should never change": "Wörter, die Strike nie ändern soll",
        "No words yet. Names, product names and slang you type often go here.": "Noch keine Wörter. Namen, Produktnamen und Slang, die du oft tippst, kommen hierher.",
        "Add a word": "Wort hinzufügen",
        "Add": "Hinzufügen",
        "Strike can store a word of letters, apostrophes and hyphens, up to 64 characters.":
            "Strike kann ein Wort aus Buchstaben, Apostrophen und Bindestrichen mit bis zu 64 Zeichen speichern.",
        "Strike could not save the dictionary. Nothing changed.": "Strike konnte das Wörterbuch nicht sichern. Nichts wurde geändert.",
        "Always fix these": "Diese immer korrigieren",
        "None of your own yet. Add one and Strike fixes it the moment you finish typing it.":
            "Noch keine eigenen. Füge eines hinzu, und Strike korrigiert es, sobald du es fertig getippt hast.",
        "When I type": "Wenn ich tippe",
        "Change it to": "Ändern in",
        "Strike could not add that pair. Both sides need to be single words, different from each other, and the second must not itself be changed.":
            "Strike konnte dieses Paar nicht hinzufügen. Beide Seiten müssen einzelne Wörter sein, sich voneinander unterscheiden, und das zweite darf selbst nicht geändert werden.",
        "Fix common typos instantly": "Häufige Tippfehler sofort korrigieren",
        "Strike corrects %@ typos it is sure about, such as %@, without waiting for the language model. A word in your dictionary is never changed. The list is generated from SymSpell's word list (MIT).":
            "Strike korrigiert %@ Tippfehler, bei denen es sicher ist, etwa %@, ohne auf das Sprachmodell zu warten. Ein Wort in deinem Wörterbuch wird nie geändert. Die Liste stammt aus der Wortliste von SymSpell (MIT).",
        "Check a typo": "Tippfehler prüfen",
        "Not in the built-in list": "Nicht in der eingebauten Liste",
        "Fixes you undid three times": "Korrekturen, die du dreimal rückgängig gemacht hast",
        "Strike has stopped fixing these words. Remove one to let Strike fix it again.":
            "Strike korrigiert diese Wörter nicht mehr. Entferne eines, damit Strike es wieder korrigiert.",
        "Expansions that grow a short code into a longer text live in Text Snippets. Strike only fixes mistakes.":
            "Erweiterungen, die aus einem kurzen Kürzel einen längeren Text machen, gehören in die Textbausteine. Strike korrigiert nur Fehler.",
        "Open Text Snippets": "Textbausteine öffnen",
        "word": "Wort",
        "words": "Wörter",
        "fix": "Korrektur",
        "fixes": "Korrekturen",

        // Panel section
        "Strike is on": "Strike ist an",
        "Strike is off": "Strike ist aus",
        "Turn it on in Strike's settings.": "Schalte es in den Strike-Einstellungen ein.",
        "Strike is paused": "Strike ist pausiert",
        "Paused until %@": "Pausiert bis %@",
        "Strike needs Accessibility": "Strike braucht Bedienungshilfen",
        "Allow it in System Settings to fix text as you type.": "Erlaube es in den Systemeinstellungen, damit Text beim Tippen korrigiert wird.",
        "Switch to an app to see how Strike behaves there.": "Wechsle zu einer App, um zu sehen, wie sich Strike dort verhält.",
        "Always off here": "Hier immer aus",
        "Always off in %@": "In %@ immer aus",
        "Off while a password field is active": "Aus, solange ein Passwortfeld aktiv ist",
        "Off in Strike's own windows": "In den eigenen Fenstern von Strike aus",
        "Strike can't read text in %@": "Strike kann in %@ keinen Text lesen",
        "Strike tried to check your writing here several times and the app would not show it the text, so nothing was fixed. Turn Strike off for this app, or keep trying? You can change this later in Strike's Apps list.":
            "Strike hat mehrmals versucht, hier deinen Text zu prüfen, aber die App hat ihm den Text nicht gezeigt, deshalb wurde nichts korrigiert. Strike für diese App ausschalten oder weiter versuchen? Das kannst du später in der Apps-Liste von Strike ändern.",
        "Turn off for %@": "Für %@ ausschalten",
        "Keep trying": "Weiter versuchen",
        "(switched automatically)": "(automatisch umgestellt)",
        "Strike switched this app to Manual after repeated failed fixes. Reset it in Strike's settings, under Apps.":
            "Strike hat diese App nach wiederholt fehlgeschlagenen Korrekturen auf Manuell gestellt. Setze sie in den Strike-Einstellungen unter Apps zurück.",
        "In this app": "In dieser App",
        "Pause 1 h": "1 Std. pausieren",
        "Last fix": "Letzte Korrektur",
        "Before": "Vorher",
        "After": "Nachher",
        "Add to dictionary": "Zum Wörterbuch hinzufügen",
        "Add \u{201C}%@\u{201D} to dictionary": "\u{201E}%@\u{201C} zum Wörterbuch hinzufügen",
        "Undo works right after a fix, in the app where it was made.": "Rückgängig funktioniert direkt nach einer Korrektur, in der App, in der sie gemacht wurde.",
        "Strike could not undo that safely. Use \u{2318}Z in the app.": "Strike konnte das nicht sicher rückgängig machen. Verwende \u{2318}Z in der App.",
        "Rules only. Download the language model in Lusko settings, AI Models, to make fixes smarter.":
            "Nur Regeln. Lade das Sprachmodell in den Lusko-Einstellungen unter KI-Modelle herunter, damit die Korrekturen klüger werden.",
        "Rules only until the language model is downloaded.": "Nur Regeln, bis das Sprachmodell heruntergeladen ist.",
        "Language model ready": "Sprachmodell bereit",
        "Language model loaded": "Sprachmodell geladen",
        "Grammar": "Grammatik",
        "Punctuation": "Zeichensetzung",
        "Capital letter": "Großbuchstabe",

        // Appearance
        "Note": "Hinweis",
        "Line": "Linie",
        "Thickness": "Stärke",
        "Sweep": "Durchlauf",
        "Hold": "Halten",
        "Fade": "Ausblenden",
        "Note stays for": "Hinweis bleibt für",
        "Ease out the sweep": "Durchlauf sanft auslaufen lassen",
        "Opacity, light": "Deckkraft, hell",
        "Opacity, dark": "Deckkraft, dunkel",
        "Slow motion ×8": "Zeitlupe ×8",
        "Preview on screen": "Vorschau auf dem Bildschirm",
        "Replay": "Wiederholen",
        "Reset to defaults": "Auf Standard zurücksetzen",
        "Sweep %@": "Durchlauf %@",
        "Hold %@": "Halten %@",
        "Fade %@": "Ausblenden %@",
        "Opacity %.2f": "Deckkraft %.2f",
        "%@ in total": "%@ insgesamt",

        // The page names and the window
        "System": "System",
        "Overview": "Übersicht",
        "Behavior": "Verhalten",
        "Apps": "Apps",
        "Dictionary": "Wörterbuch",
        "Rewriting": "Umschreiben",
        "Appearance": "Darstellung",
        "Language Model": "Sprachmodell",
        "Prompt and Rules": "Prompt und Regeln",
        "Look": "Optik",
        "Rules": "Regeln",
        "Open Strike\u{2026}": "Strike öffnen\u{2026}",
        "Settings\u{2026}": "Einstellungen\u{2026}",
        "Open System Settings": "Systemeinstellungen öffnen",
        "Open Keyboard Settings": "Tastatureinstellungen öffnen",
        "Bring All to Front": "Alle nach vorne bringen",
        "Paused": "Pausiert",
        "Needs access": "Zugriff nötig",
        "Turn it on with the switch above.": "Schalte es mit dem Schalter oben ein.",
        "Resume it here or in the Lusko panel.": "Setze es hier oder im Lusko-Fenster fort.",
        "Last used app": "Zuletzt verwendete App",
        "Rewrite profile": "Profil zum Umformulieren",
        "No fix to show. Strike keeps today\u{2019}s fixes in memory only.": "Keine Korrektur zu zeigen. Strike behält die heutigen Korrekturen nur im Speicher.",
        "Undo from the Lusko menu or with \u{2318}Z in %@": "Rückgängig im Lusko-Menü oder mit \u{2318}Z in %@",

        // Today
        "Today": "Heute",
        "fix today": "Korrektur heute",
        "fixes today": "Korrekturen heute",
        "you undid": "von dir rückgängig gemacht",
        "rewrite": "Umformulierung",
        "rewrites": "Umformulierungen",
        "Everything runs on this Mac.\nNothing you type is sent anywhere.": "Alles läuft auf diesem Mac.\nNichts, was du tippst, wird irgendwohin gesendet.",
        "Kept in memory only. Cleared when Strike pauses, the Mac locks or Lusko quits.":
            "Wird nur im Speicher gehalten. Wird gelöscht, wenn Strike pausiert, der Mac sich sperrt oder Lusko beendet wird.",
        "No fixes yet today": "Heute noch keine Korrekturen",
        "As you type in other apps, each fix shows up here: the word Strike struck, then what it became.":
            "Wenn du in anderen Apps tippst, erscheint hier jede Korrektur: das Wort, das Strike durchgestrichen hat, und was daraus wurde.",
        "Fixes before %@ are not listed. Strike forgets the text when it pauses, the Mac locks or Strike is turned off.":
            "Korrekturen vor %@ sind nicht aufgeführt. Strike vergisst den Text, wenn es pausiert, der Mac sich sperrt oder Strike ausgeschaltet wird.",
        "You undid this": "Das hast du rückgängig gemacht",
        "Rewrite": "Umformulierung",
        "Keep my spelling": "Meine Schreibweise behalten",
        "Add \u{201C}%@\u{201D} to your dictionary, so Strike leaves it alone": "\u{201E}%@\u{201C} zu deinem Wörterbuch hinzufügen, damit Strike es in Ruhe lässt",
        "\u{201C}%@\u{201D} is in your dictionary": "\u{201E}%@\u{201C} ist in deinem Wörterbuch",
        "\u{2318}Z in %@ undoes this": "\u{2318}Z in %@ macht das rückgängig",
        "How Strike acts in each app": "Wie Strike in jeder App arbeitet",
        "All %d apps": "Alle %d Apps",
        "Shortcuts and spelling": "Kürzel und Rechtschreibung",
        "Fix the selection": "Auswahl korrigieren",
        "Rewrite the selection": "Auswahl umformulieren",
        "Your dictionary": "Dein Wörterbuch",
        "1 word": "1 Wort",
        "%d words": "%d Wörter",
        "On this Mac": "Auf diesem Mac",
        "Rules only": "Nur Regeln",
        "Strike settings": "Strike-Einstellungen",
        "Health": "Zustand",
        "Accessibility": "Bedienungshilfen",
        "Allowed": "Erlaubt",
        "Not allowed": "Nicht erlaubt",
        "Logs": "Protokolle",
        "For a bug report. Nothing you type is in them.": "Für einen Fehlerbericht. Nichts, was du tippst, steht darin.",
        "Save to Desktop": "Auf dem Schreibtisch sichern",
        "Saved %@ to the Desktop.": "%@ auf dem Schreibtisch gesichert.",
        "Strike has not written any logs yet.": "Strike hat noch keine Protokolle geschrieben.",
        "Strike could not save the logs. %@": "Strike konnte die Protokolle nicht sichern. %@",

        // Prompt and rules
        "Instruction": "Anweisung",
        "Apply without a key": "Ohne Tastendruck anwenden",
        "Prompt": "Prompt",
        "Edited": "Bearbeitet",
        "Reset to default": "Auf Standard zurücksetzen",
        "Sent to the model with every sentence. A change applies to the next sentence you type. Empty means the default.":
            "Wird mit jedem Satz an das Modell gesendet. Eine Änderung gilt ab dem nächsten Satz, den du tippst. Leer bedeutet der Standard.",
        "Strike adds after your prompt: %@": "Strike fügt nach deinem Prompt hinzu: %@",
        "Checks on the model\u{2019}s answer": "Prüfungen der Modellantwort",
        "Turn all on": "Alle einschalten",
        "Apply or offer": "Anwenden oder anbieten",
        "Apply by itself up to": "Von selbst anwenden bis zu",
        "The share of a sentence\u{2019}s words a fix may change. A bigger fix, over %d words, is offered instead of applied.":
            "Der Anteil der Wörter eines Satzes, den eine Korrektur ändern darf. Eine größere Korrektur, über %d Wörter, wird angeboten statt angewendet.",
        "Always on: secure fields, undo, the checks before every write, and the apps Strike stays out of.":
            "Immer an: sichere Felder, Rückgängig, die Prüfungen vor jedem Schreiben und die Apps, aus denen sich Strike heraushält.",
        "Reset all": "Alle zurücksetzen",
        "The language model is not running, so the prompt and checks change nothing right now. Strike is using rules only.":
            "Das Sprachmodell läuft nicht, deshalb ändern der Prompt und die Prüfungen gerade nichts. Strike verwendet nur Regeln.",
        "Try a sentence": "Einen Satz testen",
        "Asks the model with the prompt above, then applies the checks. Nothing is typed anywhere.":
            "Fragt das Modell mit dem Prompt oben und wendet dann die Prüfungen an. Nirgends wird etwas getippt.",
        "Type a sentence with a mistake in it": "Tippe einen Satz mit einem Fehler darin",
        "Try": "Testen",
        "Try again": "Erneut testen",
        "Asking the model\u{2026}": "Das Modell wird gefragt\u{2026}",
        "Trying a sentence needs the language model.": "Zum Testen eines Satzes braucht es das Sprachmodell.",
        "Type a sentence with letters in it.": "Tippe einen Satz mit Buchstaben darin.",
        "The model did not answer in time. Try again in a moment.": "Das Modell hat nicht rechtzeitig geantwortet. Versuche es gleich noch einmal.",
        "The model\u{2019}s answer was not a sentence Strike could read. A prompt that changes the reply format does this.":
            "Die Antwort des Modells war kein Satz, den Strike lesen konnte. Das passiert bei einem Prompt, der das Antwortformat ändert.",
        "Earlier prompt": "Früherer Prompt",
        " took out %@.": " hat %@ herausgenommen.",
        "Applies": "Wird angewendet",
        "Offered": "Wird angeboten",
        "No change": "Keine Änderung",
        "Ignored": "Ignoriert",

        // The offer and the bubbles
        "Keep \u{201C}%@\u{201D} as you typed it?": "\u{201E}%@\u{201C} so lassen, wie du es getippt hast?",
        "You undid that fix twice.": "Du hast diese Korrektur zweimal rückgängig gemacht.",
        "Not now": "Nicht jetzt",
        "Fixed: %@": "Korrigiert: %@",
        "Return to send \u{00B7} \u{2318}Z to revert": "Return zum Senden \u{00B7} \u{2318}Z zum Zurücknehmen",
        "Sent with the fix": "Mit der Korrektur gesendet",
        "\u{2318}Z to revert": "\u{2318}Z zum Zurücknehmen",
        "Restored what you typed": "Dein Getipptes wiederhergestellt",
        "Strike reverted its fix": "Strike hat seine Korrektur zurückgenommen",
        "Strike is fixing\u{2026}": "Strike korrigiert\u{2026}",
        "Esc to cancel": "Esc zum Abbrechen",
        "Nothing to fix": "Nichts zu korrigieren",
        "Strike found nothing to change": "Strike hat nichts zu ändern gefunden",
        "\u{2318}Z to undo": "\u{2318}Z zum Rückgängigmachen",
        "Strike did not change anything": "Strike hat nichts geändert",
        "Fixed 1 thing": "1 Sache korrigiert",
        "Fixed %d things": "%d Dinge korrigiert",
        "Resume it in the Lusko panel": "Im Lusko-Fenster fortsetzen",
        "Keep typing to dismiss": "Weitertippen zum Verwerfen",
        "%@ to accept \u{00B7} keep typing to dismiss": "%@ zum Annehmen \u{00B7} weitertippen zum Verwerfen",
    ]
}
