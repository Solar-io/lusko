// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Captions as the edit document keeps them: which lines there are, when each shows, and how they look. The words themselves are
// the transcript (RecorderTranscript.swift), a file of its own in the take, so undo and every autosave stay small. TEST-LINKED.

import Foundation

struct RecorderCaptions: Codable, Equatable {
    /// One caption, in the recording's own time.
    struct Line: Codable, Equatable, Identifiable {
        var id: UUID
        var start: Double
        var end: Double
        /// The words of the transcript this line stands for. A typed line has none.
        var firstWord: Int
        var wordCount: Int
        /// What the person typed. Nil shows the line's words that survive the edit.
        var editedText: String?

        init(id: UUID = UUID(), start: Double, end: Double, firstWord: Int = 0, wordCount: Int = 0, editedText: String? = nil) {
            self.id = id
            self.start = start
            self.end = end
            self.firstWord = firstWord
            self.wordCount = wordCount
            self.editedText = editedText
        }
    }

    enum Size: String, Codable, CaseIterable {
        case small, medium, large

        /// Height of the type as a share of the picture's height.
        var share: Double {
            switch self {
            case .small: return 0.038
            case .medium: return 0.050
            case .large: return 0.066
            }
        }
    }

    enum Place: String, Codable, CaseIterable {
        case bottom, top

        var anchor: RecorderTextOverlay.Anchor { self == .top ? .top : .bottom }
    }

    var shown = true
    var size = Size.medium
    var place = Place.bottom
    var palette = RecorderTextOverlay.Palette.white
    var lines: [Line] = []
    /// The name of the transcript file the lines' words are in.
    var transcript: String?

    static let typedLength = 3.0
    static let minimumLength = 0.2

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        shown = try container.decodeIfPresent(Bool.self, forKey: .shown) ?? true
        size = (try? container.decode(Size.self, forKey: .size)) ?? .medium
        place = (try? container.decode(Place.self, forKey: .place)) ?? .bottom
        palette = (try? container.decode(RecorderTextOverlay.Palette.self, forKey: .palette)) ?? .white
        lines = try container.decodeIfPresent([Line].self, forKey: .lines) ?? []
        transcript = try container.decodeIfPresent(String.self, forKey: .transcript)
    }

    func sanitized(duration: Double) -> RecorderCaptions {
        var next = self
        next.lines = lines.compactMap { line in
            guard duration > 0, line.start.isFinite, line.end.isFinite else { return nil }
            var copy = line
            copy.start = max(0, min(line.start, duration))
            copy.end = max(0, min(line.end, duration))
            copy.firstWord = max(0, min(line.firstWord, 1_000_000))
            copy.wordCount = max(0, min(line.wordCount, 1_000))
            copy.editedText = line.editedText.map { String($0.prefix(200)) }
            return copy.end - copy.start >= Self.minimumLength / 2 ? copy : nil
        }.sorted { $0.start < $1.start }
        if let transcript, !RecorderTranscript.isFileName(transcript) { next.transcript = nil }
        return next
    }

    /// Moves the ends of a line, never past each other or outside the recording.
    mutating func moveEdge(of id: UUID, start newStart: Double? = nil, end newEnd: Double? = nil, duration: Double) {
        guard let index = lines.firstIndex(where: { $0.id == id }) else { return }
        if let newStart { lines[index].start = max(0, min(newStart, lines[index].end - Self.minimumLength)) }
        if let newEnd { lines[index].end = min(duration, max(newEnd, lines[index].start + Self.minimumLength)) }
        lines.sort { $0.start < $1.start }
    }
}

/// What can be on screen: one line with its text, after the edit has had its say.
struct RecorderCaptionCue: Equatable, Identifiable {
    let id: UUID
    let start: Double
    let end: Double
    let text: String

    /// The captions of an edit. `kept` is what the video shows of the recording, in the order it shows it. A line whose words
    /// are all left out is gone; one that lost some shows the rest, unless the person typed its text. Where parts were moved so
    /// that the video jumps back, each run of them shows its own words, and only over its own stretches.
    static func cues(for captions: RecorderCaptions,
                     transcript: RecorderTranscript?,
                     kept: [ClosedRange<Double>]) -> [RecorderCaptionCue] {
        // A run goes forward through the recording, as a trim and cuts always do.
        var runs: [[ClosedRange<Double>]] = []
        for range in kept {
            if let last = runs.last?.last, range.lowerBound >= last.upperBound - 0.001 {
                runs[runs.count - 1].append(range)
            } else {
                runs.append([range])
            }
        }
        var cues: [RecorderCaptionCue] = []
        for line in captions.lines {
            let words = line.wordCount > 0 ? transcript?.words(from: line.firstWord, count: line.wordCount) ?? [] : []
            for run in runs {
                var text = line.editedText ?? ""
                if !words.isEmpty {
                    let heard = words.filter { word in
                        let middle = (word.start + word.end) / 2
                        return run.contains { $0.contains(middle) }
                    }
                    guard !heard.isEmpty else { continue }
                    text = line.editedText ?? RecorderTranscript.joined(heard)
                }
                let shown = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !shown.isEmpty else { continue }
                // One cue across a cut, two where another run's stretch lies in between.
                var spans: [ClosedRange<Double>] = []
                for range in run where line.end > range.lowerBound && line.start < range.upperBound {
                    let span = max(line.start, range.lowerBound)...min(line.end, range.upperBound)
                    if let last = spans.last, !kept.contains(where: {
                        $0.lowerBound < span.lowerBound - 0.001 && $0.upperBound > last.upperBound + 0.001
                    }) {
                        spans[spans.count - 1] = last.lowerBound...span.upperBound
                    } else {
                        spans.append(span)
                    }
                }
                cues += spans.map { RecorderCaptionCue(id: line.id, start: $0.lowerBound, end: $0.upperBound, text: shown) }
            }
        }
        return cues.sorted { $0.start < $1.start }
    }

    /// The cue on screen at a moment of the recording. `cues` are in order of their start.
    static func index(at time: Double, in cues: [RecorderCaptionCue]) -> Int? {
        var low = 0, high = cues.count
        while low < high {
            let middle = (low + high) / 2
            if cues[middle].start <= time { low = middle + 1 } else { high = middle }
        }
        // A typed line can lie inside a longer one; the latest one that still shows wins.
        var candidate = low - 1
        while candidate >= 0, candidate >= low - 4 {
            if time < cues[candidate].end { return candidate }
            candidate -= 1
        }
        return nil
    }
}
