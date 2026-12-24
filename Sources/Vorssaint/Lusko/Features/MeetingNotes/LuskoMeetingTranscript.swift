// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Two tracks of timed words into one transcript of "Me" and "Others" turns. Speech is read on this Mac only
// (`RecorderTranscriber`). PURE, TEST-LINKED; the reader is passed in, so the tests use their own.

import Foundation

enum LuskoMeetingSpeaker: String, Codable, Sendable { case me, others }

struct LuskoMeetingTurn: Codable, Equatable, Sendable {
    var speaker: LuskoMeetingSpeaker
    var start: Double
    var end: Double
    var text: String
}

struct LuskoMeetingTranscript: Codable, Equatable, Sendable {
    var language: String
    var turns: [LuskoMeetingTurn]

    static let fileName = "transcript.json"

    typealias Word = RecorderTranscript.Word

    // MARK: Echo

    /// An echo lands within this of the words it repeats.
    static let echoWindow = 1.0
    /// Fewer repeated words than this in a row are kept: "yes", "yes, exactly" are replies.
    static let echoRun = 3

    private static func bare(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    /// Without headphones the microphone hears the others. A run of at least `echoRun` of my words that the others said at the
    /// same moment is that echo, and goes; one unmatched word inside such a run is a recognition slip, and goes with it.
    static func withoutEcho(_ mine: [Word], others: [Word]) -> [Word] {
        let theirs = others.map { (text: bare($0.text), start: $0.start) }.sorted { $0.start < $1.start }
        var used = [Bool](repeating: false, count: theirs.count)
        var first = 0
        var echoed = mine.map { word -> Bool in
            let text = bare(word.text)
            while first < theirs.count, theirs[first].start < word.start - echoWindow { first += 1 }
            var index = first
            while index < theirs.count, theirs[index].start <= word.start + echoWindow {
                if !used[index], !text.isEmpty, theirs[index].text == text {
                    used[index] = true
                    return true
                }
                index += 1
            }
            return false
        }
        if echoed.count > 2 {
            let matched = echoed
            for index in 1..<(matched.count - 1) where !matched[index] && matched[index - 1] && matched[index + 1] {
                echoed[index] = true
            }
        }
        var kept: [Word] = []
        var index = 0
        while index < mine.count {
            var end = index
            while end < mine.count, echoed[end] == echoed[index] { end += 1 }
            if !echoed[index] || end - index < echoRun { kept.append(contentsOf: mine[index..<end]) }
            index = end
        }
        return kept
    }

    // MARK: Turns

    /// One speaker's words cut at pauses, at a sentence's end followed by a breath, and before a turn grows past 45 seconds.
    static func phrases(_ words: [Word], speaker: LuskoMeetingSpeaker) -> [LuskoMeetingTurn] {
        var turns: [LuskoMeetingTurn] = []
        var current: [Word] = []
        func close() {
            let text = RecorderTranscript.joined(current)
            if let first = current.first, let last = current.last, !text.isEmpty {
                turns.append(LuskoMeetingTurn(speaker: speaker, start: first.start, end: last.end, text: text))
            }
            current = []
        }
        for word in words {
            if let last = current.last, let first = current.first {
                let pause = word.start - last.end
                let ended = last.text.trimmingCharacters(in: .whitespaces).last.map { ".?!。？！".contains($0) } ?? false
                if pause >= 1.2 || (ended && pause >= 0.6) || word.end - first.start > 45 { close() }
            }
            current.append(word)
        }
        close()
        return turns
    }

    static func merge(me: [Word], others: [Word], language: String) -> LuskoMeetingTranscript {
        let turns = phrases(withoutEcho(me, others: others), speaker: .me) + phrases(others, speaker: .others)
        // At the same moment the others come first: what I say is usually the answer.
        let ordered = turns.sorted { ($0.start, $0.speaker == .others ? 0 : 1) < ($1.start, $1.speaker == .others ? 0 : 1) }
        return LuskoMeetingTranscript(language: language, turns: ordered)
    }

    // MARK: Text

    static func stamp(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        return total >= 3_600 ? String(format: "%d:%02d:%02d", total / 3_600, total / 60 % 60, total % 60)
            : String(format: "%02d:%02d", total / 60, total % 60)
    }

    static func line(_ turn: LuskoMeetingTurn, me: String, others: String) -> String {
        "[\(stamp(turn.start))] \(turn.speaker == .me ? me : others): \(turn.text)"
    }
}

/// Speech to timed words, on this Mac.
protocol LuskoMeetingSpeech: Sendable {
    func words(in file: URL, language: Locale) async throws -> (words: [RecorderTranscript.Word], language: String, complete: Bool)
}

struct LuskoMeetingDeviceSpeech: LuskoMeetingSpeech {
    func words(in file: URL, language: Locale) async throws -> (words: [RecorderTranscript.Word], language: String, complete: Bool) {
        try await RecorderTranscriber.words(inSpeechFile: file, language: language)
    }
}

/// Asks for Speech Recognition only when it was never answered, saying first that a question is on screen.
enum LuskoMeetingSpeechPermission {
    /// Runs on the caller's actor, so `waiting` can change what the page shows.
    static func ensure(isolation: isolated (any Actor)? = #isolation,
                       needed: Bool, waiting: () -> Void, request: () async -> Bool) async -> Bool {
        guard needed else { return true }   // a past refusal is reported by `readiness`
        waiting()
        return await request()
    }
}

enum LuskoMeetingTranscription {
    /// Reads both tracks, one after the other, and keeps the transcript. The audio is deleted only when asked, the transcript is
    /// on disk AND every track with sound was read to its end; anything less keeps it.
    @discardableResult
    static func run(id: String, store: LuskoMeetingStore, speech: LuskoMeetingSpeech, language: Locale,
                    deleteAudio: Bool) async throws -> LuskoMeetingTranscript {
        guard store.hasAudio(id) else { throw RecorderTranscriber.Failure.noSound }
        var words: [LuskoMeetingTrack: [RecorderTranscript.Word]] = [:]
        var identifier = language.identifier
        /// Every track with sound was read to its end.
        var complete = true
        for track in LuskoMeetingTrack.allCases {
            let file = store.audio(id, track)
            guard LuskoMeetingAudio.hasSound(at: file) else { continue }
            do {
                let heard = try await speech.words(in: file, language: language)
                words[track] = heard.words
                identifier = heard.language
                // The macOS 26 reader answers a side it could not make out with no words and no error.
                complete = complete && heard.complete && !heard.words.isEmpty
            } catch RecorderTranscriber.Failure.noWords {
                complete = false   // sound that gave no words is not transcribed
                continue
            }
            try Task.checkCancellation()
        }
        let transcript = LuskoMeetingTranscript.merge(me: words[.me] ?? [], others: words[.others] ?? [], language: identifier)
        guard !transcript.turns.isEmpty else { throw RecorderTranscriber.Failure.noWords }
        try Task.checkCancellation()
        // Deleted while it was being read: write nothing back.
        guard var meeting = store.meeting(id) else { throw CancellationError() }
        try store.write(transcript, id: id, name: LuskoMeetingTranscript.fileName)
        meeting.state = .transcribed
        try store.save(meeting)
        if deleteAudio, complete { try store.deleteAudio(id) }
        return transcript
    }
}

/// What Copy and Export put out.
enum LuskoMeetingExport {
    static func markdown(meeting: LuskoMeeting, date: String, notes: LuskoMeetingNotes? = nil, transcript: LuskoMeetingTranscript?, words: LuskoMeetingStrings) -> String {
        var lines = ["# \(meeting.title)", "", date]
        if let notes {
            lines += ["", "## \(words.summaryHeader)", "", notes.summary]
            if !notes.decisions.isEmpty { lines += ["", "## \(words.decisions)", ""] + notes.decisions.map { "- \($0)" } }
            if !notes.todos.isEmpty {
                lines += ["", "## \(words.todos)", ""] + notes.todos.map { todo in
                    "- [ ] \(todo.task)" + (todo.who.isEmpty ? "" : " (\(todo.who == "Me" ? words.me : todo.who))")
                }
            }
        }
        if let transcript {
            lines += ["", "## \(words.transcript)", ""]
            lines += transcript.turns.map { turn in
                "**[\(LuskoMeetingTranscript.stamp(turn.start))] \(turn.speaker == .me ? words.me : words.others):** \(turn.text)\n"
            }
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .newlines) + "\n"
    }

    static func fileName(_ title: String) -> String {
        let clean = title.components(separatedBy: CharacterSet(charactersIn: "/:\\\n")).joined(separator: "-")
        let short = String(clean.trimmingCharacters(in: CharacterSet(charactersIn: " .")).prefix(80))
        return (short.isEmpty ? "meeting" : short) + ".md"
    }
}
