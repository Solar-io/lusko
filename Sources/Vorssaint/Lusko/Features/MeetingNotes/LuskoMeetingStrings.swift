// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Meeting Notes' words, in Lusko's languages. PURE, TEST-LINKED.

import Foundation

struct LuskoMeetingStrings {
    let title: String
    let summary: String
    // Before the first recording
    let noticeTitle: String
    let noticeBody: String
    let consentLine: String
    let copyLine: String
    let startRecording: String
    let cancel: String
    // Recording
    let start: String
    let stop: String
    let commandStart: String
    let commandStop: String
    let recording: String
    let starting: String
    let unsupported: String
    let microphoneDenied: String
    let noMicrophone: String
    let noSystemAudio: String
    let cannotWrite: String
    let endedDeviceLost: String
    let endedWriteFailed: String
    let interrupted: String
    // Settings
    let privacy: String
    let shortcutToggle: String
    let shortcutReset: String
    let shortcutConflict: String
    let language: String
    let macLanguage: String
    let deleteAudioSetting: String
    let modelHeader: String
    let modelLeaves: String
    let meetingsHeader: String
    let noMeetings: String
    let open: String
    let rename: String
    let copy: String
    let export: String
    let delete: String
    let deleteAudio: String
    let deleteTitle: String
    let deleteBody: String
    let deleteAudioTitle: String
    let deleteAudioBody: String
    let noAudio: String
    // Transcript
    let me: String
    let others: String
    let transcribe: String
    let transcribeAgain: String
    let transcribing: String
    let downloadSpeech: String
    let downloading: String
    let speechUnsupported: String
    let speechNotAllowed: String
    let waitingForSpeech: String
    let speechFailed: String
    let noWords: String
    let othersSilent: String
    let audioKept: String
    let transcript: String
    // Summary
    let summaryHeader: String
    let decisions: String
    let todos: String
    let summarize: String
    let summarizeAgain: String
    let summarizing: String
    let noModel: String
    let openModels: String
    let notAgreed: String
    let cutOff: String
    let noAnswer: String
    let modelFailed: String
    let writtenBy: String

    static let en = LuskoMeetingStrings(
        title: "Meeting Notes",
        summary: "Record a call with no bot joining, then get a transcript, a summary and to-dos. The audio stays on this Mac.",
        noticeTitle: "Tell the others before you record",
        noticeBody: "Lusko records your microphone and the sound of this Mac, so everyone on the call is recorded. Nobody else is told: that is up to you, and in many places the law requires it. Here is a line you can paste into the chat:",
        consentLine: "Heads up: I'm recording this call to make notes. Please tell me if you would rather I didn't.",
        copyLine: "Copy Line",
        startRecording: "Start Recording",
        cancel: "Cancel",
        start: "Start Recording",
        stop: "Stop",
        commandStart: "Start meeting recording",
        commandStop: "Stop meeting recording",
        recording: "Recording",
        starting: "Starting…",
        unsupported: "Recording a meeting needs macOS 14.4 or later.",
        microphoneDenied: "Lusko may not use the microphone. Allow it in System Settings, Privacy & Security, Microphone.",
        noMicrophone: "No microphone is available.",
        noSystemAudio: "Lusko could not record the Mac's sound. Allow it in System Settings, Privacy & Security, Screen & System Audio Recording, under System Audio Recording Only.",
        cannotWrite: "Lusko could not write the recording. Check the free space on this Mac.",
        endedDeviceLost: "The recording stopped because a sound device was lost. What was recorded is kept.",
        endedWriteFailed: "The recording stopped because it could not be written. What was recorded is kept.",
        interrupted: "Ended early",
        privacy: "Recording starts only when you press. Audio never leaves this Mac, and speech is turned into text on this Mac.",
        shortcutToggle: "Start and stop with a shortcut",
        shortcutReset: "Reset",
        shortcutConflict: "That shortcut is already in use.",
        language: "Speech language",
        macLanguage: "This Mac's language",
        deleteAudioSetting: "Delete the audio once the transcript is made",
        modelHeader: "Summary and to-dos",
        modelLeaves: "With a model that is not on this Mac, the transcript text leaves this Mac. The audio never does.",
        meetingsHeader: "Meetings",
        noMeetings: "No meetings yet.",
        open: "Open",
        rename: "Name",
        copy: "Copy",
        export: "Export…",
        delete: "Delete",
        deleteAudio: "Delete Audio",
        deleteTitle: "Delete this meeting?",
        deleteBody: "Its audio, transcript and notes are removed from this Mac. This cannot be undone.",
        deleteAudioTitle: "Delete the audio?",
        deleteAudioBody: "The transcript and notes are kept. This cannot be undone, and the meeting cannot be transcribed again.",
        noAudio: "Audio deleted",
        me: "Me",
        others: "Others",
        transcribe: "Transcribe",
        transcribeAgain: "Transcribe Again",
        transcribing: "Turning speech into text on this Mac…",
        downloadSpeech: "Download Speech for %@",
        downloading: "Downloading speech from Apple…",
        speechUnsupported: "This Mac cannot turn speech into text in %@.",
        speechNotAllowed: "There is no transcript because Speech Recognition is off for Lusko. Turn it on in System Settings, Privacy & Security, Speech Recognition, then press Transcribe.",
        waitingForSpeech: "Waiting for permission: answer the Speech Recognition question from macOS.",
        speechFailed: "Speech could not be turned into text: %@",
        noWords: "No speech was found in this recording.",
        othersSilent: "Nothing was heard from the Mac's sound. Check System Audio Recording for Lusko in System Settings.",
        audioKept: "The audio was kept, because not all of it could be turned into text.",
        transcript: "Transcript",
        summaryHeader: "Summary",
        decisions: "Decisions",
        todos: "To-dos",
        summarize: "Summarize",
        summarizeAgain: "Summarize Again",
        summarizing: "Writing the summary…",
        noModel: "No model is chosen for Meeting Notes, so there is no summary.",
        openModels: "Open AI Models",
        notAgreed: "Nothing was sent. %@",
        cutOff: "The model ran out of room before it finished. Try a model with a larger context.",
        noAnswer: "The model did not answer with notes. Try again or choose another model.",
        modelFailed: "The model could not be reached or refused the request.",
        writtenBy: "Written by %@")

    static let de = LuskoMeetingStrings(
        title: "Besprechungsnotizen",
        summary: "Nimm ein Gespräch auf, ohne dass ein Bot teilnimmt, und erhalte Mitschrift, Zusammenfassung und Aufgaben. Der Ton bleibt auf diesem Mac.",
        noticeTitle: "Sag den anderen Bescheid, bevor du aufnimmst",
        noticeBody: "Lusko nimmt dein Mikrofon und den Ton dieses Mac auf, also werden alle im Gespräch aufgenommen. Niemand sonst wird informiert: Das ist deine Aufgabe, und vielerorts verlangt es das Gesetz. Diesen Satz kannst du in den Chat einfügen:",
        consentLine: "Kurzer Hinweis: Ich nehme dieses Gespräch für Notizen auf. Sag Bescheid, wenn dir das nicht recht ist.",
        copyLine: "Satz kopieren",
        startRecording: "Aufnahme starten",
        cancel: "Abbrechen",
        start: "Aufnahme starten",
        stop: "Stopp",
        commandStart: "Besprechungsaufnahme starten",
        commandStop: "Besprechungsaufnahme stoppen",
        recording: "Aufnahme läuft",
        starting: "Startet …",
        unsupported: "Für die Aufnahme einer Besprechung ist macOS 14.4 oder neuer nötig.",
        microphoneDenied: "Lusko darf das Mikrofon nicht verwenden. Erlaube es in den Systemeinstellungen unter Datenschutz & Sicherheit, Mikrofon.",
        noMicrophone: "Es ist kein Mikrofon verfügbar.",
        noSystemAudio: "Lusko konnte den Ton des Mac nicht aufnehmen. Erlaube es in den Systemeinstellungen unter Datenschutz & Sicherheit, Bildschirm- & Systemtonaufnahme, bei Nur Systemtonaufnahme.",
        cannotWrite: "Lusko konnte die Aufnahme nicht speichern. Prüfe den freien Speicherplatz auf diesem Mac.",
        endedDeviceLost: "Die Aufnahme wurde beendet, weil ein Tongerät verloren ging. Das Aufgenommene bleibt erhalten.",
        endedWriteFailed: "Die Aufnahme wurde beendet, weil sie nicht gespeichert werden konnte. Das Aufgenommene bleibt erhalten.",
        interrupted: "Vorzeitig beendet",
        privacy: "Aufgenommen wird nur, wenn du drückst. Der Ton verlässt diesen Mac nie, und Sprache wird auf diesem Mac in Text umgewandelt.",
        shortcutToggle: "Mit einem Kurzbefehl starten und stoppen",
        shortcutReset: "Zurücksetzen",
        shortcutConflict: "Dieser Kurzbefehl wird schon verwendet.",
        language: "Sprache des Gesprächs",
        macLanguage: "Sprache dieses Mac",
        deleteAudioSetting: "Ton löschen, sobald die Mitschrift erstellt ist",
        modelHeader: "Zusammenfassung und Aufgaben",
        modelLeaves: "Bei einem Modell, das nicht auf diesem Mac läuft, verlässt der Text der Mitschrift diesen Mac. Der Ton nie.",
        meetingsHeader: "Besprechungen",
        noMeetings: "Noch keine Besprechungen.",
        open: "Öffnen",
        rename: "Name",
        copy: "Kopieren",
        export: "Exportieren …",
        delete: "Löschen",
        deleteAudio: "Ton löschen",
        deleteTitle: "Diese Besprechung löschen?",
        deleteBody: "Ton, Mitschrift und Notizen werden von diesem Mac entfernt. Das lässt sich nicht rückgängig machen.",
        deleteAudioTitle: "Ton löschen?",
        deleteAudioBody: "Mitschrift und Notizen bleiben. Das lässt sich nicht rückgängig machen, und die Besprechung kann nicht erneut transkribiert werden.",
        noAudio: "Ton gelöscht",
        me: "Ich",
        others: "Andere",
        transcribe: "Mitschrift erstellen",
        transcribeAgain: "Mitschrift neu erstellen",
        transcribing: "Sprache wird auf diesem Mac in Text umgewandelt …",
        downloadSpeech: "Sprache für %@ laden",
        downloading: "Sprache wird von Apple geladen …",
        speechUnsupported: "Dieser Mac kann Sprache in %@ nicht in Text umwandeln.",
        speechNotAllowed: "Es gibt keine Mitschrift, weil die Spracherkennung für Lusko aus ist. Schalte sie in den Systemeinstellungen unter Datenschutz & Sicherheit, Spracherkennung ein und wähle dann „Mitschrift erstellen“.",
        waitingForSpeech: "Wartet auf Erlaubnis: Beantworte die Frage von macOS zur Spracherkennung.",
        speechFailed: "Die Sprache konnte nicht in Text umgewandelt werden: %@",
        noWords: "In dieser Aufnahme wurde keine Sprache gefunden.",
        othersSilent: "Vom Ton des Mac war nichts zu hören. Prüfe in den Systemeinstellungen die Systemtonaufnahme für Lusko.",
        audioKept: "Der Ton wurde behalten, weil nicht alles in Text umgewandelt werden konnte.",
        transcript: "Mitschrift",
        summaryHeader: "Zusammenfassung",
        decisions: "Entscheidungen",
        todos: "Aufgaben",
        summarize: "Zusammenfassen",
        summarizeAgain: "Neu zusammenfassen",
        summarizing: "Zusammenfassung wird geschrieben …",
        noModel: "Für Besprechungsnotizen ist kein Modell gewählt, daher gibt es keine Zusammenfassung.",
        openModels: "KI-Modelle öffnen",
        notAgreed: "Nichts wurde gesendet. %@",
        cutOff: "Dem Modell ging der Platz aus, bevor es fertig war. Nimm ein Modell mit größerem Kontext.",
        noAnswer: "Das Modell hat keine Notizen geliefert. Versuche es erneut oder wähle ein anderes Modell.",
        modelFailed: "Das Modell war nicht erreichbar oder hat die Anfrage abgelehnt.",
        writtenBy: "Geschrieben von %@")

    static var current: LuskoMeetingStrings { LuskoLocale.language == .de ? .de : .en }

    func format(_ format: String, _ value: String) -> String { String(format: format, value) }
}
