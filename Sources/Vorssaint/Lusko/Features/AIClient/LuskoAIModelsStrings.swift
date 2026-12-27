// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The words of Lusko settings › AI Models (docs/lusko/PLAN-CENTRAL-AI-MODELS.md §3.3, Track B), in English and German. Every other language gets
// the English, as `LuskoSettingsStrings` does. One field per string, so a language that misses one does not build. A field ending in `Format`
// takes the `%@` and `%d` its English does, in the same order; `LuskoLocaleTests` checks that for German. TEST-LINKED.
//
// What a provider or the on-device engine says about itself (a test reply, an error, a download's size) comes from those components and stays
// in English, as it does on every other page.

import Foundation

struct LuskoAIModelsStrings {
    // The page
    let pageTitle: String
    let pageCaption: String
    let allSet: String
    let needsYouOne: String
    let needsYouFormat: String
    let issueAgreementFormat: String
    let issueMissingFormat: String
    let issueOnDeviceFormat: String
    let show: String
    let unreadable: String
    let unreadableHint: String
    let refusedNote: String
    let saveFailedFormat: String
    let saveConflict: String
    let saveBlocked: String

    // Used by
    let usedByHeader: String
    let usedByFooter: String
    let noToolsInstalled: String
    let filerPurpose: String
    let clipboardPurpose: String
    let dictationPurpose: String
    let askAIPurpose: String
    let strikePurpose: String
    let textLabel: String
    let picturesLabel: String
    let toolOff: String
    let toolOffFormat: String
    let strikeWhy: String
    let strikeAgreedFormat: String
    let strikeAgree: String
    let strikeConsentTitleFormat: String
    let strikeConsentBodyFormat: String
    let defaultFormat: String
    let none: String
    let onDeviceName: String
    let missingFormat: String
    let filerAgreedFormat: String
    let clipboardAgreedFormat: String
    let dictationAgreedFormat: String
    let neededFormat: String
    let voidedFormat: String
    let filerAgree: String
    let clipboardAgree: String
    let dictationAgree: String
    let revoke: String
    let sendPictures: String
    let sendPicturesDetail: String
    let agree: String
    let cancel: String
    let filerConsentTitleFormat: String
    let filerConsentBodyFormat: String
    let clipboardConsentTitleFormat: String
    let clipboardConsentBodyFormat: String
    let dictationConsentTitleFormat: String
    let dictationConsentBodyFormat: String
    let askAIAgreedFormat: String
    let askAIAgree: String
    let askAIConsentTitleFormat: String
    let askAIConsentBodyFormat: String
    let meetingPurpose: String
    let meetingAgreedFormat: String
    let meetingAgree: String
    let meetingConsentTitleFormat: String
    let meetingConsentBodyFormat: String
    let claudeConsentBodyFormat: String
    let claudeDestination: String

    // Defaults
    let defaultsHeader: String
    let textModel: String
    let pictureModel: String
    let defaultsFooter: String

    // Models
    let modelsHeader: String
    let modelsFooter: String
    let noModels: String
    let addModel: String
    let menuThisMac: String
    let menuAnyServer: String
    let menuCloud: String
    let presetCompatible: String
    let presetThisMacFormat: String
    let presetClaude: String
    let tagThisMac: String
    let tagPrivateNetwork: String
    let tagCloud: String
    let nameLabel: String
    let addressLabel: String
    let modelPlaceholder: String
    let picturePlaceholder: String
    let fetchModels: String
    let chooseModel: String
    let apiKey: String
    let apiKeyOptional: String
    let keyPlaceholder: String
    let saveKey: String
    let keySavedFormat: String
    let noKeyNeeded: String
    let noKeySaved: String
    let removeKey: String
    let keyFailedFormat: String
    let keyNotClearedFormat: String
    let keyClearedFormat: String
    let keyHeldFormat: String
    let keyUnverifiedFormat: String
    let keyNoModelFormat: String
    let test: String
    let testing: String
    let testOKFormat: String
    let remove: String
    let removeConfirmFormat: String
    let claudeLocation: String
    let claudeAutomatic: String
    let findClaude: String
    let claudeFoundFormat: String
    let claudeNotFound: String
    let claudeLoginNote: String

    // On-device model
    let onDeviceFooter: String
    let unloadAfter: String
    let unloadDetailNowFormat: String
    let unloadDetailFormat: String
    let unloadNever: String
    let unloadOneMinute: String
    let unloadMinutesFormat: String
    let rightNow: String
    let availReady: String
    let availNotDownloaded: String
    let availOff: String
    let availNoHelper: String

    static func `for`(_ language: AppLanguage) -> LuskoAIModelsStrings {
        language == .de ? .de : .en
    }

    static var current: LuskoAIModelsStrings { .for(LuskoLocale.language) }

    func format(_ format: String, _ arguments: CVarArg...) -> String {
        String(format: format, arguments: arguments)
    }

    /// What the on-device model can do now, for the line under its section and the status at the top.
    func availability(_ state: LuskoAIStrikeAvailability) -> String {
        switch state {
        case .ready: return availReady
        case .notDownloaded: return availNotDownloaded
        case .off: return availOff
        case .noHelper: return availNoHelper
        }
    }

    /// What unloading frees: the running helper's memory, or with none running at least the size of the model's files.
    func unloadDetail(rssBytes: UInt64?, modelBytes: Int64) -> String {
        guard let rssBytes else { return format(unloadDetailFormat, LuskoWriterStrings.modelSize(modelBytes)) }
        return format(unloadDetailNowFormat, LuskoWriterStrings.modelSize(Int64(rssBytes)))
    }

    func unloadChoice(_ seconds: Int) -> String {
        if seconds <= 0 { return unloadNever }
        let minutes = max(1, seconds / 60)
        return minutes == 1 ? unloadOneMinute : format(unloadMinutesFormat, minutes)
    }

    static let en = LuskoAIModelsStrings(
        pageTitle: "AI Models",
        pageCaption: "The models your tools use: on this Mac, on a server you run, or in the cloud.",
        allSet: "Every tool that uses AI has a model it may use.",
        needsYouOne: "1 tool needs you.",
        needsYouFormat: "%d tools need you.",
        issueAgreementFormat: "%@ sends nothing to %@ until you agree.",
        issueMissingFormat: "%@ is set to “%@”, which is not in your models. Choose another.",
        issueOnDeviceFormat: "%@ uses the on-device model. %@",
        show: "Show",
        unreadable: "The ai section of config.json cannot be read, so every AI tool is held until it is fixed.",
        unreadableHint: "Lusko Config lists what is wrong. Nothing on this page can change until then.",
        refusedNote: "Your models move here once the filer section of config.json can be read. Lusko Config lists what is wrong.",
        saveFailedFormat: "Could not save config.json: %@",
        saveConflict: "config.json changed on disk, so nothing was saved. Lusko read it again; make the change once more.",
        saveBlocked: "config.json is not being written, because Lusko could not keep a copy of an unreadable file. Lusko Config says more.",
        usedByHeader: "Used by",
        usedByFooter: "A tool on Default follows the default model below. A tool sends nothing to another computer until you agree for that tool.",
        noToolsInstalled: "No tool that uses a model is installed yet. Add one from Additional applications.",
        filerPurpose: "Names, sorts and explains files.",
        clipboardPurpose: "Suggests a collection for what you copy.",
        dictationPurpose: "Tidies the words you dictate.",
        askAIPurpose: "Translates, shortens or explains the text you select.",
        strikePurpose: "Checks what you type.",
        textLabel: "Text",
        picturesLabel: "Pictures",
        toolOff: "AI off",
        toolOffFormat: "AI is off in %@'s own settings, so it sends nothing.",
        strikeWhy: "Strike uses the on-device model unless you pick another here. Another model is sent the sentences you type and the text you send with Manual fix or rewrite, and only after you agree.",
        strikeAgreedFormat: "You agreed to send what you type, and the text you fix or rewrite by hand, to %@.",
        strikeAgree: "Agree to send my typing and Manual text…",
        strikeConsentTitleFormat: "Send what you type to %@?",
        strikeConsentBodyFormat: "To check your writing, Strike sends the sentences you type to %@ at %@, in any app where Strike is on. It also sends "
            + "the text you choose to fix or rewrite with Manual fix or rewrite: the whole selection, or the whole field or paragraph. That includes "
            + "a model on this Mac, which can pass it on. Nothing is sent until you agree, you are asked again if the address changes, and Strike falls "
            + "back to the on-device model or its spelling rules while the model does not answer.",
        defaultFormat: "Default (%@)",
        none: "None",
        onDeviceName: "On-device model",
        missingFormat: "%@ (not in your models)",
        filerAgreedFormat: "You agreed to send files to %@.",
        clipboardAgreedFormat: "You agreed to send copied text to %@.",
        dictationAgreedFormat: "You agreed to send dictated words to %@.",
        neededFormat: "Sends nothing to %@ until you agree.",
        voidedFormat: "The address of %@ changed since you agreed, so it needs your agreement again.",
        filerAgree: "Agree to send files…",
        clipboardAgree: "Agree to send copied text…",
        dictationAgree: "Agree to send dictated words…",
        revoke: "Revoke",
        sendPictures: "Send pictures too",
        sendPicturesDetail: "Small pictures of photos and scanned pages, so Filer can read them.",
        agree: "Agree",
        cancel: "Cancel",
        filerConsentTitleFormat: "Send files to %@?",
        filerConsentBodyFormat: "To name and sort files, Filer sends the text it finds in them (and, if you allow it, small pictures) to %@ at %@. "
            + "Nothing is sent until you agree, and you are asked again if the address changes.",
        clipboardConsentTitleFormat: "Send copied text to %@?",
        clipboardConsentBodyFormat: "To suggest collections, Clipboard Organizer sends the text of items you copy to %@ at %@. Secrets, password "
            + "managers and apps you exclude are left out. Nothing is sent until you agree, and you are asked again if the address changes.",
        dictationConsentTitleFormat: "Send dictated words to %@?",
        dictationConsentBodyFormat: "To tidy what you say, Dictation sends the words it heard to %@ at %@. Nothing is sent until you agree, "
            + "and you are asked again if the address changes.",
        askAIAgreedFormat: "You agreed to send selected text to %@.",
        askAIAgree: "Agree to send selected text…",
        askAIConsentTitleFormat: "Send selected text to %@?",
        askAIConsentBodyFormat: "To translate, shorten or explain what you select, Ask AI sends that text to %@ at %@. Nothing is sent until you agree, "
            + "and you are asked again if the address changes.",
        meetingPurpose: "Writes a summary and to-dos from a meeting's transcript. With a model that is not on this Mac, the transcript text leaves this Mac. The audio never does.",
        meetingAgreedFormat: "You agreed to send meeting transcripts to %@.",
        meetingAgree: "Agree to send transcripts…",
        meetingConsentTitleFormat: "Send meeting transcripts to %@?",
        meetingConsentBodyFormat: "To write a summary and to-dos, Meeting Notes sends the text of your transcripts, including what other people "
            + "said, to %@ at %@. The text leaves this Mac; the audio never does. Nothing is sent until you agree, and you are asked again if "
            + "the address changes.",
        claudeConsentBodyFormat: "%@ starts Claude Code on this Mac with your own login. What it sends goes to Anthropic under your account. "
            + "You are asked again if you choose a different Claude Code.",
        claudeDestination: "Anthropic, through Claude Code",
        defaultsHeader: "Defaults",
        textModel: "Text model",
        pictureModel: "Picture model",
        defaultsFooter: "Every tool on Default uses these. Changing them never sends anything somewhere new: each tool still needs its own agreement.",
        modelsHeader: "Models",
        modelsFooter: "Ollama, LM Studio, vLLM and most hosted services speak the OpenAI format, so add them as OpenAI-compatible. Keys stay in "
            + "your login Keychain and are never written to config.json.",
        noModels: "No models yet. The on-device model below works without one.",
        addModel: "Add model",
        menuThisMac: "On this Mac",
        menuAnyServer: "Any server",
        menuCloud: "In the cloud",
        presetCompatible: "OpenAI-compatible (local or cloud)…",
        presetThisMacFormat: "%@ (this Mac)",
        presetClaude: "Claude Code (your own login)",
        tagThisMac: "This Mac",
        tagPrivateNetwork: "Private network",
        tagCloud: "Cloud",
        nameLabel: "Name",
        addressLabel: "Address",
        modelPlaceholder: "Model name",
        picturePlaceholder: "Leave empty if it reads no pictures",
        fetchModels: "Fetch models",
        chooseModel: "Choose",
        apiKey: "API key",
        apiKeyOptional: "API key (optional)",
        keyPlaceholder: "Paste the key",
        saveKey: "Save key",
        keySavedFormat: "Key saved, ends in …%@",
        noKeyNeeded: "No key saved. A server on this Mac or your private network usually needs none.",
        noKeySaved: "No key saved yet.",
        removeKey: "Remove key",
        keyFailedFormat: "Could not save the key in the Keychain (error %d).",
        keyNotClearedFormat: "Nothing was changed. The saved key for %@ could not be removed from the Keychain, and a key must not follow a model to a new address. Try again.",
        keyClearedFormat: "The saved key for %@ was removed because its address changed. Enter the key for the new address.",
        keyHeldFormat: "The saved key for %@ was saved for a different address, so Lusko will not send it to the current one. If you changed the address on purpose, enter the key again.",
        keyUnverifiedFormat: "Lusko could not check which address the saved key for %@ belongs to, so it did not send it. Try again. If this keeps happening, enter the key again.",
        keyNoModelFormat: "The key was not saved: %@ is no longer in your model list.",
        test: "Test",
        testing: "Testing…",
        testOKFormat: "It answered: %@",
        remove: "Remove",
        removeConfirmFormat: "Remove %@ and its saved key? Tools set to it switch to the default.",
        claudeLocation: "Location",
        claudeAutomatic: "Found automatically",
        findClaude: "Find Claude Code",
        claudeFoundFormat: "Found Claude Code %@.",
        claudeNotFound: "Claude Code was not found. Type where it is, for example ~/.local/bin/claude.",
        claudeLoginNote: "Uses your own Claude Code login, so no key is needed.",
        onDeviceFooter: "Runs on this Mac and sends nothing anywhere. Downloading a model is the only time it uses the network.",
        unloadAfter: "Unload after",
        unloadDetailNowFormat: "Frees about %@ of memory, what the model holds now, when no tool is using it.",
        unloadDetailFormat: "Frees the model's memory, %@ or more, when no tool is using it.",
        unloadNever: "Never",
        unloadOneMinute: "1 minute",
        unloadMinutesFormat: "%d minutes",
        rightNow: "Right now",
        availReady: "Ready for every tool that uses it.",
        availNotDownloaded: "No on-device model is downloaded yet. Download one above.",
        availOff: "Strike is off, so the on-device model is not running. Turn Strike on to use it.",
        availNoHelper: "This build of Lusko has no on-device model.")

    /// Informal "du", as the rest of Lusko's German. Ellipses after a space, as macOS's German menus write them.
    static let de = LuskoAIModelsStrings(
        pageTitle: "KI-Modelle",
        pageCaption: "Die Modelle, die deine Werkzeuge nutzen: auf diesem Mac, auf einem eigenen Server oder in der Cloud.",
        allSet: "Jedes Werkzeug mit KI hat ein Modell, das es nutzen darf.",
        needsYouOne: "1 Werkzeug braucht dich.",
        needsYouFormat: "%d Werkzeuge brauchen dich.",
        issueAgreementFormat: "%@ sendet nichts an %@, bis du zustimmst.",
        issueMissingFormat: "%@ ist auf „%@“ eingestellt, das nicht in deinen Modellen steht. Wähle ein anderes.",
        issueOnDeviceFormat: "%@ nutzt das Modell auf diesem Mac. %@",
        show: "Zeigen",
        unreadable: "Der Abschnitt „ai“ in config.json kann nicht gelesen werden. Bis er repariert ist, sind alle KI-Werkzeuge angehalten.",
        unreadableHint: "Die Lusko-Konfiguration zeigt, was falsch ist. Bis dahin lässt sich auf dieser Seite nichts ändern.",
        refusedNote: "Deine Modelle ziehen hierher um, sobald der Abschnitt „filer“ in config.json gelesen werden kann. Die Lusko-Konfiguration "
            + "zeigt, was falsch ist.",
        saveFailedFormat: "config.json konnte nicht gesichert werden: %@",
        saveConflict: "config.json wurde auf der Festplatte geändert, deshalb wurde nichts gesichert. Lusko hat die Datei neu gelesen; ändere es "
            + "bitte noch einmal.",
        saveBlocked: "config.json wird nicht geschrieben, weil Lusko keine Kopie einer unlesbaren Datei behalten konnte. Mehr dazu in der "
            + "Lusko-Konfiguration.",
        usedByHeader: "Verwendet von",
        usedByFooter: "Ein Werkzeug auf „Standard“ folgt dem Standardmodell unten. Ein Werkzeug sendet nichts an einen anderen Computer, bis du "
            + "für dieses Werkzeug zustimmst.",
        noToolsInstalled: "Noch ist kein Werkzeug installiert, das ein Modell nutzt. Füge eins unter „Weitere Apps“ hinzu.",
        filerPurpose: "Benennt, sortiert und erklärt Dateien.",
        clipboardPurpose: "Schlägt eine Sammlung für Kopiertes vor.",
        dictationPurpose: "Räumt diktierte Wörter auf.",
        askAIPurpose: "Übersetzt, kürzt oder erklärt den Text, den du markierst.",
        strikePurpose: "Prüft, was du tippst.",
        textLabel: "Texte",
        picturesLabel: "Bilder",
        toolOff: "KI aus",
        toolOffFormat: "KI ist in den Einstellungen von %@ aus, deshalb wird nichts gesendet.",
        strikeWhy: "Strike nutzt das Modell auf dem Gerät, solange du hier kein anderes wählst. Ein anderes Modell bekommt die Sätze, die du tippst, und den Text, den du mit manuellem Korrigieren oder Umformulieren sendest, erst nach deiner Zustimmung.",
        strikeAgreedFormat: "Du hast zugestimmt, das Getippte und den von Hand korrigierten oder umformulierten Text an %@ zu senden.",
        strikeAgree: "Senden des Getippten und des Manuell-Textes zustimmen …",
        strikeConsentTitleFormat: "Getippten Text an %@ senden?",
        strikeConsentBodyFormat: "Um dein Schreiben zu prüfen, sendet Strike die Sätze, die du tippst, an %@ unter %@, in jeder App, in der Strike aktiv ist. "
            + "Es sendet auch den Text, den du mit manuellem Korrigieren oder Umformulieren auswählst: die ganze Auswahl oder das ganze Feld bzw. den ganzen Absatz. "
            + "Das gilt auch für ein Modell auf diesem Mac, das ihn weitergeben kann. Nichts wird gesendet, bevor du zustimmst, du wirst erneut gefragt, "
            + "wenn sich die Adresse ändert, und Strike nutzt das Modell auf dem Gerät oder seine Rechtschreibregeln, solange das Modell nicht antwortet.",
        defaultFormat: "Standard (%@)",
        none: "Keins",
        onDeviceName: "Modell auf diesem Mac",
        missingFormat: "%@ (nicht in deinen Modellen)",
        filerAgreedFormat: "Du hast zugestimmt, Dateien an %@ zu senden.",
        clipboardAgreedFormat: "Du hast zugestimmt, kopierten Text an %@ zu senden.",
        dictationAgreedFormat: "Du hast zugestimmt, diktierte Wörter an %@ zu senden.",
        neededFormat: "Sendet nichts an %@, bis du zustimmst.",
        voidedFormat: "Die Adresse von %@ hat sich seit deiner Zustimmung geändert, deshalb braucht es sie erneut.",
        filerAgree: "Senden von Dateien zustimmen …",
        clipboardAgree: "Senden von kopiertem Text zustimmen …",
        dictationAgree: "Senden diktierter Wörter zustimmen …",
        revoke: "Widerrufen",
        sendPictures: "Auch Bilder senden",
        sendPicturesDetail: "Kleine Bilder von Fotos und gescannten Seiten, damit Filer sie lesen kann.",
        agree: "Zustimmen",
        cancel: "Abbrechen",
        filerConsentTitleFormat: "Dateien an %@ senden?",
        filerConsentBodyFormat: "Um Dateien zu benennen und zu sortieren, sendet Filer den Text darin (und, wenn du es erlaubst, kleine Bilder) "
            + "an %@ unter %@. Nichts wird gesendet, bevor du zustimmst, und du wirst erneut gefragt, wenn sich die Adresse ändert.",
        clipboardConsentTitleFormat: "Kopierten Text an %@ senden?",
        clipboardConsentBodyFormat: "Um Sammlungen vorzuschlagen, sendet der Clipboard Organizer den Text kopierter Einträge an %@ unter %@. "
            + "Geheimnisse, Passwortmanager und ausgeschlossene Apps bleiben außen vor. Nichts wird gesendet, bevor du zustimmst, und du wirst "
            + "erneut gefragt, wenn sich die Adresse ändert.",
        dictationConsentTitleFormat: "Diktierte Wörter an %@ senden?",
        dictationConsentBodyFormat: "Um aufzuräumen, was du sagst, sendet die Diktierfunktion die erkannten Wörter an %@ unter %@. Nichts wird "
            + "gesendet, bevor du zustimmst, und du wirst erneut gefragt, wenn sich die Adresse ändert.",
        askAIAgreedFormat: "Du hast zugestimmt, markierten Text an %@ zu senden.",
        askAIAgree: "Senden markierten Textes zustimmen …",
        askAIConsentTitleFormat: "Markierten Text an %@ senden?",
        askAIConsentBodyFormat: "Um den markierten Text zu übersetzen, zu kürzen oder zu erklären, sendet KI fragen ihn an %@ unter %@. Nichts wird "
            + "gesendet, bevor du zustimmst, und du wirst erneut gefragt, wenn sich die Adresse ändert.",
        meetingPurpose: "Schreibt Zusammenfassung und Aufgaben aus der Mitschrift einer Besprechung. Bei einem Modell, das nicht auf diesem Mac läuft, verlässt der Text der Mitschrift diesen Mac. Der Ton nie.",
        meetingAgreedFormat: "Du hast zugestimmt, Mitschriften an %@ zu senden.",
        meetingAgree: "Senden von Mitschriften zustimmen …",
        meetingConsentTitleFormat: "Mitschriften an %@ senden?",
        meetingConsentBodyFormat: "Für Zusammenfassung und Aufgaben sendet Besprechungsnotizen den Text deiner Mitschriften, auch was andere "
            + "gesagt haben, an %@ unter %@. Der Text verlässt diesen Mac, der Ton nie. Nichts wird gesendet, bevor du zustimmst, und bei "
            + "geänderter Adresse wirst du erneut gefragt.",
        claudeConsentBodyFormat: "%@ startet Claude Code auf diesem Mac mit deiner eigenen Anmeldung. Was gesendet wird, geht unter deinem Konto "
            + "an Anthropic. Du wirst erneut gefragt, wenn du ein anderes Claude Code wählst.",
        claudeDestination: "Anthropic, über Claude Code",
        defaultsHeader: "Standard",
        textModel: "Textmodell",
        pictureModel: "Bildmodell",
        defaultsFooter: "Jedes Werkzeug auf „Standard“ nutzt diese. Eine Änderung sendet nie etwas an einen neuen Ort: Jedes Werkzeug braucht "
            + "weiter seine eigene Zustimmung.",
        modelsHeader: "Modelle",
        modelsFooter: "Ollama, LM Studio, vLLM und die meisten gehosteten Dienste sprechen das OpenAI-Format, füge sie also als "
            + "OpenAI-kompatibel hinzu. Schlüssel bleiben in deinem Anmeldeschlüsselbund und landen nie in config.json.",
        noModels: "Noch keine Modelle. Das Modell auf diesem Mac unten funktioniert auch ohne.",
        addModel: "Modell hinzufügen",
        menuThisMac: "Auf diesem Mac",
        menuAnyServer: "Beliebiger Server",
        menuCloud: "In der Cloud",
        presetCompatible: "OpenAI-kompatibel (lokal oder Cloud) …",
        presetThisMacFormat: "%@ (dieser Mac)",
        presetClaude: "Claude Code (deine eigene Anmeldung)",
        tagThisMac: "Dieser Mac",
        tagPrivateNetwork: "Privates Netz",
        tagCloud: "Online",
        nameLabel: "Bezeichnung",
        addressLabel: "Adresse",
        modelPlaceholder: "Modellname",
        picturePlaceholder: "Leer, wenn es keine Bilder liest",
        fetchModels: "Modelle abrufen",
        chooseModel: "Auswählen",
        apiKey: "API-Schlüssel",
        apiKeyOptional: "API-Schlüssel (optional)",
        keyPlaceholder: "Schlüssel einfügen",
        saveKey: "Schlüssel sichern",
        keySavedFormat: "Schlüssel gesichert, endet auf …%@",
        noKeyNeeded: "Kein Schlüssel gesichert. Ein Server auf diesem Mac oder in deinem privaten Netz braucht meist keinen.",
        noKeySaved: "Noch kein Schlüssel gesichert.",
        removeKey: "Schlüssel entfernen",
        keyFailedFormat: "Der Schlüssel konnte nicht im Schlüsselbund gesichert werden (Fehler %d).",
        keyNotClearedFormat: "Nichts wurde geändert. Der gesicherte Schlüssel für %@ konnte nicht aus dem Schlüsselbund entfernt werden, und ein Schlüssel darf einem Modell nicht an eine neue Adresse folgen. Versuch es noch einmal.",
        keyClearedFormat: "Der gesicherte Schlüssel für %@ wurde entfernt, weil sich die Adresse geändert hat. Gib den Schlüssel für die neue Adresse ein.",
        keyHeldFormat: "Der gesicherte Schlüssel für %@ wurde für eine andere Adresse gesichert, deshalb sendet Lusko ihn nicht an die aktuelle. Wenn du die Adresse mit Absicht geändert hast, gib den Schlüssel erneut ein.",
        keyUnverifiedFormat: "Lusko konnte nicht prüfen, zu welcher Adresse der gesicherte Schlüssel für %@ gehört, und hat ihn deshalb nicht gesendet. Versuche es noch einmal. Wenn das so bleibt, gib den Schlüssel erneut ein.",
        keyNoModelFormat: "Der Schlüssel wurde nicht gesichert: %@ ist nicht mehr in deiner Modellliste.",
        test: "Testen",
        testing: "Wird getestet …",
        testOKFormat: "Antwort: %@",
        remove: "Entfernen",
        removeConfirmFormat: "%@ und den gesicherten Schlüssel entfernen? Werkzeuge, die es nutzen, wechseln zum Standard.",
        claudeLocation: "Ort",
        claudeAutomatic: "Wird automatisch gefunden",
        findClaude: "Claude Code suchen",
        claudeFoundFormat: "Claude Code %@ gefunden.",
        claudeNotFound: "Claude Code wurde nicht gefunden. Gib den Ort ein, zum Beispiel ~/.local/bin/claude.",
        claudeLoginNote: "Nutzt deine eigene Claude-Code-Anmeldung, deshalb ist kein Schlüssel nötig.",
        onDeviceFooter: "Läuft auf diesem Mac und sendet nichts. Nur zum Herunterladen eines Modells wird das Netz benutzt.",
        unloadAfter: "Entladen nach",
        unloadDetailNowFormat: "Gibt etwa %@ Speicher frei, so viel wie das Modell gerade belegt, wenn kein Werkzeug es nutzt.",
        unloadDetailFormat: "Gibt den Speicher des Modells frei, %@ oder mehr, wenn kein Werkzeug es nutzt.",
        unloadNever: "Nie",
        unloadOneMinute: "1 Minute",
        unloadMinutesFormat: "%d Minuten",
        rightNow: "Im Moment",
        availReady: "Bereit für jedes Werkzeug, das es nutzt.",
        availNotDownloaded: "Noch ist kein Modell auf diesem Mac geladen. Lade oben eins herunter.",
        availOff: "Strike ist aus, deshalb läuft das Modell auf diesem Mac nicht. Schalte Strike ein, um es zu nutzen.",
        availNoHelper: "Dieser Build von Lusko hat kein Modell auf diesem Mac.")
}
